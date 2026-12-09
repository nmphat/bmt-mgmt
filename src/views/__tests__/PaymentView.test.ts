import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import { createRouter, createMemoryHistory } from 'vue-router'
import PaymentView from '@/views/PaymentView.vue'
import source from '@/views/PaymentView.vue?raw'
import { useLangStore } from '@/stores/lang'

const h = vi.hoisted(() => ({ banks: [] as any[] }))
vi.mock('@/lib/supabase', () => ({
  supabase: { rpc: vi.fn(async () => ({ data: h.banks, error: null })) },
}))
vi.mock('vue-toastification', () => ({
  useToast: () => ({ error: vi.fn(), success: vi.fn() }),
}))

const t = (key: string, params?: any) => useLangStore().t(key, params)
const norm = (s: string) => s.replace(/\s/g, ' ')

const money = (n: number) =>
  norm(new Intl.NumberFormat('vi-VN', { style: 'currency', currency: 'VND' }).format(n))

async function mountPay(url: string) {
  setActivePinia(createPinia())
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: '/:p(.*)*', name: 'any', component: { template: '<div />' } }],
  })
  router.push(url)
  await router.isReady()
  const w = mount(PaymentView, { global: { plugins: [router] } })
  await flushPromises()
  return w
}

afterEach(() => vi.unstubAllGlobals())
beforeEach(() => {
  vi.clearAllMocks()
  h.banks = [
    {
      id: 'b1',
      bank_id: 'tpb',
      account_number: '10003392871',
      account_name: 'CLB',
      template: 'compact2',
      is_active: true,
    },
  ]
})

describe('PaymentView (I/O matrix)', () => {
  it('renders the Payment Page Card with amount, code and QR', async () => {
    const w = await mountPay('/pay?code=BMT123&amount=150000')
    const card = w.get('[data-ds="Payment Page Card"]')
    expect(card.attributes('data-ds-style')).toBe('Default')
    expect(norm(w.get('[data-ds="Amount Panel"]').text())).toContain(money(150000))
    expect(w.get('[data-ds="Amount Panel"]').attributes('data-ds-tone')).toBe('Hero')
    expect(w.get('[data-ds="Waiting Pill"]').attributes('data-ds-style')).toBe('Default')
    expect(w.get('[data-ds="Transfer Code Card"]').text()).toContain('BMT123')
    expect(w.get('[data-ds="QR Image"]').attributes('src')).toContain(
      'amount=150000&addInfo=BMT123',
    )
    expect(w.get('[data-ds="Waiting Pill"]').text()).toBe(t('payment.waitingTransfer'))
    expect(source).not.toContain('dark' + ':')
  })

  it('copy: writes the code and shows the Copied state', async () => {
    const writeText = vi.fn().mockResolvedValue(undefined)
    vi.stubGlobal('navigator', { clipboard: { writeText } })
    const w = await mountPay('/pay?code=BMT123&amount=150000')
    const card = w.get('[data-ds="Transfer Code Card"]')
    expect(card.attributes('data-ds-state')).toBe('Default')
    await card.trigger('click')
    await flushPromises()
    expect(writeText).toHaveBeenCalledWith('BMT123')
    expect(w.get('[data-ds="Transfer Code Card"]').attributes('data-ds-state')).toBe('Copied')
    expect(w.get('[data-ds="Icon Tile"]').attributes('data-ds-style')).toBe('White Raised Done')
  })

  it('share: Button Large loading while sharing; a share error is logged', async () => {
    const log = vi.spyOn(console, 'error').mockImplementation(() => {})
    let fail: (e: Error) => void = () => {}
    vi.stubGlobal(
      'fetch',
      vi.fn(() => new Promise((_, reject) => (fail = reject))),
    )
    const share = vi.fn().mockRejectedValue(new Error('share boom'))
    vi.stubGlobal('navigator', { share, canShare: () => false })
    const w = await mountPay('/pay?code=BMT123&amount=150000')
    const shareButton = w.get('[data-ds="Button"]')
    expect(shareButton.attributes('data-ds-size')).toBe('Large')
    expect(shareButton.attributes('data-ds-state')).toBe('Default')
    await shareButton.trigger('click')
    expect(w.get('[data-ds="Button"]').attributes('data-ds-state')).toBe('Loading')
    expect(w.get('[data-ds="Button"]').attributes('disabled')).toBeDefined()
    fail(new Error('boom'))
    await flushPromises()
    // the image is optional: it is logged, the link is still handed to the share sheet (without a file)
    expect(log).toHaveBeenCalledWith(
      'QR image unavailable, sharing the link only:',
      expect.any(Error),
    )
    expect(share).toHaveBeenCalledWith(expect.not.objectContaining({ files: expect.anything() }))
    expect(log).toHaveBeenCalledWith('Share failed:', expect.any(Error))
    expect(w.get('[data-ds="Button"]').attributes('data-ds-state')).toBe('Default')
    log.mockRestore()
  })

  it('no bank configured: clear message, no QR (no made-up account)', async () => {
    h.banks = []
    const w = await mountPay('/pay?code=BMT123&amount=150000')
    expect(w.get('[data-testid="pay-no-bank"]').text()).toBe(t('payment.noBankConfigured'))
    expect(w.find('[data-ds="QR Image"]').exists()).toBe(false)
  })

  describe.each([
    ['missing both', '/pay'],
    ['missing code', '/pay?amount=1000'],
    ['missing amount', '/pay?code=BMT123'],
    ['zero amount', '/pay?code=BMT123&amount=0'],
    ['negative amount', '/pay?code=BMT123&amount=-5'],
    ['fractional amount', '/pay?code=BMT123&amount=10.5'],
    ['absurd amount', '/pay?code=BMT123&amount=99999999999'],
    ['code with markup', '/pay?code=%3Cimg%20src=x%3E&amount=1000'],
    ['code too short', '/pay?code=AB&amount=1000'],
  ])('invalid link: %s', (_n, url) => {
    it('shows the invalid-link state and no QR / code card', async () => {
      const w = await mountPay(url)
      expect(w.get('[data-testid="payment-invalid"]').text()).toContain(
        t('payment.invalidLinkTitle'),
      )
      expect(w.find('[data-ds="QR Image"]').exists()).toBe(false)
      expect(w.find('[data-ds="Transfer Code Card"]').exists()).toBe(false)
    })
  })
})
