import { createClient } from '@supabase/supabase-js'

const supabaseUrl = import.meta.env.VITE_SUPABASE_URL
const supabaseAnonKey = import.meta.env.VITE_SUPABASE_ANON_KEY

if (!supabaseUrl || !supabaseAnonKey) {
  console.warn('Supabase URL or Anon Key is missing. Check your .env file.')
}

// Default auth settings on purpose. An earlier workaround bypassed navigator.locks and removed auth-js's
// visibilitychange handler to cure "no API calls after the tab sat in the background". The real cause was an
// async onAuthStateChange callback that awaited a supabase call (see stores/auth.ts), which deadlocks on auth-js's
// lock. Bypassing the lock did not help (the hang reproduces with it) and lets two tabs refresh the same
// refresh token at once.
export const supabase = createClient(supabaseUrl || '', supabaseAnonKey || '')
