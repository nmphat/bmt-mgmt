import { describe, it, expect, vi } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import { createRouter, createMemoryHistory } from 'vue-router'
import MemberView from '@/views/MemberView.vue'
import { useAuthStore } from '@/stores/auth'

const names = ['Phát', 'Châu', 'An', 'Bình', ...Array.from({ length: 40 }, (_, i) => `Khách ${i}`)]
const rows = names.map((n, i) => ({
  id: `m${i}`,
  display_name: n,
  role: i === 1 ? 'admin' : 'member',
  is_active: true,
  user_id: null,
}))
vi.mock('@/lib/supabase', () => ({
  supabase: { rpc: () => Promise.resolve({ data: rows, error: null }) },
}))
vi.mock('vue-toastification', () => ({ useToast: () => ({ error: vi.fn(), success: vi.fn() }) }))

async function mountView() {
  setActivePinia(createPinia())
  useAuthStore().profile = { id: 'a1', role: 'admin', display_name: 'Admin' } as any
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: '/:p(.*)*', component: { template: '<div />' } }],
  })
  router.push('/members')
  await router.isReady()
  const w = mount(MemberView, { global: { plugins: [router] } })
  await flushPromises()
  return w
}
const cards = (w: Awaited<ReturnType<typeof mountView>>) => w.findAll('article')

describe('MemberView search / filter / sort / paging', () => {
  it('shows 30 first, Load more reveals the rest', async () => {
    const w = await mountView()
    expect(cards(w)).toHaveLength(30)
    await w.get('[data-ds="Load More"] button').trigger('click')
    expect(cards(w)).toHaveLength(44)
    expect(w.find('[data-ds="Load More"]').exists()).toBe(false)
  })

  it('search ignores case and diacritics', async () => {
    const w = await mountView()
    await w.get('input[data-testid="member-search"]').setValue('chau')
    expect(cards(w).map((c) => c.text())).toHaveLength(1)
    expect(cards(w)[0]!.text()).toContain('Châu')
  })

  it('role chip filters; no match shows the empty message', async () => {
    const w = await mountView()
    await w.findAll('[data-ds="Filter Chip"]')[1]!.trigger('click')
    expect(cards(w)).toHaveLength(1)
    await w.get('input[data-testid="member-search"]').setValue('zzz')
    expect(cards(w)).toHaveLength(0)
    expect(w.find('[data-ds="Empty State"]').exists()).toBe(true)
  })

  it('sort Z to A reverses the order', async () => {
    const w = await mountView()
    await w.get('input[data-testid="member-search"]').setValue('khach 1')
    const asc = cards(w).map((c) => c.find('h2,h3,p,span').text())
    await w.get('select[data-testid="member-sort"]').setValue('desc')
    const desc = cards(w).map((c) => c.find('h2,h3,p,span').text())
    expect(desc).toEqual([...asc].reverse())
  })
})
