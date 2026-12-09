import { describe, it, expect, vi, beforeEach } from 'vitest'
import { setActivePinia, createPinia } from 'pinia'
import { useBankConfigStore } from '@/stores/bankConfig'

const h = vi.hoisted(() => ({ rpc: vi.fn(), list: [] as any[] }))
vi.mock('@/lib/supabase', () => ({ supabase: { rpc: h.rpc } }))

const row = (id: string, bank_id: string, is_active: boolean) => ({
  id,
  bank_id,
  account_number: ' 123 ',
  account_name: ' Name ',
  template: null,
  is_active,
})

beforeEach(() => {
  setActivePinia(createPinia())
  h.list = []
  h.rpc.mockReset()
  h.rpc.mockImplementation(async (fn: string) =>
    fn === 'list_bank_configs' ? { data: h.list, error: null } : { data: null, error: null },
  )
})

describe('bankConfig store (RPC only)', () => {
  it('nothing configured: activeBank is null, never a made-up account', async () => {
    const s = useBankConfigStore()
    await s.fetchConfigs()
    expect(s.loaded).toBe(true)
    expect(s.activeBank).toBeNull()
  })

  it('fetch normalises rows and picks the active one', async () => {
    h.list = [row('1', 'mb', false), row('2', 'tpb', true)]
    const s = useBankConfigStore()
    await s.fetchConfigs()
    expect(h.rpc).toHaveBeenCalledWith('list_bank_configs')
    expect(s.activeBank).toMatchObject({
      id: '2',
      bank_id: 'TPB',
      account_number: '123',
      account_name: 'Name',
      template: 'compact2',
    })
  })

  it('createConfig: one add_bank_config call with trimmed values, then refetch', async () => {
    const s = useBankConfigStore()
    await s.createConfig({
      bank_id: ' tpb ',
      account_number: ' 1 ',
      account_name: ' A ',
      template: '',
      is_active: true,
    })
    expect(h.rpc.mock.calls[0]).toEqual([
      'add_bank_config',
      {
        p_bank_id: 'TPB',
        p_account_number: '1',
        p_account_name: 'A',
        p_template: 'compact2',
        p_make_active: true,
      },
    ])
    expect(h.rpc.mock.calls[1]![0]).toBe('list_bank_configs')
  })

  it('createConfig rejects blanks without calling the DB', async () => {
    const s = useBankConfigStore()
    await expect(
      s.createConfig({
        bank_id: ' ',
        account_number: '1',
        account_name: 'A',
        template: 'x',
        is_active: false,
      }),
    ).rejects.toThrow()
    expect(h.rpc).not.toHaveBeenCalled()
  })

  it('setDefault and deleteConfig use one RPC each; the last account cannot be deleted', async () => {
    h.list = [row('1', 'mb', true), row('2', 'tpb', false)]
    const s = useBankConfigStore()
    await s.fetchConfigs()
    await s.setDefault('2')
    expect(h.rpc).toHaveBeenCalledWith('set_active_bank_config', { p_id: '2' })
    await s.deleteConfig(s.configs[1]!)
    expect(h.rpc).toHaveBeenCalledWith('delete_bank_config', { p_id: '2' })
    h.list = [row('1', 'mb', true)]
    await s.fetchConfigs(true)
    const calls = h.rpc.mock.calls.length
    await expect(s.deleteConfig(s.configs[0]!)).rejects.toThrow()
    expect(h.rpc.mock.calls.length).toBe(calls)
  })
})
