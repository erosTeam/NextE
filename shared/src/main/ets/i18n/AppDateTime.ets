import { i18n } from '@kit.LocalizationKit'
import { AppStrings } from './AppStrings'

// Keep the locale's date order and day period. hour12 overrides hourCycle,
// so only request h23 on a 24-hour clock and leave h11/h12 to the locale.
function formatTime(at: number, locale: string, options: Intl.DateTimeFormatOptions): string {
  const use24 = i18n.System.is24HourClock()
  if (use24) {
    options.hourCycle = 'h23'
  } else {
    options.hour12 = true
  }
  const formatter = new Intl.DateTimeFormat(locale || undefined, options)
  const date = new Date(at)
  if (use24 && typeof formatter.formatToParts === 'function') {
    // Older ICU may still emit 24 at midnight. The day can also be 24.
    let text = ''
    for (const part of formatter.formatToParts(date)) {
      text += part.type === 'hour' && part.value === '24' ? '00' : part.value
    }
    return text
  }
  return formatter.format(date)
}

export function appDateTime(at: number, seconds: boolean = false,
  locale: string = AppStrings.effectiveLocale()): string {
  const options: Intl.DateTimeFormatOptions = {
    year: 'numeric', month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit',
  }
  if (seconds) options.second = '2-digit'
  return formatTime(at, locale, options)
}

export function appTime(at: number, locale: string = AppStrings.effectiveLocale()): string {
  return formatTime(at, locale, { hour: '2-digit', minute: '2-digit' })
}
