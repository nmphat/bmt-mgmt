<script setup lang="ts">
import { computed, ref } from 'vue'
import { useToast } from 'vue-toastification'
import { useLangStore } from '@/stores/lang'
import { useAppSettingsStore } from '@/stores/appSettings'
import { formatTz } from '@/utils/datetime'
import FormField from '@/components/ui/FormField.vue'
import SectionHeader from '@/components/ui/SectionHeader.vue'
import Select from '@/components/ui/Select.vue'

const langStore = useLangStore()
const settings = useAppSettingsStore()
const toast = useToast()
const t = computed(() => langStore.t)

const COMMON_ZONES = [
  'Asia/Ho_Chi_Minh',
  'Asia/Bangkok',
  'Asia/Singapore',
  'Asia/Seoul',
  'Asia/Tokyo',
  'Australia/Sydney',
  'Europe/London',
  'America/New_York',
  'America/Los_Angeles',
  'UTC',
]
const zones = computed(() =>
  COMMON_ZONES.includes(settings.timezone) ? COMMON_ZONES : [settings.timezone, ...COMMON_ZONES],
)

const saving = ref(false)
// Preview of "now" in the selected zone, so the admin sees the effect before trusting it.
const preview = computed(() => formatTz(new Date(), 'dd/MM/yyyy HH:mm'))

async function onChange(e: Event) {
  const next = (e.target as HTMLSelectElement).value
  if (next === settings.timezone) return
  saving.value = true
  try {
    await settings.saveTimezone(next)
    toast.success(t.value('settings.timezoneSaved'))
  } catch (error: any) {
    toast.error(error.message || t.value('settings.timezoneError'))
  } finally {
    saving.value = false
  }
}
</script>

<template>
  <section class="mt-6 rounded-xl border border-line-divider bg-surface-card shadow-sm">
    <SectionHeader variant="Plain Title" :title="t('settings.timezoneTitle')" />
    <div class="space-y-2 px-5 pb-5">
      <FormField
        :label="t('settings.timezoneLabel')"
        :message="`${t('settings.timezoneHint')} ${preview}`"
        v-slot="{ controlProps }"
      >
        <Select
          v-bind="controlProps"
          :model-value="settings.timezone"
          :disabled="saving"
          size="Default"
          data-testid="timezone-select"
          @change="onChange"
        >
          <option v-for="z in zones" :key="z" :value="z">{{ z }}</option>
        </Select>
      </FormField>
    </div>
  </section>
</template>
