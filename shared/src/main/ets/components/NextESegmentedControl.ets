import { ColorMetrics, LengthMetrics, SegmentButtonV2ItemOptions, SegmentButtonV2Items, TabSegmentButtonV2,
  uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'
import { ThemeConstants } from '../theme/ThemeConstants'

// Budget Koma's slider inset within the single-line backplate height, so the extra
// inset doesn't make the backplate taller. Larger text can still grow.
const SEGMENT_ITEM_MIN_HEIGHT: number = ThemeConstants.SEGMENT_CONTROL_HEIGHT - 2 * ThemeConstants.SPACE_XS

/**
 * Shared segmented control for NextE switchers, copied from Koma's KomaSegmentedControl:
 * settled selection fill (Koma's koma_segment_selected alphas), brand selected label, native
 * tokens elsewhere, theme re-resolution, and in immersive title slots the native immersive
 * material with interactive touch highlight. Title-slot placement belongs to the caller.
 */
@ComponentV2
export struct NextESegmentedControl {
  @Param labels: string[] = []
  @Param selectedIndex: number = 0
  @Param controlWidth: number | ResourceStr = '100%'
  @Param outerPadding: number = ThemeConstants.SPACE_XS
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

  @Builder
  private Segment() {
    TabSegmentButtonV2({
      items: this.items(),
      selectedIndex: this.selectedIndex,
      // The material already settles the drag. Use the system's default selection animation there.
      enableStateAnimation: this.titleMaterial === undefined,
      itemFontSize: LengthMetrics.vp(ThemeConstants.FONT_SIZE_BODY),
      itemSelectedFontSize: LengthMetrics.vp(ThemeConstants.FONT_SIZE_BODY),
      itemFontWeight: FontWeight.Medium,
      itemSelectedFontWeight: FontWeight.Medium,
      itemSelectedFontColor: ColorMetrics.resourceColor(ThemeConstants.BRAND_PRIMARY),
      itemSelectedBackgroundColor: nexteSegmentSelectedBackground(this.effectiveDark),
      buttonPadding: LengthMetrics.vp(ThemeConstants.SPACE_XS),
      itemMinHeight: LengthMetrics.vp(SEGMENT_ITEM_MIN_HEIGHT),
      itemPadding: {
        top: LengthMetrics.vp(ThemeConstants.SPACE_XS),
        bottom: LengthMetrics.vp(ThemeConstants.SPACE_XS),
        start: LengthMetrics.vp(ThemeConstants.SPACE_MD),
        end: LengthMetrics.vp(ThemeConstants.SPACE_MD),
      },
      // Flush page selection separately so the native thumb keeps its next tap animation after a drag.
      $selectedIndex: this.immersiveTitle ? (index: number): void => {
        this.getUIContext().animateToImmediately({ duration: 0 }, (): void => { this.select(index) })
      } : undefined,
      // Non-title controls still receive tap callbacks, including reselects.
      onItemClicked: this.immersiveTitle ? undefined : (index: number): void => { this.select(index) },
      backgroundSystemMaterial: this.titleMaterial,
    })
      .width(this.controlWidth)
      .constraintSize({ minHeight: ThemeConstants.SEGMENT_CONTROL_HEIGHT })
      .padding(this.outerPadding)
  }

  build() {
    // HDS can keep a title slot mounted across theme changes while the native control caches its
    // ColorMetrics. Recreate only the segment so the new palette lands, same as Koma's control.
    ForEach([this.effectiveDark], (_dark: boolean): void => {
      this.Segment()
    }, (dark: boolean): string => dark.toString())
  }
}

// Koma's koma_segment_selected resource alphas (#10000000 light, #14FFFFFF dark). NextE dark mode
// is app-state driven (effectiveDark) and the shared HAR has no dark-qualified color resources, so
// the same values are resolved from the effective app theme.
const SEGMENT_SELECTED_ALPHA_LIGHT: number = 0x10 / 255
const SEGMENT_SELECTED_ALPHA_DARK: number = 0x14 / 255

/** Settled selection contrast copied from Koma's koma_segment_selected resource. */
export function nexteSegmentSelectedBackground(effectiveDark: boolean): ColorMetrics {
  return effectiveDark
    ? ColorMetrics.rgba(255, 255, 255, SEGMENT_SELECTED_ALPHA_DARK)
    : ColorMetrics.rgba(0, 0, 0, SEGMENT_SELECTED_ALPHA_LIGHT)
}
