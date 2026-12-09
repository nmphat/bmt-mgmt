<script setup lang="ts">
import Skeleton from '@/components/ui/Skeleton.vue'
// Same box as a session card in the list: title + badge, date, two count tiles, details row.
</script>

<template>
  <div
    data-ds="Session Card Skeleton"
    class="flex flex-col gap-4 rounded-xl border border-line-divider bg-surface-card p-4 shadow-sm"
  >
    <div class="flex flex-col gap-3">
      <div class="flex items-start justify-between gap-3">
        <Skeleton class="h-7 w-2/3" />
        <Skeleton shape="Pill" class="h-7 w-20" />
      </div>
      <Skeleton class="w-1/2" />
    </div>
    <div class="grid grid-cols-2 gap-3">
      <Skeleton shape="Block" class="h-10" />
      <Skeleton shape="Block" class="h-10" />
    </div>
    <div class="flex min-h-11 items-center justify-between">
      <Skeleton class="w-24" />
      <Skeleton class="size-4" />
    </div>
  </div>
</template>
