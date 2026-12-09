import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import { createRouter, createMemoryHistory } from 'vue-router'
import ProfileView from '@/views/ProfileView.vue'
import { useAuthStore } from '@/stores/auth'
import { useLangStore } from '@/stores/lang'
import { formatCurrency } from '@/utils/formatters'

const confirmMock = vi.hoisted(() => vi.fn())
vi.mock('@/composables/useConfirm', () => ({
  confirmAction: (...a: unknown[]) => confirmMock(...a),
}))

const h = vi.hoisted(() => ({
  debt: null as unknown as Promise<{ data: unknown }>,
}))

vi.mock('@/lib/supabase', () => ({
  supabase: { rpc: vi.fn(() => h.debt), auth: { signOut: vi.fn() } },
}))

type Who = 'guest' | 'admin' | 'member'

async function mountProfile(who: Who) {
  setActivePinia(createPinia())
  const auth = useAuthStore()
  if (who !== 'guest') {
    auth.user = { id: 'u1', email: 'an@club.vn' } as any
    auth.profile = { id: 'm1', role: who, display_name: 'an Nguyen' }
  }
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: '/:p(.*)*', component: { template: '<div />' } }],
  })
  router.push('/profile')
  await router.isReady()
  const push = vi.spyOn(router, 'push')
  const w = mount(ProfileView, { global: { plugins: [router] } })
  await flushPromises()
  return { w, auth, push }
}

type W = Awaited<ReturnType<typeof mountProfile>>['w']
const t = (key: string, params?: Record<string, unknown>) => useLangStore().t(key, params as any)
const buttonByText = (w: W, text: string) => w.findAll('button').find((b) => b.text() === text)!
const debtCard = (w: W) => w.findAll('[data-ds="Section Header"]')[0]!.element.parentElement!

