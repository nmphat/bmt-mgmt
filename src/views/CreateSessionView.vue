<script setup lang="ts">
import { ref, computed, watch } from 'vue'
import { supabase } from '@/lib/supabase'
import { useRouter } from 'vue-router'
import { useAuthStore } from '@/stores/auth'
import { useLangStore } from '@/stores/lang'
import { useToast } from 'vue-toastification'
import { ChevronLeft } from 'lucide-vue-next'
import { vi, enUS } from 'date-fns/locale'
import { courtTotal } from '@/utils/courtCost'
import { formatCurrency } from '@/utils/formatters'
import { formatTz, lastSundayYmd, zonedTimeToIso } from '@/utils/datetime'
import CourtBookingEditor from '@/components/session/CourtBookingEditor.vue'
import Alert from '@/components/ui/Alert.vue'
import Button from '@/components/ui/Button.vue'
import FilterChip from '@/components/ui/FilterChip.vue'
import FieldMessage from '@/components/ui/FieldMessage.vue'
import FormField from '@/components/ui/FormField.vue'
import Input from '@/components/ui/Input.vue'
import PageContainer from '@/components/ui/PageContainer.vue'
import PageHeader from '@/components/ui/PageHeader.vue'
import type { CourtBookingDraft } from '@/types'

const router = useRouter()
const authStore = useAuthStore()
const langStore = useLangStore()
const toast = useToast()
const t = computed(() => langStore.t)

const form = ref({
  title: '',
  // Default: the most recent Sunday (today if it is Sunday), 16:00-18:00 — the usual playing slot.
  date: lastSundayYmd(),
  startTime: '16:00',
  endTime: '18:00',
  courtFee: 0,
})

// Seeds newly added court slots so an admin isn't typing the same price into
// every one, and untouched courts follow it (see the watch below); p_price_per_hour stays hardcoded to 0.
const defaultCourtPrice = ref(0)

const bookings = ref<CourtBookingDraft[]>([
  {
    court_name: 'Sân 1',
    start_time: form.value.startTime,
    end_time: form.value.endTime,
    price_per_hour: 0,
  },
])

// Keep bookings in sync when session times change — only rows still matching
// the previous session times are updated; manually edited rows are left alone.
watch(
  () => [form.value.startTime, form.value.endTime] as const,
  ([newStart, newEnd], [oldStart, oldEnd]) => {
    bookings.value = bookings.value.map((b) =>
      b.start_time === oldStart && b.end_time === oldEnd
        ? { ...b, start_time: newStart, end_time: newEnd }
        : b,
    )
  },
)

// A court whose price still equals the previous default has not been edited by hand, so it follows the new
// default. Courts the admin priced themselves keep their price.
watch(defaultCourtPrice, (next, prev) => {
  const newPrice = Math.max(0, Number(next) || 0)
  const oldPrice = Math.max(0, Number(prev) || 0)
  bookings.value = bookings.value.map((b) =>
    b.price_per_hour === oldPrice ? { ...b, price_per_hour: newPrice } : b,
  )
})

const bookingsValid = ref(true)
const loading = ref(false)

const intervalPreview = computed(() => {
  const startParts = form.value.startTime.split(':').map(Number)
  const endParts = form.value.endTime.split(':').map(Number)
  const sh = startParts[0] ?? 0
  const sm = startParts[1] ?? 0
  const eh = endParts[0] ?? 0
  const em = endParts[1] ?? 0
  const minutes = eh * 60 + em - (sh * 60 + sm)
  return minutes > 0 ? Math.ceil(minutes / 30) : 0
})

const startDateTime = computed(() => zonedTimeToIso(form.value.date, form.value.startTime))
const endDateTime = computed(() => zonedTimeToIso(form.value.date, form.value.endTime))

const sessionTimeInvalid = computed(() => startDateTime.value >= endDateTime.value)

