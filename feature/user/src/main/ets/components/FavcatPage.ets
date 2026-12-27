import {
  ThemeConstants,
  EhGallery,
  GalleryCard,
  GalleryFeedCanvas,
  GalleryFeedLayout,
  modeDetailSourceRadius,
  GalleryDetailTransitionSourceSlot,
  requestGalleryCoverRetry,
  GalleryDetailParams,
  PageErrorState,
  PageLoadingState,
  CardEmptyState,
  LoadingFooter,
  PullRefreshListScaffold,
  PullRefreshController,
  connectNavStack,
  NavStackHolder,
  selectGalleryDetailFromPeerList,
  connectSiteMode,
  SiteModeState,
  connectListMode,
  ListModeState,
  ListMode,
  FavSelectionState,
  connectFavSelection,
  FavcatListSettings,
  Favcat,
  SELECTOR_BAR_HEIGHT,
  ActiveKeyState,
  connectLocalFav,
  LocalFavState,
  GalleryFavoriteMutationState,
  connectGalleryFavoriteMutation,
  GalleryRatingMutationState,
  connectGalleryRatingMutation,
  connectTagTranslationSettings,
  TagTranslationSettingsState,
  connectUserTagSignal,
  UserTagSignal,
  RootRefreshRegistry,
  LocalBlockState,
  connectLocalBlock,
  AppStrings,
  DiagnosticLogger,
  LayoutSafeAreaState,
  connectLayoutSafeArea,
  AuthState,
  connectAuth,
  GalleryDetailBackToTopState,
  connectGalleryDetailBackToTop,
  GalleryDetailTransitionCoordinator,
  PageJumpDialogContent,
  GalleryListReorderState,
  connectGalleryListReorder,
  ReorderRect,
  GalleryLayoutHostAdapter,
  galleryLayoutRootTabVisible,
  GALLERY_LAYOUT_ROOT_TAB_FAVORITES,
} from 'shared'
import { common } from '@kit.AbilityKit'
import { CustomContentDialog, UIContext } from '@kit.ArkUI'
import { FavoritesViewModel } from '../viewmodel/FavoritesViewModel'

/**
 * One retained FAVCAT page (V2Next FeedListPage pattern; mirrors GallerySourcePage). Each favcat ('a' =
 * all, '0'..'9') gets its OWN FavcatPage inside FavoritesPage's Swiper, owning its OWN FavoritesViewModel
 * + datasource + (Index-bound) scroller, kept alive by the Swiper — so switching favcat away and back
 * preserves that favcat's list AND scroll. FavSelectionState stays a pure selection bus.
 *
 * Lazy first-load on activate. The GLOBAL order (favorited/posted) lives on the shared bus
 * (FavSelectionState.orderByPosted); this page reloads when it toggles. The parsed favcat sidebar is
 * merged into the shared favList so the bar shows real names + counts (the 'a' page sees the full set).
 */
@ComponentV2
export struct FavcatPage {
  // 'a' = all, '0'..'9' = slots. Stable for this page's lifetime (the Swiper key).
  @Param favcatKey: string = 'a';
  // Shared active-key signal from the host; active when active.activeKey === favcatKey.
  @Param active: ActiveKeyState = new ActiveKeyState();
  @Param scroller: Scroller = new Scroller();
  @Event onDidScroll?: (offset: number, state: ScrollState) => void;
  @Local vm: FavoritesViewModel = new FavoritesViewModel();
  @Local auth: AuthState = connectAuth();
  @Local siteMode: SiteModeState = connectSiteMode();
  @Local listMode: ListModeState = connectListMode();
  @Local favSel: FavSelectionState = connectFavSelection();
  @Local localFav: LocalFavState = connectLocalFav();
  @Local favoriteMutation: GalleryFavoriteMutationState = connectGalleryFavoriteMutation();
  @Local ratingMutation: GalleryRatingMutationState = connectGalleryRatingMutation();
  @Local tagTranslation: TagTranslationSettingsState = connectTagTranslationSettings();
  @Local tagSig: UserTagSignal = connectUserTagSignal();
  @Local localBlock: LocalBlockState = connectLocalBlock();
  @Local navStackHolder: NavStackHolder = connectNavStack();
  @Local listContentWidth: number = 0;
  @Local jumpPageText: string = '';
  @Local jumpError: string = '';
  @Local galleryDetailBackToTop: GalleryDetailBackToTopState = connectGalleryDetailBackToTop();
  private layout: LayoutSafeAreaState = connectLayoutSafeArea();
  private stack: NavPathStack = connectNavStack().stack;
  private refreshController: PullRefreshController = new PullRefreshController();
  private galleryDetailTransitionScope: string =
    GalleryDetailTransitionCoordinator.allocateScope('favorites');
  private loadedOnce: boolean = false;
  private jumpSubmitting: boolean = false;
  private selectedJumpDate: Date = new Date();
  // Continuous list reorder motion: a survivor of a data change is moved from its old measured window
  // position to the new one; a fresh item fades in at its landing spot. Shared coordinator, so the
  // same stagger/speed profile and settle window as every other gallery list (see MotionPolicy).
  private listReorder: GalleryListReorderState = connectGalleryListReorder();
  private windowHeight: number = 0;
  private visibleStart: number = 0;
  private visibleEnd: number = 0;
  private appeared: boolean = false;
  // Unique foreground host identity for this retained favcat page (Koma keeps one controller per list).
  private layoutOwnerKey: string = 'favcat:' + this.galleryDetailTransitionScope;

