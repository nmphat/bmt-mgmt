import { describe, it, expect } from 'vitest'
import {
  extractCodes,
  processTransfer,
} from '../../docs/sql-export/edge-functions/sepay-webhook/logic'

type Row = Record<string, any>

// Minimal in-memory stand-in for the supabase-js query builder used by the webhook logic.
function fakeDb(seed: Record<string, Row[]>, opts: { failPaymentInsert?: boolean } = {}) {
  const tables: Record<string, Row[]> = {
    session_costs_snapshot: [],
    group_payment_requests: [],
    session_payments: [],
    unmatched_payments: [],
    ...seed,
  }
  const uniqueKey = (t: string) =>
    t === 'session_payments' || t === 'unmatched_payments' ? 'transaction_id' : null

  class Q {
    filters: ((r: Row) => boolean)[] = []
    op: () => any = () => ({ data: this.rows(), error: null })
    max = Infinity
    constructor(private t: string) {}
    rows() {
      return tables[this.t]!.filter((r) => this.filters.every((f) => f(r))).slice(0, this.max)
    }
    select() {
      return this
    }
    eq(c: string, v: any) {
      this.filters.push((r) => r[c] === v)
      return this
    }
    in(c: string, arr: any[]) {
      this.filters.push((r) => arr.includes(r[c]))
      return this
    }
    like(c: string, pat: string) {
      const re = new RegExp('^' + pat.replace(/%/g, '.*') + '$')
      this.filters.push((r) => re.test(String(r[c])))
      return this
    }
    limit(n: number) {
      this.max = n
      return this
    }
    maybeSingle() {
      this.op = () => ({ data: this.rows()[0] ?? null, error: null })
      return this
    }
    insert(row: Row) {
      this.op = () => {
        if (opts.failPaymentInsert && this.t === 'session_payments') {
          return { error: { code: '50000', message: 'boom' } }
        }
        const k = uniqueKey(this.t)
        if (k && tables[this.t]!.some((r) => r[k] === row[k])) {
          return { error: { code: '23505', message: 'duplicate key' } }
        }
        tables[this.t]!.push({ ...row })
        return { error: null }
      }
      return this
    }
    upsert(row: Row, o: { onConflict: string; ignoreDuplicates: boolean }) {
      this.op = () => {
        if (!tables[this.t]!.some((r) => r[o.onConflict] === row[o.onConflict])) {
          tables[this.t]!.push({ ...row })
        }
        return { error: null }
      }
      return this
    }
    update(patch: Row) {
      this.op = () => {
        for (const r of this.rows()) Object.assign(r, patch)
        return { error: null }
      }
      return this
    }
    then(resolve: (v: any) => any, reject?: (e: any) => any) {
      return Promise.resolve(this.op()).then(resolve, reject)
    }
  }
  return { tables, from: (t: string) => new Q(t) }
}

const snap = (id: string, code: string, final: number, paid = 0) => ({
  id,
  payment_code: code,
  final_amount: final,
  paid_amount: paid,
  status: 'pending',
})
const tx = (content: string, amount: number, ref = 'REF1') => ({
  transferType: 'in',
  content,
  transferAmount: amount,
  referenceCode: ref,
})

describe('extractCodes', () => {
  it('finds a code through spaces, dashes and lower case', () => {
    expect(extractCodes('CAU LONG CL 123456')).toEqual(['CL123456'])
    expect(extractCodes('gr-abc123 thanks')).toEqual(['GRABC123'])
  })
  it('returns nothing when there is no code', () => {
    expect(extractCodes('chuyen tien an trua')).toEqual([])
  })
})

