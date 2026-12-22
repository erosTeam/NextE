import {
  EhApiService,
  EhGallery,
  GalleryList,
  FavoritesQuery,
  GalleryCoverPrefetchDataSource,
  Favcat,
  FavSelectionState,
  FavcatSlotResolver,
  FavcatSlotResolveResult,
  TagTranslationService,
  connectTagTranslationSettings,
  EhConstants,
  connectLocalFav,
  connectSiteMode,
  EhErrorText,
  EhPageCacheService,
  LocalBlockService,
  DiagnosticLogger,
} from 'shared'
import { common } from '@kit.AbilityKit'

/** Immutable ownership token for one page-1 fetch, including the account/site/favcat/order cache scope. */
class FavoritesFirstPageRun {
  epoch: number
  cacheKey: string

  constructor(epoch: number, cacheKey: string) {
    this.epoch = epoch
    this.cacheKey = cacheKey
  }
}

/**
 * Drives the favorites page. Same BasicDataSource + @Trace itemCount pattern as the home/search
 * VMs; additionally holds the favcat selector bar (`favList`) and the selected slot (`favcat`,
 * 'a' = all, 'l' = local). Favorites rows reuse EhGalleryListParser (same gltc layout); the favcat
 * bar comes from EhFavcatListParser for remote slots, while local reads the persisted local list.
 */
@ObservedV2
export class FavoritesViewModel {
  dataSource: GalleryCoverPrefetchDataSource = new GalleryCoverPrefetchDataSource()
  @Trace itemCount: number = 0
  @Trace isLoading: boolean = false
  @Trace isLoadingMore: boolean = false
  @Trace hasMore: boolean = true
  @Trace errorMessage: string = ''
  @Trace favList: Favcat[] = []
  @Trace favcat: string = 'a'
  // Bumped each time the whole list is replaced (first-page commit, refresh, order/favcat switch,
  // local filter rebuild, a favorite removed from the current scope). Row motion reads it once so a
  // new population reflows continuously; paging appends and scroll reuse leave it alone.
  @Trace populationVersion: number = 0
  // Only a successful sort publication may carry the previous visible cards.
  // A forced site reload uses the same fetch path but must not retain them.
  orderPopulation: number = -1
  // Favorites sort order: fs_f (by favorited time, EH default) / fs_p (by posted time).
  @Trace favOrder: string = EhConstants.FAV_ORDER_FAV
  private nextGid: string = ''
  private prevGid: string = ''
  private nextPage: number = -1
  private prevPage: number = -1
  private maxPage: number = 0
  private lastNext: string = ''
  private lastPrev: string = ''
  private afterJump: boolean = false
  private cacheRenderVersion: number = 0
  // Tag translation reads from RDB asynchronously. A completed translation can otherwise restore a
  // row set that paging, a reset, or a later settings toggle already replaced while it was waiting.
  private tagTranslationRun: number = 0
  // Generation token: every page-1 reset (load via order toggle / favcat switch / refresh) bumps it
  // so an in-flight loadMore that resumes afterwards discards its now-stale (wrong favcat/order)
  // page instead of mixing it into the new list. selectFavcat/toggleOrder run without isLoadingMore.
  private epoch: number = 0
  private context: common.UIAbilityContext | null = null

  setContext(context: common.UIAbilityContext): void {
    this.context = context
  }

  private beginFirstPageRun(): FavoritesFirstPageRun {
    this.epoch = this.epoch + 1
    // A stale deferred translation must not repaint a newer account/site/favcat page while the next
    // network request is still in flight.
    this.cacheRenderVersion = this.cacheRenderVersion + 1
    this.isLoadingMore = false
    return new FavoritesFirstPageRun(this.epoch, this.isLocalFavcat() ? '' : this.cacheKey())
  }

  private isCurrentFirstPageRun(run: FavoritesFirstPageRun): boolean {
    return this.epoch === run.epoch &&
      (run.cacheKey.length === 0 || this.cacheKey() === run.cacheKey)
  }

  private buildQuery(
    next: string,
    page: number = -1,
    from: string = '',
    seek: string = '',
    prev: string = '',
  ): FavoritesQuery {
    return {
      isEx: connectSiteMode().isEx,
      favcat: this.favcat,
      next: next,
      prev: prev,
      seek: seek,
      page: page,
      from: from,
      // The favorites TAB always browses the full favcat; f_search now lives on the shared adaptive
      // search page (favorite scope), opened from the title-bar magnifier — not in this list.
      search: '',
      order: this.favOrder,
    }
  }

  private cacheKey(): string {
    return EhPageCacheService.favoritesListKey(connectSiteMode().isEx, this.favcat, this.favOrder)
  }

  private isLocalFavcat(): boolean {
    return this.favcat === 'l'
  }

