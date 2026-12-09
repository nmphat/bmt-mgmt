<script setup lang="ts">
import { ref, onMounted, computed, nextTick, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { supabase } from '@/lib/supabase'
import type { MemberSessionDetail, GroupPaymentData } from '@/types'
import { useLangStore } from '@/stores/lang'
import { ArrowLeft, CreditCard, QrCode } from 'lucide-vue-next'
import PaymentQRModal from '@/components/PaymentQRModal.vue'
import { useToast } from 'vue-toastification'
import { formatTz } from '@/utils/datetime'
import { vi, enUS } from 'date-fns/locale'
import { mergeTimeIntervals } from '@/utils/time'
import Button from '@/components/ui/Button.vue'
import EmptyState from '@/components/ui/EmptyState.vue'
import IconButton from '@/components/ui/IconButton.vue'
import PageContainer from '@/components/ui/PageContainer.vue'
import PageHeader from '@/components/ui/PageHeader.vue'
import PaymentStatusBadge from '@/components/ui/PaymentStatusBadge.vue'
import Skeleton from '@/components/ui/Skeleton.vue'
import ListRowsSkeleton from '@/components/skeletons/ListRowsSkeleton.vue'
import SkeletonRegion from '@/components/skeletons/SkeletonRegion.vue'
import { useDelayedFlag } from '@/composables/useDelayedFlag'
import TableHeaderCell from '@/components/ui/TableHeaderCell.vue'

const route = useRoute()
const router = useRouter()
const langStore = useLangStore()
const t = computed(() => langStore.t)
const toast = useToast()
const dateLocale = computed(() => (langStore.currentLang === 'vi' ? vi : enUS))

const memberId = computed(() => String(route.params.id ?? ''))
const memberName = ref('')
const totalDebt = ref(0)
const sessions = ref<MemberSessionDetail[]>([])
const loading = ref(true)
const showSkeleton = useDelayedFlag(loading)
const showPaymentModal = ref(false)
const selectedSnapshot = ref<any>(null) // using any to bypass type mismatch if needed, or cast
const selectedGroupPayment = ref<GroupPaymentData | null>(null)
const sessionIntervalsMap = ref<Record<string, string>>({}) // snapshot_id -> time string
const showAllMobileSessions = ref(false)
const mobileSessionLimit = 4
const visibleMobileSessions = computed(() =>
  showAllMobileSessions.value ? sessions.value : sessions.value.slice(0, mobileSessionLimit),
)

const loadError = ref(false)
const notFound = ref(false)

async function fetchMemberDetails() {
  const id = memberId.value
  try {
    loading.value = true
    loadError.value = false
    notFound.value = false

    // One RPC: member, debt, session history and attended intervals (finalised snapshots only).
    const { data, error } = await supabase.rpc('get_member_detail', { p_member_id: id })
    if (error) throw error
    if (id !== memberId.value) return // the route moved on while this was loading

    if (!data) {
      notFound.value = true
      memberName.value = ''
      totalDebt.value = 0
      sessions.value = []
      sessionIntervalsMap.value = {}
      return
    }

    const detail = data as {
      display_name: string
      total_debt: number
      sessions: MemberSessionDetail[]
      intervals: { session_id: string; start_time: string; end_time: string }[]
    }
    memberName.value = detail.display_name
    totalDebt.value = Number(detail.total_debt) || 0
    sessions.value = detail.sessions ?? []

    const grouped: Record<string, { start_time: string; end_time: string }[]> = {}
    for (const row of detail.intervals ?? []) {
      ;(grouped[row.session_id] ??= []).push({ start_time: row.start_time, end_time: row.end_time })
    }
    const map: Record<string, string> = {}
    for (const s of sessions.value) {
      const list = grouped[s.session_id]
      map[s.snapshot_id] = list && list.length > 0 ? mergeTimeIntervals(list) : '-'
    }
    sessionIntervalsMap.value = map
  } catch (error: any) {
    console.error('Error fetching member details:', error)
    loadError.value = true
    toast.error(t.value('toast.error', { message: error.message }))
  } finally {
    loading.value = false
  }
}

async function handlePayAll() {
  try {
    const unpaidSessions = sessions.value.filter((s) => s.status !== 'paid')
    if (unpaidSessions.length === 0) {
      toast.info(t.value('debt.noDebt'))
      return
    }

    const ids = unpaidSessions.map((s) => s.snapshot_id)

    const { data: groupData, error: rpcError } = await supabase.rpc('create_group_payment', {
      p_snapshot_ids: ids,
    })

    if (rpcError) throw rpcError

    selectedGroupPayment.value = {
      group_code: groupData.group_code,
      total_amount: groupData.total_amount,
      snapshot_ids: ids,
      member_count: 1,
      members: [
        {
          name: memberName.value,
          amount: unpaidSessions.reduce((sum, session) => sum + session.remaining_amount, 0),
        },
      ],
    }
    selectedSnapshot.value = null
    showPaymentModal.value = true
  } catch (error: any) {
    console.error('Error creating group payment:', error)
    toast.error(error.message)
  }
}

function handleSinglePay(session: MemberSessionDetail) {
  // Construct a snapshot-like object for the modal
  selectedSnapshot.value = {
    id: session.snapshot_id,
    payment_code: session.payment_code,
    final_amount: session.final_amount,
    paid_amount: session.paid_amount,
    member_id: memberId.value,
  }
  selectedGroupPayment.value = null
  showPaymentModal.value = true
}

function openSessionDetail(sessionId: string) {
  router.push(`/session/${sessionId}`)
}

async function handlePaymentModalClose() {
  showPaymentModal.value = false
  await nextTick()
  selectedSnapshot.value = null
  selectedGroupPayment.value = null
}

const formatCurrency = (value: number) => {
  return new Intl.NumberFormat(langStore.currentLang === 'vi' ? 'vi-VN' : 'en-US', {
    style: 'currency',
    currency: 'VND',
    maximumFractionDigits: 0,
  }).format(value)
}

function getTranslation(key: string, params: any = {}) {
  // Safe wrapper if needed, or just use t.value
  return t.value(key, params)
}

onMounted(fetchMemberDetails)
// Navigating member -> member reuses this component: reload instead of showing the previous person.
watch(memberId, fetchMemberDetails)

// router.back() leaves the app when this page was opened directly (shared link); fall back to the list.
function goBack() {
  if (window.history.state?.back) router.back()
  else router.push('/members')
}
</script>

<template>
  <PageContainer width="Wide">
    <!-- Header -->
    <PageHeader layout="Back Title" :title="memberName" :subtitle="t('debt.history')" class="mb-6">
      <template #leading>
        <IconButton
          :icon="ArrowLeft"
          :label="t('common.back')"
          size="Default"
          shape="Round"
          variant="Ghost"
          @click="goBack"
        />
      </template>
    </PageHeader>

    <!-- Not found / load error: say so (with retry) instead of showing an empty person with 0 debt -->
    <div
      v-if="!loading && (notFound || loadError)"
      data-testid="member-detail-problem"
      class="rounded-xl border border-line-divider bg-surface-card p-8 text-center shadow-sm"
      role="alert"
    >
      <p class="text-base font-semibold text-fg-primary">
        {{ notFound ? t('member.notFound') : t('member.detailLoadError') }}
      </p>
      <div class="mt-4 flex justify-center gap-2">
        <Button v-if="loadError" size="Default" variant="Primary" @click="fetchMemberDetails">
          {{ t('common.retry') }}
        </Button>
        <Button size="Default" variant="Ghost" @click="goBack">{{ t('common.back') }}</Button>
      </div>
    </div>

    <!-- Debt Summary Card -->
    <div
      v-if="loading || (!notFound && !loadError)"
      class="mb-8 flex flex-col gap-4 rounded-xl border border-line-divider bg-surface-card p-6 shadow-sm sm:flex-row sm:items-center sm:justify-between"
    >
      <div class="flex flex-col gap-1">
        <span class="text-sm font-bold text-fg-muted uppercase tracking-wider">{{
          t('debt.totalDebt')
        }}</span>
        <div class="flex items-baseline">
          <Skeleton v-if="loading" class="h-9 w-40" />
          <span
            v-else
            class="text-3xl font-bold"
            :class="totalDebt > 0 ? 'text-fg-danger' : 'text-fg-primary'"
          >
            {{ formatCurrency(totalDebt) }}
          </span>
        </div>
      </div>
      <Button
        v-if="totalDebt > 0"
        size="Default"
        variant="Primary"
        :leading-icon="CreditCard"
        :aria-label="`${t('debt.payAll')}: ${memberName}`"
        @click="handlePayAll"
      >
        {{ t('debt.payAll') }}
      </Button>
    </div>

    <!-- Session History -->
    <div
      v-if="loading || (!notFound && !loadError)"
      class="bg-surface-card shadow-sm rounded-xl border border-line-divider overflow-hidden"
    >
      <SkeletonRegion v-if="loading">
        <ListRowsSkeleton v-if="showSkeleton" :count="4" class="px-4" />
      </SkeletonRegion>
      <template v-else>
        <div class="md:hidden">
          <EmptyState v-if="sessions.length === 0" variant="Plain" align="Center">
            {{ t('debt.emptyBody') }}
          </EmptyState>
          <article
            v-for="session in visibleMobileSessions"
            :key="session.snapshot_id"
            class="group flex cursor-pointer flex-col gap-4 border-b border-line-subtle p-4 last:border-b-0 transition hover:bg-surface-subtle focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-line-focus"
            role="link"
            tabindex="0"
            :aria-label="t('dashboard.sessionCardAria', { title: session.session_title })"
            @click="openSessionDetail(session.session_id)"
            @keydown.enter.prevent="openSessionDetail(session.session_id)"
            @keydown.space.prevent="openSessionDetail(session.session_id)"
          >
            <div class="flex items-start justify-between gap-3">
              <div class="min-w-0">
                <h2
                  class="text-base font-bold text-fg-primary transition group-hover:text-fg-brand"
                >
                  {{ session.session_title }}
                </h2>
                <p class="mt-1 text-sm text-fg-muted">
                  {{ formatTz(session.start_time, 'dd/MM/yyyy HH:mm', { locale: dateLocale }) }}
                </p>
              </div>
              <PaymentStatusBadge
                :status="
                  session.status === 'paid'
                    ? 'Paid'
                    : session.status === 'partial'
                      ? 'Partial'
                      : 'Pending'
                "
              />
            </div>

            <dl class="grid grid-cols-2 gap-3 text-sm">
              <div>
                <dt class="font-bold text-fg-muted">{{ t('session.time') }}</dt>
                <dd class="mt-1 text-fg-primary">
                  {{ sessionIntervalsMap[session.snapshot_id] || '-' }}
                </dd>
              </div>
              <div>
                <dt class="font-bold text-fg-muted">{{ t('debt.cost') }}</dt>
                <dd class="mt-1 text-right font-bold text-fg-primary">
                  {{ formatCurrency(session.final_amount) }}
                </dd>
              </div>
              <div>
                <dt class="font-bold text-fg-muted">{{ t('session.courtFee') }}</dt>
                <dd class="mt-1 text-fg-primary">{{ formatCurrency(session.court_fee_amount) }}</dd>
              </div>
              <div>
                <dt class="font-bold text-fg-muted">{{ t('session.shuttleFee') }}</dt>
                <dd class="mt-1 text-right text-fg-primary">
                  {{ formatCurrency(session.shuttle_fee_amount) }}
                </dd>
              </div>
              <div>
                <dt class="font-bold text-fg-muted">{{ t('debt.paid') }}</dt>
                <dd class="mt-1 text-fg-primary">{{ formatCurrency(session.paid_amount) }}</dd>
              </div>
              <div>
                <dt class="font-bold text-fg-muted">{{ t('debt.remaining') }}</dt>
                <dd
                  class="mt-1 text-right font-bold"
                  :class="session.remaining_amount > 0 ? 'text-fg-danger' : 'text-fg-primary'"
                >
                  {{ formatCurrency(session.remaining_amount) }}
                </dd>
              </div>
            </dl>

            <div class="flex justify-end">
              <Button
                v-if="session.status !== 'paid'"
                size="Default"
                variant="Primary"
                :leading-icon="QrCode"
                :title="t('payment.scanQR')"
                :aria-label="`${t('payment.scanQR')}: ${session.session_title}`"
                @click.stop="handleSinglePay(session)"
              >
                {{ t('debt.createPaymentQR') }}
              </Button>
            </div>
          </article>
          <div v-if="sessions.length > mobileSessionLimit" class="p-4">
            <Button
              size="Default"
              variant="Outline Brand"
              class="w-full"
              @click="showAllMobileSessions = !showAllMobileSessions"
            >
              {{
                showAllMobileSessions
                  ? t('debt.showFewerSessions')
                  : t('debt.showMoreSessions', { count: sessions.length - mobileSessionLimit })
              }}
            </Button>
          </div>
        </div>
        <div class="hidden overflow-x-auto md:block">
          <table class="min-w-full">
            <thead>
              <tr>
                <TableHeaderCell>{{ t('debt.sessionName') }}</TableHeaderCell>
                <TableHeaderCell align="Right">{{ t('debt.cost') }}</TableHeaderCell>
                <TableHeaderCell>{{ t('session.time') }}</TableHeaderCell>
                <TableHeaderCell align="Right">{{ t('session.courtFee') }}</TableHeaderCell>
                <TableHeaderCell align="Right">{{ t('session.shuttleFee') }}</TableHeaderCell>
                <TableHeaderCell align="Right">{{ t('debt.remaining') }}</TableHeaderCell>
                <TableHeaderCell align="Center">{{ t('debt.status') }}</TableHeaderCell>
                <TableHeaderCell align="Center">{{ t('debt.action') }}</TableHeaderCell>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="session in sessions"
                :key="session.snapshot_id"
                class="group cursor-pointer border-b border-line-divider last:border-b-0 hover:bg-surface-subtle focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-line-focus"
                role="link"
                tabindex="0"
                :aria-label="t('dashboard.sessionCardAria', { title: session.session_title })"
                @click="openSessionDetail(session.session_id)"
                @keydown.enter.prevent="openSessionDetail(session.session_id)"
                @keydown.space.prevent="openSessionDetail(session.session_id)"
              >
                <td class="min-w-[12rem] break-words px-6 py-4 text-base">
                  <div class="font-bold text-fg-primary transition group-hover:text-fg-brand">
                    {{ session.session_title }}
                  </div>
                  <div class="text-sm text-fg-muted">
                    {{ formatTz(session.start_time, 'dd/MM/yyyy HH:mm', { locale: dateLocale }) }}
                  </div>
                </td>
                <td class="px-6 py-4 whitespace-nowrap text-right text-base text-fg-muted">
                  {{ formatCurrency(session.final_amount) }}
                </td>
                <td class="px-6 py-4 whitespace-nowrap text-left text-base text-fg-muted">
                  {{ sessionIntervalsMap[session.snapshot_id] || '-' }}
                </td>
                <td class="px-6 py-4 whitespace-nowrap text-right text-base text-fg-muted">
                  {{ formatCurrency(session.court_fee_amount) }}
                </td>
                <td class="px-6 py-4 whitespace-nowrap text-right text-base text-fg-muted">
                  {{ formatCurrency(session.shuttle_fee_amount) }}
                </td>
                <td
                  class="px-6 py-4 whitespace-nowrap text-right text-base font-bold"
                  :class="session.remaining_amount > 0 ? 'text-fg-danger' : 'text-fg-primary'"
                >
                  {{ formatCurrency(session.remaining_amount) }}
                </td>
                <td class="px-6 py-4 whitespace-nowrap text-center">
                  <PaymentStatusBadge
                    :status="
                      session.status === 'paid'
                        ? 'Paid'
                        : session.status === 'partial'
                          ? 'Partial'
                          : 'Pending'
                    "
                  />
                </td>
                <td class="px-6 py-4 whitespace-nowrap text-center">
                  <IconButton
                    v-if="session.status !== 'paid'"
                    :icon="QrCode"
                    :label="`${t('payment.scanQR')}: ${session.session_title}`"
                    :title="t('payment.scanQR')"
                    size="Default"
                    shape="Round"
                    variant="Outline"
                    @click.stop="handleSinglePay(session)"
                  />
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </template>
    </div>

    <PaymentQRModal
      :show="showPaymentModal"
      :snapshot="selectedSnapshot"
      :group-data="selectedGroupPayment"
      :member-name="memberName"
      @close="handlePaymentModalClose"
      @payment-complete="fetchMemberDetails"
    />
  </PageContainer>
</template>
