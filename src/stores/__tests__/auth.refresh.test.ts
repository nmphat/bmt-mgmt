import { describe, it, expect, vi } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'

// Real supabase-js and auth-js; only the network is faked. This is the sequence behind "the page freezes after the tab
// sat in the background": the access token expires, the next request refreshes it, and auth-js awaits every
// onAuthStateChange callback while it still holds its lock.
const h = vi.hoisted(() => ({
  requests: [] as string[],
  store: new Map<string, string>(),
  expireSoon: () => {},
}))

vi.mock('@/lib/supabase', async () => {
  const { createClient } = await import('@supabase/supabase-js')
  const user = {
    id: 'u1',
    aud: 'authenticated',
    email: 'a@b.c',
    app_metadata: {},
    user_metadata: {},
    created_at: '',
  }
  const session = (expiresInSec: number, refresh: string) => ({
    access_token: 'a.b.c',
    token_type: 'bearer',
    expires_in: 3600,
    expires_at: Math.floor(Date.now() / 1000) + expiresInSec,
    refresh_token: refresh,
    user,
  })
  h.store.set('sb-test-auth-token', JSON.stringify(session(3600, 'r1')))
  // inside the 90s expiry margin, so the next request has to refresh
  h.expireSoon = () => h.store.set('sb-test-auth-token', JSON.stringify(session(20, 'r1')))
  const fakeFetch = async (url: RequestInfo | URL) => {
    const u = String(url)
    h.requests.push(u.includes('/auth/v1/token') ? 'refresh' : 'rest')
    const body = u.includes('/auth/v1/token')
      ? session(3600, 'r2')
      : { id: 'm1', role: 'admin', display_name: 'An' }
    return new Response(JSON.stringify(body), {
      status: 200,
      headers: { 'content-type': 'application/json' },
    })
  }
  return {
    supabase: createClient('https://x.supabase.co', 'anon', {
      global: { fetch: fakeFetch as typeof fetch },
      auth: {
        storageKey: 'sb-test-auth-token',
        autoRefreshToken: false,
        detectSessionInUrl: false,
        storage: {
          getItem: (k: string) => h.store.get(k) ?? null,
          setItem: (k: string, v: string) => void h.store.set(k, v),
          removeItem: (k: string) => void h.store.delete(k),
        },
      },
    }),
    detachSupabaseVisibilityHandler: () => {},
  }
})

import { supabase } from '@/lib/supabase'
import { useAuthStore } from '@/stores/auth'

describe('auth store and token refresh', () => {
  it('does not deadlock later requests when TOKEN_REFRESHED fires', async () => {
    setActivePinia(createPinia())
    const auth = useAuthStore()
    await auth.initialize()
    // the app sat idle: the stored access token is now about to expire
    h.expireSoon()
    h.requests.length = 0

    // The refresh happens inside this call; the store's auth listener runs during it.
    const result = await Promise.race([
      supabase
        .from('members')
        .select('id')
        .then(() => 'done'),
      new Promise<string>((r) => setTimeout(() => r('hung'), 1500)),
    ])

    expect(result).toBe('done')
    expect(h.requests).toContain('refresh')
    expect(auth.isAuthenticated).toBe(true)
  })
})
