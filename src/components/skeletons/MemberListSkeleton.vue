<script setup lang="ts">
import Skeleton from '@/components/ui/Skeleton.vue'
// Member list placeholder: cards on phones, table rows from md up (same split as the real list).
withDefaults(defineProps<{ count?: number }>(), { count: 6 })
</script>

<template>
  <div data-ds="Member List Skeleton">
    <div class="space-y-3 md:hidden">
      <div
        v-for="i in count"
        :key="`card-${i}`"
        class="flex items-center gap-3 rounded-xl border border-line-divider bg-surface-card p-4 shadow-sm"
      >
        <Skeleton shape="Circle" />
        <div class="flex flex-1 flex-col gap-2">
          <Skeleton class="w-1/2" />
          <Skeleton class="h-3 w-1/4" />
        </div>
        <Skeleton shape="Block" class="h-11 w-11" />
      </div>
    </div>
    <div
      class="hidden overflow-hidden rounded-lg border border-line-divider bg-surface-card shadow-sm md:block"
    >
      <div
        v-for="i in count"
        :key="`row-${i}`"
        class="flex items-center gap-6 border-b border-line-divider px-6 py-4 last:border-b-0"
      >
        <Skeleton class="w-48" />
        <Skeleton shape="Pill" class="h-6 w-20" />
        <Skeleton class="ml-auto w-16" />
        <Skeleton shape="Block" class="h-9 w-24" />
      </div>
    </div>
  </div>
</template>
