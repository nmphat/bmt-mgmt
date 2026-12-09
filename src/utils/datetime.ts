import { format, type FormatOptions } from 'date-fns'
import { DEFAULT_TIMEZONE } from '@/config/timezone'

// Single source of truth for time in the UI. Everything is shown and entered in ONE zone (the app timezone), never
// the browser's. Instants stay ISO/UTC everywhere else; only these helpers translate to wall-clock.

let zone = DEFAULT_TIMEZONE
const dtfCache = new Map<string, Intl.DateTimeFormat>()

export function isValidTimezone(z: string): boolean {
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: z })
    return true
  } catch {
    return false
  }
}

export function getAppTimezone(): string {
  return zone
}

/** Ignores unknown zones so a bad stored value can never blank the UI. */
export function setAppTimezone(z: string | null | undefined): void {
  if (z && isValidTimezone(z)) zone = z
}

function dtf(z: string): Intl.DateTimeFormat {
  let f = dtfCache.get(z)
  if (!f) {
    f = new Intl.DateTimeFormat('en-CA', {
      timeZone: z,
      hourCycle: 'h23',
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
      second: '2-digit',
    })
    dtfCache.set(z, f)
  }
  return f
}

interface Parts {
  y: number
  m: number
  d: number
  h: number
  mi: number
  s: number
}

function partsOf(ms: number, z: string): Parts {
  const out: Record<string, number> = {}
  for (const p of dtf(z).formatToParts(new Date(ms))) {
    if (p.type !== 'literal') out[p.type] = Number(p.value)
  }
  return { y: out.year!, m: out.month!, d: out.day!, h: out.hour!, mi: out.minute!, s: out.second! }
}

function toMs(input: string | Date | null | undefined): number | null {
  if (!input) return null
  const ms = input instanceof Date ? input.getTime() : new Date(input).getTime()
  return Number.isNaN(ms) ? null : ms
}

/**
 * A Date whose LOCAL fields equal the wall-clock in the app timezone, so date-fns `format` prints that wall-clock.
 * Display only: never compare it to real instants.
 */
export function toZoned(input: string | Date | null | undefined): Date | null {
  const ms = toMs(input)
  if (ms === null) return null
  const p = partsOf(ms, zone)
  return new Date(p.y, p.m - 1, p.d, p.h, p.mi, p.s)
}

export function formatTz(
  input: string | Date | null | undefined,
  pattern: string,
  options?: FormatOptions,
): string {
  const zoned = toZoned(input)
  return zoned ? format(zoned, pattern, options) : ''
}

export const hmTz = (input: string | Date | null | undefined) => formatTz(input, 'HH:mm')
export const ymdTz = (input: string | Date | null | undefined) => formatTz(input, 'yyyy-MM-dd')

function offsetMs(utcMs: number, z: string): number {
  const p = partsOf(utcMs, z)
  return Date.UTC(p.y, p.m - 1, p.d, p.h, p.mi, p.s) - Math.floor(utcMs / 1000) * 1000
}

/** "2026-12-06" + "16:00" typed in the app timezone -> the matching UTC ISO instant. */
export function zonedTimeToIso(ymd: string, hm: string): string {
  const [y, m, d] = ymd.split('-').map(Number)
  const [h, mi] = hm.split(':').map(Number)
  const wall = Date.UTC(y!, m! - 1, d!, h!, mi!, 0)
  let utc = wall - offsetMs(wall, zone)
  utc = wall - offsetMs(utc, zone) // second pass settles instants near a DST change
  return new Date(utc).toISOString()
}

export function todayYmd(now: Date = new Date()): string {
  return ymdTz(now)
}

export function addDaysYmd(ymd: string, days: number): string {
  const [y, m, d] = ymd.split('-').map(Number)
  const dt = new Date(Date.UTC(y!, m! - 1, d! + days))
  return dt.toISOString().slice(0, 10)
}

/** Nearest Sunday that is not in the future, in the app timezone (today counts when today is Sunday). */
export function lastSundayYmd(now: Date = new Date()): string {
  const today = todayYmd(now)
  const [y, m, d] = today.split('-').map(Number)
  const weekday = new Date(Date.UTC(y!, m! - 1, d!)).getUTCDay() // 0 = Sunday
  return addDaysYmd(today, -weekday)
}
