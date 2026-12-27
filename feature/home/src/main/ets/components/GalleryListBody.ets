import {
  ThemeConstants,
  EhGallery,
  GalleryCard,
  GalleryDetailTransitionSourceSlot,
  GalleryDetailParams,
  LoadingFooter,
  PullRefreshListScaffold,
  PullRefreshController,
  PageLoadingState,
  PageErrorState,
  CardEmptyState,
  connectNavStack,
  NavStackHolder,
  selectGalleryDetailFromPeerList,
  connectListMode,
  ListModeState,
  ListMode,
  GalleryFavoriteMutationState,
  connectGalleryFavoriteMutation,
  GalleryRatingMutationState,
  connectGalleryRatingMutation,
  FavSelectionState,
  connectFavSelection,
  RootRefreshRegistry,
  LayoutSafeAreaState,
  connectLayoutSafeArea,
  GalleryDetailTransitionCoordinator,
  DiagnosticLogger,
  requestGalleryCoverRetry,
  connectTagTranslationSettings,
  TagTranslationSettingsState,
  connectUserTagSignal,
  UserTagSignal,
  GalleryListReorderState,
  connectGalleryListReorder,
  ReorderRect,
  GalleryBox,
  GalleryFeedCanvas,
  GalleryFeedLayout,
  modeDetailSourceRadius,
  galleryMeasuredBox,
  GalleryLayoutHostAdapter,
  galleryLayoutRootTabVisible,
} from 'shared'
import { GalleryListViewModel } from '../viewmodel/GalleryListViewModel'

const WATERFALL_APPEND_BATCH_SIZE: number = 3

/**
 * The shared gallery-list body (loading / error / empty / grid / list / simple branches + paging),
 * used by both HomePage (Gallery tab) and ToplistPage (Toplist tab) so they can't drift. The page
 * owns the ViewModel + its source/period monitors + the pinned title-bar selector bar; this renders
 * the list and insets the first row below that pinned bar via `topPadding`.
 */
