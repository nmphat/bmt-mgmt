<script setup lang="ts">
import { computed, ref, watch, onMounted, onUnmounted } from 'vue'
import { Copy, Check, Download, ChevronDown } from 'lucide-vue-next'
import type { CostSnapshot, GroupPaymentData } from '@/types'
import { useLangStore } from '@/stores/lang'
import { useBankConfigStore } from '@/stores/bankConfig'
import { qrPngBlob, vietQrImageUrl } from '@/utils/vietqr'
import { useBankApps, isMobileDevice } from '@/composables/useBankApps'
import { buildBankDeeplink, type BankApp } from '@/utils/bankDeeplink'
import { supabase } from '@/lib/supabase'
import { useToast } from 'vue-toastification'
import { useModalA11y } from '@/composables/useModalA11y'
import ModalPanel from '@/components/ui/ModalPanel.vue'
import ModalHeader from '@/components/ui/ModalHeader.vue'
import ModalFooter from '@/components/ui/ModalFooter.vue'
import Badge from '@/components/ui/Badge.vue'
import Button from '@/components/ui/Button.vue'
import Alert from '@/components/ui/Alert.vue'

const langStore = useLangStore()
const bankConfigStore = useBankConfigStore()
const toast = useToast()
const t = computed(() => langStore.t)

const props = defineProps<{
  show: boolean
  snapshot: CostSnapshot | null
  memberName: string
  groupData?: GroupPaymentData | null
  isPaid?: boolean
}>()

const emit = defineEmits<{
  (e: 'close'): void
  (e: 'payment-complete'): void
}>()

const copied = ref(false)
const pollTimer = ref<number | null>(null)
const isPaymentComplete = ref(false)

const remainingAmount = computed(() => {
  if (props.groupData) return props.groupData.total_amount
  if (!props.snapshot) return 0
  return props.snapshot.final_amount - props.snapshot.paid_amount
})

const paymentInfo = computed(() => {
  if (props.groupData) return props.groupData.group_code
  if (!props.snapshot) return ''
  return `${props.snapshot.payment_code} ${props.memberName}`
})

const qrUrl = computed(() => {
  if (!props.snapshot && !props.groupData) return ''
  const bankConfig = bankConfigStore.activeBank
  if (!bankConfig) return ''
  return vietQrImageUrl(bankConfig, remainingAmount.value, paymentInfo.value)
})

async function copyPaymentCode() {
  if (!paymentInfo.value) return
  if (!navigator.clipboard?.writeText) {
    toast.error(t.value('payment.copyFailed'))
    return
  }

  try {
    await navigator.clipboard.writeText(paymentInfo.value)
    copied.value = true
    setTimeout(() => {
      copied.value = false
    }, 2000)
  } catch (error) {
    console.error('Error copying payment code:', error)
    toast.error(t.value('payment.copyFailed'))
  }
}

const copiedAccount = ref(false)
async function copyAccountNumber() {
  const bank = bankConfigStore.activeBank
  if (!bank) return
  if (!navigator.clipboard?.writeText) {
    toast.error(t.value('payment.copyFailed'))
    return
  }
  try {
    await navigator.clipboard.writeText(bank.account_number)
    copiedAccount.value = true
    setTimeout(() => {
      copiedAccount.value = false
    }, 2000)
  } catch (error) {
    console.error('Error copying account number:', error)
    toast.error(t.value('payment.copyFailed'))
  }
}

// Save the QR as an image: the share sheet gets the file only (so "Save image" and the banking apps see a picture),
// else a plain download.
const isSaving = ref(false)
async function saveQr() {
  if (isSaving.value || !qrUrl.value) return
  isSaving.value = true
  try {
    const blob = await qrPngBlob(qrUrl.value)
    const file = new File([blob], `badminton_qr_${paymentCode.value}.png`, { type: 'image/png' })
    if (navigator.canShare?.({ files: [file] })) {
      await navigator.share({ files: [file] })
    } else {
      const a = document.createElement('a')
      a.href = URL.createObjectURL(blob)
      a.download = file.name
      a.click()
      setTimeout(() => URL.revokeObjectURL(a.href), 1000)
    }
  } catch (error) {
    if ((error as Error).name !== 'AbortError') {
      console.error('Error saving QR image:', error)
      toast.error(t.value('payment.saveQrFailed'))
    }
  } finally {
    isSaving.value = false
  }
}