  private layoutRootId(): string {
    return `gallery-list-layout-root-${this.galleryDetailTransitionScope}`
  }

  private feed: GalleryFeedLayout = new GalleryFeedLayout()
  private layoutAdapter: GalleryLayoutHostAdapter = new GalleryLayoutHostAdapter(
    this.listReorder,
    (): UIContext => this.getUIContext(),
    (): string => this.galleryDetailTransitionScope,
    (): string => this.listMode.mode,
    (): number => this.vm.itemCount,
    (): number => this.windowHeight,
    (): Scroller => this.scroller,
    (index: number): string => this.anchorItemIdAt(index),
    (id: string): number => this.anchorIndexOfItemId(id),
    (): number => this.visibleStart,
    (): number => this.visibleEnd,
    (): string => this.layoutRootId(),
    true,
  );
  // Rolling snapshot of every mounted card's window position, keyed by stable gallery id. Refreshed
  // when scrolling rests and after each reorder, so it is the "before" geometry for the next change.
  private reorderBaseline: Map<string, ReorderRect> = new Map<string, ReorderRect>();
  // Latest scheduled reorder wins: a newer population change supersedes an older pending tick so one
  // data change never plays the same movement twice.
  private reorderSeq: number = 0;
  // True for the short swipe window after this retained page becomes active: the page is still
  // moving under the Swiper, so measurements there are not resting positions.
  private activationPending: boolean = false;
  private activationToken: number = 0;
  private jumpDialogController: CustomDialogController = new CustomDialogController({
    builder: CustomContentDialog({
      primaryTitle: $r('app.string.favorites_jump_page'),
      contentBuilder: () => {
        this.FavoriteJumpDialogContent()
      },
      buttons: [
        {
          value: $r('app.string.common_cancel'),
          buttonStyle: ButtonStyleMode.TEXTUAL,
          action: () => {
            this.closeJumpDialog()
          },
        },
        {
          value: $r('app.string.favorites_jump_page'),
          buttonStyle: ButtonStyleMode.TEXTUAL,
          action: () => {
            this.confirmFavoriteJump()
          },
        },
      ],
    }),
    autoCancel: true,
    alignment: DialogAlignment.Center,
    customStyle: false,
  });

  private isActive(): boolean {
    return this.active.activeKey === this.favcatKey
  }

  private layoutSurfaceVisible(): boolean {
    return this.isActive() && galleryLayoutRootTabVisible(this.navStackHolder.rootTab,
      GALLERY_LAYOUT_ROOT_TAB_FAVORITES, this.navStackHolder.isSplitMode,
      this.navStackHolder.destinationShowing)
  }

  private syncLayoutHost(): void {
    if (this.appeared && this.layoutSurfaceVisible()) {
      this.layoutAdapter.activate(this.layoutOwnerKey)
    } else {
      this.layoutAdapter.deactivate()
    }
  }

  private primaryBackToTopEnabled(): boolean {
    return this.isActive() && this.galleryDetailBackToTop.primaryEnabled()
  }

  private reportPrimaryUserScroll(): void {
    if (this.isActive()) {
      this.galleryDetailBackToTop.selectPrimary()
    }
  }

