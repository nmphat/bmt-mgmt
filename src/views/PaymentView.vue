<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref } from 'vue'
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
import { useBankConfig } from '@/composables/useBankConfig'
import { usePaymentPolling } from '@/composables/usePaymentPolling'
import { useBankApps, isMobileDevice } from '@/composables/useBankApps'
import { buildBankDeeplink, isAutofillApp, type BankApp } from '@/utils/bankDeeplink'

const route = useRoute()
const langStore = useLangStore()
const t = computed(() => langStore.t)

const code = computed(() => (route.query.code as string) || '')
const urlAmount = computed(() => Number(route.query.amount) || 0)

// Bank config — reads from DB, falls back to hardcoded TPBank
const { activeBank } = useBankConfig()

// Live status: the amount shown/encoded in the QR comes from the DB, not from the URL.
// URL amount is only a fallback (old links, RPC error, unknown code).
const { data: pay, loaded, startPolling, stopPolling } = usePaymentPolling(code)
const ready = computed(() => loaded.value || !code.value)
const success = computed(() => pay.value.found && pay.value.success)
const amount = computed(() =>
  pay.value.found
    ? Math.max(pay.value.remaining ?? pay.value.total - pay.value.paid, 0)
    : urlAmount.value,
)

const qrUrl = computed(() => {
  const addInfo = encodeURIComponent(`${code.value}`)
  return `https://img.vietqr.io/image/${activeBank.value.bank_id}-${activeBank.value.account_number}-${activeBank.value.template ?? 'compact2'}.png?amount=${amount.value}&addInfo=${addInfo}`
})

// Copy helper (one flag per field so each copy button flashes on its own)
const copiedKey = ref('')
const copy = async (key: string, text: string) => {
  try {
    await navigator.clipboard.writeText(text)
    copiedKey.value = key
    setTimeout(() => {
      if (copiedKey.value === key) copiedKey.value = ''
    }, 2000)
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
    const response = await fetch(qrUrl.value)
    const blob = await response.blob()
    const file = new File([blob], `badminton_qr_${code.value}.png`, { type: 'image/png' })

    if (navigator.share) {
      const shareData: any = {
        title: shareTitle,
        text: shareText,
        url: window.location.href,
      }

      if (navigator.canShare && navigator.canShare({ files: [file] })) {
        shareData.files = [file]
      }

      await navigator.share(shareData)
    } else {
      await navigator.clipboard.writeText(`${shareTitle}\n${shareText}\n${window.location.href}`)
      alert(t.value('payment.copied'))
    }
  } catch (err) {
    console.error('Share failed:', err)
  } finally {
    isSharing.value = false
  }
}

// Save QR image: share sheet with the file only (so "Save image" / bank apps get the file),
// else a plain download.
const isSaving = ref(false)
const saveQr = async () => {
  if (isSaving.value) return
  isSaving.value = true
  try {
    const blob = await (await fetch(qrUrl.value)).blob()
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
    if ((err as Error).name !== 'AbortError') console.error('Save QR failed:', err)
  } finally {
    isSaving.value = false
  }
}

// Open bank app (mobile only)
const isMobile = isMobileDevice()
const { autofill, others } = useBankApps()
const showMoreApps = ref(false)
const returnUrl = computed(
  () => `${window.location.origin}/pay?code=${encodeURIComponent(code.value)}`,
)
const deeplinkFor = (app: BankApp) =>
  buildBankDeeplink(app.appId, {
    accountNumber: activeBank.value.account_number,
    bankCode: activeBank.value.bank_id,
    accountName: activeBank.value.account_name,
    amount: amount.value,
    note: code.value,
    returnUrl: returnUrl.value,
  })
// Not awaited on purpose: the <a> navigation must stay inside the user gesture.
const onAppClick = () => {
  void copy('code', code.value)
}

// Coming back from the bank app: re-check right away instead of waiting for the next tick.
const onVisible = () => {
  if (document.visibilityState === 'visible' && !success.value) {
    stopPolling()
    startPolling()
  }
}

onMounted(() => {
  startPolling()
  document.addEventListener('visibilitychange', onVisible)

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
        amount: formatCurrency(urlAmount.value),
        code: code.value,
      }),
    ),
  )
  updateMeta('property', 'og:image', String(qrUrl.value))
  updateMeta('property', 'og:url', window.location.href)
  updateMeta('property', 'og:type', 'website')
})

onUnmounted(() => {
  document.removeEventListener('visibilitychange', onVisible)
})
</script>

