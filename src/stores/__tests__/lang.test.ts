import { describe, it, expect, beforeEach } from 'vitest'
import { createPinia, setActivePinia } from 'pinia'
import { useLangStore } from '@/stores/lang'

describe('lang store', () => {
  beforeEach(() => {
    localStorage.clear()
    setActivePinia(createPinia())
  })

  it('falls back to vi for an unknown stored locale', () => {
    localStorage.setItem('lang', 'fr')
    expect(useLangStore().currentLang).toBe('vi')
  })

  it('keeps <html lang> in step with the language', () => {
    const store = useLangStore()
    expect(document.documentElement.lang).toBe('vi')
    store.setLang('en')
    return Promise.resolve().then(() => expect(document.documentElement.lang).toBe('en'))
  })

  it('replaces every occurrence of a placeholder', () => {
    const store = useLangStore()
    expect(store.t('payment.groupInstructions', { count: 2, code: 'X' })).not.toContain('{code}')
  })
})
