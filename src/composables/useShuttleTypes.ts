import { ref, computed } from 'vue'
import { supabase } from '@/lib/supabase'
import type { ShuttleType } from '@/types'

const types = ref<ShuttleType[]>([])
const loading = ref(false)
let loaded = false

export function moveItem<T>(list: T[], from: number, to: number): T[] {
  if (from === to || from < 0 || to < 0 || from >= list.length || to >= list.length) return list
  const next = [...list]
  const [item] = next.splice(from, 1)
  next.splice(to, 0, item!)
  return next
}

export function useShuttleTypes() {
  const activeTypes = computed(() => types.value.filter((t) => t.is_active))

  async function fetchTypes(force = false) {
    if (loaded && !force) return
    loading.value = true
    try {
      const { data, error } = await supabase.rpc('list_shuttle_types')
      if (error) throw error
      types.value = (data as ShuttleType[]) || []
      loaded = true
    } finally {
      loading.value = false
    }
  }

  async function save(
    row: Pick<ShuttleType, 'name' | 'tube_price' | 'per_tube' | 'is_active'> & { id?: string },
  ) {
    const { error } = await supabase.rpc('upsert_shuttle_type', {
      p_id: row.id ?? null,
      p_name: row.name,
      p_tube_price: row.tube_price,
      p_per_tube: row.per_tube,
      p_is_active: row.is_active,
    })
    if (error) throw error
    await fetchTypes(true)
  }

  async function addType(input: Omit<ShuttleType, 'id' | 'sort_order'>) {
    await save(input)
  }

  async function updateType(id: string, patch: Partial<Omit<ShuttleType, 'id'>>) {
    const current = types.value.find((t) => t.id === id)
    if (!current) throw new Error('Shuttle type not found')
    await save({ ...current, ...patch, id })
  }

  async function toggleActive(type: ShuttleType) {
    await updateType(type.id, { is_active: !type.is_active })
  }

  /** Optimistic: reorder locally, persist, and restore the previous order if the RPC fails. */
  async function reorder(from: number, to: number) {
    const before = types.value
    const after = moveItem(before, from, to)
    if (after === before) return
    types.value = after
    const { error } = await supabase.rpc('reorder_shuttle_types', { p_ids: after.map((t) => t.id) })
    if (error) {
      types.value = before
      throw error
    }
  }

  return { types, activeTypes, loading, fetchTypes, addType, updateType, toggleActive, reorder }
}
