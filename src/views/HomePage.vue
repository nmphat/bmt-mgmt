<script setup lang="ts">
import { useRoute } from 'vue-router'
import { ref, onMounted, onUnmounted, computed, nextTick, defineAsyncComponent } from 'vue'
import { supabase } from '@/lib/supabase'
import type { MemberDebtSummary, GroupPaymentData } from '@/types'
import { useLangStore } from '@/stores/lang'
import HomeDebtTable from '@/components/HomeDebtTable.vue'
import { useToast } from 'vue-toastification'
// The payment modals (QR, bank config, copy/check icons) are only needed after a tap on "pay": keep them
// out of the chunk the debt list waits for.
const loadPaymentQRModal = () => import('@/components/PaymentQRModal.vue')
const PaymentQRModal = defineAsyncComponent(loadPaymentQRModal)
const CashPaymentModal = defineAsyncComponent(() => import('@/components/CashPaymentModal.vue'))
import { useAuthStore } from '@/stores/auth'
import { useBankConfigStore } from '@/stores/bankConfig'
import { usePaymentPrefetch } from '@/composables/usePaymentPrefetch'
import { vietQrImageUrl } from '@/utils/vietqr'
import PageContainer from '@/components/ui/PageContainer.vue'
import Alert from '@/components/ui/Alert.vue'
import PageHeader from '@/components/ui/PageHeader.vue'

const langStore = useLangStore()
const t = computed(() => langStore.t)
const route = useRoute()
const forbidden = computed(() => route.query.reason === 'forbidden')
const toast = useToast()
const authStore = useAuthStore()
const bankConfigStore = useBankConfigStore()

const members = ref<MemberDebtSummary[]>([])
const loading = ref(true)
const errorMessage = ref('')
const searchQuery = ref('')
const showPaymentModal = ref(false)
const paymentLoading = ref(false) // the modal is already open while the payment is being created
const selectedGroupPayment = ref<GroupPaymentData | null>(null)
const debtTableKey = ref(0)
const groupPaymentCompleted = ref(false)
const showCashModal = ref(false)
const selectedCashMember = ref<{ id: string; name: string; debt: number } | null>(null)
let paymentRefreshPromise: Promise<void> | null = null

// Pagination
const currentPage = ref(1)
const pageSize = 20
const totalCount = ref(0)
const hasMore = computed(() => currentPage.value * pageSize < totalCount.value)

let debtRequestId = 0

async function fetchDebts() {
  // Searching while a request is in flight must not let the older answer overwrite the newer one.
  const requestId = ++debtRequestId
  const page = currentPage.value
  try {
    loading.value = true
    errorMessage.value = ''

    const { data, error } = await supabase.rpc('list_member_debts', {
      p_search: searchQuery.value.trim() || null,
      p_limit: pageSize,
      p_offset: (page - 1) * pageSize,
    })
    if (error) throw error
    if (requestId !== debtRequestId) return

    const rows = (data || []) as (MemberDebtSummary & { total_count: number })[]
    totalCount.value = rows[0] ? Number(rows[0].total_count) : 0
    members.value = page === 1 ? rows : [...members.value, ...rows]
  } catch (error) {
    if (requestId !== debtRequestId) return
    console.error('Error fetching debts:', error)
    // A failed "load more" must not leave the page counter ahead of the rows that are on screen.
    if (page > 1) currentPage.value = page - 1
    errorMessage.value = t.value('debt.errorState')
    toast.error(t.value('debt.errorState'))
  } finally {
    if (requestId === debtRequestId) loading.value = false
  }
}

async function handleSearchChange(value: string) {
  searchQuery.value = value
  currentPage.value = 1
  await fetchDebts()
}

async function loadMore() {
  currentPage.value++
  await fetchDebts()
}

async function handleSinglePay(memberId: string) {
  await createPaymentForMembers([memberId])
}

async function handleGroupPay(memberIds: string[]) {
  await createPaymentForMembers(memberIds)
}

