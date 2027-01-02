import { SymbolGlyphModifier } from '@kit.ArkUI'
import { common } from '@kit.AbilityKit'
import { readerHdrBrightnessAvailable } from '@reader-kit/ui'
import { ReaderDisplaySettings, ReaderFilterBlendMode, normalizeReaderDisplaySettings,
  ReaderPaperTexturePreset, READER_PAPER_TEXTURE_MAX_STRENGTH } from '../model/ReaderDisplaySettings'
import { READER_PAPER_TEXTURES, ReaderPaperTextureOption } from '../model/ReaderPaperTextures'
import { connectReaderDisplay, ReaderDisplayState } from '../state/ReaderDisplayState'
import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { ConciseListRow } from './ConciseListRow'
import { GroupedListSection } from './GroupedListSection'
import { ReaderSettingOption } from './ReaderSettingOption'
import { ListRowDivider } from './ListRowDivider'

const PAPER_TEXTURE_PREVIEW_HEIGHT: number = 64
const PAPER_TEXTURE_COLUMNS: number = 2
const PAPER_TEXTURE_ROWS: ReaderPaperTextureOption[][] = []
for (let start = 0; start < READER_PAPER_TEXTURES.length; start += PAPER_TEXTURE_COLUMNS) {
  PAPER_TEXTURE_ROWS.push(READER_PAPER_TEXTURES.slice(start, start + PAPER_TEXTURE_COLUMNS))
}

@ComponentV2
export struct ReaderDisplaySettingsContent {
  @Param display: ReaderDisplayState = connectReaderDisplay()
  @Param favoriteKeys: string[] | null = null
  @Param favoritesEnabled: boolean = false
  @Param inModal: boolean = false
  @Event onFavorite: (key: string) => void = () => {}
  /** The kit gate covers API level, permission grant and screen HDR headroom;
   * on unsupported devices the row is absent entirely. */
  @Local private hdrAvailable: boolean = false

  aboutToAppear(): void {
    this.hdrAvailable = readerHdrBrightnessAvailable(this.getUIContext().getHostContext() as common.UIAbilityContext)
  }

  private change(edit: (settings: ReaderDisplaySettings) => void, commit: boolean = true): void {
    const next = normalizeReaderDisplaySettings(this.display.effective())
    edit(next)
    this.display.preview = normalizeReaderDisplaySettings(next)
    if (commit) {
      this.display.save(this.getUIContext().getHostContext() as common.UIAbilityContext, next)
      this.display.preview = null
    }
  }

  // Read the preview at the child binding. A multi-argument @Builder captures a numeric argument by value.
  private sliderValue(field: string): number {
    const settings = this.display.effective()
    if (field === 'brightness') return settings.brightness
    if (field === 'red') return settings.red
    if (field === 'green') return settings.green
    if (field === 'blue') return settings.blue
    if (field === 'paper_strength') return settings.paperTextureStrength
    return settings.alpha
  }

  private setSlider(field: string, value: number, mode: SliderChangeMode): void {
    this.change((next: ReaderDisplaySettings): void => {
      if (field === 'brightness') next.brightness = value
      else if (field === 'red') next.red = value
      else if (field === 'green') next.green = value
      else if (field === 'blue') next.blue = value
      else if (field === 'alpha') next.alpha = value
      else if (field === 'paper_strength') next.paperTextureStrength = value
    }, mode === SliderChangeMode.End || mode === SliderChangeMode.Click)
  }

  @Builder
  private BlendMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(['default', 'multiply', 'screen', 'overlay', 'lighten', 'darken'], (mode: string) => {
        MenuItem({ content: AppStrings.get('reader_display_blend_' + mode),
          symbolEndIcon: this.display.effective().blendMode === mode ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick((): void => { select((): void => { this.change((next): void => { next.blendMode = mode as ReaderFilterBlendMode }) }) })
      })
    }
  }

  private shown(key: string): boolean {
    return this.favoriteKeys === null || this.favoriteKeys.includes('filter-' + key)
  }

  private hasVisibleFavorite(): boolean {
    return this.shown('brightnessEnabled') || (this.display.effective().brightnessEnabled && this.shown('brightness')) ||
      this.shown('paperTexture') || (this.display.effective().paperTexture !== ReaderPaperTexturePreset.Off &&
        this.shown('paper_strength')) ||
      this.shown('filterEnabled') || (this.display.effective().filterEnabled &&
        ['red', 'green', 'blue', 'alpha', 'blendMode'].some((key: string): boolean => this.shown(key))) ||
      this.shown('grayscale') || this.shown('inverted') || (this.hdrAvailable && this.shown('hdrBrightness'))
  }

