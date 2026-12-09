import { describe, it, expect, vi, beforeEach } from 'vitest'
import { ref } from 'vue'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import ShuttleCatalog from '@/components/settings/ShuttleCatalog.vue'
import { useLangStore } from '@/stores/lang'

const h = vi.hoisted(() => ({
  s: null as any,
  toast: { error: vi.fn(), success: vi.fn() },
}))
vi.mock('@/composables/useShuttleTypes', () => ({ useShuttleTypes: () => h.s }))
vi.mock('vue-toastification', () => ({ useToast: () => h.toast }))

const row = (id: string, name: string, active = true) => ({
  id,
  name,
  tube_price: 100000,
  per_tube: 12,
  is_active: active,
})

function setup(list = [row('a', 'A'), row('b', 'B', false), row('c', 'C')]) {
  setActivePinia(createPinia())
  h.s = {
    types: ref(list),
    loading: ref(false),
    fetchTypes: vi.fn().mockResolvedValue(undefined),
    addType: vi.fn().mockResolvedValue(undefined),
    updateType: vi.fn().mockResolvedValue(undefined),
    toggleActive: vi.fn().mockResolvedValue(undefined),
    reorder: vi.fn().mockResolvedValue(undefined),
  }
  return mount(ShuttleCatalog)
}
const t = (k: string) => useLangStore().t(k)

beforeEach(() => {
  h.toast.error.mockReset()
  h.toast.success.mockReset()
})

describe('ShuttleCatalog', () => {
  it('up/down move a row; first cannot go up, last cannot go down', async () => {
    const w = setup()
    expect(w.get('[data-testid="up-0"]').attributes('disabled')).toBeDefined()
    expect(w.get('[data-testid="down-2"]').attributes('disabled')).toBeDefined()
    await w.get('[data-testid="down-0"]').trigger('click')
    await w.get('[data-testid="up-2"]').trigger('click')
    expect(h.s.reorder.mock.calls).toEqual([
      [0, 1],
      [2, 1],
    ])
  })

  it('a failed reorder shows an error toast', async () => {
    const w = setup()
    h.s.reorder.mockRejectedValueOnce(new Error('nope'))
    await w.get('[data-testid="down-0"]').trigger('click')
    await flushPromises()
    expect(h.toast.error).toHaveBeenCalledWith('nope')
  })

  it('drag handle drop reorders from -> to', async () => {
    const w = setup()
    const dt = { setData: vi.fn(), effectAllowed: '' }
    await w.get('[data-testid="drag-0"]').trigger('dragstart', { dataTransfer: dt })
    await w.get('[data-testid="shuttle-row-2"]').trigger('drop', { dataTransfer: dt })
    expect(h.s.reorder).toHaveBeenCalledWith(0, 2)
  })

  it('inline edit saves name/price/per-tube through updateType', async () => {
    const w = setup()
    await w.get('[data-testid="edit-0"]').trigger('click')
    const inputs = w.findAll('[data-testid="shuttle-row-0"] input')
    await inputs[0]!.setValue('A2')
    await inputs[1]!.setValue('150000')
    await inputs[2]!.setValue('10')
    await w.get('[data-testid="shuttle-row-0"] form').trigger('submit')
    await flushPromises()
    expect(h.s.updateType).toHaveBeenCalledWith('a', {
      name: 'A2',
      tube_price: 150000,
      per_tube: 10,
    })
    expect(w.find('[data-testid="shuttle-row-0"] form').exists()).toBe(false)
    expect(h.toast.success).toHaveBeenCalledWith(t('common.save'))
  })

  it('Escape cancels the edit without saving', async () => {
    const w = setup()
    await w.get('[data-testid="edit-1"]').trigger('click')
    await w.get('[data-testid="shuttle-row-1"] form').trigger('keydown', { key: 'Escape' })
    expect(w.find('[data-testid="shuttle-row-1"] form').exists()).toBe(false)
    expect(h.s.updateType).not.toHaveBeenCalled()
  })

  it('a failed edit keeps the form open and shows the error', async () => {
    const w = setup()
    h.s.updateType.mockRejectedValueOnce(new Error('Tên loại cầu không được để trống'))
    await w.get('[data-testid="edit-0"]').trigger('click')
    await w.get('[data-testid="shuttle-row-0"] form').trigger('submit')
    await flushPromises()
    expect(h.toast.error).toHaveBeenCalledWith('Tên loại cầu không được để trống')
    expect(w.find('[data-testid="shuttle-row-0"] form').exists()).toBe(true)
  })

  it('inactive rows are dimmed and the toggle still works', async () => {
    const w = setup()
    expect(w.get('[data-testid="shuttle-row-1"]').classes()).toContain('opacity-70')
    await w.get('[data-testid="shuttle-row-1"] button').trigger('click')
    expect(h.s.toggleActive).toHaveBeenCalled()
  })
})