// One round trip: unpaid snapshots + group payment together (create_group_payment_for_members). Until that RPC exists on the
// database it answers "function not found" (PGRST202 / 42883) and the two older RPCs do the same job one after the other.
async function createGroupPayment(memberIds: string[]): Promise<GroupPaymentData | null> {
  const { data, error } = await supabase.rpc('create_group_payment_for_members', {
    p_member_ids: memberIds,
  })
  if (!error) return (data as GroupPaymentData | null) ?? null
  if (error.code !== 'PGRST202' && error.code !== '42883') throw error

  // 1. Unpaid snapshots of these members (one RPC; guests can pay too)
  const { data: rows, error: listError } = await supabase.rpc('list_unpaid_snapshots', {
    p_member_ids: memberIds,
  })
  if (listError) throw listError
  if (!rows || rows.length === 0) return null

  const snapshotIds: string[] = []
  const memberMap = new Map<string, { name: string; amount: number }>()
  ;(
    rows as {
      snapshot_id: string
      member_id: string
      member_name: string
      remaining_amount: number
    }[]
  ).forEach((row) => {
    snapshotIds.push(row.snapshot_id)
    const amount = Number(row.remaining_amount) || 0
    const current = memberMap.get(row.member_id)
    if (current) current.amount += amount
    else memberMap.set(row.member_id, { name: row.member_name || 'Unknown', amount })
  })

  // 2. Create (or reuse) the group payment
  const { data: rpcResponse, error: rpcError } = await supabase.rpc('create_group_payment', {
    p_snapshot_ids: snapshotIds,
  })
  if (rpcError) throw rpcError

  return {
    group_code: rpcResponse.group_code,
    total_amount: rpcResponse.total_amount,
    snapshot_ids: snapshotIds,
    member_count: memberMap.size,
    members: Array.from(memberMap.values()),
  }
}

// Ahead of the tap, but only where the user is heading (finger down or pointer over the QR button, or a group being
// picked): that payment is created and its QR image loaded into the browser cache, so the sheet only has to show them.
// Nothing is created for members nobody aims at: every payment is a row in group_payment_requests.
// The same URL the sheet draws is used, hence a cache hit.
const preloadedQr = new Set<string>()
function preloadQr(data: GroupPaymentData) {
  const bank = bankConfigStore.activeBank
  if (!bank) return
  const url = vietQrImageUrl(bank, data.total_amount, data.group_code)
  if (preloadedQr.has(url)) return
  preloadedQr.add(url)
  new Image().src = url
}
const payments = usePaymentPrefetch(createGroupPayment, preloadQr)

// Tapping a bank app leaves the page (full navigation), so coming back reloads it and the open sheet would be lost.
// The members being paid are kept for the tab so the sheet can reopen; a SPA route change clears them (onUnmounted).
const PENDING_PAY_KEY = 'pay:pending'
const PENDING_PAY_TTL_MS = 30 * 60_000
function rememberPending(memberIds: string[]) {
  try {
    sessionStorage.setItem(PENDING_PAY_KEY, JSON.stringify({ ids: memberIds, at: Date.now() }))
  } catch {}
}
function forgetPending() {
  try {
    sessionStorage.removeItem(PENDING_PAY_KEY)
  } catch {}
}
function takePending(): string[] | null {
  try {
    const raw = sessionStorage.getItem(PENDING_PAY_KEY)
    if (!raw) return null
    const { ids, at } = JSON.parse(raw)
    if (!Array.isArray(ids) || !ids.length || Date.now() - at > PENDING_PAY_TTL_MS) {
      forgetPending()
      return null
    }
    return ids
  } catch {
    return null
  }
}

async function createPaymentForMembers(memberIds: string[]) {
  rememberPending(memberIds)
  // Open the sheet at once with a placeholder: the RPC below takes a moment, the tap must answer now.
  selectedGroupPayment.value = null
  groupPaymentCompleted.value = false
  paymentLoading.value = true
  showPaymentModal.value = true
  try {
    const groupData = await payments.get(memberIds)
    if (!groupData) {
      forgetPending()
      showPaymentModal.value = false
      toast.info(t.value('debt.noDebt'))
      return
    }
    selectedGroupPayment.value = {
      ...groupData,
      member_count: groupData.member_count ?? groupData.members?.length ?? 0,
    }
  } catch (error: any) {
    console.error('Error creating payment:', error)
    forgetPending()
    showPaymentModal.value = false
    toast.error(error.message || t.value('debt.errorState'))
  } finally {
    paymentLoading.value = false
  }
}

