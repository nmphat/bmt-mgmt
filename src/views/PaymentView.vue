<script setup lang="ts">
import { computed, onMounted, onUnmounted } from 'vue'
import { useRoute } from 'vue-router'
import {
  Share2,
  Copy,
  Check,
  Loader2,
  ArrowLeft,
  Download,
  ChevronDown,
  CircleCheck,
} from 'lucide-vue-next'
import { formatCurrency } from '@/utils/formatters'
import { useLangStore } from '@/stores/lang'
import { useBankConfigStore } from '@/stores/bankConfig'
import { qrPngBlob, vietQrImageUrl } from '@/utils/vietqr'
import { usePaymentPolling } from '@/composables/usePaymentPolling'
import { useBankApps, isMobileDevice } from '@/composables/useBankApps'
import { buildBankDeeplink, type BankApp } from '@/utils/bankDeeplink'
import { ref } from 'vue'
import { useToast } from 'vue-toastification'
import Badge from '@/components/ui/Badge.vue'
import Button from '@/components/ui/Button.vue'

const route = useRoute()
const langStore = useLangStore()
const t = computed(() => langStore.t)
const toast = useToast()

// Query params come from a shared link: never put unchecked text into a QR URL, a title or a share message.
const rawCode = computed(
  () => (Array.isArray(route.query.code) ? route.query.code[0] : route.query.code) ?? '',
)
const rawAmount = computed(
  () => (Array.isArray(route.query.amount) ? route.query.amount[0] : route.query.amount) ?? '',
)
const code = computed(() =>
  /^[A-Za-z0-9]{4,24}$/.test(String(rawCode.value)) ? String(rawCode.value) : '',
)
const linkAmount = computed(() => {
  const n = Number(rawAmount.value)
  return Number.isInteger(n) && n > 0 && n <= 1_000_000_000 ? n : 0
})
const isValid = computed(() => code.value !== '' && linkAmount.value > 0)

// Live status. The amount drawn in the QR comes from the DB (what is still owed), never from the URL: editing the link
// cannot change it. The link amount is only the fallback (old links, RPC error, unknown code).
const {
  data: pay,
  loaded,
  startPolling,
  stopPolling,
} = usePaymentPolling(() => (isValid.value ? code.value : ''))
const success = computed(() => pay.value.found && pay.value.success)
const amount = computed(() =>
  pay.value.found
    ? Math.max(pay.value.remaining ?? pay.value.total - pay.value.paid, 0)
    : linkAmount.value,
)
// Hold the QR until the first status answer so it is not drawn twice with two amounts; never block it for long.
const waited = ref(false)
const ready = computed(() => loaded.value || waited.value)

// Bank account comes from the DB only; nothing is prefilled, so "not configured" is a real state.
const bankStore = useBankConfigStore()
const bankError = ref(false)
onMounted(async () => {
  try {
    await bankStore.fetchConfigs()
  } catch {
    bankError.value = true
  }
})

const qrUrl = computed(() => {
  const bank = bankStore.activeBank
  if (!bank) return ''
  return vietQrImageUrl(bank, amount.value, code.value)
})
const noBank = computed(() => bankStore.loaded && !bankStore.activeBank)

const copied = ref(false)
const copyCode = async () => {
  try {
    await navigator.clipboard.writeText(code.value)
    copied.value = true
    setTimeout(() => (copied.value = false), 2000)
  } catch (err) {
    console.error('Copy failed:', err)
  }
}

const copiedAccount = ref(false)
const copyAccount = async () => {
  const bank = bankStore.activeBank
  if (!bank) return
  try {
    await navigator.clipboard.writeText(bank.account_number)
    copiedAccount.value = true
    setTimeout(() => (copiedAccount.value = false), 2000)
  } catch (err) {
    console.error('Copy failed:', err)
  }
}

