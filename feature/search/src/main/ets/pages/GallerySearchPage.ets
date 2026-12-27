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
  ReaderParams,
  EhUrlRouter,
  EhConstants,
  EhTagSuggestion,
  EhTagSuggestionDisplay,
  QueryTag,
  TagQuery,
  TagRelation,
  TagTranslationService,
  GalleryRef,
  ImagePageRouteService,
  ImagePageRouteTarget,
  DiagnosticLogger,
  PageLoadingState,
  PageErrorState,
  CardEmptyState,
  AppStrings,
  LoadingFooter,
  PullRefreshListScaffold,
  PullRefreshController,
  connectNavStack,
  connectReaderOverlayNavigation,
  SearchFilterState,
  connectSearchFilter,
  SEARCH_SCOPE_FAVORITE,
  SEARCH_SCOPE_GALLERY,
  SEARCH_SCOPE_WATCHED,
  connectListMode,
  ListModeState,
  ListMode,
  connectSearchHistory,
  SearchHistoryState,
  connectTagTranslationSettings,
  TagTranslationSettingsState,
  connectUserTagSignal,
  UserTagSignal,
  SearchHistorySettings,
  SearchFilterSettings,
  connectLayoutSafeArea,
  LayoutSafeAreaState,
  ContentSidePadding,
  CutoutRect,
  viewportFromArea,
  Favcat,
  FavSelectionState,
  connectFavSelection,
  immersiveTitleBarOpts,
  SearchPageParams,
  GalleryFavoriteMutationState,
  connectGalleryFavoriteMutation,
  GalleryRatingMutationState,
  connectGalleryRatingMutation,
  appSheetOptions,
  LocalBlockState,
  connectLocalBlock,
  GalleryDetailTransitionCoordinator,
  GalleryListReorderState,
  connectGalleryListReorder,
  ReorderRect,
  GalleryLayoutHostAdapter,
} from 'shared'
import { common } from '@kit.AbilityKit'
import { BottomBuilderShowType, HdsNavDestination, HideMode } from '@kit.UIDesignKit'
import { ComponentContent, KeyboardAvoidMode, promptAction, UIContext } from '@kit.ArkUI'
import { SearchViewModel } from '../viewmodel/SearchViewModel'
import { SearchFilterSheet } from '../components/SearchFilterSheet'
import { SearchPageFieldCCBuilder, SearchPageFieldState } from '../components/SearchPageField'
import { SearchSessionState } from '../state/SearchSessionState'

const SEARCH_FIELD_BOTTOM_HEIGHT: number = ThemeConstants.TITLE_BAR_HEIGHT + ThemeConstants.SPACE_SM
const SEARCH_HISTORY_CHIP_ANIM_DURATION: number = 180

/**
 * Table-site search — a PUSHED page (eros_fe pushes a dedicated search page from the gallery
 * appbar's search icon, custom_tabbar_page.dart:219-229; NOT a bottom tab). The title area keeps
 * the native back button, current search scope title, and page-level actions; the search INPUT is
 * pinned in the HDS title bar bottomBuilder. It reacts to a page-owned field state (not the app-wide
 * search bus) so stacked Search(A) -> Detail -> Search(B) sessions do not steal each other's query.
 * Action-seeded tag/uploader searches arrive as SearchPageParams.initialQuery route params.
 */
@ComponentV2
export struct GallerySearchPage {
  @Local vm: SearchViewModel = new SearchViewModel();
  @Local filter: SearchFilterState = connectSearchFilter();
  @Local session: SearchSessionState = new SearchSessionState();
  @Local listMode: ListModeState = connectListMode();
  @Local history: SearchHistoryState = connectSearchHistory();
  @Local tagTranslation: TagTranslationSettingsState = connectTagTranslationSettings();
  @Local tagSig: UserTagSignal = connectUserTagSignal();
  @Local layout: LayoutSafeAreaState = connectLayoutSafeArea();
  @Local favSel: FavSelectionState = connectFavSelection();
  @Local favoriteMutation: GalleryFavoriteMutationState = connectGalleryFavoriteMutation();
  @Local ratingMutation: GalleryRatingMutationState = connectGalleryRatingMutation();
  @Local localBlock: LocalBlockState = connectLocalBlock();
  @Local historyTranslations: Map<string, string> = new Map<string, string>();
  @Local showFilter: boolean = false;
  @Local listContentWidth: number = 0;
  @Local imagePageErrorUrl: string = '';
  @Local imagePageResolving: boolean = false;
  // A recognized whole-field EH URL is rendered as the first-class action in the same content slot
  // as tag suggestions. This is the permission-free counterpart to clipboard auto-detection: the
  // user pastes explicitly, sees what will happen, then chooses the navigation action.
  @Local directOpenUrl: string = '';
  @Local fieldState: SearchPageFieldState = new SearchPageFieldState();
  private stack: NavPathStack = connectNavStack().stack;
  private scroller: Scroller = new Scroller();
  private suggestionScroller: Scroller = new Scroller();
  private historyScroller: Scroller = new Scroller();
  private refreshController: PullRefreshController = new PullRefreshController();
  private galleryDetailTransitionScope: string = GalleryDetailTransitionCoordinator.allocateScope('search');
  private selectedJumpDate: Date = new Date();
  private historyTranslationRun: number = 0;
  // Search field hosted in this pushed page's HDS title-bar bottomBuilder — cached ONCE (re-issuing
  // the titleBar opts must reuse the same field instance, not remount it and flap the IME).
  private fieldContent: ComponentContent<SearchPageFieldState> | null = null;
  // Continuous list reorder motion: a survivor of a data change is moved from its old measured window
  // position to the new one; a fresh item fades in at its landing spot. Shared coordinator, so the
  // same stagger/speed profile and settle window as every other gallery list (see MotionPolicy).
  private listReorder: GalleryListReorderState = connectGalleryListReorder();
  private windowHeight: number = 0;
  private visibleStart: number = 0;
  private visibleEnd: number = 0;
  // Unique foreground host identity for this pushed search page (Koma keeps one controller per list).
  private layoutOwnerKey: string = 'search:' + this.galleryDetailTransitionScope;