  @Builder
  private PaperOption(option: ReaderPaperTextureOption) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Column({ space: ThemeConstants.SPACE_XS }) {
        Stack({ alignContent: Alignment.TopEnd }) {
          Image(option.preview).width('100%').height(PAPER_TEXTURE_PREVIEW_HEIGHT).objectFit(ImageFit.Cover)
          if (this.display.effective().paperTexture === option.preset) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor([Color.White])
              .fontWeight(FontWeight.Bold)
              .padding(ThemeConstants.SPACE_XS)
              .backgroundColor(ThemeConstants.BRAND_PRIMARY)
              .borderRadius(ThemeConstants.RADIUS_ROUND)
              .margin(ThemeConstants.SPACE_XS)
          }
        }.width('100%').borderRadius(ThemeConstants.THUMB_RADIUS).clip(true)
        Text(AppStrings.get(option.label)).fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor(ThemeConstants.TEXT_PRIMARY).textAlign(TextAlign.Center)
      }.width('100%')
    }
    .layoutWeight(1)
    .padding(0)
    .backgroundColor(Color.Transparent)
    .id('reader-paper-' + option.preset)
    .accessibilityText(AppStrings.get(option.label))
    .accessibilitySelected(this.display.effective().paperTexture === option.preset)
    .onClick((): void => {
      if (this.display.effective().paperTexture !== option.preset) {
        this.change((next): void => { next.paperTexture = option.preset })
      }
    })
  }

  @Builder
  private PaperTextureControls() {
    if (this.shown('paperTexture') ||
      (this.display.effective().paperTexture !== ReaderPaperTexturePreset.Off && this.shown('paper_strength'))) {
      GroupedListSection({ inModal: this.inModal }) {
        if (this.shown('paperTexture')) {
          ReaderSettingOption({ settingKey: 'filter-paperTexture', favoriteList: this.favoriteKeys !== null,
            longPressEnabled: this.favoritesEnabled, onFavorite: this.onFavorite }) {
            ConciseListRow({ title: AppStrings.get('reader_display_paper_texture'), showChevron: false })
          }
          Column({ space: ThemeConstants.SPACE_SM }) {
            ForEach(PAPER_TEXTURE_ROWS, (row: ReaderPaperTextureOption[]) => {
              Row({ space: ThemeConstants.SPACE_SM }) {
                ForEach(row, (option: ReaderPaperTextureOption) => { this.PaperOption(option) },
                  (option: ReaderPaperTextureOption): string => option.preset)
                if (row.length < PAPER_TEXTURE_COLUMNS) {
                  Blank().layoutWeight(PAPER_TEXTURE_COLUMNS - row.length)
                }
              }.width('100%')
            }, (row: ReaderPaperTextureOption[]): string => row[0].preset)
          }.width('100%').padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG,
            bottom: ThemeConstants.SPACE_SM })
        }
        if (this.display.effective().paperTexture !== ReaderPaperTexturePreset.Off) {
          this.SliderOption('paper_strength', 0, READER_PAPER_TEXTURE_MAX_STRENGTH)
        }
      }
    }
  }

  @Builder
  private SliderOption(field: string, min: number, max: number) {
    if (this.shown(field)) {
      ReaderSettingOption({ settingKey: 'filter-' + field, favoriteList: this.favoriteKeys !== null,
        longPressEnabled: this.favoritesEnabled, onFavorite: this.onFavorite }) {
        ReaderDisplayValueSlider({ field: field, value: this.sliderValue(field), min: min, max: max,
          onChange: (amount: number, mode: SliderChangeMode): void => { this.setSlider(field, amount, mode) } })
      }
    }
  }

  @Builder
  private Controls() {
    if (this.hasVisibleFavorite()) {
      Column({ space: ThemeConstants.SPACE_SM }) {
        if (this.shown('brightnessEnabled') || (this.display.effective().brightnessEnabled && this.shown('brightness'))) {
          GroupedListSection({ inModal: this.inModal }) {
            if (this.shown('brightnessEnabled')) {
              ReaderSettingOption({ settingKey: 'filter-brightnessEnabled', favoriteList: this.favoriteKeys !== null,
                longPressEnabled: this.favoritesEnabled, onFavorite: this.onFavorite }) {
                ConciseListRow({ title: AppStrings.get('reader_display_brightness_enabled'), hasSwitch: true,
                  checked: this.display.effective().brightnessEnabled, showChevron: false,
                  switchAction: (value: boolean): void => { this.change((next): void => { next.brightnessEnabled = value }) } })
              }
            }
            if (this.display.effective().brightnessEnabled) {
              this.SliderOption('brightness', -75, 100)
            }
          }
        }
        this.PaperTextureControls()
        if (this.shown('filterEnabled') || (this.display.effective().filterEnabled &&
          ['red', 'green', 'blue', 'alpha', 'blendMode'].some((key: string): boolean => this.shown(key)))) {
          GroupedListSection({ inModal: this.inModal }) {
            if (this.shown('filterEnabled')) {
              ReaderSettingOption({ settingKey: 'filter-filterEnabled', favoriteList: this.favoriteKeys !== null,
                longPressEnabled: this.favoritesEnabled, onFavorite: this.onFavorite }) {
                ConciseListRow({ title: AppStrings.get('reader_display_filter_enabled'), hasSwitch: true,
                  checked: this.display.effective().filterEnabled, showChevron: false,
                  switchAction: (value: boolean): void => { this.change((next): void => { next.filterEnabled = value }) } })
              }
            }
            if (this.display.effective().filterEnabled) {
              this.SliderOption('red', 0, 255)
              this.SliderOption('green', 0, 255)
              this.SliderOption('blue', 0, 255)
              this.SliderOption('alpha', 0, 255)
              if (this.shown('blendMode')) {
                ReaderSettingOption({ settingKey: 'filter-blendMode', favoriteList: this.favoriteKeys !== null,
                  longPressEnabled: this.favoritesEnabled, onFavorite: this.onFavorite }) {
                  ConciseListRow({ title: AppStrings.get('reader_display_blend'),
                    trailingText: AppStrings.get('reader_display_blend_' + this.display.effective().blendMode),
                    trailingDropdown: true, dropdownMenuEnabled: true,
                    dropdownMenuBuilder: (select: (action: () => void) => void) => { this.BlendMenu(select) } })
                }
              }
            }
          }
        }
        if (this.shown('grayscale') || this.shown('inverted') || (this.hdrAvailable && this.shown('hdrBrightness'))) {
          GroupedListSection({ inModal: this.inModal }) {
            if (this.shown('grayscale')) {
              ReaderSettingOption({ settingKey: 'filter-grayscale', favoriteList: this.favoriteKeys !== null,
                longPressEnabled: this.favoritesEnabled, onFavorite: this.onFavorite }) {
                ConciseListRow({ title: AppStrings.get('reader_display_grayscale'), hasSwitch: true,
                  checked: this.display.effective().grayscale, showChevron: false,
                  switchAction: (value: boolean): void => { this.change((next): void => { next.grayscale = value }) } })
              }
            }
            if (this.shown('inverted')) {
              if (this.shown('grayscale')) ListRowDivider()
              ReaderSettingOption({ settingKey: 'filter-inverted', favoriteList: this.favoriteKeys !== null,
                longPressEnabled: this.favoritesEnabled, onFavorite: this.onFavorite }) {
                ConciseListRow({ title: AppStrings.get('reader_display_inverted'), hasSwitch: true,
                  checked: this.display.effective().inverted, showChevron: false,
                  switchAction: (value: boolean): void => { this.change((next): void => { next.inverted = value }) } })
              }
            }
            if (this.hdrAvailable && this.shown('hdrBrightness')) {
              if (this.shown('grayscale') || this.shown('inverted')) ListRowDivider()
              ReaderSettingOption({ settingKey: 'filter-hdrBrightness', favoriteList: this.favoriteKeys !== null,
                longPressEnabled: this.favoritesEnabled, onFavorite: this.onFavorite }) {
                ConciseListRow({ title: AppStrings.get('reader_display_hdr'), hasSwitch: true,
                  checked: this.display.effective().hdrBrightness, showChevron: false,
                  switchAction: (value: boolean): void => { this.change((next): void => { next.hdrBrightness = value }) } })
              }
            }
          }
        }
      }.width('100%')
    }
  }

  build() {
    this.Controls()
  }
}

/** Primitive @Param values keep the displayed value in sync with native slider previews. */
@ComponentV2
struct ReaderDisplayValueSlider {
  @Require @Param field: string
  @Require @Param value: number
  @Param min: number = 0
  @Param max: number = 255
  @Event onChange: (value: number, mode: SliderChangeMode) => void = () => {}

  build() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Row() {
        Text(AppStrings.get('reader_display_' + this.field)).fontColor(ThemeConstants.TEXT_PRIMARY)
        Blank()
        Text(`${this.value}`).fontColor(ThemeConstants.TEXT_SECONDARY)
      }.width('100%')
      Slider({ value: this.value, min: this.min, max: this.max, step: 1, style: SliderStyle.InSet }).width('100%')
        .trackColor($r('app.color.reader_filter_slider_track'))
        .selectedColor(ThemeConstants.BRAND_PRIMARY)
        .onChange((value: number, mode: SliderChangeMode): void => { this.onChange(value, mode) })
    }.padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG, top: ThemeConstants.SPACE_SM })
  }
}