// Open the payer's banking app (mobile). Only some apps prefill the transfer (see utils/bankDeeplink); the others just
// open, so the transfer content is copied first. The <a> navigation stays inside the tap: the copy is not awaited.
const isMobile = isMobileDevice()
const { autofill, others } = useBankApps()
const showMoreApps = ref(false)
const showApps = computed(
  () =>
    isMobile &&
    !!bankConfigStore.activeBank &&
    remainingAmount.value > 0 &&
    (autofill.value.length > 0 || others.value.length > 0),
)
// Only the code goes into the deeplink note (bank apps accept plain text); the QR still carries "code + name".
const paymentCode = computed(() =>
  props.groupData ? props.groupData.group_code : (props.snapshot?.payment_code ?? ''),
)
function deeplinkFor(app: BankApp) {
  const bank = bankConfigStore.activeBank
  if (!bank) return '#'
  return buildBankDeeplink(app.appId, {
    accountNumber: bank.account_number,
    bankCode: bank.bank_id,
    accountName: bank.account_name,
    amount: remainingAmount.value,
    note: paymentCode.value,
    returnUrl: window.location.href, // after paying the bank app brings the user back to this page
  })
}
function onAppClick() {
  void copyPaymentCode()
}

const formatCurrency = (value: number) => {
  return new Intl.NumberFormat(langStore.currentLang === 'vi' ? 'vi-VN' : 'en-US', {
    style: 'currency',
    currency: 'VND',
    maximumFractionDigits: 0,
  }).format(value)
}

const groupInstructionParts = computed(() =>
  t
    .value('payment.groupInstructions', { count: groupMemberCount.value, code: '{code}' })
    .split('{code}'),
)
const groupMemberCount = computed(() => {
  if (!props.groupData) return 0
  // Fallback to members.length if member_count is missing from RPC response
  return props.groupData.member_count ?? props.groupData.members?.length ?? 0
})

const groupMembers = computed(() => props.groupData?.members ?? [])

const toFiniteNumber = (value: unknown) => {
  const numberValue = typeof value === 'number' ? value : Number(value)
  return Number.isFinite(numberValue) ? numberValue : null
}

const isSnapshotPaid = (snapshot: {
  status?: string | null
  paid_amount?: unknown
  final_amount?: unknown
}) => {
  if (snapshot.status === 'paid') return true

  const paidAmount = toFiniteNumber(snapshot.paid_amount)
  const finalAmount = toFiniteNumber(snapshot.final_amount)

  return paidAmount !== null && finalAmount !== null && paidAmount >= finalAmount
}

async function checkPaymentStatus(): Promise<boolean> {
  try {
    if (props.groupData) {
      const snapshotIds = Array.from(new Set(props.groupData.snapshot_ids ?? []))
      const { data, error } = await supabase.rpc('get_snapshots_payment_status', {
        p_snapshot_ids: snapshotIds.length > 0 ? snapshotIds : null,
        p_payment_code: snapshotIds.length > 0 ? null : props.groupData.group_code,
      })

      if (error) {
        console.error('Error checking group payment status:', error)
        return false
      }

      if (!data || data.length === 0) return false
      if (snapshotIds.length > 0 && data.length !== snapshotIds.length) return false

      return data.every(isSnapshotPaid)
    } else if (props.snapshot) {
      // For single payment, check the specific snapshot
      const { data, error } = await supabase.rpc('get_snapshots_payment_status', {
        p_snapshot_ids: [props.snapshot.id],
        p_payment_code: null,
      })

      if (error) {
        console.error('Error checking payment status:', error)
        return false
      }

      const row = data?.[0]
      return row ? isSnapshotPaid(row) : false
    }
    return false
  } catch (error) {
    console.error('Exception checking payment status:', error)
    return false
  }
}

function startPolling() {
  if (!props.show) return
  if (pollTimer.value) return
  if (props.isPaid || isPaymentComplete.value) return

  pollTimer.value = window.setInterval(pollOnce, 5000) // Poll every 5 seconds
}

async function pollOnce() {
  if (!props.show || props.isPaid || isPaymentComplete.value) return
  const isPaid = await checkPaymentStatus()
  if (isPaid) {
    isPaymentComplete.value = true
    stopPolling()
    emit('payment-complete')
  }
}

