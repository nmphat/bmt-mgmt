import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import { createRouter, createMemoryHistory } from 'vue-router'
import HomePage from '@/views/HomePage.vue'
import HomeDebtTable from '@/components/HomeDebtTable.vue'
import { useLangStore } from '@/stores/lang'

// RPC mock keyed by function name: debts and unpaid snapshots have their own queued result; every call is recorded
// for exact argument assertions; anything else (create_group_payment) goes to `h.rpc`.
const h = vi.hoisted(() => ({
  debts: { data: [], error: null } as any,
  unpaid: { data: [], error: null } as any,
  // the one-round-trip RPC: by default the database does not have it yet (PGRST202), so the two older RPCs are used
  combined: { data: null, error: { code: 'PGRST202', message: 'not found' } } as any,
  calls: [] as { fn: string; args: any }[],
  rpc: vi.fn(),
  toast: { error: vi.fn(), success: vi.fn(), info: vi.fn() },
}))

vi.mock('@/lib/supabase', () => ({
  supabase: {
    rpc: (fn: string, args: any) => {
      h.calls.push({ fn, args })
      if (fn === 'list_member_debts') return Promise.resolve(h.debts)
      if (fn === 'create_group_payment_for_members') return Promise.resolve(h.combined)
      if (fn === 'list_unpaid_snapshots') return Promise.resolve(h.unpaid)
      if (fn === 'list_bank_configs') return Promise.resolve({ data: [], error: null }) // prefetch, not under test
      return h.rpc(fn, args)
    },
  },
}))
vi.mock('vue-toastification', () => ({ useToast: () => h.toast }))

const t = (key: string, params?: Record<string, unknown>) => useLangStore().t(key, params as any)

const debtCalls = () => h.calls.filter((c) => c.fn === 'list_member_debts')

async function mountHome() {
  setActivePinia(createPinia())
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: '/', component: { template: '<div />' } },
      { path: '/member/:id', component: { template: '<div />' } },
    ],
  })
  router.push('/')
  await router.isReady()
  const w = mount(HomePage, {
    global: {
      plugins: [router],
      stubs: { PaymentQRModal: true, CashPaymentModal: true },
    },
  })
  await flushPromises()
  return { w }
}

