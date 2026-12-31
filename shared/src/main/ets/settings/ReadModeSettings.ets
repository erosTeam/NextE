import { ReaderLayoutPresets, commitReaderValues } from './ReaderLayoutPresets'
import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import {
  ReadModeState,
  connectReadMode,
  normalizePageGap,
  ReadColumnMode,
  ReadMode,
  isContinuousReadMode,
  ReaderBackgroundMode,
  ReaderImageScalingQuality,
  ReaderSuperResolutionBackend,
  ReaderSuperResolutionModel,
  READER_SUPER_RESOLUTION_MAX_SOURCE_HEIGHT,
  readerSuperResolutionInputPercent,
  ReadSpreadLayout,
} from '../state/ReadModeState'
import { ReaderGallerySettings } from './ReaderGallerySettings'
import { ReaderIndicatorOption } from './ReaderIndicatorSettings'
import { StorageKeys } from '../constants/StorageKeys'
import { ReaderSuperResolutionModelRegistry } from '../services/ReaderSuperResolutionModelRegistry'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { ReaderPageCropDetector, ReaderPageCropStrength } from '../model/ReaderPageCropBounds'
import {
  ReaderTapZoneInvert,
  ReaderTapZoneLayout,
  ReaderTapZoneResolver,
} from '../utils/ReaderTapZoneResolver'

/** Persists reader direction + double-page mode and is the single writer of ReadModeState. */
export class ReadModeSettings {
  private static normalizeMode(mode: string): string {
    if (mode === ReadMode.LTR ||
      mode === ReadMode.RTL ||
      mode === ReadMode.TOP_TO_BOTTOM ||
      isContinuousReadMode(mode)) {
      return mode
    }
    return ReadMode.LTR
  }

  private static normalizeAutoPageSeconds(value: number): number {
    if (!Number.isFinite(value)) {
      return 3
    }
    if (value < 1) {
      return 1
    }
    if (value > 60) {
      return 60
    }
    return Math.round(value)
  }

  private static normalizeImageScaleType(value: number): number {
    return [1, 2, 3, 4, 5, 6].includes(value) ? value : 1
  }

  private static normalizeZoomStart(value: number): number {
    return [1, 2, 3, 4].includes(value) ? value : 1
  }

  private static normalizeDoubleTapIntervalMs(value: number): number {
    return [150, 200, 250, 300, 400, 500].includes(value) ? value : 300
  }

  private static normalizePreloadPages(value: number): number {
    if (!Number.isFinite(value)) {
      return 2
    }
    if (value < 0) {
      return 0
    }
    if (value > 10) {
      return 10
    }
    return Math.round(value)
  }

  private static normalizeSpreadLayout(mode: string): string {
    if (mode === ReadSpreadLayout.SPLIT || mode === ReadSpreadLayout.JOINED) {
      return mode
    }
    return ReadSpreadLayout.JOINED
  }

  private static normalizeBackgroundMode(mode: string): string {
    if (mode === ReaderBackgroundMode.BLACK ||
      mode === ReaderBackgroundMode.GRAY ||
      mode === ReaderBackgroundMode.WHITE ||
      mode === ReaderBackgroundMode.AUTO) {
      return mode
    }
    return ReaderBackgroundMode.BLACK
  }

  private static normalizeImageScalingQuality(quality: string): string {
    if (quality === ReaderImageScalingQuality.LOW ||
      quality === ReaderImageScalingQuality.MEDIUM ||
      quality === ReaderImageScalingQuality.HIGH) {
      return quality
    }
    return ReaderImageScalingQuality.MEDIUM
  }

  private static normalizeSuperResolutionModel(model: string): string {
    return ReaderSuperResolutionModelRegistry.find(model) !== null ? model : ReaderSuperResolutionModel.NONE
  }

  private static normalizeSuperResolutionMaxHeight(value: number): number {
    if (!Number.isFinite(value)) {
      return READER_SUPER_RESOLUTION_MAX_SOURCE_HEIGHT
    }
    return Math.max(
      200,
      Math.min(READER_SUPER_RESOLUTION_MAX_SOURCE_HEIGHT, Math.round(value / 100) * 100),
    )
  }

