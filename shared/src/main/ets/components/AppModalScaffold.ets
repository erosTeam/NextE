import { ContentSidePadding, CutoutRect, viewportFromArea } from '../utils/ContentCutout'
import { deviceInfo } from '@kit.BasicServicesKit'
import { BottomBuilderParams, HdsNavigation, HdsNavigationTitleMode, IconStyleMode, ScrollEffectType, BlurStrategy, hdsMaterial } from '@kit.UIDesignKit'
import { ThemeConstants } from '../theme/ThemeConstants'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { AppPrompt } from '../utils/AppPrompt'

@ComponentV2
export struct AppModalScaffold {
  @Provider('nexte.modal.groupedCards') private modalGroupedCards: boolean = true
  @BuilderParam content: () => void
  @Param title: ResourceStr = ''
  @Param titleBottom?: BottomBuilderParams = undefined
  @Param enableComponentSafeArea: boolean = true
  @Param contentBackgroundColor: ResourceColor = $r('sys.color.ohos_id_color_sub_background')
  @Param contentHorizontalPadding: number = ThemeConstants.SPACE_MD
  @Param closeInMenu: boolean = false
  @Param closeIcon: Resource = $r('sys.symbol.xmark')
  @Param closeIconStyle: IconStyleMode = IconStyleMode.SMALL
  @Param footerReserveHeight: number = 0
  @Param contentOwnsScrolling: boolean = false
  @Param expandable: boolean = false
  private sheetHeightPx: number = 0
  @Local private allowExpansion: boolean = false
  @Param scroller: Scroller = new Scroller()
  @Param showFooterActionOne: boolean = false
  @Param footerActionOneIcon: Resource = $r('sys.symbol.checkmark')
  @Param footerActionOneText: ResourceStr = ''
  @Param footerActionOneColor: ResourceColor = $r('sys.color.font_secondary')
  @Param footerActionOneEnabled: boolean = true
  @Param showFooterActionTwo: boolean = false
  @Param footerActionTwoIcon: Resource = $r('sys.symbol.checkmark')
  @Param footerActionTwoText: ResourceStr = ''
  @Param footerActionTwoColor: ResourceColor = $r('sys.color.font_secondary')
  @Param footerActionTwoEnabled: boolean = true
  @Param showFooterActionThree: boolean = false
  @Param footerActionThreeIcon: Resource = $r('sys.symbol.checkmark')
  @Param footerActionThreeText: ResourceStr = ''
  @Param footerActionThreeColor: ResourceColor = $r('sys.color.font_secondary')
  @Param footerActionThreeEnabled: boolean = true
  @Param confirmIcon: Resource = $r('sys.symbol.checkmark')
  @Param confirmText: ResourceStr = ''
  @Param showConfirmAction: boolean = true
  @Param confirmEnabled: boolean = true
  @Param confirmLoading: boolean = false
  @Param secondaryIcon: Resource = $r('sys.symbol.trash')
  @Param secondaryText: ResourceStr = ''
  @Param showSecondaryAction: boolean = false
  @Param secondaryEnabled: boolean = true
  @Event closeAction?: () => void
  @Event secondaryAction?: () => void
  @Event confirmAction?: () => void
  @Event footerActionOne?: () => void
  @Event footerActionTwo?: () => void
  @Event footerActionThree?: () => void
  layout: LayoutSafeAreaState = connectLayoutSafeArea()

  @Local private bodyViewport: CutoutRect | undefined = undefined
  @Local private footerViewport: CutoutRect | undefined = undefined

