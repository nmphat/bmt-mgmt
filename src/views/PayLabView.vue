<script setup lang="ts">
// SPIKE (branch spike/pay-deeplink-autofill): test bank/wallet deeplinks from a real phone.
// Not wired to i18n on purpose. Open: /pay-lab?code=CL123456&amount=50000
import { computed, onMounted, ref } from 'vue'
import { useRoute } from 'vue-router'
import { useBankConfig } from '@/composables/useBankConfig'

interface DeeplinkApp {
  appId: string
  appName: string
  bankName: string
  appLogo: string
  monthlyInstall: number
}

const AUTOFILL_APPS = new Set(['icb', 'bidv', 'ocb', 'acb', 'mb']) // per vietqr.io docs

const route = useRoute()
const code = computed(() => (route.query.code as string) || 'CLTEST01')
const amount = computed(() => Number(route.query.amount) || 10000)
const { activeBank } = useBankConfig()

const isIOS = /iPhone|iPad|iPod/i.test(navigator.userAgent)
const apps = ref<DeeplinkApp[]>([])
const loadError = ref('')
const log = ref<string[]>([])
const note = (m: string) => log.value.unshift(`${new Date().toLocaleTimeString()} ${m}`)

const bankCode = computed(() => activeBank.value.bank_id.toLowerCase())
const qrUrl = computed(
  () =>
    `https://img.vietqr.io/image/${activeBank.value.bank_id}-${activeBank.value.account_number}-${activeBank.value.template ?? 'compact2'}.png?amount=${amount.value}&addInfo=${encodeURIComponent(code.value)}`,
)

function deeplink(appId: string) {
  const p = [
    `app=${appId}`,
    `ba=${activeBank.value.account_number}@${bankCode.value}`,
    `am=${amount.value}`,
    `tn=${code.value.replace(/ /g, '+')}`,
    `bn=${encodeURIComponent(activeBank.value.account_name)}`,
    `url=${location.origin}/pay-lab`, // required by dl.vietqr.io: without it autofill is skipped
  ]
  return `https://dl.vietqr.io/pay?${p.join('&')}`
}

// A/B variants for MB: find which URL shape triggers autofill.
const mbVariants = computed(() => {
  const acc = activeBank.value.account_number
  const bank = bankCode.value
  const ret = `${location.origin}/pay-lab`
  const tn = code.value
  const am = amount.value
  const base = 'https://dl.vietqr.io/pay?app=mb'
  return [
    {
      label: 'A. Mẫu doc nguyên bản (2000@mb, tn mẫu)',
      href: `${base}&am=2000&tn=tra+tien+tra+sua+cho+bo&ba=2000@mb&url=https://www.vietqr.io/deeplink`,
    },
    {
      label: `B. Dữ liệu của mình + url (không bn)`,
      href: `${base}&am=${am}&tn=${tn}&ba=${acc}@${bank}&url=${ret}`,
    },
    {
      label: `C. B + bn (encode)`,
      href: `${base}&am=${am}&tn=${tn}&ba=${acc}@${bank}&bn=${encodeURIComponent(activeBank.value.account_name)}&url=${ret}`,
    },
    {
      label: `D. B nhưng ba=...@mb (thử mã bank khác)`,
      href: `${base}&am=${am}&tn=${tn}&ba=${acc}@mb&url=${ret}`,
    },
    { label: `E. Cũ (không url, có bn)`, href: deeplink('mb') },
  ]
})

async function copy(text: string) {
  try {
    await navigator.clipboard.writeText(text)
    note(`copied: ${text}`)
  } catch (e) {
    note(`copy failed: ${(e as Error).message}`)
  }
}

async function openApp(app: DeeplinkApp) {
  await copy(code.value) // fallback for apps that do not autofill
  const url = deeplink(app.appId)
  note(`open ${app.appId}: ${url}`)
  window.location.href = url
}

async function openWallet(scheme: string) {
  await copy(code.value)
  note(`open ${scheme}`)
  window.location.href = scheme
}

async function saveQr() {
  try {
    const blob = await (await fetch(qrUrl.value)).blob()
    const file = new File([blob], `qr_${code.value}.png`, { type: 'image/png' })
    if (navigator.canShare?.({ files: [file] })) {
      await navigator.share({ files: [file] }) // file only, no text/url
      note('shared file')
    } else {
      const a = document.createElement('a')
      a.href = URL.createObjectURL(blob)
      a.download = file.name
      a.click()
      note('download link clicked')
    }
  } catch (e) {
    note(`save failed: ${(e as Error).message}`)
  }
}

