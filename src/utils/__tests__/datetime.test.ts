import { describe, it, expect, beforeEach } from 'vitest'
import {
  setAppTimezone,
  getAppTimezone,
  formatTz,
  hmTz,
  ymdTz,
  zonedTimeToIso,
  todayYmd,
  lastSundayYmd,
  addDaysYmd,
  isValidTimezone,
} from '@/utils/datetime'

beforeEach(() => setAppTimezone('Asia/Ho_Chi_Minh'))

describe('display is pinned to the app timezone, not the browser', () => {
  it('11:00 UTC is 18:00 in Vietnam', () => {
    expect(hmTz('2026-12-06T11:00:00+00:00')).toBe('18:00')
    expect(hmTz('2026-12-06T11:00:00Z')).toBe('18:00')
  })

  it('a session at 06:00 VN keeps its own calendar date (UTC date is the day before)', () => {
    expect(ymdTz('2026-12-05T23:00:00Z')).toBe('2026-12-06')
    expect(formatTz('2026-12-05T23:00:00Z', 'dd/MM/yyyy HH:mm')).toBe('06/12/2026 06:00')
  })

  it('switching the app timezone changes every output', () => {
    setAppTimezone('UTC')
    expect(hmTz('2026-12-06T11:00:00Z')).toBe('11:00')
    expect(getAppTimezone()).toBe('UTC')
  })

  it('an invalid timezone is ignored and the previous one is kept', () => {
    setAppTimezone('Not/AZone')
    expect(getAppTimezone()).toBe('Asia/Ho_Chi_Minh')
    expect(isValidTimezone('Not/AZone')).toBe(false)
    expect(isValidTimezone('Asia/Tokyo')).toBe(true)
  })

  it('invalid input gives an empty string, not "Invalid Date"', () => {
    expect(hmTz('')).toBe('')
    expect(hmTz(null)).toBe('')
    expect(hmTz('garbage')).toBe('')
  })
})

describe('wall-clock input to an instant', () => {
  it('16:00 on 2026-12-06 in Vietnam is 09:00Z', () => {
    expect(zonedTimeToIso('2026-12-06', '16:00')).toBe('2026-12-06T09:00:00.000Z')
  })

  it('round-trips with the display helpers', () => {
    const iso = zonedTimeToIso('2026-12-06', '18:30')
    expect(ymdTz(iso)).toBe('2026-12-06')
    expect(hmTz(iso)).toBe('18:30')
  })

  it('late evening crosses the UTC date correctly', () => {
    expect(zonedTimeToIso('2026-12-06', '02:00')).toBe('2026-12-05T19:00:00.000Z')
  })

  it('works for a timezone with DST', () => {
    setAppTimezone('America/New_York')
    expect(zonedTimeToIso('2026-07-01', '12:00')).toBe('2026-07-01T16:00:00.000Z')
    expect(zonedTimeToIso('2026-12-01', '12:00')).toBe('2026-12-01T17:00:00.000Z')
  })
})

describe('calendar helpers use the app timezone clock', () => {
  it('todayYmd follows the zone, not the machine (23:30Z is already tomorrow in VN)', () => {
    expect(todayYmd(new Date('2026-12-09T23:30:00Z'))).toBe('2026-12-10')
  })

  it('lastSunday: midweek goes back to the previous Sunday', () => {
    // Wed 2026-12-09 in VN
    expect(lastSundayYmd(new Date('2026-12-09T05:00:00Z'))).toBe('2026-12-06')
  })

  it('lastSunday: on a Sunday it is today (nearest Sunday that is not in the future)', () => {
    expect(lastSundayYmd(new Date('2026-12-06T05:00:00Z'))).toBe('2026-12-06')
  })

  it('lastSunday: Saturday night UTC that is already Sunday in VN is that Sunday', () => {
    expect(lastSundayYmd(new Date('2026-12-05T18:00:00Z'))).toBe('2026-12-06')
  })

  it('addDaysYmd crosses month and year', () => {
    expect(addDaysYmd('2026-12-31', 1)).toBe('2027-01-01')
    expect(addDaysYmd('2026-03-01', -1)).toBe('2026-02-28')
  })
})
