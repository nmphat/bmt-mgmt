<script setup lang="ts">
import { computed, ref } from 'vue'
import { TriangleAlert } from 'lucide-vue-next'
import { useLangStore } from '@/stores/lang'
import { useModalA11y } from '@/composables/useModalA11y'
import { confirmState, settleConfirm } from '@/composables/useConfirm'
import ModalPanel from '@/components/ui/ModalPanel.vue'
import ModalHeader from '@/components/ui/ModalHeader.vue'
import ModalFooter from '@/components/ui/ModalFooter.vue'
import Button from '@/components/ui/Button.vue'

const langStore = useLangStore()
const t = computed(() => langStore.t)

const dialogRef = ref<HTMLElement | null>(null)
useModalA11y(
  computed(() => confirmState.open),
  dialogRef,
  () => settleConfirm(false),
)
</script>

<template>
  <div
    v-if="confirmState.open"
    ref="dialogRef"
    tabindex="-1"
    role="alertdialog"
    aria-modal="true"
    aria-labelledby="confirm-dialog-title"
    aria-describedby="confirm-dialog-message"
    data-ds="Confirm Dialog"
    class="fixed inset-0 z-[110] outline-none"
  >
    <div
      class="flex min-h-dvh items-end justify-center px-0 text-center sm:items-center sm:px-4 sm:py-8"
    >
      <div
        data-ds="Modal Scrim"
        data-ds-style="Default"
        class="fixed inset-0 bg-surface-scrim/75"
        aria-hidden="true"
        @click="settleConfirm(false)"
      />
      <ModalPanel width="md">
        <template #header>
          <ModalHeader
            title-id="confirm-dialog-title"
            :title="t('common.confirm')"
            :icon="TriangleAlert"
            :close-label="t('common.cancel')"
            @close="settleConfirm(false)"
          />
        </template>
        <p id="confirm-dialog-message" class="py-5 text-base text-fg-secondary">
          {{ confirmState.message }}
        </p>
        <template #footer>
          <ModalFooter background="Gray" buttons="Two">
            <template #primary>
              <Button
                size="Default"
                :variant="confirmState.danger ? 'Danger' : 'Primary'"
                @click="settleConfirm(true)"
              >
                {{ confirmState.confirmLabel ?? t('common.confirm') }}
              </Button>
            </template>
            <template #secondary>
              <Button size="Default" variant="Secondary" @click="settleConfirm(false)">
                {{ t('common.cancel') }}
              </Button>
            </template>
          </ModalFooter>
        </template>
      </ModalPanel>
    </div>
  </div>
</template>
