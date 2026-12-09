import { describe, it, expect, vi, beforeEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import { createRouter, createMemoryHistory } from 'vue-router'
import UnmatchedPaymentsView from '@/views/UnmatchedPaymentsView.vue'
import { useLangStore } from '@/stores/lang'

const h = vi.hoisted(() => ({
  items: [] as any[],
  candidates: [] as any[],
  rpcCalls: [] as any[],
  rpcError: null as any,
  confirm: true,
  toast: { error: vi.fn(), success: vi.fn(), info: vi.fn() },
}))

vi.mock('@/lib/supabase', () => ({
  supabase: {
    rpc: vi.fn((name: string, args?: any) => {
      h.rpcCalls.push([name, args])
      if (name === 'list_unmatched_payments') return Promise.resolve({ data: h.items, error: null })
      if (name === 'list_unmatched_candidates')
        return Promise.resolve({ data: h.candidates, error: null })
      return Promise.resolve({ data: null, error: h.rpcError })
    }),
  },
}))
vi.mock('vue-toastification', () => ({ useToast: () => h.toast }))
vi.mock('@/composables/useConfirm', () => ({
  confirmAction: vi.fn(() => Promise.resolve(h.confirm)),
}))

const t = (key: string, params?: Record<string, unknown>) => useLangStore().t(key, params as any)

const item = (over: Record<string, unknown> = {}) => ({
  id: 'u1',
  amount: 144000,
  content: 'CK tien san',
  reason: 'no_code',
  code: null,
  created_at: '2026-12-09T10:00:00.000Z',
  ...over,
})
const candidate = (over: Record<string, unknown> = {}) => ({
  snapshot_id: 's1',
  member_name: 'An Nguyen',
  session_title: 'Buổi tối Thứ Tư',
  session_start: '2026-12-02T11:00:00.000Z',
  remaining: 144000,
  exact_amount: true,
  name_hint: false,
  ...over,
})

async function mountView() {
  setActivePinia(createPinia())
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: '/', component: { template: '<div />' } },
      { path: '/unmatched-payments', component: { template: '<div />' } },
    ],
  })
  router.push('/unmatched-payments')
  await router.isReady()
  const w = mount(UnmatchedPaymentsView, { global: { plugins: [router] } })
  await flushPromises()
  return w
}

const buttonByText = (w: any, text: string) =>
  w.findAll('button').find((b: any) => b.text() === text)
const calls = (name: string) => h.rpcCalls.filter(([n]) => n === name)

beforeEach(() => {
  h.items = []
  h.candidates = []
  h.rpcCalls = []
  h.rpcError = null
  h.confirm = true
  h.toast.error.mockClear()
  h.toast.success.mockClear()
})

describe('UnmatchedPaymentsView', () => {
  it('shows the empty state when nothing is waiting', async () => {
    const w = await mountView()
    expect(w.text()).toContain(t('unmatched.empty'))
  })

  it('lists each transfer with amount, content and reason', async () => {
    h.items = [
      item(),
      item({ id: 'u2', reason: 'group_overpay', amount: 20000, content: 'GR111111' }),
    ]
    const w = await mountView()
    expect(w.text()).toContain('CK tien san')
    expect(w.text()).toContain(t('unmatched.reasonNoCode'))
    expect(w.text()).toContain(t('unmatched.reasonGroupOverpay'))
    expect(w.findAll('li').length).toBeGreaterThanOrEqual(2)
  })

  it('assigns a transfer to the chosen debt after confirming', async () => {
    h.items = [item()]
    h.candidates = [
      candidate(),
      candidate({ snapshot_id: 's2', member_name: 'Binh', exact_amount: false }),
    ]
    const w = await mountView()

    await buttonByText(w, t('unmatched.assign'))!.trigger('click')
    await flushPromises()
    expect(w.text()).toContain('An Nguyen')
    expect(w.text()).toContain(t('unmatched.exactAmount'))

    await buttonByText(w, t('unmatched.assignShort'))!.trigger('click')
    await flushPromises()

    expect(calls('assign_unmatched_payment')).toEqual([
      ['assign_unmatched_payment', { p_id: 'u1', p_snapshot_id: 's1' }],
    ])
    expect(h.toast.success).toHaveBeenCalledWith(t('unmatched.assigned'))
  })

  it('does nothing when the confirmation is cancelled', async () => {
    h.items = [item()]
    h.candidates = [candidate()]
    h.confirm = false
    const w = await mountView()
    await buttonByText(w, t('unmatched.assign'))!.trigger('click')
    await flushPromises()
    await buttonByText(w, t('unmatched.assignShort'))!.trigger('click')
    await flushPromises()
    expect(calls('assign_unmatched_payment')).toHaveLength(0)
  })

  it('dismisses a transfer after confirming', async () => {
    h.items = [item()]
    const w = await mountView()
    await buttonByText(w, t('unmatched.dismiss'))!.trigger('click')
    await flushPromises()
    expect(calls('dismiss_unmatched_payment')).toEqual([
      ['dismiss_unmatched_payment', { p_id: 'u1' }],
    ])
    expect(h.toast.success).toHaveBeenCalledWith(t('unmatched.dismissed'))
  })

  it('shows the server error when assigning fails', async () => {
    h.items = [item()]
    h.candidates = [candidate()]
    h.rpcError = { message: 'Giao dịch đã được xử lý' }
    const w = await mountView()
    await buttonByText(w, t('unmatched.assign'))!.trigger('click')
    await flushPromises()
    await buttonByText(w, t('unmatched.assignShort'))!.trigger('click')
    await flushPromises()
    expect(h.toast.error).toHaveBeenCalledWith('Giao dịch đã được xử lý')
    expect(h.toast.success).not.toHaveBeenCalled()
  })
})
