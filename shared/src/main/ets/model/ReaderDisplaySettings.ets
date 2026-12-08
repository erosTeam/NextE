/** Display-only settings, with optional per-gallery overrides. Never enter image preparation or export. */
export type ReaderFilterBlendMode = 'default' | 'multiply' | 'screen' | 'overlay' | 'lighten' | 'darken'

export enum ReaderPaperTexturePreset {
  Off = 'off',
  Fine = 'fine',
  Fiber = 'fiber',
  Newsprint = 'newsprint',
  Cotton = 'cotton',
  Bamboo = 'bamboo',
  Aged = 'aged',
}

export const READER_PAPER_TEXTURE_MAX_STRENGTH: number = 100
const DEFAULT_PAPER_TEXTURE_STRENGTH: number = 40
const PAPER_TEXTURE_PRESET_IDS: Set<string> = new Set<string>(Object.values(ReaderPaperTexturePreset))

export class ReaderDisplaySettings {
  brightnessEnabled: boolean = false
  brightness: number = 0
  filterEnabled: boolean = false
  red: number = 0
  green: number = 0
  blue: number = 0
  alpha: number = 0
  blendMode: ReaderFilterBlendMode = 'default'
  grayscale: boolean = false
  inverted: boolean = false
  /** Shared-reader kit auto HDR brightening (opt-in, paged/continuous leaves). */
  hdrBrightness: boolean = false
  /** Shared-reader kit paper texture (opt-in, repeats over decoded page pixels). */
  paperTexture: ReaderPaperTexturePreset = ReaderPaperTexturePreset.Off
  paperTextureStrength: number = DEFAULT_PAPER_TEXTURE_STRENGTH
}

function bounded(value: number, min: number, max: number): number {
  return Number.isFinite(value) ? Math.max(min, Math.min(max, Math.round(value))) : 0
}

export function normalizeReaderDisplaySettings(value?: ReaderDisplaySettings): ReaderDisplaySettings {
  const next = new ReaderDisplaySettings()
  if (value === undefined || value === null) return next
  next.brightnessEnabled = value.brightnessEnabled === true
  next.brightness = bounded(value.brightness, -75, 100)
  next.filterEnabled = value.filterEnabled === true
  next.red = bounded(value.red, 0, 255)
  next.green = bounded(value.green, 0, 255)
  next.blue = bounded(value.blue, 0, 255)
  next.alpha = bounded(value.alpha, 0, 255)
  next.blendMode = ['multiply', 'screen', 'overlay', 'lighten', 'darken'].includes(value.blendMode)
    ? value.blendMode : 'default'
  next.grayscale = value.grayscale === true
  next.inverted = value.inverted === true
  next.hdrBrightness = value.hdrBrightness === true
  if (PAPER_TEXTURE_PRESET_IDS.has(value.paperTexture)) {
    next.paperTexture = value.paperTexture
  }
  if (Number.isFinite(value.paperTextureStrength)) {
    next.paperTextureStrength = bounded(value.paperTextureStrength, 0, READER_PAPER_TEXTURE_MAX_STRENGTH)
  }
  return next
}

export function parseReaderDisplaySettings(value: string): ReaderDisplaySettings {
  try { return normalizeReaderDisplaySettings(JSON.parse(value) as ReaderDisplaySettings) }
  catch (_) { return new ReaderDisplaySettings() }
}

/** Mihon contract: zero follows system, negatives use minimum brightness plus dimming. */
export function readerWindowBrightness(settings: ReaderDisplaySettings): number {
  if (!settings.brightnessEnabled || settings.brightness === 0) return -1
  return settings.brightness < 0 ? 0.01 : settings.brightness / 100
}

export function readerDisplayDimOpacity(settings: ReaderDisplaySettings): number {
  return settings.brightnessEnabled && settings.brightness < 0 ? -settings.brightness / 100 : 0
}
