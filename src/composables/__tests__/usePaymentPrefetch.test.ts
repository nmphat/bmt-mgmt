import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { usePaymentPrefetch } from '@/composables/usePaymentPrefetch'
import type { GroupPaymentData } from '@/types'

const pay = (code: string): GroupPaymentData => ({
  group_code: code,
  total_amount: 1000,
  snapshot_ids: [],
  member_count: 1,
  members: [],
})

beforeEach(() => vi.useFakeTimers())
afterEach(() => vi.useRealTimers())

describe('usePaymentPrefetch', () => {
  it('creates once per set of members, whatever the order, and shares an in-flight request', async () => {
    const create = vi.fn(async () => pay('G1'))
    const p = usePaymentPrefetch(create)
    const [a, b] = await Promise.all([p.get(['m2', 'm1']), p.get(['m1', 'm2', 'm1'])])
    expect(create).toHaveBeenCalledTimes(1)
    expect(a).toBe(b)
  })

  it('creates again after the entry is older than the ttl (the amount may have moved)', async () => {
    const create = vi.fn(async () => pay('G1'))
    const p = usePaymentPrefetch(create, undefined, { ttlMs: 1000 })
    await p.get(['m1'])
    vi.advanceTimersByTime(1001)
    await p.get(['m1'])
    expect(create).toHaveBeenCalledTimes(2)
  })

  it('does not keep a failed request: the next call tries again', async () => {
    const create = vi.fn().mockRejectedValueOnce(new Error('x')).mockResolvedValue(pay('G1'))
    const p = usePaymentPrefetch(create)
    await expect(p.get(['m1'])).rejects.toThrow('x')
    await Promise.resolve()
    expect((await p.get(['m1']))?.group_code).toBe('G1')
    expect(create).toHaveBeenCalledTimes(2)
  })

  it('clear() forgets everything', async () => {
    const create = vi.fn(async () => pay('G1'))
    const p = usePaymentPrefetch(create)
    await p.get(['m1'])
    p.clear()
    await p.get(['m1'])
    expect(create).toHaveBeenCalledTimes(2)
  })

  it('calls onReady with each created payment', async () => {
    const onReady = vi.fn()
    const p = usePaymentPrefetch(async () => pay('G7'), onReady)
    await p.get(['m1'])
    await Promise.resolve()
    expect(onReady).toHaveBeenCalledWith(expect.objectContaining({ group_code: 'G7' }))
  })

  it('warm: skips cached sets, ignores errors and runs at most `concurrency` at once', async () => {
    let running = 0
    let peak = 0
    const create = vi.fn(async (ids: string[]) => {
      running++
      peak = Math.max(peak, running)
      await new Promise((r) => setTimeout(r, 10))
      running--
      if (ids[0] === 'bad') throw new Error('x')
      return pay(ids[0])
    })
    const p = usePaymentPrefetch(create, undefined, { concurrency: 2 })
    const first = p.get(['m1'])
    await vi.advanceTimersByTimeAsync(20)
    await first
    create.mockClear()
    const warming = p.warm([['m1'], ['m2'], ['bad'], ['m3'], ['m4']])
    await vi.advanceTimersByTimeAsync(100)
    await warming
    expect(create.mock.calls.map((c) => c[0][0])).toEqual(['m2', 'bad', 'm3', 'm4']) // m1 was cached
    expect(peak).toBeLessThanOrEqual(2)
  })
})
