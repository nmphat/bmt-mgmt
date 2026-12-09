import { ref } from 'vue'
import { sortBankApps, type BankApp } from '@/utils/bankDeeplink'

export const isMobileDevice = () => /Android|iPhone|iPad|iPod/i.test(navigator.userAgent)
const isIOS = () => /iPhone|iPad|iPod/i.test(navigator.userAgent)

// Module-level cache: one request per page load.
const autofill = ref<BankApp[]>([])
const others = ref<BankApp[]>([])
const loading = ref(false)
let requested = false

export function useBankApps() {
  if (!requested && isMobileDevice()) {
    requested = true
    loading.value = true
    fetch(`https://api.vietqr.io/v2/${isIOS() ? 'ios' : 'android'}-app-deeplinks`)
      .then((res) => res.json())
      .then((json) => {
        const sorted = sortBankApps((json.apps ?? []) as BankApp[])
        autofill.value = sorted.autofill
        others.value = sorted.others
      })
      .catch((e) => console.warn('[useBankApps] fetch failed:', e)) // grid just stays hidden
      .finally(() => (loading.value = false))
  }
  return { autofill, others, loading }
}
