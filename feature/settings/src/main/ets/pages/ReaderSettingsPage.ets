import { ReaderPresetPanel } from './ReaderPresetPanel'
import { supportsReaderSmartKeyNavigation } from 'shared'
import { ReaderLayoutPresets, ReaderLayoutPreset, ReaderSettingOption, ReaderSettingsTabs, ReaderDisplaySettingsContent,
  ReaderGallerySettings, READER_SUPER_RESOLUTION_INPUT_OPTIONS, connectReaderDisplay } from 'shared'
import { HdsNavDestination, IconStyleMode } from '@kit.UIDesignKit'
import { common } from '@kit.AbilityKit'
import { SymbolGlyphModifier } from '@kit.ArkUI'
import { ReaderSuperResolutionModelsPage } from './ReaderSuperResolutionModelsPage'
import {
  ThemeConstants,
  ListRowDivider,
  connectReadMode,
  ReadModeState,
  ReadMode,
  isContinuousReadMode,
  readerModeLabel,
  readerModeSymbol,
  ReaderBackgroundMode,
  ReaderImageScalingQuality,
  ReaderPageGap,
  ReaderPageCropStrength,
  READER_SUPER_RESOLUTION_MAX_SOURCE_HEIGHT,
  ReaderSuperResolutionModel,
  ReaderSuperResolutionModelService,
  ReaderSuperResolutionModelRegistry,
  ReadSpreadLayout,
  ReaderTapZoneInvert,
  ReaderTapZoneLayout,
  ReadModeSettings,
  ReaderIndicatorOption,
  READER_INDICATOR_OPTIONS,
  SecondaryListScaffold,
  GroupedListSection,
  ConciseListRow,
  SettingsChoiceRow,
  AppStrings,
  connectNavStack,
  NavStackHolder,
  immersiveTitleBar,
  AppModalScaffold,
  SectionHeader,
  SettingsCheckedMenuItem,
} from 'shared'

const SCALE_OPTIONS: string[] = ['reader_scale_fit', 'reader_scale_fill', 'reader_scale_width',
  'reader_scale_height', 'reader_scale_original', 'reader_scale_smart']
const START_OPTIONS: string[] = ['reader_zoom_auto', 'reader_zoom_left', 'reader_zoom_right', 'reader_zoom_center']
const DOUBLE_TAP_INTERVALS: number[] = [150, 200, 250, 300, 400, 500]
const PAGE_GAPS: ReaderPageGap[] = ['none', 'compact', 'normal', 'wide']

const PAGED_MODE_SETTING_KEYS: string[] = [
  'paged-settings_reader_double_page',
  'paged-settings_reader_spread_layout',
  'paged-settings_reader_page_turn_animation',
  'paged-settings_reader_tap_zones',
  'paged-settings_reader_tap_zone_invert',
  'paged-reader_crop_borders',
  'paged-settings_reader_crop_strength',
  'paged-settings_reader_page_gap',
  'reader_image_scale_type',
  'reader_zoom_start',
]

const CONTINUOUS_MODE_SETTING_KEYS: string[] = [
  'continuous-settings_reader_tap_zones',
  'continuous-settings_reader_tap_zone_invert',
  'continuous-reader_crop_borders',
  'continuous-settings_reader_crop_strength',
  'settings_reader_webtoon_width',
  'settings_reader_webtoon_turn_distance',
  'settings_reader_continuous_page_gap',
]

const LAYOUT_SETTING_KEYS: string[] = [
  'settings_reader_direction',
]

const DISPLAY_SETTING_KEYS: string[] = [
  'settings_reader_background',
  'settings_reader_image_scaling_quality',
  'settings_reader_fullscreen',
  'settings_reader_keep_screen_on',
  'reader_control_blur',
]

// Koma groups the page number with the clock and battery under one reading-indicator section.
const INDICATOR_SETTING_KEYS: string[] =
  READER_INDICATOR_OPTIONS.map((option: ReaderIndicatorOption): string => option.rowKey)

const IMAGE_ENHANCEMENT_SETTING_KEYS: string[] = [
  'settings_reader_super_resolution',
  'settings_reader_super_resolution_model',
  'settings_reader_super_resolution_models',
  'settings_reader_super_resolution_max_height',
  'settings_reader_super_resolution_input_percent',
]

const CONTROLS_SETTING_KEYS: string[] = [
  'settings_reader_auto_page_interval',
  'settings_reader_volume_key',
  'settings_row_reader_volume_key_behavior_title',
  'reader_double_tap_zoom_title',
  'reader_double_tap_interval_title',
  'settings_row_reader_eye_gaze_page_turn_title',
  'settings_row_reader_smart_key_title',
]

const LOADING_SETTING_KEYS: string[] = [
  'settings_reader_preload_pages',
  'reader_preload_wifi_title',
]

/**
 * Reader settings (eros_fe 阅读 settings category). Page-turn mode is a native dropdown picker:
 * the row shows the current mode with a chevron, and tapping it opens a native
 * HDS `Menu` with the options and a `checkmark` on the active one — the same native idiom as the
 * favorites order picker (V2Next TopicDetailComponents bindMenu). eros_fe presents direction as an
 * action sheet, NOT inline checkmark rows; this is the native equivalent, not a hand-rolled tick.
 */
@ComponentV2
export struct ReaderSettingsPage {
  @Event onOpenManualCrop?: () => void
  @Param sheetPresentation: boolean = false;
  @Param gallerySettings: ReaderGallerySettings | null = null
  @Local private resettingGallery: boolean = false
  @Local private presetCount: number = -1
  @Local readMode: ReadModeState = connectReadMode();
  @Local installedSuperResolutionModels: string[] = [];
  @Local superResolutionModelsPanelShown: boolean = false;
  @Local sheetPanelWidth: number = 0;
  @Local navStackHolder: NavStackHolder = connectNavStack();
  @Local isFirstSecondaryDestination: boolean = false;
  private stack: NavPathStack = connectNavStack().stack;
  private scroller: Scroller = new Scroller();

  @Local private smartKeyAvailable: boolean = false

