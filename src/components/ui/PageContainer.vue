<script setup lang="ts">
// Single page-width contract for every routed view. The outer element owns the gutters, the inner one the
// max width, so a Wide page lines up edge to edge with the App Header (same 76rem inner width).
export type PageContainerWidth = 'Wide' | 'Narrow'

withDefaults(defineProps<{ width?: PageContainerWidth }>(), { width: 'Wide' })

const WIDTHS: Record<PageContainerWidth, string> = {
  Wide: 'max-w-[var(--page-max-w)]',
  Narrow: 'max-w-[var(--page-max-w-narrow)]',
}
</script>

<template>
  <div data-ds="Page Container" :data-ds-width="width" class="px-4 py-6 sm:px-6 lg:px-8">
    <div :class="['mx-auto w-full min-w-0', WIDTHS[width]]">
      <slot />
    </div>
  </div>
</template>
