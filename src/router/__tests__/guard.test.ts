import { describe, it, expect, vi, beforeEach } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'
import { useAuthStore } from '@/stores/auth'

vi.mock('@/lib/supabase', () => ({
  supabase: {
    rpc: () => Promise.resolve({ data: null, error: null }),
    auth: {
      getSession: () => Promise.resolve({ data: { session: null } }),
      onAuthStateChange: () => ({ data: { subscription: { unsubscribe() {} } } }),
    },
  },
}))

async function freshRouter() {
  vi.resetModules()
  setActivePinia(createPinia())
  const { default: router } = await import('@/router')
  return router
}

describe('router guard and the session', { timeout: 30000 }, () => {
  beforeEach(() => vi.restoreAllMocks())

  it('a public page renders without waiting for the session', async () => {
    const router = await freshRouter()
    const auth = useAuthStore()
    let release!: () => void
    const pending = new Promise<void>((r) => (release = r))
    const init = vi.spyOn(auth, 'initialize').mockReturnValue(pending)
    await router.push('/sessions') // resolves although initialize() has not finished
    expect(router.currentRoute.value.name).toBe('dashboard')
    expect(init).toHaveBeenCalled() // still started in the background
    release()
  })

  it('a protected page waits for the session, then redirects a guest to login', async () => {
    const router = await freshRouter()
    const auth = useAuthStore()
    let release!: () => void
    const pending = new Promise<void>((r) => (release = r))
    vi.spyOn(auth, 'initialize').mockReturnValue(pending)
    let settled = false
    const nav = router.push('/settings').then(() => (settled = true))
    await new Promise((r) => setTimeout(r, 20))
    expect(settled).toBe(false)
    release()
    await nav
    expect(router.currentRoute.value.name).toBe('login')
    expect(router.currentRoute.value.query.redirect).toBe('/settings')
  })
})