// Back from the banking app the page is visible again: ask right away instead of waiting for the next tick.
function onVisible() {
  if (document.visibilityState === 'visible') void pollOnce()
}

function stopPolling() {
  if (pollTimer.value) {
    clearInterval(pollTimer.value)
    pollTimer.value = null
  }
}

function handleClose() {
  stopPolling()
  emit('close')
}

const dialogRef = ref<HTMLElement | null>(null)
useModalA11y(
  computed(() => props.show),
  dialogRef,
  () => handleClose(),
)

async function ensureBankConfig() {
  try {
    await bankConfigStore.fetchConfigs()
  } catch (error) {
    console.error('Error loading bank config:', error)
    toast.error(t.value('payment.bankConfigLoadError'))
  }
}

// Watch for modal show/hide to start/stop polling. `immediate`: Home creates the modal already open (v-if + :show), so
// without it the bank account was never loaded (QR `<img src="">`) and polling never started.
watch(
  () => props.show,
  async (newShow) => {
    if (newShow && !props.isPaid) {
      await ensureBankConfig()
      startPolling()
    } else {
      stopPolling()
      copied.value = false
      if (!newShow) {
        isPaymentComplete.value = false
      }
    }
  },
  { immediate: true },
)

onMounted(() => document.addEventListener('visibilitychange', onVisible))

// Cleanup on unmount
onUnmounted(() => {
  stopPolling()
  document.removeEventListener('visibilitychange', onVisible)
})
</script>

