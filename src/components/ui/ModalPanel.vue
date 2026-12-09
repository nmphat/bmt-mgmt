<script setup lang="ts">
// Figma set "Modal Panel" (components/modal_panel.py): the dialog surface only. The dialog root, the centering
// wrapper and the scrim stay in each modal file. Slots: `header`, default (scrolling body), `footer`.
export type ModalPanelWidth = 'md' | 'lg'

// `fullOnMobile`: fills the screen below `sm` (a bottom sheet is too short for a long body on a phone).
withDefaults(defineProps<{ width?: ModalPanelWidth; fullOnMobile?: boolean }>(), {
  width: 'md',
  fullOnMobile: false,
})

const WIDTHS: Record<ModalPanelWidth, string> = { md: 'sm:max-w-md', lg: 'sm:max-w-lg' }
</script>

<template>
  <div
    data-ds="Modal Panel"
    :data-ds-width="width"
    :class="[
      'relative z-10 flex w-full flex-col overflow-hidden bg-surface-card text-left shadow-xl sm:max-h-[88dvh] sm:rounded-xl',
      fullOnMobile ? 'h-dvh sm:h-auto' : 'max-h-[88dvh] rounded-t-2xl',
      WIDTHS[width],
    ]"
  >
    <slot name="header" />
    <div class="flex-1 overflow-y-auto px-4 sm:px-6">
      <slot />
    </div>
    <slot name="footer" />
  </div>
</template>
