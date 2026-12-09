import { defineStore } from 'pinia'
import { ref, computed, watch } from 'vue'
import { messages, type Locale } from '../locales/messages'

export const useLangStore = defineStore('lang', () => {
  // Stored value is untrusted (stale key, private mode, webviews): accept only a known locale.
  function readStoredLang(): Locale {
    try {
      const stored = localStorage.getItem('lang')
      if (stored && stored in messages) return stored as Locale
    } catch {
      /* storage unavailable */
    }
    return 'vi'
  }
  const currentLang = ref<Locale>(readStoredLang())

  // Screen readers and the browser translate prompt read <html lang>.
  watch(
    currentLang,
    (lang) => {
      document.documentElement.lang = lang
    },
    { immediate: true },
  )

  function setLang(lang: Locale) {
    currentLang.value = lang
    try {
      localStorage.setItem('lang', lang)
    } catch {
      /* storage unavailable */
    }
  }

  const t = computed(() => {
    return (path: string, args?: Record<string, any>) => {
      const keys = path.split('.')
      let value: any = messages[currentLang.value]

      for (const key of keys) {
        if (value && typeof value === 'object' && key in value) {
          value = value[key]
        } else {
          return path
        }
      }

      if (typeof value === 'string' && args) {
        return Object.entries(args).reduce(
          (acc, [k, v]) => acc.split(`{${k}}`).join(String(v)),
          value,
        )
      }

      return value || path
    }
  })

  return {
    currentLang,
    setLang,
    t,
  }
})