@ComponentV2
export struct GalleryListBody {
  @Require @Param vm: GalleryListViewModel;
  // Height of the page's pinned selector bar (source bar / period bar) so the first row clears it.
  @Param topPadding: number = 0;
  // Index owns one Scroller per tab and passes it down so the HdsNavigation title can bindToScrollable
  // the ACTIVE tab's list (scroll-up title auto-hide). Default for standalone use.
  @Param scroller: Scroller = new Scroller();
  // Per-tab display-mode override ('global' = follow the shared ListModeState). Changing it just
  // re-renders this tab with a different renderer; it does NOT refetch (handled by GallerySourcePage).
  @Param overrideMode: string = 'global';
  // The retained-page host gives only the visible primary list the current status-bar back-to-top slot.
  @Param backToTop: boolean = true;
  // Foreground provider binding: this body registers its shared layout host only while the retained
  // page is selected and visible (root tab + nav destination state), mirroring Koma's per-page
  // LibraryGridMotion / currentLibraryScroller affinity so hidden lists never answer capture/motion.
  @Param layoutOwnerKey: string = '';
  @Param layoutOwnerActive: boolean = false;
  // Root-tab id owning this body (Gallery 0 / Toplist 2); -1 keeps the legacy owner-only behavior.
  // Together with the nav shell's root-tab + destination state, hidden retained pages unbind their
  // host so menu/pinch/global layout changes only ever target a foreground list.
  @Param layoutRootTab: number = -1;
  @Event onDidScroll?: (offset: number, state: ScrollState) => void;
  @Event onUserScroll?: () => void;
  @Local listMode: ListModeState = connectListMode();
  @Local favoriteMutation: GalleryFavoriteMutationState = connectGalleryFavoriteMutation();
  @Local ratingMutation: GalleryRatingMutationState = connectGalleryRatingMutation();
  @Local favSel: FavSelectionState = connectFavSelection();
  @Local navStackHolder: NavStackHolder = connectNavStack();
  @Local tagSig: UserTagSignal = connectUserTagSignal();
  @Local tagTranslation: TagTranslationSettingsState = connectTagTranslationSettings();
  @Local listContentWidth: number = 0;
  private layout: LayoutSafeAreaState = connectLayoutSafeArea();
  private stack: NavPathStack = connectNavStack().stack;
  private refreshController: PullRefreshController = new PullRefreshController();
  private appeared: boolean = false;
  private galleryDetailTransitionScope: string = GalleryDetailTransitionCoordinator.allocateScope('primary');
  // Continuous reorder motion: a survivor of a data change is moved from its old measured window
  // position to the new one; a new item fades in at its landing spot. See GalleryListReorderState.
  private listReorder: GalleryListReorderState = connectGalleryListReorder();
  // Koma container-swap host (controller + sink + viewport revealed from shared GalleryLayoutHostAdapter).
  private layoutAdapter: GalleryLayoutHostAdapter = new GalleryLayoutHostAdapter(
    this.listReorder,
    (): UIContext => this.getUIContext(),
    (): string => this.galleryDetailTransitionScope,
    (): string => this.effectiveMode(),
    (): number => this.vm.itemCount,
    (): number => this.windowHeight,
    (): Scroller => this.scroller,
    (index: number): string => this.anchorItemIdAt(index),
    (id: string): number => this.anchorIndexOfItemId(id),
    (): number => this.visibleStart,
    (): number => this.visibleEnd,
    (): string => this.reorderRootId(),
    true,
  );
  @Local windowHeight: number = 0;
  @Local windowWidth: number = 0;
  private visibleStart: number = 0;
  private visibleEnd: number = 0;
  // Rolling snapshot of every mounted item's window position, keyed by gallery id. Refreshed after
  // each settle and when scrolling settles, so it is the "before" geometry for the next data change.
  private reorderBaseline: Map<string, ReorderRect> = new Map<string, ReorderRect>();

  // Stable reorder key for a gallery inside this list body: scope keeps concurrent retained lists
  // apart; the gallery id is the identity. Part keys append ':cover' / ':title'.
  private reorderKey(g: EhGallery): string {
    return `${this.galleryDetailTransitionScope}:${g.gid}`
  }

  private reorderTitleId(g: EhGallery): string {
    return `${this.reorderKey(g)}:title`
  }

  // Pinch-anchor identity mapping (gallery index <-> scoped reorder key) for the scaffolds.
  private anchorItemIdAt(index: number): string {
    if (index < 0 || index >= this.vm.dataSource.totalCount()) {
      return ''
    }
    const g: EhGallery = this.vm.dataSource.getData(index)
    return g === undefined ? '' : this.reorderKey(g)
  }

  private anchorIndexOfItemId(id: string): number {
    const rows: EhGallery[] = this.vm.dataSource.getAll()
    for (let i: number = 0; i < rows.length; i++) {
      if (this.reorderKey(rows[i]) === id) {
        return i
      }
    }
    return -1
  }

  private layoutSurfaceVisible(): boolean {
    if (this.layoutOwnerKey.length === 0 || !this.layoutOwnerActive) {
      return false
    }
    if (this.layoutRootTab < 0) {
      return true
    }
    return galleryLayoutRootTabVisible(this.navStackHolder.rootTab, this.layoutRootTab,
      this.navStackHolder.isSplitMode, this.navStackHolder.destinationShowing)
  }

  private layoutHostVisible(): boolean {
    return this.appeared && this.layoutSurfaceVisible()
  }

  private syncLayoutHost(): void {
    if (this.layoutHostVisible()) {
      this.layoutAdapter.activate(this.layoutOwnerKey)
    } else {
      this.layoutAdapter.deactivate()
    }
  }

