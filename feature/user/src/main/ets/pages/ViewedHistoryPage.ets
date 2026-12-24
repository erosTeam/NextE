import { common } from '@kit.AbilityKit'
import { ComponentContent, UIContext } from '@kit.ArkUI'
import { BottomBuilderShowType, HdsNavDestination } from '@kit.UIDesignKit'
import {
  AppStrings,
  CardEmptyState,
  EhGallery,
  GalleryDetailParams,
  GalleryDetailTransitionSourceSlot,
  GallerySimpleCard,
  LoadingFooter,
  NavStackHolder,
  PageErrorState,
  PageLoadingState,
  PullRefreshController,
  PullRefreshListScaffold,
  ThemeConstants,
  ViewedHistoryState,
  connectNavStack,
  connectViewedHistory,
  gallerySimpleReuseId,
  immersiveTitleBarOpts,
  GalleryDetailTransitionCoordinator,
  SwipeDeleteAction,
  GalleryListReorderState,
  connectGalleryListReorder,
  ReorderRect,
} from 'shared'
import {
  ViewedHistoryDayGroup,
  ViewedHistoryListRow,
  ViewedHistoryViewModel,
} from '../viewmodel/ViewedHistoryViewModel'
import {
  HISTORY_PINNED_DAY_HEADER_HEIGHT,
  HistoryPinnedDayHeaderCCBuilder,
  HistoryPinnedDayHeaderState,
  historyDayLabel,
  historyLocalDayStart,
} from '../components/HistoryPinnedDayHeader'

/** RDB-paged, virtualized viewed-history list using the gallery simple-row visual language. */
@ComponentV2
export struct ViewedHistoryPage {
  @Local vm: ViewedHistoryViewModel = new ViewedHistoryViewModel();
  @Local history: ViewedHistoryState = connectViewedHistory();
  // This changes at the next local midnight so both ordinary and pinned headers update while the
  // destination remains mounted. Day groups never store these relative strings.
  @Local currentDayStart: number = historyLocalDayStart(Date.now());
  @Local navStackHolder: NavStackHolder = connectNavStack();
  @Local isFirstSecondaryDestination: boolean = false;
  private stack: NavPathStack = connectNavStack().stack;
  private scroller: Scroller = new Scroller();
  private refreshController: PullRefreshController = new PullRefreshController();
  private galleryDetailTransitionScope: string = GalleryDetailTransitionCoordinator.allocateScope('history');
  @Local pinnedDayHeaderState: HistoryPinnedDayHeaderState = new HistoryPinnedDayHeaderState()
  private pinnedDayHeaderContent: ComponentContent<HistoryPinnedDayHeaderState> | null = null;
  private dayRolloverTimer: number = -1
  // Window coordinate of the List viewport. Group rectangles from Scroller are relative to this
  // viewport, so this is the only conversion needed to compare them with the HDS pin surface.
  private historyListGlobalY: number = -1
  // Continuous list reorder motion: a survivor of a data change is moved from its old measured window
  // position to the new one; a fresh item fades in at its landing spot. Shared coordinator, so the
  // same stagger/speed profile and settle window as every other gallery list (see MotionPolicy).
  private listReorder: GalleryListReorderState = connectGalleryListReorder();
  // Rolling snapshot of every mounted row's window position, keyed by stable gallery id. Refreshed
  // when scrolling rests and after each reorder, so it is the "before" geometry for the next change.
  private reorderBaseline: Map<string, ReorderRect> = new Map<string, ReorderRect>();
  // Only measure/animate while the destination is on screen; a reload that happens behind the
  // detail page must not measure hidden geometry or move rows nobody can see.
  private historyVisible: boolean = false;
  // Latest scheduled reorder wins: a newer population change supersedes an older pending tick so one
  // data change never plays the same movement twice.
  private reorderSeq: number = 0;

  aboutToAppear(): void {
    this.resetPinnedDayHeader()
    this.vm.setContext(this.ctx())
    this.vm.loadInitial()
    this.refreshCurrentDay()
    this.scheduleCurrentDayRefresh()
  }

  aboutToDisappear(): void {
    if (this.dayRolloverTimer >= 0) {
      clearTimeout(this.dayRolloverTimer)
      this.dayRolloverTimer = -1
    }
  }

