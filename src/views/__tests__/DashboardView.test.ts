import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import { createRouter, createMemoryHistory } from 'vue-router'
import DashboardView from '@/views/DashboardView.vue'
import { useAuthStore } from '@/stores/auth'
import { useLangStore } from '@/stores/lang'

const h = vi.hoisted(() => ({
  sessions: { data: [], error: null } as any,
  members: {
    data: [
      { id: 'p', display_name: 'Phát' },
      { id: 'c', display_name: 'Châu' },
      { id: 'a', display_name: 'An' },
    ],
    error: null,
  } as any,
  calls: [] as { fn: string; args: any }[],
  toast: { error: vi.fn(), success: vi.fn(), info: vi.fn() },
}))

vi.mock('@/lib/supabase', () => ({
  supabase: {
    rpc: (fn: string, args: any) => {
      h.calls.push({ fn, args })
      return Promise.resolve(fn === 'list_members' ? h.members : h.sessions)
    },
  },
}))
vi.mock('vue-toastification', () => ({ useToast: () => h.toast }))

const t = (key: string, params?: Record<string, unknown>) => useLangStore().t(key, params as any)

const row = (i: number, total: number, status = 'done') => ({
  id: `s${i}`,
  title: `Buổi ${i}`,
  start_time: '2026-09-14T11:00:00Z',
  end_time: '2026-09-14T13:00:00Z',
  session_date: '2026-09-14',
  status,
  total_registrations: 4,
  total_intervals: 2,
  status_rank: 2,
  total_count: total,
})
const listCalls = () => h.calls.filter((c) => c.fn === 'list_sessions')
const lastList = () => listCalls().at(-1)!.args

async function mountDashboard(who: boolean | 'guest', url = '/sessions') {
  setActivePinia(createPinia())
  const authStore = useAuthStore()
  if (who !== 'guest') {
    authStore.profile = who
      ? { id: 'a1', role: 'admin', display_name: 'Admin' }
      : { id: 'm1', role: 'member', display_name: 'Member' }
  }
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: '/:p(.*)*', component: { template: '<div />' } }],
  })
  router.push(url)
  await router.isReady()
  const w = mount(DashboardView, { global: { plugins: [router] } })
  await flushPromises()
  await flushPromises()
  return { w, router }
}
const settle = async () => {
  await vi.advanceTimersByTimeAsync(350)
  await flushPromises()
}

beforeEach(() => {
  vi.useFakeTimers()
  h.sessions = { data: [], error: null }
  h.calls = []
  h.toast.error.mockReset()
})
afterEach(() => {
  vi.useRealTimers()
  vi.restoreAllMocks()
})