describe('ProfileView (I/O matrix)', () => {
  beforeEach(() => {
    h.debt = Promise.resolve({ data: [{ total_debt: 0, unpaid_session_count: 0 }] })
  })
  afterEach(() => vi.restoreAllMocks())

  it('guest: Empty State with User icon, guestPrompt and a Button Large Primary link to /login', async () => {
    const { w } = await mountProfile('guest')
    const empty = w.get('[data-ds="Empty State"]')
    expect(empty.attributes('data-ds-style')).toBe('Plain')
    expect(empty.attributes('data-ds-align')).toBe('Center')
    expect(empty.find('svg.lucide-user').exists()).toBe(true)
    expect(empty.get('p').text()).toBe(t('profile.guestPrompt'))
    const login = empty.get('a[data-ds="Button"]')
    expect(login.attributes('href')).toBe('/login')
    expect(login.attributes('data-ds-size')).toBe('Large')
    expect(login.attributes('data-ds-style')).toBe('Primary')
    expect(login.find('svg.lucide-log-in').exists()).toBe(true)
    expect(login.text()).toBe(t('auth.login'))
    expect(w.find('[data-ds="Avatar"]').exists()).toBe(false)
    expect(w.find('[data-ds="Section Header"]').exists()).toBe(false)
    expect(w.text()).not.toContain(t('auth.logout'))
    expect(w.text()).not.toContain(t('profile.bankConfig'))
    expect(w.text()).not.toContain(t('profile.addBank'))
  })

  it.each([
    ['admin', 'Admin'],
    ['member', 'Member'],
  ] as const)(
    'user card %s: Avatar 64 with the initial, Role Badge %s Small',
    async (who, role) => {
      const { w } = await mountProfile(who)
      const avatar = w.get('[data-ds="Avatar"]')
      expect(avatar.attributes('data-ds-size')).toBe('64')
      expect(avatar.text()).toBe('A')
      const badge = w.get('[data-ds="Role Badge"]')
      expect(badge.attributes('data-ds-role')).toBe(role)
      expect(badge.attributes('data-ds-size')).toBe('Small')
      expect(w.get('h2').text()).toBe('an Nguyen')
    },
  )

  it('debt loading: a skeleton after 150 ms in place of the figure', async () => {
    vi.useFakeTimers()
    try {
      h.debt = new Promise(() => {})
      const { w } = await mountProfile('member')
      const header = w.get('[data-ds="Section Header"]')
      expect(header.attributes('data-ds-style')).toBe('Caps')
      expect(header.get('h3').text()).toBe(t('profile.myDebt'))
      expect(w.find('[data-ds="Skeleton"].h-7').exists()).toBe(false)
      await vi.advanceTimersByTimeAsync(160)
      expect(w.find('[data-ds="Skeleton"].h-7').exists()).toBe(true)
      expect(w.find('div.text-xl').exists()).toBe(false)
      expect(w.find('a[href^="/member/"]').exists()).toBe(false)
    } finally {
      vi.useRealTimers()
    }
  })

  it('debt > 0: amount in text-fg-danger, unpaidSessions, history link to /member/<id>', async () => {
    h.debt = Promise.resolve({ data: [{ total_debt: 120000, unpaid_session_count: 3 }] })
    const { w } = await mountProfile('member')
    const card = debtCard(w)
    const amount = w.findAll('div.text-xl').find((d) => d.text() === formatCurrency(120000))!
    expect(amount.classes()).toContain('text-fg-danger')
    expect(card.textContent).toContain(t('profile.unpaidSessions', { count: 3 }))
    const link = w.get('a[href="/member/m1"]')
    expect(link.attributes('data-ds')).toBe('Button')
    expect(link.attributes('data-ds-size')).toBe('Small')
    expect(link.attributes('data-ds-style')).toBe('Ghost')
  })

  it('debt 0: debtFree in text-fg-success', async () => {
    const { w } = await mountProfile('member')
    const clean = w.findAll('div.text-xl').find((d) => d.text() === t('profile.debtFree'))!
    expect(clean.classes()).toContain('text-fg-success')
    expect(debtCard(w).textContent).not.toContain(t('profile.unpaidSessions', { count: 0 }))
  })

  it('debt: no history link when the profile has no id', async () => {
    setActivePinia(createPinia())
    const auth = useAuthStore()
    auth.user = { id: 'u1', email: 'an@club.vn' } as any
    auth.profile = null
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [{ path: '/:p(.*)*', component: { template: '<div />' } }],
    })
    router.push('/profile')
    await router.isReady()
    const w = mount(ProfileView, { global: { plugins: [router] } })
    await flushPromises()
    expect(w.findAll('div.text-xl').some((d) => d.text() === t('profile.debtFree'))).toBe(true)
    expect(w.find('a[href^="/member/"]').exists()).toBe(false)
    expect(w.text()).not.toContain(t('profile.viewHistory'))
  })

  it('bank config is managed in Settings only: no bank section for member or admin', async () => {
    for (const role of ['member', 'admin']) {
      const { w } = await mountProfile(role)
      expect(w.text()).not.toContain(t('profile.bankConfig'))
      expect(w.text()).not.toContain(t('profile.addBank'))
    }
  })

  it('logout: signOut then push /login; disabled with a spinner while logging out', async () => {
    const { w, auth, push } = await mountProfile('member')
    let resolve!: () => void
    const signOut = vi.fn(() => new Promise<void>((r) => (resolve = r)))
    auth.signOut = signOut as any
    const logout = () => w.findAll('button').find((b) => b.text().includes(t('auth.logout')))!
    await logout().trigger('click')
    expect(signOut).toHaveBeenCalled()
    expect(push).not.toHaveBeenCalledWith('/login')
    expect(logout().attributes('disabled')).toBeDefined()
    expect(logout().find('svg.animate-spin').exists()).toBe(true)
    resolve()
    await flushPromises()
    expect(push).toHaveBeenCalledWith('/login')
  })
})