  private layoutRootId(): string {
    return `search-list-layout-root-${this.galleryDetailTransitionScope}`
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
  // Only measure/animate while this destination is on screen; a change committed behind the detail
  // page must not measure hidden geometry or move cards nobody can see.
  // Reactive because the scaffolds' pinchMotionOwnerKey is derived from it in build().
  @Local searchVisible: boolean = false;

  private syncLayoutHost(): void {
    if (this.searchVisible) {
      this.layoutAdapter.activate(this.layoutOwnerKey)
    } else {
      this.layoutAdapter.deactivate()
    }
  }

  aboutToAppear(): void {
    this.feed.bind(this.vm.dataSource, this.galleryDetailTransitionScope, this.listMode.mode)
    this.vm.setContext(this.ctx())
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE)
    this.refreshHistoryTranslations()
  }

  aboutToDisappear(): void {
    this.reorderSeq++
    this.feed.detach(this.vm.dataSource)
    this.layoutAdapter.deactivate()
    this.layoutAdapter.resetMotion()
    SearchFilterSettings.flush(this.ctx())
    this.vm.dataSource.cancelQueuedCoverPrefetches()
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.OFFSET)
  }

  private ensureFieldContent(): ComponentContent<SearchPageFieldState> {
    if (this.fieldContent === null) {
      this.fieldContent = new ComponentContent<SearchPageFieldState>(
        this.getUIContext(),
        wrapBuilder<[SearchPageFieldState]>(SearchPageFieldCCBuilder),
        this.fieldState,
      )
    }
    return this.fieldContent
  }

  private searchBottomBuilder(content: ComponentContent<SearchPageFieldState>): Record<string, Object> {
    return {
      'builderComponent': content,
      'height': SEARCH_FIELD_BOTTOM_HEIGHT,
      'showType': BottomBuilderShowType.DIRECTLY_SHOW,
    }
  }

  private scopeTitle(): ResourceStr {
    if (this.session.scope === SEARCH_SCOPE_FAVORITE) {
      if (this.session.favoriteFavcat === 'a') {
        return $r('app.string.search_scope_favorite')
      }
      const selected: Favcat | undefined = this.favSel.favList.find(
        (fc: Favcat): boolean => fc.favId === this.session.favoriteFavcat,
      )
      const title: string = selected !== undefined ? selected.favTitle : this.session.favoriteFavcat
      return AppStrings.get('search_scope_favorite_named').replace('%s', title)
    }
    if (this.session.scope === SEARCH_SCOPE_WATCHED) {
      return $r('app.string.search_scope_watched')
    }
    return $r('app.string.search_scope_gallery')
  }

  // Title text carries the active scope while the field lives in bottomBuilder; shares the app's
  // immersive title-bar style so the status/title/search bar gets the same GRADIENT_BLUR backdrop.
  private searchTitleBar(): Record<string, Object> {
    const title: Record<string, Object> = { 'mainTitle': this.scopeTitle() }
    const content: Record<string, Object> = {
      'title': title,
      'bottomBuilder': this.searchBottomBuilder(this.ensureFieldContent()),
      'menu': this.searchMenu(),
    }
    return immersiveTitleBarOpts(content)
  }

  private searchMenu(): Record<string, Object> {
    const filterInner: Record<string, Object> = {
      'componentId': 'nexte-search-filter',
      'label': $r('app.string.filter'),
      'icon': $r('sys.symbol.funnel'),
      'isEnabled': true,
      'action': () => {
        this.showFilter = true
      },
    }
    const dateJumpInner: Record<string, Object> = {
      'label': $r('app.string.gallery_jump_date_after'),
      'icon': $r('sys.symbol.clock'),
      'isEnabled': this.vm.canJumpToDateAfter(),
      'action': () => {
        this.openDateJumpAfterDialog()
      },
    }
    const items: Record<string, Object>[] = [{ 'content': filterInner }, { 'content': dateJumpInner }]
    return { 'value': items, 'maxCount': 2 }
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

  @Monitor('tagTranslation.enabled')
  onTagTranslationChange(): void {
    this.vm.reapplyTagTranslation()
    this.refreshHistoryTranslations()
  }

  @Monitor('history.items')
  onSearchHistoryItemsChange(): void {
    this.refreshHistoryTranslations()
  }

  @Monitor('history.translateEnabled')
  onSearchHistoryTranslateChange(): void {
    this.refreshHistoryTranslations()
  }

  @Monitor('localBlock.version')
  async onLocalBlockChange(): Promise<void> {
    await this.vm.applyLocalBlockChange()
  }

  @Monitor('fieldState.submitSeq')
  onSubmit(): void {
    this.runQuery(this.fieldState.keyword)
    this.vm.clearSuggestions()
  }

  @Monitor('fieldState.keyword')
  onKeywordChange(): void {
    const keyword: string = this.fieldState.keyword.trim()
    if (keyword.length === 0) {
      this.directOpenUrl = ''
      this.clearQueryToHistory()
      this.vm.clearSuggestions()
      return
    }
    const directUrl: string = this.recognizedDirectUrl(keyword)
    if (directUrl.length > 0) {
      this.directOpenUrl = directUrl
      this.vm.clearSuggestions()
      return
    }
    this.directOpenUrl = ''
    if (this.vm.isCurrentQuery(keyword)) {
      this.vm.clearSuggestions()
      return
    }
    this.vm.scheduleTagSuggest(this.fieldState.keyword, this.ctx())
  }

  /**
   * Recognize only a complete field value, matching eros_fe's `searchText.isURL` boundary. The
   * shared extractor also normalizes a browser-copied schemeless EH address, but surrounding prose
   * stays an ordinary query and never turns into an unexpected navigation action.
   */
  private recognizedDirectUrl(value: string): string {
    const trimmed: string = value.trim()
    if (trimmed.length === 0 || trimmed.includes(' ')) {
      return ''
    }
    const extracted: string | null = EhUrlRouter.extractFirstHandleableUrl(trimmed)
    if (extracted === null) {
      return ''
    }
    const normalizedInput: string = trimmed.startsWith('http://') || trimmed.startsWith('https://') ?
      trimmed : `https://${trimmed}`
    const canonicalInput: string = normalizedInput.endsWith('/') ?
      normalizedInput.substring(0, normalizedInput.length - 1) : normalizedInput
    return canonicalInput === extracted ? extracted : ''
  }

  private static pad2(value: number): string {
    return value < 10 ? `0${value}` : `${value}`
  }

  private static formatDate(value: Date): string {
    const month: number = value.getMonth() + 1
    const day: number = value.getDate()
    return `${value.getFullYear()}-${GallerySearchPage.pad2(month)}-${GallerySearchPage.pad2(day)}`
  }

  private openDateJumpAfterDialog(): void {
    if (!this.vm.canJumpToDateAfter()) {
      return
    }
    this.getUIContext().showDatePickerDialog({
      start: new Date(2007, 2, 20),
      end: new Date(),
      selected: this.selectedJumpDate,
      onDateAccept: (value: Date) => {
        this.selectedJumpDate = value
        const seek: string = GallerySearchPage.formatDate(value)
        this.vm.jumpToDateAfter(seek)
          .then((ok: boolean) => {
            if (ok) {
              setTimeout(() => {
                if (GalleryFeedLayout.supports(this.listMode.mode)) {
                  this.scroller.scrollTo({ xOffset: 0, yOffset: 0 })
                } else {
                  this.scroller.scrollToIndex(0)
                }
              }, 50)
            }
          })
          .catch((_error: Error) => {
          })
      },
    })
  }

  private formatSuggestionQuery(s: EhTagSuggestion): string {
    return EhConstants.exactTagSearchQuery(s.namespace, s.text)
  }

  private suggestionNamespaceLabel(namespace: string): string {
    return EhTagSuggestionDisplay.namespaceLabel(namespace)
  }

  private suggestionTitle(s: EhTagSuggestion): string {
    const localizedTitle: string = EhTagSuggestionDisplay.localizedTitle(s)
    return localizedTitle.length > 0 ?
      localizedTitle :
      this.formatSuggestionQuery(s)
  }

  private suggestionSubtitle(s: EhTagSuggestion): string {
    const query: string = this.formatSuggestionQuery(s)
    if (s.displayName.length > 0) {
      return query
    }
    if (s.namespace.length > 0) {
      return `${AppStrings.get('search_suggestion_namespace')}${EhConstants.expandNamespace(s.namespace)}`
    }
    return ''
  }

  private replaceLastToken(query: string, replacement: string): string {
    const trimmedRight: string = query.replace(/\s+$/, '')
    const m: RegExpMatchArray | null = trimmedRight.match(/^(.*[ ;"])?([^ ;"]*)$/)
    const prefix: string = m !== null && m[1] !== undefined ? m[1] : ''
    return `${prefix}${replacement} `
  }

  private acceptSuggestion(s: EhTagSuggestion): void {
    const next: string = this.replaceLastToken(this.fieldState.keyword, this.formatSuggestionQuery(s))
    this.fieldState.keyword = next
    this.fieldState.seedSeq = this.fieldState.seedSeq + 1
    this.vm.clearSuggestions()
    TagTranslationService.touchSuggestion(this.ctx(), s).then(() => {})
  }

  /**
   * Single entry point for a submitted query. A pasted BARE gallery/image-page URL jumps straight to
   * the gallery/reader (eros_fe regGalleryUrl/regGalleryPageUrl → _jumpToUrl); otherwise record
   * history and search. Empty ordinary search never implicitly browses by filter; it returns to
   * history/blank so filter edits do not surprise-trigger network requests.
   */
  private runQuery(query: string): void {
    const trimmed: string = query.trim()
    this.imagePageErrorUrl = ''
    const directUrl: string = this.recognizedDirectUrl(trimmed)
    if (directUrl.length > 0) {
      const ref: GalleryRef | null = EhUrlRouter.parseGallery(directUrl)
      if (ref !== null) {
        this.stack.pushPathByName('GalleryDetail', new GalleryDetailParams(ref.gid, ref.token))
        return
      }
      if (EhUrlRouter.parseImagePage(directUrl) !== null) {
        this.openImagePageUrl(directUrl)
        return
      }
    }
    if (trimmed.length === 0) {
      this.clearQueryToHistory()
      return
    }
    if (trimmed.length > 0) {
      this.recordHistory(trimmed)
    }
    this.vm.search(trimmed)
  }

  private openRecognizedUrl(): void {
    if (this.directOpenUrl.length > 0) {
      this.runQuery(this.directOpenUrl)
    }
  }

  private directLinkTitle(): Resource {
    return EhUrlRouter.parseGallery(this.directOpenUrl) !== null ?
      $r('app.string.search_open_gallery_link') : $r('app.string.search_open_image_link')
  }

  private openImagePageUrl(url: string): void {
    this.imagePageErrorUrl = ''
    this.imagePageResolving = true
    ImagePageRouteService.resolve(url)
      .then((target: ImagePageRouteTarget) => {
        this.imagePageResolving = false
        connectReaderOverlayNavigation().open(
          new ReaderParams(target.gid, target.token, target.index, target.fileCount, '', [target.seedImage], 0, 0),
        )
      })
      .catch((err: Error) => {
        this.imagePageResolving = false
        DiagnosticLogger.warn('search', 'image_page_jump_failed', err.message)
        this.imagePageErrorUrl = url
      })
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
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

  private galleryDetailSourceSurfaceId(): string {
    return GalleryDetailTransitionCoordinator.sourceSurfaceId(
      this.galleryDetailTransitionScope,
      this.listMode.mode,
    )
  }

  private openGalleryDetail(g: EhGallery, mode: string = this.listMode.mode,
    sourceCurrent: () => boolean = (): boolean => true): void {
    GalleryDetailTransitionCoordinator.open(
      this.getUIContext(),
      this.galleryDetailSourceId(g, mode),
      g.gid,
      () => {
        this.stack.pushPathByName(
          'GalleryDetail',
          new GalleryDetailParams(
            g.gid,
            g.token,
            g.thumbUrl,
            g.title(),
            g.fileCount,
            g.imgWidth,
            g.imgHeight,
            g.copy(),
          ),
        )
      },
      this.galleryDetailSourceCoverId(g, mode),
      g.thumbUrl,
      this.galleryDetailSourceSurfaceId(),
      modeDetailSourceRadius(mode),
      sourceCurrent,
      g,
      mode,
    )
  }

  private recordHistory(query: string): void {
    SearchHistorySettings.add(this.ctx(), query)
  }

  private clearQueryToHistory(): void {
    this.imagePageErrorUrl = ''
    this.imagePageResolving = false
    this.vm.clearSearchState()
  }

  // Tap a recent-search chip: fill the title-bar field (seedSeq) and run it.
  private searchFromHistory(query: string): void {
    this.fieldState.keyword = query
    this.fieldState.seedSeq = this.fieldState.seedSeq + 1
    this.runQuery(query)
  }

  private deleteSearchHistory(query: string): void {
    SearchHistorySettings.remove(this.ctx(), query)
    promptAction.showToast({ message: $r('app.string.search_history_deleted') })
  }

  private clearAllSearchHistory(): void {
    SearchHistorySettings.clear(this.ctx())
  }

  private relationPrefix(relation: number): string {
    if (relation === TagRelation.NOT) {
      return '-'
    }
    if (relation === TagRelation.OR) {
      return '~'
    }
    return ''
  }

  private historyRawPart(tag: QueryTag): string {
    const prefix: string = this.relationPrefix(tag.relation)
    if (tag.namespace.length > 0) {
      return `${prefix}${tag.namespace}:${tag.text}`
    }
    return `${prefix}${tag.text}`
  }

  private historyTranslatedPart(tag: QueryTag, translated: string): string {
    const prefix: string = this.relationPrefix(tag.relation)
    if (tag.namespace.length > 0) {
      return `${prefix}${this.suggestionNamespaceLabel(tag.namespace)}:${translated}`
    }
    return `${prefix}${translated}`
  }

  private historyFullTag(tag: QueryTag): string {
    const text: string = this.historyTranslationKeyText(tag.text)
    if (tag.namespace.length > 0) {
      return `${EhConstants.expandNamespace(tag.namespace)}:${text}`
    }
    return `misc:${text}`
  }

  private historyTranslationKeyText(value: string): string {
    let text: string = EhConstants.canonicalTagText(value).trim().toLowerCase()
    if (text.startsWith('"')) {
      text = text.substring(1).trim()
    }
    if (text.endsWith('"')) {
      text = text.substring(0, text.length - 1).trim()
    }
    if (text.endsWith('$')) {
      text = text.substring(0, text.length - 1).trim()
    }
    if (text.endsWith('"')) {
      text = text.substring(0, text.length - 1).trim()
    }
    return text
  }

  private translateHistoryQueryFromCache(query: string, tagTranslations: Map<string, string>): string {
    const tags: QueryTag[] = TagQuery.parse(query)
    if (tags.length === 0) {
      return ''
    }
    const parts: string[] = []
    let changed: boolean = false
    for (let i = 0; i < tags.length; i++) {
      const tag: QueryTag = tags[i]
      const fullTag: string = this.historyFullTag(tag)
      const translated: string | undefined = tagTranslations.get(fullTag)
      if (translated !== undefined && translated.length > 0 && translated !== fullTag && translated !== tag.text) {
        parts.push(this.historyTranslatedPart(tag, translated))
        changed = true
      } else {
        parts.push(this.historyRawPart(tag))
      }
    }
    return changed ? parts.join('   ') : ''
  }

  private collectHistoryFullTags(items: string[]): string[] {
    const seen: Set<string> = new Set<string>()
    const out: string[] = []
    for (let i = 0; i < items.length; i++) {
      const tags: QueryTag[] = TagQuery.parse(items[i])
      for (let j = 0; j < tags.length; j++) {
        const fullTag: string = this.historyFullTag(tags[j])
        if (fullTag.length > 0 && !seen.has(fullTag)) {
          seen.add(fullTag)
          out.push(fullTag)
        }
      }
    }
    return out
  }

  private async refreshHistoryTranslations(): Promise<void> {
    this.historyTranslationRun = this.historyTranslationRun + 1
    const run: number = this.historyTranslationRun
    if (this.history.items.length === 0) {
      this.applyHistoryTranslations(new Map<string, string>())
      return
    }
    const items: string[] = this.history.items.slice()
    const missingItems: string[] = []
    const next: Map<string, string> = new Map<string, string>()
    for (let i = 0; i < items.length; i++) {
      const query: string = items[i]
      const cached: string | undefined = this.historyTranslations.get(query)
      if (cached !== undefined) {
        next.set(query, cached)
      } else {
        missingItems.push(query)
      }
    }
    if (missingItems.length === 0) {
      if (next.size !== this.historyTranslations.size) {
        this.applyHistoryTranslations(next)
      }
      return
    }
    const tagTranslations: Map<string, string> = await TagTranslationService.translateFullTagsAsync(
      this.ctx(),
      this.collectHistoryFullTags(missingItems),
    )
    for (let i = 0; i < missingItems.length; i++) {
      if (run !== this.historyTranslationRun) {
        return
      }
      const query: string = missingItems[i]
      next.set(query, this.translateHistoryQueryFromCache(query, tagTranslations))
    }
    if (run === this.historyTranslationRun) {
      this.applyHistoryTranslations(next)
    }
  }

  private applyHistoryTranslations(next: Map<string, string>): void {
    this.getUIContext().animateTo(
      { duration: SEARCH_HISTORY_CHIP_ANIM_DURATION, curve: Curve.EaseOut },
      () => {
        this.historyTranslations = next
      },
    )
  }

  private historyTranslation(query: string): string {
    const translated: string | undefined = this.historyTranslations.get(query)
    return translated !== undefined ? translated : ''
  }

  private toggleHistoryTranslation(): void {
    const nextEnabled: boolean = !this.history.translateEnabled
    DiagnosticLogger.info(
      'search',
      'history_translate_toggle',
      `from=${this.history.translateEnabled ? 'on' : 'off'} to=${nextEnabled ? 'on' : 'off'}`,
    )
    this.getUIContext().animateTo(
      { duration: SEARCH_HISTORY_CHIP_ANIM_DURATION, curve: Curve.EaseOut },
      () => {
        SearchHistorySettings.setTranslateEnabled(this.ctx(), nextEnabled)
      },
    )
  }

  @Builder
  private HistoryTranslateButton() {
    Button({ type: ButtonType.Circle, stateEffect: true }) {
      SymbolGlyph($r('sys.symbol.translate'))
        .fontSize(ThemeConstants.SYMBOL_SIZE_ACTION)
        .fontColor([
          this.history.translateEnabled
            ? ThemeConstants.BRAND_PRIMARY
            : $r('sys.color.font_tertiary'),
        ])
    }
    .onClick(() => {
      this.toggleHistoryTranslation()
    })
    .width(28)
    .height(28)
    .backgroundColor(Color.Transparent)
    .padding(0)
    .accessibilityText($r('app.string.tag_translation_title'))
  }

  @Builder
  private HistoryClearButton() {
    Button({ type: ButtonType.Circle, stateEffect: true }) {
      SymbolGlyph($r('sys.symbol.trash'))
        .fontSize(ThemeConstants.SYMBOL_SIZE_ACTION)
        .fontColor([$r('sys.color.font_emphasize')])
    }
    .onClick(() => {
      this.confirmClearAllSearchHistory()
    })
    .width(28)
    .height(28)
    .backgroundColor(Color.Transparent)
    .padding(0)
    .accessibilityText($r('app.string.search_history_clear'))
  }

  private confirmClearAllSearchHistory(): void {
    this.getUIContext().showAlertDialog({
      message: $r('app.string.search_history_clear_confirm'),
      primaryButton: {
        value: $r('app.string.common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: $r('app.string.search_history_clear'),
        fontColor: Color.Red,
        action: () => {
          this.clearAllSearchHistory()
        },
      },
    })
  }

  @Local private searchBodyViewport: CutoutRect | undefined = undefined

  private searchBodySides(): ContentSidePadding {
    const base = ThemeConstants.SPACE_LG
    return this.searchBodyViewport ? this.layout.sidePadding(base, this.searchBodyViewport) : { left: base, right: base }
  }

  @Builder
  DirectLinkSuggestionView() {
    List({ space: ThemeConstants.SPACE_XS, scroller: this.suggestionScroller }) {
      ListItem() {
        Column() {
          Blank().height(this.layout.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT + SEARCH_FIELD_BOTTOM_HEIGHT)
        }
        .width('100%')
      }
      .clip(false)

      ListItem() {
        Row({ space: ThemeConstants.SPACE_MD }) {
          SymbolGlyph($r('sys.symbol.link'))
            .fontSize(ThemeConstants.SYMBOL_SIZE_STANDARD)
            .fontColor([ThemeConstants.BRAND_PRIMARY])
          Column({ space: ThemeConstants.SPACE_XS }) {
            Text(this.directLinkTitle())
              .fontSize(ThemeConstants.FONT_SIZE_BODY)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.font_primary'))
              .maxLines(1)
            Text(this.directOpenUrl)
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor($r('sys.color.font_secondary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.arrow_right'))
            .fontSize(ThemeConstants.SYMBOL_SIZE_ACTION)
            .fontColor([$r('sys.color.font_tertiary')])
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({
          left: this.searchBodySides().left,
          right: this.searchBodySides().right,
          top: ThemeConstants.SPACE_SM,
          bottom: ThemeConstants.SPACE_SM,
        })
        .onClick(() => {
          this.openRecognizedUrl()
        })
        .accessibilityText(this.directLinkTitle())
      }

      ListItem() {
        Column() {
          Blank().height(this.layout.bottomAvoidHeight + ThemeConstants.SPACE_LG)
        }
        .width('100%')
      }
      .clip(false)
    }
    .width('100%')
    .height('100%')
    .clip(false)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
  }

  @Builder
  SearchSuggestionView() {
    List({ space: ThemeConstants.SPACE_XS, scroller: this.suggestionScroller }) {
      ListItem() {
        Column() {
          Blank().height(this.layout.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT + SEARCH_FIELD_BOTTOM_HEIGHT)
        }
        .width('100%')
      }
      .clip(false)

      ForEach(
        this.vm.suggestions,
        (s: EhTagSuggestion) => {
          ListItem() {
            Row({ space: ThemeConstants.SPACE_MD }) {
              SymbolGlyph($r('sys.symbol.magnifyingglass'))
                .fontSize(ThemeConstants.SYMBOL_SIZE_STANDARD)
                .fontColor([$r('sys.color.font_tertiary')])
              Column({ space: ThemeConstants.SPACE_XS }) {
                Text(this.suggestionTitle(s))
                  .fontSize(ThemeConstants.FONT_SIZE_BODY)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('sys.color.font_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (this.suggestionSubtitle(s).length > 0) {
                  Text(this.suggestionSubtitle(s))
                    .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
                    .fontColor($r('sys.color.font_secondary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            .padding({
              left: this.searchBodySides().left,
              right: this.searchBodySides().right,
              top: ThemeConstants.SPACE_SM,
              bottom: ThemeConstants.SPACE_SM,
            })
            .onClick(() => {
              this.acceptSuggestion(s)
            })
          }
        },
        (s: EhTagSuggestion, index: number) =>
          `suggestion_${index}_${s.namespace}_${s.text}`.replace(/[^A-Za-z0-9_]/g, '_'),
      )

      ListItem() {
        Column() {
          Blank().height(this.layout.bottomAvoidHeight + ThemeConstants.SPACE_LG)
        }
        .width('100%')
      }
      .clip(false)
    }
    .width('100%')
    .height('100%')
    .clip(false)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
  }

  @Monitor('filter.applySeq', 'session.applySeq')
  onFilterApply(): void {
    // Persist live filter edits so they survive a restart (eros_fe keeps the advanced-search profile).
    SearchFilterSettings.persist(this.ctx())
    this.vm.setScope(this.session.scope, this.session.favoriteFavcat)
    if (this.fieldState.keyword.trim().length > 0) {
      this.vm.reapplyFilters()
    }
  }

  @Builder
  FilterSheet() {
    SearchFilterSheet({
      session: this.session,
      onClose: () => {
        this.showFilter = false
      },
    })
  }

  // Search landing: a filter trigger is available UP FRONT (eros_fe exposes category/advanced filters
  // before searching, not only after results), then recent-search chips (tap to re-run / clear all),
  // or a centered hint when there's no history.
  @Builder
  SearchHistoryView() {
    if (this.history.items.length > 0) {
      Scroll(this.historyScroller) {
        Column() {
          Row() {
            Text($r('app.string.search_history'))
              .fontSize(ThemeConstants.FONT_SIZE_BODY)
              .fontColor($r('sys.color.font_secondary'))
            Blank()
            this.HistoryTranslateButton()
            this.HistoryClearButton()
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .padding({ bottom: ThemeConstants.SPACE_SM })
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(
              this.history.items,
              (q: string) => {
                Column({ space: ThemeConstants.SPACE_XS }) {
                  Text(q)
                    .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
                    .fontColor($r('sys.color.font_primary'))
                    .constraintSize({ maxWidth: '100%' })
                  if (this.history.translateEnabled && this.historyTranslation(q).length > 0) {
                    Text(this.historyTranslation(q))
                      .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
                      .fontColor($r('sys.color.font_secondary'))
                      .constraintSize({ maxWidth: '100%' })
                  }
                }
                  .alignItems(HorizontalAlign.Start)
                  .backgroundColor($r('app.color.card_background'))
                  .borderRadius(ThemeConstants.RADIUS_ROUND)
                  .padding({
                    left: ThemeConstants.SPACE_MD,
                    right: ThemeConstants.SPACE_MD,
                    top: ThemeConstants.SPACE_XS,
                    bottom: ThemeConstants.SPACE_XS,
                  })
                  .margin({ right: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
                  .constraintSize({ maxWidth: '90%' })
                  .onClick(() => {
                    this.searchFromHistory(q)
                  })
                  .gesture(
                    LongPressGesture({ repeat: false, duration: 500 })
                      .onAction(() => {
                        this.deleteSearchHistory(q)
                      }),
                  )
              },
              (q: string) => q,
            )
          }.width('100%')
        }
        .width('100%')
        .padding({
          left: this.searchBodySides().left,
          right: this.searchBodySides().right,
          top: this.layout.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT + SEARCH_FIELD_BOTTOM_HEIGHT +
          ThemeConstants.SPACE_MD,
          bottom: this.layout.bottomAvoidHeight + ThemeConstants.SPACE_LG,
        })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    } else {
      Column() {
        Text($r('app.string.search_hint'))
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor($r('sys.color.font_tertiary'))
          .textAlign(TextAlign.Center)
      }
      .width('100%')
      .height('100%')
      .padding({
        left: this.searchBodySides().left,
        right: this.searchBodySides().right,
        top: this.layout.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT + SEARCH_FIELD_BOTTOM_HEIGHT +
        ThemeConstants.SPACE_MD,
        bottom: ThemeConstants.SPACE_LG,
      })
      .justifyContent(FlexAlign.Center)
    }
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

  // Reorder pose keys are namespaced with this page's transition scope: the reorder coordinator is
  // shared across every list in the process, and several search pages (plus history/favorites) can
  // show the same gallery while stacked.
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
    if (!this.searchVisible) {
      return
    }
    this.reorderBaseline = this.measureVisibleItems()
  }

  // Compare the geometry stored before the data change with the freshly laid-out geometry: survivors
  // spring from their old spot to the new one, fresh ids fade in at their landing spot. Deferred one
  // tick so the new layout has been measured. A first search (no baseline) fades nothing in.
  private scheduleReorder(): void {
    const before: Map<string, ReorderRect> = this.reorderBaseline
    this.reorderSeq = this.reorderSeq + 1
    const seq: number = this.reorderSeq
    setTimeout(() => {
      if (seq !== this.reorderSeq || this.feed.moving) {
        return
      }
      if (!this.searchVisible) {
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

  // A new population (new query, refresh, date jump, filter/scope re-apply, local-block filter)
  // replaced the results: survivors move in place, fresh ids fade in. Paging appends do not bump
  // the version.
  @Monitor('vm.populationVersion')
  onPopulationReorder(): void {
    if (GalleryFeedLayout.supports(this.listMode.mode)) return
    if (!this.feed.moving) this.scheduleReorder()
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
  private handleDidScroll(state: ScrollState): void {
    if (state === ScrollState.Idle) {
      this.refreshReorderBaseline()
    }
  }

  build() {
    HdsNavDestination() {
      Stack() {
        Column() {
          if (this.imagePageResolving) {
            PageLoadingState()
          } else if (this.imagePageErrorUrl.length > 0) {
            PageErrorState({
              message: $r('app.string.image_page_open_failed'),
              retryAction: () => {
                this.openImagePageUrl(this.imagePageErrorUrl)
              },
            })
          } else if (this.vm.isLoading && this.vm.itemCount === 0) {
            PageLoadingState()
          } else if (this.directOpenUrl.length > 0) {
            this.DirectLinkSuggestionView()
          } else if (this.vm.suggestionCount > 0) {
            this.SearchSuggestionView()
          } else if (!this.vm.hasSearched) {
            this.SearchHistoryView()
          } else if (this.vm.itemCount === 0 && this.vm.errorMessage.length > 0) {
            PageErrorState({
              message: this.vm.errorMessage,
              retryAction: () => {
                this.vm.refresh()
              },
            })
          } else if (this.vm.itemCount === 0 && !GalleryFeedLayout.supports(this.listMode.mode)) {
            CardEmptyState({ message: $r('app.string.search_no_results') })
          } else if (GalleryFeedLayout.supports(this.listMode.mode)) {
            GalleryFeedCanvas({
              emptyMessage: this.vm.itemCount === 0 ? $r('app.string.search_no_results') : undefined,
              populationVersion: (): number => this.vm.populationVersion,
              populationScope: (): string => this.vm.populationScope(),
              feed: this.feed,
              scope: this.galleryDetailTransitionScope,
              scroller: this.scroller,
              tagSig: this.tagSig,
              tagTranslation: this.tagTranslation,
              active: this.searchVisible,
              highlightPrimary: false,
              open: (row: EhGallery, mode: string, current: () => boolean) => this.openGalleryDetail(row, mode, current),
              onLayoutSettled: () => this.refreshReorderBaseline(),
              topPadding: SEARCH_FIELD_BOTTOM_HEIGHT,
              bottomPadding: ThemeConstants.FLOAT_BAR_HEIGHT + ThemeConstants.SPACE_LG,
              controller: this.refreshController,
              onRefresh: async () => {
                requestGalleryCoverRetry()
                await this.vm.refresh()
              },
              onBottomRefresh: async () => {
                await this.vm.loadMore()
              },
              canStartBottomRefresh: () => this.vm.canLoadMore(),
              onScrollIndex: (start: number, end: number) => {
                this.onVisibleGalleryRange(start, end)
              },
              onDidScroll: (_offset: number, state: ScrollState) => {
                this.handleDidScroll(state)
              },
              onLoad: () => {
                if (this.vm.canLoadMore()) {
                  this.vm.loadMore()
                }
              },
              footerIsLoading: this.vm.isLoadingMore || this.vm.isLoading,
              footerHasMore: this.vm.hasMore,
              footerIsError: this.vm.errorMessage.length > 0 && this.vm.hasMore,
              onFooterRetry: () => {
                this.vm.loadMore()
              },
            })
          } else {
            // Compact rows and the legacy fallback keep their native list.
            PullRefreshListScaffold({
              scroller: this.scroller,
              reorderMotion: this.listReorder,
              topPadding: SEARCH_FIELD_BOTTOM_HEIGHT,
              listSpace: ThemeConstants.SPACE_SM,
              bottomPadding: ThemeConstants.FLOAT_BAR_HEIGHT + ThemeConstants.SPACE_LG,
              itemCount: this.vm.itemCount,
              normalizeContentIndexes: true,
              controller: this.refreshController,
              onRefresh: async () => {
                requestGalleryCoverRetry()
                await this.vm.refresh()
              },
              onBottomRefresh: async () => {
                await this.vm.loadMore()
              },
              canStartBottomRefresh: () => this.vm.canLoadMore(),
              onScrollIndex: (start: number, end: number, _center: number) => {
                this.onVisibleGalleryRange(start, end)
              },
              onDidScroll: (_offset: number, state: ScrollState) => {
                this.handleDidScroll(state)
              },
              onReachEnd: () => {
                if (this.vm.canLoadMore()) {
                  this.vm.loadMore()
                }
              },
              onContentWidth: (contentWidth: number) => {
                this.listContentWidth = contentWidth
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
                  // Include page-level search/filter reloads so preserved old results never show a
                  // terminal "no more" footer while their replacement request is in flight.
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
        .onAreaChange((_oldValue: Area, newValue: Area) => {
          this.searchBodyViewport = viewportFromArea(newValue)
          const h: number = Number.parseFloat(`${newValue.height}`)
          if (h > 0) {
            this.windowHeight = h
          }
        })
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
      // The HDS title-bar menu is created from `searchMenu()` data and exposes only its action
      // callback here, not an app-owned trigger node. Keep this page host for that no-anchor flow.
      .bindSheet($$this.showFilter, this.FilterSheet(), appSheetOptions({
        detents: [SheetSize.LARGE],
        showClose: false,
      }))
    }
    .id(this.galleryDetailSourceSurfaceId())
    .titleBar(this.searchTitleBar())
    .dynamicHideTitleBar({
      hideTitleArea: true,
      hideBottomBuilder: false,
      hideStatusBar: false,
      mode: HideMode.SCROLL_UP,
    })
    .bindToScrollable([this.scroller, this.suggestionScroller, this.historyScroller])
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    .onReady((context: NavDestinationContext) => {
      // The favorites title-bar magnifier pushed us with a favorite scope param (eros_fe
      // goSearchPage(searchType: favorite)). Seed the VM scope, but leave the page in compose/history
      // state until the user submits a non-empty query; favorite browse without f_search must be a
      // separate explicit entry, not the title-bar search action.
      if (context.pathInfo.param instanceof SearchPageParams) {
        const p: SearchPageParams = context.pathInfo.param as SearchPageParams
        this.fieldState.focusOnAppear = p.focusOnAppear
        if (p.searchType === 'favorite') {
          this.session.seed(SEARCH_SCOPE_FAVORITE, 'a')
        } else {
          this.session.seed(SEARCH_SCOPE_GALLERY, 'a')
        }
        this.vm.setScope(this.session.scope, this.session.favoriteFavcat)
        if (p.initialQuery.length > 0) {
          this.fieldState.keyword = p.initialQuery
          this.fieldState.seedSeq = this.fieldState.seedSeq + 1
          this.runQuery(p.initialQuery)
        }
      } else {
        this.fieldState.focusOnAppear = true
        this.session.seed(SEARCH_SCOPE_GALLERY, 'a')
        this.vm.setScope(this.session.scope, this.session.favoriteFavcat)
      }
    })
    // Measure and animate only once the destination is fully shown: during the pop/push transition
    // the list is still moving, so a measurement there would not be the resting position.
    .onShown(() => {
      this.searchVisible = true
      this.syncLayoutHost()
      this.refreshReorderBaseline()
    })
    .onHidden(() => {
      this.searchVisible = false
      this.syncLayoutHost()
      this.reorderSeq = this.reorderSeq + 1
      this.reorderBaseline = new Map<string, ReorderRect>()
    })
  }
}
