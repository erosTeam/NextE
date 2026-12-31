import { AppStorageV2 } from '@kit.ArkUI'
import { ReaderTapZoneInvert, ReaderTapZoneLayout } from '../utils/ReaderTapZoneResolver'
import { ReaderPageCropStrength } from '../model/ReaderPageCropBounds'
import { ReaderIndicatorValues } from '../settings/ReaderIndicatorSettings'

/** Reader page-turn direction / layout (eros_fe ViewMode). */
export enum ReadMode {
  LTR = 'ltr', // horizontal, page 1 on the left (default)
  RTL = 'rtl', // horizontal, page 1 on the right (manga)
  TOP_TO_BOTTOM = 'topToBottom', // vertical page-by-page
  VERTICAL = 'vertical', // top-to-bottom continuous scroll (webtoon)
  HORIZONTAL_CONTINUOUS_LTR = 'horizontalContinuousLtr',
  HORIZONTAL_CONTINUOUS_RTL = 'horizontalContinuousRtl',
}

export function isHorizontalContinuousReadMode(mode: string): boolean {
  return mode === ReadMode.HORIZONTAL_CONTINUOUS_LTR || mode === ReadMode.HORIZONTAL_CONTINUOUS_RTL
}

export function isContinuousReadMode(mode: string): boolean {
  return mode === ReadMode.VERTICAL || isHorizontalContinuousReadMode(mode)
}

export enum ReadColumnMode {
  SINGLE = 'single',
  ODD_LEFT = 'oddLeft',
  EVEN_LEFT = 'evenLeft',
}

export enum ReadSpreadLayout {
  JOINED = 'joined',
  SPLIT = 'split',
}

export type ReaderPageGap = 'none' | 'compact' | 'normal' | 'wide'

// Both preferences keep NextE's seamless layout when upgrading or reading an older backup.
export function normalizePageGap(value: string): ReaderPageGap {
  if (value === 'compact' || value === 'normal' || value === 'wide') return value
  return 'none'
}

export function pagedPageGapVp(gap: ReaderPageGap): number {
  return gap === 'compact' ? 2 : gap === 'normal' ? 8 : gap === 'wide' ? 18 : 0
}

export function continuousPageGapVp(gap: ReaderPageGap): number {
  return gap === 'compact' ? 4 : gap === 'normal' ? 10 : gap === 'wide' ? 18 : 0
}

export enum ReaderBackgroundMode {
  BLACK = 'black',
  GRAY = 'gray',
  WHITE = 'white',
  AUTO = 'auto',
}

export enum ReaderImageScalingQuality {
  LOW = 'low',
  MEDIUM = 'medium',
  HIGH = 'high',
}

/**
 * Reader super-resolution backend. Only backends that can execute in the current build belong here;
 * downloadable ncnn models are added after their native runtime and model package are validated.
 */
export enum ReaderSuperResolutionModel {
  NONE = 'none',
  SYSTEM_CORE_VISION = 'systemCoreVision',
  QUICKSRNET_MEDIUM_2X = 'quickSrNetMedium2x',
  WAIFU2X_FAST_NOISE2 = 'waifu2x-fast-upconv7-noise2',
  WAIFU2X_CUNET_NOISE2 = 'waifu2x-cunet-noise2',
  REAL_CUGAN_SE = 'realcugan-se-no-denoise',
  REAL_CUGAN_PRO = 'realcugan-pro-no-denoise',
  REAL_CUGAN_NOSE = 'realcugan-nose-no-denoise',
  MANGAJANAI_8 = 'mangajanai-8-176x240',
  MANGAJANAI_12 = 'mangajanai-12-176x240',
  ESPCN_X2 = 'espcn2x',
  WAIFU2X_PHOTO_NOISE0_2X = 'waifu2xPhotoNoise0_2x',
  WAIFU2X_ART_NOISE0_2X = 'waifu2xArtNoise0_2x',
  WAIFU2X_CUNET_NOISE0_2X = 'waifu2xCunetNoise0_2x',
  REAL_CUGAN_SE_2X_CONSERVATIVE = 'realCuganSe2xConservative',
  REAL_ESRGAN_X2PLUS = 'realEsrganX2plus',
  REAL_ESRGAN_ANIMEVIDEO_V3_X2 = 'realEsrganAnimeVideoV3_2x',
}

