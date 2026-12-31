import { common } from '@kit.AbilityKit'
import { AppStrings, ConciseListRow, ReaderGallerySettings, SettingsCheckedMenuItem,
  ReadModeState, ReadModeSettings } from 'shared'

const SCALE_OPTIONS: string[] = ['reader_scale_fit', 'reader_scale_fill', 'reader_scale_width',
  'reader_scale_height', 'reader_scale_original', 'reader_scale_smart']
const START_OPTIONS: string[] = ['reader_zoom_auto', 'reader_zoom_left', 'reader_zoom_right', 'reader_zoom_center']
const DOUBLE_TAP_INTERVALS: number[] = [150, 200, 250, 300, 400, 500]

// 同 Koma ReaderScaleRow，菜单、行和再次点击都直接读当前阅读状态。
// 书内恢复跟随全局会回填同一对象，不缓存初次展开时的值。
@ComponentV2
export struct ReaderPreferenceRow {
  @Require @Param setting: string
  @Require @Param preferences: ReadModeState
  @Param gallery: ReaderGallerySettings | null = null
  @Event onFailure: () => void = () => {}

  private current(): number {
    if (this.setting === 'reader_image_scale_type') return this.preferences.imageScaleType
    if (this.setting === 'reader_zoom_start') return this.preferences.zoomStart
    return this.preferences.doubleTapIntervalMs
  }

  private options(): string[] {
    return this.setting === 'reader_zoom_start' ? START_OPTIONS : SCALE_OPTIONS
  }

  private values(): number[] {
    if (this.setting === 'reader_double_tap_interval_title') return DOUBLE_TAP_INTERVALS
    return this.options().map((_label: string, index: number): number => index + 1)
  }

  private label(value: number): string {
    if (this.setting === 'reader_double_tap_interval_title') return value.toString() + ' ms'
    return AppStrings.get(this.options()[value - 1])
  }

  private available(): boolean {
    return this.setting !== 'settings_row_reader_volume_key_behavior_title' || this.preferences.volumeKeyTurn
  }

  private checked(): boolean {
    switch (this.setting) {
      case 'reader_control_blur': return this.preferences.controlBlur
      case 'settings_row_reader_volume_key_behavior_title': return this.preferences.volumeKeyReverse
      case 'reader_double_tap_zoom_title': return this.preferences.doubleTapZoomEnabled
      case 'reader_image_long_press_menu_title': return this.preferences.imageLongPressEnabled
      case 'settings_row_reader_eye_gaze_page_turn_title': return this.preferences.eyeGazePageTurnEnabled
      case 'settings_row_reader_smart_key_title': return this.preferences.smartKeyPageTurnEnabled
      case 'reader_preload_wifi_title': return this.preferences.preloadWifiOnly
      default: return false
    }
  }

  private detail(): string {
    switch (this.setting) {
      case 'reader_image_long_press_menu_title':
        return AppStrings.get('reader_image_long_press_menu_detail')
      case 'settings_row_reader_eye_gaze_page_turn_title':
        return AppStrings.get('settings_row_reader_eye_gaze_page_turn_detail')
      case 'settings_row_reader_smart_key_title':
        return AppStrings.get('settings_row_reader_smart_key_detail')
      case 'reader_preload_wifi_title':
        return AppStrings.get('reader_preload_wifi_detail')
      default: return ''
    }
  }

  private async choose(value: number): Promise<void> {
    if (this.current() === value) return
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    try {
      switch (this.setting) {
        case 'reader_image_scale_type':
          await ReadModeSettings.setImageScaleType(context, value, this.gallery)
          break
        case 'reader_zoom_start':
          await ReadModeSettings.setZoomStart(context, value, this.gallery)
          break
        case 'reader_double_tap_interval_title':
          await ReadModeSettings.setDoubleTapIntervalMs(context, value, this.gallery)
          break
      }
    } catch {
      this.onFailure()
    }
  }

  private async toggle(value: boolean): Promise<void> {
    if (!this.available() || this.checked() === value) return
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    try {
      switch (this.setting) {
        case 'reader_control_blur':
          await ReadModeSettings.setControlBlur(context, value, this.gallery)
          break
        case 'settings_row_reader_volume_key_behavior_title':
          await ReadModeSettings.setVolumeKeyReverse(context, value, this.gallery)
          break
        case 'reader_double_tap_zoom_title':
          await ReadModeSettings.setDoubleTapZoomEnabled(context, value, this.gallery)
          break
        case 'reader_image_long_press_menu_title':
          await ReadModeSettings.setImageLongPressEnabled(context, value, this.gallery)
          break
        case 'settings_row_reader_eye_gaze_page_turn_title':
          await ReadModeSettings.setEyeGazePageTurnEnabled(context, value, this.gallery)
          break
        case 'settings_row_reader_smart_key_title':
          await ReadModeSettings.setSmartKeyPageTurnEnabled(context, value, this.gallery)
          break
        case 'reader_preload_wifi_title':
          await ReadModeSettings.setPreloadWifiOnly(context, value, this.gallery)
          break
      }
    } catch {
      this.onFailure()
    }
  }

  @Builder
  private Options(select: (action: () => void) => void) {
    Menu() {
      ForEach(this.values(), (value: number) => {
        SettingsCheckedMenuItem({
          label: this.label(value),
          selected: this.current() === value,
          selectAction: (): void => { select((): void => { void this.choose(value) }) },
        })
      }, (value: number): string => value.toString())
    }
  }

  build() {
    if (this.setting === 'reader_image_scale_type' || this.setting === 'reader_zoom_start' ||
      this.setting === 'reader_double_tap_interval_title') {
      ConciseListRow({
        title: AppStrings.get(this.setting),
        trailingText: this.label(this.current()),
        trailingDropdown: true,
        dropdownMenuEnabled: true,
        dropdownMenuBuilder: (select: (action: () => void) => void): void => { this.Options(select) },
      })
    } else {
      ConciseListRow({
        title: AppStrings.get(this.setting),
        subtitle: this.detail(),
        subtitleMaxLines: 3,
        hasSwitch: true,
        checked: this.checked(),
        isEnabled: this.available(),
        showChevron: false,
        action: (): void => { void this.toggle(!this.checked()) },
        switchAction: (value: boolean): void => { void this.toggle(value) },
      })
    }
  }
}
