<script setup lang="ts">
import Skeleton from '@/components/ui/Skeleton.vue'
// Generic list rows (label on the left, value / action on the right) for small lists: shuttle types, bank
// accounts, extra charges, a member's sessions, the profile's debt.
withDefaults(defineProps<{ count?: number }>(), { count: 3 })
</script>

<template>
  <div data-ds="List Rows Skeleton" class="divide-y divide-line-divider">
    <div v-for="i in count" :key="i" class="flex min-h-14 items-center justify-between gap-4 py-3">
      <div class="flex flex-1 flex-col gap-2">
        <Skeleton class="w-1/2" />
        <Skeleton class="h-3 w-1/3" />
      </div>
      <Skeleton shape="Block" class="h-9 w-20" />
    </div>
  </div>
</template>
