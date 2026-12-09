import { describe, it, expect } from 'vitest'
import { mount } from '@vue/test-utils'
import MultiSelectCombobox from '@/components/ui/MultiSelectCombobox.vue'

const OPTIONS = [
  { value: 'p', label: 'Phát' },
  { value: 'c', label: 'Châu' },
  { value: 'n', label: 'Nguyễn Văn A' },
]

function mountCombo(modelValue: string[] = []) {
  return mount(MultiSelectCombobox, {
    props: {
      options: OPTIONS,
      label: 'People',
      searchPlaceholder: 'Search people',
      emptyText: 'Nobody',
      modelValue,
      'onUpdate:modelValue': (v: string[]) => w.setProps({ modelValue: v }),
    },
    attachTo: document.body,
  })
}
let w: ReturnType<typeof mountCombo>

describe('MultiSelectCombobox', () => {
  it('is closed by default; the trigger opens the panel and focuses the search box', async () => {
    w = mountCombo()
    expect(w.find('[data-testid="combo-panel"]').exists()).toBe(false)
    await w.get('[data-testid="combo-trigger"]').trigger('click')
    expect(w.get('[data-testid="combo-trigger"]').attributes('aria-expanded')).toBe('true')
    expect(w.findAll('[data-testid="combo-option"]')).toHaveLength(3)
    expect(document.activeElement).toBe(w.get('[data-testid="combo-search"]').element)
    w.unmount()
  })

  it('selecting several options emits them all (OR set), shows a count and removable chips', async () => {
    w = mountCombo()
    await w.get('[data-testid="combo-trigger"]').trigger('click')
    const boxes = w.findAll('[data-testid="combo-option"] input')
    await boxes[0]!.setValue(true)
    await w.findAll('[data-testid="combo-option"] input')[1]!.setValue(true)
    expect(w.props('modelValue')).toEqual(['p', 'c'])
    expect(w.get('[data-testid="combo-count"]').text()).toBe('2')
    const chips = w.get('[data-testid="combo-chips"]')
    expect(chips.text()).toContain('Phát')
    expect(chips.text()).toContain('Châu')
    await chips.findAll('button')[0]!.trigger('click')
    expect(w.props('modelValue')).toEqual(['c'])
    w.unmount()
  })

  it('search ignores case and diacritics; no match shows the empty text', async () => {
    w = mountCombo()
    await w.get('[data-testid="combo-trigger"]').trigger('click')
    await w.get('[data-testid="combo-search"]').setValue('chau')
    expect(w.findAll('[data-testid="combo-option"]').map((o) => o.text())).toEqual(['Châu'])
    await w.get('[data-testid="combo-search"]').setValue('nguyen')
    expect(w.findAll('[data-testid="combo-option"]').map((o) => o.text())).toEqual(['Nguyễn Văn A'])
    await w.get('[data-testid="combo-search"]').setValue('zzz')
    expect(w.text()).toContain('Nobody')
    w.unmount()
  })

  it('selected options are listed first; Clear empties the selection', async () => {
    w = mountCombo(['n'])
    await w.get('[data-testid="combo-trigger"]').trigger('click')
    expect(w.findAll('[data-testid="combo-option"]')[0]!.text()).toBe('Nguyễn Văn A')
    await w.get('[data-testid="combo-clear"]').trigger('click')
    expect(w.props('modelValue')).toEqual([])
    expect(w.find('[data-testid="combo-count"]').exists()).toBe(false)
    w.unmount()
  })

  it('Escape and Done close the panel and return focus to the trigger', async () => {
    w = mountCombo()
    await w.get('[data-testid="combo-trigger"]').trigger('click')
    await w.get('[data-testid="combo-search"]').trigger('keydown', { key: 'Escape' })
    expect(w.find('[data-testid="combo-panel"]').exists()).toBe(false)
    expect(document.activeElement).toBe(w.get('[data-testid="combo-trigger"]').element)
    await w.get('[data-testid="combo-trigger"]').trigger('click')
    await w.get('[data-testid="combo-done"]').trigger('click')
    expect(w.find('[data-testid="combo-panel"]').exists()).toBe(false)
    w.unmount()
  })

  it('a pointer press outside closes the panel', async () => {
    w = mountCombo()
    await w.get('[data-testid="combo-trigger"]').trigger('click')
    document.body.dispatchEvent(new Event('pointerdown', { bubbles: true }))
    await w.vm.$nextTick()
    expect(w.find('[data-testid="combo-panel"]').exists()).toBe(false)
    w.unmount()
  })
})
