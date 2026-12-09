import { describe, it, expect } from 'vitest'
import { mount } from '@vue/test-utils'
import FilterChip from '@/components/ui/FilterChip.vue'

describe('FilterChip', () => {
  it('is a toggle button exposing its pressed state and count', () => {
    const w = mount(FilterChip, { props: { selected: true, count: 3 }, slots: { default: 'Open' } })
    expect(w.element.tagName).toBe('BUTTON')
    expect(w.attributes('type')).toBe('button')
    expect(w.attributes('aria-pressed')).toBe('true')
    expect(w.attributes('data-ds-selected')).toBe('true')
    expect(w.text()).toBe('Open3')
  })

  it('defaults to unpressed with no count', () => {
    const w = mount(FilterChip, { slots: { default: 'All' } })
    expect(w.attributes('aria-pressed')).toBe('false')
    expect(w.text()).toBe('All')
  })
})