  // Koma PRESET_LAYOUT_KEYS maps to NextE's combined direction/mode and separate crop controls.
  // Always write every layout key, including equal global values. No template ID binds a gallery.
  static applyPreset(context: common.UIAbilityContext, scope: ReaderGallerySettings, id: string): Promise<void> {
    return ReaderLayoutPresets.ordered(async (): Promise<void> => {
      await ReadModeSettings.prepareGallery(context, scope)
      const store = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
      const items = ReaderLayoutPresets.decode(store.getAllSync() as Record<string, preferences.ValueType>)
      const item = items.find((preset): boolean => preset.id === id)
      if (!item) throw new Error('Missing preset')
      const layout = item.layout
      const values: Record<string, preferences.ValueType> = {}
      values[scope.prefix + StorageKeys.READING_DIRECTION] = layout.mode
      values[scope.prefix + StorageKeys.READING_DOUBLE_PAGE] = layout.doublePageEnabled
      values[scope.prefix + StorageKeys.READING_SPREAD_LAYOUT] = layout.spreadLayoutMode
      if (layout.imageScaleType !== undefined) values[scope.prefix + StorageKeys.READING_IMAGE_SCALE_TYPE] = layout.imageScaleType
      if (layout.zoomStart !== undefined) values[scope.prefix + StorageKeys.READING_ZOOM_START] = layout.zoomStart
      values[scope.prefix + StorageKeys.READING_PAGE_GAP_PAGED] = layout.pageGapPaged
      values[scope.prefix + StorageKeys.READING_PAGE_GAP_CONTINUOUS] = layout.pageGapContinuous
      values[scope.prefix + StorageKeys.READING_WEBTOON_WIDTH] = layout.webtoonWidth
      values[scope.prefix + StorageKeys.READING_CROP_BORDERS_PAGED] = layout.cropBordersPaged
      values[scope.prefix + StorageKeys.READING_CROP_BORDERS_CONTINUOUS] = layout.cropBordersContinuous
      values[scope.prefix + StorageKeys.READING_CROP_STRENGTH_PAGED] = layout.cropStrengthPaged
      values[scope.prefix + StorageKeys.READING_CROP_STRENGTH_CONTINUOUS] = layout.cropStrengthContinuous
      commitReaderValues(store, values)
      scope.mode.mode = layout.mode
      scope.mode.doublePageEnabled = layout.doublePageEnabled
      scope.mode.spreadLayoutMode = layout.spreadLayoutMode
      if (layout.imageScaleType !== undefined) scope.mode.imageScaleType = layout.imageScaleType
      if (layout.zoomStart !== undefined) scope.mode.zoomStart = layout.zoomStart
      scope.mode.pageGapPaged = layout.pageGapPaged
      scope.mode.pageGapContinuous = layout.pageGapContinuous
      scope.mode.webtoonWidth = layout.webtoonWidth
      scope.mode.cropBordersPaged = layout.cropBordersPaged
      scope.mode.cropBordersContinuous = layout.cropBordersContinuous
      scope.mode.cropStrengthPaged = layout.cropStrengthPaged
      scope.mode.cropStrengthContinuous = layout.cropStrengthContinuous
      scope.hasOverrides = true
    })
  }

  static prepareGallery(context: common.UIAbilityContext, scope: ReaderGallerySettings): Promise<void> {
    return scope.prepare(async (): Promise<void> => {
      await Promise.all([ReadModeSettings.restore(context, scope), scope.display.load(context)])
    })
  }

