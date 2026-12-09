// Pure webhook logic (no Deno / network imports) so it can be unit tested with a fake client.
// Deployed together with index.ts as one Supabase Edge Function (see ../../README.md).

// eslint-disable-next-line @typescript-eslint/no-explicit-any
export type Db = any

export type Outcome = 'applied' | 'duplicate' | 'not_found'

export interface SepayTx {
  transferType?: string
  content?: string | null
  transferAmount?: number | string
  referenceCode?: string | null
  id?: string | number | null
}

const MAX_CODE_CANDIDATES = 5
const PAID_TOLERANCE = 1000 // same tolerance as check_qr_status
const PG_UNIQUE_VIOLATION = '23505'

/**
 * Payment codes found in a transfer content, left to right. Spaces and punctuation are dropped first so
 * "CL 123456" or "CL-123456" still match; every position is a candidate (overlapping), the caller keeps the first
 * one that exists in the DB.
 */
export function extractCodes(content: string): string[] {
  const norm = content.toUpperCase().replace(/[^A-Z0-9]/g, '')
  const found = [...norm.matchAll(/(?=((?:CL|GR)[A-Z0-9]{6}))/g)].map((m) => m[1] as string)
  return [...new Set(found)].slice(0, MAX_CODE_CANDIDATES)
}

const statusFor = (paid: number, final: number) =>
  paid >= final - PAID_TOLERANCE ? 'paid' : 'partial'

export async function storeUnmatched(
  db: Db,
  row: {
    transaction_id: string
    amount: number
    content: string
    reason: string
    code: string | null
  },
): Promise<void> {
  // Webhook retries must not create a second row: transaction_id is unique, duplicates are ignored.
  const { error } = await db
    .from('unmatched_payments')
    .upsert(row, { onConflict: 'transaction_id', ignoreDuplicates: true })
  if (error) throw error
}

export async function applySingle(
  db: Db,
  code: string,
  amount: number,
  tid: string,
  raw: string,
): Promise<Outcome> {
  const { data: snapshot } = await db
    .from('session_costs_snapshot')
    .select('*')
    .eq('payment_code', code)
    .maybeSingle()
  if (!snapshot) return 'not_found'

  const { error } = await db.from('session_payments').insert({
    snapshot_id: snapshot.id,
    amount,
    transaction_id: tid,
    raw_content: raw,
    payment_method: 'transfer',
  })
  if (error) {
    if (error.code === PG_UNIQUE_VIOLATION) return 'duplicate' // SePay retry of a transfer we already booked
    throw error // let SePay retry
  }

  const totalPaid = Number(snapshot.paid_amount || 0) + amount
  await db
    .from('session_costs_snapshot')
    .update({ paid_amount: totalPaid, status: statusFor(totalPaid, Number(snapshot.final_amount)) })
    .eq('id', snapshot.id)
  return 'applied'
}

export async function applyGroup(
  db: Db,
  code: string,
  amount: number,
  tid: string,
  raw: string,
): Promise<Outcome> {
  const { data: groupReq } = await db
    .from('group_payment_requests')
    .select('*')
    .eq('group_code', code)
    .maybeSingle()
  if (!groupReq) return 'not_found'

  // A retry of a transfer we already booked: its per-snapshot rows exist (ids are `${tid}-xxxx`).
  const { data: already } = await db
    .from('session_payments')
    .select('id')
    .like('transaction_id', `${tid}-%`)
    .limit(1)
  if (already && already.length > 0) return 'duplicate'

  const { data: snapshots } = await db
    .from('session_costs_snapshot')
    .select('*')
    .in('id', groupReq.snapshot_ids)
  let remaining = amount

  for (const snap of snapshots || []) {
    if (remaining <= 0) break
    const debt = Number(snap.final_amount) - Number(snap.paid_amount)
    if (debt <= 0) continue

    const pay = Math.min(remaining, debt)
    await db.from('session_payments').insert({
      snapshot_id: snap.id,
      amount: pay,
      transaction_id: `${tid}-${String(snap.id).substring(0, 4)}`,
      raw_content: raw,
      note: `Group ${code}`,
      payment_method: 'transfer',
    })

    const newPaid = Number(snap.paid_amount) + pay
    await db
      .from('session_costs_snapshot')
      .update({ paid_amount: newPaid, status: statusFor(newPaid, Number(snap.final_amount)) })
      .eq('id', snap.id)
    remaining -= pay
  }

  // Money that fits no debt (group already paid, or over-paid) is kept for the admin instead of vanishing.
  if (remaining > 0) {
    await storeUnmatched(db, {
      transaction_id: `${tid}-leftover`,
      amount: remaining,
      content: raw,
      reason: 'group_overpay',
      code,
    })
  }
  return 'applied'
}

/** Handles one SePay transaction. Returns a short log line. Throws on DB errors so the webhook answers 5xx and SePay retries. */
export async function processTransfer(db: Db, tx: SepayTx): Promise<string> {
  if (tx.transferType !== 'in') return 'skip: not an incoming transfer'

  const content = String(tx.content ?? '')
  const amount = Number(tx.transferAmount)
  const tid = String(tx.referenceCode || tx.id)
  if (!Number.isFinite(amount) || amount <= 0) return `skip: bad amount ${tx.transferAmount}`

  const codes = extractCodes(content)
  for (const code of codes) {
    const outcome = code.startsWith('GR')
      ? await applyGroup(db, code, amount, tid, content)
      : await applySingle(db, code, amount, tid, content)
    if (outcome !== 'not_found') return `${outcome}: ${code} ${amount}`
  }

  await storeUnmatched(db, {
    transaction_id: tid,
    amount,
    content,
    reason: codes.length > 0 ? 'code_not_found' : 'no_code',
    code: codes[0] ?? null,
  })
  return `unmatched: ${amount} "${content}"`
}
