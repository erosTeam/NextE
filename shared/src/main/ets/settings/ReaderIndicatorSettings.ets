import { StorageKeys } from '../constants/StorageKeys'

/** Reading indicator values shared by the global state and per-work overrides. */
export interface ReaderIndicatorValues {
  showPageNumber: boolean
  showEnhancementIndicator: boolean
  showReaderClock: boolean
  showReaderBattery: boolean
}

/**
 * Shared row order and wording for the reading indicator settings. `rowKey` identifies the
 * favorite and settings row; `storageKey` is the persisted preferences key. Koma's model keeps
 * only the row identity because its store persists whole preference objects; NextE persists by
 * key, so each option carries its own storage key.
 */
export interface ReaderIndicatorOption {
  read: (values: ReaderIndicatorValues) => boolean
  write: (values: ReaderIndicatorValues, enabled: boolean) => void
  rowKey: string
  storageKey: string
  titleKey: string
  detailKey: string
}

export const READER_INDICATOR_OPTIONS: ReaderIndicatorOption[] = [
  // Koma also carries a page-number detail subtitle (显示当前页码), but it merely restates the
  // title. The user's 2026-12-10 instruction was to drop unnecessary subtitles; this row is our
  // judgment of the redundant one. Clock/battery keep their detail because it documents the
  // immersive-only visibility condition.
  { read: (values: ReaderIndicatorValues): boolean => values.showPageNumber,
    write: (values: ReaderIndicatorValues, enabled: boolean): void => { values.showPageNumber = enabled },
    rowKey: 'settings_reader_show_page_number', storageKey: StorageKeys.READING_SHOW_PAGE_NUMBER,
    titleKey: 'settings_reader_show_page_number', detailKey: '' },
  { read: (values: ReaderIndicatorValues): boolean => values.showEnhancementIndicator,
    write: (values: ReaderIndicatorValues, enabled: boolean): void => { values.showEnhancementIndicator = enabled },
    rowKey: 'settings_reader_show_enhancement_indicator',
    storageKey: StorageKeys.READING_SHOW_ENHANCEMENT_INDICATOR,
    titleKey: 'settings_reader_show_enhancement_indicator', detailKey: '' },
  { read: (values: ReaderIndicatorValues): boolean => values.showReaderClock,
    write: (values: ReaderIndicatorValues, enabled: boolean): void => { values.showReaderClock = enabled },
    rowKey: 'settings_reader_show_clock', storageKey: StorageKeys.READING_SHOW_READER_CLOCK,
    titleKey: 'settings_reader_show_clock', detailKey: 'settings_reader_indicator_immersive_detail' },
  { read: (values: ReaderIndicatorValues): boolean => values.showReaderBattery,
    write: (values: ReaderIndicatorValues, enabled: boolean): void => { values.showReaderBattery = enabled },
    rowKey: 'settings_reader_show_battery', storageKey: StorageKeys.READING_SHOW_READER_BATTERY,
    titleKey: 'settings_reader_show_battery', detailKey: 'settings_reader_indicator_immersive_detail' },
]