import { describe, it, expect } from 'vitest'
import { mergeTimeIntervals } from '@/utils/time'
import { formatDisplayDateTime, formatDisplayTime } from '@/utils/dateFormatters'

describe('mergeTimeIntervals shows the app timezone', () => {
  it('ISO UTC instants are converted to Vietnam time, not sliced', () => {
    expect(
      mergeTimeIntervals([
        { start_time: '2026-12-06T09:00:00+00:00', end_time: '2026-12-06T09:30:00+00:00' },
        { start_time: '2026-12-06T09:30:00+00:00', end_time: '2026-12-06T10:00:00+00:00' },
        { start_time: '2026-12-06T11:00:00+00:00', end_time: '2026-12-06T11:30:00+00:00' },
      ]),
    ).toBe('16:00-17:00; 18:00-18:30')
  })

  it('plain HH:mm input is untouched', () => {
    expect(
      mergeTimeIntervals([
        { start_time: '16:00', end_time: '16:30' },
        { start_time: '16:30', end_time: '17:00' },
      ]),
    ).toBe('16:00-17:00')
  })
})

describe('dateFormatters use the app timezone', () => {
  it('formats an instant as Vietnam wall-clock', () => {
    expect(formatDisplayTime('2026-12-06T09:00:00Z')).toBe('16:00')
    expect(formatDisplayDateTime('2026-12-05T23:00:00Z', 'vi')).toBe('06/12/2026 06:00')
  })

  it('date-only values stay stable', () => {
    expect(formatDisplayDateTime('2026-12-06', 'vi')).toContain('06/12/2026')
  })
})
