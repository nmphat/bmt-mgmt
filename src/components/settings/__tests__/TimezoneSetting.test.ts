import { describe, it, expect, vi, beforeEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'

const h = vi.hoisted(() => ({ rpc: vi.fn(), toast: { error: vi.fn(), success: vi.fn() } }))
vi.mock('@/lib/supabase', () => ({ supabase: { rpc: h.rpc } }))
vi.mock('vue-toastification', () => ({ useToast: () => h.toast }))

import TimezoneSetting from '@/components/settings/TimezoneSetting.vue'
import { useAppSettingsStore } from '@/stores/appSettings'
import { setAppTimezone, getAppTimezone } from '@/utils/datetime'

beforeEach(() => {
  setActivePinia(createPinia())
  setAppTimezone('Asia/Ho_Chi_Minh')
  h.rpc.mockReset()
  h.toast.error.mockReset()
  h.toast.success.mockReset()
})

describe('TimezoneSetting', () => {
  it('shows the current zone selected and saves a change', async () => {
    h.rpc.mockResolvedValue({ data: null, error: null })
    const w = mount(TimezoneSetting)
    const sel = w.get('[data-testid="timezone-select"]')
    expect((sel.element as HTMLSelectElement).value).toBe('Asia/Ho_Chi_Minh')
    ;(sel.element as HTMLSelectElement).value = 'Asia/Tokyo'
    await sel.trigger('change')
    await flushPromises()
    expect(h.rpc).toHaveBeenCalledWith('set_app_setting', {
      p_key: 'app_timezone',
      p_value: 'Asia/Tokyo',
    })
    expect(getAppTimezone()).toBe('Asia/Tokyo')
    expect(h.toast.success).toHaveBeenCalled()
  })

  it('a rejected save keeps the old zone and shows the server message', async () => {
    h.rpc.mockResolvedValue({
      data: null,
      error: { message: 'Chỉ admin được thực hiện thao tác này' },
    })
    const w = mount(TimezoneSetting)
    const sel = w.get('[data-testid="timezone-select"]')
    ;(sel.element as HTMLSelectElement).value = 'UTC'
    await sel.trigger('change')
    await flushPromises()
    expect(getAppTimezone()).toBe('Asia/Ho_Chi_Minh')
    expect(useAppSettingsStore().timezone).toBe('Asia/Ho_Chi_Minh')
    expect(h.toast.error).toHaveBeenCalledWith('Chỉ admin được thực hiện thao tác này')
  })

  it('a zone outside the common list is still listed so the select is never blank', () => {
    setAppTimezone('Europe/Paris')
    const store = useAppSettingsStore()
    store.timezone = 'Europe/Paris'
    const w = mount(TimezoneSetting)
    expect(w.findAll('option').map((o) => o.text())).toContain('Europe/Paris')
  })
})