<template>
  <div class="min-h-screen bg-white dark:bg-gray-900 flex flex-col items-center p-4">
    <div
      class="w-full max-w-md bg-white dark:bg-gray-800 rounded-3xl overflow-hidden mt-4 sm:mt-10"
    >
      <!-- Header -->
      <div class="p-6 text-center border-b border-gray-100 dark:border-gray-700">
        <h1 class="text-2xl font-black text-gray-900 dark:text-white uppercase tracking-tight">
          {{ t('payment.qrTitle') }}
        </h1>
        <p
          class="text-gray-500 dark:text-gray-400 mt-1 uppercase text-xs font-bold tracking-widest"
        >
          Sân cầu lông
        </p>
      </div>

      <!-- Paid -->
      <div
        v-if="success"
        class="p-10 flex flex-col items-center gap-3 text-center bg-emerald-50 dark:bg-emerald-950/40"
      >
        <CircleCheck class="w-16 h-16 text-emerald-600 dark:text-emerald-400" />
        <p class="text-2xl font-black text-emerald-700 dark:text-emerald-300">
          {{ t('payment.paymentSuccess') }}
        </p>
        <p class="text-sm text-emerald-700/80 dark:text-emerald-300/80">
          {{ t('payment.thanks') }}
        </p>
      </div>

      <template v-else>
        <!-- QR Section -->
        <div class="p-8 flex flex-col items-center bg-gray-50/50 dark:bg-gray-900/20">
          <div class="relative group">
            <img
              v-if="ready"
              :src="qrUrl"
              alt="VietQR"
              class="w-72 h-72 object-contain border-4 border-white dark:border-gray-700 rounded-2xl shadow-xl transition-all duration-300 transform group-hover:scale-[1.02]"
            />
            <div
              v-else
              class="w-72 h-72 flex items-center justify-center border-4 border-white dark:border-gray-700 rounded-2xl bg-gray-100 dark:bg-gray-700"
            >
              <Loader2 class="w-8 h-8 animate-spin text-indigo-500" />
            </div>
            <div class="absolute -bottom-4 left-1/2 -translate-x-1/2">
              <div
                class="flex items-center gap-2 px-4 py-2 bg-white dark:bg-gray-800 border-2 border-indigo-500 rounded-full text-xs font-black text-indigo-600 dark:text-indigo-300 shadow-lg whitespace-nowrap"
              >
                <Loader2 class="w-3.5 h-3.5 animate-spin" />
                {{ t('payment.waitingTransfer') }}
              </div>
            </div>
          </div>
        </div>

        <!-- Details -->
        <div class="p-8 flex flex-col items-center gap-8">
          <div class="text-center">
            <p
              class="text-sm font-bold text-gray-400 dark:text-gray-500 uppercase tracking-widest mb-2"
            >
              {{ t('payment.totalAmount') }}
            </p>
            <div class="text-4xl font-black text-indigo-600 dark:text-indigo-400 tracking-tighter">
              {{ formatCurrency(amount) }}
            </div>
          </div>

          <!-- Transfer Content -->
          <div class="w-full flex flex-col gap-3">
            <p
              class="text-xs font-bold text-gray-400 dark:text-gray-500 uppercase tracking-widest text-center"
            >
              {{ t('payment.transferContent') }}
            </p>
            <button
              @click="copy('code', code)"
              class="group w-full flex items-center justify-between p-4 rounded-2xl border-2 transition-all duration-200 active:scale-[0.98]"
              :class="
                copiedKey === 'code'
                  ? 'bg-emerald-50 border-emerald-500 dark:bg-emerald-950/40 dark:border-emerald-500'
                  : 'bg-indigo-50/30 border-indigo-100 hover:border-indigo-300 dark:bg-gray-700 dark:border-gray-600'
              "
            >
              <span
                class="text-xl font-black font-mono tracking-widest"
                :class="
                  copiedKey === 'code'
                    ? 'text-emerald-700 dark:text-emerald-300'
                    : 'text-indigo-900 dark:text-white'
                "
              >
                {{ code }}
              </span>
              <div class="p-2 rounded-xl bg-white dark:bg-gray-600 shadow-sm">
                <Check
                  v-if="copiedKey === 'code'"
                  class="w-5 h-5 text-emerald-600 dark:text-emerald-400"
                />
                <Copy v-else class="w-5 h-5 text-indigo-600 dark:text-indigo-400" />
              </div>
            </button>
          </div>

          <!-- Open bank app (mobile) -->
          <div
            v-if="isMobile && (autofill.length || others.length)"
            class="w-full flex flex-col gap-3"
          >
            <p
              class="text-xs font-bold text-gray-400 dark:text-gray-500 uppercase tracking-widest text-center"
            >
              {{ t('payment.openBankApp') }}
            </p>
            <div class="grid grid-cols-3 gap-2">
              <a
                v-for="app in autofill"
                :key="app.appId"
                :href="deeplinkFor(app)"
                @click="onAppClick"
                class="relative flex flex-col items-center gap-1 p-2 pt-3 rounded-2xl border-2 border-indigo-200 bg-indigo-50/40 active:scale-[0.97] transition dark:border-indigo-500/50 dark:bg-gray-700"
              >
                <span
                  class="absolute -top-2 px-2 py-0.5 rounded-full bg-indigo-600 text-white text-[10px] font-black whitespace-nowrap"
                >
                  {{ t('payment.autofillBadge') }}
                </span>
                <img :src="app.appLogo" :alt="app.appName" class="w-10 h-10 object-contain" />
                <span
                  class="text-[11px] font-bold text-center leading-tight text-gray-800 dark:text-gray-100"
                >
                  {{ app.appName }}
                </span>
              </a>
            </div>

            <button
              v-if="others.length"
              @click="showMoreApps = !showMoreApps"
              class="flex items-center justify-center gap-1 text-sm font-bold text-gray-500 dark:text-gray-400"
            >
              {{ t('payment.moreBanks') }}
              <ChevronDown
                class="w-4 h-4 transition-transform"
                :class="{ 'rotate-180': showMoreApps }"
              />
            </button>
            <template v-if="showMoreApps">
              <div class="grid grid-cols-4 gap-2">
                <a
                  v-for="app in others"
                  :key="app.appId"
                  :href="deeplinkFor(app)"
                  @click="onAppClick"
                  class="flex flex-col items-center gap-1 p-2 rounded-xl border border-gray-200 bg-white active:scale-[0.97] transition dark:border-gray-600 dark:bg-gray-700"
                >
                  <img :src="app.appLogo" :alt="app.appName" class="w-8 h-8 object-contain" />
                  <span
                    class="text-[10px] text-center leading-tight text-gray-700 dark:text-gray-200"
                  >
                    {{ app.appName }}
                  </span>
                </a>
              </div>
              <p class="text-xs text-center text-gray-500 dark:text-gray-400">
                {{ t('payment.otherAppHint') }}
              </p>
            </template>
          </div>

          <!-- Actions -->
          <div class="w-full flex flex-col gap-3">
            <button
              @click="saveQr"
              :disabled="isSaving || !ready"
              class="w-full py-4 bg-indigo-600 hover:bg-indigo-700 disabled:bg-indigo-400 text-white rounded-2xl font-black text-lg shadow-xl shadow-indigo-100 dark:shadow-none transition-all active:scale-[0.98] flex items-center justify-center gap-3"
            >
              <Loader2 v-if="isSaving" class="w-6 h-6 animate-spin" />
              <Download v-else class="w-6 h-6" />
              {{ t('payment.saveQr') }}
            </button>
            <button
              @click="sharePayment"
              :disabled="isSharing || !ready"
              class="w-full py-3 rounded-2xl font-bold border-2 border-indigo-200 text-indigo-700 bg-white hover:bg-indigo-50 disabled:opacity-60 dark:border-gray-600 dark:bg-gray-700 dark:text-indigo-200 dark:hover:bg-gray-600 transition-all active:scale-[0.98] flex items-center justify-center gap-2"
            >
              <Loader2 v-if="isSharing" class="w-5 h-5 animate-spin" />
              <Share2 v-else class="w-5 h-5" />
              {{ t('payment.share') }}
            </button>
          </div>

          <!-- Manual transfer info -->
          <div
            class="w-full rounded-2xl border border-gray-200 dark:border-gray-600 divide-y divide-gray-100 dark:divide-gray-600"
          >
            <p
              class="px-4 py-2 text-xs font-bold text-gray-400 dark:text-gray-500 uppercase tracking-widest text-center"
            >
              {{ t('payment.bankInfo') }}
            </p>
            <div class="px-4 py-3 flex items-center justify-between gap-3">
              <span class="text-sm text-gray-500 dark:text-gray-400">{{ t('payment.bank') }}</span>
              <span class="font-bold text-gray-900 dark:text-white">{{ activeBank.bank_id }}</span>
            </div>
            <button
              @click="copy('acc', activeBank.account_number)"
              class="w-full px-4 py-3 flex items-center justify-between gap-3 text-left"
            >
              <span class="text-sm text-gray-500 dark:text-gray-400">{{
                t('payment.accountNumber')
              }}</span>
              <span
                class="flex items-center gap-2 font-mono font-bold text-gray-900 dark:text-white"
              >
                {{ activeBank.account_number }}
                <Check
                  v-if="copiedKey === 'acc'"
                  class="w-4 h-4 text-emerald-600 dark:text-emerald-400"
                />
                <Copy v-else class="w-4 h-4 text-indigo-600 dark:text-indigo-400" />
              </span>
            </button>
            <div class="px-4 py-3 flex items-center justify-between gap-3">
              <span class="text-sm text-gray-500 dark:text-gray-400">{{
                t('payment.accountName')
              }}</span>
              <span class="font-bold text-right text-gray-900 dark:text-white">{{
                activeBank.account_name
              }}</span>
            </div>
          </div>
        </div>

        <!-- Footer Instructions -->
        <div
          class="p-6 bg-gray-50 dark:bg-gray-900/50 border-t border-gray-100 dark:border-gray-700 text-center"
        >
          <p class="text-sm text-gray-500 dark:text-gray-400 italic">
            {{ t('payment.step3') }}
          </p>
        </div>
      </template>
    </div>

    <!-- Back Button -->
    <router-link
      to="/"
      class="mt-8 flex items-center gap-2 text-gray-500 dark:text-gray-400 hover:text-indigo-600 dark:hover:text-indigo-300 font-bold transition-colors"
    >
      <ArrowLeft class="w-4 h-4" />
      {{ t('common.backToHome') }}
    </router-link>
  </div>
</template>

<style scoped>
.font-black {
  font-weight: 950;
}
</style>
