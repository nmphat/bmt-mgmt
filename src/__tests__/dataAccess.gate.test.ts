import { describe, it, expect } from 'vitest'
import functionsSql from '../../docs/sql-export/06_functions.sql?raw'

// Data-access gate. The app reads and writes through RPCs only, so table/view access from the client stays at zero and a
// later phase can revoke direct table privileges without breaking anything.
const sources = import.meta.glob(['/src/**/*.ts', '/src/**/*.vue'], {
  query: '?raw',
  import: 'default',
  eager: true,
}) as Record<string, string>

const appFiles = Object.entries(sources).filter(
  ([path]) => !path.includes('/__tests__/') && !path.endsWith('.test.ts'),
)

describe('data access gate', () => {
  it('scans the app sources (guards against an empty glob)', () => {
    expect(appFiles.length).toBeGreaterThan(50)
  })

  it('no direct table/view access: supabase.from(...) is not used outside tests', () => {
    const offenders = appFiles
      .filter(
        ([, src]) =>
          /\bsupabase\s*\.\s*from\s*\(/.test(src) || /\)\s*\.\s*from\s*\(\s*['"`]/.test(src),
      )
      .map(([path]) => path)
    expect(offenders).toEqual([])
  })

  it('no direct storage access', () => {
    const offenders = appFiles
      .filter(([, src]) => /supabase\s*\.\s*storage\b/.test(src))
      .map(([p]) => p)
    expect(offenders).toEqual([])
  })

  it('every RPC the app calls is defined in docs/sql-export/06_functions.sql', () => {
    const defined = new Set(
      [
        ...functionsSql.matchAll(
          /CREATE (?:OR REPLACE )?FUNCTION\s+(?:public\.)?"?([a-z_0-9]+)"?\s*\(/gi,
        ),
      ].map((m) => m[1]!.toLowerCase()),
    )
    const called = new Set<string>()
    for (const [, src] of appFiles) {
      for (const m of src.matchAll(/\.rpc\(\s*['"`]([a-z_0-9]+)['"`]/g)) called.add(m[1]!)
    }
    const missing = [...called].filter((name) => !defined.has(name)).sort()
    expect(missing).toEqual([])
  })
})
