import { describe, it, expect, vi, beforeEach } from 'vitest'

const rpc = vi.hoisted(() => vi.fn())
vi.mock('@/lib/supabase', () => ({ supabase: { rpc } }))

import { useShuttleTypes, moveItem } from '@/composables/useShuttleTypes'

const rows = [
  { id: 'a', name: 'A', tube_price: 100, per_tube: 12, is_active: true, sort_order: 0 },
  { id: 'b', name: 'B', tube_price: 200, per_tube: 12, is_active: true, sort_order: 1 },
  { id: 'c', name: 'C', tube_price: 300, per_tube: 12, is_active: false, sort_order: 2 },
]

beforeEach(() => {
  rpc.mockReset()
  rpc.mockImplementation(async (fn: string) =>
    fn === 'list_shuttle_types' ? { data: rows, error: null } : { data: null, error: null },
  )
})

describe('moveItem', () => {
  it('moves and ignores out-of-range / no-op', () => {
    expect(moveItem([1, 2, 3], 0, 2)).toEqual([2, 3, 1])
    const same = [1, 2, 3]
    expect(moveItem(same, 1, 1)).toBe(same)
    expect(moveItem(same, 0, 3)).toBe(same)
    expect(moveItem(same, -1, 0)).toBe(same)
  })
})

describe('useShuttleTypes (RPC only)', () => {
  it('lists via list_shuttle_types; activeTypes filters inactive', async () => {
    const s = useShuttleTypes()
    await s.fetchTypes(true)
    expect(rpc).toHaveBeenCalledWith('list_shuttle_types')
    expect(s.types.value.map((t) => t.id)).toEqual(['a', 'b', 'c'])
    expect(s.activeTypes.value.map((t) => t.id)).toEqual(['a', 'b'])
  })

  it('addType calls upsert with null id then refetches', async () => {
    const s = useShuttleTypes()
    await s.addType({ name: 'N', tube_price: 5, per_tube: 12, is_active: true })
    expect(rpc).toHaveBeenCalledWith('upsert_shuttle_type', {
      p_id: null,
      p_name: 'N',
      p_tube_price: 5,
      p_per_tube: 12,
      p_is_active: true,
    })
    expect(rpc).toHaveBeenLastCalledWith('list_shuttle_types')
  })

  it('toggleActive sends the full row with the flag flipped', async () => {
    const s = useShuttleTypes()
    await s.fetchTypes(true)
    await s.toggleActive(rows[0]!)
    expect(rpc).toHaveBeenCalledWith('upsert_shuttle_type', {
      p_id: 'a',
      p_name: 'A',
      p_tube_price: 100,
      p_per_tube: 12,
      p_is_active: false,
    })
  })

  it('reorder is optimistic and persists the new id order', async () => {
    const s = useShuttleTypes()
    await s.fetchTypes(true)
    await s.reorder(0, 2)
    expect(s.types.value.map((t) => t.id)).toEqual(['b', 'c', 'a'])
    expect(rpc).toHaveBeenCalledWith('reorder_shuttle_types', { p_ids: ['b', 'c', 'a'] })
  })

  it('reorder restores the previous order when the RPC fails', async () => {
    const s = useShuttleTypes()
    await s.fetchTypes(true)
    rpc.mockResolvedValueOnce({ data: null, error: { message: 'nope' } })
    await expect(s.reorder(0, 1)).rejects.toMatchObject({ message: 'nope' })
    expect(s.types.value.map((t) => t.id)).toEqual(['a', 'b', 'c'])
  })

  it('rpc error on save surfaces and does not refetch', async () => {
    const s = useShuttleTypes()
    rpc.mockResolvedValueOnce({ data: null, error: { message: 'bad' } })
    await expect(
      s.addType({ name: '', tube_price: 1, per_tube: 1, is_active: true }),
    ).rejects.toMatchObject({ message: 'bad' })
    expect(rpc).toHaveBeenCalledTimes(1)
  })
})