  // Measure every currently mounted history row's window position under its stable gallery id. Rows
  // that are virtualized off-screen are not mounted, so they have no measurable origin and are skipped.
  // Day headers participate under their own stable key (day:<YYYY-MM-DD>), as Koma moves the date
  // label with its rows when a record crosses days.
  private measureOne(id: string, key: string, ui: UIContext, out: Map<string, ReorderRect>): void {
    try {
      const info = ui.getComponentUtils().getRectangleById(id)
      const width: number = ui.px2vp(info.size.width)
      const height: number = ui.px2vp(info.size.height)
      if (width <= 0 || height <= 0) {
        return
      }
      out.set(key, {
        x: ui.px2vp(info.windowOffset.x),
        y: ui.px2vp(info.windowOffset.y),
      })
    } catch (_error) {
      // Not mounted (virtualized). Skip; it has no measurable origin.
    }
  }

  private historyDayKey(dayKey: string): string {
    return `${this.galleryDetailTransitionScope}:day:${dayKey}`
  }

  // Reorder pose keys are namespaced with this page's transition scope: the reorder coordinator is
  // shared across every list in the process, and the same gallery can be mounted here and in the
  // retained home/favorites pages at once.
  private historyRowKey(gid: string): string {
    return `${this.galleryDetailTransitionScope}:row:${gid}`
  }

  private historyDayHeaderId(dayKey: string): string {
    return `history-day-${dayKey}`
  }

  private measureVisibleHistory(): Map<string, ReorderRect> {
    const out: Map<string, ReorderRect> = new Map<string, ReorderRect>()
    const ui: UIContext = this.getUIContext()
    this.vm.dayGroups.forEach((group: ViewedHistoryDayGroup) => {
      this.measureOne(this.historyDayHeaderId(group.key), this.historyDayKey(group.key), ui, out)
      group.dataSource.getAll().forEach((row: ViewedHistoryListRow) => {
        const g: EhGallery = row.gallery
        this.measureOne(this.galleryDetailSourceId(g), this.historyRowKey(g.gid), ui, out)
      })
    })
    return out
  }

  private refreshReorderBaseline(): void {
    this.reorderBaseline = this.measureVisibleHistory()
  }

  // New visible order across day groups, used for the staggered start rank only.
  private reorderRankOf(): (key: string) => number {
    const order: Map<string, number> = new Map<string, number>()
    let rank: number = 0
    this.vm.dayGroups.forEach((group: ViewedHistoryDayGroup) => {
      order.set(this.historyDayKey(group.key), rank)
      rank++
      group.dataSource.getAll().forEach((row: ViewedHistoryListRow) => {
        order.set(this.historyRowKey(row.gallery.gid), rank)
        rank++
      })
    })
    return (key: string): number => {
      const r: number | undefined = order.get(key)
      return r === undefined ? 0 : r
    }
  }

  // Compare the geometry stored before the data change with the freshly laid-out geometry: survivors
  // spring from their old spot to the new one, fresh ids fade in at their landing spot. Deferred one
  // tick so the new layout has been measured. A first load (no baseline) fades nothing in.
  private scheduleHistoryReorder(): void {
    const before: Map<string, ReorderRect> = this.reorderBaseline
    this.reorderSeq = this.reorderSeq + 1
    const seq: number = this.reorderSeq
    setTimeout(() => {
      if (seq !== this.reorderSeq) {
        return
      }
      if (!this.historyVisible) {
        // Reload happened behind another destination: leave the last visible baseline alone; the
        // next onShown re-measures once the destination is back at rest.
        return
      }
      const after: Map<string, ReorderRect> = this.measureVisibleHistory()
      if (before.size > 0 && after.size > 0) {
        this.listReorder.apply(this.getUIContext(), before, after, this.reorderRankOf())
      }
      this.reorderBaseline = after
    }, 0)
  }