  private contentSides(): ContentSidePadding {
    // The native sheet sets the modal bounds and its vertical safe area.
    return this.bodyViewport ? this.layout.sidePadding(this.contentHorizontalPadding, this.bodyViewport, false) :
      { left: this.contentHorizontalPadding, right: this.contentHorizontalPadding }
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      HdsNavigation() {
        if (this.contentOwnsScrolling) {
          Column() {
            this.content()
          }
          .height('100%')
          .width('100%')
          .padding(this.contentSides())
          .onAreaChange((_old: Area, area: Area) => { this.bodyViewport = viewportFromArea(area) })
        } else {
          List({ space: ThemeConstants.SPACE_SM, scroller: this.scroller }) {
            this.content()
            ListItem() {
              Column() {
                Blank()
                  .height(this.layout.bottomAvoidHeight + ThemeConstants.SPACE_MD + this.footerReserveHeight)
              }
              .width('100%')
            }
          }
          .height('100%')
          .width('100%')
          .padding(this.contentSides())
          .onAreaChange((_old: Area, area: Area) => { this.bodyViewport = viewportFromArea(area) })
          .scrollBar(BarState.Off)
          // Keep outgoing rows visible beneath the native HDS title gradient.
          .clip(false)
          .cachedCount(3, true)
          .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
          .nestedScroll({
            // Hand off upward drags only while the sheet can expand. At full height the
            // list must spring under the HDS title without pulling the title off screen.
            scrollForward: this.allowExpansion ?
              NestedScrollMode.SELF_FIRST : NestedScrollMode.SELF_ONLY,
            scrollBackward: NestedScrollMode.SELF_FIRST,
          })
        }
      }
      .titleBar({
        enableComponentSafeArea: this.enableComponentSafeArea,
        // Keep the first row sharp at rest. HDS fades in the gradient
        // as content scrolls under the title.
        style: {
          systemMaterialEffect: deviceInfo.apiAvailable('6.1.0') ? {
            materialType: hdsMaterial.MaterialType.ADAPTIVE,
            materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE,
          } : undefined,
          blurStrategy: BlurStrategy.ENABLE,
          scrollEffectOpts: {
            enableScrollEffect: true,
            scrollEffectType: ScrollEffectType.GRADIENT_BLUR,
          },
        },
        content: {
          bottomBuilder: this.titleBottom,
          title: {
            mainTitle: this.title,
          },
          subIcon: this.closeInMenu ? undefined : {
            content: {
              label: 'modal_close',
              icon: this.closeIcon,
              isEnabled: !this.confirmLoading,
              type: this.closeIconStyle,
              action: () => {
                if (this.closeAction) {
                  this.closeAction()
                }
              },
            },
          },
          menu: {
            value: this.closeInMenu ? [{
              content: {
                label: 'modal_close',
                icon: this.closeIcon,
                isEnabled: !this.confirmLoading,
                type: this.closeIconStyle,
                action: () => {
                  if (this.closeAction) {
                    this.closeAction()
                  }
                },
              },
            }] : this.showSecondaryAction && this.showConfirmAction ? [{
              content: {
                label: this.secondaryText,
                icon: this.secondaryIcon,
                isEnabled: this.secondaryEnabled && !this.confirmLoading,
                type: IconStyleMode.SMALL,
                action: () => {
                  if (this.secondaryAction) {
                    this.secondaryAction()
                  }
                },
              },
            }, {
              content: {
                label: this.confirmText,
                icon: this.confirmIcon,
                isEnabled: this.confirmEnabled && !this.confirmLoading,
                type: IconStyleMode.SMALL,
                action: () => {
                  if (this.confirmAction) {
                    this.confirmAction()
                  }
                },
              },
            }] : this.showSecondaryAction ? [{
              content: {
                label: this.secondaryText,
                icon: this.secondaryIcon,
                isEnabled: this.secondaryEnabled && !this.confirmLoading,
                type: IconStyleMode.SMALL,
                action: () => {
                  if (this.secondaryAction) {
                    this.secondaryAction()
                  }
                },
              },
            }] : this.showConfirmAction ? [{
              content: {
                label: this.confirmText,
                icon: this.confirmIcon,
                isEnabled: this.confirmEnabled && !this.confirmLoading,
                type: IconStyleMode.SMALL,
                action: () => {
                  if (this.confirmAction) {
                    this.confirmAction()
                  }
                },
              },
            }] : [],
            maxCount: this.actionCount(),
          },
        },
      })
      .titleMode(HdsNavigationTitleMode.MODAL)
      .bindToScrollable([this.scroller])
      .height('100%')
      .width('100%')

      if (this.hasFooterActions()) {
        Column() {
          Row({ space: ThemeConstants.SPACE_SM }) {
            if (this.showFooterActionOne) {
              this.FooterAction(this.footerActionOneText, this.footerActionOneIcon,
                this.footerActionOneColor, this.footerActionOneEnabled, () => {
                  if (this.footerActionOne) {
                    this.footerActionOne()
                  }
                })
            }
            if (this.showFooterActionTwo) {
              this.FooterAction(this.footerActionTwoText, this.footerActionTwoIcon,
                this.footerActionTwoColor, this.footerActionTwoEnabled, () => {
                  if (this.footerActionTwo) {
                    this.footerActionTwo()
                  }
                })
            }
            if (this.showFooterActionThree) {
              this.FooterAction(this.footerActionThreeText, this.footerActionThreeIcon,
                this.footerActionThreeColor, this.footerActionThreeEnabled, () => {
                  if (this.footerActionThree) {
                    this.footerActionThree()
                  }
                })
            }
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
        }
        .width('100%')
        .padding({
          left: ThemeConstants.SPACE_MD + (this.footerViewport ? this.layout.sidePadding(0, this.footerViewport).left : 0),
          right: ThemeConstants.SPACE_MD + (this.footerViewport ? this.layout.sidePadding(0, this.footerViewport).right : 0),
          top: ThemeConstants.SPACE_SM,
          bottom: this.layout.bottomAvoidHeight + ThemeConstants.SPACE_MD,
        })
        .onAreaChange((_old: Area, area: Area) => { this.footerViewport = viewportFromArea(area) })
        .backgroundColor(AppPrompt.modalContentBackgroundColor(this.contentBackgroundColor))
      }
    }
    .width('100%')
    .height('100%')
    .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
      if (this.expandable) this.sheetHeightPx = this.getUIContext().vp2px(Number(size.height))
    })
    .onTouch((event: TouchEvent): void => {
      if (!this.expandable || event.type !== TouchType.Down) return
      // CONTINUOUS resizes during the drag. Switching ownership halfway cancels expansion.
      // Sample the 60% MEDIUM detent once per gesture, allowing one pixel for rounding.
      this.allowExpansion = this.sheetHeightPx <= this.layout.mainWindowHeightPx * 0.6 + 1
    })
    .backgroundColor(AppPrompt.modalContentBackgroundColor(this.contentBackgroundColor))
  }

  private hasFooterActions(): boolean {
    return this.showFooterActionOne || this.showFooterActionTwo || this.showFooterActionThree
  }

  @Builder
  private FooterAction(label: ResourceStr, icon: Resource, tint: ResourceColor, enabled: boolean, action: () => void) {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Button({ type: ButtonType.Circle, stateEffect: true }) {
        SymbolGlyph(icon)
          .fontSize(ThemeConstants.SYMBOL_SIZE_ROW)
          .fontColor([tint])
      }
      .buttonStyle(ButtonStyleMode.NORMAL)
      .width(44)
      .height(44)
      .enabled(enabled)
      .onClick(action)

      Text(label)
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor(tint)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .alignItems(HorizontalAlign.Center)
  }

  private actionCount(): number {
    let count: number = 0
    if (this.closeInMenu) {
      count++
    }
    if (this.showSecondaryAction) {
      count++
    }
    if (this.showConfirmAction) {
      count++
    }
    return count
  }
}