  @Monitor('layoutOwnerActive', 'navStackHolder.rootTab',
    'navStackHolder.destinationShowing', 'navStackHolder.isSplitMode')
  onLayoutOwnerActiveChanged(): void {
    this.syncLayoutHost()
  }

  // Measure the parts of every currently mounted item through the same ids the Koma viewport reads.
  private measureVisibleItems(): Map<string, ReorderRect> {
    const out: Map<string, ReorderRect> = new Map<string, ReorderRect>()
    const ui: UIContext = this.getUIContext()
    const rows: EhGallery[] = this.vm.dataSource.getAll()
    for (let i = 0; i < rows.length; i++) {
      const g: EhGallery = rows[i]
      const key: string = this.reorderKey(g)
      const coverId: string | undefined = this.layoutAdapter.partNodeId(key, 'cover')
      const coverBox: GalleryBox | undefined = coverId === undefined ? undefined : galleryMeasuredBox(ui, coverId)
      if (coverBox === undefined) {
        continue
      }
      const cover: ReorderRect = { x: coverBox.x, y: coverBox.y, width: coverBox.width, height: coverBox.height }
      out.set(key, cover)
      out.set(key + ':cover', cover)
      const imageId: string | undefined = this.layoutAdapter.partNodeId(key, 'image')
      const imageBox: GalleryBox | undefined = imageId === undefined ? undefined : galleryMeasuredBox(ui, imageId)
      if (imageBox !== undefined) {
        out.set(key + ':image', { x: imageBox.x, y: imageBox.y, width: imageBox.width, height: imageBox.height })
      }
      const titleId: string | undefined = this.layoutAdapter.partNodeId(key, 'title')
      const titleBox: GalleryBox | undefined = titleId === undefined ? undefined : galleryMeasuredBox(ui, titleId)
      if (titleBox !== undefined) {
        out.set(key + ':title', { x: titleBox.x, y: titleBox.y, width: titleBox.width, height: titleBox.height })
      }
    }
    return out
  }

  // Refresh the "before" geometry after layout has settled (scroll idle / after a reorder).
  private refreshReorderBaseline(): void {
    if (this.feedMode()) {
      this.reorderBaseline.clear()
      return
    }
    this.reorderBaseline = this.measureVisibleItems()
  }

  // The stored baseline is the old geometry; next frame measures the new one; survivors spring
  // from old to new and fresh ids fade in. Deferred one tick so the new layout is measured first.
  private scheduleReorderFromBaseline(): void {
    const before: Map<string, ReorderRect> = this.reorderBaseline
    setTimeout(() => {
      if (this.feedMode() && this.listReorder.heldItems > 0) return
      const after: Map<string, ReorderRect> = this.measureVisibleItems()
      if (before.size > 0 && after.size > 0) {
        const order: Map<string, number> = new Map<string, number>()
        const rows: EhGallery[] = this.vm.dataSource.getAll()
        for (let i = 0; i < rows.length; i++) {
          order.set(this.reorderKey(rows[i]), i)
        }
        const rankOf = (key: string): number => {
          const r: number | undefined = order.get(key)
          return r === undefined ? 0 : r
        }
        const root = this.feedMode() ? galleryMeasuredBox(this.getUIContext(), this.reorderRootId()) : undefined
        const viewport: ReorderRect | undefined = root ?
          { x: root.x, y: root.y, width: root.width, height: root.height } : undefined
        this.listReorder.apply(this.getUIContext(), before, after, rankOf, viewport)
      }
      this.reorderBaseline = after
    }, 0)
  }

  // A new population (first page, refresh, filter/sort rebuild) replaces the rows: survivors move
  // in place, fresh ids fade in.
  @Monitor('vm.populationVersion')
  onPopulationReorder(): void {
    if (!this.feedMode()) this.scheduleReorderFromBaseline()
  }

