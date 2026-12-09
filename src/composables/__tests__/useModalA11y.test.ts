import { describe, it, expect, vi, afterEach } from 'vitest'
import { defineComponent, ref, nextTick } from 'vue'
import { mount } from '@vue/test-utils'
import { useModalA11y } from '@/composables/useModalA11y'

const Host = defineComponent({
  props: { onClose: { type: Function, required: true } },
  setup(props) {
    const open = ref(false)
    const root = ref<HTMLElement | null>(null)
    useModalA11y(open, root, () => (props.onClose as () => void)())
    return { open, root }
  },
  template: `
    <div>
      <button id="trigger">open</button>
      <div v-if="open" ref="root" role="dialog" tabindex="-1">
        <button id="a">a</button>
        <button id="b">b</button>
      </div>
    </div>`,
})

const flush = async () => {
  await nextTick()
  await nextTick()
}

afterEach(() => {
  document.body.innerHTML = ''
  document.body.style.overflow = ''
})

async function openHost() {
  const onClose = vi.fn()
  const w = mount(Host, { props: { onClose }, attachTo: document.body })
  ;(w.element.querySelector('#trigger') as HTMLElement).focus()
  ;(w.vm as any).open = true
  await flush()
  return { w, onClose }
}

describe('useModalA11y', () => {
  it('focuses the first control, locks body scroll, and closes on Escape', async () => {
    const { w, onClose } = await openHost()
    expect(document.activeElement?.id).toBe('a')
    expect(document.body.style.overflow).toBe('hidden')
    document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }))
    expect(onClose).toHaveBeenCalledTimes(1)
    w.unmount()
  })

  it('wraps Tab and Shift+Tab inside the dialog', async () => {
    const { w } = await openHost()
    const a = w.element.querySelector('#a') as HTMLElement
    const b = w.element.querySelector('#b') as HTMLElement
    b.focus()
    document.dispatchEvent(
      new KeyboardEvent('keydown', { key: 'Tab', bubbles: true, cancelable: true }),
    )
    expect(document.activeElement).toBe(a)
    document.dispatchEvent(
      new KeyboardEvent('keydown', { key: 'Tab', shiftKey: true, bubbles: true, cancelable: true }),
    )
    expect(document.activeElement).toBe(b)
    w.unmount()
  })

  it('restores scroll and returns focus to the opener when closed', async () => {
    const { w } = await openHost()
    ;(w.vm as any).open = false
    await flush()
    expect(document.body.style.overflow).toBe('')
    expect(document.activeElement?.id).toBe('trigger')
    w.unmount()
  })
})
