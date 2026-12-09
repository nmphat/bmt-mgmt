import type { GroupPaymentData } from '@/types'

// Payments (group code + amount) are created ahead of the tap, so the QR sheet does not wait for the RPC.
// One entry per set of members (order does not matter). An entry lives `ttlMs`: after that the amount may have moved
// (a transfer arrived, the price was edited), so it is created again. A failed request is not kept.
export function usePaymentPrefetch(
  create: (memberIds: string[]) => Promise<GroupPaymentData | null>,
  onReady?: (data: GroupPaymentData) => void,
  { ttlMs = 3 * 60_000, concurrency = 3 } = {},
) {
  const cache = new Map<string, { at: number; promise: Promise<GroupPaymentData | null> }>()
  const keyOf = (ids: string[]) => [...new Set(ids)].sort().join(',')

  function get(ids: string[]): Promise<GroupPaymentData | null> {
    const key = keyOf(ids)
    const hit = cache.get(key)
    if (hit && Date.now() - hit.at < ttlMs) return hit.promise
    const promise = create(ids)
    cache.set(key, { at: Date.now(), promise })
    promise
      .then((data) => data && onReady?.(data))
      .catch(() => {
        if (cache.get(key)?.promise === promise) cache.delete(key)
      })
    return promise
  }

  const isFresh = (ids: string[]) => {
    const hit = cache.get(keyOf(ids))
    return !!hit && Date.now() - hit.at < ttlMs
  }

  // Warm several sets, `concurrency` at a time, skipping those already cached. Errors are ignored: the tap retries.
  async function warm(sets: string[][]) {
    const queue = sets.filter((ids) => ids.length > 0 && !isFresh(ids))
    const worker = async () => {
      for (let ids = queue.shift(); ids; ids = queue.shift()) {
        try {
          await get(ids)
        } catch {
          /* the tap will try again */
        }
      }
    }
    await Promise.all(Array.from({ length: Math.min(concurrency, queue.length) }, worker))
  }

  return { get, warm, clear: () => cache.clear() }
}