  @Monitor('overrideMode', 'listMode.layoutRevision', 'listMode.mode')
  onLayoutCommitted(): void {
    const wasFeed = this.isFeedMode(this.feed.mode)
    this.feed.mode = this.effectiveMode()
    if (this.appeared && wasFeed !== this.feedMode()) this.bindFeed()
    // The menu/settings change committed asynchronously; refresh the baseline for a later data
    // reorder once the new branch has measured.
    setTimeout(() => {
      this.refreshReorderBaseline()
    }, 0)
  }

  private reorderRootId(): string {
    return `gallery-list-reorder-root-${this.galleryDetailTransitionScope}`
  }

  // Re-tapping the active bottom tab refreshes this list: the nav shell looks the action up by this list's
  // Scroller (it tracks each tab's active sub-tab Scroller) and fires it. Used by Gallery + Toplist tabs.
  aboutToAppear(): void {
    this.feed.mode = this.effectiveMode()
    this.bindFeed()
    this.appeared = true
    this.syncLayoutHost()
    this.configurePagingAppend()
    RootRefreshRegistry.register(this.scroller, () => {
      this.refreshController.triggerTopRefresh()
    })
    // First reorder baseline: measure after the first frame so a later data/layout change has an
    // "old position" to move from even if the user never scrolled.
    setTimeout(() => {
      this.refreshReorderBaseline()
    }, 300)
  }

  aboutToDisappear(): void {
    this.vm.dataSource.bindFeed()
    this.appeared = false
    this.syncLayoutHost()
    this.layoutAdapter.resetMotion()
    this.listReorder.finishMotionPlan()
    this.vm.configurePagingAppend(null)
    RootRefreshRegistry.unregister(this.scroller)
    this.vm.dataSource.cancelQueuedCoverPrefetches()
  }

  @Monitor('listMode.mode', 'overrideMode')
  onPagingAppendModeChange(): void {
    this.configurePagingAppend()
  }

  @Monitor('favoriteMutation.version')
  onFavoriteMutation(): void {
    this.vm.applyFavoriteMutation(
      this.favoriteMutation.gid,
      this.favoriteMutation.favcat,
      this.favoriteMutation.favTitle,
    )
  }

  @Monitor('favSel.favList')
  onFavListChange(): void {
    this.vm.resolveVisibleFavoriteSlotsFrom(this.favSel.favList)
  }

  @Monitor('ratingMutation.version')
  onRatingMutation(): void {
    this.vm.applyRatingMutation(
      this.ratingMutation.gid,
      this.ratingMutation.userRating,
      this.ratingMutation.averageRating,
      this.ratingMutation.ratingCount,
      this.ratingMutation.colorRating,
    )
  }

  // Renderer to use: the per-tab override when set, else the shared/global mode.
  private effectiveMode(): string {
    return this.overrideMode !== 'global' && this.overrideMode.length > 0
      ? this.overrideMode
      : this.listMode.mode
  }

  private configurePagingAppend(): void {
    if (
      this.appeared &&
      (this.effectiveMode() === ListMode.WATERFALL || this.effectiveMode() === ListMode.WATERFALL_COMPACT)
    ) {
      this.vm.configurePagingAppend(this.getUIContext(), WATERFALL_APPEND_BATCH_SIZE)
      return
    }
    this.vm.configurePagingAppend(null)
  }

  private openDetail(g: EhGallery): void {
    const params: GalleryDetailParams = new GalleryDetailParams(
      g.gid,
      g.token,
      g.thumbUrl,
      g.title(),
      g.fileCount,
      g.imgWidth,
      g.imgHeight,
      g.copy(),
    )
    selectGalleryDetailFromPeerList(this.stack, params)
  }

  private galleryDetailSourceId(g: EhGallery): string {
    return GalleryDetailTransitionCoordinator.sourceId(
      this.galleryDetailTransitionScope,
      this.effectiveMode(),
      g.gid,
    )
  }

  private galleryDetailSourceCoverId(g: EhGallery): string {
    return GalleryDetailTransitionCoordinator.sourceCoverId(
      this.galleryDetailTransitionScope,
      this.effectiveMode(),
      g.gid,
    )
  }

