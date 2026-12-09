import { defineStore } from 'pinia'
import { ref } from 'vue'
import { supabase } from '@/lib/supabase'
import { DEFAULT_TIMEZONE } from '@/config/timezone'
import { getAppTimezone, isValidTimezone, setAppTimezone } from '@/utils/datetime'

// Admin-editable app settings, loaded once at boot. `timezone` is reactive so the UI can re-render when it changes
// (utils/datetime itself is a plain module-level setting).
export const useAppSettingsStore = defineStore('appSettings', () => {
  const timezone = ref(DEFAULT_TIMEZONE)
  const loaded = ref(false)

  function applyTimezone(z: string | null | undefined) {
    if (z && isValidTimezone(z)) {
      setAppTimezone(z)
      timezone.value = getAppTimezone()
    }
  }

  /** Never throws: on any failure the built-in default stays in force. */
  async function load() {
    try {
      const { data, error } = await supabase.rpc('get_app_settings')
      if (error) throw error
      applyTimezone((data as Record<string, string> | null)?.app_timezone)
    } catch (e) {
      console.error('Could not load app settings, using defaults:', e)
    } finally {
      loaded.value = true
    }
  }

  async function saveTimezone(z: string) {
    if (!isValidTimezone(z)) throw new Error('Invalid timezone')
    const { error } = await supabase.rpc('set_app_setting', { p_key: 'app_timezone', p_value: z })
    if (error) throw error
    applyTimezone(z)
  }

  return { timezone, loaded, load, saveTimezone }
})
