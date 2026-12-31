import { SymbolGlyphModifier } from '@kit.ArkUI'
import { ThemeConstants } from 'shared'
import { readerMenuOptions, readerMenuTextColor, ReaderSubmenuMaterial } from './ReaderMenuOptions'

type AssistMode = 'auto' | 'scroll' | 'gaze'
export type ReaderTurnAssist = 'off' | AssistMode

export const READER_AUTO_SCROLL_SPEEDS: number[] = [36, 66, 108]
const SPEED_LABELS: Resource[] = [
  $r('app.string.reader_auto_scroll_slow'),
  $r('app.string.reader_auto_scroll_normal'),
  $r('app.string.reader_auto_scroll_fast'),
]
const CLOCK: Resource = $r('sys.symbol.clock')
const GAZE: Resource = $r('sys.symbol.eye_viewfinder')

@ComponentV2
export struct ReaderTurnAssistControl {
  @Param blurEnabled: boolean = true
  @Param mode: ReaderTurnAssist = 'off'
  @Param gazeTracking: boolean = false
  @Param controlEnabled: boolean = true
  @Param autoAvailable: boolean = true
  @Param scrollAvailable: boolean = false
  @Param scrollSpeed: number = 66
  @Param gazeAvailable: boolean = true
  @Event onSelect: (mode: ReaderTurnAssist) => void = () => {}
  @Event onScrollSpeed: (speed: number) => void = () => {}
  @Event onMenuVisible: (visible: boolean) => void = () => {}
  @Local private menuShown: boolean = false
  @Local private menuColor: ResourceColor = ThemeConstants.TEXT_PRIMARY

  private label(mode: ReaderTurnAssist): Resource {
    switch (mode) {
      case 'auto': return $r('app.string.reader_turn_assist_auto')
      case 'gaze': return $r('app.string.settings_row_reader_eye_gaze_page_turn_title')
      case 'scroll': return this.mode === 'scroll' ?
        $r('app.string.reader_auto_scroll_pause') : $r('app.string.reader_auto_scroll_start')
      default: return $r('app.string.reader_turn_assist')
    }
  }

  private available(mode: AssistMode): boolean {
    if (this.mode === mode) return true
    if (mode === 'auto') return this.autoAvailable
    if (mode === 'scroll') return this.scrollAvailable
    return this.gazeAvailable
  }

  private checkmark(selected: boolean): SymbolGlyphModifier | undefined {
    return selected ? new SymbolGlyphModifier($r('sys.symbol.checkmark')).fontColor([this.menuColor]) : undefined
  }

  // 与 Koma 一致，展开和调速都不启动翻页，再次选择已勾选的模式恢复手动。
  @Builder
  private AssistItem(mode: AssistMode, symbol?: Resource) {
    MenuItem({
      content: this.label(mode),
      symbolStartIcon: symbol ? new SymbolGlyphModifier(symbol) : undefined,
      symbolEndIcon: this.checkmark(this.mode === mode),
    })
      .enabled(this.available(mode))
      .onClick((): void => {
        if (this.available(mode)) this.onSelect(this.mode === mode ? 'off' : mode)
        this.menuShown = false
      })
  }

  @Builder
  private ScrollSpeedMenu() {
    Menu() {
      ForEach(READER_AUTO_SCROLL_SPEEDS, (speed: number, index: number) => {
        MenuItem({ content: SPEED_LABELS[index], symbolEndIcon: this.checkmark(this.scrollSpeed === speed) })
          .onClick((): void => {
            if (this.scrollAvailable) this.onScrollSpeed(speed)
            this.menuShown = false
          })
      }, (speed: number): string => speed.toString())
    }
    .fontColor(this.menuColor)
    .attributeModifier(new ReaderSubmenuMaterial(this.blurEnabled))
  }

  @Builder
  private TurnAssistMenu() {
    Menu() {
      this.AssistItem('auto', CLOCK)
      if (this.scrollAvailable) {
        this.AssistItem('scroll')
        MenuItem({ content: $r('app.string.reader_auto_scroll_speed'), builder: this.ScrollSpeedMenu })
      }
      this.AssistItem('gaze', GAZE)
    }
    .fontColor(this.menuColor)
    .subMenuExpandingMode(SubMenuExpandingMode.STACK_EXPAND)
  }

  build() {
    Button({ type: ButtonType.Circle, stateEffect: true }) {
      SymbolGlyph(this.gazeTracking ? GAZE : CLOCK)
        .fontSize(22)
        .fontColor([this.mode === 'auto' || this.mode === 'scroll' || this.gazeTracking ? ThemeConstants.BRAND_PRIMARY : Color.White])
    }
    .width(44)
    .height(44)
    .backgroundColor(Color.Transparent)
    .id('nexte-reader-turn-assist')
    .enabled(this.controlEnabled)
    .accessibilityText(this.label(this.mode))
    .onClick((): void => {
      this.menuColor = readerMenuTextColor(this.getUIContext(), this.blurEnabled)
      this.menuShown = true
    })
    .bindMenu(this.menuShown, this.TurnAssistMenu, readerMenuOptions({
      placement: Placement.TopRight,
      aboutToAppear: (): void => { this.onMenuVisible(true) },
      onDisappear: (): void => {
        this.menuShown = false
        this.onMenuVisible(false)
      },
    }, this.blurEnabled))
  }
}