<template>
  <div
    v-if="show"
    ref="dialogRef"
    tabindex="-1"
    class="fixed inset-0 z-[100] outline-none"
    aria-labelledby="modal-title"
    role="dialog"
    aria-modal="true"
  >
    <div
      class="flex min-h-dvh items-end justify-center px-0 text-center sm:items-center sm:px-4 sm:py-8"
    >
      <!-- Background overlay -->
      <div
        data-ds="Modal Scrim"
        data-ds-style="Default"
        class="fixed inset-0 bg-surface-scrim/75 transition-opacity"
        aria-hidden="true"
        @click="handleClose"
      ></div>

      <ModalPanel width="lg">
        <template #header>
          <ModalHeader
            title-id="modal-title"
            :title="
              isPaid || isPaymentComplete
                ? t('payment.paymentSuccess')
                : props.groupData
                  ? t('payment.groupPaymentFor', { count: groupMemberCount })
                  : t('payment.paymentFor', { name: memberName })
            "
            :close-label="t('common.cancel')"
            @close="handleClose"
          />
        </template>

        <div
          v-if="snapshot || groupData"
          data-ds="Payment QR Body"
          :data-ds-state="isPaid || isPaymentComplete ? 'Paid' : 'Pending'"
          class="flex flex-col items-center gap-5 bg-surface-card py-5"
        >
          <!-- Paid State -->
          <div
            v-if="isPaid || isPaymentComplete"
            data-ds="Result State"
            data-ds-style="Circle"
            class="flex flex-col items-center gap-3 py-8 text-center"
            aria-live="polite"
          >
            <div
              data-ds="Icon Tile"
              data-ds-style="Success Circle"
              class="flex size-20 items-center justify-center rounded-full bg-status-success animate-bounce motion-reduce:animate-none"
            >
              <Check aria-hidden="true" class="size-12 stroke-[3px] text-fg-success" />
            </div>
            <p class="text-xl font-bold text-fg-primary">
              {{ t('payment.thanks') }}
            </p>
            <p class="max-w-sm text-base text-fg-secondary">{{ t('payment.qrSuccess') }}</p>
          </div>

          <!-- Pending State -->
          <template v-else>
            <div
              data-ds="Amount Panel"
              data-ds-tone="Brand"
              class="flex w-full flex-col items-center gap-1 rounded-xl border border-line-brand-muted bg-surface-brand-subtle p-4"
            >
              <span class="text-sm font-bold text-fg-brand-strong">{{
                t('payment.amountToPay')
              }}</span>
              <span class="text-3xl font-bold text-fg-brand-strong tabular-nums">{{
                formatCurrency(remainingAmount)
              }}</span>
            </div>

            <Alert
              v-if="!qrUrl && bankConfigStore.loaded"
              tone="Warning"
              size="Default"
              variant="Box"
              data-testid="qr-no-bank"
              class="w-full"
            >
              {{ t('payment.noBankConfigured') }}
            </Alert>
            <div
              v-else
              data-ds="QR Image"
              data-ds-style="Dashed"
              class="rounded-xl border-2 border-dashed border-line-divider bg-surface-card p-2 shadow-sm"
            >
              <img
                :src="qrUrl"
                :alt="
                  props.groupData
                    ? t('payment.groupPaymentFor', { count: groupMemberCount })
                    : t('payment.paymentFor', { name: memberName })
                "
                class="h-64 w-64 max-w-full object-contain"
              />
            </div>

            <div
              data-ds="Transfer Code Card"
              data-ds-style="Modal"
              :data-ds-state="copied ? 'Copied' : 'Default'"
              class="flex w-full flex-col gap-2 rounded-xl border border-line-brand-muted bg-surface-brand-subtle p-4"
            >
              <div class="flex items-center justify-between gap-3">
                <span class="text-sm font-bold text-fg-brand-strong">{{
                  t('payment.transferContent')
                }}</span>
                <button
                  type="button"
                  data-ds="Copy Button"
                  :data-ds-state="copied ? 'Copied' : 'Default'"
                  class="inline-flex h-control-md items-center gap-1 rounded-control px-3 text-sm font-bold text-fg-brand transition hover:bg-surface-brand-muted hover:text-fg-brand-strong focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus"
                  :aria-label="t('payment.copyCode')"
                  @click="copyPaymentCode"
                >
                  <template v-if="!copied">
                    <Copy class="size-4" /> {{ t('payment.copyCode') }}
                  </template>
                  <template v-else>
                    <Check class="size-4 text-fg-success" /> {{ t('payment.copied') }}
                  </template>
                </button>
              </div>
              <p class="break-all font-mono text-xl font-bold text-fg-brand-deep">
                {{ paymentInfo }}
              </p>
              <p class="text-sm italic text-fg-brand-strong">
                <template v-if="props.groupData">
                  <span
                    >{{ groupInstructionParts[0] }}<strong>{{ props.groupData.group_code }}</strong
                    >{{ groupInstructionParts[1] }}</span
                  >
                </template>
                <template v-else>
                  {{ t('payment.keepCodeNote') }}
                </template>
              </p>
            </div>

            <!-- Open the banking app (mobile) -->
            <div v-if="showApps" data-testid="pay-bank-apps" class="flex w-full flex-col gap-3">
              <p class="text-center text-xs font-bold uppercase tracking-widest text-fg-disabled">
                {{ t('payment.openBankApp') }}
              </p>
              <div class="grid grid-cols-3 gap-2">
                <a
                  v-for="app in autofill"
                  :key="app.appId"
                  :href="deeplinkFor(app)"
                  data-testid="bank-app-autofill"
                  class="relative flex flex-col items-center gap-1 rounded-xl border-2 border-line-brand-muted bg-surface-brand-subtle p-2 pt-4 transition active:scale-[0.97] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus"
                  @click="onAppClick"
                >
                  <Badge size="Small" tone="Brand" class="absolute -top-2">
                    {{ t('payment.autofillBadge') }}
                  </Badge>
                  <img :src="app.appLogo" :alt="app.appName" class="size-10 object-contain" />
                  <span class="text-center text-[11px] font-bold leading-tight text-fg-primary">
                    {{ app.appName }}
                  </span>
                </a>
              </div>
              <button
                v-if="others.length"
                type="button"
                data-testid="bank-apps-more"
                class="flex items-center justify-center gap-1 rounded-control text-sm font-bold text-fg-muted transition-colors hover:text-fg-brand focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus"
                :aria-expanded="showMoreApps"
                @click="showMoreApps = !showMoreApps"
              >
                {{ t('payment.moreBanks') }}
                <ChevronDown
                  aria-hidden="true"
                  class="size-4 transition-transform"
                  :class="{ 'rotate-180': showMoreApps }"
                />
              </button>
              <template v-if="showMoreApps">
                <div class="grid grid-cols-4 gap-2">
                  <a
                    v-for="app in others"
                    :key="app.appId"
                    :href="deeplinkFor(app)"
                    data-testid="bank-app-other"
                    class="flex flex-col items-center gap-1 rounded-xl border border-line-divider bg-surface-card p-2 transition active:scale-[0.97] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus"
                    @click="onAppClick"
                  >
                    <img :src="app.appLogo" :alt="app.appName" class="size-8 object-contain" />
                    <span class="text-center text-[10px] leading-tight text-fg-secondary">
                      {{ app.appName }}
                    </span>
                  </a>
                </div>
                <p class="text-center text-xs text-fg-muted">{{ t('payment.otherAppHint') }}</p>
              </template>
            </div>

            <Button
              v-if="qrUrl"
              size="Default"
              variant="Outline Brand"
              data-testid="save-qr"
              class="w-full"
              :leading-icon="Download"
              :loading="isSaving"
              :disabled="isSaving"
              @click="saveQr"
            >
              {{ t('payment.saveQr') }}
            </Button>

            <!-- Manual transfer -->
            <div
              v-if="bankConfigStore.activeBank"
              data-testid="pay-bank-info"
              class="w-full divide-y divide-line-subtle rounded-xl border border-line-divider text-left"
            >
              <p
                class="px-4 py-2 text-center text-xs font-bold uppercase tracking-widest text-fg-disabled"
              >
                {{ t('payment.bankInfo') }}
              </p>
              <div class="flex items-center justify-between gap-3 px-4 py-3">
                <span class="text-sm text-fg-muted">{{ t('payment.bank') }}</span>
                <span class="font-bold text-fg-primary">{{
                  bankConfigStore.activeBank.bank_id
                }}</span>
              </div>
              <button
                type="button"
                data-testid="copy-account"
                class="flex w-full items-center justify-between gap-3 px-4 py-3 text-left focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-line-focus"
                @click="copyAccountNumber"
              >
                <span class="text-sm text-fg-muted">{{ t('payment.accountNumber') }}</span>
                <span class="flex items-center gap-2 font-mono font-bold text-fg-primary">
                  {{ bankConfigStore.activeBank.account_number }}
                  <Check v-if="copiedAccount" aria-hidden="true" class="size-4 text-fg-success" />
                  <Copy v-else aria-hidden="true" class="size-4 text-fg-brand" />
                </span>
              </button>
              <div class="flex items-center justify-between gap-3 px-4 py-3">
                <span class="text-sm text-fg-muted">{{ t('payment.accountName') }}</span>
                <span class="text-right font-bold text-fg-primary">
                  {{ bankConfigStore.activeBank.account_name }}
                </span>
              </div>
            </div>

            <!-- Group Members Breakdown -->
            <div
              v-if="props.groupData"
              class="w-full rounded-xl border border-line-divider bg-surface-subtle p-3"
            >
              <p class="mb-2 px-1 text-sm font-bold text-fg-muted">
                {{ t('session.memberBreakdown') }}
              </p>
              <div class="flex max-h-40 flex-col gap-1 overflow-y-auto">
                <div
                  v-for="m in groupMembers"
                  :key="m.name"
                  data-ds="Amount List Item"
                  data-ds-style="Simple"
                  class="flex items-center justify-between gap-3 rounded-lg bg-surface-card px-3 py-2 text-sm"
                >
                  <span class="min-w-0 font-bold text-fg-secondary">{{ m.name }}</span>
                  <span class="shrink-0 font-bold text-fg-primary tabular-nums">{{
                    formatCurrency(m.amount)
                  }}</span>
                </div>
              </div>
            </div>

            <Alert tone="Neutral" align="Center" class="w-full" aria-live="polite">
              <p>{{ t('payment.qrStatusNote') }}</p>
            </Alert>
          </template>
        </div>

        <template #footer>
          <ModalFooter background="Gray" buttons="One" class="qr-modal-footer-safe">
            <template #primary>
              <Button
                size="Default"
                :variant="isPaid || isPaymentComplete ? 'Success' : 'Primary'"
                @click="handleClose"
              >
                {{
                  isPaid || isPaymentComplete
                    ? t('payment.confirmAndClose')
                    : t('payment.doneButton')
                }}
              </Button>
            </template>
          </ModalFooter>
        </template>
      </ModalPanel>
    </div>
  </div>
</template>

<style scoped>
.qr-modal-footer-safe {
  padding-bottom: calc(0.75rem + env(safe-area-inset-bottom));
}
</style>