onMounted(async () => {
  try {
    const res = await fetch(`https://api.vietqr.io/v2/${isIOS ? 'ios' : 'android'}-app-deeplinks`)
    const json = await res.json()
    apps.value = [...(json.apps as DeeplinkApp[])].sort((a, b) => {
      const fa = AUTOFILL_APPS.has(a.appId) ? 1 : 0
      const fb = AUTOFILL_APPS.has(b.appId) ? 1 : 0
      return fb - fa || (b.monthlyInstall ?? 0) - (a.monthlyInstall ?? 0)
    })
  } catch (e) {
    loadError.value = (e as Error).message
  }
})

// Wallet schemes are UNVERIFIED: they probably only open the app, no prefill.
const wallets = [
  { name: 'MoMo', scheme: 'momo://' },
  { name: 'ZaloPay', scheme: 'zalopay://' },
  { name: 'ViettelMoney', scheme: 'viettelmoney://' },
]
</script>

<template>
  <div class="min-h-screen bg-white dark:bg-gray-900">
    <div class="p-4 max-w-md mx-auto text-sm text-gray-900 dark:text-gray-100">
      <h1 class="text-xl font-black">Pay lab (spike)</h1>
      <p class="text-gray-500 dark:text-gray-400">
        {{ activeBank.bank_id }} {{ activeBank.account_number }} · {{ amount }}đ · {{ code }} ·
        {{ isIOS ? 'iOS' : 'Android' }}
      </p>

      <img :src="qrUrl" alt="VietQR" class="w-56 h-56 my-3 mx-auto" />
      <button class="w-full py-3 rounded-xl bg-indigo-600 text-white font-bold" @click="saveQr">
        Lưu / chia sẻ ảnh QR
      </button>

      <h2 class="mt-6 font-bold">Ngân hàng (⭐ = autofill theo doc)</h2>
      <p v-if="loadError" class="text-red-600 dark:text-red-400">
        Lỗi tải danh sách: {{ loadError }}
      </p>
      <div class="grid grid-cols-3 gap-2 mt-2">
        <button
          v-for="app in apps"
          :key="app.appId"
          class="flex flex-col items-center gap-1 p-2 rounded-xl border border-gray-300 bg-white dark:border-gray-600 dark:bg-gray-800"
          @click="openApp(app)"
        >
          <img :src="app.appLogo" :alt="app.appName" class="w-10 h-10 object-contain" />
          <span class="text-xs text-center leading-tight">
            {{ AUTOFILL_APPS.has(app.appId) ? '⭐ ' : '' }}{{ app.appName }}
          </span>
        </button>
      </div>

      <h2 class="mt-6 font-bold">Debug autofill MB (bấm từng link)</h2>
      <div class="flex flex-col gap-2 mt-2">
        <template v-for="v in mbVariants" :key="v.label">
          <a
            :href="v.href"
            class="py-2 px-3 rounded-xl border border-gray-300 bg-white dark:border-gray-600 dark:bg-gray-800 font-bold"
            @click="note('click ' + v.label + ' ' + v.href)"
            >{{ v.label }}</a
          >
          <code class="text-[10px] break-all text-gray-500 dark:text-gray-400">{{ v.href }}</code>
        </template>
      </div>

      <h2 class="mt-6 font-bold">Ví điện tử (chưa kiểm chứng, có thể chỉ mở app)</h2>
      <div class="flex gap-2 mt-2">
        <button
          v-for="w in wallets"
          :key="w.name"
          class="flex-1 py-2 rounded-xl border border-gray-300 bg-white dark:border-gray-600 dark:bg-gray-800 font-bold"
          @click="openWallet(w.scheme)"
        >
          {{ w.name }}
        </button>
      </div>
      <p class="text-xs text-gray-500 dark:text-gray-400 mt-1">
        Ví quét được QR VietQR: lưu ảnh rồi dùng "quét từ thư viện" trong ví.
      </p>

      <h2 class="mt-6 font-bold">Log</h2>
      <pre class="text-xs whitespace-pre-wrap break-all">{{ log.join('\n') }}</pre>
    </div>
  </div>
</template>