describe('DashboardView session list', () => {
  it('requests finalized statuses for non-admin and guest, every status for admin', async () => {
    await mountDashboard(false)
    expect(lastList().p_status).toEqual(['waiting_for_payment', 'done'])
    await mountDashboard(true)
    expect(lastList().p_status).toEqual(['open', 'waiting_for_payment', 'done', 'cancelled'])
    await mountDashboard('guest')
    expect(lastList().p_status).toEqual(['waiting_for_payment', 'done'])
  })

  it('first load: page 1 (offset 0, 18 rows), the app time zone, the total in the header', async () => {
    h.sessions = { data: [row(1, 40), row(2, 40)], error: null }
    const { w } = await mountDashboard(true)
    expect(lastList()).toMatchObject({
      p_limit: 18,
      p_offset: 0,
      p_sort: 'status',
      p_member_ids: null,
      p_tz: 'Asia/Ho_Chi_Minh',
    })
    expect(w.get('[data-testid="result-count"]').text()).toBe(
      t('dashboard.resultCount', { count: 40 }),
    )
    expect(w.findAll('a[href^="/session/"]')).toHaveLength(2)
  })

  it('load more asks for the next offset, appends the rows and hides the button at the end', async () => {
    h.sessions = { data: Array.from({ length: 18 }, (_, i) => row(i, 20)), error: null }
    const { w } = await mountDashboard(true)
    const more = () => w.find('[data-ds="Load More"] button')
    expect(more().text()).toContain('(2)')
    h.sessions = { data: [row(18, 20), row(19, 20)], error: null }
    await more().trigger('click')
    await flushPromises()
    expect(lastList().p_offset).toBe(18)
    expect(w.findAll('a[href^="/session/"]')).toHaveLength(20)
    expect(w.find('[data-ds="Load More"]').exists()).toBe(false)
  })

  it('a failed load more keeps the rows and shows a retry', async () => {
    h.sessions = { data: Array.from({ length: 18 }, (_, i) => row(i, 20)), error: null }
    const { w } = await mountDashboard(true)
    vi.spyOn(console, 'error').mockImplementation(() => {})
    h.sessions = { data: null, error: { message: 'x' } }
    await w.get('[data-ds="Load More"] button').trigger('click')
    await flushPromises()
    expect(w.findAll('a[href^="/session/"]')).toHaveLength(18)
    expect(w.get('[data-ds="Load More"]').text()).toContain(t('dashboard.loadMoreError'))
  })

  it('filtering by several people sends them all (OR) and puts them in the URL; Clear filters resets', async () => {
    const { w, router } = await mountDashboard(true)
    await w.get('[data-testid="filters-toggle"]').trigger('click')
    await w.get('[data-testid="combo-trigger"]').trigger('click')
    const boxes = () => w.findAll('[data-testid="combo-option"] input')
    await boxes()[0]!.setValue(true)
    await boxes()[1]!.setValue(true)
    await settle()
    expect(lastList().p_member_ids).toHaveLength(2)
    expect(String(router.currentRoute.value.query.people).split(',')).toHaveLength(2)
    expect(w.get('[data-testid="filters-count"]').text()).toBe('1')

    await w.get('[data-testid="clear-filters"]').trigger('click')
    await settle()
    expect(lastList().p_member_ids).toBeNull()
    expect(router.currentRoute.value.query.people).toBeUndefined()
  })

  it('date range, sort and status go to the server; an inverted range is refused without a request', async () => {
    const { w } = await mountDashboard(true)
    await w.get('[data-testid="filters-toggle"]').trigger('click')
    await w
      .get('[data-testid="date-from"] input, input[data-testid="date-from"]')
      .setValue('2026-09-01')
    await w
      .get('[data-testid="date-to"] input, input[data-testid="date-to"]')
      .setValue('2026-09-30')
    await w.get('select[data-testid="sort-select"]').setValue('oldest')
    await w.findAll('[data-ds="Filter Chip"]')[2]!.trigger('click') // waiting_for_payment
    await settle()
    expect(lastList()).toMatchObject({
      p_from: '2026-09-01',
      p_to: '2026-09-30',
      p_sort: 'oldest',
      p_status: ['waiting_for_payment'],
    })
    const before = listCalls().length
    await w
      .get('[data-testid="date-from"] input, input[data-testid="date-from"]')
      .setValue('2026-10-15')
    await settle()
    expect(w.find('[data-testid="date-range-error"]').exists()).toBe(true)
    expect(listCalls().length).toBe(before)
  })

  it('filters are read from the URL on load', async () => {
    await mountDashboard(true, '/sessions?q=cl&people=p,c&from=2026-09-01&sort=newest&status=done')
    expect(lastList()).toMatchObject({
      p_query: 'cl',
      p_member_ids: ['p', 'c'],
      p_from: '2026-09-01',
      p_sort: 'newest',
      p_status: ['done'],
    })
  })

  it('a status the viewer may not see in the URL is ignored', async () => {
    await mountDashboard('guest', '/sessions?status=open')
    expect(lastList().p_status).toEqual(['waiting_for_payment', 'done'])
  })

  it('no rows: the empty state differs with and without filters; a load error shows an alert', async () => {
    const { w } = await mountDashboard(true)
    expect(w.get('[data-ds="Empty State"]').text()).toBe(t('dashboard.noSessions'))
    await w.get('input[type="search"]').setValue('zzz')
    await settle()
    expect(w.get('[data-ds="Empty State"]').text()).toBe(t('dashboard.noMatches'))
    vi.spyOn(console, 'error').mockImplementation(() => {})
    h.sessions = { data: null, error: { message: 'x' } }
    await w.get('input[type="search"]').setValue('boom')
    await settle()
    expect(w.get('[data-ds="Alert"]').text()).toContain(t('dashboard.loadError'))
    expect(h.toast.error).toHaveBeenCalledWith(t('dashboard.loadError'))
  })

  it('changing a filter keeps the rows on screen (dimmed) instead of a skeleton until the answer arrives', async () => {
    h.sessions = { data: [row(1, 1), row(2, 1)], error: null }
    const { w } = await mountDashboard(true)
    expect(w.findAll('a[href^="/session/"]')).toHaveLength(2)
    h.sessions = new Promise(() => {}) as never // next request never answers
    await w.get('input[type="search"]').setValue('x')
    await settle()
    expect(w.findAll('a[href^="/session/"]')).toHaveLength(2)
    expect(w.find('[data-ds="Session Card Skeleton"]').exists()).toBe(false)
    expect(w.find('[aria-busy="true"].opacity-60').exists()).toBe(true)
  })
})
