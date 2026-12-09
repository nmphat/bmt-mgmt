import { describe, it, expect } from 'vitest'
import {
  AUTOFILL_APP_IDS,
  buildBankDeeplink,
  sortBankApps,
  type BankApp,
} from '@/utils/bankDeeplink'

const input = {
  accountNumber: '10003392871',
  bankCode: 'TPB',
  accountName: 'CLB CẦU LÔNG BMT',
  amount: 150000.4,
  note: 'CL ABC123',
  returnUrl: 'https://3pcl.vercel.app/pay?code=CL1&amount=150000',
}

describe('buildBankDeeplink', () => {
  it('autofill app: account@bank, amount, note, holder and the REQUIRED return url (verified on MB)', () => {
    const url = new URL(buildBankDeeplink('mb', input))
    expect(url.origin + url.pathname).toBe('https://dl.vietqr.io/pay')
    expect(url.searchParams.get('app')).toBe('mb')
    expect(url.searchParams.get('ba')).toBe('10003392871@tpb')
    expect(url.searchParams.get('am')).toBe('150000')
    expect(url.searchParams.get('tn')).toBe('CL ABC123')
    expect(url.searchParams.get('bn')).toBe('CLB CẦU LÔNG BMT')
    expect(url.searchParams.get('url')).toBe(input.returnUrl)
  })

  it('writes spaces in the note as + (what dl.vietqr.io expects)', () => {
    expect(buildBankDeeplink('mb', input)).toContain('tn=CL+ABC123')
  })

  it.each(AUTOFILL_APP_IDS)('%s is an autofill app', (id) => {
    expect(buildBankDeeplink(id, input)).toContain(`app=${id}&ba=`)
  })

  it('other apps only open: bare link, nothing about the account', () => {
    expect(buildBankDeeplink('vcb', input)).toBe('https://dl.vietqr.io/pay?app=vcb')
  })
})

describe('sortBankApps', () => {
  const app = (appId: string, monthlyInstall = 0): BankApp => ({
    appId,
    appName: appId,
    bankName: appId,
    appLogo: '',
    monthlyInstall,
  })

  it('autofill apps first in the documented order, the rest by installs', () => {
    const { autofill, others } = sortBankApps([app('vcb', 5), app('acb'), app('tcb', 9), app('mb')])
    expect(autofill.map((a) => a.appId)).toEqual(['mb', 'acb'])
    expect(others.map((a) => a.appId)).toEqual(['tcb', 'vcb'])
  })

  it('skips an autofill app the store does not list', () => {
    expect(sortBankApps([app('vcb')]).autofill).toEqual([])
  })
})