  private openGalleryDetail(g: EhGallery, mode: string = this.effectiveMode(),
    sourceCurrent: () => boolean = (): boolean => true): void {
    GalleryDetailTransitionCoordinator.open(
      this.getUIContext(),
      GalleryDetailTransitionCoordinator.sourceId(this.galleryDetailTransitionScope, mode, g.gid),
      g.gid,
      () => {
        this.openDetail(g)
      },
      GalleryDetailTransitionCoordinator.sourceCoverId(this.galleryDetailTransitionScope, mode, g.gid),
      g.thumbUrl,
      GalleryDetailTransitionCoordinator.ROOT_TABS_SURFACE_ID,
      modeDetailSourceRadius(mode),
      sourceCurrent,
      g,
      mode,
    )
  }

  private isGallerySelected(gallery: EhGallery): boolean {
    return this.navStackHolder.isPrimaryPaneGallerySelected(gallery.gid, gallery.token)
  }

  private restoreAfterPrepend(prependedCount: number): void {
    if (prependedCount <= 0) {
      return
    }
    const targetIndex: number = prependedCount + 1
    const firstDelay: number = ThemeConstants.ANIM_DONE_DELAY_MS + ThemeConstants.ANIM_DURATION + 40
    const finalDelay: number = firstDelay + ThemeConstants.ANIM_STATE_RESET_MS + 40
    DiagnosticLogger.info(
      'home-list-anchor',
      'restore_prepend_schedule',
      `prepended=${prependedCount} target=${targetIndex} offset=${this.safeYOffset()} firstDelay=${firstDelay} finalDelay=${finalDelay}`,
    )
    this.schedulePrependRestore(targetIndex, firstDelay)
    this.schedulePrependRestore(targetIndex, finalDelay)
  }

  private schedulePrependRestore(targetIndex: number, delayMs: number): void {
    setTimeout(() => {
      this.restorePrependTarget(targetIndex, delayMs)
    }, delayMs)
  }

  private restorePrependTarget(targetIndex: number, delayMs: number): void {
    try {
      const before: number = this.safeYOffset()
      if (this.feedMode() && this.feed.position) {
        this.adjustPrependOffset(this.feed.position(targetIndex - 1))
        return
      }
      this.scroller.scrollToIndex(targetIndex, false, ScrollAlign.START)
      const alignedOffset: number = this.safeYOffset()
      const adjustedOffset: number = this.adjustPrependOffset(alignedOffset)
      try {
        DiagnosticLogger.info(
          'home-list-anchor',
          'restore_prepend_attempt',
          `target=${targetIndex} delay=${delayMs} before=${before} aligned=${alignedOffset} adjusted=${adjustedOffset} after=${this.safeYOffset()}`,
        )
      } catch (_logError) {}
    } catch (_error) {}
  }

  private adjustPrependOffset(alignedOffset: number): number {
    if (alignedOffset <= 0) {
      return alignedOffset
    }
    const topReserve: number = this.layout.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT + this.topPadding
    const adjustedOffset: number = Math.max(0, alignedOffset - topReserve)
    this.scroller.scrollTo({
      xOffset: 0,
      yOffset: adjustedOffset,
    })
    return adjustedOffset
  }

  private safeYOffset(): number {
    try {
      return this.scroller.currentOffset().yOffset
    } catch (_error) {
      return -1
    }
  }

  // The List scaffold pads horizontally by SPACE_MD; deriving the width from the body width gives
  // GalleryCard the stable width on the very first frame of a mode swap (onContentWidth arrives
  // after the first layout pass and would otherwise reshape the cards one frame into the motion).
  private effectiveListContentWidth(): number {
    if (this.windowWidth > 0) {
      return Math.max(0, this.windowWidth - 2 * ThemeConstants.SPACE_MD)
    }
    return this.listContentWidth
  }

