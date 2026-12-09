import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import PaymentQRModal from '@/components/PaymentQRModal.vue'
import { useLangStore } from '@/stores/lang'
import type { CostSnapshot, GroupPaymentData } from '@/types'

// RPC mock: `list_bank_configs` resolves with `h.banks`, the payment-status poll with `h.poll` (its arguments are kept in
// `h.polls`).
const BANK = {
  id: 'b1',
  bank_id: 'tpb',
  account_number: '123',
  account_name: 'CLB',
  template: 'compact2',
  is_active: true,
}
const h = vi.hoisted(() => ({
  banks: [] as any[],
  poll: { data: null, error: null } as any,
  polls: [] as any[],
  apps: { autofill: [] as any[], others: [] as any[], mobile: false },
  toast: { error: vi.fn(), success: vi.fn(), info: vi.fn() },
}))

vi.mock('@/lib/supabase', () => ({
  supabase: {
    rpc: vi.fn(async (fn: string, args: any) => {
      if (fn === 'list_bank_configs') return { data: h.banks, error: null }
      if (fn === 'get_snapshots_payment_status') {
        h.polls.push(args)
        return h.poll
      }
      return { data: null, error: { message: `unexpected rpc ${fn}` } }
    }),
  },
}))
vi.mock('@/composables/useBankApps', async () => {
  const { ref } = await import('vue')
  return {
    isMobileDevice: () => h.apps.mobile,
    useBankApps: () => ({
      autofill: ref(h.apps.autofill),
      others: ref(h.apps.others),
      loading: ref(false),
    }),
  }
})
vi.mock('vue-toastification', () => ({ useToast: () => h.toast }))

const t = (key: string, params?: any) => useLangStore().t(key, params)
const norm = (s: string) => s.replace(/\s/g, ' ')
const money = (n: number) =>
  norm(new Intl.NumberFormat('vi-VN', { style: 'currency', currency: 'VND' }).format(n))

const snapshot = {
  id: 'snap1',
  final_amount: 54000,
  paid_amount: 0,
  payment_code: 'CL8F3A21',
} as CostSnapshot
const group: GroupPaymentData = {
  group_code: 'GRP1',
  total_amount: 90000,
  snapshot_ids: ['s1', 's2'],
  member_count: 2,
  members: [
    { name: 'An', amount: 40000 },
    { name: 'Binh', amount: 50000 },
  ],
}

const mounted: { unmount: () => void }[] = []
async function open(props: Record<string, any> = {}) {
  setActivePinia(createPinia())
  const w = mount(PaymentQRModal, {
    props: { show: false, snapshot, memberName: 'An', ...props },
  })
  mounted.push(w)
  await w.setProps({ show: true })
  await flushPromises()
  return w
}

beforeEach(() => {
  vi.useFakeTimers()
  h.poll = { data: null, error: null }
  h.banks = [BANK]
  h.polls = []
  h.apps = { autofill: [], others: [], mobile: false }
  vi.clearAllMocks()
})
afterEach(() => {
  mounted.splice(0).forEach((w) => w.unmount()) // drop the document-level listeners
  vi.useRealTimers()
  vi.unstubAllGlobals()
})

