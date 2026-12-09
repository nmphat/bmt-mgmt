<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { ChevronLeft, Inbox } from 'lucide-vue-next'
import { useToast } from 'vue-toastification'
import { confirmAction } from '@/composables/useConfirm'
import { useLangStore } from '@/stores/lang'
import {
  useUnmatchedPaymentsStore,
  type UnmatchedCandidate,
  type UnmatchedPayment,
  type UnmatchedReason,
} from '@/stores/unmatchedPayments'
import { formatCurrency } from '@/utils/formatters'
import { formatDisplayDate, formatDisplayDateTime } from '@/utils/dateFormatters'
import Badge, { type BadgeTone } from '@/components/ui/Badge.vue'
import Button from '@/components/ui/Button.vue'
import EmptyState from '@/components/ui/EmptyState.vue'
import PageContainer from '@/components/ui/PageContainer.vue'
import PageHeader from '@/components/ui/PageHeader.vue'

const langStore = useLangStore()
const store = useUnmatchedPaymentsStore()
const toast = useToast()
const t = computed(() => langStore.t)
const lang = computed(() => langStore.currentLang)

const REASON: Record<UnmatchedReason, { key: string; tone: BadgeTone }> = {
  no_code: { key: 'unmatched.reasonNoCode', tone: 'Warning' },
  code_not_found: { key: 'unmatched.reasonCodeNotFound', tone: 'Danger' },
  group_overpay: { key: 'unmatched.reasonGroupOverpay', tone: 'Info' },
}

const loadError = ref(false)
const openId = ref<string | null>(null)
const candidates = ref<UnmatchedCandidate[]>([])
const loadingCandidates = ref(false)
const busyId = ref<string | null>(null) // transfer or snapshot being written

const errorMessage = (e: unknown) =>
  e instanceof Error ? e.message : String((e as any)?.message ?? e)

async function load() {
  loadError.value = false
  try {
    await store.fetchOpen()
  } catch (e) {
    console.error('Could not load unmatched payments:', e)
    loadError.value = true
  }
}

async function toggleAssign(item: UnmatchedPayment) {
  if (openId.value === item.id) {
    openId.value = null
    return
  }
  openId.value = item.id
  candidates.value = []
  loadingCandidates.value = true
  try {
    const rows = await store.fetchCandidates(item.id)
    if (openId.value === item.id) candidates.value = rows // ignore a slow answer for a panel already closed
  } catch (e) {
    toast.error(errorMessage(e))
  } finally {
    loadingCandidates.value = false
  }
}

async function assign(item: UnmatchedPayment, c: UnmatchedCandidate) {
  const ok = await confirmAction(
    t.value('unmatched.confirmAssign', {
      amount: formatCurrency(item.amount),
      name: c.member_name,
      session: c.session_title,
    }),
  )
  if (!ok) return
  busyId.value = c.snapshot_id
  try {
    await store.assign(item.id, c.snapshot_id)
    openId.value = null
    toast.success(t.value('unmatched.assigned'))
  } catch (e) {
    toast.error(errorMessage(e))
  } finally {
    busyId.value = null
  }
}

async function dismiss(item: UnmatchedPayment) {
  const ok = await confirmAction(
    t.value('unmatched.confirmDismiss', { amount: formatCurrency(item.amount) }),
    { danger: true },
  )
  if (!ok) return
  busyId.value = item.id
  try {
    await store.dismiss(item.id)
    if (openId.value === item.id) openId.value = null
    toast.success(t.value('unmatched.dismissed'))
  } catch (e) {
    toast.error(errorMessage(e))
  } finally {
    busyId.value = null
  }
}

onMounted(load)
</script>

