<script setup lang="ts">
import { computed } from 'vue'
import { useLangStore } from '@/stores/lang'

// Wraps a group of Skeleton blocks: one polite "loading" announcement for the whole group.
const langStore = useLangStore()
const label = computed(() => langStore.t('common.loading'))
</script>

<template>
  <div role="status" aria-busy="true" data-ds="Skeleton Region">
    <span class="sr-only">{{ label }}</span>
    <slot />
  </div>
</template>
