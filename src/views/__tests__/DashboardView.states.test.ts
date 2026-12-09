import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import { createRouter, createMemoryHistory } from 'vue-router'
import DashboardView from '@/views/DashboardView.vue'
import { useAuthStore } from '@/stores/auth'
import { useLangStore } from '@/stores/lang'

// Result of the next RPC call; a pending promise keeps the view loading.
let nextResult: Promise<{ data: unknown; error: unknown }>

const rpc = vi.fn((_name: string, _args: Record<string, unknown>) => ({
  then: (resolve: any, reject: any) => nextResult.then(resolve, reject),
}))

vi.mock('@/lib/supabase', () => ({ supabase: { rpc: (n: string, a: any) => rpc(n, a) } }))

vi.mock('vue-toastification', () => ({
  useToast: () => ({ error: vi.fn(), success: vi.fn() }),
}))

const session = (id: string, status: string) => ({
  id,
  title: `Buổi ${id}`,
  status,
  session_date: '2026-09-14T11:00:00Z',
  total_intervals: 4,
  total_registrations: 8,
})

async function mountDashboard(isAdmin: boolean) {
  setActivePinia(createPinia())
  const authStore = useAuthStore()
  authStore.profile = isAdmin
    ? { id: 'a1', role: 'admin', display_name: 'Admin' }
    : ({ id: 'm1', role: 'member', display_name: 'Member' } as any)
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: '/:p(.*)*', component: { template: '<div />' } }],
  })
  router.push('/sessions')
  await router.isReady()
  const w = mount(DashboardView, { global: { plugins: [router] } })
  await flushPromises()
  return w
}

describe('DashboardView (I/O matrix: Sessions admin)', () => {
  beforeEach(() => {
    nextResult = Promise.resolve({ data: [], error: null })
  })

  it('admin: a Button Primary Default links to /create-session?from=sessions with a Plus icon', async () => {
    const w = await mountDashboard(true)
    const btn = w.get('a[data-ds="Button"]')
    expect(btn.attributes('href')).toBe('/create-session?from=sessions')
    expect(btn.attributes('data-ds-style')).toBe('Primary')
    expect(btn.attributes('data-ds-size')).toBe('Default')
    expect(btn.find('svg.lucide-plus').exists()).toBe(true)
  })

  it('non-admin: the create Button is absent', async () => {
    const w = await mountDashboard(false)
    expect(w.find('[data-ds="Button"]').exists()).toBe(false)
    expect(w.find('a[href="/create-session?from=sessions"]').exists()).toBe(false)
  })
})

describe('DashboardView (I/O matrix: Sessions states)', () => {
  it('loading: skeleton cards after 150 ms, never the empty state, no spinner', async () => {
    vi.useFakeTimers()
    try {
      nextResult = new Promise(() => {})
      const w = await mountDashboard(true)
      expect(w.find('[data-ds="Session Card Skeleton"]').exists()).toBe(false)
      expect(w.find('[data-ds="Empty State"]').exists()).toBe(false)
      await vi.advanceTimersByTimeAsync(160)
      expect(w.findAll('[data-ds="Session Card Skeleton"]')).toHaveLength(6)
      expect(w.find('[data-ds="Spinner"]').exists()).toBe(false)
      expect(w.find('[data-ds="Empty State"]').exists()).toBe(false)
      expect(w.find('[data-ds="Session Status Badge"]').exists()).toBe(false)
    } finally {
      vi.useRealTimers()
    }
  })

  it('error: Alert Danger Box, with the empty state below it as today', async () => {
    nextResult = Promise.resolve({ data: null, error: new Error('boom') })
    const w = await mountDashboard(true)
    const alert = w.get('[data-ds="Alert"]')
    expect(alert.attributes('data-ds-tone')).toBe('Danger')
    expect(alert.attributes('data-ds-style')).toBe('Box')
    expect(alert.attributes('role')).toBe('alert')
    expect(alert.text()).toBe(useLangStore().t('dashboard.loadError'))
    expect(w.find('[data-ds="Spinner"]').exists()).toBe(false)
    // the error block is its own v-if; the loading/empty/list chain still runs
    expect(w.find('[data-ds="Empty State"]').exists()).toBe(true)
  })

  it('empty: Empty State Card', async () => {
    nextResult = Promise.resolve({ data: [], error: null })
    const w = await mountDashboard(true)
    const empty = w.get('[data-ds="Empty State"]')
    expect(empty.attributes('data-ds-style')).toBe('Card')
    expect(w.find('[data-ds="Alert"]').exists()).toBe(false)
    expect(w.find('[data-ds="Spinner"]').exists()).toBe(false)
  })

  it('list: Session Cards with a Session Status Badge each', async () => {
    nextResult = Promise.resolve({
      data: [session('s1', 'open'), session('s2', 'done')],
      error: null,
    })
    const w = await mountDashboard(true)
    const cards = w.findAll('a[href^="/session/"]')
    expect(cards).toHaveLength(2)
    expect(cards[0]!.attributes('href')).toBe('/session/s1')
    for (const card of cards) {
      expect(card.find('[data-ds="Session Status Badge"]').exists()).toBe(true)
    }
    expect(w.find('[data-ds="Empty State"]').exists()).toBe(false)
    expect(w.find('[data-ds="Spinner"]').exists()).toBe(false)
  })
})

