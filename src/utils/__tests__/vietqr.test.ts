import { describe, it, expect } from 'vitest'
import { vietQrImageUrl } from '@/utils/vietqr'

const bank = { bank_id: 'TPB', account_number: '10003392871', template: 'compact2' }

describe('vietQrImageUrl', () => {
  it('asks for the .svg directly: the .png URL is a 301 without CORS and breaks fetch()', () => {
    const url = vietQrImageUrl(bank, 50000, 'CL123456')
    expect(url).toBe(
      'https://img.vietqr.io/image/TPB-10003392871-compact2.svg?amount=50000&addInfo=CL123456',
    )
    expect(url).not.toContain('.png')
  })

  it('encodes the note', () => {
    expect(vietQrImageUrl(bank, 1000, 'CL8F3A21 An & Bình')).toContain(
      'addInfo=CL8F3A21%20An%20%26%20B%C3%ACnh',
    )
  })
})