  aboutToAppear(): void {
    this.feed.bind(this.vm.dataSource, this.galleryDetailTransitionScope, this.listMode.mode)
    this.appeared = true
    // Fix this page to its favcat + the current global order before any load.
    this.vm.configure(this.favcatKey, this.favSel.orderByPosted)
    this.vm.setContext(this.ctx())
    this.vm.seedFavList(this.favSel.favList)
    this.syncLayoutHost()
    if (this.isActive()) {
      this.loadOnce()
    }
    // Re-tapping the active Favorites tab refreshes this favcat's list (nav shell looks up by Scroller).
    RootRefreshRegistry.register(this.scroller, () => {
      this.refreshController.triggerTopRefresh()
    })
  }

  aboutToDisappear(): void {
    this.reorderSeq++
    this.feed.detach(this.vm.dataSource)
    this.appeared = false
    this.syncLayoutHost()
    this.layoutAdapter.resetMotion()
    RootRefreshRegistry.unregister(this.scroller)
    this.vm.dataSource.cancelQueuedCoverPrefetches()
  }

  // Host's @Trace activeKey reaches cached pages, so first activation (tap or swipe) fires reliably.
  @Monitor('active.activeKey')
  onActiveChange(): void {
    this.syncLayoutHost()
    if (this.isActive()) {
      // The retained page comes back into view only after the native swipe settles; measure its
      // resting geometry then so a later data change has a truthful "before" position. A population
      // change during the swipe window is deferred until this baseline exists.
      this.activationPending = true
      this.activationToken = this.activationToken + 1
      const token: number = this.activationToken
      this.reorderBaseline = new Map<string, ReorderRect>()
      setTimeout(() => {
        if (token === this.activationToken) {
          this.activationPending = false
          this.refreshReorderBaseline()
        }
      }, ThemeConstants.ANIM_DURATION + 80)
      this.loadOnce()
    } else {
      // The page is retained but off-screen; forget the hidden geometry so the next activation
      // re-measures instead of animating from positions nobody saw.
      this.reorderSeq = this.reorderSeq + 1
      this.activationToken = this.activationToken + 1
      this.activationPending = false
      this.reorderBaseline = new Map<string, ReorderRect>()
    }
  }

  @Monitor('navStackHolder.rootTab', 'navStackHolder.destinationShowing',
    'navStackHolder.isSplitMode')
  onLayoutSurfaceChange(): void {
    this.syncLayoutHost()
    // A selected category can still be behind a destination. In split view
    // the primary pane remains visible and keeps its population baseline.
    if (!this.layoutSurfaceVisible()) {
      this.reorderSeq++
      this.reorderBaseline.clear()
    } else if (!this.activationPending) {
      this.refreshReorderBaseline()
    }
  }

  private async loadOnce(): Promise<void> {
    if (this.loadedOnce) {
      return
    }
    this.loadedOnce = true
    const committed: boolean = await this.vm.load()
    // Publish the parsed favcat sidebar AFTER the load resolves (deterministic) so the shared favList — and
    // thus the bar's real names/counts — are populated. A superseded account/site/order load must not
    // publish its old metadata into the newly active account.
    if (committed) {
      this.publishFavList()
    }
  }

  // Global order toggle from the shared bus → reload this favcat with the new order (if already loaded;
  // an unvisited favcat picks up the order on its first activation).
  @Monitor('favSel.orderByPosted')
  async onOrderChange(): Promise<void> {
    if (this.loadedOnce) {
      const committed: boolean = await this.vm.applyOrder(this.favSel.orderByPosted)
      if (committed) {
        this.publishFavList()
      }
    }
  }

  @Monitor('favSel.cmdSeq')
  onFavoriteCommand(): void {
    if (!this.isActive()) {
      return
    }
    if (this.favSel.cmdKind === 'openJumpDialog') {
      this.openJumpAction()
    } else if (this.favSel.cmdKind === 'jumpFirstPage') {
      this.jumpToFirstPage()
    }
  }

  @Monitor('siteMode.isEx')
  async onSiteChange(): Promise<void> {
    if (this.loadedOnce) {
      const committed: boolean = await this.vm.load(true)
      if (committed) {
        this.publishFavList()
      }
    }
  }