  private loadMoreIfTailAppeared(index: number): void {
    if (index < this.vm.itemCount - 1) {
      return
    }
    if (this.vm.canLoadMore()) {
      this.vm.loadMore()
    }
  }

  private onGalleryAppear(index: number): void {
    this.loadMoreIfTailAppeared(index)
  }

  private onVisibleGalleryRange(start: number, end: number): void {
    this.visibleStart = start
    this.visibleEnd = end
    this.vm.dataSource.visibleAreaChanged(start, end)
  }

  private feed: GalleryFeedLayout = new GalleryFeedLayout()

  private bindFeed(): void {
    if (!this.feedMode()) {
      this.vm.dataSource.bindFeed()
      this.feed.replace([])
      return
    }
    this.vm.dataSource.bindFeed((g: EhGallery): string => this.reorderKey(g),
      (rows: EhGallery[]): void => this.feed.replace(rows))
  }

  private feedMode(): boolean {
    return this.isFeedMode(this.effectiveMode())
  }

  private isFeedMode(mode: string): boolean {
    return GalleryFeedLayout.supports(mode)
  }

  private reportUserScroll(): void {
    if (this.onUserScroll) {
      this.onUserScroll()
    }
  }

  // Forward the scroll callback and refresh the reorder baseline once scrolling rests, so the next
  // data change has the current "before" geometry. Idle only; never per-frame work.
  private handleDidScroll(offset: number, state: ScrollState): void {
    if (this.onDidScroll) {
      this.onDidScroll(offset, state)
    }
    if (state === ScrollState.Idle) {
      this.refreshReorderBaseline()
    }
  }

