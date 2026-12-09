import { describe, it, expect, vi } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import { createRouter, createMemoryHistory } from 'vue-router'
import DashboardView from '@/views/DashboardView.vue'
import { useAuthStore } from '@/stores/auth'

const rpc = vi.fn((_name: string, _args: Record<string, unknown>) =>
  Promise.resolve({ data: [], error: null }),
)

vi.mock('@/lib/supabase', () => ({ supabase: { rpc: (n: string, a: any) => rpc(n, a) } }))

async function mountDashboard(isAdmin: boolean | 'guest') {
  setActivePinia(createPinia())
  const authStore = useAuthStore()
  if (isAdmin !== 'guest') {
    authStore.profile = isAdmin
      ? { id: 'a1', role: 'admin', display_name: 'Admin' }
      : { id: 'm1', role: 'member', display_name: 'Member' }
  }
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: '/:p(.*)*', component: { template: '<div />' } }],
  })
  router.push('/sessions')
  await router.isReady()
  const w = mount(DashboardView, { global: { plugins: [router] } })
  await flushPromises()
  await flushPromises()
  return w
}

const lastStatuses = () => rpc.mock.calls.at(-1)![1].p_status

describe('DashboardView session list permission filter', () => {
  it('requests finalized statuses for non-admin and guest, every status for admin', async () => {
    await mountDashboard(false)
    expect(lastStatuses()).toEqual(['waiting_for_payment', 'done'])

    await mountDashboard(true)
    expect(lastStatuses()).toEqual(['open', 'waiting_for_payment', 'done', 'cancelled'])

    await mountDashboard('guest')
    expect(lastStatuses()).toEqual(['waiting_for_payment', 'done'])
  })
})
