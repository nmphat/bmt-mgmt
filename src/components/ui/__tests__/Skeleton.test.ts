import { describe, it, expect } from 'vitest'
import { mount } from '@vue/test-utils'
import { createPinia, setActivePinia } from 'pinia'
import Skeleton from '@/components/ui/Skeleton.vue'
import SkeletonRegion from '@/components/skeletons/SkeletonRegion.vue'

describe('Skeleton', () => {
  it('is decorative, pulses, and stops pulsing under reduced motion', () => {
    const w = mount(Skeleton)
    expect(w.attributes('aria-hidden')).toBe('true')
    expect(w.attributes('data-ds')).toBe('Skeleton')
    expect(w.classes()).toContain('animate-pulse')
    expect(w.classes()).toContain('motion-reduce:animate-none')
  })

  it('shape picks the base size; a class prop overrides it', () => {
    expect(mount(Skeleton, { props: { shape: 'Circle' } }).classes()).toContain('rounded-full')
    const w = mount(Skeleton, { props: { shape: 'Line', class: 'w-1/2' } })
    expect(w.classes()).toContain('w-1/2')
  })
})

describe('SkeletonRegion', () => {
  it('announces loading once and marks the region busy', () => {
    setActivePinia(createPinia())
    const w = mount(SkeletonRegion, { slots: { default: '<div class="x"></div>' } })
    expect(w.attributes('role')).toBe('status')
    expect(w.attributes('aria-busy')).toBe('true')
    expect(w.get('.sr-only').text().length).toBeGreaterThan(0)
    expect(w.find('.x').exists()).toBe(true)
  })
})
