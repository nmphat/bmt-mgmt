<script setup lang="ts">
import Skeleton from '@/components/ui/Skeleton.vue'
// Same box as a mobile debt card: checkbox, name / amount / sessions, pay button.
</script>

<template>
  <div
    data-ds="Debt Card Skeleton"
    class="flex items-start gap-3 rounded-xl border border-line-divider bg-surface-card p-4 shadow-sm"
  >
    <Skeleton shape="Block" class="size-6 rounded-sm" />
    <div class="flex flex-1 flex-col gap-3">
      <Skeleton class="w-1/2" />
      <Skeleton class="h-8 w-2/3" />
      <Skeleton class="w-1/3" />
    </div>
    <Skeleton shape="Block" class="h-11 w-20" />
  </div>
</template>