  build() {
    Stack() {
      Column() {
      if (
        this.vm.itemCount === 0 &&
        this.vm.errorMessage.length === 0 &&
        (this.vm.isLoading || !this.vm.loaded)
      ) {
        // Never-loaded OR loading (with nothing yet) → content-area loading. Gating on `!loaded` (not just
        // the transient isLoading) closes the frame where a freshly-switched sub-tab key is mounted but its
        // load hasn't flipped isLoading true yet — which used to flash CardEmptyState/no-more terminal copy.
        PageLoadingState()
      } else if (this.vm.itemCount === 0 && this.vm.errorMessage.length > 0) {
        PageErrorState({
          message: this.vm.errorMessage,
          retryAction: () => {
            this.vm.loadData()
          },
        })
      } else if (this.vm.itemCount === 0 && this.vm.source === '' && !this.feedMode()) {
        // Only the front page takes over the screen when empty; other sources fall through to the
        // scaffold so the pinned bar stays the only chrome (an empty list isn't a dead-end).
        CardEmptyState({ message: $r('app.string.common_no_content') })
      } else if (this.feedMode()) {
        GalleryFeedCanvas({
          emptyMessage: this.vm.itemCount === 0 && this.vm.source === '' ? $r('app.string.common_no_content') : undefined,
          populationScope: (): string => this.vm.populationScope(),
          populationVersion: (): number => this.vm.populationVersion,
          feed: this.feed,
          scope: this.galleryDetailTransitionScope,
          scroller: this.scroller,
          tagSig: this.tagSig,
          tagTranslation: this.tagTranslation,
          active: this.layoutSurfaceVisible(),
          backToTop: this.backToTop,
          open: (row: EhGallery, mode: string, current: () => boolean) => this.openGalleryDetail(row, mode, current),
          topPadding: this.topPadding,
          bottomPadding: ThemeConstants.FLOAT_BAR_HEIGHT + ThemeConstants.SPACE_LG,
          floatingBottomClearance: ThemeConstants.FLOAT_BAR_HEIGHT + ThemeConstants.SPACE_LG,
          controller: this.refreshController,
          onRefresh: async () => {
            requestGalleryCoverRetry()
            await this.vm.refresh((prependedCount: number) => {
              this.restoreAfterPrepend(prependedCount)
            })
          },
          onBottomRefresh: async () => {
            await this.vm.loadMore()
          },
          canStartBottomRefresh: () => this.vm.canLoadMore(),
          onScrollIndex: (start: number, end: number) => {
            this.onVisibleGalleryRange(start, end)
          },
          onLoad: () => { if (this.vm.canLoadMore()) this.vm.loadMore() },
          onDidScroll: (offset: number, state: ScrollState) => {
            this.handleDidScroll(offset, state)
          },
          onUserScroll: () => {
            this.reportUserScroll()
          },
          footerIsLoading: this.vm.isLoadingMore || this.vm.isLoading,
          footerHasMore: this.vm.hasMore,
          footerIsError: this.vm.errorMessage.length > 0 && this.vm.hasMore,
          onFooterRetry: () => {
            this.vm.loadMore()
          },
        })
      } else {
        PullRefreshListScaffold({
          scroller: this.scroller,
          reorderMotion: this.listReorder,
          backToTop: this.backToTop,
          topPadding: this.topPadding,
          listSpace: ThemeConstants.SPACE_SM,
          bottomPadding: ThemeConstants.FLOAT_BAR_HEIGHT + ThemeConstants.SPACE_LG,
          floatingBottomClearance: ThemeConstants.FLOAT_BAR_HEIGHT + ThemeConstants.SPACE_LG,
          itemCount: this.vm.itemCount,
          normalizeContentIndexes: true,
          controller: this.refreshController,
          onRefresh: async () => {
            requestGalleryCoverRetry()
            await this.vm.refresh((prependedCount: number) => {
              this.restoreAfterPrepend(prependedCount)
            })
          },
          onBottomRefresh: async () => {
            await this.vm.loadMore()
          },
          canStartBottomRefresh: () => this.vm.canLoadMore(),
          onScrollIndex: (start: number, end: number, _center: number) => {
            this.onVisibleGalleryRange(start, end)
          },
          onReachEnd: () => {
            if (this.vm.canLoadMore()) {
              this.vm.loadMore()
            }
          },
          onContentWidth: (contentWidth: number) => {
            this.listContentWidth = contentWidth
          },
          onDidScroll: (offset: number, state: ScrollState) => {
            this.handleDidScroll(offset, state)
          },
          onUserScroll: () => {
            this.reportUserScroll()
          },
        }) {
          LazyForEach(
            this.vm.dataSource,
            (g: EhGallery, index: number) => {
              ListItem() {
                GalleryDetailTransitionSourceSlot({
                  sourceComponentId: this.galleryDetailSourceId(g),
                }) {
                  GalleryCard({
                    gallery: g,
                    selected: this.isGallerySelected(g),
                    listContentWidth: this.effectiveListContentWidth(),
                    transitionCoverId: this.galleryDetailSourceCoverId(g),
                    reorderKey: this.reorderKey(g),
                  })
                }
              }
              .id(this.galleryDetailSourceId(g))
              .attributeModifier(this.listReorder.modifierFor(this.reorderKey(g)))
              .onAppear(() => {
                this.onGalleryAppear(index)
              })
              .onClick(() => {
                this.openGalleryDetail(g)
              })
            },
            (g: EhGallery) => g.renderKey(),
          )
          ListItem() {
            LoadingFooter({
              // Include the page-level isLoading so a reload (source/period switch that keeps old rows and
              // forces hasMore=false up front) shows "加载中", not a stranded "没有更多了" terminal flash.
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
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    }
    .id(this.reorderRootId())
    .width('100%')
    .height('100%')
    .onAreaChange((_oldValue: Area, newValue: Area) => {
      const h: number = Number.parseFloat(`${newValue.height}`)
      if (h > 0) {
        this.windowHeight = h
      }
      const w: number = Number.parseFloat(`${newValue.width}`)
      if (w > 0) {
        this.windowWidth = w
      }
    })
  }
}