<template>
  <PageContainer width="Narrow">
    <div class="mb-6">
      <Button as="RouterLink" to="/" size="Default" variant="Ghost" :leading-icon="ChevronLeft">
        {{ t('common.backToHome') }}
      </Button>
    </div>

    <PageHeader
      layout="Icon Title"
      :icon="Inbox"
      :title="t('unmatched.title')"
      :subtitle="t('unmatched.subtitle')"
      :level="1"
      class="mb-6"
    />

    <EmptyState v-if="store.loading && store.items.length === 0" align="Left" size="Small">
      {{ t('common.loading') }}
    </EmptyState>
    <EmptyState v-else-if="loadError" align="Left" size="Small">
      {{ t('unmatched.loadError') }}
      <Button size="Small" variant="Outline Brand" class="mt-3" @click="load">
        {{ t('common.retry') }}
      </Button>
    </EmptyState>
    <EmptyState v-else-if="store.items.length === 0" align="Left" size="Small">
      {{ t('unmatched.empty') }}
    </EmptyState>

    <ul v-else class="flex flex-col gap-4">
      <li
        v-for="item in store.items"
        :key="item.id"
        class="overflow-hidden rounded-xl border border-line-divider bg-surface-card shadow-sm"
      >
        <div class="flex flex-col gap-3 p-4">
          <div class="flex items-start justify-between gap-3">
            <div class="min-w-0">
              <p class="text-xl font-bold text-fg-primary">{{ formatCurrency(item.amount) }}</p>
              <p class="text-xs text-fg-faint">
                {{ formatDisplayDateTime(item.created_at, lang) }}
              </p>
            </div>
            <Badge size="Small" :tone="REASON[item.reason].tone">
              {{ t(REASON[item.reason].key) }}
            </Badge>
          </div>

          <p
            class="break-words rounded-lg bg-surface-subtle px-3 py-2 font-mono text-sm text-fg-secondary"
          >
            {{ item.content || '—' }}
          </p>

          <div class="flex flex-col gap-2 sm:flex-row">
            <Button
              size="Default"
              :variant="openId === item.id ? 'Secondary' : 'Primary'"
              class="w-full sm:w-auto"
              :disabled="busyId !== null"
              @click="toggleAssign(item)"
            >
              {{ t('unmatched.assign') }}
            </Button>
            <Button
              size="Default"
              variant="Outline Danger"
              class="w-full sm:w-auto"
              :disabled="busyId !== null"
              :loading="busyId === item.id"
              @click="dismiss(item)"
            >
              {{ t('unmatched.dismiss') }}
            </Button>
          </div>
        </div>

        <div v-if="openId === item.id" class="border-t border-line-divider bg-surface-subtle">
          <p class="px-4 pt-3 text-xs font-bold uppercase tracking-wide text-fg-faint">
            {{ t('unmatched.pickDebt') }}
          </p>
          <EmptyState v-if="loadingCandidates" align="Left" size="Small">
            {{ t('common.loading') }}
          </EmptyState>
          <EmptyState v-else-if="candidates.length === 0" align="Left" size="Small">
            {{ t('unmatched.noDebts') }}
          </EmptyState>
          <ul v-else class="max-h-96 overflow-y-auto">
            <li
              v-for="c in candidates"
              :key="c.snapshot_id"
              class="flex items-center gap-3 border-t border-line-subtle px-4 py-3 first:border-t-0"
            >
              <div class="min-w-0 flex-1">
                <p class="truncate text-sm font-bold text-fg-primary">{{ c.member_name }}</p>
                <p class="truncate text-xs text-fg-secondary">
                  {{ c.session_title }} · {{ formatDisplayDate(c.session_start, lang) }}
                </p>
                <div class="mt-1 flex flex-wrap items-center gap-1.5">
                  <span class="text-xs font-semibold text-fg-primary">
                    {{ t('unmatched.remaining', { amount: formatCurrency(c.remaining) }) }}
                  </span>
                  <Badge v-if="c.exact_amount" size="Small" tone="Success">
                    {{ t('unmatched.exactAmount') }}
                  </Badge>
                  <Badge v-if="c.name_hint" size="Small" tone="Brand">
                    {{ t('unmatched.nameMatch') }}
                  </Badge>
                </div>
              </div>
              <Button
                size="Small"
                variant="Outline Brand"
                :disabled="busyId !== null"
                :loading="busyId === c.snapshot_id"
                @click="assign(item, c)"
              >
                {{ t('unmatched.assignShort') }}
              </Button>
            </li>
          </ul>
        </div>
      </li>
    </ul>
  </PageContainer>
</template>
