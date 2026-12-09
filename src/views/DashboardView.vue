<script setup lang="ts">
import { ref, onMounted, onBeforeUnmount, computed, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { supabase } from '@/lib/supabase'
import type { SessionSummary } from '@/types'
import { formatTz } from '@/utils/datetime'
import { vi, enUS } from 'date-fns/locale'
import { Plus, ChevronRight, SlidersHorizontal } from 'lucide-vue-next'
import { useAuthStore } from '@/stores/auth'
import { useLangStore } from '@/stores/lang'
import { useAppSettingsStore } from '@/stores/appSettings'
import { usePagedList } from '@/composables/usePagedList'
import { useToast } from 'vue-toastification'
import Alert from '@/components/ui/Alert.vue'
import Button from '@/components/ui/Button.vue'
import FilterChip from '@/components/ui/FilterChip.vue'
import Input from '@/components/ui/Input.vue'
import EmptyState from '@/components/ui/EmptyState.vue'
import LoadMore from '@/components/ui/LoadMore.vue'
import MultiSelectCombobox, { type ComboOption } from '@/components/ui/MultiSelectCombobox.vue'
import PageContainer from '@/components/ui/PageContainer.vue'
import PageHeader from '@/components/ui/PageHeader.vue'
import Select from '@/components/ui/Select.vue'
import SessionStatusBadge from '@/components/ui/SessionStatusBadge.vue'
import SessionCardSkeleton from '@/components/skeletons/SessionCardSkeleton.vue'
import SkeletonRegion from '@/components/skeletons/SkeletonRegion.vue'
import { useDelayedFlag } from '@/composables/useDelayedFlag'

const authStore = useAuthStore()
const langStore = useLangStore()
const appSettings = useAppSettingsStore()
const toast = useToast()

const t = computed(() => langStore.t)
const dateLocale = computed(() => (langStore.currentLang === 'vi' ? vi : enUS))

type StatusFilter = 'all' | SessionSummary['status']
type SortKey = 'status' | 'newest' | 'oldest' | 'registrations'
const SORT_KEYS: SortKey[] = ['status', 'newest', 'oldest', 'registrations']

const route = useRoute()
const router = useRouter()

// Non-admins only ever see finalized sessions; admins see every status.
const allowedStatuses = computed<SessionSummary['status'][]>(() =>
  authStore.isAdmin
    ? ['open', 'waiting_for_payment', 'done', 'cancelled']
    : ['waiting_for_payment', 'done'],
)

// Every filter lives in the URL (shareable, survives reload and back/forward).
const queryString = (v: unknown) => (typeof v === 'string' ? v : '')
const queryDate = (v: unknown) => (/^\d{4}-\d{2}-\d{2}$/.test(queryString(v)) ? queryString(v) : '')
const searchText = ref(queryString(route.query.q))
const statusFilter = ref<StatusFilter>(
  allowedStatuses.value.includes(route.query.status as SessionSummary['status'])
    ? (route.query.status as StatusFilter)
    : 'all',
)
const peopleFilter = ref<string[]>(queryString(route.query.people).split(',').filter(Boolean))
const dateFrom = ref(queryDate(route.query.from))
const dateTo = ref(queryDate(route.query.to))
const sortKey = ref<SortKey>(
  SORT_KEYS.includes(route.query.sort as SortKey) ? (route.query.sort as SortKey) : 'status',
)

const members = ref<ComboOption[]>([])
const activeFilterCount = computed(
  () =>
    (peopleFilter.value.length > 0 ? 1 : 0) +
    (dateFrom.value || dateTo.value ? 1 : 0) +
    (sortKey.value !== 'status' ? 1 : 0),
)
const hasAnyFilter = computed(
  () => activeFilterCount.value > 0 || statusFilter.value !== 'all' || !!searchText.value.trim(),
)
const showFilters = ref(activeFilterCount.value > 0)
const dateRangeInvalid = computed(
  () => !!dateFrom.value && !!dateTo.value && dateFrom.value > dateTo.value,
)

const list = usePagedList<SessionSummary>(async (offset, limit) => {
  const { data, error } = await supabase.rpc('list_sessions', {
    p_query: searchText.value.trim() || null,
    p_status: statusFilter.value === 'all' ? allowedStatuses.value : [statusFilter.value],
    p_member_ids: peopleFilter.value.length > 0 ? peopleFilter.value : null,
    p_from: dateFrom.value || null,
    p_to: dateTo.value || null,
    p_sort: sortKey.value,
    p_limit: limit,
    p_offset: offset,
    p_tz: appSettings.timezone,
  })
  if (error) throw error
  const rows = (data as (SessionSummary & { total_count: number })[]) || []
  return { rows, total: rows[0] ? Number(rows[0].total_count) : 0 }
})
const sessions = list.items
const firstLoad = computed(() => list.loading.value && sessions.value.length === 0)
const showSkeleton = useDelayedFlag(firstLoad)

async function fetchSessions() {
  if (dateRangeInvalid.value) return
  await list.reload()
  if (list.error.value) {
    console.error('Error fetching sessions:', list.error.value)
    toast.error(t.value('dashboard.loadError'))
  }
}
const errorMessage = computed(() => (list.error.value ? t.value('dashboard.loadError') : ''))

async function fetchMembers() {
  const { data, error } = await supabase.rpc('list_members')
  if (error) {
    console.error('Error fetching members:', error)
    return
  }
  members.value = ((data as { id: string; display_name: string }[]) || []).map((m) => ({
    value: m.id,
    label: m.display_name,
  }))
}

function syncQuery() {
  const query = { ...route.query }
  const set = (key: string, value: string) => (value ? (query[key] = value) : delete query[key])
  set('status', statusFilter.value === 'all' ? '' : statusFilter.value)
  set('q', searchText.value.trim())
  set('people', peopleFilter.value.join(','))
  set('from', dateFrom.value)
  set('to', dateTo.value)
  set('sort', sortKey.value === 'status' ? '' : sortKey.value)
  router.replace({ query })
}

function clearFilters() {
  searchText.value = ''
  statusFilter.value = 'all'
  peopleFilter.value = []
  dateFrom.value = ''
  dateTo.value = ''
  sortKey.value = 'status'
}

let filterTimer: ReturnType<typeof setTimeout> | undefined
watch([searchText, statusFilter, peopleFilter, dateFrom, dateTo, sortKey], () => {
  clearTimeout(filterTimer)
  filterTimer = setTimeout(() => {
    syncQuery()
    fetchSessions()
  }, 300)
})
onBeforeUnmount(() => clearTimeout(filterTimer))

const STATUS_DS = {
  open: 'Open',
  waiting_for_payment: 'Waiting For Payment',
  done: 'Done',
  cancelled: 'Cancelled',
} as const
const dsStatus = (s: string) => STATUS_DS[s as keyof typeof STATUS_DS] ?? 'Cancelled'

onMounted(() => {
  fetchSessions()
  fetchMembers()
})
watch(
  () => authStore.isAdmin,
  () => {
    if (statusFilter.value !== 'all' && !allowedStatuses.value.includes(statusFilter.value)) {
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
      <div class="flex gap-2">
        <Input
          v-model="searchText"
          type="search"
          size="Default"
          class="min-w-0 flex-1"
          :placeholder="t('dashboard.searchPlaceholder')"
          :aria-label="t('dashboard.searchPlaceholder')"
        />
        <button
          type="button"
          data-testid="filters-toggle"
          :aria-expanded="showFilters"
          aria-controls="session-filters"
          class="inline-flex min-h-11 shrink-0 items-center gap-2 rounded-control border border-line-divider bg-surface-card px-3 text-sm font-bold text-fg-secondary hover:bg-surface-subtle focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus focus-visible:ring-offset-2"
          @click="showFilters = !showFilters"
        >
          <SlidersHorizontal aria-hidden="true" class="size-4" />
          <span class="hidden sm:inline">{{ t('dashboard.filters') }}</span>
          <span
            v-if="activeFilterCount > 0"
            data-testid="filters-count"
            class="rounded-full bg-surface-brand-subtle px-2 text-xs tabular-nums text-fg-brand"
            >{{ activeFilterCount }}</span
          >
        </button>
      </div>

      <div
        role="group"
        :aria-label="t('dashboard.filterLabel')"
        class="-mx-1 flex gap-2 overflow-x-auto px-1 py-1"
      >
        <FilterChip :selected="statusFilter === 'all'" @click="statusFilter = 'all'">
          {{ t('dashboard.filterAll') }}
        </FilterChip>
        <FilterChip
          v-for="status in allowedStatuses"
          :key="status"
          :selected="statusFilter === status"
          @click="statusFilter = status"
        >
          {{ t(`common.${status}`) }}
        </FilterChip>
      </div>

      <div
        v-show="showFilters"
        id="session-filters"
        data-testid="session-filters"
        class="grid gap-3 rounded-xl border border-line-divider bg-surface-subtle p-3 items-start sm:grid-cols-2 lg:grid-cols-5"
      >
        <div class="flex flex-col gap-1 sm:col-span-2">
          <span class="text-xs font-bold text-fg-muted">{{ t('dashboard.filterPeople') }}</span>
          <MultiSelectCombobox
            v-model="peopleFilter"
            :options="members"
            :label="t('dashboard.anyone')"
            :search-placeholder="t('dashboard.searchPeople')"
            :empty-text="t('dashboard.noPeople')"
            :clear-label="t('dashboard.clear')"
            :done-label="t('dashboard.done')"
            :remove-label="(name: string) => t('dashboard.removePerson', { name })"
          />
        </div>
        <label class="flex flex-col gap-1 text-xs font-bold text-fg-muted">
          {{ t('dashboard.dateFrom') }}
          <Input v-model="dateFrom" type="date" size="Default" data-testid="date-from" />
        </label>
        <label class="flex flex-col gap-1 text-xs font-bold text-fg-muted">
          {{ t('dashboard.dateTo') }}
          <Input v-model="dateTo" type="date" size="Default" data-testid="date-to" />
        </label>
        <p
          v-if="dateRangeInvalid"
          role="alert"
          data-testid="date-range-error"
          class="text-sm font-semibold text-fg-danger sm:col-span-2 lg:col-span-5"
        >
          {{ t('dashboard.dateRangeInvalid') }}
        </p>
        <label
          class="flex flex-col gap-1 text-xs font-bold text-fg-muted sm:col-span-2 lg:col-span-1"
        >
          {{ t('dashboard.sortLabel') }}
          <Select v-model="sortKey" size="Default" data-testid="sort-select">
            <option v-for="key in SORT_KEYS" :key="key" :value="key">
              {{ t(`dashboard.sort.${key}`) }}
            </option>
          </Select>
        </label>
      </div>

      <div class="flex items-center justify-between gap-3 text-sm text-fg-muted">
        <span v-if="!list.loading.value" data-testid="result-count" class="font-semibold">
          {{ t('dashboard.resultCount', { count: list.total.value }) }}
        </span>
        <span v-else />
        <button
          v-if="hasAnyFilter"
          type="button"
          data-testid="clear-filters"
          class="min-h-11 rounded-control px-2 font-bold text-fg-brand hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus"
          @click="clearFilters"
        >
          {{ t('dashboard.clearFilters') }}
        </button>
      </div>
    </div>

    <!-- first load: a skeleton after 150 ms (nothing before it, never the empty state) -->
    <SkeletonRegion v-if="firstLoad">
      <div v-if="showSkeleton" class="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
        <SessionCardSkeleton v-for="index in 6" :key="`session-skeleton-${index}`" />
      </div>
    </SkeletonRegion>

    <EmptyState v-else-if="sessions.length === 0" variant="Card">
      {{ hasAnyFilter ? t('dashboard.noMatches') : t('dashboard.noSessions') }}
    </EmptyState>

    <!-- changing a filter keeps the rows on screen (dimmed) until the new answer arrives -->
    <div
      v-else
      :aria-busy="list.loading.value"
      :class="[
        'grid gap-4 transition-opacity sm:grid-cols-2 lg:grid-cols-3',
        list.loading.value ? 'opacity-60' : '',
      ]"
    >
      <router-link
        v-for="session in sessions"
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

    <LoadMore
      v-if="!list.loading.value"
      :remaining="list.remaining.value"
      :loading="list.loadingMore.value"
      :error="!!list.loadMoreError.value"
      :label="t('dashboard.loadMore')"
      :loading-label="t('common.loading')"
      :error-label="t('dashboard.loadMoreError')"
      @load="list.loadMore"
    />
  </PageContainer>
</template>