  aboutToAppear(): void {
    void supportsReaderSmartKeyNavigation().then((available: boolean): void => { this.smartKeyAvailable = available })
    if (this.gallerySettings !== null) {
      this.readMode = this.gallerySettings.mode
      void this.gallerySettings.loadFavorites(this.context()).catch((): void => {})
      void ReadModeSettings.prepareGallery(this.context(), this.gallerySettings)
        .then((): void => { void this.refreshSuperResolutionModels() })
    } else {
      void this.refreshSuperResolutionModels()
    }
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private setMode(mode: string): void {
    const ctx: common.UIAbilityContext =
      this.getUIContext().getHostContext() as common.UIAbilityContext
    void ReadModeSettings.setMode(ctx, mode, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setDoublePageEnabled(enabled: boolean): void {
    const ctx: common.UIAbilityContext =
      this.getUIContext().getHostContext() as common.UIAbilityContext
    void ReadModeSettings.setDoublePageEnabled(ctx, enabled, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setSpreadLayoutMode(mode: string): void {
    const ctx: common.UIAbilityContext =
      this.getUIContext().getHostContext() as common.UIAbilityContext
    void ReadModeSettings.setSpreadLayoutMode(ctx, mode, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setAutoPageSeconds(seconds: number): void {
    const ctx: common.UIAbilityContext =
      this.getUIContext().getHostContext() as common.UIAbilityContext
    void ReadModeSettings.setAutoPageSeconds(ctx, seconds, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setPreloadPages(pages: number): void {
    const ctx: common.UIAbilityContext =
      this.getUIContext().getHostContext() as common.UIAbilityContext
    void ReadModeSettings.setPreloadPages(ctx, pages, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setVolumeKeyTurn(enabled: boolean): void {
    const ctx: common.UIAbilityContext =
      this.getUIContext().getHostContext() as common.UIAbilityContext
    void ReadModeSettings.setVolumeKeyTurn(ctx, enabled, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setTapZoneLayout(continuous: boolean, layout: string): void {
    if (continuous) {
      void ReadModeSettings.setTapZoneLayoutContinuous(this.context(), layout, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
      return
    }
    void ReadModeSettings.setTapZoneLayoutPaged(this.context(), layout, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setTapZoneInvert(continuous: boolean, invert: string): void {
    if (continuous) {
      void ReadModeSettings.setTapZoneInvertContinuous(this.context(), invert, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
      return
    }
    void ReadModeSettings.setTapZoneInvertPaged(this.context(), invert, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setBackgroundMode(mode: string): void {
    const ctx: common.UIAbilityContext =
      this.getUIContext().getHostContext() as common.UIAbilityContext
    void ReadModeSettings.setBackgroundMode(ctx, mode, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setImageScalingQuality(quality: string): void {
    const ctx: common.UIAbilityContext =
      this.getUIContext().getHostContext() as common.UIAbilityContext
    void ReadModeSettings.setImageScalingQuality(ctx, quality, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setCropBordersPaged(enabled: boolean): void {
    void ReadModeSettings.setCropBordersPaged(this.context(), enabled, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setCropBordersContinuous(enabled: boolean): void {
    void ReadModeSettings.setCropBordersContinuous(this.context(), enabled, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setCropStrength(continuous: boolean, strength: string): void {
    if (continuous) {
      void ReadModeSettings.setCropStrengthContinuous(this.context(), strength, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
      return
    }
    void ReadModeSettings.setCropStrengthPaged(this.context(), strength, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setSuperResolutionEnabled(enabled: boolean): void {
    if (!enabled) {
      void ReadModeSettings.setSuperResolutionEnabled(this.context(), false, this.gallerySettings)
      return
    }
    if (this.installedSuperResolutionModels.length === 0) return
    const setup = this.installedSuperResolutionModels.includes(this.readMode.superResolutionModel) ? Promise.resolve() :
      ReadModeSettings.setSuperResolutionModel(this.context(),
        ReaderSuperResolutionModelRegistry.preferredInstalled(this.installedSuperResolutionModels), this.gallerySettings)
    void setup.then((): Promise<void> => ReadModeSettings.setSuperResolutionEnabled(this.context(), true, this.gallerySettings))
      .catch((): void => { this.settingsSaveFailed() })
  }

  private async refreshSuperResolutionModels(): Promise<void> {
    this.installedSuperResolutionModels =
      await ReaderSuperResolutionModelService.installedModels(this.context())
    let selectedInstalled: boolean = false
    for (let i: number = 0; i < this.installedSuperResolutionModels.length; i++) {
      if (this.installedSuperResolutionModels[i] === this.readMode.superResolutionModel) {
        selectedInstalled = true
        break
      }
    }
    if (!selectedInstalled && this.gallerySettings === null) {
      const replacement = ReaderSuperResolutionModelRegistry.preferredInstalled(this.installedSuperResolutionModels)
      void ReadModeSettings.setSuperResolutionModel(this.context(), replacement, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
      if (replacement === ReaderSuperResolutionModel.NONE) {
        void ReadModeSettings.setSuperResolutionEnabled(this.context(), false, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
      }
    }
  }

  private setSuperResolutionModel(model: string): void {
    void ReadModeSettings.setSuperResolutionModel(this.context(), model, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private openSuperResolutionModelManagement(): void {
    if (this.sheetPresentation) {
      this.getUIContext().animateTo({
        duration: ThemeConstants.ANIM_DURATION,
        curve: Curve.EaseOut,
      }, () => {
        this.superResolutionModelsPanelShown = true
      })
      return
    }
    this.stack.pushPathByName('ReaderSuperResolutionModels', null)
  }

  private closeSuperResolutionModelManagement(): void {
    this.refreshSuperResolutionModels()
    this.getUIContext().animateTo({
      duration: ThemeConstants.ANIM_DURATION,
      curve: Curve.EaseOut,
    }, () => {
      this.superResolutionModelsPanelShown = false
    })
  }

  private setSuperResolutionMaxHeight(maxHeight: number): void {
    const ctx: common.UIAbilityContext =
      this.getUIContext().getHostContext() as common.UIAbilityContext
    void ReadModeSettings.setSuperResolutionMaxHeight(ctx, maxHeight, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setIndicator(option: ReaderIndicatorOption, enabled: boolean): void {
    const ctx: common.UIAbilityContext =
      this.getUIContext().getHostContext() as common.UIAbilityContext
    void ReadModeSettings.setIndicator(ctx, option, enabled, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setFullscreen(enabled: boolean): void {
    const ctx: common.UIAbilityContext =
      this.getUIContext().getHostContext() as common.UIAbilityContext
    void ReadModeSettings.setFullscreen(ctx, enabled, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setKeepScreenOn(enabled: boolean): void {
    const ctx: common.UIAbilityContext =
      this.getUIContext().getHostContext() as common.UIAbilityContext
    void ReadModeSettings.setKeepScreenOn(ctx, enabled, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private setPageTurnAnimation(enabled: boolean): void {
    const ctx: common.UIAbilityContext =
      this.getUIContext().getHostContext() as common.UIAbilityContext
    void ReadModeSettings.setPageTurnAnimation(ctx, enabled, this.gallerySettings).catch((): void => { this.settingsSaveFailed() })
  }

  private selectedMode(): string {
    return this.readMode.mode
  }

  private modeIconFor(mode: string): Resource {
    return readerModeSymbol(mode, $r('sys.symbol.single_page_flipping'))
  }

  private doublePageAvailable(): boolean {
    if (!this.sheetPresentation) {
      return true
    }
    const mode = this.selectedMode()
    return mode === ReadMode.LTR || mode === ReadMode.RTL
  }

  private continuousModeSelected(): boolean {
    return isContinuousReadMode(this.selectedMode())
  }

  private spreadLayoutLabel(): Resource {
    if (this.readMode.spreadLayoutMode === ReadSpreadLayout.SPLIT) {
      return $r('app.string.settings_reader_spread_layout_split')
    }
    return $r('app.string.settings_reader_spread_layout_joined')
  }

  private autoPageLabel(): string {
    return `${this.readMode.autoPageSeconds}s`
  }

  private preloadPageLabel(): string {
    return `${this.readMode.preloadPages}`
  }

  private tapZoneLayout(continuous: boolean): string {
    return continuous ? this.readMode.tapZoneLayoutContinuous : this.readMode.tapZoneLayoutPaged
  }

  private tapZoneInvert(continuous: boolean): string {
    return continuous ? this.readMode.tapZoneInvertContinuous : this.readMode.tapZoneInvertPaged
  }

  private tapZoneLabel(continuous: boolean): Resource {
    const layout: string = this.tapZoneLayout(continuous)
    if (layout === ReaderTapZoneLayout.L_SHAPED) {
      return $r('app.string.settings_reader_tap_zone_l_shaped')
    }
    if (layout === ReaderTapZoneLayout.KINDLE) {
      return $r('app.string.settings_reader_tap_zone_kindle')
    }
    if (layout === ReaderTapZoneLayout.EDGE) {
      return $r('app.string.settings_reader_tap_zone_edge')
    }
    if (layout === ReaderTapZoneLayout.MENU_ONLY) return $r('app.string.settings_reader_tap_zone_menu_only')
    return $r('app.string.settings_reader_tap_zone_right_left')
  }

  private tapZoneInvertLabel(continuous: boolean): Resource {
    const invert: string = this.tapZoneInvert(continuous)
    if (invert === ReaderTapZoneInvert.HORIZONTAL) {
      return $r('app.string.settings_reader_tap_zone_invert_horizontal')
    }
    if (invert === ReaderTapZoneInvert.VERTICAL) {
      return $r('app.string.settings_reader_tap_zone_invert_vertical')
    }
    if (invert === ReaderTapZoneInvert.BOTH) {
      return $r('app.string.settings_reader_tap_zone_invert_both')
    }
    return $r('app.string.settings_reader_tap_zone_invert_none')
  }

  private cropStrength(continuous: boolean): string {
    return continuous ? this.readMode.cropStrengthContinuous : this.readMode.cropStrengthPaged
  }

  private cropStrengthLabel(continuous: boolean): Resource {
    const strength: string = this.cropStrength(continuous)
    if (strength === ReaderPageCropStrength.CONSERVATIVE) {
      return $r('app.string.settings_reader_crop_strength_conservative')
    }
    if (strength === ReaderPageCropStrength.STRONG) {
      return $r('app.string.settings_reader_crop_strength_strong')
    }
    return $r('app.string.settings_reader_crop_strength_standard')
  }

  private backgroundModeLabel(): Resource {
    if (this.readMode.backgroundMode === ReaderBackgroundMode.GRAY) {
      return $r('app.string.settings_reader_background_gray')
    }
    if (this.readMode.backgroundMode === ReaderBackgroundMode.WHITE) {
      return $r('app.string.settings_reader_background_white')
    }
    if (this.readMode.backgroundMode === ReaderBackgroundMode.AUTO) {
      return $r('app.string.settings_reader_background_auto')
    }
    return $r('app.string.settings_reader_background_black')
  }

  private imageScalingQualityLabel(): Resource {
    if (this.readMode.imageScalingQuality === ReaderImageScalingQuality.LOW) {
      return $r('app.string.settings_reader_image_scaling_quality_standard')
    }
    if (this.readMode.imageScalingQuality === ReaderImageScalingQuality.HIGH) {
      return $r('app.string.settings_reader_image_scaling_quality_high')
    }
    return $r('app.string.settings_reader_image_scaling_quality_optimized')
  }

  private superResolutionModelLabel(): ResourceStr {
    if (this.installedSuperResolutionModels.length === 0) {
      return $r('app.string.settings_reader_super_resolution_models_none_installed')
    }
    return this.superResolutionModelTitle(this.readMode.superResolutionModel)
  }

  private superResolutionModelTitle(model: string): ResourceStr {
    const definition = ReaderSuperResolutionModelRegistry.find(model)
    if (definition === null) return $r('app.string.settings_reader_super_resolution_models_none_installed')
    return definition.titleStringKey.length > 0 ? AppStrings.get(definition.titleStringKey) : definition.title
  }

  private superResolutionInputLabel(percent: number): ResourceStr {
    return percent < 0 ? $r('app.string.settings_reader_super_resolution_input_auto') : `${percent}%`
  }

  @Builder
  private SuperResolutionInputMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(READER_SUPER_RESOLUTION_INPUT_OPTIONS, (percent: number) => {
        SettingsCheckedMenuItem({
          label: this.superResolutionInputLabel(percent),
          selected: this.readMode.superResolutionInputPercent === percent,
          selectAction: () => {
            select((): void => {
              void ReadModeSettings.setSuperResolutionInputPercent(this.context(), percent, this.gallerySettings)
                .catch((): void => { this.settingsSaveFailed() })
            })
          },
        })
      })
    }
  }

  private superResolutionMaxHeightLabel(): string {
    return `${this.readMode.superResolutionMaxHeight}px`
  }

  // Native direction picker: a framework Menu/MenuItem with a checkmark symbolEndIcon on the active
  // mode (V2Next TopicDetailComponents.ets:192-227). Selecting one persists via ReadModeSettings + closes.
  @Builder
  DirMenu(select: (action: () => void) => void) {
    Menu() {
      SettingsCheckedMenuItem({
        label: $r('app.string.read_mode_ltr'),
        selected: this.selectedMode() === ReadMode.LTR,
        symbolStartIcon: new SymbolGlyphModifier(this.modeIconFor(ReadMode.LTR)),
        selectAction: () => {
          select(() => {
            this.setMode(ReadMode.LTR)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.read_mode_rtl'),
        selected: this.selectedMode() === ReadMode.RTL,
        symbolStartIcon: new SymbolGlyphModifier(this.modeIconFor(ReadMode.RTL)),
        selectAction: () => {
          select(() => {
            this.setMode(ReadMode.RTL)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.read_mode_ttb'),
        selected: this.selectedMode() === ReadMode.TOP_TO_BOTTOM,
        symbolStartIcon: new SymbolGlyphModifier(this.modeIconFor(ReadMode.TOP_TO_BOTTOM)),
        selectAction: () => {
          select(() => {
            this.setMode(ReadMode.TOP_TO_BOTTOM)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.read_mode_vertical'),
        selected: this.selectedMode() === ReadMode.VERTICAL,
        symbolStartIcon: new SymbolGlyphModifier(this.modeIconFor(ReadMode.VERTICAL)),
        selectAction: () => {
          select(() => {
            this.setMode(ReadMode.VERTICAL)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.read_mode_horizontal_continuous_ltr'),
        selected: this.readMode.mode === ReadMode.HORIZONTAL_CONTINUOUS_LTR,
        symbolStartIcon: new SymbolGlyphModifier(this.modeIconFor(ReadMode.HORIZONTAL_CONTINUOUS_LTR)),
        selectAction: () => {
          select(() => { this.setMode(ReadMode.HORIZONTAL_CONTINUOUS_LTR) })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.read_mode_horizontal_continuous_rtl'),
        selected: this.readMode.mode === ReadMode.HORIZONTAL_CONTINUOUS_RTL,
        symbolStartIcon: new SymbolGlyphModifier(this.modeIconFor(ReadMode.HORIZONTAL_CONTINUOUS_RTL)),
        selectAction: () => {
          select(() => { this.setMode(ReadMode.HORIZONTAL_CONTINUOUS_RTL) })
        },
      })
    }
  }

  @Builder
  AutoPageMenu(select: (action: () => void) => void) {
    Menu() {
      SettingsCheckedMenuItem({
        label: '2s',
        selected: this.readMode.autoPageSeconds === 2,
        selectAction: () => {
          select(() => {
            this.setAutoPageSeconds(2)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: '3s',
        selected: this.readMode.autoPageSeconds === 3,
        selectAction: () => {
          select(() => {
            this.setAutoPageSeconds(3)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: '5s',
        selected: this.readMode.autoPageSeconds === 5,
        selectAction: () => {
          select(() => {
            this.setAutoPageSeconds(5)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: '8s',
        selected: this.readMode.autoPageSeconds === 8,
        selectAction: () => {
          select(() => {
            this.setAutoPageSeconds(8)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: '10s',
        selected: this.readMode.autoPageSeconds === 10,
        selectAction: () => {
          select(() => {
            this.setAutoPageSeconds(10)
          })
        },
      })
    }
  }

  @Builder
  SpreadLayoutMenu(select: (action: () => void) => void) {
    Menu() {
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_spread_layout_joined'),
        selected: this.readMode.spreadLayoutMode === ReadSpreadLayout.JOINED,
        selectAction: () => {
          select(() => {
            this.setSpreadLayoutMode(ReadSpreadLayout.JOINED)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_spread_layout_split'),
        selected: this.readMode.spreadLayoutMode === ReadSpreadLayout.SPLIT,
        selectAction: () => {
          select(() => {
            this.setSpreadLayoutMode(ReadSpreadLayout.SPLIT)
          })
        },
      })
    }
  }

  // A value passed to a nested builder is a snapshot. Read the traced mode inside
  // each row and callback so a second tap or a reset sees the same value as the menu.
  @Builder
  private ReaderToggle(keys: string[], index: number, favoritesOnly: boolean, checked: () => boolean,
    change: (value: boolean) => void, enabled: () => boolean = (): boolean => true) {
    if (this.settingShown(keys[index], favoritesOnly)) {
      if (!favoritesOnly || this.hasFavorite(keys.slice(0, index))) ListRowDivider()
      ReaderSettingOption({ settingKey: keys[index], favoriteList: favoritesOnly,
        longPressEnabled: this.gallerySettings !== null,
        onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
        ConciseListRow({
          title: AppStrings.get(keys[index]), hasSwitch: true, checked: checked(), isEnabled: enabled(),
          showChevron: false, action: () => { if (enabled()) change(!checked()) },
          switchAction: (value: boolean) => { if (enabled() && checked() !== value) change(value) },
        })
      }
    }
  }

  private choiceLabel(options: string[], value: number): string {
    return options.length ? AppStrings.get(options[value - 1]) : value.toString() + ' ms'
  }

  @Builder
  private ReaderChoiceMenu(options: string[], current: () => number, change: (value: number) => void,
    select: (action: () => void) => void) {
    Menu() {
      ForEach(options.length ? options.map((_label: string, index: number): number => index + 1) :
        DOUBLE_TAP_INTERVALS, (value: number) => {
        SettingsCheckedMenuItem({
          label: this.choiceLabel(options, value), selected: current() === value,
          selectAction: () => { select(() => { if (current() !== value) change(value) }) },
        })
      }, (value: number) => value.toString())
    }
  }

  @Builder
  private ReaderChoice(keys: string[], index: number, favoritesOnly: boolean, options: string[],
    current: () => number, change: (value: number) => void) {
    if (this.settingShown(keys[index], favoritesOnly)) {
      if (!favoritesOnly || this.hasFavorite(keys.slice(0, index))) ListRowDivider()
      ReaderSettingOption({ settingKey: keys[index], favoriteList: favoritesOnly,
        longPressEnabled: this.gallerySettings !== null,
        onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
        ConciseListRow({
          title: AppStrings.get(keys[index]), trailingText: this.choiceLabel(options, current()),
          trailingDropdown: true, dropdownMenuEnabled: true,
          dropdownMenuBuilder: (select: (action: () => void) => void) => {
            this.ReaderChoiceMenu(options, current, change, select)
          },
        })
      }
    }
  }

  @Builder
  PreloadPageMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10], (pages: number) => {
        SettingsCheckedMenuItem({
          label: pages.toString(), selected: this.readMode.preloadPages === pages,
          selectAction: () => { select(() => { this.setPreloadPages(pages) }) },
        })
      }, (pages: number) => pages.toString())
    }
  }

  @Builder
  TapZoneMenu(continuous: boolean, select: (action: () => void) => void) {
    Menu() {
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_tap_zone_right_left'),
        selected: this.tapZoneLayout(continuous) === ReaderTapZoneLayout.RIGHT_LEFT,
        selectAction: () => {
          select(() => {
            this.setTapZoneLayout(continuous, ReaderTapZoneLayout.RIGHT_LEFT)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_tap_zone_l_shaped'),
        selected: this.tapZoneLayout(continuous) === ReaderTapZoneLayout.L_SHAPED,
        selectAction: () => {
          select(() => {
            this.setTapZoneLayout(continuous, ReaderTapZoneLayout.L_SHAPED)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_tap_zone_kindle'),
        selected: this.tapZoneLayout(continuous) === ReaderTapZoneLayout.KINDLE,
        selectAction: () => {
          select(() => {
            this.setTapZoneLayout(continuous, ReaderTapZoneLayout.KINDLE)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_tap_zone_edge'),
        selected: this.tapZoneLayout(continuous) === ReaderTapZoneLayout.EDGE,
        selectAction: () => {
          select(() => {
            this.setTapZoneLayout(continuous, ReaderTapZoneLayout.EDGE)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_tap_zone_menu_only'),
        selected: this.tapZoneLayout(continuous) === ReaderTapZoneLayout.MENU_ONLY,
        selectAction: () => { select(() => { this.setTapZoneLayout(continuous, ReaderTapZoneLayout.MENU_ONLY) }) },
      })
    }
  }

  private pageGap(continuous: boolean): ReaderPageGap {
    return continuous ? this.readMode.pageGapContinuous : this.readMode.pageGapPaged
  }

  private pageGapLabel(gap: ReaderPageGap): Resource {
    if (gap === 'compact') return $r('app.string.settings_reader_page_gap_compact')
    if (gap === 'normal') return $r('app.string.settings_reader_page_gap_normal')
    if (gap === 'wide') return $r('app.string.settings_reader_page_gap_wide')
    return $r('app.string.settings_reader_page_gap_none')
  }

  @Builder
  private PageGapMenu(continuous: boolean, select: (action: () => void) => void) {
    Menu() {
      ForEach(PAGE_GAPS, (gap: ReaderPageGap) => {
        SettingsCheckedMenuItem({
          label: this.pageGapLabel(gap),
          selected: this.pageGap(continuous) === gap,
          selectAction: () => {
            select((): void => {
              void ReadModeSettings.setPageGap(this.context(), continuous, gap, this.gallerySettings)
                .catch((): void => { this.settingsSaveFailed() })
            })
          },
        })
      })
    }
  }

  @Builder
  private PageGapOption(continuous: boolean, keys: string[], index: number, favoritesOnly: boolean) {
    if (this.settingShown(keys[index], favoritesOnly)) {
      if (!favoritesOnly || this.hasFavorite(keys.slice(0, index))) ListRowDivider()
      ReaderSettingOption({ settingKey: keys[index], favoriteList: favoritesOnly,
        longPressEnabled: this.gallerySettings !== null,
        onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
        ConciseListRow({
          title: continuous ? $r('app.string.settings_reader_continuous_page_gap') :
            $r('app.string.settings_reader_page_gap'),
          subtitle: continuous ? $r('app.string.settings_reader_continuous_page_gap_hint') :
            $r('app.string.settings_reader_page_gap_hint'),
          trailingText: this.pageGapLabel(this.pageGap(continuous)),
          trailingDropdown: true,
          dropdownMenuEnabled: true,
          dropdownMenuBuilder: (select: (action: () => void) => void) => {
            this.PageGapMenu(continuous, select)
          },
        })
      }
    }
  }

  @Builder
  private WebtoonOption(width: boolean, favoritesOnly: boolean) {
    if (this.settingShown(CONTINUOUS_MODE_SETTING_KEYS[width ? 4 : 5], favoritesOnly)) {
      if (!favoritesOnly || this.hasFavorite(CONTINUOUS_MODE_SETTING_KEYS.slice(0, width ? 4 : 5))) ListRowDivider()
      ReaderSettingOption({ settingKey: CONTINUOUS_MODE_SETTING_KEYS[width ? 4 : 5], favoriteList: favoritesOnly,
        longPressEnabled: this.gallerySettings !== null,
        onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
        ReaderWebtoonSlider({
          title: width ? $r('app.string.settings_reader_webtoon_width') :
            $r('app.string.settings_reader_webtoon_turn_distance'),
          value: width ? this.readMode.webtoonWidth : this.readMode.webtoonTurnDistance,
          min: width ? 20 : 30, step: width ? 10 : 5,
          onCommit: (value: number): void => {
            void ReadModeSettings.setWebtoonPercent(this.context(), width, value, this.gallerySettings)
              .catch((): void => { this.settingsSaveFailed() })
          },
        })
      }
    }
  }

  @Builder
  TapZoneInvertMenu(continuous: boolean, select: (action: () => void) => void) {
    Menu() {
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_tap_zone_invert_none'),
        selected: this.tapZoneInvert(continuous) === ReaderTapZoneInvert.NONE,
        selectAction: () => {
          select(() => {
            this.setTapZoneInvert(continuous, ReaderTapZoneInvert.NONE)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_tap_zone_invert_horizontal'),
        selected: this.tapZoneInvert(continuous) === ReaderTapZoneInvert.HORIZONTAL,
        selectAction: () => {
          select(() => {
            this.setTapZoneInvert(continuous, ReaderTapZoneInvert.HORIZONTAL)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_tap_zone_invert_vertical'),
        selected: this.tapZoneInvert(continuous) === ReaderTapZoneInvert.VERTICAL,
        selectAction: () => {
          select(() => {
            this.setTapZoneInvert(continuous, ReaderTapZoneInvert.VERTICAL)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_tap_zone_invert_both'),
        selected: this.tapZoneInvert(continuous) === ReaderTapZoneInvert.BOTH,
        selectAction: () => {
          select(() => {
            this.setTapZoneInvert(continuous, ReaderTapZoneInvert.BOTH)
          })
        },
      })
    }
  }

  @Builder
  BackgroundMenu(select: (action: () => void) => void) {
    Menu() {
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_background_black'),
        selected: this.readMode.backgroundMode === ReaderBackgroundMode.BLACK,
        selectAction: () => {
          select(() => {
            this.setBackgroundMode(ReaderBackgroundMode.BLACK)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_background_gray'),
        selected: this.readMode.backgroundMode === ReaderBackgroundMode.GRAY,
        selectAction: () => {
          select(() => {
            this.setBackgroundMode(ReaderBackgroundMode.GRAY)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_background_white'),
        selected: this.readMode.backgroundMode === ReaderBackgroundMode.WHITE,
        selectAction: () => {
          select(() => {
            this.setBackgroundMode(ReaderBackgroundMode.WHITE)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_background_auto'),
        selected: this.readMode.backgroundMode === ReaderBackgroundMode.AUTO,
        selectAction: () => {
          select(() => {
            this.setBackgroundMode(ReaderBackgroundMode.AUTO)
          })
        },
      })
    }
  }

  @Builder
  ImageScalingQualityMenu(select: (action: () => void) => void) {
    Menu() {
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_image_scaling_quality_standard'),
        selected: this.readMode.imageScalingQuality === ReaderImageScalingQuality.LOW,
        selectAction: () => {
          select(() => {
            this.setImageScalingQuality(ReaderImageScalingQuality.LOW)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_image_scaling_quality_optimized'),
        selected: this.readMode.imageScalingQuality === ReaderImageScalingQuality.MEDIUM,
        selectAction: () => {
          select(() => {
            this.setImageScalingQuality(ReaderImageScalingQuality.MEDIUM)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_image_scaling_quality_high'),
        selected: this.readMode.imageScalingQuality === ReaderImageScalingQuality.HIGH,
        selectAction: () => {
          select(() => {
            this.setImageScalingQuality(ReaderImageScalingQuality.HIGH)
          })
        },
      })
    }
  }

  @Builder
  CropStrengthMenu(continuous: boolean, select: (action: () => void) => void) {
    Menu() {
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_crop_strength_conservative'),
        selected: this.cropStrength(continuous) === ReaderPageCropStrength.CONSERVATIVE,
        selectAction: () => {
          select(() => {
            this.setCropStrength(continuous, ReaderPageCropStrength.CONSERVATIVE)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_crop_strength_standard'),
        selected: this.cropStrength(continuous) === ReaderPageCropStrength.STANDARD,
        selectAction: () => {
          select(() => {
            this.setCropStrength(continuous, ReaderPageCropStrength.STANDARD)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.settings_reader_crop_strength_strong'),
        selected: this.cropStrength(continuous) === ReaderPageCropStrength.STRONG,
        selectAction: () => {
          select(() => {
            this.setCropStrength(continuous, ReaderPageCropStrength.STRONG)
          })
        },
      })
    }
  }

  @Builder
  SuperResolutionModelMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(this.installedSuperResolutionModels, (model: string) => {
        SettingsCheckedMenuItem({
          label: this.superResolutionModelTitle(model),
          selected: this.readMode.superResolutionModel === model,
          selectAction: () => {
            select(() => {
              this.setSuperResolutionModel(model)
            })
          },
        })
      }, (model: string): string => model)
    }
  }

  @Builder
  SuperResolutionMaxHeightMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach([1000, 1500, READER_SUPER_RESOLUTION_MAX_SOURCE_HEIGHT], (maxHeight: number) => {
        SettingsCheckedMenuItem({
          label: `${maxHeight}px`,
          selected: this.readMode.superResolutionMaxHeight === maxHeight,
          selectAction: () => {
            select(() => {
              this.setSuperResolutionMaxHeight(maxHeight)
            })
          },
        })
      }, (maxHeight: number): string => `${maxHeight}`)
    }
  }

  private refreshFirstSecondaryDestination(pathStack: NavPathStack): void {
    const pathNames: string[] = pathStack.getAllPathName()
    this.isFirstSecondaryDestination = pathNames.length === 1 && pathNames[0] === 'ReaderSettings'
  }

  @Builder
  private PagedModeSettingsGroup(favoritesOnly: boolean = false) {
    if (!favoritesOnly || this.hasFavorite(PAGED_MODE_SETTING_KEYS)) {
      ListItem() {
        Column({ space: ThemeConstants.SPACE_XS }) {
          SectionHeader({ title: $r('app.string.settings_reader_group_paged_mode') })
          GroupedListSection({ inModal: this.sheetPresentation }) {
            if (this.settingShown(PAGED_MODE_SETTING_KEYS[0], favoritesOnly)) {
              ReaderSettingOption({ settingKey: PAGED_MODE_SETTING_KEYS[0], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_double_page'),
                  hasSwitch: true,
                  checked: this.doublePageAvailable() && this.readMode.doublePageEnabled,
                  isEnabled: this.doublePageAvailable(),
                  showChevron: false,
                  action: () => {
                    if (this.doublePageAvailable()) {
                      this.setDoublePageEnabled(!this.readMode.doublePageEnabled)
                    }
                  },
                  // SuffixSwitch also reports programmatic changes. Echoing the restored
                  // value would recreate a gallery key after "follow global". Explicit
                  // preset application bypasses these callbacks and writes all layout keys.
                  switchAction: (value: boolean) => {
                    if (this.gallerySettings !== null && value === this.readMode.doublePageEnabled) return
                    if (this.doublePageAvailable()) {
                      this.setDoublePageEnabled(value)
                    }
                  },
                })
              }
            }
            if (this.settingShown(PAGED_MODE_SETTING_KEYS[1], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(PAGED_MODE_SETTING_KEYS.slice(0, 1))) ListRowDivider()
              ReaderSettingOption({ settingKey: PAGED_MODE_SETTING_KEYS[1], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_spread_layout'),
                  trailingText: this.spreadLayoutLabel(),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.SpreadLayoutMenu(select)
                  },
                  isEnabled: this.doublePageAvailable(),
                })
              }
            }
            if (this.settingShown(PAGED_MODE_SETTING_KEYS[2], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(PAGED_MODE_SETTING_KEYS.slice(0, 2))) ListRowDivider()
              ReaderSettingOption({ settingKey: PAGED_MODE_SETTING_KEYS[2], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_page_turn_animation'),
                  hasSwitch: true,
                  checked: this.readMode.pageTurnAnimation,
                  showChevron: false,
                  action: () => {
                    this.setPageTurnAnimation(!this.readMode.pageTurnAnimation)
                  },
                  switchAction: (value: boolean) => {
                    if (this.gallerySettings !== null && value === this.readMode.pageTurnAnimation) return
                    this.setPageTurnAnimation(value)
                  },
                })
              }
            }
            if (this.settingShown(PAGED_MODE_SETTING_KEYS[3], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(PAGED_MODE_SETTING_KEYS.slice(0, 3))) ListRowDivider()
              ReaderSettingOption({ settingKey: PAGED_MODE_SETTING_KEYS[3], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_tap_zones'),
                  trailingText: this.tapZoneLabel(false),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.TapZoneMenu(false, select)
                  },
                })
              }
            }
            if (this.settingShown(PAGED_MODE_SETTING_KEYS[4], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(PAGED_MODE_SETTING_KEYS.slice(0, 4))) ListRowDivider()
              ReaderSettingOption({ settingKey: PAGED_MODE_SETTING_KEYS[4], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_tap_zone_invert'),
                  trailingText: this.tapZoneInvertLabel(false),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.TapZoneInvertMenu(false, select)
                  },
                })
              }
            }
            if (this.settingShown(PAGED_MODE_SETTING_KEYS[5], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(PAGED_MODE_SETTING_KEYS.slice(0, 5))) ListRowDivider()
              ReaderSettingOption({ settingKey: PAGED_MODE_SETTING_KEYS[5], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.reader_crop_borders'),
                  hasSwitch: true,
                  checked: this.readMode.cropBordersPaged,
                  showChevron: false,
                  action: () => {
                    this.setCropBordersPaged(!this.readMode.cropBordersPaged)
                  },
                  switchAction: (value: boolean) => {
                    if (this.gallerySettings !== null && value === this.readMode.cropBordersPaged) return
                    this.setCropBordersPaged(value)
                  },
                })
              }
            }
            if (this.settingShown(PAGED_MODE_SETTING_KEYS[6], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(PAGED_MODE_SETTING_KEYS.slice(0, 6))) ListRowDivider()
              ReaderSettingOption({ settingKey: PAGED_MODE_SETTING_KEYS[6], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_crop_strength'),
                  trailingText: this.cropStrengthLabel(false),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.CropStrengthMenu(false, select)
                  },
                  isEnabled: this.readMode.cropBordersPaged,
                })
              }
            }
            if (!favoritesOnly && this.gallerySettings !== null && this.onOpenManualCrop !== undefined &&
              !isContinuousReadMode(this.readMode.mode) &&
              (!this.readMode.doublePageEnabled || this.readMode.mode === ReadMode.TOP_TO_BOTTOM)) {
              ListRowDivider()
              ConciseListRow({ title: AppStrings.get('reader_manual_crop'), action: () => { this.onOpenManualCrop?.() } })
            }
            this.PageGapOption(false, PAGED_MODE_SETTING_KEYS, 7, favoritesOnly)
            this.ReaderChoice(PAGED_MODE_SETTING_KEYS, 8, favoritesOnly, SCALE_OPTIONS, (): number => this.readMode.imageScaleType,
              (value: number): void => {
                void ReadModeSettings.setImageScaleType(this.context(), value, this.gallerySettings)
                  .catch((): void => { this.settingsSaveFailed() })
              })
            this.ReaderChoice(PAGED_MODE_SETTING_KEYS, 9, favoritesOnly, START_OPTIONS, (): number => this.readMode.zoomStart,
              (value: number): void => {
                void ReadModeSettings.setZoomStart(this.context(), value, this.gallerySettings)
                  .catch((): void => { this.settingsSaveFailed() })
              })
          }
        }
      }
    }
  }

  @Builder
  private ContinuousModeSettingsGroup(favoritesOnly: boolean = false) {
    if (!favoritesOnly || this.hasFavorite(CONTINUOUS_MODE_SETTING_KEYS)) {
      ListItem() {
        Column({ space: ThemeConstants.SPACE_XS }) {
          SectionHeader({ title: $r('app.string.settings_reader_group_continuous_mode') })
          GroupedListSection({ inModal: this.sheetPresentation }) {
            if (this.settingShown(CONTINUOUS_MODE_SETTING_KEYS[0], favoritesOnly)) {
              ReaderSettingOption({ settingKey: CONTINUOUS_MODE_SETTING_KEYS[0], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_tap_zones'),
                  trailingText: this.tapZoneLabel(true),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.TapZoneMenu(true, select)
                  },
                })
              }
            }
            if (this.settingShown(CONTINUOUS_MODE_SETTING_KEYS[1], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(CONTINUOUS_MODE_SETTING_KEYS.slice(0, 1))) ListRowDivider()
              ReaderSettingOption({ settingKey: CONTINUOUS_MODE_SETTING_KEYS[1], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_tap_zone_invert'),
                  trailingText: this.tapZoneInvertLabel(true),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.TapZoneInvertMenu(true, select)
                  },
                })
              }
            }
            if (this.settingShown(CONTINUOUS_MODE_SETTING_KEYS[2], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(CONTINUOUS_MODE_SETTING_KEYS.slice(0, 2))) ListRowDivider()
              ReaderSettingOption({ settingKey: CONTINUOUS_MODE_SETTING_KEYS[2], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.reader_crop_borders'),
                  hasSwitch: true,
                  checked: this.readMode.cropBordersContinuous,
                  showChevron: false,
                  action: () => {
                    this.setCropBordersContinuous(!this.readMode.cropBordersContinuous)
                  },
                  switchAction: (value: boolean) => {
                    if (this.gallerySettings !== null && value === this.readMode.cropBordersContinuous) return
                    this.setCropBordersContinuous(value)
                  },
                })
              }
            }
            if (this.settingShown(CONTINUOUS_MODE_SETTING_KEYS[3], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(CONTINUOUS_MODE_SETTING_KEYS.slice(0, 3))) ListRowDivider()
              ReaderSettingOption({ settingKey: CONTINUOUS_MODE_SETTING_KEYS[3], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_crop_strength'),
                  trailingText: this.cropStrengthLabel(true),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.CropStrengthMenu(true, select)
                  },
                  isEnabled: this.readMode.cropBordersContinuous,
                })
              }
            }
            this.WebtoonOption(true, favoritesOnly)
            this.WebtoonOption(false, favoritesOnly)
            this.PageGapOption(true, CONTINUOUS_MODE_SETTING_KEYS, 6, favoritesOnly)
          }
        }
      }
    }
  }

  @Builder
  private ModeSettingsListItems(favoritesOnly: boolean = false) {
    if (!favoritesOnly && this.gallerySettings !== null) {
      ListItem() { ReaderPresetPanel({ gallery: this.gallerySettings }) }
    }
    if (!favoritesOnly || this.hasFavorite(LAYOUT_SETTING_KEYS)) {
      ListItem() {
        Column({ space: ThemeConstants.SPACE_XS }) {
          SectionHeader({ title: $r('app.string.settings_reader_group_layout') })
          GroupedListSection({ inModal: this.sheetPresentation }) {
            if (this.settingShown(LAYOUT_SETTING_KEYS[0], favoritesOnly)) {
              ReaderSettingOption({ settingKey: LAYOUT_SETTING_KEYS[0], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_direction'),
                  trailingText: readerModeLabel(this.selectedMode()),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.DirMenu(select)
                  },
                })
              }
            }
          }
        }
      }
    }

    if (!this.sheetPresentation || !this.continuousModeSelected()) {
      this.PagedModeSettingsGroup(favoritesOnly)
    }
    if (!this.sheetPresentation || this.continuousModeSelected()) {
      this.ContinuousModeSettingsGroup(favoritesOnly)
    }
  }

  @Builder
  private IndicatorRow(option: ReaderIndicatorOption) {
    ConciseListRow({
      title: AppStrings.get(option.titleKey),
      subtitle: option.detailKey.length > 0 ? AppStrings.get(option.detailKey) : '',
      hasSwitch: true,
      checked: option.read(this.readMode),
      showChevron: false,
      action: () => {
        this.setIndicator(option, !option.read(this.readMode))
      },
      switchAction: (value: boolean) => {
        if (this.gallerySettings !== null && value === option.read(this.readMode)) return
        this.setIndicator(option, value)
      },
    })
  }

  @Builder
  private GeneralSettingsListItems(favoritesOnly: boolean = false) {
    if (!favoritesOnly || this.hasFavorite(DISPLAY_SETTING_KEYS)) {
      ListItem() {
        Column({ space: ThemeConstants.SPACE_XS }) {
          SectionHeader({ title: $r('app.string.settings_reader_group_display') })
          GroupedListSection({ inModal: this.sheetPresentation }) {
            if (this.settingShown(DISPLAY_SETTING_KEYS[0], favoritesOnly)) {
              ReaderSettingOption({ settingKey: DISPLAY_SETTING_KEYS[0], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_background'),
                  trailingText: this.backgroundModeLabel(),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.BackgroundMenu(select)
                  },
                })
              }
            }
            if (this.settingShown(DISPLAY_SETTING_KEYS[1], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(DISPLAY_SETTING_KEYS.slice(0, 1))) ListRowDivider()
              ReaderSettingOption({ settingKey: DISPLAY_SETTING_KEYS[1], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_image_scaling_quality'),
                  subtitle: $r('app.string.settings_reader_image_scaling_quality_hint'),
                  subtitleMaxLines: 3,
                  trailingText: this.imageScalingQualityLabel(),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.ImageScalingQualityMenu(select)
                  },
                })
              }
            }
            if (this.settingShown(DISPLAY_SETTING_KEYS[2], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(DISPLAY_SETTING_KEYS.slice(0, 2))) ListRowDivider()
              ReaderSettingOption({ settingKey: DISPLAY_SETTING_KEYS[2], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_fullscreen'),
                  hasSwitch: true,
                  checked: this.readMode.fullscreen,
                  showChevron: false,
                  action: () => {
                    this.setFullscreen(!this.readMode.fullscreen)
                  },
                  switchAction: (value: boolean) => {
                    if (this.gallerySettings !== null && value === this.readMode.fullscreen) return
                    this.setFullscreen(value)
                  },
                })
              }
            }
            if (this.settingShown(DISPLAY_SETTING_KEYS[3], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(DISPLAY_SETTING_KEYS.slice(0, 3))) ListRowDivider()
              ReaderSettingOption({ settingKey: DISPLAY_SETTING_KEYS[3], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_keep_screen_on'),
                  hasSwitch: true,
                  checked: this.readMode.keepScreenOn,
                  showChevron: false,
                  action: () => {
                    this.setKeepScreenOn(!this.readMode.keepScreenOn)
                  },
                  switchAction: (value: boolean) => {
                    if (this.gallerySettings !== null && value === this.readMode.keepScreenOn) return
                    this.setKeepScreenOn(value)
                  },
                })
              }
            }
            this.ReaderToggle(DISPLAY_SETTING_KEYS, 4, favoritesOnly, (): boolean => this.readMode.controlBlur,
              (value: boolean): void => {
                void ReadModeSettings.setControlBlur(this.context(), value, this.gallerySettings)
                  .catch((): void => { this.settingsSaveFailed() })
              })
          }
        }
      }
    }

    if (!favoritesOnly || this.hasFavorite(INDICATOR_SETTING_KEYS)) {
      ListItem() {
        Column({ space: ThemeConstants.SPACE_XS }) {
          SectionHeader({ title: $r('app.string.settings_reader_group_indicators') })
          GroupedListSection({ inModal: this.sheetPresentation }) {
            if (this.settingShown(INDICATOR_SETTING_KEYS[0], favoritesOnly)) {
              ReaderSettingOption({ settingKey: INDICATOR_SETTING_KEYS[0], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                this.IndicatorRow(READER_INDICATOR_OPTIONS[0])
              }
            }
            if (this.settingShown(INDICATOR_SETTING_KEYS[1], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(INDICATOR_SETTING_KEYS.slice(0, 1))) ListRowDivider()
              ReaderSettingOption({ settingKey: INDICATOR_SETTING_KEYS[1], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                this.IndicatorRow(READER_INDICATOR_OPTIONS[1])
              }
            }
            if (this.settingShown(INDICATOR_SETTING_KEYS[2], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(INDICATOR_SETTING_KEYS.slice(0, 2))) ListRowDivider()
              ReaderSettingOption({ settingKey: INDICATOR_SETTING_KEYS[2], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                this.IndicatorRow(READER_INDICATOR_OPTIONS[2])
              }
            }
            if (this.settingShown(INDICATOR_SETTING_KEYS[3], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(INDICATOR_SETTING_KEYS.slice(0, 3))) ListRowDivider()
              ReaderSettingOption({ settingKey: INDICATOR_SETTING_KEYS[3], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                this.IndicatorRow(READER_INDICATOR_OPTIONS[3])
              }
            }
          }
        }
      }
    }

    if (!favoritesOnly || this.hasFavorite(IMAGE_ENHANCEMENT_SETTING_KEYS)) {
      ListItem() {
        Column({ space: ThemeConstants.SPACE_XS }) {
          SectionHeader({ title: $r('app.string.settings_reader_group_image_enhancement') })
          GroupedListSection({ inModal: this.sheetPresentation }) {
            if (this.settingShown(IMAGE_ENHANCEMENT_SETTING_KEYS[0], favoritesOnly)) {
              ReaderSettingOption({ settingKey: IMAGE_ENHANCEMENT_SETTING_KEYS[0], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_super_resolution'),
                  hasSwitch: true,
                  checked: this.readMode.superResolutionEnabled,
                  isEnabled: this.installedSuperResolutionModels.length > 0,
                  showChevron: false,
                  action: () => {
                    if (this.installedSuperResolutionModels.length > 0) {
                      this.setSuperResolutionEnabled(!this.readMode.superResolutionEnabled)
                    }
                  },
                  switchAction: (value: boolean) => {
                    if (this.gallerySettings !== null && value === this.readMode.superResolutionEnabled) return
                    this.setSuperResolutionEnabled(value)
                  },
                })
              }
            }
            if (this.settingShown(IMAGE_ENHANCEMENT_SETTING_KEYS[1], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(IMAGE_ENHANCEMENT_SETTING_KEYS.slice(0, 1))) ListRowDivider()
              ReaderSettingOption({ settingKey: IMAGE_ENHANCEMENT_SETTING_KEYS[1], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_super_resolution_model'),
                  trailingText: this.superResolutionModelLabel(),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.SuperResolutionModelMenu(select)
                  },
                  isEnabled: this.installedSuperResolutionModels.length > 0,
                })
              }
            }
            if (this.settingShown(IMAGE_ENHANCEMENT_SETTING_KEYS[2], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(IMAGE_ENHANCEMENT_SETTING_KEYS.slice(0, 2))) ListRowDivider()
              ReaderSettingOption({ settingKey: IMAGE_ENHANCEMENT_SETTING_KEYS[2], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_super_resolution_models'),
                  action: () => {
                    this.openSuperResolutionModelManagement()
                  },
                })
              }
            }
            if (this.settingShown(IMAGE_ENHANCEMENT_SETTING_KEYS[3], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(IMAGE_ENHANCEMENT_SETTING_KEYS.slice(0, 3))) ListRowDivider()
              ReaderSettingOption({ settingKey: IMAGE_ENHANCEMENT_SETTING_KEYS[3], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_super_resolution_max_height'),
                  subtitle: $r('app.string.settings_reader_super_resolution_max_height_hint'),
                  subtitleMaxLines: 3,
                  trailingText: this.superResolutionMaxHeightLabel(),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.SuperResolutionMaxHeightMenu(select)
                  },
                  isEnabled: this.readMode.superResolutionEnabled &&
                    this.readMode.superResolutionModel !== ReaderSuperResolutionModel.NONE,
                })
              }
            }
            if (this.settingShown(IMAGE_ENHANCEMENT_SETTING_KEYS[4], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(IMAGE_ENHANCEMENT_SETTING_KEYS.slice(0, 4))) ListRowDivider()
              ReaderSettingOption({ settingKey: IMAGE_ENHANCEMENT_SETTING_KEYS[4], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_super_resolution_input_percent'),
                  subtitle: $r('app.string.settings_reader_super_resolution_input_percent_hint'),
                  subtitleMaxLines: 3,
                  trailingText: this.superResolutionInputLabel(this.readMode.superResolutionInputPercent),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.SuperResolutionInputMenu(select)
                  },
                })
              }
            }
          }
        }
      }
    }

    if (!favoritesOnly || this.hasFavorite(CONTROLS_SETTING_KEYS)) {
      ListItem() {
        Column({ space: ThemeConstants.SPACE_XS }) {
          SectionHeader({ title: $r('app.string.settings_reader_group_controls') })
          GroupedListSection({ inModal: this.sheetPresentation }) {
            if (this.settingShown(CONTROLS_SETTING_KEYS[0], favoritesOnly)) {
              ReaderSettingOption({ settingKey: CONTROLS_SETTING_KEYS[0], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_auto_page_interval'),
                  trailingText: this.autoPageLabel(),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.AutoPageMenu(select)
                  },
                })
              }
            }
            if (this.settingShown(CONTROLS_SETTING_KEYS[1], favoritesOnly)) {
              if (!favoritesOnly || this.hasFavorite(CONTROLS_SETTING_KEYS.slice(0, 1))) ListRowDivider()
              ReaderSettingOption({ settingKey: CONTROLS_SETTING_KEYS[1], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_volume_key'),
                  subtitle: $r('app.string.settings_reader_volume_key_hint'),
                  subtitleMaxLines: 3,
                  hasSwitch: true,
                  checked: this.readMode.volumeKeyTurn,
                  showChevron: false,
                  action: () => {
                    this.setVolumeKeyTurn(!this.readMode.volumeKeyTurn)
                  },
                  switchAction: (value: boolean) => {
                    if (this.gallerySettings !== null && value === this.readMode.volumeKeyTurn) return
                    this.setVolumeKeyTurn(value)
                  },
                })
              }
            }
            this.ReaderToggle(CONTROLS_SETTING_KEYS, 2, favoritesOnly, (): boolean => this.readMode.volumeKeyReverse,
              (value: boolean): void => {
                void ReadModeSettings.setVolumeKeyReverse(this.context(), value, this.gallerySettings)
                  .catch((): void => { this.settingsSaveFailed() })
              }, (): boolean => this.readMode.volumeKeyTurn)
            this.ReaderToggle(CONTROLS_SETTING_KEYS, 3, favoritesOnly, (): boolean => this.readMode.doubleTapZoomEnabled,
              (value: boolean): void => {
                void ReadModeSettings.setDoubleTapZoomEnabled(this.context(), value, this.gallerySettings)
                  .catch((): void => { this.settingsSaveFailed() })
              })
            this.ReaderChoice(CONTROLS_SETTING_KEYS, 4, favoritesOnly, [], (): number => this.readMode.doubleTapIntervalMs,
              (value: number): void => {
                void ReadModeSettings.setDoubleTapIntervalMs(this.context(), value, this.gallerySettings)
                  .catch((): void => { this.settingsSaveFailed() })
              })
            this.ReaderToggle(CONTROLS_SETTING_KEYS, 5, favoritesOnly, (): boolean => this.readMode.eyeGazePageTurnEnabled,
              (value: boolean): void => {
                void ReadModeSettings.setEyeGazePageTurnEnabled(this.context(), value, this.gallerySettings)
                  .catch((): void => { this.settingsSaveFailed() })
              })
            if (this.smartKeyAvailable) {
              this.ReaderToggle(CONTROLS_SETTING_KEYS, 6, favoritesOnly, (): boolean => this.readMode.smartKeyPageTurnEnabled,
                (value: boolean): void => {
                  void ReadModeSettings.setSmartKeyPageTurnEnabled(this.context(), value, this.gallerySettings)
                    .catch((): void => { this.settingsSaveFailed() })
                })
            }
          }
        }
      }
    }

    if (!favoritesOnly || this.hasFavorite(LOADING_SETTING_KEYS)) {
      ListItem() {
        Column({ space: ThemeConstants.SPACE_XS }) {
          SectionHeader({ title: $r('app.string.settings_reader_group_loading') })
          GroupedListSection({ inModal: this.sheetPresentation }) {
            if (this.settingShown(LOADING_SETTING_KEYS[0], favoritesOnly)) {
              ReaderSettingOption({ settingKey: LOADING_SETTING_KEYS[0], favoriteList: favoritesOnly,
                longPressEnabled: this.gallerySettings !== null,
                onFavorite: (value: string): void => { this.toggleFavorite(value) } }) {
                ConciseListRow({
                  title: $r('app.string.settings_reader_preload_pages'),
                  trailingText: this.preloadPageLabel(),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.PreloadPageMenu(select)
                  },
                })
              }
            }
            this.ReaderToggle(LOADING_SETTING_KEYS, 1, favoritesOnly, (): boolean => this.readMode.preloadWifiOnly,
              (value: boolean): void => {
                void ReadModeSettings.setPreloadWifiOnly(this.context(), value, this.gallerySettings)
                  .catch((): void => { this.settingsSaveFailed() })
              })
          }
        }
      }
    }
  }

  private settingShown(key: string, favoritesOnly: boolean): boolean {
    return !favoritesOnly || (this.gallerySettings?.favoriteKeys.includes(key) ?? false)
  }

  private hasFavorite(keys: string[]): boolean {
    const favorites = this.gallerySettings?.favoriteKeys ?? []
    return keys.some((key: string): boolean => favorites.includes(key))
  }

  private settingsSaveFailed(): void {
    this.getUIContext().getPromptAction().showToast({
      message: AppStrings.get('reader_setting_favorite_save_failed'),
    })
  }

  private toggleFavorite(key: string): void {
    const scope = this.gallerySettings
    if (scope === null) return
    void scope.toggleFavorite(this.context(), key).then((): void => {
      this.getUIContext().getPromptAction().showToast({ message: AppStrings.get(
        scope.favoriteKeys.includes(key) ? 'reader_setting_favorite_added' : 'reader_setting_favorite_removed') })
    }).catch((): void => { this.settingsSaveFailed() })
  }

  private async resetGallerySettings(): Promise<void> {
    const scope = this.gallerySettings
    if (scope === null || !scope.hasOverrides || this.resettingGallery) return
    this.resettingGallery = true
    try {
      await scope.reset(this.context())
      scope.display.preview = null
      await Promise.all([ReadModeSettings.restore(this.context(), scope), scope.display.load(this.context())])
    } catch (_) {
      this.settingsSaveFailed()
    } finally {
      this.resettingGallery = false
    }
  }

  @Builder
  private FavoriteSettingsItems() {
    if ((this.gallerySettings?.favoriteKeys.length ?? 0) === 0) {
      ListItem() {
        Text(AppStrings.get('reader_settings_favorites_empty'))
          .width('100%').textAlign(TextAlign.Center).fontColor(ThemeConstants.TEXT_SECONDARY)
          .padding({ top: ThemeConstants.SPACE_LG, bottom: ThemeConstants.SPACE_LG })
      }
    } else {
      this.ModeSettingsListItems(true)
      this.GeneralSettingsListItems(true)
      ListItem() { this.ReaderFilterControls(true) }
    }
    ListItem() {
      GroupedListSection({ inModal: this.sheetPresentation }) {
        ConciseListRow({
          title: AppStrings.get('reader_series_override_reset'),
          subtitle: AppStrings.get(this.gallerySettings?.hasOverrides ?
            'reader_series_override_different' : 'reader_series_override_inherited'),
          subtitleMaxLines: 2,
          showChevron: false,
          action: (): void => { void this.resetGallerySettings() },
        }).id('reader-use-global-settings')
      }
    }
  }

  @Builder
  private SettingsListItems() {
    ListItem() {
      GroupedListSection() {
        ConciseListRow({ title: AppStrings.get('reader_presets'),
          trailingText: this.presetCount < 0 ? '' : this.presetCount === 0 ?
            AppStrings.get('reader_preset_none') : String(this.presetCount),
          action: (): void => { this.stack.pushPathByName('ReaderPresets', null) } })
      }
    }
    this.ModeSettingsListItems()
    this.GeneralSettingsListItems()
  }

  @Builder
  private ReaderSettingsSheetPage() {
    ReaderSettingsTabs({
      modeItems: (): void => { this.ModeSettingsListItems() },
      generalItems: (): void => { this.GeneralSettingsListItems() },
      filterContent: (): void => { this.ReaderFilterControls() },
      favoriteItems: (): void => { this.FavoriteSettingsItems() },
      showFavorites: this.gallerySettings !== null,
      display: this.gallerySettings?.display ?? connectReaderDisplay(),
    })
  }

  @Builder
  private ReaderFilterControls(favoritesOnly: boolean = false) {
    ReaderDisplaySettingsContent({
      display: this.gallerySettings?.display ?? connectReaderDisplay(),
      inModal: this.sheetPresentation,
      favoriteKeys: favoritesOnly ? this.gallerySettings?.favoriteKeys ?? [] : null,
      favoritesEnabled: this.gallerySettings !== null,
      onFavorite: (key: string): void => { this.toggleFavorite(key) },
    })
  }

  @Builder
  private SuperResolutionModelsSheetPage() {
    ReaderSuperResolutionModelsPage({
      modal: true,
      manageFilesOnly: this.gallerySettings !== null,
      modalCloseIcon: $r('sys.media.ohos_ic_compnent_titlebar_back'),
      modalCloseIconStyle: IconStyleMode.NORMAL,
      closeAction: () => {
        this.closeSuperResolutionModelManagement()
      },
      modelsChanged: () => {
        this.refreshSuperResolutionModels()
      },
    })
  }

  @Builder
  private ReaderSettingsSheetPanel() {
    Stack() {
      Column() {
        this.ReaderSettingsSheetPage()
      }
      .width('100%')
      .height('100%')
      .translate({
        x: this.superResolutionModelsPanelShown ? -this.sheetPanelWidth : 0,
      })

      Column() {
        this.SuperResolutionModelsSheetPage()
      }
      .width('100%')
      .height('100%')
      .opacity(this.sheetPanelWidth > 0 ? 1 : 0)
      .translate({
        x: this.superResolutionModelsPanelShown ? 0 : this.sheetPanelWidth,
      })
    }
    .width('100%')
    .height('100%')
    .clip(true)
    .onAreaChange((_oldArea: Area, area: Area) => {
      this.sheetPanelWidth = area.width as number
    })
  }

  build() {
    if (this.sheetPresentation) {
      this.ReaderSettingsSheetPanel()
    } else {
      HdsNavDestination() {
        SecondaryListScaffold({
          scroller: this.scroller,
          bottomPadding: ThemeConstants.SPACE_XL,
          alwaysEnableEdgeSpring: true,
        }) {
          this.SettingsListItems()
        }
      }
      .titleBar(immersiveTitleBar(AppStrings.get('settings_reader')))
      .hideBackButton(this.navStackHolder.isSplitMode && this.isFirstSecondaryDestination)
      .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
      .onReady((context: NavDestinationContext) => {
        this.refreshFirstSecondaryDestination(context.pathStack)
      })
      .onWillShow(() => {
        this.refreshFirstSecondaryDestination(this.stack)
        // Re-read when returning from management, including after deleting the last preset.
        void ReaderLayoutPresets.list(this.context()).then((items: ReaderLayoutPreset[]): void => {
          this.presetCount = items.length
        }).catch((): void => { this.presetCount = -1 })
        this.refreshSuperResolutionModels()
      })
    }
  }
}


@ComponentV2
struct ReaderWebtoonSlider {
  @Require @Param title: Resource
  @Require @Param value: number
  @Require @Param min: number
  @Require @Param step: number
  @Event onCommit: (value: number) => void = () => {}
  @Local private preview: number = -1

  @Monitor('value')
  private syncValue(): void {
    this.preview = -1
  }

  build() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Row() {
        Text(this.title).fontColor(ThemeConstants.TEXT_PRIMARY)
        Blank()
        Text(`${this.preview < 0 ? this.value : this.preview}%`).fontColor(ThemeConstants.TEXT_SECONDARY)
      }.width('100%')
      Slider({ value: this.preview < 0 ? this.value : this.preview, min: this.min, max: 100,
        step: this.step, style: SliderStyle.InSet })
        .width('100%')
        .trackColor($r('app.color.reader_filter_slider_track'))
        .selectedColor(ThemeConstants.BRAND_PRIMARY)
        .onChange((value: number, mode: SliderChangeMode): void => {
          this.preview = value
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
            this.preview = -1
            if (value !== this.value) this.onCommit(value)
          }
        })
    }.padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG, top: ThemeConstants.SPACE_SM })
  }
}
