<script setup lang="ts">
import { ref, onMounted, onBeforeUnmount, computed, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { supabase } from '@/lib/supabase'
import type { SessionSummary } from '@/types'
import { formatTz } from '@/utils/datetime'
import { vi, enUS } from 'date-fns/locale'
import { Plus, ChevronRight } from 'lucide-vue-next'
import { useAuthStore } from '@/stores/auth'
import { useLangStore } from '@/stores/lang'
import { useToast } from 'vue-toastification'
import Alert from '@/components/ui/Alert.vue'
import Button from '@/components/ui/Button.vue'
import FilterChip from '@/components/ui/FilterChip.vue'
import Input from '@/components/ui/Input.vue'
import EmptyState from '@/components/ui/EmptyState.vue'
import PageContainer from '@/components/ui/PageContainer.vue'
import PageHeader from '@/components/ui/PageHeader.vue'
import SessionStatusBadge from '@/components/ui/SessionStatusBadge.vue'
import Spinner from '@/components/ui/Spinner.vue'

const authStore = useAuthStore()
const langStore = useLangStore()
const toast = useToast()

const t = computed(() => langStore.t)
const dateLocale = computed(() => (langStore.currentLang === 'vi' ? vi : enUS))

type StatusFilter = 'all' | SessionSummary['status']

const route = useRoute()
const router = useRouter()

const sessions = ref<SessionSummary[]>([])
const loading = ref(true)
const errorMessage = ref('')

// Non-admins only ever see finalized sessions; admins see every status.
const allowedStatuses = computed<SessionSummary['status'][]>(() =>
  authStore.isAdmin
    ? ['open', 'waiting_for_payment', 'done', 'cancelled']
    : ['waiting_for_payment', 'done'],
)

const queryString = (v: unknown) => (typeof v === 'string' ? v : '')
const searchText = ref(queryString(route.query.q))
const statusFilter = ref<StatusFilter>(
  allowedStatuses.value.includes(route.query.status as SessionSummary['status'])
    ? (route.query.status as StatusFilter)
    : 'all',
)

const countByStatus = computed(() => {
  const counts: Record<string, number> = {}
  for (const s of sessions.value) counts[s.status] = (counts[s.status] ?? 0) + 1
  return counts
})
const visibleSessions = computed(() =>
  statusFilter.value === 'all'
    ? sessions.value
    : sessions.value.filter((s) => s.status === statusFilter.value),
)

let requestId = 0
async function fetchSessions() {
  const current = ++requestId
  try {
    loading.value = true
    errorMessage.value = ''
    const { data, error } = await supabase.rpc('search_sessions_list', {
      p_query: searchText.value.trim() || null,
      p_status: allowedStatuses.value,
      p_limit: 100,
    })
    if (current !== requestId) return
    if (error) throw error
    sessions.value = (data as SessionSummary[]) || []
  } catch (error) {
    if (current !== requestId) return
    console.error('Error fetching sessions:', error)
    errorMessage.value = t.value('dashboard.loadError')
    toast.error(t.value('dashboard.loadError'))
  } finally {
    if (current === requestId) loading.value = false
  }
}

function syncQuery() {
  const query = { ...route.query }
  if (statusFilter.value === 'all') delete query.status
  else query.status = statusFilter.value
  if (searchText.value.trim()) query.q = searchText.value.trim()
  else delete query.q
  router.replace({ query })
}

let searchTimer: ReturnType<typeof setTimeout> | undefined
watch(searchText, () => {
  clearTimeout(searchTimer)
  searchTimer = setTimeout(() => {
    syncQuery()
    fetchSessions()
  }, 300)
})
watch(statusFilter, syncQuery)
onBeforeUnmount(() => clearTimeout(searchTimer))

const STATUS_DS = {
  open: 'Open',
  waiting_for_payment: 'Waiting For Payment',
  done: 'Done',
  cancelled: 'Cancelled',
} as const
const dsStatus = (s: string) => STATUS_DS[s as keyof typeof STATUS_DS] ?? 'Cancelled'

onMounted(fetchSessions)
watch(
  () => authStore.isAdmin,
  () => {
    if (!allowedStatuses.value.includes(statusFilter.value as SessionSummary['status'])) {
      statusFilter.value = 'all'
    }
    fetchSessions()
  },
)
</script>

<template>
  <PageContainer width="Wide">
    <PageHeader
      :layout="authStore.isAdmin ? 'Title Action' : 'Title'"
      :title="t('dashboard.title')"
      class="mb-6"
    >
      <template #actions>
        <Button
          v-if="authStore.isAdmin"
          as="RouterLink"
          to="/create-session?from=sessions"
          size="Default"
          variant="Primary"
          :leading-icon="Plus"
        >
          {{ t('dashboard.newSession') }}
        </Button>
      </template>
    </PageHeader>

    <Alert v-if="errorMessage" tone="Danger" variant="Box" class="mb-4">
      {{ errorMessage }}
    </Alert>

    <div class="mb-4 flex flex-col gap-3">
      <Input
        v-model="searchText"
        type="search"
        size="Default"
        :placeholder="t('dashboard.searchPlaceholder')"
        :aria-label="t('dashboard.searchPlaceholder')"
      />
      <div
        role="group"
        :aria-label="t('dashboard.filterLabel')"
        class="-mx-1 flex gap-2 overflow-x-auto px-1 py-1"
      >
        <FilterChip
          :selected="statusFilter === 'all'"
          :count="sessions.length"
          @click="statusFilter = 'all'"
        >
          {{ t('dashboard.filterAll') }}
        </FilterChip>
        <FilterChip
          v-for="status in allowedStatuses"
          :key="status"
          :selected="statusFilter === status"
          :count="countByStatus[status] ?? 0"
          @click="statusFilter = status"
        >
          {{ t(`common.${status}`) }}
        </FilterChip>
      </div>
    </div>

    <div v-if="loading" class="flex justify-center py-12">
      <Spinner size="48" tone="Brand" />
    </div>

    <EmptyState v-else-if="visibleSessions.length === 0" variant="Card">
      {{
        sessions.length === 0 && !searchText.trim()
          ? t('dashboard.noSessions')
          : t('dashboard.noMatches')
      }}
    </EmptyState>

    <div v-else class="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
      <router-link
        v-for="session in visibleSessions"
        :key="session.id"
        :to="`/session/${session.id}`"
        :aria-label="t('dashboard.sessionCardAria', { title: session.title })"
        class="flex flex-col gap-4 rounded-xl border border-line-divider bg-surface-card p-4 shadow-sm transition hover:shadow-md focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus focus-visible:ring-offset-2"
      >
        <div class="flex flex-col gap-3">
          <div class="flex items-start justify-between gap-3">
            <h2 class="text-xl font-bold text-fg-primary">{{ session.title }}</h2>
            <SessionStatusBadge :status="dsStatus(session.status)" />
          </div>
          <p class="text-sm font-bold capitalize text-fg-secondary">
            {{
              formatTz(session.start_time ?? session.session_date, 'EEEE, dd/MM/yyyy', {
                locale: dateLocale,
              })
            }}
          </p>
        </div>
        <div class="grid grid-cols-2 gap-3 text-sm text-fg-secondary">
          <span class="rounded-xl bg-surface-subtle px-3 py-2 font-bold tabular-nums">
            {{ session.total_intervals }} {{ t('dashboard.intervals') }}
          </span>
          <span class="rounded-xl bg-surface-subtle px-3 py-2 text-right font-bold tabular-nums">
            {{ session.total_registrations }} {{ t('dashboard.registrations') }}
          </span>
        </div>
        <div class="flex min-h-11 items-center justify-between text-sm font-bold text-fg-brand">
          {{ t('dashboard.viewDetails') }}
          <ChevronRight class="h-4 w-4" />
        </div>
      </router-link>
    </div>
  </PageContainer>
</template>
