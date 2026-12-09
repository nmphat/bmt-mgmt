import { reactive } from 'vue'

export interface ConfirmOptions {
  // Destructive actions get the Danger button; default is Primary.
  danger?: boolean
  confirmLabel?: string
}

interface ConfirmState {
  open: boolean
  message: string
  danger: boolean
  confirmLabel?: string
}

// One dialog for the whole app: <ConfirmDialog /> in App.vue renders this state.
export const confirmState = reactive<ConfirmState>({
  open: false,
  message: '',
  danger: false,
  confirmLabel: undefined,
})

let resolver: ((ok: boolean) => void) | null = null

/** Promise replacement for window.confirm(). Resolves true on confirm, false on cancel, Esc or scrim click. */
export function confirmAction(message: string, options: ConfirmOptions = {}): Promise<boolean> {
  resolver?.(false) // a second request cancels the first instead of leaving it hanging
  confirmState.message = message
  confirmState.danger = options.danger ?? false
  confirmState.confirmLabel = options.confirmLabel
  confirmState.open = true
  return new Promise<boolean>((resolve) => {
    resolver = resolve
  })
}

export function settleConfirm(ok: boolean) {
  confirmState.open = false
  const done = resolver
  resolver = null
  done?.(ok)
}
