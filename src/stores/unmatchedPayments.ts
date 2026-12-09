import { ref } from 'vue'
import { defineStore } from 'pinia'
import { supabase } from '@/lib/supabase'

export type UnmatchedReason = 'no_code' | 'code_not_found' | 'group_overpay'

export interface UnmatchedPayment {
  id: string
  amount: number
  content: string | null
  reason: UnmatchedReason
  code: string | null
  created_at: string
}

export interface UnmatchedCandidate {
  snapshot_id: string
  member_name: string
  session_title: string
  session_start: string
  remaining: number
  exact_amount: boolean
  name_hint: boolean
}

// Bank transfers the webhook could not match to a debt (admin only; every call is an admin-checked RPC).
export const useUnmatchedPaymentsStore = defineStore('unmatchedPayments', () => {
  const items = ref<UnmatchedPayment[]>([])
  const count = ref(0)
  const loading = ref(false)

  async function fetchCount() {
    const { data, error } = await supabase.rpc('count_unmatched_payments')
    if (error) throw error
    count.value = Number(data ?? 0)
  }

  async function fetchOpen() {
    loading.value = true
    try {
      const { data, error } = await supabase.rpc('list_unmatched_payments', { p_status: 'open' })
      if (error) throw error
      items.value = ((data as UnmatchedPayment[] | null) ?? []).map((row) => ({
        ...row,
        amount: Number(row.amount),
      }))
      count.value = items.value.length
    } finally {
      loading.value = false
    }
  }

  async function fetchCandidates(id: string): Promise<UnmatchedCandidate[]> {
    const { data, error } = await supabase.rpc('list_unmatched_candidates', { p_id: id })
    if (error) throw error
    return ((data as UnmatchedCandidate[] | null) ?? []).map((row) => ({
      ...row,
      remaining: Number(row.remaining),
    }))
  }

  async function assign(id: string, snapshotId: string) {
    const { error } = await supabase.rpc('assign_unmatched_payment', {
      p_id: id,
      p_snapshot_id: snapshotId,
    })
    if (error) throw error
    await fetchOpen()
  }

  async function dismiss(id: string) {
    const { error } = await supabase.rpc('dismiss_unmatched_payment', { p_id: id })
    if (error) throw error
    await fetchOpen()
  }

  return { items, count, loading, fetchCount, fetchOpen, fetchCandidates, assign, dismiss }
})
