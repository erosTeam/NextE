import {
  AppSearchField,
  AppStrings,
  DiagnosticLogger,
  DownloadViewState,
  DownloadViewType,
  DOWNLOAD_SELECTOR_BAR_HEIGHT,
  NextESegmentedControl,
  ThemeDisplayState,
  ThemeConstants,
  connectDownloadView,
  connectThemeDisplay,
} from 'shared'
import { DownloadPinnedTaskGroupHeader } from 'download'

/**
 * Downloads tab type switcher pinned in the HDS title bar. Mirrors eros_fe's navigation-bar
 * CupertinoSlidingSegmentedControl and keeps queue type navigation out of the scrolling queue body.
 */
@ComponentV2
export struct DownloadTypeBar {
  @Local private downloadView: DownloadViewState = connectDownloadView();
  @Local private themeDisplay: ThemeDisplayState = connectThemeDisplay();

  private updateHdsSelectorBoundary(area: Area): void {
    this.downloadView.hdsSelectorBottomY = (area.globalPosition.y as number) + (area.height as number)
  }

  build() {
    if (this.downloadView.searchActive) {
      Row({ space: ThemeConstants.SPACE_SM }) {
        AppSearchField({
          text: this.downloadView.searchText,
          placeholder: $r('app.string.download_search_placeholder'),
          autoFocus: true,
          useSystemMaterial: true,
          onTextChange: (value: string) => {
            this.downloadView.searchText = value
          },
          onSubmit: (value: string) => {
            this.downloadView.searchText = value
          },
        })
          .enabled(!this.downloadView.selectionMode && !this.downloadView.batchBusy)
          .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .alignItems(VerticalAlign.Center)
      .padding({
        top: ThemeConstants.SPACE_XS,
        bottom: ThemeConstants.SPACE_XS,
        left: ThemeConstants.SPACE_MD,
        right: ThemeConstants.SPACE_MD,
      })
      .onAreaChange((_oldValue: Area, newValue: Area) => {
        this.updateHdsSelectorBoundary(newValue)
      })
    } else {
      Row() {
        NextESegmentedControl({
          labels: this.segmentLabels(),
          selectedIndex: this.selectedIndex(),
          controlHeight: DOWNLOAD_SELECTOR_BAR_HEIGHT - 2 * ThemeConstants.SPACE_XS,
          controlWidth: ThemeConstants.COMPACT_SEGMENT_BUTTON_WIDTH,
          effectiveDark: this.themeDisplay.effectiveDark,
          // Same fixed HDS title slot Koma puts its immersive segments in: the switcher stays
          // above the scrolling queue and the system supplies the title material.
          immersiveTitle: true,
          select: (index: number): void => {
            this.setSelectedIndex(index)
          },
        })
          .enabled(!this.downloadView.batchBusy)
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .padding({
        top: ThemeConstants.SPACE_XS,
        bottom: ThemeConstants.SPACE_XS,
        left: ThemeConstants.SPACE_SM,
        right: ThemeConstants.SPACE_SM,
      })
      .onAreaChange((_oldValue: Area, newValue: Area) => {
        this.updateHdsSelectorBoundary(newValue)
      })
    }
  }

  private selectedIndex(): number {
    return this.downloadView.viewType === DownloadViewType.ARCHIVER ? 1 : 0
  }

  private segmentLabels(): string[] {
    return [AppStrings.get('tab_gallery'), AppStrings.get('download_archiver')]
  }

  private setSelectedIndex(index: number): void {
    const next: string = index === 1 ? DownloadViewType.ARCHIVER : DownloadViewType.GALLERY
    if (this.downloadView.viewType === next) {
      return
    }
    this.downloadView.viewType = next
    DiagnosticLogger.info('download', 'download_type_switch', `type=${next}`)
  }
}

@Builder
export function DownloadTypeBarCCBuilder(_arg: Object) {
  DownloadTypeBar()
}

/**
 * Single HDS bottomBuilder for download navigation and the crossed queue-group mirror. The HDS
 * owner is Index, so the queue page signals only a stable group enum through DownloadViewState.
 */
@ComponentV2
export struct DownloadTitleBar {
  @Local private downloadView: DownloadViewState = connectDownloadView()

  build() {
    Column() {
      DownloadTypeBar()
        .width('100%')
        .height(DOWNLOAD_SELECTOR_BAR_HEIGHT)
      if (this.downloadView.pinnedGroupVisible) {
        DownloadPinnedTaskGroupHeader()
          .width('100%')
      }
    }
    .width('100%')
    .height('100%')
  }
}

@Builder
export function DownloadTitleBarCCBuilder(_arg: Object) {
  DownloadTitleBar()
}