// Usual playing slots; one tap fills both times. Court slots that still match the old window follow (see the watch above).
const TIME_PRESETS = [
  { start: '16:00', end: '18:00' },
  { start: '17:00', end: '19:00' },
  { start: '18:00', end: '20:00' },
  { start: '19:00', end: '21:00' },
]
function applyPreset(p: { start: string; end: string }) {
  form.value.startTime = p.start
  form.value.endTime = p.end
}
const isPresetSelected = (p: { start: string; end: string }) =>
  form.value.startTime === p.start && form.value.endTime === p.end

// Live summary: what will be created, and why the button is disabled when it is.
const summaryDate = computed(() =>
  form.value.date
    ? formatTz(zonedTimeToIso(form.value.date, '12:00'), 'EEEE, dd/MM/yyyy', {
        locale: langStore.currentLang === 'vi' ? vi : enUS,
      })
    : '',
)
const summaryCourtTotal = computed(() => courtTotal(bookings.value))
const courtCount = computed(() => new Set(bookings.value.map((b) => b.court_name)).size)
const blockers = computed(() => {
  const list: string[] = []
  if (sessionTimeInvalid.value) list.push(t.value('createSession.endTimeError'))
  if (!bookingsValid.value) list.push(t.value('createSession.courtEndTimeError'))
  return list
})

async function createSession() {
  if (!authStore.user) return

  if (startDateTime.value >= endDateTime.value) {
    toast.error(t.value('createSession.endTimeError'))
    return
  }

  if (!bookingsValid.value) {
    toast.error(t.value('createSession.courtEndTimeError'))
    return
  }

  try {
    loading.value = true
    const startTime = startDateTime.value
    const endTime = endDateTime.value
    const pBookings = bookings.value.map((b) => ({
      court_name: b.court_name,
      start_time: zonedTimeToIso(form.value.date, b.start_time),
      end_time: zonedTimeToIso(form.value.date, b.end_time),
      price_per_hour: b.price_per_hour,
    }))

    const { data: sessionId, error } = await supabase.rpc('create_session_with_bookings', {
      p_title: form.value.title,
      p_start_time: startTime,
      p_end_time: endTime,
      p_price_per_hour: 0,
      p_shuttle_fee: 0,
      p_created_by: authStore.user.id,
      p_bookings: pBookings,
      p_court_fee_addon: form.value.courtFee,
    })

    if (error) throw error
    if (!sessionId) {
      toast.error(t.value('createSession.createError'))
      return
    }

    toast.success(t.value('toast.sessionCreated'))
    router.push({ name: 'session-detail', params: { id: sessionId }, query: { register: 'true' } })
  } catch (error: any) {
    console.error('Error creating session:', error)
    toast.error(error.message || t.value('createSession.createError'))
  } finally {
    loading.value = false
  }
}
</script>

