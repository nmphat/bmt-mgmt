import { describe, it, expect } from 'vitest'
import { mount } from '@vue/test-utils'
import PageContainer from '@/components/ui/PageContainer.vue'

describe('PageContainer', () => {
  it('defaults to Wide with shared gutters', () => {
    const w = mount(PageContainer, { slots: { default: '<p>body</p>' } })
    expect(w.attributes('data-ds')).toBe('Page Container')
    expect(w.attributes('data-ds-width')).toBe('Wide')
    expect(w.classes()).toEqual(expect.arrayContaining(['px-4', 'sm:px-6', 'lg:px-8', 'py-6']))
    const inner = (w.element.firstElementChild as HTMLElement).classList
    expect(inner.contains('max-w-[var(--page-max-w)]')).toBe(true)
    expect(inner.contains('mx-auto')).toBe(true)
    expect(w.get('p').text()).toBe('body')
  })

  it('Narrow uses the narrow token', () => {
    const w = mount(PageContainer, { props: { width: 'Narrow' } })
    expect(w.attributes('data-ds-width')).toBe('Narrow')
    expect(
      (w.element.firstElementChild as HTMLElement).classList.contains(
        'max-w-[var(--page-max-w-narrow)]',
      ),
    ).toBe(true)
  })
})
