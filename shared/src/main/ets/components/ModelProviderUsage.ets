import { appDateTime } from '../i18n/AppDateTime'
import { AppStrings } from '../i18n/AppStrings'
import { QuotaLine, quotaUsedPercent } from '../services/LlmQuota'
import { ThemeConstants } from '../theme/ThemeConstants'
import { GroupedListSection } from './GroupedListSection'
import { ListRowDivider } from './ListRowDivider'
import {
  quotaCachedErrorPrefix,
  quotaErrorFullKey,
  quotaResetText,
  quotaTimestampText,
} from './ModelProviderTime'

// Keep each reset next to its own meter. Ticking the label must never poll the provider.
@ComponentV2
export struct ModelProviderUsage {
  @Param lines: QuotaLine[] = []
  @Param updatedAt: number = 0
  @Param plan: string = ''
  @Param errorCode: string = ''
  @Param inModal: boolean = false
  @Param refreshing: boolean = false
  @Event refresh: () => void = () => {}

  @Local private now: number = Date.now()
  private tick: number = -1

  private updateClock(visible: boolean): void {
    clearInterval(this.tick)
    this.tick = -1
    if (!visible) {
      return
    }
    this.now = Date.now()
    this.tick = setInterval((): void => {
      this.now = Date.now()
    }, 15000)
  }

  aboutToDisappear(): void {
    this.updateClock(false)
  }

  // Keep reactive text directly inside Text nodes; passing primitives to @Builder freezes them by value.
  @Builder
  private Metric(line: QuotaLine) {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Row({ space: ThemeConstants.SPACE_MD }) {
        Text(AppStrings.get('llm_quota_' + line.label))
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor($r('sys.color.font_primary'))
          .layoutWeight(1)
        Text(quotaUsedPercent(line) === undefined
          ? line.value
          : AppStrings.format('llm_quota_used', `${quotaUsedPercent(line)}%`))
          .fontSize(line.label === 'balance' ? ThemeConstants.FONT_SIZE_TITLE : ThemeConstants.FONT_SIZE_BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.font_primary'))
          .textAlign(TextAlign.End)
          .constraintSize({ maxWidth: '60%' })
      }.width('100%')
      if (quotaUsedPercent(line) !== undefined) {
        Progress({ value: quotaUsedPercent(line) ?? 0, total: 100, type: ProgressType.Linear })
          .width('100%')
          .height(4)
          .color(ThemeConstants.BRAND_PRIMARY)
          .backgroundColor($r('sys.color.comp_background_tertiary'))
      }
      if (line.reset > 0) {
        Text(quotaResetText(line.reset, this.now))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_secondary'))
          .width('100%')
      }
      if (line.cachedAt !== undefined && line.cachedAt > 0) {
        Text(AppStrings.format('llm_quota_cached', appDateTime(line.cachedAt)))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_secondary'))
          .width('100%')
      }
    }.width('100%').padding(ThemeConstants.SPACE_MD)
  }

  build() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Row() {
        Text(AppStrings.get('llm_quota_action') + (this.plan.length > 0 ? ' · ' + this.plan : ''))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_secondary'))
          .layoutWeight(1)
        Text(AppStrings.get(this.refreshing ? 'llm_quota_refreshing' : 'llm_quota_refresh'))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor(ThemeConstants.BRAND_PRIMARY)
          .opacity(this.refreshing ? 0.5 : 1)
          .onClick(() => {
            if (!this.refreshing) {
              this.refresh()
            }
          })
      }
      .width('100%')
      .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })

      GroupedListSection({ inModal: this.inModal }) {
        if (this.lines.length > 0) {
          ForEach(this.lines, (line: QuotaLine, index: number) => {
            if (index > 0) {
              ListRowDivider()
            }
            this.Metric(line)
          }, (line: QuotaLine, index: number): string => index.toString() + JSON.stringify(line))
        } else if (this.errorCode.length > 0) {
          Row() {
            Text(AppStrings.get(quotaErrorFullKey(this.errorCode)))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor($r('sys.color.font_secondary'))
              .width('100%')
          }.width('100%').padding(ThemeConstants.SPACE_MD)
        } else {
          Row() {
            LoadingProgress().width(24).height(24)
          }.width('100%').justifyContent(FlexAlign.Center).padding(ThemeConstants.SPACE_MD)
        }
      }
      if (this.lines.length > 0 && this.updatedAt > 0) {
        // Keep cached failure on one line in the same slot; keep normal success as one Text node.
        if (this.errorCode.length > 0) {
          Row({ space: ThemeConstants.SPACE_XS }) {
            Text(quotaCachedErrorPrefix(this.errorCode))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor($r('sys.color.font_secondary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .flexShrink(1)
            Text(quotaTimestampText(this.updatedAt, this.now))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor($r('sys.color.font_secondary'))
              .maxLines(1)
              .flexShrink(0)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
        } else {
          Text(AppStrings.format('llm_quota_updated', appDateTime(this.updatedAt)))
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor($r('sys.color.font_secondary'))
            .width('100%')
            .maxLines(1)
            .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
        }
      }
    }
    .width('100%')
    .onVisibleAreaChange([0], (visible: boolean) => {
      this.updateClock(visible)
    })
  }
}