<template>
  <PageContainer width="Narrow">
    <div class="mb-6">
      <Button
        as="RouterLink"
        to="/sessions"
        size="Default"
        variant="Ghost"
        :leading-icon="ChevronLeft"
      >
        {{ t('common.backToSessions') }}
      </Button>
    </div>

    <div class="rounded-xl border border-line-divider bg-surface-card p-4 shadow-sm sm:p-6">
      <PageHeader :title="t('createSession.title')" class="mb-6" />

      <form @submit.prevent="createSession" class="space-y-6">
        <FormField control-id="title" :label="t('session.title')" v-slot="{ controlProps }">
          <Input
            v-model="form.title"
            v-bind="controlProps"
            size="Default"
            type="text"
            required
            :placeholder="t('createSession.titlePlaceholder')"
          />
        </FormField>

        <FormField control-id="date" :label="t('createSession.date')" v-slot="{ controlProps }">
          <Input v-model="form.date" v-bind="controlProps" size="Default" type="date" required />
        </FormField>

        <div
          class="-mx-1 flex gap-2 overflow-x-auto px-1 pb-1"
          role="group"
          :aria-label="t('createSession.quickTimes')"
        >
          <FilterChip
            v-for="p in TIME_PRESETS"
            :key="p.start"
            :selected="isPresetSelected(p)"
            :data-testid="`preset-${p.start}`"
            @click="applyPreset(p)"
          >
            {{ p.start }}–{{ p.end }}
          </FilterChip>
        </div>

        <div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
          <FormField
            control-id="startTime"
            :label="t('createSession.startTime')"
            v-slot="{ controlProps }"
          >
            <Input
              v-model="form.startTime"
              v-bind="controlProps"
              size="Default"
              type="time"
              required
            />
          </FormField>
          <FormField control-id="endTime" :label="t('createSession.endTime')" message-tone="Error">
            <template #default="{ controlProps }">
              <Input
                v-model="form.endTime"
                v-bind="controlProps"
                size="Default"
                type="time"
                required
              />
            </template>
            <template v-if="sessionTimeInvalid" #message>
              {{ t('createSession.endTimeError') }}
            </template>
          </FormField>
        </div>

        <FieldMessage>
          {{ t('courtBooking.intervalPreview', { count: intervalPreview }) }}
        </FieldMessage>

        <FormField
          control-id="courtFee"
          :label="t('session.courtFeeAddon')"
          :message="t('session.courtFeeAddonHint')"
          v-slot="{ controlProps }"
        >
          <Input
            v-model.number="form.courtFee"
            v-bind="controlProps"
            size="Default"
            type="number"
            min="0"
            step="1000"
            required
          />
        </FormField>

        <FormField
          control-id="defaultCourtPrice"
          :label="t('session.defaultCourtPrice')"
          v-slot="{ controlProps }"
        >
          <Input
            v-model.number="defaultCourtPrice"
            v-bind="controlProps"
            size="Default"
            type="number"
            min="0"
            step="1000"
          />
        </FormField>

        <!-- Court Bookings -->
        <CourtBookingEditor
          v-model:bookings="bookings"
          :session-start="form.startTime"
          :session-end="form.endTime"
          :default-price="defaultCourtPrice"
          @update:valid="bookingsValid = $event"
        />

        <!-- Summary + submit stay above the bottom nav on mobile, within thumb reach -->
        <div
          data-testid="create-summary"
          class="sticky bottom-[calc(var(--bottom-nav-h)+env(safe-area-inset-bottom))] z-30 -mx-4 space-y-3 rounded-t-xl border-t border-line-divider bg-surface-card/95 px-4 pt-3 pb-3 shadow-[0_-8px_20px_rgba(15,23,42,0.08)] backdrop-blur sm:-mx-6 sm:px-6 md:bottom-0"
        >
          <dl class="grid grid-cols-2 gap-x-4 gap-y-1 text-sm">
            <dt class="text-fg-muted">{{ t('createSession.summaryWhen') }}</dt>
            <dd
              class="text-right font-bold tabular-nums text-fg-primary"
              data-testid="summary-when"
            >
              {{ summaryDate }} · {{ form.startTime }}–{{ form.endTime }}
            </dd>
            <dt class="text-fg-muted">{{ t('createSession.summarySlots') }}</dt>
            <dd class="text-right tabular-nums text-fg-primary" data-testid="summary-slots">
              {{
                t('createSession.summarySlotsValue', { slots: intervalPreview, courts: courtCount })
              }}
            </dd>
            <dt class="text-fg-muted">{{ t('createSession.summaryCourtTotal') }}</dt>
            <dd
              class="text-right font-bold tabular-nums text-fg-primary"
              data-testid="summary-total"
            >
              {{ formatCurrency(summaryCourtTotal + (Number(form.courtFee) || 0)) }}
            </dd>
          </dl>
          <Alert v-if="blockers.length" tone="Danger" size="Small" data-testid="summary-blockers">
            <ul class="list-inside list-disc">
              <li v-for="b in blockers" :key="b">{{ b }}</li>
            </ul>
          </Alert>
          <Button
            type="submit"
            size="Large"
            variant="Primary"
            :disabled="loading || !bookingsValid || sessionTimeInvalid"
            class="w-full"
          >
            {{ loading ? t('createSession.creating') : t('createSession.createButton') }}
          </Button>
        </div>
      </form>
    </div>
  </PageContainer>
</template>
