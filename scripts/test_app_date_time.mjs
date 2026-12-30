import assert from 'node:assert/strict'
import { loadShared } from './load_shared_ets.mjs'

let use24 = true
let locale
let options
let oldIcu = false
let noParts = false
class Formatter {
  constructor(language, opts) {
    options = opts
    const real = new Intl.DateTimeFormat(language, opts)
    this.format = real.format
    if (!noParts) {
      this.formatToParts = date => real.formatToParts(date).map(part =>
        oldIcu && part.type === 'hour' ? { type: 'hour', value: '24' } : part)
    }
  }
}
const { appTime, appDateTime } = loadShared('i18n/AppDateTime', {
  i18n: { System: { is24HourClock: () => use24 } },
  AppStrings: { effectiveLocale: () => locale },
  Intl: { DateTimeFormat: Formatter },
})
for (locale of ['zh-CN', 'en-US', 'ja-JP']) {
  for (let month = 0; month < 12; month++) {
    for (const minute of [0, 34]) {
      const date = new Date(2026, month, 24, 0, minute, 24)
      const clock = { hour: '2-digit', minute: '2-digit' }
      const full = { year: 'numeric', month: 'numeric', day: 'numeric', ...clock, second: '2-digit' }
      use24 = true
      for (const mode of ['native', 'legacy', 'noParts']) {
        oldIcu = mode === 'legacy'
        noParts = mode === 'noParts'
        assert.equal(appTime(+date), minute ? '00:34' : '00:00')
        assert.equal(options.hourCycle, 'h23')
        assert.ok(!('hour12' in options))
        assert.equal(appDateTime(+date, true), new Intl.DateTimeFormat(locale, { ...full, hourCycle: 'h23' }).format(date))
      }
      use24 = noParts = false
      assert.equal(appTime(+date), new Intl.DateTimeFormat(locale, { ...clock, hour12: true }).format(date))
      assert.equal(options.hour12, true)
      assert.equal(appDateTime(+date, true), new Intl.DateTimeFormat(locale, { ...full, hour12: true }).format(date))
    }
  }
}
console.log('App clocks passed (zh_CN, en_US, ja_JP)')
