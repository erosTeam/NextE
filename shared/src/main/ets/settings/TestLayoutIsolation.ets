import type { GalleryList } from '../model/GalleryList'

/**
 * Koma-style test isolation for gallery column-width / list-layout persistence.
 *
 * While an ohosTest trial runs in the same process as the product EntryAbility it launches, the
 * product's ListModeSettings write path (column widths, list mode, fixed-height rows) is redirected
 * to this process-local overlay instead of the real preferences file. The product EntryAbility, the
 * real restore read (it loads the true persisted values as its base), the in-memory state updates,
 * the pinch gesture and anchor correction code all stay untouched. Normal app launches never call
 * enable(): isEnabled() stays false, no key is stored in the overlay, and ListModeSettings keeps its
 * original preferences read/write path unchanged. The overlay lives only in this process; nothing is
 * written to disk and no reset/restore of real product preferences is ever performed.
 */
export class TestLayoutIsolation {
  private static enabled: boolean = false
  private static values: Map<string, number | boolean | string> = new Map()

  // Only the dedicated ohosTest process installs a catalog, before EntryAbility.
  // Never turn writes back on in finally: queued callbacks can outlive a failed
  // test. A fresh process is the only exit, including after a fixture error.
  private static catalog?: (category: string, order: string) => GalleryList

  static enableCatalog(read: (category: string, order: string) => GalleryList): void {
    if (TestLayoutIsolation.enabled) throw new Error('fresh test process required')
    TestLayoutIsolation.catalog = read
    TestLayoutIsolation.enable()
  }

  static catalogEnabled(): boolean {
    return TestLayoutIsolation.catalog !== undefined
  }

  static readCatalog(category: string, order: string): GalleryList {
    const read = TestLayoutIsolation.catalog
    if (!read) throw new Error('missing test catalog')
    return read(category, order)
  }

  /** Called only from ohosTest code before it starts the product EntryAbility. Idempotent. */
  static enable(_tag: string = ''): void {
    if (!TestLayoutIsolation.enabled) {
      TestLayoutIsolation.enabled = true
    }
  }

  static isEnabled(): boolean {
    return TestLayoutIsolation.enabled
  }

  static putNumber(key: string, value: number): void {
    if (!TestLayoutIsolation.enabled) return
    TestLayoutIsolation.values.set(key, value)
  }

  static putBoolean(key: string, value: boolean): void {
    if (!TestLayoutIsolation.enabled) return
    TestLayoutIsolation.values.set(key, value)
  }

  static putString(key: string, value: string): void {
    if (!TestLayoutIsolation.enabled) return
    TestLayoutIsolation.values.set(key, value)
  }

  /** Overlay value for a key, or undefined when this process never wrote it (read the real store). */
  static getNumber(key: string): number | undefined {
    if (!TestLayoutIsolation.enabled) return undefined
    const v: number | boolean | string | undefined = TestLayoutIsolation.values.get(key)
    return typeof v === 'number' ? v : undefined
  }

  static getBoolean(key: string): boolean | undefined {
    if (!TestLayoutIsolation.enabled) return undefined
    const v: number | boolean | string | undefined = TestLayoutIsolation.values.get(key)
    return typeof v === 'boolean' ? v : undefined
  }

  static getString(key: string): string | undefined {
    if (!TestLayoutIsolation.enabled) return undefined
    const v: number | boolean | string | undefined = TestLayoutIsolation.values.get(key)
    return typeof v === 'string' ? v : undefined
  }

  /** Read-only snapshot of the process-local overlay (none when isolation is off / nothing written). */
  static snapshot(): string {
    if (!TestLayoutIsolation.enabled || TestLayoutIsolation.values.size === 0) return 'none'
    const parts: string[] = []
    TestLayoutIsolation.values.forEach((value: number | boolean | string, key: string): void => {
      parts.push(`${(key.split('.').pop() ?? key)}=${value}`)
    })
    parts.sort()
    return parts.join(',')
  }
}