  static async restore(context: common.UIAbilityContext, scope: ReaderGallerySettings | null = null): Promise<void> {
    const state = scope?.mode ?? connectReadMode()
    if (scope === null) state.restoreResult = 'pending'
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      const read = (key: string, fallback: preferences.ValueType): preferences.ValueType =>
        scope?.read(store, key, fallback) ?? store.getSync(key, fallback)
      const mode: string = ReadModeSettings.normalizeMode(
        read(StorageKeys.READING_DIRECTION, ReadMode.LTR) as string
      )
      const rawDoublePage: Object = read(
        StorageKeys.READING_DOUBLE_PAGE,
        false,
      ) as Object
      const autoPageSeconds: number = read(
        StorageKeys.READING_AUTO_PAGE_SEC,
        3,
      ) as number
      const volumeKeyTurn: boolean = read(
        StorageKeys.READING_VOLUME_KEY,
        false,
      ) as boolean
      const preloadPages: number = read(
        StorageKeys.READING_PRELOAD_PAGES,
        2,
      ) as number
      const spreadLayoutMode: string = ReadModeSettings.normalizeSpreadLayout(
        read(StorageKeys.READING_SPREAD_LAYOUT, ReadSpreadLayout.JOINED) as string
      )
      const legacyTapZoneLayout: string = ReaderTapZoneResolver.normalizeLayout(
        read(StorageKeys.READING_TAP_ZONE_LAYOUT, ReaderTapZoneLayout.RIGHT_LEFT) as string
      )
      const legacyTapZoneInvert: string = ReaderTapZoneResolver.normalizeInvert(
        read(StorageKeys.READING_TAP_ZONE_INVERT, ReaderTapZoneInvert.NONE) as string
      )
      const tapZoneLayoutPaged: string = ReaderTapZoneResolver.normalizeLayout(
        read(StorageKeys.READING_TAP_ZONE_LAYOUT_PAGED, legacyTapZoneLayout) as string
      )
      const tapZoneLayoutContinuous: string = ReaderTapZoneResolver.normalizeLayout(
        read(StorageKeys.READING_TAP_ZONE_LAYOUT_CONTINUOUS, legacyTapZoneLayout) as string
      )
      const tapZoneInvertPaged: string = ReaderTapZoneResolver.normalizeInvert(
        read(StorageKeys.READING_TAP_ZONE_INVERT_PAGED, legacyTapZoneInvert) as string
      )
      const tapZoneInvertContinuous: string = ReaderTapZoneResolver.normalizeInvert(
        read(StorageKeys.READING_TAP_ZONE_INVERT_CONTINUOUS, legacyTapZoneInvert) as string
      )
      const backgroundMode: string = ReadModeSettings.normalizeBackgroundMode(
        read(StorageKeys.READING_BACKGROUND_MODE, ReaderBackgroundMode.BLACK) as string
      )
      const imageScalingQuality: string = ReadModeSettings.normalizeImageScalingQuality(
        read(
          StorageKeys.READING_IMAGE_SCALING_QUALITY,
          ReaderImageScalingQuality.MEDIUM,
        ) as string
      )
      const cropBordersPaged: boolean = read(
        StorageKeys.READING_CROP_BORDERS_PAGED,
        false,
      ) as boolean
      const cropBordersContinuous: boolean = read(
        StorageKeys.READING_CROP_BORDERS_CONTINUOUS,
        false,
      ) as boolean
      const cropStrengthPaged: string = ReaderPageCropDetector.normalizeStrength(
        read(
          StorageKeys.READING_CROP_STRENGTH_PAGED,
          ReaderPageCropStrength.STANDARD,
        ) as string
      )
      const cropStrengthContinuous: string = ReaderPageCropDetector.normalizeStrength(
        read(
          StorageKeys.READING_CROP_STRENGTH_CONTINUOUS,
          ReaderPageCropStrength.STANDARD,
        ) as string
      )
      const superResolutionModel: string = ReadModeSettings.normalizeSuperResolutionModel(
        read(
          StorageKeys.READING_SUPER_RESOLUTION_MODEL,
          ReaderSuperResolutionModel.NONE,
        ) as string
      )
      const storedSuperResolutionEnabled: boolean = read(
        StorageKeys.READING_SUPER_RESOLUTION_ENABLED,
        scope !== null ? connectReadMode().superResolutionEnabled :
          superResolutionModel !== ReaderSuperResolutionModel.NONE,
      ) as boolean
      const superResolutionEnabled: boolean =
        superResolutionModel !== ReaderSuperResolutionModel.NONE && storedSuperResolutionEnabled
      const superResolutionMaxHeight: number = ReadModeSettings.normalizeSuperResolutionMaxHeight(
        read(
          StorageKeys.READING_SUPER_RESOLUTION_MAX_HEIGHT,
          READER_SUPER_RESOLUTION_MAX_SOURCE_HEIGHT,
        ) as number
      )
      const showPageNumber: boolean = read(
        StorageKeys.READING_SHOW_PAGE_NUMBER,
        true,
      ) as boolean
      const showEnhancementIndicator: boolean = read(
        StorageKeys.READING_SHOW_ENHANCEMENT_INDICATOR,
        true,
      ) as boolean
      const showReaderClock: boolean = read(
        StorageKeys.READING_SHOW_READER_CLOCK,
        false,
      ) as boolean
      const showReaderBattery: boolean = read(
        StorageKeys.READING_SHOW_READER_BATTERY,
        false,
      ) as boolean
      const fullscreen: boolean = read(StorageKeys.READING_FULLSCREEN, true) as boolean
      const keepScreenOn: boolean = read(StorageKeys.READING_KEEP_SCREEN_ON, true) as boolean
      const pageTurnAnimation: boolean = read(
        StorageKeys.READING_PAGE_TURN_ANIMATION,
        true,
      ) as boolean
      state.mode = mode
      state.doublePageEnabled = ReadModeSettings.restoreDoublePageEnabled(rawDoublePage)
      if (scope === null) state.columnMode = ReadColumnMode.ODD_LEFT
      state.spreadLayoutMode = spreadLayoutMode
      state.autoPageSeconds = ReadModeSettings.normalizeAutoPageSeconds(autoPageSeconds)
      state.imageScaleType = ReadModeSettings.normalizeImageScaleType(read(StorageKeys.READING_IMAGE_SCALE_TYPE, 1) as number)
      state.zoomStart = ReadModeSettings.normalizeZoomStart(read(StorageKeys.READING_ZOOM_START, 1) as number)
      state.doubleTapZoomEnabled = read(StorageKeys.READING_DOUBLE_TAP_ZOOM_ENABLED, true) !== false
      state.doubleTapIntervalMs = ReadModeSettings.normalizeDoubleTapIntervalMs(read(StorageKeys.READING_DOUBLE_TAP_INTERVAL_MS, 300) as number)
      state.imageLongPressEnabled = read(StorageKeys.READING_IMAGE_LONG_PRESS_ENABLED, true) !== false
      state.volumeKeyReverse = read(StorageKeys.READING_VOLUME_KEY_REVERSE, false) === true
      state.smartKeyPageTurnEnabled = read(StorageKeys.READING_SMART_KEY_PAGE_TURN_ENABLED, true) !== false
      state.eyeGazePageTurnEnabled = read(StorageKeys.READING_EYE_GAZE_PAGE_TURN_ENABLED, false) === true
      state.preloadWifiOnly = read(StorageKeys.READING_PRELOAD_WIFI_ONLY, false) === true
      state.controlBlur = read(StorageKeys.READING_CONTROL_BLUR, true) !== false
      state.preloadPages = ReadModeSettings.normalizePreloadPages(preloadPages)
      state.volumeKeyTurn = volumeKeyTurn
      state.volumeKeyTurnReady = true
      state.pageGapPaged = normalizePageGap(read(StorageKeys.READING_PAGE_GAP_PAGED, 'none') as string)
      state.pageGapContinuous = normalizePageGap(read(StorageKeys.READING_PAGE_GAP_CONTINUOUS, 'none') as string)
      state.webtoonWidth = ReadModeSettings.normalizeWebtoonPercent(
        read(StorageKeys.READING_WEBTOON_WIDTH, 100) as number, 20, 10, 100)
      state.webtoonTurnDistance = ReadModeSettings.normalizeWebtoonPercent(
        read(StorageKeys.READING_WEBTOON_TURN_DISTANCE, 75) as number, 30, 5, 75)
      state.tapZoneLayoutPaged = tapZoneLayoutPaged
      state.tapZoneLayoutContinuous = tapZoneLayoutContinuous
      state.tapZoneInvertPaged = tapZoneInvertPaged
      state.tapZoneInvertContinuous = tapZoneInvertContinuous
      state.backgroundMode = backgroundMode
      state.imageScalingQuality = imageScalingQuality
      state.cropBordersPaged = cropBordersPaged
      state.cropBordersContinuous = cropBordersContinuous
      state.cropStrengthPaged = cropStrengthPaged
      state.cropStrengthContinuous = cropStrengthContinuous
      state.superResolutionEnabled = superResolutionEnabled
      state.superResolutionModel = superResolutionModel
      // Backend selection is runtime-owned. Ignoring the retired preference also migrates users who
      // previously forced CPU or Vulkan and would otherwise silently bypass an available NPU model.
      state.superResolutionBackend = ReaderSuperResolutionBackend.AUTO
      state.superResolutionMaxHeight = superResolutionMaxHeight
      state.superResolutionInputPercent = readerSuperResolutionInputPercent(
        read(StorageKeys.READING_SUPER_RESOLUTION_INPUT_PERCENT, -1) as number)
      state.showPageNumber = showPageNumber
      state.showEnhancementIndicator = showEnhancementIndicator
      state.showReaderClock = showReaderClock
      state.showReaderBattery = showReaderBattery
      state.fullscreen = fullscreen
      state.keepScreenOn = keepScreenOn
      state.pageTurnAnimation = pageTurnAnimation
      state.hadSuccessfulRestore = true
      state.restoreResult = 'applied'
      scope?.loadManualCrop(store)
      scope?.inspectOverrides(store)
    } catch (error) {
      state.restoreResult = 'failed'
      DiagnosticLogger.warn('settings', 'readmode_restore_failed', (error as Error).message)
    }
  }

  private static restoreDoublePageEnabled(value: Object): boolean {
    if (typeof value === 'boolean') {
      return value
    }
    if (typeof value === 'string') {
      return value === 'true' ||
        value === '1' ||
        value === ReadColumnMode.ODD_LEFT ||
        value === ReadColumnMode.EVEN_LEFT
    }
    return false
  }

  static async setMode(context: common.UIAbilityContext, mode: string, scope: ReaderGallerySettings | null = null): Promise<void> {
    const normalized: string = ReadModeSettings.normalizeMode(mode)
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_DIRECTION, normalized)
      scope.mode.mode = normalized
      return
    }
    connectReadMode().mode = normalized
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      // Rapid mode picks can await the same store. Only the current selection may persist.
      if (connectReadMode().mode !== normalized) return
      store.putSync(StorageKeys.READING_DIRECTION, normalized)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'readmode_save_failed', (error as Error).message)
    }
  }

  static async setDoublePageEnabled(context: common.UIAbilityContext, enabled: boolean, scope: ReaderGallerySettings | null = null): Promise<void> {
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_DOUBLE_PAGE, enabled)
      scope.mode.doublePageEnabled = enabled
      return
    }
    connectReadMode().doublePageEnabled = enabled
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_DOUBLE_PAGE, enabled)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_column_save_failed', (error as Error).message)
    }
  }

  static async setSpreadLayoutMode(context: common.UIAbilityContext, mode: string, scope: ReaderGallerySettings | null = null): Promise<void> {
    const normalized: string = ReadModeSettings.normalizeSpreadLayout(mode)
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_SPREAD_LAYOUT, normalized)
      scope.mode.spreadLayoutMode = normalized
      return
    }
    connectReadMode().spreadLayoutMode = normalized
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_SPREAD_LAYOUT, normalized)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_spread_layout_save_failed', (error as Error).message)
    }
  }

  static async setAutoPageSeconds(context: common.UIAbilityContext, seconds: number, scope: ReaderGallerySettings | null = null): Promise<void> {
    const normalized: number = ReadModeSettings.normalizeAutoPageSeconds(seconds)
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_AUTO_PAGE_SEC, normalized)
      scope.mode.autoPageSeconds = normalized
      return
    }
    connectReadMode().autoPageSeconds = normalized
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_AUTO_PAGE_SEC, normalized)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_auto_page_save_failed', (error as Error).message)
    }
  }

  static async setVolumeKeyTurn(context: common.UIAbilityContext, enabled: boolean, scope: ReaderGallerySettings | null = null): Promise<void> {
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_VOLUME_KEY, enabled)
      scope.mode.volumeKeyTurn = enabled
      scope.mode.volumeKeyTurnReady = true
      return
    }
    connectReadMode().volumeKeyTurn = enabled
    connectReadMode().volumeKeyTurnReady = true
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_VOLUME_KEY, enabled)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_volume_key_save_failed', (error as Error).message)
    }
  }

  static async setPreloadPages(context: common.UIAbilityContext, pages: number, scope: ReaderGallerySettings | null = null): Promise<void> {
    const normalized: number = ReadModeSettings.normalizePreloadPages(pages)
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_PRELOAD_PAGES, normalized)
      scope.mode.preloadPages = normalized
      return
    }
    connectReadMode().preloadPages = normalized
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_PRELOAD_PAGES, normalized)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_preload_pages_save_failed', (error as Error).message)
    }
  }

  private static async writeReaderOption(context: common.UIAbilityContext, scope: ReaderGallerySettings | null,
    key: string, value: number | boolean): Promise<ReadModeState> {
    if (scope !== null) {
      await scope.write(context, key, value)
      return scope.mode
    }
    const store = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
    store.putSync(key, value)
    store.flushSync()
    return connectReadMode()
  }

  static async setImageScaleType(context: common.UIAbilityContext, value: number,
    scope: ReaderGallerySettings | null = null): Promise<void> {
    const next = ReadModeSettings.normalizeImageScaleType(value)
    const state = await ReadModeSettings.writeReaderOption(context, scope, StorageKeys.READING_IMAGE_SCALE_TYPE, next)
    state.imageScaleType = next
  }

  static async setZoomStart(context: common.UIAbilityContext, value: number,
    scope: ReaderGallerySettings | null = null): Promise<void> {
    const next = ReadModeSettings.normalizeZoomStart(value)
    const state = await ReadModeSettings.writeReaderOption(context, scope, StorageKeys.READING_ZOOM_START, next)
    state.zoomStart = next
  }

  static async setDoubleTapZoomEnabled(context: common.UIAbilityContext, value: boolean,
    scope: ReaderGallerySettings | null = null): Promise<void> {
    const next = value
    const state = await ReadModeSettings.writeReaderOption(context, scope, StorageKeys.READING_DOUBLE_TAP_ZOOM_ENABLED, next)
    state.doubleTapZoomEnabled = next
  }

  static async setDoubleTapIntervalMs(context: common.UIAbilityContext, value: number,
    scope: ReaderGallerySettings | null = null): Promise<void> {
    const next = ReadModeSettings.normalizeDoubleTapIntervalMs(value)
    const state = await ReadModeSettings.writeReaderOption(context, scope, StorageKeys.READING_DOUBLE_TAP_INTERVAL_MS, next)
    state.doubleTapIntervalMs = next
  }

  static async setImageLongPressEnabled(context: common.UIAbilityContext, value: boolean,
    scope: ReaderGallerySettings | null = null): Promise<void> {
    const state = await ReadModeSettings.writeReaderOption(context, scope, StorageKeys.READING_IMAGE_LONG_PRESS_ENABLED, value)
    state.imageLongPressEnabled = value
  }

  static async setVolumeKeyReverse(context: common.UIAbilityContext, value: boolean,
    scope: ReaderGallerySettings | null = null): Promise<void> {
    const next = value
    const state = await ReadModeSettings.writeReaderOption(context, scope, StorageKeys.READING_VOLUME_KEY_REVERSE, next)
    state.volumeKeyReverse = next
  }

  static async setSmartKeyPageTurnEnabled(context: common.UIAbilityContext, value: boolean,
    scope: ReaderGallerySettings | null = null): Promise<void> {
    const next = value
    const state = await ReadModeSettings.writeReaderOption(context, scope, StorageKeys.READING_SMART_KEY_PAGE_TURN_ENABLED, next)
    state.smartKeyPageTurnEnabled = next
  }

  static async setEyeGazePageTurnEnabled(context: common.UIAbilityContext, value: boolean,
    scope: ReaderGallerySettings | null = null): Promise<void> {
    const next = value
    const state = await ReadModeSettings.writeReaderOption(context, scope, StorageKeys.READING_EYE_GAZE_PAGE_TURN_ENABLED, next)
    state.eyeGazePageTurnEnabled = next
  }

  static async setPreloadWifiOnly(context: common.UIAbilityContext, value: boolean,
    scope: ReaderGallerySettings | null = null): Promise<void> {
    const next = value
    const state = await ReadModeSettings.writeReaderOption(context, scope, StorageKeys.READING_PRELOAD_WIFI_ONLY, next)
    state.preloadWifiOnly = next
  }

  static async setControlBlur(context: common.UIAbilityContext, value: boolean,
    scope: ReaderGallerySettings | null = null): Promise<void> {
    const next = value
    const state = await ReadModeSettings.writeReaderOption(context, scope, StorageKeys.READING_CONTROL_BLUR, next)
    state.controlBlur = next
  }

  static async setPageGap(context: common.UIAbilityContext, continuous: boolean, value: string,
    scope: ReaderGallerySettings | null = null): Promise<void> {
    const normalized = normalizePageGap(value)
    const key = continuous ? StorageKeys.READING_PAGE_GAP_CONTINUOUS : StorageKeys.READING_PAGE_GAP_PAGED
    if (scope !== null) {
      await scope.write(context, key, normalized)
    } else {
      const store = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
      store.putSync(key, normalized)
      store.flushSync()
    }
    const state = scope?.mode ?? connectReadMode()
    if (continuous) state.pageGapContinuous = normalized
    else state.pageGapPaged = normalized
  }

  private static normalizeWebtoonPercent(value: number, min: number, step: number, fallback: number): number {
    return Number.isFinite(value) ? Math.min(100, Math.max(min, Math.round(value / step) * step)) : fallback
  }

  static async setWebtoonPercent(context: common.UIAbilityContext, width: boolean, value: number,
    scope: ReaderGallerySettings | null = null): Promise<void> {
    const normalized = width ? ReadModeSettings.normalizeWebtoonPercent(value, 20, 10, 100) :
      ReadModeSettings.normalizeWebtoonPercent(value, 30, 5, 75)
    const key = width ? StorageKeys.READING_WEBTOON_WIDTH : StorageKeys.READING_WEBTOON_TURN_DISTANCE
    if (scope !== null) {
      await scope.write(context, key, normalized)
    } else {
      const store = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
      store.putSync(key, normalized)
      store.flushSync()
    }
    const state = scope?.mode ?? connectReadMode()
    if (width) state.webtoonWidth = normalized
    else state.webtoonTurnDistance = normalized
  }

  static async setTapZoneLayoutPaged(context: common.UIAbilityContext, layout: string, scope: ReaderGallerySettings | null = null): Promise<void> {
    const normalized: string = ReaderTapZoneResolver.normalizeLayout(layout)
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_TAP_ZONE_LAYOUT_PAGED, normalized)
      scope.mode.tapZoneLayoutPaged = normalized
      return
    }
    connectReadMode().tapZoneLayoutPaged = normalized
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_TAP_ZONE_LAYOUT_PAGED, normalized)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_tap_zone_layout_paged_save_failed', (error as Error).message)
    }
  }

  static async setTapZoneLayoutContinuous(context: common.UIAbilityContext, layout: string, scope: ReaderGallerySettings | null = null): Promise<void> {
    const normalized: string = ReaderTapZoneResolver.normalizeLayout(layout)
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_TAP_ZONE_LAYOUT_CONTINUOUS, normalized)
      scope.mode.tapZoneLayoutContinuous = normalized
      return
    }
    connectReadMode().tapZoneLayoutContinuous = normalized
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_TAP_ZONE_LAYOUT_CONTINUOUS, normalized)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_tap_zone_layout_continuous_save_failed', (error as Error).message)
    }
  }

  static async setTapZoneInvertPaged(context: common.UIAbilityContext, invert: string, scope: ReaderGallerySettings | null = null): Promise<void> {
    const normalized: string = ReaderTapZoneResolver.normalizeInvert(invert)
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_TAP_ZONE_INVERT_PAGED, normalized)
      scope.mode.tapZoneInvertPaged = normalized
      return
    }
    connectReadMode().tapZoneInvertPaged = normalized
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_TAP_ZONE_INVERT_PAGED, normalized)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_tap_zone_invert_paged_save_failed', (error as Error).message)
    }
  }

  static async setTapZoneInvertContinuous(context: common.UIAbilityContext, invert: string, scope: ReaderGallerySettings | null = null): Promise<void> {
    const normalized: string = ReaderTapZoneResolver.normalizeInvert(invert)
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_TAP_ZONE_INVERT_CONTINUOUS, normalized)
      scope.mode.tapZoneInvertContinuous = normalized
      return
    }
    connectReadMode().tapZoneInvertContinuous = normalized
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_TAP_ZONE_INVERT_CONTINUOUS, normalized)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_tap_zone_invert_continuous_save_failed', (error as Error).message)
    }
  }

  static async setBackgroundMode(context: common.UIAbilityContext, mode: string, scope: ReaderGallerySettings | null = null): Promise<void> {
    const normalized: string = ReadModeSettings.normalizeBackgroundMode(mode)
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_BACKGROUND_MODE, normalized)
      scope.mode.backgroundMode = normalized
      return
    }
    connectReadMode().backgroundMode = normalized
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_BACKGROUND_MODE, normalized)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_background_mode_save_failed', (error as Error).message)
    }
  }

  static async setImageScalingQuality(
    context: common.UIAbilityContext,
    quality: string,
    scope: ReaderGallerySettings | null = null,
  ): Promise<void> {
    const normalized: string = ReadModeSettings.normalizeImageScalingQuality(quality)
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_IMAGE_SCALING_QUALITY, normalized)
      scope.mode.imageScalingQuality = normalized
      return
    }
    connectReadMode().imageScalingQuality = normalized
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_IMAGE_SCALING_QUALITY, normalized)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_image_scaling_quality_save_failed', (error as Error).message)
    }
  }

  static async setCropBordersPaged(context: common.UIAbilityContext, enabled: boolean, scope: ReaderGallerySettings | null = null): Promise<void> {
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_CROP_BORDERS_PAGED, enabled)
      scope.mode.cropBordersPaged = enabled
      return
    }
    connectReadMode().cropBordersPaged = enabled
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_CROP_BORDERS_PAGED, enabled)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_crop_borders_paged_save_failed', (error as Error).message)
    }
  }

  static async setCropBordersContinuous(context: common.UIAbilityContext, enabled: boolean, scope: ReaderGallerySettings | null = null): Promise<void> {
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_CROP_BORDERS_CONTINUOUS, enabled)
      scope.mode.cropBordersContinuous = enabled
      return
    }
    connectReadMode().cropBordersContinuous = enabled
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_CROP_BORDERS_CONTINUOUS, enabled)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_crop_borders_continuous_save_failed', (error as Error).message)
    }
  }

  static async setCropStrengthPaged(context: common.UIAbilityContext, strength: string, scope: ReaderGallerySettings | null = null): Promise<void> {
    const normalized: string = ReaderPageCropDetector.normalizeStrength(strength)
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_CROP_STRENGTH_PAGED, normalized)
      scope.mode.cropStrengthPaged = normalized
      return
    }
    connectReadMode().cropStrengthPaged = normalized
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_CROP_STRENGTH_PAGED, normalized)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_crop_strength_paged_save_failed', (error as Error).message)
    }
  }

  static async setCropStrengthContinuous(context: common.UIAbilityContext, strength: string, scope: ReaderGallerySettings | null = null): Promise<void> {
    const normalized: string = ReaderPageCropDetector.normalizeStrength(strength)
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_CROP_STRENGTH_CONTINUOUS, normalized)
      scope.mode.cropStrengthContinuous = normalized
      return
    }
    connectReadMode().cropStrengthContinuous = normalized
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_CROP_STRENGTH_CONTINUOUS, normalized)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_crop_strength_continuous_save_failed', (error as Error).message)
    }
  }

  static async setSuperResolutionModel(
    context: common.UIAbilityContext,
    model: string,
    scope: ReaderGallerySettings | null = null,
  ): Promise<void> {
    const normalized: string = ReadModeSettings.normalizeSuperResolutionModel(model)
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_SUPER_RESOLUTION_MODEL, normalized)
      scope.mode.superResolutionModel = normalized
      return
    }
    connectReadMode().superResolutionModel = normalized
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_SUPER_RESOLUTION_MODEL, normalized)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_super_resolution_model_save_failed', (error as Error).message)
    }
  }

  static async setSuperResolutionEnabled(
    context: common.UIAbilityContext,
    enabled: boolean,
    scope: ReaderGallerySettings | null = null,
  ): Promise<void> {
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_SUPER_RESOLUTION_ENABLED, enabled)
      scope.mode.superResolutionEnabled = enabled
      return
    }
    connectReadMode().superResolutionEnabled = enabled
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_SUPER_RESOLUTION_ENABLED, enabled)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_super_resolution_enabled_save_failed', (error as Error).message)
    }
  }

  static async setSuperResolutionMaxHeight(
    context: common.UIAbilityContext,
    maxHeight: number,
    scope: ReaderGallerySettings | null = null,
  ): Promise<void> {
    const normalized: number = ReadModeSettings.normalizeSuperResolutionMaxHeight(maxHeight)
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_SUPER_RESOLUTION_MAX_HEIGHT, normalized)
      scope.mode.superResolutionMaxHeight = normalized
      return
    }
    connectReadMode().superResolutionMaxHeight = normalized
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_SUPER_RESOLUTION_MAX_HEIGHT, normalized)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_super_resolution_max_height_save_failed', (error as Error).message)
    }
  }

  static async setSuperResolutionInputPercent(context: common.UIAbilityContext, percent: number,
    scope: ReaderGallerySettings | null = null): Promise<void> {
    const normalized = readerSuperResolutionInputPercent(percent)
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_SUPER_RESOLUTION_INPUT_PERCENT, normalized)
      scope.mode.superResolutionInputPercent = normalized
      return
    }
    const store = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
    store.putSync(StorageKeys.READING_SUPER_RESOLUTION_INPUT_PERCENT, normalized)
    store.flushSync()
    connectReadMode().superResolutionInputPercent = normalized
  }

  /**
   * Persists one reading indicator. Koma routes every indicator row through a single option-driven
   * save; NextE keeps that shape with the option's own storage key because its store persists by key.
   */
  static async setIndicator(context: common.UIAbilityContext, option: ReaderIndicatorOption, enabled: boolean,
    scope: ReaderGallerySettings | null = null): Promise<void> {
    if (scope !== null) {
      await scope.write(context, option.storageKey, enabled)
      option.write(scope.mode, enabled)
      return
    }
    option.write(connectReadMode(), enabled)
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(option.storageKey, enabled)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_indicator_save_failed', (error as Error).message)
    }
  }

  static async setFullscreen(context: common.UIAbilityContext, enabled: boolean, scope: ReaderGallerySettings | null = null): Promise<void> {
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_FULLSCREEN, enabled)
      scope.mode.fullscreen = enabled
      return
    }
    connectReadMode().fullscreen = enabled
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_FULLSCREEN, enabled)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_fullscreen_save_failed', (error as Error).message)
    }
  }

  static async setKeepScreenOn(context: common.UIAbilityContext, enabled: boolean, scope: ReaderGallerySettings | null = null): Promise<void> {
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_KEEP_SCREEN_ON, enabled)
      scope.mode.keepScreenOn = enabled
      return
    }
    connectReadMode().keepScreenOn = enabled
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_KEEP_SCREEN_ON, enabled)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_keep_screen_on_save_failed', (error as Error).message)
    }
  }

  static async setPageTurnAnimation(context: common.UIAbilityContext, enabled: boolean, scope: ReaderGallerySettings | null = null): Promise<void> {
    if (scope !== null) {
      await scope.write(context, StorageKeys.READING_PAGE_TURN_ANIMATION, enabled)
      scope.mode.pageTurnAnimation = enabled
      return
    }
    connectReadMode().pageTurnAnimation = enabled
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READING_PAGE_TURN_ANIMATION, enabled)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'read_page_turn_animation_save_failed', (error as Error).message)
    }
  }
}
