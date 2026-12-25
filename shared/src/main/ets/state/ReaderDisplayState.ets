import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { AppStorageV2 } from '@kit.ArkUI'
import { ReaderImageEffects } from '@reader-kit/ui'
import { ReaderDisplaySettings, normalizeReaderDisplaySettings, parseReaderDisplaySettings,
  ReaderFilterBlendMode, readerDisplayDimOpacity, ReaderPaperTexturePreset,
  READER_PAPER_TEXTURE_MAX_STRENGTH } from '../model/ReaderDisplaySettings'
import { READER_PAPER_TEXTURES, ReaderPaperTextureOption } from '../model/ReaderPaperTextures'

const STORE_NAME: string = 'nexte_settings'
const KEY_DISPLAY_SETTINGS: string = 'reader.displaySettings'

/** Display preferences are device-local during use and included in manual settings backup.
 * A slider draft and the current sheet geometry are never written to disk. */
@ObservedV2
export class ReaderDisplayState {
  @Trace settings: ReaderDisplaySettings = new ReaderDisplaySettings()
  @Trace preview: ReaderDisplaySettings | null = null
  @Trace filterTabActive: boolean = false
  @Trace filterSheetHeight: number = 0
  private pendingWrite: Promise<void> = Promise.resolve()
  private revision: number = 0
  private loadEpoch: number = 0

  private readonly galleryPrefix: string
  private readonly onGalleryWrite: () => void

  constructor(galleryPrefix: string = '', onGalleryWrite: () => void = () => {}) {
    this.galleryPrefix = galleryPrefix
    this.onGalleryWrite = onGalleryWrite
  }

  async finishWrites(): Promise<void> { await this.pendingWrite }

  effective(): ReaderDisplaySettings { return this.preview ?? this.settings }

  async load(context: common.UIAbilityContext): Promise<void> {
    const epoch = ++this.loadEpoch
    const revision = this.revision
    try {
      await this.pendingWrite
      const store = await preferences.getPreferences(context, STORE_NAME)
      const value = store.getSync(KEY_DISPLAY_SETTINGS, '') as string
      const defaults = parseReaderDisplaySettings(value)
      const next = this.galleryPrefix.length > 0 ? this.loadGallerySettings(store, defaults) : defaults
      if (epoch === this.loadEpoch && revision === this.revision) this.settings = next
    } catch (_) {
      console.warn('[ReaderDisplay] preferences load failed')
    }
  }

  save(context: common.UIAbilityContext, settings: ReaderDisplaySettings): void {
    const previous = this.settings
    const next = normalizeReaderDisplaySettings(settings)
    this.settings = next
    this.revision += 1
    const value = JSON.stringify(next)
    this.pendingWrite = this.pendingWrite.then(async (): Promise<void> => {
      const store = await preferences.getPreferences(context, STORE_NAME)
      if (this.galleryPrefix.length > 0) {
        const changed = this.writeGalleryChanges(store, previous, next)
        if (changed) {
          store.flushSync()
          this.onGalleryWrite()
        }
      } else {
        store.putSync(KEY_DISPLAY_SETTINGS, value)
        await store.flush()
      }
    }).catch((): void => { console.warn('[ReaderDisplay] preferences save failed') })
  }

  private loadGallerySettings(store: preferences.Preferences, next: ReaderDisplaySettings): ReaderDisplaySettings {
    const key = this.galleryPrefix + KEY_DISPLAY_SETTINGS + '.'
    next.brightnessEnabled = store.getSync(key + 'brightnessEnabled', next.brightnessEnabled) as boolean
    next.brightness = store.getSync(key + 'brightness', next.brightness) as number
    next.filterEnabled = store.getSync(key + 'filterEnabled', next.filterEnabled) as boolean
    next.red = store.getSync(key + 'red', next.red) as number
    next.green = store.getSync(key + 'green', next.green) as number
    next.blue = store.getSync(key + 'blue', next.blue) as number
    next.alpha = store.getSync(key + 'alpha', next.alpha) as number
    next.blendMode = store.getSync(key + 'blendMode', next.blendMode) as ReaderFilterBlendMode
    next.grayscale = store.getSync(key + 'grayscale', next.grayscale) as boolean
    next.inverted = store.getSync(key + 'inverted', next.inverted) as boolean
    next.hdrBrightness = store.getSync(key + 'hdrBrightness', next.hdrBrightness) as boolean
    next.paperTexture = store.getSync(key + 'paperTexture', next.paperTexture) as ReaderPaperTexturePreset
    next.paperTextureStrength = store.getSync(key + 'paperTextureStrength', next.paperTextureStrength) as number
    return normalizeReaderDisplaySettings(next)
  }

