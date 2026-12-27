import { ThemeConstants } from '../theme/ThemeConstants'

/**
 * Group header above a GroupedListSection (ported from V2Next). V2Next routed the title
 * through a LanguageState read to re-render on in-app locale override; NextE has no such
 * override yet, so the title renders directly ($r resources already track the system locale).
 */
@ComponentV2
export struct SectionHeader {
  @Param title: ResourceStr = ''
  @Param actionLabel?: ResourceStr = undefined
  @Param actionEnabled: boolean = true
  @Event action: () => void = () => {}

  @Builder
  private Title(weight: number) {
    Text(this.title)
      .fontSize(ThemeConstants.FONT_SIZE_LIST_ITEM)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('sys.color.font_secondary'))
      .padding({
        left: ThemeConstants.SPACE_SM,
        right: ThemeConstants.SPACE_SM,
        top: ThemeConstants.SPACE_XS,
        bottom: ThemeConstants.SPACE_XS,
      })
      .width('100%')
      .layoutWeight(weight)
  }

  build() {
    if (this.actionLabel !== undefined) {
      Row() {
        this.Title(1)
        Button(this.actionLabel, { controlSize: ControlSize.SMALL, buttonStyle: ButtonStyleMode.TEXTUAL })
          .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM })
          .fontSize(ThemeConstants.FONT_SIZE_LIST_ITEM)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.BRAND_PRIMARY)
          .enabled(this.actionEnabled)
          .onClick(() => { this.action() })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    } else {
      this.Title(0)
    }
  }
}