describe('processTransfer', () => {
  it('books a single payment once, even if SePay retries', async () => {
    const db = fakeDb({ session_costs_snapshot: [snap('s1', 'CL123456', 100000)] })
    expect(await processTransfer(db, tx('CK CL123456', 100000))).toMatch(/^applied/)
    expect(await processTransfer(db, tx('CK CL123456', 100000))).toMatch(/^duplicate/)
    expect(db.tables.session_payments).toHaveLength(1)
    expect(db.tables.session_costs_snapshot[0]).toMatchObject({
      paid_amount: 100000,
      status: 'paid',
    })
    expect(db.tables.unmatched_payments).toHaveLength(0)
  })

  it('marks a partial single payment as partial', async () => {
    const db = fakeDb({ session_costs_snapshot: [snap('s1', 'CL123456', 100000)] })
    await processTransfer(db, tx('CL123456', 40000))
    expect(db.tables.session_costs_snapshot[0]).toMatchObject({
      paid_amount: 40000,
      status: 'partial',
    })
  })

  it('keeps a transfer without any code for the admin', async () => {
    const db = fakeDb({ session_costs_snapshot: [snap('s1', 'CL123456', 100000)] })
    await processTransfer(db, tx('chuyen tien san', 50000, 'R9'))
    expect(db.tables.unmatched_payments).toEqual([
      expect.objectContaining({
        transaction_id: 'R9',
        amount: 50000,
        reason: 'no_code',
        code: null,
      }),
    ])
    expect(db.tables.session_payments).toHaveLength(0)
  })

  it('keeps a transfer whose code is unknown, once, across retries', async () => {
    const db = fakeDb({})
    await processTransfer(db, tx('CLZZZZZZ', 50000, 'R8'))
    await processTransfer(db, tx('CLZZZZZZ', 50000, 'R8'))
    expect(db.tables.unmatched_payments).toEqual([
      expect.objectContaining({ transaction_id: 'R8', reason: 'code_not_found', code: 'CLZZZZZZ' }),
    ])
  })

  it('skips a wrong first candidate and uses the real code', async () => {
    const db = fakeDb({ session_costs_snapshot: [snap('s1', 'CL123456', 100000)] })
    expect(await processTransfer(db, tx('SANGRAB CL123456', 100000))).toMatch(/^applied: CL123456/)
  })

  it('splits a group payment and keeps the leftover', async () => {
    const db = fakeDb({
      session_costs_snapshot: [
        snap('aaaa-1', 'CLAAAAAA', 50000),
        snap('bbbb-2', 'CLBBBBBB', 30000),
      ],
      group_payment_requests: [{ group_code: 'GR111111', snapshot_ids: ['aaaa-1', 'bbbb-2'] }],
    })
    expect(await processTransfer(db, tx('GR111111', 100000, 'G1'))).toMatch(/^applied/)
    expect(db.tables.session_costs_snapshot.map((s) => s.status)).toEqual(['paid', 'paid'])
    expect(db.tables.unmatched_payments).toEqual([
      expect.objectContaining({
        transaction_id: 'G1-leftover',
        amount: 20000,
        reason: 'group_overpay',
      }),
    ])
    // retry: nothing is booked twice, no second leftover
    expect(await processTransfer(db, tx('GR111111', 100000, 'G1'))).toMatch(/^duplicate/)
    expect(db.tables.session_payments).toHaveLength(2)
    expect(db.tables.unmatched_payments).toHaveLength(1)
  })

  it('keeps the whole amount when the group is already paid', async () => {
    const db = fakeDb({
      session_costs_snapshot: [snap('aaaa-1', 'CLAAAAAA', 50000, 50000)],
      group_payment_requests: [{ group_code: 'GR111111', snapshot_ids: ['aaaa-1'] }],
    })
    await processTransfer(db, tx('GR111111', 50000, 'G2'))
    expect(db.tables.unmatched_payments).toEqual([
      expect.objectContaining({ transaction_id: 'G2-leftover', amount: 50000 }),
    ])
  })

  it('ignores outgoing transfers and bad amounts', async () => {
    const db = fakeDb({})
    expect(await processTransfer(db, { ...tx('CL123456', 1), transferType: 'out' })).toMatch(
      /^skip/,
    )
    expect(await processTransfer(db, tx('CL123456', 0))).toMatch(/^skip/)
    expect(db.tables.unmatched_payments).toHaveLength(0)
  })

  it('throws on a DB error so SePay retries', async () => {
    const db = fakeDb(
      { session_costs_snapshot: [snap('s1', 'CL123456', 100000)] },
      { failPaymentInsert: true },
    )
    await expect(processTransfer(db, tx('CL123456', 100000))).rejects.toMatchObject({
      message: 'boom',
    })
  })
})
