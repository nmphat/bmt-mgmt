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

// Radius per shape. Default width/height apply only when the caller did not size that axis itself:
// two competing Tailwind width utilities on one element resolve by stylesheet order, not by "the last one".
const RADIUS: Record<SkeletonShape, string> = {
  Line: 'rounded-sm',
  Block: 'rounded-xl',
  Circle: 'rounded-full',
  Pill: 'rounded-full',
}
const DEFAULT_W: Record<SkeletonShape, string> = {
  Line: 'w-full',
  Block: 'w-full',
  Circle: '',
  Pill: 'w-28',
}
const DEFAULT_H: Record<SkeletonShape, string> = {
  Line: 'h-4',
  Block: 'h-16',
  Circle: '',
  Pill: 'h-11',
}
const hasWidth = (c: string) => /(^|\s)(w|size)-/.test(c)
const hasHeight = (c: string) => /(^|\s)(h|size)-/.test(c)
const classes = computed(() => [
  'block shrink-0 animate-pulse bg-surface-muted motion-reduce:animate-none',
  RADIUS[props.shape],
  !hasWidth(props.class) && (props.shape === 'Circle' ? 'size-10' : DEFAULT_W[props.shape]),
  !hasHeight(props.class) && props.shape !== 'Circle' && DEFAULT_H[props.shape],
  props.class,
])
</script>

<template>
  <div data-ds="Skeleton" :data-ds-shape="shape" aria-hidden="true" :class="classes"></div>
</template>