  @Monitor('auth.memberId')
  async onAccountChange(): Promise<void> {
    this.loadedOnce = false
    this.vm.resetForAccount(this.favcatKey, this.favSel.orderByPosted, this.favSel.favList)
    if (this.isActive()) {
      await this.loadOnce()
    }
  }

  @Monitor('localFav.items')
  async onLocalFavChange(): Promise<void> {
    if (this.loadedOnce && this.favcatKey === 'l') {
      await this.vm.load()
    }
  }

  @Monitor('favSel.favList')
  onFavListChange(): void {
    if (this.loadedOnce) {
      this.vm.resolveVisibleFavoriteSlotsFrom(this.favSel.favList)
    }
  }

  @Monitor('favoriteMutation.version')
  onFavoriteMutation(): void {
    if (this.loadedOnce) {
      this.vm.applyFavoriteMutation(
        this.favoriteMutation.gid,
        this.favoriteMutation.favcat,
        this.favoriteMutation.favTitle,
      )
    }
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

  @Monitor('tagTranslation.enabled')
  onTagTranslationChange(): void {
    if (this.loadedOnce) {
      this.vm.reapplyTagTranslation()
    }
  }

  @Monitor('localBlock.version')
  async onLocalBlockChange(): Promise<void> {
    if (this.loadedOnce) {
      await this.vm.applyLocalBlockChange()
    }
  }

  // The card's own rect (window coords, vp) under a stable component id. Returns undefined when the
  // node is not mounted (virtualized off-screen) or has no size; that item has no measurable origin
  // and is skipped.
  private rectOf(id: string): ReorderRect | undefined {
    try {
      const info = this.getUIContext().getComponentUtils().getRectangleById(id)
      const width: number = this.getUIContext().px2vp(info.size.width)
      const height: number = this.getUIContext().px2vp(info.size.height)
      if (width <= 0 || height <= 0) {
        return undefined
      }
      return {
        x: this.getUIContext().px2vp(info.windowOffset.x),
        y: this.getUIContext().px2vp(info.windowOffset.y),
        width,
        height,
      }
    } catch (_error) {
      return undefined
    }
  }

  // Reorder pose keys are namespaced with this retained page's transition scope: the reorder
  // coordinator is shared across every list in the process, and the same gallery can be mounted in
  // more than one retained favcat page (and in history/search) at the same time.
  private reorderKey(gid: string): string {
    return `${this.galleryDetailTransitionScope}:${gid}`
  }

  // The shared grid/waterfall cards put the title node at `${reorderKey}:title`; the cover node is
  // the transition cover surface (`${sourceId}-cover`, set by EhThumbnail's surfaceId).
  private reorderTitleId(g: EhGallery): string {
    return `${this.reorderKey(g.gid)}:title`
  }

  // Pinch-anchor identity mapping (gallery index <-> stable reorder key) for the scaffolds. A pinch
  // that crosses a column boundary re-lays every card; the scaffold uses this map to scroll the
  // work under the fingers back to the same vertical fraction instead of jumping rows.
  private anchorItemIdAt(index: number): string {
    const rows: EhGallery[] = this.vm.dataSource.getAll()
    if (index < 0 || index >= rows.length) {
      return ''
    }
    return this.reorderKey(rows[index].gid)
  }

  private anchorIndexOfItemId(id: string): number {
    const rows: EhGallery[] = this.vm.dataSource.getAll()
    for (let i: number = 0; i < rows.length; i++) {
      if (this.reorderKey(rows[i].gid) === id) {
        return i
      }
    }
    return -1
  }

  // Measure the cover and title boxes of every currently mounted card. The cover box doubles as the
  // card's anchor (the whole card translates with it); the title is its own part (translate only,
  // text is never stretched). Every card branch publishes its reorder parts through reorderKey.
  // Width/height are carried so a data-change reorder animates the cover's real old/new geometry
  // instead of silently degrading to a pure translation.
  private measureVisibleItems(): Map<string, ReorderRect> {
    const out: Map<string, ReorderRect> = new Map<string, ReorderRect>()
    const rows: EhGallery[] = this.vm.dataSource.getAll()
    for (let i: number = 0; i < rows.length; i++) {
      const g: EhGallery = rows[i]
      const key: string = this.reorderKey(g.gid)
      const image = this.rectOf(this.galleryDetailSourceCoverId(g))
      const coverId = this.layoutAdapter.partNodeId(key, 'cover')
      const cover = GalleryFeedLayout.supports(this.listMode.mode) && coverId !== undefined ?
        this.rectOf(coverId) : image
      if (cover === undefined) {
        continue
      }
      out.set(key, cover)
      out.set(key + ':cover', cover)
      if (image && GalleryFeedLayout.supports(this.listMode.mode)) out.set(key + ':image', image)
      const title: ReorderRect | undefined = this.rectOf(this.reorderTitleId(g))
      if (title !== undefined) {
        out.set(key + ':title', title)
      }
    }
    return out
  }

  private refreshReorderBaseline(): void {
    if (GalleryFeedLayout.supports(this.listMode.mode)) {
      this.reorderBaseline.clear()
      return
    }
    if (this.feed.moving) return
    if (!this.appeared || !this.layoutSurfaceVisible()) {
      return
    }
    this.reorderBaseline = this.measureVisibleItems()
  }

  // Compare the geometry stored before the data change with the freshly laid-out geometry: survivors
  // spring from their old spot to the new one, fresh ids fade in at their landing spot. Deferred one
  // tick so the new layout has been measured. A first load (no baseline) fades nothing in.
  private scheduleReorder(): void {
    const before: Map<string, ReorderRect> = this.reorderBaseline
    this.reorderSeq = this.reorderSeq + 1
    const seq: number = this.reorderSeq
    setTimeout(() => {
      if (seq !== this.reorderSeq || this.feed.moving) {
        return
      }
      if (!this.appeared || !this.layoutSurfaceVisible()) {
        return
      }
      if (this.activationPending) {
        // Still settling under the Swiper: the activation timer re-measures the resting geometry.
        return
      }
      const after: Map<string, ReorderRect> = this.measureVisibleItems()
      if (before.size > 0 && after.size > 0) {
        const order: Map<string, number> = new Map<string, number>()
        const rows: EhGallery[] = this.vm.dataSource.getAll()
        for (let i: number = 0; i < rows.length; i++) {
          order.set(this.reorderKey(rows[i].gid), i)
        }
        const rankOf = (key: string): number => {
          const r: number | undefined = order.get(key)
          return r === undefined ? 0 : r
        }
        this.listReorder.apply(this.getUIContext(), before, after, rankOf,
          GalleryFeedLayout.supports(this.listMode.mode) ? this.rectOf(this.layoutRootId()) : undefined)
      }
      this.reorderBaseline = after
    }, 0)
  }

  // A new population (first-page commit, refresh, favcat/order switch, local filter rebuild, a
  // favorite removed from this scope) replaced the rows: survivors move in place, fresh ids fade
  // in. Paging appends/prepends do not bump the version.
  @Monitor('vm.populationVersion')
  onPopulationReorder(): void {
    if (GalleryFeedLayout.supports(this.listMode.mode)) return
    if (this.appeared && this.layoutSurfaceVisible() && !this.feed.moving) this.scheduleReorder()
  }

  // A layout commit invalidates a queued population pose. The live canvas
  // owns motion until settlement, including data published mid-spring.
  @Monitor('listMode.layoutRevision', 'listMode.mode')
  onLayoutCommitted(): void {
    this.reorderSeq++
    this.feed.bind(this.vm.dataSource, this.galleryDetailTransitionScope, this.listMode.mode)
    setTimeout(() => {
      this.refreshReorderBaseline()
    }, 0)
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

  // Publish this favcat's parsed sidebar into the shared favList so the bar shows names + counts. The 'a'
  // page sees the complete set (EH omits only the active favcat, and 'a' is not a slot). Incoming wins.
  private publishFavList(): void {
    if (this.vm.favList.length === 0) {
      return
    }
    const byId: Map<string, Favcat> = new Map<string, Favcat>()
    this.favSel.favList.forEach((f: Favcat) => byId.set(f.favId, f))
    this.vm.favList.forEach((f: Favcat) => {
      const current: Favcat | undefined = byId.get(f.favId)
      byId.set(f.favId, this.mergeFavcatMetadata(current, f))
    })
    const merged: Favcat[] = []
    byId.forEach((f: Favcat) => merged.push(f))
    this.favSel.favList = merged
    FavcatListSettings.persist(this.ctx(), merged)
    this.vm.resolveVisibleFavoriteSlotsFrom(merged)
  }

  private mergeFavcatMetadata(current: Favcat | undefined, incoming: Favcat): Favcat {
    if (current === undefined) {
      return incoming
    }
    const currentPlaceholder: boolean = FavSelectionState.isPlaceholderFavcat(current)
    const incomingPlaceholder: boolean = FavSelectionState.isPlaceholderFavcat(incoming)
    if (incomingPlaceholder && !currentPlaceholder) {
      return current
    }
    if (!incomingPlaceholder && currentPlaceholder) {
      return incoming
    }
    if (!incomingPlaceholder) {
      const next: Favcat = new Favcat(incoming.favId, incoming.favTitle, incoming.totNum)
      if (incoming.totNum === 0 && current.totNum > 0 && incoming.favTitle === current.favTitle) {
        next.totNum = current.totNum
      }
      return next
    }
    return current
  }

  private static pad2(value: number): string {
    return value < 10 ? `0${value}` : `${value}`
  }

  private static formatDate(value: Date): string {
    const month: number = value.getMonth() + 1
    const day: number = value.getDate()
    return `${value.getFullYear()}-${FavcatPage.pad2(month)}-${FavcatPage.pad2(day)}`
  }

  private openJumpAction(): void {
    if (!this.vm.canJumpRemote()) {
      DiagnosticLogger.info('favorites', 'jump_action_blocked', `favcat=${this.favcatKey}`)
      return
    }
    if (this.vm.canJumpToPageNumber()) {
      this.openJumpDialog()
      return
    }
    this.openDateJumpAfterDialog()
  }

  private openJumpDialog(): void {
    this.jumpPageText = `${this.vm.currentPageNumber()}`
    this.jumpError = ''
    this.jumpDialogController.open()
  }

  private closeJumpDialog(): void {
    try {
      this.jumpDialogController.close()
    } catch (_error) {
    }
  }

  private jumpHelpText(): string {
    const pageCount: number = this.vm.pageCount()
    if (pageCount <= 0) {
      return AppStrings.get('favorites_jump_help')
    }
    return `${AppStrings.get('favorites_jump_help')} 1 - ${pageCount}`
  }

  private confirmFavoriteJump(): void {
    if (this.jumpSubmitting) {
      return
    }
    const page: number = Number.parseInt(this.jumpPageText, 10)
    const pageCount: number = this.vm.pageCount()
    if (Number.isNaN(page) || page <= 0 || (pageCount > 0 && page > pageCount)) {
      this.jumpError = AppStrings.get('favorites_jump_invalid')
      return
    }
    this.jumpSubmitting = true
    this.vm.jumpToPage(page)
      .then((ok: boolean) => {
        this.jumpSubmitting = false
        if (!ok) {
          this.jumpError = AppStrings.get('common_load_failed')
          return
        }
        this.closeJumpDialog()
        this.publishFavList()
        this.scrollToTopSoon()
      })
      .catch((_error: Error) => {
        this.jumpSubmitting = false
        this.jumpError = AppStrings.get('common_load_failed')
      })
  }

  private openDateJumpAfterDialog(): void {
    this.getUIContext().showDatePickerDialog({
      start: new Date(2007, 2, 20),
      end: new Date(),
      selected: this.selectedJumpDate,
      onDateAccept: (value: Date) => {
        this.selectedJumpDate = value
        const seek: string = FavcatPage.formatDate(value)
        this.jumpSubmitting = true
        this.vm.jumpToDateAfter(seek)
          .then((ok: boolean) => {
            this.jumpSubmitting = false
            if (ok) {
              this.publishFavList()
              this.scrollToTopSoon()
            }
          })
          .catch((_error: Error) => {
            this.jumpSubmitting = false
          })
      },
    })
  }

  private jumpToFirstPage(): void {
    if (!this.vm.shouldJumpFirstPage()) {
      this.scrollToTopSoon()
      return
    }
    if (this.jumpSubmitting) {
      return
    }
    this.jumpSubmitting = true
    this.vm.jumpFirstPage()
      .then((ok: boolean) => {
        this.jumpSubmitting = false
        if (ok) {
          this.publishFavList()
          this.scrollToTopSoon()
        }
      })
      .catch((_error: Error) => {
        this.jumpSubmitting = false
      })
  }

  private scrollToTopSoon(): void {
    setTimeout(() => {
      try {
        if (GalleryFeedLayout.supports(this.listMode.mode)) {
          this.scroller.scrollTo({ xOffset: 0, yOffset: 0 })
        } else {
          this.scroller.scrollToIndex(0)
        }
      } catch (_error) {
      }
    }, 50)
  }

  private refreshCurrentList(): Promise<void> {
    return this.vm.refresh((prependedCount: number) => {
      this.restoreAfterPrepend(prependedCount)
    })
  }

  private restoreAfterPrepend(prependedCount: number): void {
    if (prependedCount <= 0) {
      return
    }
    const targetIndex: number = prependedCount + 1
    const firstDelay: number = ThemeConstants.ANIM_DONE_DELAY_MS + ThemeConstants.ANIM_DURATION + 40
    const finalDelay: number = firstDelay + ThemeConstants.ANIM_STATE_RESET_MS + 40
    DiagnosticLogger.info(
      'favorites',
      'restore_prepend_schedule',
      `favcat=${this.favcatKey} prepended=${prependedCount} target=${targetIndex} firstDelay=${firstDelay} finalDelay=${finalDelay}`,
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
      if (GalleryFeedLayout.supports(this.listMode.mode)) {
        // Native lists count the header, FeedPlane starts at the first gallery.
        if (this.feed.position) this.adjustPrependOffset(this.feed.position(targetIndex - 1))
        return
      }
      const before: number = this.safeYOffset()
      this.scroller.scrollToIndex(targetIndex, false, ScrollAlign.START)
      const alignedOffset: number = this.safeYOffset()
      const adjustedOffset: number = this.adjustPrependOffset(alignedOffset)
      DiagnosticLogger.info(
        'favorites',
        'restore_prepend_attempt',
        `favcat=${this.favcatKey} target=${targetIndex} delay=${delayMs} before=${before} aligned=${alignedOffset} adjusted=${adjustedOffset} after=${this.safeYOffset()}`,
      )
    } catch (_error) {
    }
  }

  private adjustPrependOffset(alignedOffset: number): number {
    if (alignedOffset <= 0) {
      return alignedOffset
    }
    const topReserve: number = this.layout.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT + SELECTOR_BAR_HEIGHT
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

  @Builder
  FavoriteJumpDialogContent() {
    PageJumpDialogContent({
      helpText: this.jumpHelpText(),
      value: this.jumpPageText,
      placeholder: $r('app.string.favorites_jump_placeholder'),
      errorText: this.jumpError,
      onChange: (value: string) => {
        this.jumpPageText = value
        this.jumpError = ''
      },
    })
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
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

  private galleryDetailSourceId(g: EhGallery, mode: string = this.listMode.mode): string {
    return GalleryDetailTransitionCoordinator.sourceId(
      this.galleryDetailTransitionScope,
      mode,
      g.gid,
    )
  }

  private galleryDetailSourceCoverId(g: EhGallery, mode: string = this.listMode.mode): string {
    return GalleryDetailTransitionCoordinator.sourceCoverId(
      this.galleryDetailTransitionScope,
      mode,
      g.gid,
    )
  }

  private openGalleryDetail(g: EhGallery, mode: string = this.listMode.mode,
    sourceCurrent: () => boolean = (): boolean => true): void {
    GalleryDetailTransitionCoordinator.open(
      this.getUIContext(),
      this.galleryDetailSourceId(g, mode),
      g.gid,
      () => {
        this.openDetail(g)
      },
      this.galleryDetailSourceCoverId(g, mode),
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

  private loadMoreIfTailAppeared(index: number): void {
    if (index < this.vm.itemCount - 1) {
      return
    }
    if (this.vm.canLoadMore()) {
      this.vm.loadMore()
    }
  }

  private onVisibleGalleryRange(start: number, end: number): void {
    this.visibleStart = start
    this.visibleEnd = end
    this.vm.dataSource.visibleAreaChanged(start, end)
  }

  build() {
    Column() {
      if (
        this.vm.itemCount === 0 &&
        this.vm.errorMessage.length === 0 &&
        (this.vm.isLoading || !this.loadedOnce)
      ) {
        // Never-loaded OR loading (nothing yet) → content-area loading. Gating on `!loadedOnce` (not just
        // the transient isLoading) closes the frame where a freshly-switched favcat is mounted but its load
        // hasn't flipped isLoading true yet — which otherwise flashes an empty body before the spinner.
        PageLoadingState()
      } else if (this.vm.itemCount === 0 && this.vm.errorMessage.length > 0) {
        PageErrorState({
          message: this.vm.errorMessage,
          retryAction: () => {
            this.vm.load()
          },
        })
      } else if (this.vm.itemCount === 0 && this.loadedOnce && !this.vm.isLoading && !GalleryFeedLayout.supports(this.listMode.mode)) {
        CardEmptyState({ message: $r('app.string.common_no_content') })
      } else if (GalleryFeedLayout.supports(this.listMode.mode)) {
        GalleryFeedCanvas({
          emptyMessage: this.vm.itemCount === 0 && this.loadedOnce && !this.vm.isLoading ? $r('app.string.common_no_content') : undefined,
          populationVersion: (): number => this.vm.populationVersion,
          populationScope: (): string => this.vm.populationScope(),
          allowReorder: (): boolean => this.appeared && !this.activationPending && this.layoutSurfaceVisible(),
          feed: this.feed,
          scope: this.galleryDetailTransitionScope,
          scroller: this.scroller,
          tagSig: this.tagSig,
          tagTranslation: this.tagTranslation,
          active: this.layoutSurfaceVisible(),
          backToTop: this.primaryBackToTopEnabled(),
          open: (row: EhGallery, mode: string, current: () => boolean) => this.openGalleryDetail(row, mode, current),
          onLayoutSettled: () => this.refreshReorderBaseline(),
          topPadding: SELECTOR_BAR_HEIGHT,
          bottomPadding: ThemeConstants.FLOAT_BAR_HEIGHT + ThemeConstants.SPACE_LG,
          floatingBottomClearance: ThemeConstants.FLOAT_BAR_HEIGHT + ThemeConstants.SPACE_LG,
          controller: this.refreshController,
          onRefresh: async () => {
            requestGalleryCoverRetry()
            await this.refreshCurrentList()
          },
          onBottomRefresh: async () => {
            await this.vm.loadMore()
          },
          canStartBottomRefresh: () => this.vm.canLoadMore(),
          onScrollIndex: (start: number, end: number) => {
            this.onVisibleGalleryRange(start, end)
          },
          onLoad: () => {
            if (this.vm.canLoadMore()) {
              this.vm.loadMore()
            }
          },
          onDidScroll: (offset: number, state: ScrollState) => {
            this.handleDidScroll(offset, state)
          },
          onUserScroll: () => {
            this.reportPrimaryUserScroll()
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
          backToTop: this.primaryBackToTopEnabled(),
          listSpace: ThemeConstants.SPACE_SM,
          topPadding: SELECTOR_BAR_HEIGHT,
          bottomPadding: ThemeConstants.FLOAT_BAR_HEIGHT + ThemeConstants.SPACE_LG,
          floatingBottomClearance: ThemeConstants.FLOAT_BAR_HEIGHT + ThemeConstants.SPACE_LG,
          itemCount: this.vm.itemCount,
          normalizeContentIndexes: true,
          controller: this.refreshController,
          onRefresh: async () => {
            requestGalleryCoverRetry()
            await this.refreshCurrentList()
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
            this.reportPrimaryUserScroll()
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
                    listContentWidth: this.listContentWidth,
                    transitionCoverId: this.galleryDetailSourceCoverId(g),
                    reorderKey: this.reorderKey(g.gid),
                  })
                }
              }
              .id(this.galleryDetailSourceId(g))
              .attributeModifier(this.listReorder.modifierFor(this.reorderKey(g.gid)))
              .onAppear(() => {
                this.loadMoreIfTailAppeared(index)
              })
              .onClick(() => {
                this.openGalleryDetail(g)
              })
            },
            (g: EhGallery) => g.renderKey(),
          )
          ListItem() {
            LoadingFooter({
              // Page-level isLoading too, so a favcat reload never strands a "没有更多了" terminal flash.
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
    .id(this.layoutRootId())
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    .onAreaChange((_oldValue: Area, newValue: Area) => {
      const h: number = Number.parseFloat(`${newValue.height}`)
      if (h > 0) {
        this.windowHeight = h
      }
    })
  }
}
