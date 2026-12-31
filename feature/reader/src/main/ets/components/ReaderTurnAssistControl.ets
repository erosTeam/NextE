import { readerMenuOptions, ReaderSubmenuMaterial } from './ReaderMenuOptions'
import { SymbolGlyphModifier } from '@kit.ArkUI'
import { ThemeConstants } from 'shared'

const GAZE_SYMBOL: Resource = $r('sys.symbol.eye_viewfinder')

export type ReaderTurnAssist = 'off' | 'auto' | 'scroll' | 'gaze'
export const READER_AUTO_SCROLL_SPEEDS: number[] = [36, 66, 108]
const READER_AUTO_SCROLL_SPEED_LABELS: Resource[] = [$r('app.string.reader_auto_scroll_slow'),
  $r('app.string.reader_auto_scroll_normal'), $r('app.string.reader_auto_scroll_fast')]

/** The existing clock slot: opening is passive, and tapping the checked item returns to manual paging. */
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
  private readonly menuColor: ResourceColor = $r('sys.color.font_primary')

  private choose(mode: 'auto' | 'scroll' | 'gaze'): void {
    this.onSelect(this.mode === mode ? 'off' : mode)
    this.menuShown = false
  }

  @Builder
  private ScrollSpeedMenu() {
    Menu() {
      ForEach(READER_AUTO_SCROLL_SPEEDS, (speed: number, index: number) => {
        MenuItem({ content: READER_AUTO_SCROLL_SPEED_LABELS[index],
          symbolEndIcon: this.scrollSpeed === speed ?
            new SymbolGlyphModifier($r('sys.symbol.checkmark')).fontColor([this.menuColor]) : undefined })
          .onClick((): void => { this.onScrollSpeed(speed); this.menuShown = false })
      }, (speed: number): string => speed.toString())
    }.fontColor(this.menuColor).attributeModifier(new ReaderSubmenuMaterial(this.blurEnabled))
  }

  @Builder
  private TurnAssistMenu() {
    Menu() {
      MenuItem({ content: $r('app.string.reader_turn_assist_auto'),
        symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.clock')),
        symbolEndIcon: this.mode === 'auto' ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
        .enabled(this.autoAvailable || this.mode === 'auto').onClick((): void => { this.choose('auto') })
      if (this.scrollAvailable) {
        MenuItem({ content: this.mode === 'scroll' ? $r('app.string.reader_auto_scroll_pause') : $r('app.string.reader_auto_scroll_start'),
          symbolEndIcon: this.mode === 'scroll' ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick((): void => { this.choose('scroll') })
        MenuItem({ content: $r('app.string.reader_auto_scroll_speed'), builder: this.ScrollSpeedMenu })
      }
      MenuItem({ content: $r('app.string.settings_row_reader_eye_gaze_page_turn_title'),
        symbolStartIcon: new SymbolGlyphModifier(GAZE_SYMBOL),
        symbolEndIcon: this.mode === 'gaze' ? new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
        .enabled(this.gazeAvailable || this.mode === 'gaze').onClick((): void => { this.choose('gaze') })
    // The speed list uses the same native stack as the reader's other
    // submenus so it does not cover the end of the parent labels.
    }.fontColor(this.menuColor).subMenuExpandingMode(SubMenuExpandingMode.STACK_EXPAND)
  }

  build() {
    Button({ type: ButtonType.Circle, stateEffect: true }) {
      SymbolGlyph(this.gazeTracking ? GAZE_SYMBOL : $r('sys.symbol.clock')).fontSize(22)
        .fontColor([this.mode === 'auto' || this.mode === 'scroll' || this.gazeTracking ? ThemeConstants.BRAND_PRIMARY : Color.White])
    }
    .width(44).height(44).backgroundColor(Color.Transparent)
    .id('nexte-reader-turn-assist')
    .enabled(this.controlEnabled)
    .accessibilityText(this.mode === 'gaze' ? $r('app.string.settings_row_reader_eye_gaze_page_turn_title') :
      this.mode === 'auto' ? $r('app.string.reader_turn_assist_auto') : this.mode === 'scroll' ?
        $r('app.string.reader_auto_scroll_pause') : $r('app.string.reader_turn_assist'))
    .onClick((): void => {
      this.menuShown = true
    })
    .bindMenu(this.menuShown, this.TurnAssistMenu, readerMenuOptions({
      placement: Placement.TopRight,
      aboutToAppear: (): void => { this.onMenuVisible(true) },
      onDisappear: (): void => { this.menuShown = false; this.onMenuVisible(false) },
    }, this.blurEnabled))
  }
}