describe('HomePage (I/O matrix)', () => {
  beforeEach(() => {
    sessionStorage.clear()
    h.debts = { data: [], error: null }
    h.unpaid = { data: [], error: null }
    h.combined = { data: null, error: { code: 'PGRST202', message: 'not found' } }
    h.calls = []
    h.rpc.mockReset()
    h.toast.error.mockReset()
    h.toast.info.mockReset()
  })
  afterEach(() => vi.restoreAllMocks())

  // Row: Home fetch
  it('fetch: one list_member_debts call (page 1, 20 rows); a search sends the term and restarts at page 1', async () => {
    const { w } = await mountHome()
    expect(debtCalls()).toEqual([
      { fn: 'list_member_debts', args: { p_search: null, p_limit: 20, p_offset: 0 } },
    ])
    h.calls = []
    w.getComponent(HomeDebtTable).vm.$emit('update:search', ' an ')
    await flushPromises()
    expect(debtCalls()).toEqual([
      { fn: 'list_member_debts', args: { p_search: 'an', p_limit: 20, p_offset: 0 } },
    ])
  })

  it('load more: asks for the next offset and appends; a failed load more keeps the page counter honest', async () => {
    const row = (i: number) => ({
      member_id: `m${i}`,
      display_name: `M${i}`,
      unpaid_session_count: 1,
      total_debt: 1000,
      total_count: 25,
    })
    h.debts = { data: Array.from({ length: 20 }, (_, i) => row(i)), error: null }
    const { w } = await mountHome()
    h.calls = []
    h.debts = { data: null, error: { message: 'x' } }
    vi.spyOn(console, 'error').mockImplementation(() => {})
    w.getComponent(HomeDebtTable).vm.$emit('load-more')
    await flushPromises()
    expect(debtCalls()[0]!.args.p_offset).toBe(20)
    h.calls = []
    h.debts = { data: Array.from({ length: 5 }, (_, i) => row(20 + i)), error: null }
    w.getComponent(HomeDebtTable).vm.$emit('load-more')
    await flushPromises()
    expect(debtCalls()[0]!.args.p_offset).toBe(20) // retried the SAME page, not page 3
    expect(w.getComponent(HomeDebtTable).props('members')).toHaveLength(25)
  })

  it('fetch error: Alert Danger with debt.errorState and toast.error', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {})
    h.debts = { data: null, error: { message: 'x' } }
    const { w } = await mountHome()
    const alert = w.get('[data-ds="Alert"]')
    expect(alert.attributes('data-ds-tone')).toBe('Danger')
    expect(alert.text()).toBe(t('debt.errorState'))
    expect(h.toast.error).toHaveBeenCalledWith(t('debt.errorState'))
  })

  // Row: Home header
  it('header: Page Header Title with debt.title as h1', async () => {
    const { w } = await mountHome()
    const header = w.get('[data-ds="Page Header"]')
    expect(header.attributes('data-ds-layout')).toBe('Title')
    expect(header.classes()).toContain('mb-6')
    expect(header.get('h1').text()).toBe(t('debt.title'))
  })

  // Row: Pay single (HomePage)
  it('pay single: unpaid snapshots of the member, then create_group_payment with their ids', async () => {
    const { w } = await mountHome()
    h.calls = []
    h.unpaid = {
      data: [
        { snapshot_id: 's1', member_id: 'm1', member_name: 'an', remaining_amount: 30000 },
        { snapshot_id: 's2', member_id: 'm1', member_name: 'an', remaining_amount: 24000 },
      ],
      error: null,
    }
    h.rpc.mockResolvedValue({ data: { group_code: 'G1', total_amount: 54000 }, error: null })
    w.getComponent(HomeDebtTable).vm.$emit('pay-single', 'm1')
    await flushPromises()
    // the one-round-trip RPC is tried first; without it on the database the older pair follows
    expect(h.calls[0].fn).toBe('create_group_payment_for_members')
    expect(h.calls[1]).toEqual({ fn: 'list_unpaid_snapshots', args: { p_member_ids: ['m1'] } })
    expect(h.rpc).toHaveBeenCalledTimes(1)
    expect(h.rpc).toHaveBeenCalledWith('create_group_payment', { p_snapshot_ids: ['s1', 's2'] })
  })

  it('pay single with no unpaid rows: toast.info(debt.noDebt), rpc not called', async () => {
    const { w } = await mountHome()
    h.unpaid = { data: [], error: null }
    w.getComponent(HomeDebtTable).vm.$emit('pay-single', 'm1')
    await flushPromises()
    expect(h.toast.info).toHaveBeenCalledWith(t('debt.noDebt'))
    expect(h.rpc).not.toHaveBeenCalled()
  })

  it('one round trip when the database has create_group_payment_for_members', async () => {
    const { w } = await mountHome()
    h.calls = []
    h.combined = {
      data: {
        group_code: 'G9',
        total_amount: 54000,
        snapshot_ids: ['s1'],
        members: [{ name: 'an', amount: 54000 }],
      },
      error: null,
    }
    w.getComponent(HomeDebtTable).vm.$emit('pay-single', 'm1')
    await flushPromises()
    expect(h.calls).toEqual([
      { fn: 'create_group_payment_for_members', args: { p_member_ids: ['m1'] } },
    ])
    expect(w.findComponent({ name: 'PaymentQRModal' }).attributes('group-data')).toBeDefined()
  })

  it('the combined RPC answers null when nothing is owed: sheet closes, noDebt toast', async () => {
    const { w } = await mountHome()
    h.combined = { data: null, error: null }
    w.getComponent(HomeDebtTable).vm.$emit('pay-single', 'm1')
    await flushPromises()
    expect(h.toast.info).toHaveBeenCalledWith(t('debt.noDebt'))
    expect(w.findComponent({ name: 'PaymentQRModal' }).exists()).toBe(false)
  })

  it('a real error from the combined RPC is shown, not hidden behind the fallback', async () => {
    const { w } = await mountHome()
    h.combined = { data: null, error: { code: '42501', message: 'denied' } }
    w.getComponent(HomeDebtTable).vm.$emit('pay-single', 'm1')
    await flushPromises()
    expect(h.toast.error).toHaveBeenCalledWith('denied')
    expect(h.calls.some((c) => c.fn === 'list_unpaid_snapshots')).toBe(false)
  })

  it('creates nothing ahead of time for members nobody aims at', async () => {
    h.debts = {
      data: [
        {
          member_id: 'm1',
          display_name: 'An',
          total_debt: 54000,
          unpaid_session_count: 1,
          total_count: 1,
        },
      ],
      error: null,
    }
    await mountHome()
    await flushPromises()
    expect(h.calls.some((c) => c.fn === 'create_group_payment_for_members')).toBe(false)
  })

  it('pay-intent warms that member only, and the tap reuses it (no second RPC)', async () => {
    h.combined = {
      data: { group_code: 'G1', total_amount: 54000, snapshot_ids: ['s1'], members: [] },
      error: null,
    }
    const { w } = await mountHome()
    const table = w.getComponent(HomeDebtTable)
    table.vm.$emit('pay-intent', 'm1')
    table.vm.$emit('pay-intent', 'm1') // pointerenter + pointerdown: still one request
    await flushPromises()
    expect(h.calls.filter((c) => c.fn === 'create_group_payment_for_members')).toHaveLength(1)

    h.calls = []
    table.vm.$emit('pay-single', 'm1')
    await flushPromises()
    expect(h.calls.filter((c) => c.fn === 'create_group_payment_for_members')).toHaveLength(0)
    expect(w.findComponent({ name: 'PaymentQRModal' }).attributes('group-data')).toBeDefined()
  })

  it('a group being picked is warmed once the picking pauses, not on every tick', async () => {
    vi.useFakeTimers()
    try {
      const { w } = await mountHome()
      h.calls = []
      h.combined = {
        data: { group_code: 'G2', total_amount: 90000, snapshot_ids: ['s1', 's2'], members: [] },
        error: null,
      }
      const table = w.getComponent(HomeDebtTable)
      table.vm.$emit('selection-change', ['m1'])
      table.vm.$emit('selection-change', ['m1', 'm2'])
      table.vm.$emit('selection-change', ['m1', 'm2', 'm3'])
      await vi.advanceTimersByTimeAsync(499)
      expect(h.calls).toHaveLength(0)
      await vi.advanceTimersByTimeAsync(2)
      expect(h.calls.map((c) => c.args.p_member_ids)).toEqual([['m1', 'm2', 'm3']])
    } finally {
      vi.useRealTimers()
    }
  })

  it('warms the bank account once the debt list is loaded', async () => {
    await mountHome()
    expect(h.calls.some((c) => c.fn === 'list_bank_configs')).toBe(true)
  })

  it('tap on QR: the sheet opens at once (loading) and fills in when the payment is ready', async () => {
    const { w } = await mountHome()
    let resolveUnpaid!: (v: any) => void
    h.unpaid = new Promise((r) => (resolveUnpaid = r)) as any
    h.rpc.mockResolvedValue({ data: { group_code: 'G1', total_amount: 54000 }, error: null })
    w.getComponent(HomeDebtTable).vm.$emit('pay-single', 'm1')
    await flushPromises()
    const modal = () => w.findComponent({ name: 'PaymentQRModal' })
    expect(modal().exists()).toBe(true)
    // The stub only mirrors attributes: `loading` is set and no group-data is passed yet.
    expect(modal().attributes('loading')).toBe('true')
    expect(modal().attributes('group-data')).toBeUndefined()

    resolveUnpaid({
      data: [{ snapshot_id: 's1', member_id: 'm1', member_name: 'an', remaining_amount: 54000 }],
      error: null,
    })
    await flushPromises()
    expect(modal().attributes('loading')).toBe('false')
    expect(modal().attributes('group-data')).toBeDefined()
  })

  it('reopens the sheet after the page was left for a bank app and came back (reload)', async () => {
    h.combined = {
      data: { group_code: 'G1', total_amount: 54000, snapshot_ids: ['s1'], members: [] },
      error: null,
    }
    const { w } = await mountHome()
    w.getComponent(HomeDebtTable).vm.$emit('pay-single', 'm1')
    await flushPromises()
    // no unmount: the page was unloaded by the deeplink. A fresh mount is the page coming back.
    const { w: back } = await mountHome()
    expect(back.findComponent({ name: 'PaymentQRModal' }).exists()).toBe(true)
    // closing it forgets it
    back.findComponent({ name: 'PaymentQRModal' }).vm.$emit('close')
    await flushPromises()
    const { w: again } = await mountHome()
    expect(again.findComponent({ name: 'PaymentQRModal' }).exists()).toBe(false)
  })

  it('the early sheet closes again when there is nothing to pay or the RPC fails', async () => {
    const { w } = await mountHome()
    h.unpaid = { data: [], error: null }
    w.getComponent(HomeDebtTable).vm.$emit('pay-single', 'm1')
    await flushPromises()
    expect(w.findComponent({ name: 'PaymentQRModal' }).exists()).toBe(false)

    h.unpaid = { data: null, error: { message: 'boom' } }
    w.getComponent(HomeDebtTable).vm.$emit('pay-single', 'm2') // m1 is cached as "nothing owed"
    await flushPromises()
    expect(w.findComponent({ name: 'PaymentQRModal' }).exists()).toBe(false)
    expect(h.toast.error).toHaveBeenCalled()
  })
})
