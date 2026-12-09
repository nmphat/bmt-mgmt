import { describe, it, expect, vi } from 'vitest'
import { usePagedList } from '@/composables/usePagedList'

const deferred = <T>() => {
  let resolve!: (v: T) => void
  let reject!: (e: unknown) => void
  const promise = new Promise<T>((res, rej) => ((resolve = res), (reject = rej)))
  return { promise, resolve, reject }
}
const page = (from: number, n: number, total: number) => ({
  rows: Array.from({ length: n }, (_, i) => from + i),
  total,
})

describe('usePagedList', () => {
  it('reload fills page 1; loadMore appends the next page using the number of rows already shown as offset', async () => {
    const fetchPage = vi.fn(async (offset: number, limit: number) =>
      page(offset, Math.min(limit, 5 - offset), 5),
    )
    const list = usePagedList(fetchPage, 3)
    await list.reload()
    expect(fetchPage).toHaveBeenLastCalledWith(0, 3)
    expect(list.items.value).toEqual([0, 1, 2])
    expect(list.hasMore.value).toBe(true)
    expect(list.remaining.value).toBe(2)
    await list.loadMore()
    expect(fetchPage).toHaveBeenLastCalledWith(3, 3)
    expect(list.items.value).toEqual([0, 1, 2, 3, 4])
    expect(list.hasMore.value).toBe(false)
    await list.loadMore() // nothing left: no request
    expect(fetchPage).toHaveBeenCalledTimes(2)
  })

  it('a slow older request never overwrites a newer reload', async () => {
    const slow = deferred<ReturnType<typeof page>>()
    const fast = deferred<ReturnType<typeof page>>()
    const fetchPage = vi.fn().mockReturnValueOnce(slow.promise).mockReturnValueOnce(fast.promise)
    const list = usePagedList<number>(fetchPage, 3)
    const first = list.reload()
    const second = list.reload()
    fast.resolve(page(100, 1, 1))
    await second
    slow.resolve(page(0, 3, 9))
    await first
    expect(list.items.value).toEqual([100])
    expect(list.total.value).toBe(1)
    expect(list.loading.value).toBe(false)
  })

  it('a failed loadMore keeps the rows and can be retried for the same page', async () => {
    const fetchPage = vi
      .fn()
      .mockResolvedValueOnce(page(0, 3, 6))
      .mockRejectedValueOnce(new Error('down'))
      .mockResolvedValueOnce(page(3, 3, 6))
    const list = usePagedList<number>(fetchPage, 3)
    await list.reload()
    await list.loadMore()
    expect(list.items.value).toEqual([0, 1, 2])
    expect(list.loadMoreError.value).toBeInstanceOf(Error)
    expect(list.loadingMore.value).toBe(false)
    await list.loadMore()
    expect(fetchPage).toHaveBeenLastCalledWith(3, 3)
    expect(list.items.value).toEqual([0, 1, 2, 3, 4, 5])
    expect(list.loadMoreError.value).toBeNull()
  })

  it('a failed reload clears the rows and reports the error', async () => {
    const fetchPage = vi
      .fn()
      .mockResolvedValueOnce(page(0, 2, 2))
      .mockRejectedValueOnce(new Error('x'))
    const list = usePagedList<number>(fetchPage, 3)
    await list.reload()
    await list.reload()
    expect(list.error.value).toBeInstanceOf(Error)
    expect(list.items.value).toEqual([])
    expect(list.loading.value).toBe(false)
  })

  it('loadMore is ignored while a reload is running', async () => {
    const first = deferred<ReturnType<typeof page>>()
    const fetchPage = vi.fn().mockReturnValueOnce(first.promise)
    const list = usePagedList<number>(fetchPage, 3)
    const reloading = list.reload()
    await list.loadMore()
    expect(fetchPage).toHaveBeenCalledTimes(1)
    first.resolve(page(0, 3, 9))
    await reloading
  })
})
