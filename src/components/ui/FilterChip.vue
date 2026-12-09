<script setup lang="ts">
// Toggle chip for list filters. A native button with aria-pressed; the optional count sits in the chip.
withDefaults(defineProps<{ selected?: boolean; count?: number }>(), {
  selected: false,
  count: undefined,
})
</script>

<template>
  <button
    type="button"
    data-ds="Filter Chip"
    :data-ds-selected="String(selected)"
    :aria-pressed="selected"
    :class="[
      'inline-flex min-h-11 shrink-0 items-center gap-2 whitespace-nowrap rounded-full border px-4 text-sm font-bold transition focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus focus-visible:ring-offset-2',
      selected
        ? 'border-line-brand-emphasis bg-surface-brand-subtle text-fg-brand'
        : 'border-line-divider bg-surface-card text-fg-secondary hover:bg-surface-subtle',
    ]"
  >
    <slot />
    <span v-if="count !== undefined" class="tabular-nums text-fg-muted">{{ count }}</span>
  </button>
</template>