const isSharing = ref(false)
const sharePayment = async () => {
  if (isSharing.value) return
  isSharing.value = true

  const shareTitle = t.value('payment.shareTitle', { code: code.value })
  const shareText = t.value('payment.shareText', {
    amount: formatCurrency(amount.value),
    code: code.value,
  })

  try {
    // The QR image is a nice-to-have: if it cannot be turned into a PNG the link and text are still shared.
    let file: File | null = null
    try {
      file = new File([await qrPngBlob(qrUrl.value)], `badminton_qr_${code.value}.png`, {
        type: 'image/png',
      })
    } catch (imageError) {
      console.error('QR image unavailable, sharing the link only:', imageError)
    }

    if (navigator.share) {
      const shareData: any = {
        title: shareTitle,
        text: shareText,
        url: window.location.href,
      }

      if (file && navigator.canShare && navigator.canShare({ files: [file] })) {
        shareData.files = [file]
      }

      await navigator.share(shareData)
    } else {
      await navigator.clipboard.writeText(`${shareTitle}\n${shareText}\n${window.location.href}`)
      toast.success(t.value('payment.copied'))
    }
  } catch (err) {
    console.error('Share failed:', err)
  } finally {
    isSharing.value = false
  }
}

// Save the QR as an image: the share sheet gets the file only (so "Save image" and the banking apps see a picture),
// else a plain download.
const isSaving = ref(false)
const saveQr = async () => {
  if (isSaving.value || !qrUrl.value) return
  isSaving.value = true
  try {
    const blob = await qrPngBlob(qrUrl.value)
    const file = new File([blob], `badminton_qr_${code.value}.png`, { type: 'image/png' })
    if (navigator.canShare?.({ files: [file] })) {
      await navigator.share({ files: [file] })
    } else {
      const a = document.createElement('a')
      a.href = URL.createObjectURL(blob)
      a.download = file.name
      a.click()
      setTimeout(() => URL.revokeObjectURL(a.href), 1000)
    }
  } catch (err) {
    if ((err as Error).name !== 'AbortError') {
      console.error('Save QR failed:', err)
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
const returnUrl = computed(
  () =>
    `${window.location.origin}/pay?code=${encodeURIComponent(code.value)}&amount=${linkAmount.value}`,
)
const deeplinkFor = (app: BankApp) => {
  const bank = bankStore.activeBank
  if (!bank) return '#'
  return buildBankDeeplink(app.appId, {
    accountNumber: bank.account_number,
    bankCode: bank.bank_id,
    accountName: bank.account_name,
    amount: amount.value,
    note: code.value,
    returnUrl: returnUrl.value,
  })
}
const onAppClick = () => {
  void copyCode()
}
const showApps = computed(
  () =>
    isMobile && !!bankStore.activeBank && (autofill.value.length > 0 || others.value.length > 0),
)

// Back from the banking app the page is visible again: ask for the status right away, not at the next tick.
const onVisible = () => {
  if (document.visibilityState === 'visible' && isValid.value && !success.value) {
    stopPolling()
    startPolling()
  }
}

onMounted(() => {
  if (!isValid.value) return
  startPolling()
  document.addEventListener('visibilitychange', onVisible)
  setTimeout(() => (waited.value = true), 3000)
  // Set meta title for sharing
  const title = t.value('payment.shareTitle', { code: code.value })
  document.title = title

  // Try to set meta tags dynamically
  const updateMeta = (attr: 'property' | 'name', key: string, content: string) => {
    const selector = `meta[${attr}="${key}"]`
    let el = document.querySelector(selector)
    if (!el) {
      el = document.createElement('meta')
      el.setAttribute(attr, key)
      document.head.appendChild(el)
    }
    el.setAttribute('content', content)
  }

  updateMeta('property', 'og:title', String(title))
  updateMeta(
    'property',
    'og:description',
    String(
      t.value('payment.shareText', {
        amount: formatCurrency(amount.value),
        code: code.value,
      }),
    ),
  )
  updateMeta('property', 'og:image', String(qrUrl.value))
  updateMeta('property', 'og:url', window.location.href)
  updateMeta('property', 'og:type', 'website')
})

onUnmounted(() => document.removeEventListener('visibilitychange', onVisible))
</script>

<template>
  <div class="flex min-h-screen flex-col items-center bg-surface-card p-4">
    <div
      v-if="!isValid"
      data-testid="payment-invalid"
      class="mt-10 w-full max-w-md rounded-3xl border border-line-divider p-8 text-center"
      role="alert"
    >
      <h1 class="text-xl font-extrabold text-fg-primary">{{ t('payment.invalidLinkTitle') }}</h1>
      <p class="mt-2 text-sm text-fg-muted">{{ t('payment.invalidLinkBody') }}</p>
    </div>
    <div
      v-else
      data-ds="Payment Page Card"
      data-ds-style="Default"
      class="mt-4 w-full max-w-md overflow-hidden rounded-3xl bg-surface-card sm:mt-10"
    >
      <!-- Header -->
      <div class="flex flex-col items-center gap-1 border-b border-line-divider p-6 text-center">
        <h1 class="text-2xl font-extrabold uppercase tracking-tight text-fg-primary">
          {{ t('payment.qrTitle') }}
        </h1>
        <p class="text-xs font-bold uppercase tracking-widest text-fg-muted">
          {{ t('payment.venue') }}
        </p>
      </div>

      <!-- Paid -->
      <div
        v-if="success"
        data-testid="pay-success"
        data-ds="Payment Success"
        role="status"
        class="flex flex-col items-center gap-3 bg-status-success-subtle p-10 text-center"
      >
        <CircleCheck aria-hidden="true" class="size-16 text-fg-success" />
        <p class="text-2xl font-extrabold text-fg-success">{{ t('payment.paymentSuccess') }}</p>
        <p class="text-sm text-fg-success">{{ t('payment.thanks') }}</p>
      </div>

      <template v-else>
        <!-- QR Section -->
        <div class="flex flex-col items-center gap-2 bg-surface-subtle p-8">
          <p
            v-if="noBank || bankError"
            data-testid="pay-no-bank"
            role="alert"
            class="max-w-xs text-center text-sm font-semibold text-fg-danger"
          >
            {{ bankError ? t('payment.bankConfigLoadError') : t('payment.noBankConfigured') }}
          </p>
          <div
            v-else-if="!ready"
            data-testid="pay-qr-loading"
            class="flex size-72 items-center justify-center rounded-xl border-4 border-line-inverse bg-surface-muted"
          >
            <Loader2 aria-hidden="true" class="size-8 animate-spin text-fg-brand" />
          </div>
          <img
            v-else-if="qrUrl"
            data-ds="QR Image"
            data-ds-style="Raised"
            :src="qrUrl"
            alt="VietQR"
            class="size-72 rounded-xl border-4 border-line-inverse object-contain shadow-xl transition duration-300 hover:scale-[1.02]"
          />
          <div
            data-ds="Waiting Pill"
            data-ds-style="Default"
            class="flex items-center gap-2 whitespace-nowrap rounded-full border-2 border-line-brand-emphasis bg-surface-card px-4 py-2 text-xs font-extrabold text-fg-brand shadow-lg"
          >
            <Loader2 aria-hidden="true" class="size-3.5 animate-spin" />
            {{ t('payment.waitingTransfer') }}
          </div>
        </div>

        <!-- Details -->
        <div class="flex flex-col items-center gap-8 p-8">
          <div
            data-ds="Amount Panel"
            data-ds-tone="Hero"
            class="flex w-full flex-col items-center gap-1 p-4"
          >
            <p class="text-sm font-bold uppercase tracking-widest text-fg-disabled">
              {{ t('payment.totalAmount') }}
            </p>
            <div class="text-3xl font-bold text-fg-brand-strong">
              {{ formatCurrency(amount) }}
            </div>
          </div>

          <!-- Transfer Content -->
          <div class="flex w-full flex-col gap-3">
            <p class="text-center text-xs font-bold uppercase tracking-widest text-fg-disabled">
              {{ t('payment.transferContent') }}
            </p>
            <button
              type="button"
              data-ds="Transfer Code Card"
              data-ds-style="Page"
              :data-ds-state="copied ? 'Copied' : 'Default'"
              class="flex w-full items-center justify-between gap-3 rounded-xl border-2 p-4 transition active:scale-[0.98] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus focus-visible:ring-offset-2"
              :class="
                copied
                  ? 'border-line-success bg-status-success-subtle'
                  : 'border-line-brand-muted bg-surface-brand-subtle hover:border-line-brand'
              "
              @click="copyCode"
            >
              <span
                class="font-mono text-xl font-extrabold tracking-widest"
                :class="copied ? 'text-fg-success' : 'text-fg-brand-deep'"
              >
                {{ code }}
              </span>
              <div
                data-ds="Icon Tile"
                :data-ds-style="copied ? 'White Raised Done' : 'White Raised'"
                class="rounded-xl bg-surface-card p-2 shadow-sm"
              >
                <Check v-if="copied" class="size-5 text-fg-success" />
                <Copy v-else class="size-5 text-fg-brand" />
              </div>
            </button>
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

          <div class="flex w-full flex-col gap-3">
            <Button
              size="Large"
              variant="Primary"
              data-testid="save-qr"
              class="w-full active:scale-[0.98]"
              :leading-icon="Download"
              :loading="isSaving"
              :disabled="isSaving || !qrUrl"
              @click="saveQr"
            >
              {{ t('payment.saveQr') }}
            </Button>
            <Button
              size="Large"
              variant="Outline Brand"
              data-testid="share-qr"
              class="w-full active:scale-[0.98]"
              :leading-icon="Share2"
              :loading="isSharing"
              :disabled="isSharing"
              @click="sharePayment"
            >
              {{ t('payment.share') }}
            </Button>
          </div>

          <!-- Manual transfer -->
          <div
            v-if="bankStore.activeBank"
            data-testid="pay-bank-info"
            class="w-full divide-y divide-line-subtle rounded-xl border border-line-divider"
          >
            <p
              class="px-4 py-2 text-center text-xs font-bold uppercase tracking-widest text-fg-disabled"
            >
              {{ t('payment.bankInfo') }}
            </p>
            <div class="flex items-center justify-between gap-3 px-4 py-3">
              <span class="text-sm text-fg-muted">{{ t('payment.bank') }}</span>
              <span class="font-bold text-fg-primary">{{ bankStore.activeBank.bank_id }}</span>
            </div>
            <button
              type="button"
              data-testid="copy-account"
              class="flex w-full items-center justify-between gap-3 px-4 py-3 text-left focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-line-focus"
              @click="copyAccount"
            >
              <span class="text-sm text-fg-muted">{{ t('payment.accountNumber') }}</span>
              <span class="flex items-center gap-2 font-mono font-bold text-fg-primary">
                {{ bankStore.activeBank.account_number }}
                <Check v-if="copiedAccount" aria-hidden="true" class="size-4 text-fg-success" />
                <Copy v-else aria-hidden="true" class="size-4 text-fg-brand" />
              </span>
            </button>
            <div class="flex items-center justify-between gap-3 px-4 py-3">
              <span class="text-sm text-fg-muted">{{ t('payment.accountName') }}</span>
              <span class="text-right font-bold text-fg-primary">
                {{ bankStore.activeBank.account_name }}
              </span>
            </div>
          </div>
        </div>

        <!-- Footer Instructions -->
        <div class="border-t border-line-divider bg-surface-subtle p-6 text-center">
          <p class="text-sm italic text-fg-muted">
            {{ t('payment.step3') }}
          </p>
        </div>
      </template>
    </div>

    <!-- Back Button -->
    <router-link
      to="/"
      class="mt-8 inline-flex items-center gap-2 rounded-control font-bold text-fg-muted transition-colors hover:text-fg-brand focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-line-focus focus-visible:ring-offset-2"
    >
      <ArrowLeft class="size-4" />
      {{ t('common.backToHome') }}
    </router-link>
  </div>
</template>
