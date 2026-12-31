import { uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'
import { appMotion, MotionPolicy } from '../state/MotionSettings'
import { connectImmersiveMaterialSettings, ImmersiveMaterialSettingsState } from '../state/ImmersiveMaterialSettingsState'
import { ImmersiveMaterialSettings } from '../settings/ImmersiveMaterialSettings'
import { ThemeConstants } from '../theme/ThemeConstants'

export function bookmarkFeedback(): AnimateParam {
  return { duration: MotionPolicy.animated() ? appMotion().duration(200) : 0, curve: Curve.EaseInOut }
}

export function bookmarkTransition(): TransitionEffect {
  return MotionPolicy.animated() ? TransitionEffect.OPACITY.animation(bookmarkFeedback()) : TransitionEffect.IDENTITY
}

const TOOLBAR_TRANSITION_MS = 180
const LABEL_GAP = 2
const COUNT_WIDTH = ThemeConstants.READER_TOOLBAR_COUNT_WIDTH

export const SELECTION_TOOLBAR_CLEARANCE = ThemeConstants.TITLE_BAR_HEIGHT + ThemeConstants.SPACE_SM

export interface ReaderSelectionToolbarAction {
  id: string
  icon: Resource
  label: string
  accessibilityText: string
  enabled: boolean
  onClick: () => void
  primary?: boolean
}

@ComponentV2
export struct ReaderSelectionToolbar {
  @Param actions: ReaderSelectionToolbarAction[] = []
  @Param countText: string = ''
  // The optional visual pair shares one localized accessibility announcement.
  @Param countValue: string = ''
  @Param countCaption: string = ''
  // Sheet controls share the gallery's feedback clock, including motion off.
  @Param sheetFeedback: boolean = false
  @Param bottomInset: number = 0
  @Param contentColor: ResourceColor = ThemeConstants.TEXT_PRIMARY
  @Param disabledContentColor: ResourceColor = ThemeConstants.TEXT_TERTIARY
  @Param fallbackSurfaceColor?: ResourceColor = undefined

  @Param blurEnabled: boolean = true
  @Param availableWidth: number = 0
  @Local private preference: ImmersiveMaterialSettingsState = connectImmersiveMaterialSettings()

  @Computed
  private get barWidth(): number {
    const width = ThemeConstants.readerToolbarWidth(this.actions.length, this.countText ? COUNT_WIDTH : 0)
    return this.availableWidth > 0 ? Math.min(this.availableWidth, width) : width
  }

  @Computed
  private get actionsById(): Map<string, ReaderSelectionToolbarAction> {
    const actions = new Map<string, ReaderSelectionToolbarAction>()
    this.actions.forEach((action: ReaderSelectionToolbarAction): void => { actions.set(action.id, action) })
    return actions
  }

  private bottomMargin(): number {
    return this.bottomInset + ThemeConstants.SPACE_SM
  }

  @Computed
  private get material(): uiMaterial.Material | undefined {
    if (deviceInfo.apiAvailable('26.0.0')) {
      // KomaSelectionToolbar (e19bd66c0, 3b3a9494c) leaves inversion and shadow
      // unspecified. Share only NextE's grade mapping, not its chip options.
      const style = ImmersiveMaterialSettings.systemMaterialStyle(this.preference.level, uiMaterial.ImmersiveStyle.THIN)
      return new uiMaterial.ImmersiveMaterial({ style: style, interactive: true, lightEffect: { color: Color.White } })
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

  private actionColor(id: string): ResourceColor {
    const action = this.actionsById.get(id)
    if (!action?.enabled) return this.disabledContentColor
    return action.primary ? ThemeConstants.BRAND_PRIMARY : this.contentColor
  }

  @Builder
  private Action(id: string) {
    if (this.actionsById.has(id)) {
      Button({ type: ButtonType.Capsule, stateEffect: false }) {
        Column({ space: LABEL_GAP }) {
          SymbolGlyph(this.actionsById.get(id)!.icon).fontSize(ThemeConstants.FONT_SIZE_H2)
            .fontColor([this.actionColor(id)])
          Text(this.actionsById.get(id)!.label)
            .fontSize(this.countText ? ThemeConstants.FONT_SIZE_TINY : ThemeConstants.FONT_SIZE_TAG)
            .fontColor(this.actionColor(id))
            .textAlign(TextAlign.Center)
            .maxLines(this.countText ? 2 : 1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }.justifyContent(FlexAlign.Center)
      }
      .id(this.actionsById.get(id)!.id)
      .layoutWeight(1)
      .height(ThemeConstants.TITLE_BAR_HEIGHT)
      .padding({ left: ThemeConstants.SPACE_XS, right: ThemeConstants.SPACE_XS })
      .buttonStyle(ButtonStyleMode.NORMAL)
      .backgroundColor(Color.Transparent)
      .accessibilityText(this.actionsById.get(id)!.accessibilityText)
      .enabled(this.actionsById.get(id)!.enabled)
      .onClick((): void => {
        const action = this.actionsById.get(id)
        if (action?.enabled) action.onClick()
      })
    }
  }

  @Builder
  private Controls() {
    Row() {
      if (this.countText) {
        Column({ space: LABEL_GAP }) {
          // Keep the adjacent glyph's line box. Long values still fit as
          // a single native text run instead of shrinking each digit.
          Stack() {
            if (this.countFits()) {
              Row() {
                ForEach(this.places(), (place: number) => {
                  Stack() {
                    ForEach([this.countValue.charAt(this.countValue.length - place - 1)], (digit: string) => {
                      Text(digit).fontSize(ThemeConstants.FONT_SIZE_H2).fontWeight(FontWeight.Medium)
                        .fontColor(this.contentColor).maxLines(1)
                        .transition(MotionPolicy.animated() ? TransitionEffect.asymmetric(
                          TransitionEffect.translate({ y: '-100%' }), TransitionEffect.translate({ y: '100%' })) :
                          TransitionEffect.IDENTITY)
                    }, (digit: string): string => digit)
                  }.clip(true).transition(MotionPolicy.animated() ? TransitionEffect.OPACITY : TransitionEffect.IDENTITY)
                }, (place: number): string => place.toString())
              }
            } else {
              ForEach([this.countValue], (count: string): void => {
                Text(count).width('100%').textAlign(TextAlign.Center).maxLines(1)
                  .height(`${ThemeConstants.FONT_SIZE_H2}fp`).lineHeight(`${ThemeConstants.FONT_SIZE_H2}fp`)
                  .textVerticalAlign(TextVerticalAlign.CENTER)
                  .minFontSize(ThemeConstants.FONT_SIZE_BODY).maxFontSize(ThemeConstants.FONT_SIZE_H2)
                  .fontSize(ThemeConstants.FONT_SIZE_H2).fontWeight(FontWeight.Medium).fontColor(this.contentColor)
                  .transition(TransitionEffect.OPACITY)
              }, (count: string): string => count)
            }
          }.height(`${ThemeConstants.FONT_SIZE_H2}fp`).width('100%').clip(true).accessibilityLevel('no-hide-descendants')
          Text(this.countCaption)
            .fontSize(ThemeConstants.FONT_SIZE_TINY).fontColor(ThemeConstants.TEXT_SECONDARY)
            .maxLines(2).textAlign(TextAlign.Center).accessibilityLevel('no')
        }.width(COUNT_WIDTH).height(ThemeConstants.TITLE_BAR_HEIGHT)
          .justifyContent(FlexAlign.Center)
          .padding({ left: ThemeConstants.SPACE_XS, right: ThemeConstants.SPACE_XS })
          .accessibilityGroup(true).accessibilityLevel('yes').accessibilityText(this.countText)
      }
      ForEach(this.actions, (action: ReaderSelectionToolbarAction) => { this.Action(action.id) },
        (action: ReaderSelectionToolbarAction): string => action.id)
    }.width(this.barWidth).height(ThemeConstants.TITLE_BAR_HEIGHT)
      .padding({ left: ThemeConstants.READER_TOOLBAR_INSET, right: ThemeConstants.READER_TOOLBAR_INSET })
      .justifyContent(FlexAlign.Center)
  }

  private places(): number[] {
    return Array.from(this.countValue, (_digit: string, index: number): number => this.countValue.length - index - 1)
  }

  @Builder
  private Toolbar(immersive: boolean) {
    Stack({ alignContent: Alignment.Bottom }) {
      if (immersive) {
        if (deviceInfo.apiAvailable('26.0.0')) {
          // The full-size native host paints the shadow and handles material
          // feedback. Only the pill underneath stops touches reaching the list.
          Row() {}
            .width(this.barWidth)
            .height(ThemeConstants.TITLE_BAR_HEIGHT)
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
          .backgroundColor(this.fallbackSurfaceColor ?? (!this.blurEnabled ? $r('app.color.reader_floating_fill') : undefined))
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
    .transition(this.sheetFeedback || !MotionPolicy.animated() ? bookmarkTransition() : TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: ThemeConstants.SPACE_SM }))
      .animation({ duration: appMotion().duration(TOOLBAR_TRANSITION_MS), curve: Curve.EaseOut }))
  }

  private countFits(): boolean {
    const ui = this.getUIContext()
    const width = ui.getMeasureUtils().measureText({ textContent: this.countValue,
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
