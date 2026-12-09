// Bank app deeplinks via dl.vietqr.io (free VietQR deeplink service).
// Only these 5 apps prefill account/amount/note (verified with the service's app list), so they are the only ones offered.
// `url` (return URL) is REQUIRED by the service: without it autofill is skipped.
import mbLogo from '@/assets/banks/mb.png'
import icbLogo from '@/assets/banks/icb.png'
import bidvLogo from '@/assets/banks/bidv.png'
import acbLogo from '@/assets/banks/acb.png'
import ocbLogo from '@/assets/banks/ocb.png'

export interface BankApp {
  appId: string
  name: string
  logo: string
}

export const AUTOFILL_APPS: readonly BankApp[] = [
  { appId: 'mb', name: 'MB Bank', logo: mbLogo },
  { appId: 'icb', name: 'VietinBank', logo: icbLogo },
  { appId: 'bidv', name: 'BIDV', logo: bidvLogo },
  { appId: 'acb', name: 'ACB', logo: acbLogo },
  { appId: 'ocb', name: 'OCB', logo: ocbLogo },
]

// The deeplink only opens an app installed on a phone: on desktop it does nothing, so the row is mobile-only.
export const isMobileDevice = () => /Android|iPhone|iPad|iPod/i.test(navigator.userAgent)

export interface DeeplinkInput {
  accountNumber: string
  bankCode: string // receiving bank code, VietQR style (e.g. "tpb")
  accountName: string
  amount: number
  note: string
  returnUrl: string
}

export function buildBankDeeplink(appId: string, input: DeeplinkInput): string {
  const params = [
    `app=${encodeURIComponent(appId)}`,
    `ba=${input.accountNumber}@${input.bankCode.toLowerCase()}`,
    `am=${Math.round(input.amount)}`,
    `tn=${encodeURIComponent(input.note).replace(/%20/g, '+')}`,
    `bn=${encodeURIComponent(input.accountName)}`,
    `url=${encodeURIComponent(input.returnUrl)}`,
  ]
  return `https://dl.vietqr.io/pay?${params.join('&')}`
}
