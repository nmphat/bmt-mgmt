import { describe, it, expect, vi, beforeEach } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'

const h = vi.hoisted(() => ({
  getSession: vi.fn(),
}))

vi.mock('@/lib/supabase', () => ({
  supabase: {
    auth: {
      getSession: (...a: unknown[]) => h.getSession(...a),
      onAuthStateChange: () => ({ data: { subscription: { unsubscribe: vi.fn() } } }),
      signOut: vi.fn(async () => ({ error: null })),
    },
    from: () => ({
      select: () => ({
        eq: () => ({
          single: async () => ({
            data: { id: 'm1', role: 'admin', display_name: 'An' },
            error: null,
          }),
        }),
      }),
    }),
  },
  detachSupabaseVisibilityHandler: vi.fn(),
}))

import { useAuthStore } from '@/stores/auth'

describe('auth store initialize', () => {
  beforeEach(() => {
    setActivePinia(createPinia())
    h.getSession.mockReset()
  })

  it('shares one in-flight promise so a second caller waits for the real session', async () => {
    let release!: (v: unknown) => void
    h.getSession.mockReturnValue(new Promise((r) => (release = r)))
    const auth = useAuthStore()

    const first = auth.initialize()
    const second = auth.initialize()
    expect(auth.loading).toBe(true)

    release({ data: { session: { user: { id: 'u1' } } } })
    await Promise.all([first, second])
    expect(auth.loading).toBe(false)
    expect(auth.isAuthenticated).toBe(true)
    expect(auth.isAdmin).toBe(true)
    expect(h.getSession).toHaveBeenCalledTimes(1)
  })
})
