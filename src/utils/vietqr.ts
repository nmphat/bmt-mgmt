// VietQR image helpers.
// img.vietqr.io now answers `.png` with a 301 to `.svg`, and that redirect carries no CORS header: an <img> still
// renders, but fetch() (share / save) fails with "Failed to fetch". So the app asks for the `.svg` directly (200 + CORS)
// and turns it into a PNG itself when a file is needed.

export interface QrBank {
  bank_id: string
  account_number: string
  template: string
}

export function vietQrImageUrl(bank: QrBank, amount: number, note: string): string {
  return `https://img.vietqr.io/image/${bank.bank_id}-${bank.account_number}-${bank.template}.svg?amount=${amount}&addInfo=${encodeURIComponent(note)}`
}

/** Fetches the QR (SVG) and draws it on a white canvas, so the shared/saved file is a real PNG every app can open. */
export async function qrPngBlob(url: string, scale = 2): Promise<Blob> {
  const response = await fetch(url)
  if (!response.ok) throw new Error(`QR image request failed: ${response.status}`)
  const objectUrl = URL.createObjectURL(await response.blob())
  try {
    const img = new Image()
    img.src = objectUrl
    await img.decode()
    const canvas = document.createElement('canvas')
    canvas.width = (img.naturalWidth || 540) * scale
    canvas.height = (img.naturalHeight || 640) * scale
    const ctx = canvas.getContext('2d')
    if (!ctx) throw new Error('Canvas is not available')
    ctx.fillStyle = '#ffffff'
    ctx.fillRect(0, 0, canvas.width, canvas.height)
    ctx.drawImage(img, 0, 0, canvas.width, canvas.height)
    return await new Promise<Blob>((resolve, reject) =>
      canvas.toBlob((b) => (b ? resolve(b) : reject(new Error('PNG export failed'))), 'image/png'),
    )
  } finally {
    URL.revokeObjectURL(objectUrl)
  }
}
