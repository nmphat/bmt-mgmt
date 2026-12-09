import { describe, it, expect } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import ConfirmDialog from '@/components/ConfirmDialog.vue'
import { confirmAction, settleConfirm } from '@/composables/useConfirm'

function open(message: string, danger = false) {
  setActivePinia(createPinia())
  const w = mount(ConfirmDialog, { attachTo: document.body })
  const result = confirmAction(message, { danger })
  return { w, result }
}

describe('ConfirmDialog', () => {
  it('is hidden until a confirmation is requested', () => {
    setActivePinia(createPinia())
    const w = mount(ConfirmDialog)
    expect(w.find('[data-ds="Confirm Dialog"]').exists()).toBe(false)
    w.unmount()
  })

  it('resolves true on confirm and shows the message in an alertdialog', async () => {
    const { w, result } = open('Delete this?', true)
    await flushPromises()
    const dlg = w.get('[role="alertdialog"]')
    expect(dlg.text()).toContain('Delete this?')
    const buttons = dlg.findAll('[data-ds="Modal Footer"] [data-ds="Button"]')
    expect(buttons[0]!.attributes('data-ds-style')).toBe('Danger')
    await buttons[0]!.trigger('click')
    await expect(result).resolves.toBe(true)
    await flushPromises()
    expect(w.find('[role="alertdialog"]').exists()).toBe(false)
    w.unmount()
  })

  it('resolves false on cancel, scrim click and Escape', async () => {
    const a = open('A?')
    await flushPromises()
    await a.w.findAll('[data-ds="Modal Footer"] [data-ds="Button"]')[1]!.trigger('click')
    await expect(a.result).resolves.toBe(false)
    a.w.unmount()

    const b = open('B?')
    await flushPromises()
    await b.w.get('[data-ds="Modal Scrim"]').trigger('click')
    await expect(b.result).resolves.toBe(false)
    b.w.unmount()

    const c = open('C?')
    await flushPromises()
    document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }))
    await expect(c.result).resolves.toBe(false)
    c.w.unmount()
    settleConfirm(false)
  })
})
