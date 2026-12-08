import { ColorMetrics, LengthMetrics, SegmentButtonV2ItemOptions, SegmentButtonV2Items, TabSegmentButtonV2,
  uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'
import { ThemeConstants } from '../theme/ThemeConstants'
import { SegmentButtonTheme } from '../theme/SegmentButtonTheme'

/** Default backplate height for NextE segmented controls; items settle 4 vp inside it. */
export const NEXT_E_SEGMENT_CONTROL_HEIGHT: number = 44

export function nexteSegmentItemMinHeight(controlHeight: number): number {
  // Budget the 4 vp inset inside the control height and still allow larger text to grow.
  return controlHeight - 2 * ThemeConstants.SPACE_XS
}

/** Settled selection contrast (Koma): a soft fill under the label instead of the native solid token. */
export function nexteSegmentSelectedBackground(effectiveDark: boolean): ColorMetrics {
  return effectiveDark ? ColorMetrics.rgba(255, 255, 255, 31 / 255) : ColorMetrics.rgba(0, 0, 0, 31 / 255)
}

/**
 * The shared segmented control for all sheet/list/title-bar switchers. Callers pass
 * ThemeDisplayState.effectiveDark so the build depends on the current theme and every ColorMetrics here
 * re-resolves after a dark/light switch (SegmentButtonTheme's tracked pattern). immersiveTitle mounts the
 * native immersive material with the interactive touch highlight when the control sits in an HDS title slot.
 */
@ComponentV2
export struct NextESegmentedControl {
  @Param labels: string[] = []
  @Param selectedIndex: number = 0
  @Param controlHeight: number = NEXT_E_SEGMENT_CONTROL_HEIGHT
  @Param controlWidth: number | ResourceStr = '100%'
  @Param effectiveDark: boolean = false
  @Param immersiveTitle: boolean = false
  @Event select: (index: number) => void = (_index: number) => {}

  @Computed
  private get titleMaterial(): uiMaterial.Material | undefined {
    if (!this.immersiveTitle) return undefined
    if (deviceInfo.apiAvailable('26.0.0')) {
      if (uiMaterial.isImmersiveMaterialSupported()) {
        return new uiMaterial.ImmersiveMaterial({
          style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
          colorInvert: true,
          interactive: true,
          lightEffect: { color: $r('sys.color.interactive_click') },
        })
      }
    }
    return undefined
  }

  private items(): SegmentButtonV2Items {
    const itemOptions: SegmentButtonV2ItemOptions[] = []
    this.labels.forEach((label: string): void => {
      const item: SegmentButtonV2ItemOptions = { text: label }
      itemOptions.push(item)
    })
    return new SegmentButtonV2Items(itemOptions)
  }

  build() {
    TabSegmentButtonV2({
      items: this.items(),
      selectedIndex: this.selectedIndex,
      // The material already settles the drag. Use the system's default selection animation there.
      enableStateAnimation: this.titleMaterial === undefined,
      itemFontSize: LengthMetrics.vp(ThemeConstants.FONT_SIZE_BODY),
      itemSelectedFontSize: LengthMetrics.vp(ThemeConstants.FONT_SIZE_BODY),
      itemFontWeight: FontWeight.Medium,
      itemSelectedFontWeight: FontWeight.Medium,
      itemFontColor: SegmentButtonTheme.itemFont(this.effectiveDark),
      itemSelectedFontColor: ColorMetrics.resourceColor(ThemeConstants.BRAND_PRIMARY),
      buttonBackgroundColor: SegmentButtonTheme.tabButtonBackground(this.effectiveDark),
      itemSelectedBackgroundColor: nexteSegmentSelectedBackground(this.effectiveDark),
      buttonPadding: LengthMetrics.vp(ThemeConstants.SPACE_XS),
      itemMinHeight: LengthMetrics.vp(nexteSegmentItemMinHeight(this.controlHeight)),
      itemPadding: {
        top: LengthMetrics.vp(ThemeConstants.SPACE_XS),
        bottom: LengthMetrics.vp(ThemeConstants.SPACE_XS),
        start: LengthMetrics.vp(ThemeConstants.SPACE_MD),
        end: LengthMetrics.vp(ThemeConstants.SPACE_MD),
      },
      // Selection changes cover both taps and completed native drags. Existing
      // callers still receive their original tap callback, including reselects.
      $selectedIndex: this.immersiveTitle ? (index: number): void => { this.select(index) } : undefined,
      onItemClicked: this.immersiveTitle ? undefined : (index: number): void => { this.select(index) },
      backgroundSystemMaterial: this.titleMaterial,
    })
      .width(this.controlWidth)
      .constraintSize({ minHeight: this.controlHeight })
      .padding({
        left: ThemeConstants.SPACE_XS,
        right: ThemeConstants.SPACE_XS,
        top: ThemeConstants.SPACE_XS,
        bottom: ThemeConstants.SPACE_XS,
      })
  }
}
