import { describe, it, expect } from 'vitest'
import { AUTOFILL_APPS, buildBankDeeplink } from '@/utils/bankDeeplink'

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

  it('only the 5 apps that prefill are offered, in order, each with a logo', () => {
    expect(AUTOFILL_APPS.map((a) => a.appId)).toEqual(['mb', 'icb', 'bidv', 'acb', 'ocb'])
    expect(AUTOFILL_APPS.every((a) => a.name && a.logo)).toBe(true)
  })
})
