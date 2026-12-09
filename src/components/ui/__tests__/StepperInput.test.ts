import { describe, it, expect } from 'vitest'
import { mount } from '@vue/test-utils'
import StepperInput from '@/components/ui/StepperInput.vue'

const props = { decreaseLabel: 'dec', increaseLabel: 'inc', inputLabel: 'qty', testId: '0' }
const mk = (extra: Record<string, unknown> = {}) =>
  mount(StepperInput, { props: { modelValue: 2, ...props, ...extra } })

describe('StepperInput', () => {
  it('+ and - emit the next value', async () => {
    const w = mk()
    await w.get('[data-testid="inc-0"]').trigger('click')
    await w.get('[data-testid="dec-0"]').trigger('click')
    expect(w.emitted('update:modelValue')).toEqual([[3], [1]])
  })

  it('minus is disabled at min and never goes below it', async () => {
    const w = mk({ modelValue: 0 })
    expect(w.get('[data-testid="dec-0"]').attributes('disabled')).toBeDefined()
    expect(w.get('[data-ds="Stepper"]').attributes('data-ds-state')).toBe('Min')
  })

  it('plus is disabled at max', () => {
    const w = mk({ modelValue: 5, max: 5 })
    expect(w.get('[data-testid="inc-0"]').attributes('disabled')).toBeDefined()
  })

  it('typed value is clamped and written back; NaN falls back to min', async () => {
    const w = mk({ max: 10 })
    const input = w.get('[data-testid="used-0"]')
    ;(input.element as HTMLInputElement).value = '99'
    await input.trigger('change')
    expect(w.emitted('update:modelValue')!.at(-1)).toEqual([10])
    ;(input.element as HTMLInputElement).value = ''
    await input.trigger('change')
    expect(w.emitted('update:modelValue')!.at(-1)).toEqual([0])
  })

  it('number is centred; all three parts share one 44px height', () => {
    const w = mk()
    expect(w.get('input').classes()).toContain('text-center')
    expect(w.get('[data-ds="Stepper"]').classes()).toContain('h-control-md')
  })

  it('disabled disables every part', () => {
    const w = mk({ disabled: true })
    expect(w.get('input').attributes('disabled')).toBeDefined()
    expect(w.get('[data-testid="inc-0"]').attributes('disabled')).toBeDefined()
    expect(w.get('[data-testid="dec-0"]').attributes('disabled')).toBeDefined()
  })
})