  /** Sliders preview in memory. Only values changed by a committed edit become overrides. */
  private writeGalleryChanges(store: preferences.Preferences, previous: ReaderDisplaySettings,
    next: ReaderDisplaySettings): boolean {
    const key = this.galleryPrefix + KEY_DISPLAY_SETTINGS + '.'
    let changed = false
    if (previous.brightnessEnabled !== next.brightnessEnabled) {
      store.putSync(key + 'brightnessEnabled', next.brightnessEnabled)
      changed = true
    }
    if (previous.brightness !== next.brightness) {
      store.putSync(key + 'brightness', next.brightness)
      changed = true
    }
    if (previous.filterEnabled !== next.filterEnabled) {
      store.putSync(key + 'filterEnabled', next.filterEnabled)
      changed = true
    }
    if (previous.red !== next.red) {
      store.putSync(key + 'red', next.red)
      changed = true
    }
    if (previous.green !== next.green) {
      store.putSync(key + 'green', next.green)
      changed = true
    }
    if (previous.blue !== next.blue) {
      store.putSync(key + 'blue', next.blue)
      changed = true
    }
    if (previous.alpha !== next.alpha) {
      store.putSync(key + 'alpha', next.alpha)
      changed = true
    }
    if (previous.blendMode !== next.blendMode) {
      store.putSync(key + 'blendMode', next.blendMode)
      changed = true
    }
    if (previous.grayscale !== next.grayscale) {
      store.putSync(key + 'grayscale', next.grayscale)
      changed = true
    }
    if (previous.inverted !== next.inverted) {
      store.putSync(key + 'inverted', next.inverted)
      changed = true
    }
    if (previous.hdrBrightness !== next.hdrBrightness) {
      store.putSync(key + 'hdrBrightness', next.hdrBrightness)
      changed = true
    }
    if (previous.paperTexture !== next.paperTexture) {
      store.putSync(key + 'paperTexture', next.paperTexture)
      changed = true
    }
    if (previous.paperTextureStrength !== next.paperTextureStrength) {
      store.putSync(key + 'paperTextureStrength', next.paperTextureStrength)
      changed = true
    }
    return changed
  }

  closePreview(): void {
    this.preview = null
    this.filterTabActive = false
    this.filterSheetHeight = 0
  }
}

export function connectReaderDisplay(): ReaderDisplayState {
  // Process-local ArkUI identity follows the valid-alias contract (68a4494d).
  // Persisted preferences remain STORE_NAME / KEY_DISPLAY_SETTINGS above.
  return AppStorageV2.connect(ReaderDisplayState, 'nexte_settings_readerDisplay',
    (): ReaderDisplayState => new ReaderDisplayState())!
}

export function readerImageEffects(settings: ReaderDisplaySettings): ReaderImageEffects {
  const effects = new ReaderImageEffects()
  effects.grayscale = settings.grayscale
  effects.inverted = settings.inverted
  effects.hdrBrightness = settings.hdrBrightness
  effects.tint = settings.filterEnabled && settings.alpha > 0
  effects.tintColor = `rgba(${settings.red},${settings.green},${settings.blue},${settings.alpha / 255})`
  effects.blendMode = settings.blendMode === 'multiply' ? BlendMode.MODULATE :
    settings.blendMode === 'screen' ? BlendMode.SCREEN : settings.blendMode === 'overlay' ? BlendMode.OVERLAY :
      settings.blendMode === 'lighten' ? BlendMode.LIGHTEN : settings.blendMode === 'darken' ? BlendMode.DARKEN :
        BlendMode.SRC_OVER
  effects.dimOpacity = readerDisplayDimOpacity(settings)
  const paper: ReaderPaperTextureOption | undefined =
    READER_PAPER_TEXTURES.find((option: ReaderPaperTextureOption): boolean => option.preset === settings.paperTexture)
  const strength: number = settings.paperTextureStrength / READER_PAPER_TEXTURE_MAX_STRENGTH
  effects.paperTexture = paper?.texture
  effects.paperTextureOpacity = strength
  if (paper?.tone !== undefined && strength > 0) {
    // Multiplying each channel makes white read as paper without adding light to ink.
    const red: number = 1 - strength * (1 - paper.tone[0] / 255)
    const green: number = 1 - strength * (1 - paper.tone[1] / 255)
    const blue: number = 1 - strength * (1 - paper.tone[2] / 255)
    effects.paperColorFilter = new ColorFilter([
      red, 0, 0, 0, 0,
      0, green, 0, 0, 0,
      0, 0, blue, 0, 0,
      0, 0, 0, 1, 0,
    ])
  }
  return effects
}
