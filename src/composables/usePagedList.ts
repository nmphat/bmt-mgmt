import { computed, ref, type Ref } from 'vue'

export interface PagedResult<T> {
  rows: T[]
  total: number
}

/**
 * Server-paged list with "load more". One place for the three things every list gets wrong by hand:
 *  - a newer request wins: a slow answer to an older search can never overwrite the newer one;
 *  - a failed "load more" keeps the rows already shown and lets the same page be retried;
 *  - `reload()` goes back to page 1 and replaces the rows, `loadMore()` appends the next page.
 */
export function usePagedList<T>(
  fetchPage: (offset: number, limit: number) => Promise<PagedResult<T>>,
  pageSize = 18,
) {
  const items = ref<T[]>([]) as Ref<T[]>
  const total = ref(0)
  const loading = ref(false)
  const loadingMore = ref(false)
  const error = ref<unknown>(null)
  const loadMoreError = ref<unknown>(null)
  let token = 0

  const hasMore = computed(() => items.value.length < total.value)
  const remaining = computed(() => Math.max(total.value - items.value.length, 0))

  async function reload() {
    const mine = ++token
    loading.value = true
    loadingMore.value = false
    error.value = null
    loadMoreError.value = null
    try {
      const page = await fetchPage(0, pageSize)
      if (mine !== token) return
      items.value = page.rows
      total.value = page.total
    } catch (e) {
      if (mine !== token) return
      error.value = e
      items.value = []
      total.value = 0
    } finally {
      if (mine === token) loading.value = false
    }
  }

  async function loadMore() {
    if (loading.value || loadingMore.value || !hasMore.value) return
    const mine = ++token
    loadingMore.value = true
    loadMoreError.value = null
    try {
      const page = await fetchPage(items.value.length, pageSize)
      if (mine !== token) return
      items.value = [...items.value, ...page.rows]
      total.value = page.total
    } catch (e) {
      if (mine !== token) return
      loadMoreError.value = e
    } finally {
      if (mine === token) loadingMore.value = false
    }
  }

  return {
    items,
    total,
    loading,
    loadingMore,
    error,
    loadMoreError,
    hasMore,
    remaining,
    reload,
    loadMore,
  }
}
