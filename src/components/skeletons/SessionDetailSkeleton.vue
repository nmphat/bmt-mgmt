<script setup lang="ts">
import Skeleton from '@/components/ui/Skeleton.vue'
// The session page before its data: overview card (title, status, two money tiles, actions) and the first
// sections as blocks, in the same order and widths as the real page.
</script>

<template>
  <div data-ds="Session Detail Skeleton" class="space-y-4">
    <section
      class="flex flex-col gap-5 rounded-xl border border-line-divider bg-surface-card p-4 shadow-sm md:p-6"
    >
      <div class="flex items-center justify-between gap-3">
        <Skeleton shape="Block" class="h-11 w-24" />
        <Skeleton shape="Block" class="size-11" />
      </div>
      <Skeleton class="h-8 w-2/3" />
      <Skeleton class="w-1/2" />
      <Skeleton shape="Pill" class="h-7 w-24" />
      <div class="grid gap-3 sm:grid-cols-2">
        <Skeleton shape="Block" class="h-[72px]" />
        <Skeleton shape="Block" class="h-[72px]" />
      </div>
      <Skeleton shape="Block" class="h-11" />
    </section>
    <section
      v-for="n in 3"
      :key="n"
      class="flex flex-col gap-4 rounded-xl border border-line-divider bg-surface-card p-4 shadow-sm md:p-6"
    >
      <Skeleton class="h-6 w-40" />
      <Skeleton shape="Block" class="h-24" />
    </section>
  </div>
</template>