describe('DashboardView (status filter chips)', () => {
  const chips = (w: Awaited<ReturnType<typeof mountDashboard>>) =>
    w.findAll('[data-ds="Filter Chip"]')
  const listCalls = () => rpc.mock.calls.filter((c) => c[0] === 'list_sessions')

  beforeEach(() => {
    rpc.mockClear()
    vi.useFakeTimers()
  })
  afterEach(() => vi.useRealTimers())

  it('admin: loads through list_sessions with every status and shows All plus one chip per status', async () => {
    nextResult = Promise.resolve({
      data: [session('s1', 'open'), session('s2', 'done'), session('s3', 'done')],
      error: null,
    })
    const w = await mountDashboard(true)
    expect(listCalls()[0]![1]).toMatchObject({
      p_query: null,
      p_status: ['open', 'waiting_for_payment', 'done', 'cancelled'],
      p_limit: 18,
      p_offset: 0,
    })
    expect(chips(w).map((c) => c.text())).toEqual([
      'Tất cả',
      'Đang mở',
      'Chờ thu',
      'Hoàn tất',
      'Đã hủy',
    ])
    expect(chips(w)[0]!.attributes('aria-pressed')).toBe('true')
  })

  it('non-admin: only Waiting and Done are requested and offered', async () => {
    nextResult = Promise.resolve({ data: [], error: null })
    const w = await mountDashboard(false)
    expect(listCalls()[0]![1]).toMatchObject({ p_status: ['waiting_for_payment', 'done'] })
    expect(chips(w).map((c) => c.text())).toEqual(['Tất cả', 'Chờ thu', 'Hoàn tất'])
  })

  it('a chip asks the server for that status only; All asks for every allowed status again', async () => {
    nextResult = Promise.resolve({
      data: [session('s1', 'open'), session('s2', 'done')],
      error: null,
    })
    const w = await mountDashboard(true)
    await chips(w)[3]!.trigger('click')
    await vi.advanceTimersByTimeAsync(350)
    await flushPromises()
    expect(chips(w)[3]!.attributes('aria-pressed')).toBe('true')
    expect(listCalls().at(-1)![1]).toMatchObject({ p_status: ['done'], p_offset: 0 })
    await chips(w)[0]!.trigger('click')
    await vi.advanceTimersByTimeAsync(350)
    await flushPromises()
    expect(listCalls().at(-1)![1]).toMatchObject({
      p_status: ['open', 'waiting_for_payment', 'done', 'cancelled'],
    })
  })

  it('shows the no-match message when the chosen status has no sessions', async () => {
    nextResult = Promise.resolve({ data: [session('s1', 'open')], error: null })
    const w = await mountDashboard(true)
    nextResult = Promise.resolve({ data: [], error: null })
    await chips(w)[4]!.trigger('click')
    await vi.advanceTimersByTimeAsync(350)
    await flushPromises()
    expect(w.get('[data-ds="Empty State"]').text()).toBe(useLangStore().t('dashboard.noMatches'))
  })
})

describe('DashboardView (I/O matrix: Status map)', () => {
  it.each([
    ['open', 'Open', 'Info', 'Đang mở'],
    ['waiting_for_payment', 'Waiting For Payment', 'Warning', 'Chờ thu'],
    ['done', 'Done', 'Success', 'Hoàn tất'],
    ['cancelled', 'Cancelled', 'Neutral', 'Đã hủy'],
    ['something_else', 'Cancelled', 'Neutral', 'Đã hủy'],
  ])('%s -> %s', async (db, ds, tone, label) => {
    nextResult = Promise.resolve({ data: [session('s1', db)], error: null })
    const w = await mountDashboard(true)
    const badge = w.get('[data-ds="Session Status Badge"]')
    expect(badge.attributes('data-ds-status')).toBe(ds)
    expect(badge.get('[data-ds="Badge"]').attributes('data-ds-tone')).toBe(tone)
    expect(badge.text()).toBe(label)
  })
})