  private async fetchPage(
    next: string,
    page: number = -1,
    from: string = '',
    seek: string = '',
    prev: string = '',
  ): Promise<GalleryList> {
    return await EhApiService.getInstance().getFavoritesList(
      this.buildQuery(next, page, from, seek, prev),
    )
  }

  /** Fix this VM to one favcat + order WITHOUT loading (retained per-favcat page; loadData runs on
   * first activation). The favcat is stable for the page's lifetime, so selectFavcat is not used. */
  configure(favcat: string, orderByPosted: boolean): void {
    this.favcat = favcat
    this.favOrder = orderByPosted ? EhConstants.FAV_ORDER_POSTED : EhConstants.FAV_ORDER_FAV
  }

  resetForAccount(favcat: string, orderByPosted: boolean, favcats: Favcat[]): void {
    this.configure(favcat, orderByPosted)
    this.dataSource.setData([])
    this.itemCount = 0
    this.isLoading = false
    this.isLoadingMore = false
    this.hasMore = true
    this.errorMessage = ''
    this.favList = []
    this.nextGid = ''
    this.prevGid = ''
    this.nextPage = -1
    this.prevPage = -1
    this.maxPage = 0
    this.lastNext = ''
    this.lastPrev = ''
    this.afterJump = false
    this.cacheRenderVersion = this.cacheRenderVersion + 1
    this.epoch = this.epoch + 1
    this.seedFavList(favcats)
  }

  /** Apply a new GLOBAL order (favorited-time ↔ posted-time) and reload from page 1; no-op if unchanged.
   * Used by each retained favcat page when the shared order bus toggles. */
  async applyOrder(orderByPosted: boolean): Promise<boolean> {
    if (this.isLocalFavcat()) {
      return false
    }
    const next: string = orderByPosted ? EhConstants.FAV_ORDER_POSTED : EhConstants.FAV_ORDER_FAV
    if (this.favOrder === next) {
      return false
    }
    this.favOrder = next
    return await this.load(true, true)
  }

  /** Toggle favorited-time ↔ posted-time order and reload from page 1. */
  async toggleOrder(): Promise<void> {
    if (this.isLoading || this.isLocalFavcat()) {
      return
    }
    this.favOrder =
      this.favOrder === EhConstants.FAV_ORDER_FAV
        ? EhConstants.FAV_ORDER_POSTED
        : EhConstants.FAV_ORDER_FAV
    await this.load(false, true)
  }

  isOrderByPosted(): boolean {
    return this.favOrder === EhConstants.FAV_ORDER_POSTED
  }

  /** Seed selector metadata from the shared restored snapshot before the first network response. */
  seedFavList(favcats: Favcat[]): void {
    if (this.favList.length === 0 && favcats.length > 0) {
      this.mergeFavList(favcats)
    }
  }