export enum ReaderSuperResolutionBackend {
  AUTO = 'auto',
  VULKAN = 'vulkan',
  CPU = 'cpu',
}

export const READER_SUPER_RESOLUTION_MAX_SOURCE_HEIGHT: number = 2000

/** Minus one is automatic. Stored fixed percentages keep their meaning. */
export const READER_SUPER_RESOLUTION_INPUT_OPTIONS: number[] = [-1, 100, 90, 80, 70]

export function readerSuperResolutionInputPercent(value: number): number {
  return Number.isFinite(value) && value >= 25 && value <= 100 ? Math.round(value) : -1
}

/**
 * Reactive reader direction and double-page preference, restored from local settings at startup.
 */
@ObservedV2
export class ReadModeState implements ReaderIndicatorValues {
  // Runtime-only observation of canonical restore; never persisted or a default-value guarantee.
  @Trace restoreResult: string = 'notStarted'
  @Trace hadSuccessfulRestore: boolean = false
  @Trace mode: string = ReadMode.LTR
  @Trace doublePageEnabled: boolean = false
  @Trace columnMode: string = ReadColumnMode.SINGLE
  @Trace spreadLayoutMode: string = ReadSpreadLayout.JOINED
  @Trace autoPageSeconds: number = 3
  @Trace imageScaleType: number = 1
  @Trace zoomStart: number = 1
  @Trace doubleTapZoomEnabled: boolean = true
  @Trace doubleTapIntervalMs: number = 300
  @Trace imageLongPressEnabled: boolean = true
  @Trace volumeKeyReverse: boolean = false
  @Trace smartKeyPageTurnEnabled: boolean = true
  @Trace eyeGazePageTurnEnabled: boolean = false
  @Trace preloadWifiOnly: boolean = false
  @Trace controlBlur: boolean = true
  @Trace preloadPages: number = 2
  @Trace volumeKeyTurn: boolean = false
  @Trace volumeKeyTurnReady: boolean = false
  @Trace pageGapPaged: ReaderPageGap = 'none'
  @Trace pageGapContinuous: ReaderPageGap = 'none'
  @Trace webtoonWidth: number = 100
  @Trace webtoonTurnDistance: number = 75
  @Trace tapZoneLayoutPaged: string = ReaderTapZoneLayout.RIGHT_LEFT
  @Trace tapZoneLayoutContinuous: string = ReaderTapZoneLayout.RIGHT_LEFT
  @Trace tapZoneInvertPaged: string = ReaderTapZoneInvert.NONE
  @Trace tapZoneInvertContinuous: string = ReaderTapZoneInvert.NONE
  @Trace backgroundMode: string = ReaderBackgroundMode.BLACK
  @Trace imageScalingQuality: string = ReaderImageScalingQuality.MEDIUM
  @Trace cropBordersPaged: boolean = false
  @Trace cropBordersContinuous: boolean = false
  @Trace cropStrengthPaged: string = ReaderPageCropStrength.STANDARD
  @Trace cropStrengthContinuous: string = ReaderPageCropStrength.STANDARD
  @Trace superResolutionEnabled: boolean = false
  @Trace superResolutionModel: string = ReaderSuperResolutionModel.NONE
  @Trace superResolutionBackend: string = ReaderSuperResolutionBackend.AUTO
  @Trace superResolutionInputPercent: number = -1
  @Trace superResolutionMaxHeight: number = READER_SUPER_RESOLUTION_MAX_SOURCE_HEIGHT
  @Trace showPageNumber: boolean = true
  @Trace showEnhancementIndicator: boolean = true
  @Trace showReaderClock: boolean = false
  @Trace showReaderBattery: boolean = false
  @Trace fullscreen: boolean = true
  @Trace keepScreenOn: boolean = true
  @Trace pageTurnAnimation: boolean = true
}

const READ_MODE_KEY: string = 'v2_readMode'

export function connectReadMode(): ReadModeState {
  return AppStorageV2.connect(ReadModeState, READ_MODE_KEY, () => new ReadModeState())!
}
