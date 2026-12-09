import { onScopeDispose, ref, watch, type Ref } from 'vue'

/**
 * `true` only once `source` has been true for `delayMs` without a break. Becomes `false` at once when
 * `source` does. Used so a skeleton does not flash for a request that answers in a blink.
 */
export function useDelayedFlag(source: Ref<boolean>, delayMs = 150) {
  const flag = ref(false)
  let timer: ReturnType<typeof setTimeout> | undefined

  watch(
    source,
    (on) => {
      clearTimeout(timer)
      if (on) {
        timer = setTimeout(() => (flag.value = true), delayMs)
      } else {
        flag.value = false
      }
    },
    { immediate: true },
  )
  onScopeDispose(() => clearTimeout(timer))
  return flag
}
