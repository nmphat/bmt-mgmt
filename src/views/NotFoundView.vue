<script setup lang="ts">
import { computed } from 'vue'
import { useLangStore } from '@/stores/lang'
import Button from '@/components/ui/Button.vue'
import EmptyState from '@/components/ui/EmptyState.vue'
import PageContainer from '@/components/ui/PageContainer.vue'

const t = computed(() => useLangStore().t)
</script>

<template>
  <PageContainer width="Narrow">
    <EmptyState variant="Card" :heading="t('notFound.title')">
      {{ t('notFound.body') }}
      <template #action>
        <Button as="RouterLink" to="/" size="Default" variant="Primary">
          {{ t('common.backToHome') }}
        </Button>
      </template>
    </EmptyState>
  </PageContainer>
</template>