  // A new population (first page, refresh, day-group rebuild, row removal) replaced the rows: the
  // survivors move in place, fresh ids fade in. Paging appends do not bump the version.
  @Monitor('vm.populationVersion')
  private onHistoryPopulationReorder(): void {
    this.scheduleHistoryReorder()
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private titleFor(gallery: EhGallery): string {
    const title: string = gallery.title()
    return title.length > 0 ? title : `#${gallery.gid}`
  }

  private openGallery(gallery: EhGallery): void {
    if (gallery.gid.length === 0 || gallery.token.length === 0) {
      return
    }
    GalleryDetailTransitionCoordinator.open(
      this.getUIContext(),
      this.galleryDetailSourceId(gallery),
      gallery.gid,
      () => {
        this.stack.pushPathByName(
          'GalleryDetail',
          new GalleryDetailParams(
            gallery.gid,
            gallery.token,
            gallery.thumbUrl,
            this.titleFor(gallery),
            gallery.fileCount,
            gallery.imgWidth,
            gallery.imgHeight,
            gallery.copy(),
          ),
        )
      },
      this.galleryDetailSourceCoverId(gallery),
      gallery.thumbUrl,
      this.galleryDetailSourceSurfaceId(),
      ThemeConstants.RADIUS_CARD,
      (): boolean => true,
      gallery,
      'simpleList',
    )
  }

  private galleryDetailSourceId(gallery: EhGallery): string {
    return GalleryDetailTransitionCoordinator.sourceId(
      this.galleryDetailTransitionScope,
      'history',
      gallery.gid,
    )
  }

  private galleryDetailSourceCoverId(gallery: EhGallery): string {
    return GalleryDetailTransitionCoordinator.sourceCoverId(
      this.galleryDetailTransitionScope,
      'history',
      gallery.gid,
    )
  }

  private galleryDetailSourceSurfaceId(): string {
    return GalleryDetailTransitionCoordinator.sourceSurfaceId(
      this.galleryDetailTransitionScope,
      'history',
    )
  }

  private clearHistory(): void {
    this.vm.clear()
  }

  private confirmClearHistory(): void {
    this.getUIContext().showAlertDialog({
      message: $r('app.string.history_clear_confirm'),
      primaryButton: {
        value: $r('app.string.common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: $r('app.string.history_clear'),
        fontColor: Color.Red,
        action: () => {
          this.clearHistory()
        },
      },
    })
  }

  private titleBar(): Record<string, Object> {
    const title: Record<string, Object> = { 'mainTitle': AppStrings.get('tab_history') }
    const clearInner: Record<string, Object> = {
      'label': $r('app.string.history_clear'),
      'icon': $r('sys.symbol.trash'),
      'isEnabled': this.vm.itemCount > 0,
      'action': () => {
        this.confirmClearHistory()
      },
    }
    const items: Record<string, Object>[] = [{ 'content': clearInner }]
    const menu: Record<string, Object> = { 'value': items, 'maxCount': 1 }
    const content: Record<string, Object> = {
      'title': title,
      'menu': menu,
      'bottomBuilder': this.pinnedDayBottomBuilder(this.ensurePinnedDayHeaderContent()),
    }
    return immersiveTitleBarOpts(content)
  }

  private ensurePinnedDayHeaderContent(): ComponentContent<HistoryPinnedDayHeaderState> {
    if (this.pinnedDayHeaderContent === null) {
      this.pinnedDayHeaderContent = new ComponentContent<HistoryPinnedDayHeaderState>(
        this.getUIContext(),
        wrapBuilder<[HistoryPinnedDayHeaderState]>(HistoryPinnedDayHeaderCCBuilder),
        this.pinnedDayHeaderState,
      )
    }
    return this.pinnedDayHeaderContent
  }

  private pinnedDayBottomBuilder(
    content: ComponentContent<HistoryPinnedDayHeaderState>,
  ): Record<string, Object> {
    return {
      'builderComponent': content,
      'height': HISTORY_PINNED_DAY_HEADER_HEIGHT,
      'showType': BottomBuilderShowType.DIRECTLY_SHOW,
    }
  }

  private refreshCurrentDay(): void {
    const currentDayStart: number = historyLocalDayStart(Date.now())
    this.currentDayStart = currentDayStart
    this.pinnedDayHeaderState.currentDayStart = currentDayStart
    this.syncPinnedDayHeader()
  }

  private scheduleCurrentDayRefresh(): void {
    if (this.dayRolloverTimer >= 0) {
      clearTimeout(this.dayRolloverTimer)
    }
    const now: Date = new Date()
    const nextLocalMidnight: number = new Date(
      now.getFullYear(),
      now.getMonth(),
      now.getDate() + 1,
    ).getTime()
    this.dayRolloverTimer = setTimeout(() => {
      this.dayRolloverTimer = -1
      this.refreshCurrentDay()
      this.scheduleCurrentDayRefresh()
    }, Math.max(1, nextLocalMidnight - now.getTime() + 1))
  }

  private onHistoryDidScroll(_offset: number): void {
    this.syncPinnedDayHeader()
  }

  // Refresh the "before" geometry once scrolling rests, so the next data change measures from the
  // current window positions. Idle only; never per-frame work.
  private handleHistoryDidScroll(offset: number, state: ScrollState): void {
    this.onHistoryDidScroll(offset)
    if (state === ScrollState.Idle) {
      this.refreshReorderBaseline()
    }
  }

  private resetPinnedDayHeader(): void {
    this.pinnedDayHeaderState.visible = false
  }

  private onHistoryListArea(area: Area): void {
    this.historyListGlobalY = area.globalPosition.y as number
    this.syncPinnedDayHeader()
  }

  @Monitor('pinnedDayHeaderState.pinSurfaceTopY')
  private onPinnedDaySurfaceChanged(): void {
    this.syncPinnedDayHeader()
  }

  @Monitor('history.revision')
  private onHistoryRevisionChanged(): void {
    this.vm.reloadIfChanged(this.history.revision)
  }

  private syncPinnedDayHeader(): void {
    const pinSurfaceTopY: number = this.pinnedDayHeaderState.pinSurfaceTopY
    if (pinSurfaceTopY < 0 || this.historyListGlobalY < 0) {
      this.pinnedDayHeaderState.visible = false
      return
    }
    const pinSurfaceYInList: number = pinSurfaceTopY - this.historyListGlobalY
    let activeGroup: ViewedHistoryDayGroup | undefined = undefined
    let activeHeaderY: number = -Infinity
    for (let index: number = 0; index < this.vm.dayGroups.length; index++) {
      const group: ViewedHistoryDayGroup = this.vm.dayGroups[index]
      // Index 0 is PullRefreshListScaffold's top reserve. Each day is one ListItemGroup.
      const groupRect = this.scroller.getItemRect(index + 1)
      if (
        groupRect.height > 0 &&
        groupRect.y < pinSurfaceYInList &&
        groupRect.y > activeHeaderY
      ) {
        activeGroup = group
        activeHeaderY = groupRect.y
      }
    }
    if (activeGroup === undefined) {
      this.pinnedDayHeaderState.visible = false
      return
    }
    this.pinnedDayHeaderState.dayStart = activeGroup.dayStart
    this.pinnedDayHeaderState.currentDayStart = this.currentDayStart
    this.pinnedDayHeaderState.visible = true
  }

  private viewedTimeLabel(time: number): string {
    if (time <= 0) {
      return ''
    }
    const date: Date = new Date(time)
    const hour: string = `${date.getHours()}`.padStart(2, '0')
    const minute: string = `${date.getMinutes()}`.padStart(2, '0')
    return `${hour}:${minute}`
  }

  @Builder
  private HistoryRows() {
    if (
      this.vm.itemCount === 0 &&
      this.vm.errorMessage.length === 0 &&
      (this.vm.isLoading || !this.vm.loaded)
    ) {
      ListItem() {
        Column() {
          PageLoadingState({ expand: false })
        }
        .height(240)
        .justifyContent(FlexAlign.Center)
      }
    } else if (this.vm.itemCount === 0 && this.vm.errorMessage.length > 0) {
      ListItem() {
        Column() {
          PageErrorState({
            message: this.vm.errorMessage,
            expand: false,
            retryAction: () => {
              this.vm.loadInitial(true)
            },
          })
        }
        .height(240)
        .justifyContent(FlexAlign.Center)
      }
    } else if (this.vm.itemCount === 0) {
      ListItem() {
        CardEmptyState({ message: $r('app.string.history_empty'), expand: false })
      }
    } else {
      this.HistoryDayGroups()
      ListItem() {
        LoadingFooter({
          isLoading: this.vm.isLoadingMore || this.vm.isLoading,
          hasMore: this.vm.hasMore,
          isError: this.vm.errorMessage.length > 0 && this.vm.hasMore,
          onRetry: () => {
            this.vm.loadMore()
          },
        })
      }
    }
  }

  @Builder
  private HistoryDayGroups() {
    ForEach(
      this.vm.dayGroups,
      (group: ViewedHistoryDayGroup) => {
        ListItemGroup({ header: this.HistoryDayHeader(group), space: 0 }) {
          LazyForEach(
            group.dataSource,
            (row: ViewedHistoryListRow) => {
              ListItem() {
                GalleryDetailTransitionSourceSlot({
                  sourceComponentId: this.galleryDetailSourceId(row.gallery),
                }) {
                  GallerySimpleCard({
                    gallery: row.gallery,
                    viewedTime: this.viewedTimeLabel(row.gallery.lastViewTime),
                    transitionCoverId: this.galleryDetailSourceCoverId(row.gallery),
                  })
                    .reuse({
                      reuseId: () => gallerySimpleReuseId(
                        row.gallery,
                        this.viewedTimeLabel(row.gallery.lastViewTime),
                      ),
                    })
                }
              }
              .id(this.galleryDetailSourceId(row.gallery))
              .attributeModifier(this.listReorder.modifierFor(this.historyRowKey(row.gallery.gid)))
              .swipeAction({
                end: () => {
                  this.DeleteSwipe(row.gallery.gid)
                },
              })
              .onAppear(() => {
                this.vm.loadMoreIfNearTailGallery(row.gallery.gid)
              })
              .onClick(() => {
                this.openGallery(row.gallery)
              })
            },
            (row: ViewedHistoryListRow) =>
              `viewed_${row.gallery.gid.replace(/[^A-Za-z0-9_]/g, '_')}`,
          )
        }
      },
      (group: ViewedHistoryDayGroup) => group.key,
    )
  }

  @Builder
  private HistoryDayHeader(group: ViewedHistoryDayGroup) {
      Text(historyDayLabel(group.dayStart, this.currentDayStart))
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontWeight(FontWeight.Bold)
        .fontColor(ThemeConstants.BRAND_PRIMARY)
      .id(this.historyDayHeaderId(group.key))
      .attributeModifier(this.listReorder.modifierFor(this.historyDayKey(group.key)))
      .width('100%')
      .padding({
        left: ThemeConstants.SPACE_SM,
        right: ThemeConstants.SPACE_SM,
        top: ThemeConstants.SPACE_SM,
        bottom: ThemeConstants.SPACE_XS,
      })
      .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }

  @Builder
  private DeleteSwipe(gid: string) {
    SwipeDeleteAction({
      action: () => {
        this.vm.remove(gid)
      },
    })
  }

  private refreshFirstSecondaryDestination(pathStack: NavPathStack): void {
    const pathNames: string[] = pathStack.getAllPathName()
    this.isFirstSecondaryDestination = pathNames.length === 1 && pathNames[0] === 'History'
  }

  build() {
    HdsNavDestination() {
      Stack() {
        PullRefreshListScaffold({
          scroller: this.scroller,
          controller: this.refreshController,
          listSpace: 0,
          // HDS owns the readable pinned date mirror in its bottomBuilder. Native pinning would sit
          // underneath the immersive title layer and duplicate the date when it becomes obscured.
          stickyHeaders: false,
          bottomPadding: ThemeConstants.SPACE_XL,
          itemCount: this.vm.itemCount,
          onRefresh: async () => {
            await this.vm.loadInitial(true)
          },
          onBottomRefresh: async () => {
            await this.vm.loadMore()
          },
          canStartBottomRefresh: () => this.vm.canLoadMore(),
          onReachEnd: () => {
            this.vm.loadMore()
          },
          onDidScroll: (offset: number, state: ScrollState) => {
            this.handleHistoryDidScroll(offset, state)
          },
          onListAreaChange: (area: Area) => {
            this.onHistoryListArea(area)
          },
        }) {
          this.HistoryRows()
        }
      }
      .width('100%')
      .height('100%')
    }
    .id(this.galleryDetailSourceSurfaceId())
    .titleBar(this.titleBar())
    .hideBackButton(this.navStackHolder.isSplitMode && this.isFirstSecondaryDestination)
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    .onReady((context: NavDestinationContext) => {
      this.refreshFirstSecondaryDestination(context.pathStack)
    })
    .onWillShow(() => {
      this.resetPinnedDayHeader()
      this.refreshFirstSecondaryDestination(this.stack)
      this.refreshCurrentDay()
      this.scheduleCurrentDayRefresh()
      this.vm.reloadIfChanged(this.history.revision)
    })
    // Measure and animate only once the destination is fully shown: during the pop transition the
    // list is still moving, so a measurement there would not be the resting position.
    .onShown(() => {
      this.historyVisible = true
      this.refreshReorderBaseline()
    })
    .onHidden(() => {
      this.historyVisible = false
      this.reorderSeq = this.reorderSeq + 1
    })
  }
}