describe('PaymentQRModal (I/O matrix)', () => {
  // Home renders `<PaymentQRModal v-if="showPaymentModal" :show="showPaymentModal">`: the modal is created already open,
  // so the `show` watcher never fires. It must still load the bank account and draw the QR (prod bug: `<img src="">`).
  it('created already open: loads the bank config and shows the QR image', async () => {
    setActivePinia(createPinia())
    const w = mount(PaymentQRModal, { props: { show: true, snapshot, memberName: 'An' } })
    mounted.push(w)
    await flushPromises()
    const src = w.get('[data-ds="QR Image"] img').attributes('src')
    expect(src).toContain('img.vietqr.io/image/')
    expect(src).toContain('TPB-123-compact2')
    expect(src).toContain('amount=54000')
  })

  it('created already open: starts polling the payment status', async () => {
    setActivePinia(createPinia())
    mounted.push(mount(PaymentQRModal, { props: { show: true, snapshot, memberName: 'An' } }))
    await flushPromises()
    await vi.advanceTimersByTimeAsync(5000)
    expect(h.polls[0]).toEqual({ p_snapshot_ids: ['snap1'], p_payment_code: null })
  })

  it('manual transfer info: bank, copyable account number, holder', async () => {
    const writeText = vi.fn().mockResolvedValue(undefined)
    vi.stubGlobal('navigator', { clipboard: { writeText } })
    const w = await open()
    const info = w.get('[data-testid="pay-bank-info"]')
    expect(info.text()).toContain('TPB')
    expect(info.text()).toContain('123')
    expect(info.text()).toContain('CLB')
    await w.get('[data-testid="copy-account"]').trigger('click')
    await flushPromises()
    expect(writeText).toHaveBeenCalledWith('123')
  })

  it('save QR button is there once the QR exists', async () => {
    const w = await open()
    expect(w.get('[data-testid="save-qr"]').text()).toContain(t('payment.saveQr'))
  })

  it('back from the bank app (tab visible again): checks the status at once, not at the next tick', async () => {
    await open()
    expect(h.polls).toHaveLength(0)
    document.dispatchEvent(new Event('visibilitychange'))
    await flushPromises()
    expect(h.polls).toHaveLength(1)
  })

  describe('open banking app', () => {
    const app = (appId: string, name: string) => ({
      appId,
      appName: name,
      bankName: name,
      appLogo: `https://x/${appId}.png`,
    })

    it('desktop: no app grid', async () => {
      h.apps = { autofill: [app('mb', 'MB Bank')], others: [], mobile: false }
      const w = await open()
      expect(w.find('[data-testid="pay-bank-apps"]').exists()).toBe(false)
    })

    it('mobile single: autofill link carries account, remaining amount, code and this page as return url', async () => {
      h.apps = { autofill: [app('mb', 'MB Bank')], others: [app('vcb', 'VCB')], mobile: true }
      const w = await open()
      const q = new URL(w.get('[data-testid="bank-app-autofill"]').attributes('href')!)
      expect(q.origin + q.pathname).toBe('https://dl.vietqr.io/pay')
      expect(q.searchParams.get('app')).toBe('mb')
      expect(q.searchParams.get('ba')).toBe('123@tpb')
      expect(q.searchParams.get('am')).toBe('54000')
      expect(q.searchParams.get('tn')).toBe('CL8F3A21')
      expect(q.searchParams.get('url')).toBe(window.location.href)
    })

    it('mobile group: amount is the group total and the note is the group code', async () => {
      h.apps = { autofill: [app('mb', 'MB Bank')], others: [], mobile: true }
      const w = await open({ snapshot: null, groupData: group })
      const q = new URL(w.get('[data-testid="bank-app-autofill"]').attributes('href')!)
      expect(q.searchParams.get('am')).toBe('90000')
      expect(q.searchParams.get('tn')).toBe('GRP1')
    })

    it('mobile: other banks folded; one only opens the app', async () => {
      h.apps = { autofill: [app('mb', 'MB Bank')], others: [app('vcb', 'VCB')], mobile: true }
      const w = await open()
      expect(w.find('[data-testid="bank-app-other"]').exists()).toBe(false)
      await w.get('[data-testid="bank-apps-more"]').trigger('click')
      expect(w.get('[data-testid="bank-app-other"]').attributes('href')).toBe(
        'https://dl.vietqr.io/pay?app=vcb',
      )
    })
  })

  it('hidden: nothing rendered', () => {
    setActivePinia(createPinia())
    const w = mount(PaymentQRModal, { props: { show: false, snapshot, memberName: 'An' } })
    expect(w.html()).toBe('<!--v-if-->')
  })

  it('pending single: title, Amount Panel Brand, QR url, code card, note, Primary footer', async () => {
    const w = await open()
    expect(w.get('#modal-title').text()).toBe(t('payment.paymentFor', { name: 'An' }))
    expect(w.get('[data-ds="Modal Panel"]').attributes('data-ds-width')).toBe('lg')
    const panel = w.get('[data-ds="Amount Panel"]')
    expect(panel.attributes('data-ds-tone')).toBe('Brand')
    expect(w.get('[data-ds="Payment QR Body"]').attributes('data-ds-state')).toBe('Pending')
    expect(norm(panel.text())).toContain(money(54000))
    expect(w.get('[data-ds="QR Image"] img').attributes('src')).toBe(
      'https://img.vietqr.io/image/TPB-123-compact2.svg?amount=54000&addInfo=CL8F3A21%20An',
    )
    const card = w.get('[data-ds="Transfer Code Card"]')
    expect(card.attributes('data-ds-style')).toBe('Modal')
    expect(card.text()).toContain('CL8F3A21 An')
    const note = w.get('[data-ds="Alert"]')
    expect(note.attributes('data-ds-tone')).toBe('Neutral')
    expect(note.attributes('data-ds-align')).toBe('Center')
    expect(note.text()).toBe(t('payment.qrStatusNote'))
    const footerBtn = w.get('[data-ds="Modal Footer"] [data-ds="Button"]')
    expect(footerBtn.attributes('data-ds-style')).toBe('Primary')
    expect(footerBtn.text()).toBe(t('payment.doneButton'))
  })

  it('no bank configured: shows the not-configured notice and no QR image', async () => {
    h.banks = []
    const w = await open()
    expect(w.get('[data-testid="qr-no-bank"]').text()).toBe(t('payment.noBankConfigured'))
    expect(w.find('[data-ds="QR Image"]').exists()).toBe(false)
  })

  it('poll paid: asks get_snapshots_payment_status, emits payment-complete, shows Result State and Success footer', async () => {
    h.poll = {
      data: [{ id: 'snap1', paid_amount: 54000, final_amount: 54000, status: 'paid' }],
      error: null,
    }
    const w = await open()
    await vi.advanceTimersByTimeAsync(5000)
    await flushPromises()
    expect(h.polls[0]).toEqual({ p_snapshot_ids: ['snap1'], p_payment_code: null })
    expect(w.emitted('payment-complete')).toHaveLength(1)
    expect(w.get('[data-ds="Payment QR Body"]').attributes('data-ds-state')).toBe('Paid')
    expect(w.get('[data-ds="Result State"]').attributes('data-ds-style')).toBe('Circle')
    expect(w.get('[data-ds="Icon Tile"]').attributes('data-ds-style')).toBe('Success Circle')
    const footerBtn = w.get('[data-ds="Modal Footer"] [data-ds="Button"]')
    expect(footerBtn.attributes('data-ds-style')).toBe('Success')
    expect(footerBtn.text()).toBe(t('payment.confirmAndClose'))
  })

  it('poll error: stays pending', async () => {
    const log = vi.spyOn(console, 'error').mockImplementation(() => {})
    h.poll = { data: null, error: { message: 'down' } }
    const w = await open()
    await vi.advanceTimersByTimeAsync(5000)
    await flushPromises()
    expect(w.emitted('payment-complete')).toBeUndefined()
    expect(w.find('[data-ds="Result State"]').exists()).toBe(false)
    log.mockRestore()
  })

  it('group: title, Amount List Item Simple rows, poll by ids', async () => {
    h.poll = { data: [], error: null }
    const w = await open({ snapshot: null, groupData: group })
    expect(w.get('#modal-title').text()).toBe(t('payment.groupPaymentFor', { count: 2 }))
    const rows = w.findAll('[data-ds="Amount List Item"]')
    expect(rows).toHaveLength(2)
    expect(rows.every((r) => r.attributes('data-ds-style') === 'Simple')).toBe(true)
    await vi.advanceTimersByTimeAsync(5000)
    await flushPromises()
    expect(h.polls[0]).toEqual({ p_snapshot_ids: ['s1', 's2'], p_payment_code: null })
  })

  it('copy: writes the transfer content and shows the Copied state', async () => {
    const writeText = vi.fn().mockResolvedValue(undefined)
    vi.stubGlobal('navigator', { clipboard: { writeText } })
    const w = await open()
    await w.get('[data-ds="Copy Button"]').trigger('click')
    await flushPromises()
    expect(writeText).toHaveBeenCalledWith('CL8F3A21 An')
    expect(w.get('[data-ds="Copy Button"]').attributes('data-ds-state')).toBe('Copied')
    expect(w.get('[data-ds="Transfer Code Card"]').attributes('data-ds-state')).toBe('Copied')
  })

  it('copy without a clipboard: error toast', async () => {
    vi.stubGlobal('navigator', {})
    const w = await open()
    await w.get('[data-ds="Copy Button"]').trigger('click')
    expect(h.toast.error).toHaveBeenCalledWith(t('payment.copyFailed'))
  })

  it('close: header X, scrim and footer each emit close', async () => {
    const w = await open()
    await w.get('[data-ds="Modal Header"] button').trigger('click')
    await w.get('[data-ds="Modal Scrim"]').trigger('click')
    await w.get('[data-ds="Modal Footer"] button').trigger('click')
    expect(w.emitted('close')).toHaveLength(3)
    expect(w.get('[data-ds="Modal Scrim"]').attributes('data-ds-style')).toBe('Default')
  })
})
