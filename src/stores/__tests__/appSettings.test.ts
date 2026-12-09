import { describe, it, expect, vi, beforeEach } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'

const rpc = vi.hoisted(() => vi.fn())
vi.mock('@/lib/supabase', () => ({ supabase: { rpc } }))

import { useAppSettingsStore } from '@/stores/appSettings'
import { getAppTimezone, setAppTimezone, hmTz } from '@/utils/datetime'

beforeEach(() => {
  setActivePinia(createPinia())
  setAppTimezone('Asia/Ho_Chi_Minh')
  rpc.mockReset()
})

describe('appSettings store', () => {
  it('load applies the stored timezone to every formatter', async () => {
    rpc.mockResolvedValue({ data: { app_timezone: 'UTC' }, error: null })
    const s = useAppSettingsStore()
    await s.load()
    expect(s.timezone).toBe('UTC')
    expect(getAppTimezone()).toBe('UTC')
    expect(hmTz('2026-12-06T11:00:00Z')).toBe('11:00')
    expect(s.loaded).toBe(true)
  })

  it('load failure keeps the default and does not throw', async () => {
    const log = vi.spyOn(console, 'error').mockImplementation(() => {})
    rpc.mockResolvedValue({ data: null, error: { message: 'down' } })
    const s = useAppSettingsStore()
    await expect(s.load()).resolves.toBeUndefined()
    expect(s.timezone).toBe('Asia/Ho_Chi_Minh')
    expect(s.loaded).toBe(true)
    log.mockRestore()
  })

  it('a bad stored value is ignored', async () => {
    rpc.mockResolvedValue({ data: { app_timezone: 'Mars/Base' }, error: null })
    const s = useAppSettingsStore()
    await s.load()
    expect(getAppTimezone()).toBe('Asia/Ho_Chi_Minh')
  })

  it('saveTimezone persists then applies; failure applies nothing', async () => {
    rpc.mockResolvedValue({ data: null, error: null })
    const s = useAppSettingsStore()
    await s.saveTimezone('Asia/Tokyo')
    expect(rpc).toHaveBeenCalledWith('set_app_setting', {
      p_key: 'app_timezone',
      p_value: 'Asia/Tokyo',
    })
    expect(s.timezone).toBe('Asia/Tokyo')

    rpc.mockResolvedValue({ data: null, error: { message: 'Chỉ admin' } })
    await expect(s.saveTimezone('UTC')).rejects.toMatchObject({ message: 'Chỉ admin' })
    expect(s.timezone).toBe('Asia/Tokyo')
    await expect(s.saveTimezone('Not/Zone')).rejects.toThrow()
  })
})