  /**
   * Accumulate the favcat selector list across loads. EH OMITS the currently-selected favcat
   * from the bar (the active chip isn't a clickable `fp` element), so a filtered page's favList
   * is missing exactly the slot every row on it belongs to. Overwriting would break favTitle→slot
   * resolution for the active favcat; merging (Map keeps slot insertion order) keeps the full set
   * seen on the first 全部 load. Incoming wins for fresh counts.
   */
  private mergeFavList(incoming: Favcat[]): void {
    if (incoming.length === 0) {
      return
    }
    const byId: Map<string, Favcat> = new Map<string, Favcat>()
    this.favList.forEach((f: Favcat) => byId.set(f.favId, f))
    incoming.forEach((f: Favcat) => {
      const current: Favcat | undefined = byId.get(f.favId)
      byId.set(f.favId, this.mergeFavcatMetadata(current, f))
    })
    const merged: Favcat[] = []
    byId.forEach((f: Favcat) => merged.push(f))
    this.favList = merged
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

  /**
   * Favorites rows carry the favcat NAME (favTitle) but no border-color, so the parser can't
   * set the slot. Resolve favTitle → slot against the favcat selector list so GalleryCard can
   * color the heart. Mutates in place; no-op when favList is empty or the row already has a slot.
   */
  private resolveFavcatSlots(gallerys: EhGallery[]): void {
    this.resolveFavcatSlotsFrom(gallerys, this.favList)
  }

  private resolveFavcatSlotsFrom(gallerys: EhGallery[], favcats: Favcat[]): void {
    FavcatSlotResolver.applyInPlace(gallerys, favcats)
  }

  private async translateRows(rows: EhGallery[]): Promise<EhGallery[]> {
    if (this.context === null || !connectTagTranslationSettings().enabled) {
      return rows
    }
    return TagTranslationService.translateGalleries(this.context, rows)
  }

  private async applyCachedFirstPageIfEmpty(run: FavoritesFirstPageRun): Promise<void> {
    if (
      this.context === null ||
      this.itemCount > 0 ||
      this.isLocalFavcat() ||
      !this.isCurrentFirstPageRun(run)
    ) {
      return
    }
    let cached: GalleryList | null = EhPageCacheService.takePreloadedGalleryList(run.cacheKey)
    if (cached === null) {
      cached = await EhPageCacheService.loadGalleryList(this.context, run.cacheKey)
    }
    if (!this.isCurrentFirstPageRun(run)) {
      return
    }
    if (cached === null || cached.gallerys.length === 0) {
      return
    }
    const visibleCached: GalleryList = LocalBlockService.filterGalleryList(cached.copy())
    this.mergeFavList(visibleCached.favList)
    this.resolveFavcatSlots(visibleCached.gallerys)
    const rows: EhGallery[] = visibleCached.gallerys.map((g: EhGallery) => g.copy())
    this.cacheRenderVersion = this.cacheRenderVersion + 1
    const renderVersion: number = this.cacheRenderVersion
    this.dataSource.setData(rows)
    this.itemCount = this.dataSource.totalCount()
    this.populationVersion = this.populationVersion + 1
    this.nextGid = cached.nextGid
    this.prevGid = cached.prevGid
    this.nextPage = cached.nextPage
    this.prevPage = cached.prevPage
    this.maxPage = cached.maxPage
    this.hasMore = this.hasForwardPage(cached)
    this.translateCachedRowsLater(rows, renderVersion, run, cached)
  }

  private async translateCachedRowsLater(
    rows: EhGallery[],
    renderVersion: number,
    run: FavoritesFirstPageRun,
    cacheSnapshot: GalleryList | null = null,
  ): Promise<void> {
    if (this.context === null || !connectTagTranslationSettings().enabled) {
      return
    }
    const translated: EhGallery[] = await this.translateRows(rows)
    if (
      this.cacheRenderVersion !== renderVersion ||
      this.itemCount === 0 ||
      !this.isCurrentFirstPageRun(run)
    ) {
      return
    }
    this.dataSource.setData(translated)
    this.itemCount = this.dataSource.totalCount()
    this.populationVersion = this.populationVersion + 1
    if (cacheSnapshot !== null) {
      const snapshot: GalleryList = cacheSnapshot.copy()
      snapshot.gallerys = translated
      await this.saveFirstPageCache(snapshot, run)
    }
  }

  private async renderFirstPageRows(
    list: GalleryList,
    deferTranslation: boolean,
    run: FavoritesFirstPageRun,
    saveCache: boolean = true,
    orderChange: boolean = false,
  ): Promise<boolean> {
    if (!this.isCurrentFirstPageRun(run)) {
      return false
    }
    const displayRows: EhGallery[] = list.gallerys.map((g: EhGallery) => g.copy())
    this.cacheRenderVersion = this.cacheRenderVersion + 1
    const renderVersion: number = this.cacheRenderVersion
    if (connectTagTranslationSettings().enabled && !deferTranslation) {
      const translated: EhGallery[] = await this.translateRows(displayRows)
      if (this.cacheRenderVersion !== renderVersion || !this.isCurrentFirstPageRun(run)) {
        return false
      }
      if (orderChange) this.orderPopulation = this.populationVersion + 1
      this.dataSource.setData(translated)
      this.itemCount = this.dataSource.totalCount()
      this.populationVersion = this.populationVersion + 1
      if (saveCache) {
        const snapshot: GalleryList = list.copy()
        snapshot.gallerys = translated
        await this.saveFirstPageCache(snapshot, run)
      }
      return this.isCurrentFirstPageRun(run)
    }
    if (!this.isCurrentFirstPageRun(run)) {
      return false
    }
    if (orderChange) this.orderPopulation = this.populationVersion + 1
    this.dataSource.setData(displayRows)
    this.itemCount = this.dataSource.totalCount()
    this.populationVersion = this.populationVersion + 1
    if (connectTagTranslationSettings().enabled && saveCache) {
      this.translateCachedRowsLater(displayRows, renderVersion, run, list)
    } else if (saveCache) {
      await this.saveFirstPageCache(list, run)
    }
    return this.isCurrentFirstPageRun(run)
  }

  private async saveFirstPageCache(list: GalleryList, run: FavoritesFirstPageRun): Promise<void> {
    if (
      this.context === null ||
      this.isLocalFavcat() ||
      run.cacheKey.length === 0 ||
      !this.isCurrentFirstPageRun(run)
    ) {
      return
    }
    const snapshot: GalleryList = list.copy()
    snapshot.favList = this.favList
    await EhPageCacheService.saveGalleryList(this.context, run.cacheKey, snapshot)
  }

  private hasForwardPage(list: GalleryList): boolean {
    return list.nextPage > 0 || list.nextGid.length > 0
  }

  private canLoadPreviousAfterJump(): boolean {
    return this.afterJump && !this.isLocalFavcat() && (this.prevPage >= 0 || this.prevGid.length > 0)
  }

  canJumpRemote(): boolean {
    return !this.isLocalFavcat() && !this.isLoading && !this.isLoadingMore
  }

  canJumpToPageNumber(): boolean {
    return this.canJumpRemote() && (this.nextPage >= 0 || this.prevPage >= 0 || this.maxPage > 0)
  }

  shouldJumpFirstPage(): boolean {
    return this.afterJump && !this.isLocalFavcat()
  }

  currentPageNumber(): number {
    if (this.prevPage >= 0) {
      return this.prevPage + 2
    }
    if (this.nextPage >= 0) {
      return this.nextPage
    }
    return 1
  }

  pageCount(): number {
    return this.maxPage > 0 ? this.maxPage + 1 : 0
  }

  private didPagingAdvance(requestedPage: number, requestedCursor: string, list: GalleryList): boolean {
    if (requestedPage >= 0) {
      return list.nextPage > 0 || list.nextGid.length > 0
    }
    return list.nextGid.length > 0 && list.nextGid !== requestedCursor
  }

  private lastVisibleGid(): string {
    const rows: EhGallery[] = this.dataSource.getAll()
    if (rows.length === 0) {
      return ''
    }
    return rows[rows.length - 1].gid
  }

  async reapplyTagTranslation(): Promise<void> {
    this.tagTranslationRun = this.tagTranslationRun + 1
    const run: number = this.tagTranslationRun
    const enabled: boolean = connectTagTranslationSettings().enabled
    const sourceRows: EhGallery[] = this.dataSource.getAll()
    const sourceCount: number = sourceRows.length
    const sourceRevision: number = this.dataSource.contentRevision()
    if (sourceCount === 0) {
      return
    }
    const snapshot: EhGallery[] = sourceRows.slice()
    const rows: EhGallery[] = enabled
      ? await this.translateRows(snapshot)
      : TagTranslationService.clearGalleriesTranslations(snapshot)
    if (
      run !== this.tagTranslationRun ||
      enabled !== connectTagTranslationSettings().enabled ||
      this.dataSource.getAll() !== sourceRows ||
      this.dataSource.totalCount() !== sourceCount ||
      this.dataSource.contentRevision() !== sourceRevision
    ) {
      return
    }
    this.dataSource.setData(rows)
    this.itemCount = this.dataSource.totalCount()
  }

  reapplyLocalBlockRules(): void {
    if (this.itemCount === 0) {
      return
    }
    const rows: EhGallery[] = LocalBlockService.filterGalleries(this.dataSource.getAll())
    if (rows.length === this.itemCount) {
      return
    }
    this.dataSource.setData(rows)
    this.itemCount = this.dataSource.totalCount()
    this.populationVersion = this.populationVersion + 1
  }

  async applyLocalBlockChange(): Promise<void> {
    this.reapplyLocalBlockRules()
    if (!this.isLoading && !this.isLoadingMore) {
      await this.load()
    }
  }

  /**
   * Favorites rows often carry only favTitle, not the numeric slot. If real favcat metadata arrives
   * after the rows were first rendered, re-resolve visible rows and replace the datasource so card
   * heart colors update in the current process instead of requiring an app restart.
   */
  resolveVisibleFavoriteSlotsFrom(favcats: Favcat[]): boolean {
    if (this.isLocalFavcat() || this.itemCount === 0 || favcats.length === 0) {
      return false
    }
    const result: FavcatSlotResolveResult =
      FavcatSlotResolver.resolvedCopies(this.dataSource.getAll(), favcats)
    if (!result.changed) {
      return false
    }
    this.dataSource.setData(result.rows)
    this.itemCount = this.dataSource.totalCount()
    return true
  }

  /**
   * Drop rows already in the list (and intra-page dupes / empty gids) before append. EH repeats the
   * boundary gallery across cursor page boundaries and the LazyForEach key is gid, so a duplicate gid
   * would churn/throw. Mirrors GalleryListViewModel.dedupeNew (the home VM's gid-keyed list guard).
   */
  private dedupeNew(rows: EhGallery[]): EhGallery[] {
    const seen: Set<string> = new Set<string>()
    this.dataSource.getAll().forEach((g: EhGallery) => seen.add(g.gid))
    const out: EhGallery[] = []
    rows.forEach((g: EhGallery) => {
      if (g.gid.length > 0 && !seen.has(g.gid)) {
        seen.add(g.gid)
        out.push(g)
      }
    })
    return out
  }

  /** First load / reload of the current favcat from page 1. `true` means this invocation still owns the result. */
  async load(force: boolean = false, orderChange: boolean = false): Promise<boolean> {
    if (this.isLoading && !force) {
      return false
    }
    // All page-1 reset paths funnel through load() — bump here so any in-flight loadMore is voided.
    // Keep current rows visible until the replacement page succeeds; selector switches must not
    // blank the whole Favorites body. Drop the old cursor immediately so a failed reload cannot
    // continue paging stale favcat/order data afterwards.
    const run: FavoritesFirstPageRun = this.beginFirstPageRun()
    this.isLoading = true
    this.errorMessage = ''
    this.nextGid = ''
    this.prevGid = ''
    this.nextPage = -1
    this.prevPage = -1
    this.maxPage = 0
    this.lastNext = ''
    this.lastPrev = ''
    this.afterJump = false
    this.hasMore = false
    try {
      await this.applyCachedFirstPageIfEmpty(run)
      if (!this.isCurrentFirstPageRun(run)) {
        return false
      }
      if (this.isLocalFavcat()) {
        const localRows: EhGallery[] = connectLocalFav().items
          .filter((g: EhGallery) => !LocalBlockService.isGalleryBlocked(g))
          .map((g: EhGallery) => g.copy())
        const translated: EhGallery[] = await this.translateRows(localRows)
        if (!this.isCurrentFirstPageRun(run)) {
          return false
        }
        this.dataSource.setData(translated)
        this.itemCount = this.dataSource.totalCount()
        this.populationVersion = this.populationVersion + 1
        this.favList = []
        DiagnosticLogger.info(
          'favorites',
          'load_local_done',
          `favcat=${this.favcat} rows=${this.itemCount}`,
        )
        return true
      }
      const list: GalleryList = await this.fetchPage('')
      if (!this.isCurrentFirstPageRun(run)) {
        return false
      }
      this.mergeFavList(list.favList)
      this.resolveFavcatSlots(list.gallerys)
      const rendered: boolean = await this.renderFirstPageRows(list, this.itemCount === 0, run, true, orderChange)
      if (!rendered) {
        return false
      }
      if (!this.isCurrentFirstPageRun(run)) {
        return false
      }
      this.nextGid = list.nextGid
      this.prevGid = list.prevGid
      this.nextPage = list.nextPage
      this.prevPage = list.prevPage
      this.maxPage = list.maxPage
      this.hasMore = this.hasForwardPage(list)
      DiagnosticLogger.info(
        'favorites',
        'load_done',
        `favcat=${this.favcat} order=${this.favOrder} rows=${list.gallerys.length} visible=${this.itemCount} nextPage=${this.nextPage} prevPage=${this.prevPage} nextHash=${DiagnosticLogger.ownerHash(this.nextGid)} prevHash=${DiagnosticLogger.ownerHash(this.prevGid)} hasMore=${this.hasMore}`,
      )
      return true
    } catch (err) {
      if (this.isCurrentFirstPageRun(run)) {
        this.errorMessage = EhErrorText.forUser(err)
        DiagnosticLogger.warn(
          'favorites',
          'load_failed',
          `favcat=${this.favcat} order=${this.favOrder} error=${(err as Error).message}`,
        )
      }
      return false
    } finally {
      if (this.isCurrentFirstPageRun(run)) {
        this.isLoading = false
      }
    }
  }

  /** Switch favcat slot ('a' = all, '0'-'9') and reload. */
  async selectFavcat(favcat: string): Promise<void> {
    if (this.favcat === favcat || this.isLoading) {
      return
    }
    this.favcat = favcat
    await this.load()
  }

  /** Pull-to-refresh: guarded so a concurrent loadMore can't interleave. */
  async refresh(afterPrepend?: (prependedCount: number) => void): Promise<void> {
    if (this.isLoading || this.isLoadingMore) {
      return
    }
    if (this.canLoadPreviousAfterJump()) {
      await this.loadPrevious(afterPrepend)
      return
    }
    await this.load()
  }

  async jumpToPage(pageNumber: number): Promise<boolean> {
    const requestedPage: number = pageNumber - 1
    const pageCount: number = this.pageCount()
    if (!this.canJumpRemote() || requestedPage < 0 || (pageCount > 0 && pageNumber > pageCount)) {
      return false
    }
    DiagnosticLogger.info(
      'favorites',
      'jump_page_enter',
      `favcat=${this.favcat} order=${this.favOrder} requestedPage=${requestedPage}`,
    )
    const run: FavoritesFirstPageRun = this.beginFirstPageRun()
    this.isLoading = true
    this.errorMessage = ''
    this.nextGid = ''
    this.prevGid = ''
    this.nextPage = -1
    this.prevPage = -1
    this.lastNext = ''
    this.lastPrev = ''
    this.hasMore = false
    try {
      const list: GalleryList = await this.fetchPage('', requestedPage, '')
      if (!this.isCurrentFirstPageRun(run)) {
        return false
      }
      this.mergeFavList(list.favList)
      this.resolveFavcatSlots(list.gallerys)
      const rendered: boolean = await this.renderFirstPageRows(list, this.itemCount === 0, run, false)
      if (!rendered || !this.isCurrentFirstPageRun(run)) {
        return false
      }
      this.nextGid = list.nextGid
      this.prevGid = list.prevGid
      this.nextPage = list.nextPage
      this.prevPage = list.prevPage
      this.maxPage = list.maxPage
      this.afterJump = true
      this.hasMore = this.hasForwardPage(list)
      DiagnosticLogger.info(
        'favorites',
        'jump_page_done',
        `favcat=${this.favcat} order=${this.favOrder} requestedPage=${requestedPage} rows=${list.gallerys.length} visible=${this.itemCount} nextPage=${this.nextPage} prevPage=${this.prevPage} nextHash=${DiagnosticLogger.ownerHash(this.nextGid)} prevHash=${DiagnosticLogger.ownerHash(this.prevGid)}`,
      )
      return true
    } catch (err) {
      if (this.isCurrentFirstPageRun(run)) {
        this.errorMessage = EhErrorText.forUser(err)
        DiagnosticLogger.warn(
          'favorites',
          'jump_page_failed',
          `favcat=${this.favcat} order=${this.favOrder} requestedPage=${requestedPage} error=${(err as Error).message}`,
        )
      }
      return false
    } finally {
      if (this.isCurrentFirstPageRun(run)) {
        this.isLoading = false
      }
    }
  }

  async jumpToDateAfter(seek: string): Promise<boolean> {
    const dateText: string = seek.trim()
    if (!this.canJumpRemote() || dateText.length === 0) {
      return false
    }
    DiagnosticLogger.info(
      'favorites',
      'jump_date_after_enter',
      `favcat=${this.favcat} order=${this.favOrder} seek=${dateText}`,
    )
    const run: FavoritesFirstPageRun = this.beginFirstPageRun()
    this.isLoading = true
    this.errorMessage = ''
    this.nextGid = ''
    this.prevGid = ''
    this.nextPage = -1
    this.prevPage = -1
    this.maxPage = 0
    this.lastNext = ''
    this.lastPrev = ''
    this.hasMore = false
    try {
      const list: GalleryList = await this.fetchPage('', -1, '', dateText)
      if (!this.isCurrentFirstPageRun(run)) {
        return false
      }
      this.mergeFavList(list.favList)
      this.resolveFavcatSlots(list.gallerys)
      const rendered: boolean = await this.renderFirstPageRows(list, this.itemCount === 0, run, false)
      if (!rendered || !this.isCurrentFirstPageRun(run)) {
        return false
      }
      this.nextGid = list.nextGid
      this.prevGid = list.prevGid
      this.nextPage = list.nextPage
      this.prevPage = list.prevPage
      this.maxPage = list.maxPage
      this.afterJump = true
      this.hasMore = this.hasForwardPage(list)
      DiagnosticLogger.info(
        'favorites',
        'jump_date_after_done',
        `favcat=${this.favcat} order=${this.favOrder} seek=${dateText} rows=${list.gallerys.length} visible=${this.itemCount} nextPage=${this.nextPage} prevPage=${this.prevPage} nextHash=${DiagnosticLogger.ownerHash(this.nextGid)} prevHash=${DiagnosticLogger.ownerHash(this.prevGid)}`,
      )
      return true
    } catch (err) {
      if (this.isCurrentFirstPageRun(run)) {
        this.errorMessage = EhErrorText.forUser(err)
        DiagnosticLogger.warn(
          'favorites',
          'jump_date_after_failed',
          `favcat=${this.favcat} order=${this.favOrder} seek=${dateText} error=${(err as Error).message}`,
        )
      }
      return false
    } finally {
      if (this.isCurrentFirstPageRun(run)) {
        this.isLoading = false
      }
    }
  }

  async jumpFirstPage(): Promise<boolean> {
    if (this.isLoading || this.isLoadingMore) {
      return false
    }
    DiagnosticLogger.info(
      'favorites',
      'jump_first_page_enter',
      `favcat=${this.favcat} order=${this.favOrder} afterJump=${this.afterJump}`,
    )
    const committed: boolean = await this.load()
    DiagnosticLogger.info(
      'favorites',
      'jump_first_page_done',
      `favcat=${this.favcat} order=${this.favOrder} visible=${this.itemCount}`,
    )
    return committed
  }

  private async loadPrevious(afterPrepend?: (prependedCount: number) => void): Promise<number> {
    const requestedPage: number = this.prevPage
    const requestedPrev: string = this.prevGid
    if (requestedPage < 0 && requestedPrev.length === 0) {
      DiagnosticLogger.info(
        'favorites',
        'loadprev_no_cursor',
        `favcat=${this.favcat} order=${this.favOrder}`,
      )
      return 0
    }
    const requestKey: string = requestedPage >= 0
      ? `page:${requestedPage}:from:${requestedPrev}`
      : `prev:${requestedPrev}`
    if (requestKey === this.lastPrev && this.errorMessage.length === 0) {
      DiagnosticLogger.info(
        'favorites',
        'loadprev_repeated_cursor',
        `favcat=${this.favcat} order=${this.favOrder} requestHash=${DiagnosticLogger.ownerHash(requestKey)}`,
      )
      return 0
    }
    this.isLoading = true
    this.errorMessage = ''
    const myEpoch: number = this.epoch
    DiagnosticLogger.info(
      'favorites',
      'loadprev_start',
      `favcat=${this.favcat} order=${this.favOrder} requestHash=${DiagnosticLogger.ownerHash(requestKey)} epoch=${myEpoch}`,
    )
    try {
      const list: GalleryList = await this.fetchPage(
        '',
        requestedPage,
        requestedPage >= 0 ? requestedPrev : '',
        '',
        requestedPage >= 0 ? '' : requestedPrev,
      )
      if (this.epoch !== myEpoch) {
        DiagnosticLogger.info(
          'favorites',
          'loadprev_stale_drop',
          `favcat=${this.favcat} order=${this.favOrder} requestEpoch=${myEpoch} currentEpoch=${this.epoch}`,
        )
        return 0
      }
      const fresh: EhGallery[] = await this.translateRows(this.dedupeNew(list.gallerys))
      if (this.epoch !== myEpoch) {
        DiagnosticLogger.info(
          'favorites',
          'loadprev_stale_drop',
          `favcat=${this.favcat} order=${this.favOrder} requestEpoch=${myEpoch} currentEpoch=${this.epoch}`,
        )
        return 0
      }
      // Keep the parsed slot metadata in the same ownership boundary as the rows. Otherwise a page
      // whose translation yielded across an account/site/order change could still leak its old labels
      // into the retained VM even though its rows are discarded.
      this.mergeFavList(list.favList)
      this.resolveFavcatSlots(fresh)
      if (fresh.length > 0) {
        this.dataSource.prependData(fresh)
        this.itemCount = this.dataSource.totalCount()
        if (afterPrepend) {
          afterPrepend(fresh.length)
        }
      }
      this.prevGid = list.prevGid
      this.prevPage = list.prevPage
      this.maxPage = list.maxPage
      this.lastPrev = requestKey
      DiagnosticLogger.info(
        'favorites',
        'loadprev_done',
        `favcat=${this.favcat} order=${this.favOrder} requestHash=${DiagnosticLogger.ownerHash(requestKey)} incoming=${list.gallerys.length} fresh=${fresh.length} total=${this.itemCount} prevPage=${this.prevPage} prevHash=${DiagnosticLogger.ownerHash(this.prevGid)}`,
      )
      this.isLoading = false
      return fresh.length
    } catch (err) {
      if (this.epoch === myEpoch) {
        this.errorMessage = EhErrorText.forUser(err)
      }
      DiagnosticLogger.warn(
        'favorites',
        'loadprev_failed',
        `favcat=${this.favcat} order=${this.favOrder} requestHash=${DiagnosticLogger.ownerHash(requestKey)} error=${(err as Error).message}`,
      )
    }
    if (this.epoch === myEpoch) {
      this.isLoading = false
    }
    return 0
  }

  async loadMore(): Promise<void> {
    if (this.isLocalFavcat() || this.isLoading || this.isLoadingMore || !this.hasMore) {
      return
    }
    const page: number = this.nextPage
    const from: string = page >= 0 ? this.lastVisibleGid() : ''
    const cursor: string = page >= 0 ? from : this.nextGid
    const requestKey: string = page >= 0 ? `page:${page}:from:${from}` : `next:${cursor}`
    if (cursor.length === 0) {
      this.hasMore = false
      DiagnosticLogger.info(
        'favorites',
        'loadmore_no_cursor',
        `favcat=${this.favcat} order=${this.favOrder} page=${page}`,
      )
      return
    }
    if (requestKey === this.lastNext && this.errorMessage.length === 0) {
      this.hasMore = false
      DiagnosticLogger.warn(
        'favorites',
        'loadmore_duplicate_cursor',
        `favcat=${this.favcat} order=${this.favOrder} requestHash=${DiagnosticLogger.ownerHash(requestKey)}`,
      )
      return
    }
    this.isLoadingMore = true
    this.errorMessage = ''
    const myEpoch: number = this.epoch
    DiagnosticLogger.info(
      'favorites',
      'loadmore_start',
      `favcat=${this.favcat} order=${this.favOrder} page=${page} cursorHash=${DiagnosticLogger.ownerHash(cursor)} fromHash=${DiagnosticLogger.ownerHash(from)} epoch=${myEpoch}`,
    )
    try {
      const list: GalleryList = await this.fetchPage(
        page >= 0 ? '' : cursor,
        page,
        from,
      )
      // A favcat switch / order toggle / refresh landed while this fetch was in flight → these rows
      // belong to the OLD favcat/order. Drop them rather than mixing them into the new list.
      if (this.epoch !== myEpoch) {
        DiagnosticLogger.warn(
          'favorites',
          'loadmore_stale_drop',
          `favcat=${this.favcat} order=${this.favOrder} requestEpoch=${myEpoch} currentEpoch=${this.epoch}`,
        )
      } else {
        const fresh: EhGallery[] = await this.translateRows(this.dedupeNew(list.gallerys))
        if (this.epoch !== myEpoch) {
          DiagnosticLogger.warn(
            'favorites',
            'loadmore_stale_drop',
            `favcat=${this.favcat} order=${this.favOrder} requestEpoch=${myEpoch} currentEpoch=${this.epoch}`,
          )
        } else {
          this.resolveFavcatSlots(fresh)
          if (fresh.length > 0) {
            this.dataSource.appendData(fresh)
            this.itemCount = this.dataSource.totalCount()
          }
          this.nextGid = list.nextGid
          this.nextPage = list.nextPage
          this.maxPage = list.maxPage
          this.lastNext = requestKey
          // Do not let dedupe decide pagination. EH/eros_fe continue by page/cursor progress; fresh rows
          // only decide whether there is anything visible to append in this gid-keyed list.
          this.hasMore = this.didPagingAdvance(page, cursor, list)
          DiagnosticLogger.info(
            'favorites',
            'loadmore_done',
            `favcat=${this.favcat} order=${this.favOrder} requestedPage=${page} rawRows=${list.gallerys.length} freshRows=${fresh.length} total=${this.itemCount} nextPage=${this.nextPage} nextHash=${DiagnosticLogger.ownerHash(this.nextGid)} hasMore=${this.hasMore}`,
          )
        }
      }
    } catch (err) {
      if (this.epoch === myEpoch) {
        this.errorMessage = EhErrorText.forUser(err)
        DiagnosticLogger.warn(
          'favorites',
          'loadmore_failed',
          `favcat=${this.favcat} order=${this.favOrder} page=${page} cursorHash=${DiagnosticLogger.ownerHash(cursor)} error=${(err as Error).message}`,
        )
      }
    }
    if (this.epoch === myEpoch) {
      this.isLoadingMore = false
    }
  }

  canLoadMore(): boolean {
    return this.hasMore && !this.isLoadingMore && this.errorMessage.length === 0
  }

  applyFavoriteMutation(gid: string, favcat: string, favTitle: string): void {
    if (gid.length === 0 || this.itemCount === 0 || this.isLocalFavcat()) {
      return
    }
    const current: EhGallery[] = this.dataSource.getAll()
    const stillInCurrentFavcat: boolean =
      favcat.length > 0 && (this.favcat === 'a' || this.favcat === favcat)
    let changed: boolean = false
    // A favorite moved out of the current favcat removes its row; the survivors reflow continuously.
    // An in-place favcat/favTitle update only redraws the heart, it is not a population change.
    let removed: boolean = false
    if (!stillInCurrentFavcat) {
      for (let index: number = current.length - 1; index >= 0; index--) {
        if (current[index].gid === gid && this.dataSource.removeDataAt(index)) {
          changed = true
          removed = true
        }
      }
    } else {
      for (let index: number = 0; index < current.length; index++) {
        const g: EhGallery = current[index]
        if (g.gid !== gid) {
          continue
        }
        const next: EhGallery = g.copy()
        next.favcat = favcat
        next.favTitle = favTitle
        if (this.dataSource.replaceDataAt(index, next)) {
          changed = true
        }
      }
    }
    if (changed) {
      this.itemCount = this.dataSource.totalCount()
      if (removed) {
        this.populationVersion = this.populationVersion + 1
      }
    }
  }

  applyRatingMutation(
    gid: string,
    userRating: number,
    averageRating: number,
    ratingCount: string,
    colorRating: string,
  ): void {
    if (gid.length === 0 || this.itemCount === 0) {
      return
    }
    const current: EhGallery[] = this.dataSource.getAll()
    for (let index: number = 0; index < current.length; index++) {
      const g: EhGallery = current[index]
      if (g.gid === gid) {
        const next: EhGallery = g.copy()
        next.ratingFallBack = userRating
        next.rating = averageRating
        next.ratingCount = ratingCount
        next.colorRating = colorRating
        next.isRated = true
        this.dataSource.replaceDataAt(index, next)
      }
    }
  }
}