function handlePayIntent(memberId: string) {
  void payments.warm([[memberId]])
}

// A group being picked: wait until the picking pauses, so each tick of a checkbox does not create a payment.
let selectionTimer: ReturnType<typeof setTimeout> | undefined
function handleSelectionChange(memberIds: string[]) {
  clearTimeout(selectionTimer)
  if (memberIds.length < 2) return
  selectionTimer = setTimeout(() => void payments.warm([memberIds]), 500)
}
onUnmounted(() => {
  clearTimeout(selectionTimer)
  forgetPending()
})

function handlePaymentComplete() {
  payments.clear() // amounts moved: never show a cached one after money arrived
  // Refresh debt data after payment completes, but keep the sheet open so the
  // success state remains visible until the user explicitly closes it.
  currentPage.value = 1
  groupPaymentCompleted.value = true
  paymentRefreshPromise = fetchDebts().finally(() => {
    paymentRefreshPromise = null
  })
}

async function handlePaymentModalClose() {
  forgetPending()
  showPaymentModal.value = false
  await nextTick()

  const shouldClearCompletedSelection = groupPaymentCompleted.value
  if (paymentRefreshPromise) {
    await paymentRefreshPromise
  }

  selectedGroupPayment.value = null
  if (shouldClearCompletedSelection) {
    debtTableKey.value += 1
  }
  groupPaymentCompleted.value = false
}

function handleCashPay(memberId: string) {
  const member = members.value.find((m) => m.member_id === memberId)
  if (!member) return
  selectedCashMember.value = {
    id: member.member_id,
    name: member.display_name,
    debt: member.total_debt,
  }
  showCashModal.value = true
}

function handleCashModalClose() {
  showCashModal.value = false
  selectedCashMember.value = null
}

async function handleCashSuccess() {
  currentPage.value = 1
  await fetchDebts()
  debtTableKey.value += 1
}

// Once the debt list is on screen, warm what the QR sheet needs (its code and the bank account) so a tap does not wait for them.
onMounted(async () => {
  const pending = takePending()
  if (pending) void createPaymentForMembers(pending)
  await fetchDebts()
  void loadPaymentQRModal().catch(() => {})
  void bankConfigStore.fetchConfigs().catch(() => {})
})
</script>

<template>
  <PageContainer width="Wide">
    <Alert v-if="forbidden" tone="Warning" variant="Box" class="mb-4" role="alert">
      {{ t('notFound.forbidden') }}
    </Alert>
    <PageHeader layout="Title" :title="t('debt.title')" class="mb-6" />

    <HomeDebtTable
      :key="debtTableKey"
      :members="members"
      :loading="loading"
      :has-more="hasMore"
      :search="searchQuery"
      :error-message="errorMessage"
      :is-admin="authStore.isAdmin"
      @update:search="handleSearchChange"
      @pay-single="handleSinglePay"
      @pay-group="handleGroupPay"
      @pay-cash="handleCashPay"
      @selection-change="handleSelectionChange"
      @pay-intent="handlePayIntent"
      @load-more="loadMore"
    />

    <PaymentQRModal
      v-if="showPaymentModal"
      :show="showPaymentModal"
      :snapshot="null"
      :group-data="selectedGroupPayment"
      :loading="paymentLoading"
      member-name=""
      @close="handlePaymentModalClose"
      @payment-complete="handlePaymentComplete"
    />
    <CashPaymentModal
      v-if="selectedCashMember"
      :show="showCashModal"
      :member-id="selectedCashMember.id"
      :member-name="selectedCashMember.name"
      :total-debt="selectedCashMember.debt"
      @close="handleCashModalClose"
      @success="handleCashSuccess"
    />
  </PageContainer>
</template>
