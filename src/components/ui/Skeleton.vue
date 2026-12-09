<script setup lang="ts">
import { computed } from 'vue'

// A grey placeholder shaped like the content that is coming. Decorative (aria-hidden): the wrapping
// SkeletonRegion announces "loading" once. The pulse stops under prefers-reduced-motion.
export type SkeletonShape = 'Line' | 'Block' | 'Circle' | 'Pill'

const props = withDefaults(
  defineProps<{
    shape?: SkeletonShape
    /** Any Tailwind width/height utility, e.g. "w-1/2", "h-4", "size-10". */
    class?: string
  }>(),
  { shape: 'Line', class: '' },
)

const SHAPES: Record<SkeletonShape, string> = {
  Line: 'h-4 w-full rounded-sm',
  Block: 'h-16 w-full rounded-xl',
  Circle: 'size-10 rounded-full',
  Pill: 'h-11 w-28 rounded-full',
}
const classes = computed(() => [
  'block shrink-0 animate-pulse bg-surface-muted motion-reduce:animate-none',
  SHAPES[props.shape],
  props.class,
])
</script>

<template>
  <div data-ds="Skeleton" :data-ds-shape="shape" aria-hidden="true" :class="classes"></div>
</template>
