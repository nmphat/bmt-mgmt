<script setup lang="ts">
import { computed } from 'vue'
import { Minus, Plus } from 'lucide-vue-next'
import IconButton from '@/components/ui/IconButton.vue'

// Minus / number / plus on one 44px line. The number is centred and tabular so the buttons never shift when
// the value gains a digit. Used wherever a small whole number is bumped (shuttle tubes).
const props = withDefaults(
  defineProps<{
    modelValue: number
    min?: number
    max?: number
    step?: number
    disabled?: boolean
    decreaseLabel: string
    increaseLabel: string
    inputLabel: string
    testId?: string
  }>(),
  { min: 0, max: undefined, step: 1, disabled: false, testId: undefined },
)
const emit = defineEmits<{ 'update:modelValue': [number] }>()

const atMin = computed(() => props.modelValue <= props.min)
const atMax = computed(() => props.max !== undefined && props.modelValue >= props.max)

function clamp(n: number): number {
  const v = Number.isFinite(n) ? n : props.min
  const lo = Math.max(props.min, v)
  return props.max === undefined ? lo : Math.min(props.max, lo)
}
function bump(delta: number) {
  emit('update:modelValue', clamp((Number(props.modelValue) || 0) + delta))
}
function onChange(e: Event) {
  const input = e.target as HTMLInputElement
  const next = clamp(parseFloat(input.value))
  input.value = String(next)
  emit('update:modelValue', next)
}
</script>

<template>
  <div
    data-ds="Stepper"
    :data-ds-state="disabled ? 'Disabled' : atMin ? 'Min' : atMax ? 'Max' : 'Default'"
    class="inline-flex h-control-md items-stretch gap-1"
  >
    <IconButton
      :icon="Minus"
      :label="decreaseLabel"
      :disabled="disabled || atMin"
      :data-testid="testId ? `dec-${testId}` : undefined"
      size="Default"
      shape="Square"
      variant="Outline"
      @click="bump(-step)"
    />
    <input
      :value="modelValue"
      :disabled="disabled"
      :min="min"
      :max="max"
      :step="step"
      :aria-label="inputLabel"
      :data-testid="testId ? `used-${testId}` : undefined"
      type="number"
      inputmode="numeric"
      class="h-full w-14 rounded-control border border-line-input bg-surface-card text-center text-base font-semibold tabular-nums text-fg-primary shadow-sm [appearance:textfield] focus:border-line-focus focus:outline-none focus-visible:ring-1 focus-visible:ring-line-focus disabled:cursor-not-allowed disabled:opacity-50 [&::-webkit-inner-spin-button]:appearance-none [&::-webkit-outer-spin-button]:appearance-none"
      @change="onChange"
    />
    <IconButton
      :icon="Plus"
      :label="increaseLabel"
      :disabled="disabled || atMax"
      :data-testid="testId ? `inc-${testId}` : undefined"
      size="Default"
      shape="Square"
      variant="Outline"
      @click="bump(step)"
    />
  </div>
</template>
