<script setup lang="ts">
import Button from '@/components/ui/Button.vue'

// "Load more" row under a paged list. Shows how many rows are still hidden; an inline error offers a retry.
defineProps<{
  remaining: number
  loading?: boolean
  error?: boolean
  label: string
  loadingLabel: string
  errorLabel: string
}>()
defineEmits<{ (e: 'load'): void }>()
</script>

<template>
  <div
    v-if="remaining > 0 || error"
    data-ds="Load More"
    class="mt-4 flex flex-col items-center gap-2"
  >
    <p v-if="error" role="alert" class="text-sm font-semibold text-fg-danger">{{ errorLabel }}</p>
    <Button
      size="Large"
      variant="Outline Brand"
      class="w-full sm:w-auto sm:min-w-56"
      :loading="loading"
      :disabled="loading"
      @click="$emit('load')"
    >
      {{ loading ? loadingLabel : `${label} (${remaining})` }}
    </Button>
  </div>
</template>
