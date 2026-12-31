import { connectThemeDisplay, ThemeDisplayState } from '../state/AppearanceState'
import { ColorMetrics, uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'
import { appMotion, MotionPolicy } from '../state/MotionSettings'
import { ImmersiveMaterialSettings } from '../settings/ImmersiveMaterialSettings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { AppStrings } from '../i18n/AppStrings'

export function bookmarkFeedback(): AnimateParam {
  return { duration: MotionPolicy.animated() ? appMotion().duration(200) : 0, curve: Curve.EaseInOut }
}

export function bookmarkTransition(): TransitionEffect {
  return MotionPolicy.animated() ? TransitionEffect.OPACITY.animation(bookmarkFeedback()) : TransitionEffect.IDENTITY
}

function linearChannel(channel: number): number {
  const value = channel / 255
  return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4)
}

function luminance(color: ColorMetrics): number {
  return 0.2126 * linearChannel(color.red) + 0.7152 * linearChannel(color.green) + 0.0722 * linearChannel(color.blue)
}

const LABEL_GAP = 2
const COUNT_WIDTH = ThemeConstants.READER_TOOLBAR_COUNT_WIDTH

export const SELECTION_TOOLBAR_CLEARANCE = ThemeConstants.TITLE_BAR_HEIGHT + ThemeConstants.SPACE_SM

// KomaSelectionToolbar (3b3a9494c) restricted to the three bookmark actions.
// The sheet reaches the gesture bar. Use the same inset for paint, input and scroll clearance.
@ComponentV2
export struct BookmarkSelectionToolbar {
  @Local private theme: ThemeDisplayState = connectThemeDisplay()
  @Param bottomInset: number = 0
  @Param busy: boolean = false
  @Param count: number = 0
  @Param total: number = 0
  @Param countText: string = ''
  @Param blurEnabled: boolean = true
  @Param availableWidth: number = ThemeConstants.readerToolbarWidth(3, COUNT_WIDTH)
  @Event toggleAll: () => void = () => {}
  @Event removeSelected: () => void = () => {}
  @Event done: () => void = () => {}

  @Computed
  private get barWidth(): number {
    return Math.min(ThemeConstants.readerToolbarWidth(3, COUNT_WIDTH), this.availableWidth)
  }

  @Computed
  private get digits(): string {
    return String(this.count)
  }

  private bottomMargin(): number {
    return this.bottomInset + ThemeConstants.SPACE_SM
  }

  @Computed
  private get material(): uiMaterial.Material | undefined {
    if (deviceInfo.apiAvailable('26.0.0')) {
      return ImmersiveMaterialSettings.systemMaterial(ImmersiveMaterialSettings.LEVEL_ADAPTIVE,
        uiMaterial.ImmersiveStyle.THICK, true)
    }
    return undefined
  }

  private floatingStyle(): FloatingTabBarStyle {
    const width = this.barWidth
    return {
      barWidth: { smallBarWidth: width, mediumBarWidth: width, largeBarWidth: width },
      barBottomMargin: this.bottomMargin(),
      // The toolbar needs the native backplate without a tab-content fade.
      maskColor: Color.Transparent,
      systemMaterial: this.material,
    }
  }

  private toolbarTouchRegion(): Rectangle {
    const height = ThemeConstants.TITLE_BAR_HEIGHT
    return {
      x: `calc(50% - ${this.barWidth / 2}vp)`,
      y: `calc(100% - ${this.bottomMargin() + height}vp)`,
      width: this.barWidth,
      height,
    }
  }

  private label(id: string): string {
    if (id === 'all') return AppStrings.get(this.count === this.total ? 'download_deselect_all' : 'download_select_all')
    return AppStrings.get(id === 'delete' ? 'common_delete' : 'page_bookmark_done')
  }

  // The tabs still own the floating shadow and gestures. Bound the bleed
  // through the whole pill, including when its two halves straddle ink and paper.
  @Computed
  private get surface(): ResourceColor {
    const bg = ColorMetrics.resourceColor(ThemeConstants.BG_PRIMARY)
    return ColorMetrics.rgba(bg.red, bg.green, bg.blue, this.blurEnabled ? 0.82 : 1).color
  }

