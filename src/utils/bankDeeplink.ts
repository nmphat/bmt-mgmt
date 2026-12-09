// Bank app deeplinks via dl.vietqr.io (free VietQR deeplink service).
// Only the apps in AUTOFILL_APP_IDS prefill account/amount/note; other apps just open.
// `url` (return URL) is REQUIRED by the service: without it autofill is skipped.

export interface BankApp {
  appId: string
  appName: string
  bankName: string
  appLogo: string
  monthlyInstall?: number
}

export const AUTOFILL_APP_IDS = ['mb', 'icb', 'bidv', 'acb', 'ocb'] as const

export function isAutofillApp(appId: string): boolean {
  return (AUTOFILL_APP_IDS as readonly string[]).includes(appId)
}

export interface DeeplinkInput {
  accountNumber: string
  bankCode: string // receiving bank code, VietQR style (e.g. "tpb")
  accountName: string
  amount: number
  note: string
  returnUrl: string
}

export function buildBankDeeplink(appId: string, input: DeeplinkInput): string {
  if (!isAutofillApp(appId)) return `https://dl.vietqr.io/pay?app=${encodeURIComponent(appId)}`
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

/** Autofill apps first (in AUTOFILL_APP_IDS order), then the rest by installs. */
export function sortBankApps(apps: BankApp[]): { autofill: BankApp[]; others: BankApp[] } {
  const autofill = AUTOFILL_APP_IDS.map((id) => apps.find((a) => a.appId === id)).filter(
    (a): a is BankApp => !!a,
  )
  const others = apps
    .filter((a) => !isAutofillApp(a.appId))
    .sort((a, b) => (b.monthlyInstall ?? 0) - (a.monthlyInstall ?? 0))
  return { autofill, others }
}
