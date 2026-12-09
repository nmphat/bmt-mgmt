import { nextTick, onBeforeUnmount, watch, type Ref } from 'vue'

const FOCUSABLE =
  'a[href], button:not([disabled]), input:not([disabled]):not([type="hidden"]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])'

// Number of modals that currently hold the body scroll lock, so stacked modals unlock only when the last closes.
let lockCount = 0
let previousOverflow = ''

function lockScroll() {
  if (lockCount++ === 0) {
    previousOverflow = document.body.style.overflow
    document.body.style.overflow = 'hidden'
  }
}

function unlockScroll() {
  if (lockCount > 0 && --lockCount === 0) document.body.style.overflow = previousOverflow
}

/**
 * Keyboard and focus contract for a modal dialog: Escape closes, Tab stays inside, the body does not scroll behind
 * it, focus moves in on open and goes back to the opener on close. `root` is the element with role="dialog".
 */
export function useModalA11y(
  open: Ref<boolean>,
  root: Ref<HTMLElement | null>,
  onClose: () => void,
) {
  let opener: HTMLElement | null = null
  let active = false

  function focusables() {
    return root.value
      ? Array.from(root.value.querySelectorAll<HTMLElement>(FOCUSABLE)).filter(
          (el) => el.offsetParent !== null || el === document.activeElement,
        )
      : []
  }

  function onKeydown(e: KeyboardEvent) {
    if (e.key === 'Escape') {
      e.stopPropagation()
      onClose()
      return
    }
    if (e.key !== 'Tab' || !root.value) return
    const items = focusables()
    if (items.length === 0) {
      e.preventDefault()
      root.value.focus()
      return
    }
    const first = items[0]!
    const last = items[items.length - 1]!
    const current = document.activeElement
    if (e.shiftKey && (current === first || !root.value.contains(current))) {
      e.preventDefault()
      last.focus()
    } else if (!e.shiftKey && (current === last || !root.value.contains(current))) {
      e.preventDefault()
      first.focus()
    }
  }

  async function activate() {
    if (active) return
    active = true
    opener = document.activeElement instanceof HTMLElement ? document.activeElement : null
    lockScroll()
    document.addEventListener('keydown', onKeydown, true)
    await nextTick()
    const target = focusables()[0] ?? root.value
    target?.focus()
  }

  function deactivate() {
    if (!active) return
    active = false
    document.removeEventListener('keydown', onKeydown, true)
    unlockScroll()
    opener?.focus()
    opener = null
  }

  watch(open, (isOpen) => (isOpen ? activate() : deactivate()), { immediate: true })
  onBeforeUnmount(deactivate)
}