  @Computed
  private get doneColor(): ResourceColor {
    const accent = ThemeConstants.BRAND_PRIMARY
    const dark = this.theme.effectiveDark
    const foreground = ColorMetrics.resourceColor(ThemeConstants.TEXT_PRIMARY)
    const base = ColorMetrics.resourceColor(accent)
    // Keep the brand hue. Allow for a bright or dark page underneath the
    // small label instead of sampling one empty area on a particular phone.
    const backdrop = foreground.blendColor(ColorMetrics.resourceColor(this.surface))
    const limit = luminance(backdrop) + 0.05
    for (let i = 0; i < 20; i++) {
      const color = base.blendColor(ColorMetrics.rgba(foreground.red, foreground.green, foreground.blue, i / 20))
      const light = luminance(color) + 0.05
      if ((dark ? light / limit : limit / light) >= 5) return i === 0 ? accent : color.color
    }
    return ThemeConstants.TEXT_PRIMARY
  }

  private ink(id: string): ResourceColor {
    if (id === 'delete' && !this.count) return ThemeConstants.TEXT_SECONDARY
    return id === 'done' ? this.doneColor : ThemeConstants.TEXT_PRIMARY
  }

  @Builder
  private Action(id: string, icon: Resource) {
    Button({ type: ButtonType.Capsule, stateEffect: false }) {
      Column({ space: LABEL_GAP }) {
        SymbolGlyph(icon).fontSize(ThemeConstants.FONT_SIZE_H2).fontColor([this.ink(id)])
        Text(this.label(id)).fontSize(ThemeConstants.FONT_SIZE_TINY).fontColor(this.ink(id))
          .textAlign(TextAlign.Center).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.justifyContent(FlexAlign.Center)
    }
    .id('page-bookmark-' + id).layoutWeight(1).height(ThemeConstants.TITLE_BAR_HEIGHT)
    .padding({ left: ThemeConstants.SPACE_XS, right: ThemeConstants.SPACE_XS })
    .buttonStyle(ButtonStyleMode.NORMAL).backgroundColor(Color.Transparent)
    .accessibilityText(this.label(id)).enabled(!this.busy && (id !== 'delete' || this.count > 0))
    .onClick((): void => {
      if (id === 'all') this.toggleAll()
      else if (id === 'done') this.done()
      else if (this.count > 0) this.removeSelected()
    })
  }

  private places(): number[] {
    return Array.from(this.digits, (_digit: string, index: number): number => this.digits.length - index - 1)
  }

  @Builder
  private Controls() {
    Row() {
      Column({ space: LABEL_GAP }) {
        // Keep the adjacent glyph's line box. Long values still fit as
        // a single native text run instead of shrinking each digit.
        Stack() {
          if (this.countFits()) {
            Row() {
              ForEach(this.places(), (place: number) => {
                Stack() {
                  ForEach([this.digits.charAt(this.digits.length - place - 1)], (digit: string) => {
                    Text(digit).fontSize(ThemeConstants.FONT_SIZE_H2).fontWeight(FontWeight.Medium)
                      .fontColor(ThemeConstants.TEXT_PRIMARY).maxLines(1)
                      .transition(MotionPolicy.animated() ? TransitionEffect.asymmetric(
                        TransitionEffect.translate({ y: '-100%' }), TransitionEffect.translate({ y: '100%' })) :
                        TransitionEffect.IDENTITY)
                  }, (digit: string): string => digit)
                }.clip(true).transition(bookmarkTransition())
              }, (place: number): string => place.toString())
            }
          } else {
            ForEach([this.digits], (count: string): void => {
              Text(count).width('100%').textAlign(TextAlign.Center).maxLines(1)
                .height(`${ThemeConstants.FONT_SIZE_H2}fp`).lineHeight(`${ThemeConstants.FONT_SIZE_H2}fp`)
                .textVerticalAlign(TextVerticalAlign.CENTER)
                .minFontSize(ThemeConstants.FONT_SIZE_BODY).maxFontSize(ThemeConstants.FONT_SIZE_H2)
                .fontSize(ThemeConstants.FONT_SIZE_H2).fontWeight(FontWeight.Medium).fontColor(ThemeConstants.TEXT_PRIMARY)
                .transition(TransitionEffect.OPACITY)
            }, (count: string): string => count)
          }
        }.height(`${ThemeConstants.FONT_SIZE_H2}fp`).width('100%').clip(true).accessibilityLevel('no-hide-descendants')
        Text(AppStrings.get('page_bookmark_selected_caption'))
          .fontSize(ThemeConstants.FONT_SIZE_TINY).fontColor(ThemeConstants.TEXT_SECONDARY)
          .maxLines(2).textAlign(TextAlign.Center).accessibilityLevel('no')
      }.width(COUNT_WIDTH).height(ThemeConstants.TITLE_BAR_HEIGHT)
        .justifyContent(FlexAlign.Center)
        .padding({ left: ThemeConstants.SPACE_XS, right: ThemeConstants.SPACE_XS })
        .accessibilityGroup(true).accessibilityLevel('yes').accessibilityText(this.countText)
      this.Action('all', $r('sys.symbol.checkmark_circle'))
      this.Action('delete', $r('sys.symbol.trash'))
      this.Action('done', $r('sys.symbol.checkmark'))
    }.width(this.barWidth).height(ThemeConstants.TITLE_BAR_HEIGHT)
      .padding({ left: ThemeConstants.READER_TOOLBAR_INSET, right: ThemeConstants.READER_TOOLBAR_INSET })
  }

  @Builder
  private Toolbar(immersive: boolean) {
    Stack({ alignContent: Alignment.Bottom }) {
      if (immersive) {
        if (deviceInfo.apiAvailable('26.0.0')) {
          // The full-size native host paints the shadow and handles material
          // feedback. Only the pill underneath stops touches reaching the list.
          // The native tab item clips its builder to the inner rectangle.
          // Tint the pill-sized touch surface behind the material instead.
          Row() {}
            .width(this.barWidth)
            .height(ThemeConstants.TITLE_BAR_HEIGHT)
            .borderRadius(ThemeConstants.RADIUS_ROUND).backgroundColor(this.surface)
            .margin({ bottom: this.bottomMargin() })
            .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
            .onTouch((event: TouchEvent): void => { event.stopPropagation() })
          Tabs({ barPosition: BarPosition.End }) {
            TabContent() {}.tabBar(this.Controls())
          }
          .width('100%')
          .height('100%')
          .scrollable(false)
          .barHeight(ThemeConstants.TITLE_BAR_HEIGHT)
          .barOverlap(true)
          .barFloatingStyle(this.floatingStyle())
          .responseRegion(this.toolbarTouchRegion())
          .hitTestBehavior(HitTestMode.Transparent)
        }
      } else {
        Row() {
          Row() { this.Controls() }
          .borderRadius(ThemeConstants.RADIUS_ROUND)
          .backgroundBlurStyle(!this.blurEnabled ? BlurStyle.NONE : BlurStyle.COMPONENT_THICK)
          .backgroundColor(this.surface)
          .shadow(ShadowStyle.OUTER_DEFAULT_MD)
        }
        .width(this.barWidth)
        .margin({ bottom: this.bottomMargin() })
        // Include the pill's empty padding in its input surface.
        .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
        .onTouch((event: TouchEvent): void => { event.stopPropagation() })
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
    .transition(bookmarkTransition())
  }

  private countFits(): boolean {
    const ui = this.getUIContext()
    const width = ui.getMeasureUtils().measureText({ textContent: this.digits,
      fontSize: `${ThemeConstants.FONT_SIZE_H2}fp`, fontWeight: FontWeight.Medium })
    return ui.px2vp(width) <= COUNT_WIDTH - 2 * ThemeConstants.SPACE_XS
  }

  private canUseImmersiveMaterial(): boolean {
    if (deviceInfo.apiAvailable('26.0.0')) return uiMaterial.isImmersiveMaterialSupported()
    return false
  }

  build() {
    this.Toolbar(this.blurEnabled && this.canUseImmersiveMaterial())
  }
}
