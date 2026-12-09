import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { effectScope, ref } from 'vue'
import { useDelayedFlag } from '@/composables/useDelayedFlag'

beforeEach(() => vi.useFakeTimers())
afterEach(() => vi.useRealTimers())

const make = (initial: boolean, ms = 150) => {
  const source = ref(initial)
  const scope = effectScope()
  const flag = scope.run(() => useDelayedFlag(source, ms))!
  return { source, flag, scope }
}

describe('useDelayedFlag', () => {
  it('turns true only after the delay', async () => {
    const { flag } = make(true)
    expect(flag.value).toBe(false)
    await vi.advanceTimersByTimeAsync(149)
    expect(flag.value).toBe(false)
    await vi.advanceTimersByTimeAsync(2)
    expect(flag.value).toBe(true)
  })

  it('a request that ends within the delay never shows the flag', async () => {
    const { source, flag } = make(true)
    await vi.advanceTimersByTimeAsync(100)
    source.value = false
    await vi.advanceTimersByTimeAsync(500)
    expect(flag.value).toBe(false)
  })

  it('turns false at once when the source ends, and restarts the delay next time', async () => {
    const { source, flag } = make(true)
    await vi.advanceTimersByTimeAsync(200)
    expect(flag.value).toBe(true)
    source.value = false
    await Promise.resolve()
    expect(flag.value).toBe(false)
    source.value = true
    await vi.advanceTimersByTimeAsync(100)
    expect(flag.value).toBe(false)
    await vi.advanceTimersByTimeAsync(60)
    expect(flag.value).toBe(true)
  })

  it('stops its timer when the scope is disposed', async () => {
    const { flag, scope } = make(true)
    scope.stop()
    await vi.advanceTimersByTimeAsync(500)
    expect(flag.value).toBe(false)
  })
})
