import { common } from '@kit.AbilityKit'
import { HdsNavDestination } from '@kit.UIDesignKit'
import { CustomContentDialog } from '@kit.ArkUI'
import {
  ThemeConstants,
  ReaderTrialEntryRelay,
  connectSiteMode,
  EhGalleryImage,
  ReaderParams,
  AllThumbnailsParams,
  connectNavStack,
  connectReaderOverlayNavigation,
  PullRefresh,
  PullRefreshController,
  LoadingFooter,
  AppStrings,
  ListMode,
  ListModeSettings,
  immersiveTitleBarOpts,
  ReaderThumbnailTransitionCoordinator,
  PageJumpDialogContent,
  ThumbnailGridMotionController,
  ThumbnailGridRect,
  computeThumbGridRect,
  computeThumbGridTotalHeight,
  connectListMode,
  connectLayoutSafeArea,
  LayoutSafeAreaState,
  ContentSidePadding,
  CutoutRect,
  viewportFromArea,
  ListModeState,
  galleryWaterfallColumnCount,
  clampColumnWidth,
  THUMBNAIL_DEFAULT_LABEL_H,
} from 'shared'
import { AllThumbnailsViewModel } from '../viewmodel/AllThumbnailsViewModel'
import { DetailThumbnailHandoff, DetailThumbnailReadingPoint } from '../components/DetailThumbnailHandoff'
import { GalleryDetailTile, GalleryDetailTileInput, GalleryDetailThumbnailHost,
  GalleryDetailThumbnailTile } from '../components/GalleryDetailThumbnailHost'

const THUMB_WINDOW_BUFFER_ROWS: number = 2
const THUMB_FOOTER_RESERVE_H: number = 72

interface WindowThumbEntry {
  image: EhGalleryImage
  index: number
}

function isDirectUserScroll(source: ScrollSource): boolean {
  return source === ScrollSource.DRAG ||
    source === ScrollSource.FLING ||
    source === ScrollSource.OTHER_USER_INPUT ||
    source === ScrollSource.SCROLL_BAR ||
    source === ScrollSource.SCROLL_BAR_FLING
}

/**
 * Reusable full-thumbnail browsing surface. Uses the same windowed absolute Stack canvas and
 * pinned `layoutCols` flight base as GalleryPreviewGrid so column-density pinches never suffer
 * ArkUI Grid/LazyForEach single-frame phase skew, reverse-scale overshoot, or loading placeholders.
 */
@ComponentV2
export struct GalleryAllThumbnailsContent {
  @Require @Param vm: AllThumbnailsViewModel;
  @Param scroller: Scroller = new Scroller();
  @Param controller: PullRefreshController = new PullRefreshController();
  // The inline detail workspace grants the native status-bar action to one pane at a time.
  // Standalone all-thumbnails pages keep the default true value.
  @Param backToTop: boolean = true;
  @Param transitionScope: string = '';
  @Param handoff: DetailThumbnailHandoff | undefined = undefined;
  @Param openingViewport: CutoutRect | undefined = undefined;
  @Param thumbnailHost: GalleryDetailThumbnailHost | undefined = undefined;
  @Event onOpen: (image: EhGalleryImage) => void = (_image: EhGalleryImage) => {};
  @Event onUserScroll?: () => void;
  @Local private layout: LayoutSafeAreaState = connectLayoutSafeArea();
  @Local private listMode: ListModeState = connectListMode();
  @Local private thumbnailReloadToken: number = 0;
  @Local private measuredWidth: number = 0;
  @Local private leftCutout: number = 0;
  @Local private rightCutout: number = 0;
  @Local private publishedTop: number = 0;
  @Local private publishedBottom: number = 0;
  @Local private retainedPages: number[] = [];
  private viewport: CutoutRect | undefined = undefined;
  private initialScrollY: number = 0;
  private fillsWindow: boolean = false;
  private readingPoint: DetailThumbnailReadingPoint | undefined = undefined;
  private readonly readVisiblePoint = (): DetailThumbnailReadingPoint | undefined =>
    (this.scrollY > 0.5 ? this.readingPoint : undefined) ?? this.pointAt(this.scrollY, this.activeLayoutCols());
  private updatingViewport: boolean = false;
  private pendingWindowScroll: number | undefined = undefined;
  private userScrolling: boolean = false;
  private pendingUserScroll: boolean = false;
  private readingScrollOffset: number = 0;
  @Local private viewportHeight: number = 0;
  @Local private scrollY: number = 0;
  @Local private scrollEnabled: boolean = true;
  @Local private nativeSpringEdges: number = EffectEdge.START | EffectEdge.END;
  @Local private layoutCols: number = 0;
  @Local private flightTargetCols: number = 0;
  @Local private flightContainerH: number = 0;
  @Local private motionEpoch: number = 0;
  @Local private tileLabelH: number = THUMBNAIL_DEFAULT_LABEL_H;
  private pinchStartW: number = 0;
  private pinchStartRawOverride: number = 0;
  private pinchStartCols: number = 0;
  private pinchStartCenterY: number = 0;
  private pinchCommitted: boolean = false;
  private pendingTargetScrollY: number = -1;
  private thumbMotion: ThumbnailGridMotionController = new ThumbnailGridMotionController();

  aboutToAppear(): void {
    if (!this.handoff) return
    this.handoff.read = this.readVisiblePoint
    if (this.openingViewport && this.handoff.pending) {
      // Populate the real initial window at the same offset as the native Scroll.
      this.updateViewport(this.openingViewport, true)
      this.initialScrollY = this.scrollY
    }
  }

  aboutToDisappear(): void {
    if (this.handoff?.read === this.readVisiblePoint) this.handoff.read = undefined
    this.thumbMotion.reset()
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private topPadding(): number {
    return this.measuredWidth > 0 ? this.publishedTop : this.layout.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT
  }

  private bottomPadding(): number {
    return this.measuredWidth > 0 ? this.publishedBottom : this.layout.bottomAvoidHeight + ThemeConstants.SPACE_XL
  }

  private gridWidth(): number {
    return this.measuredWidth > 0 ? Math.max(1, this.measuredWidth - this.leftCutout - this.rightCutout) : 364
  }

  private effectiveMinWidth(): number {
    const overrideW: number = this.listMode.overrideWidthFor(ListMode.THUMBNAIL_GRID)
    return overrideW > 0 ? overrideW : ThemeConstants.PREVIEW_THUMB_MIN_W
  }

  private currentColumns(): number {
    return galleryWaterfallColumnCount(
      this.gridWidth(),
      this.effectiveMinWidth(),
      ThemeConstants.SPACE_SM,
      ThemeConstants.SPACE_MD,
    )
  }

  private activeLayoutCols(): number {
    return this.layoutCols > 0 ? this.layoutCols : this.currentColumns()
  }

  private tileMotionId(img: EhGalleryImage): string {
    return `all-thumbs-motion-${this.transitionScope}-${img.page}`
  }

  private pointAt(offset: number, columns: number): DetailThumbnailReadingPoint | undefined {
    const stride = this.cellRect(0, columns).height + ThemeConstants.SPACE_SM
    const line = offset + this.viewportHeight * 0.45 - this.topPadding()
    if (line < 0 || this.viewportHeight <= 0 || this.vm.itemCount <= 0) return undefined
    const row = Math.floor(line / stride)
    const index = Math.min(this.vm.itemCount - 1, row * columns + Math.floor(columns / 2))
    const item = this.vm.dataSource.getAll()[index]
    return item ? { page: item.page, rowFraction: Math.min(1, line / stride - Math.floor(index / columns)),
      viewportFraction: 0.45 } : undefined
  }

  // A full-window Scroll can publish before the area notification. A detail preview pane owns
  // its own width and origin. Insets and window size can arrive separately during the same resize.
  @Monitor('layout.mainWindowWidthPx', 'layout.mainWindowHeightPx', 'layout.topAvoidHeight',
    'layout.bottomAvoidHeight', 'layout.cutoutLayout')
  windowGeometryChanged(): void {
    const viewport = this.viewport
    if (!viewport) return
    const ui = this.getUIContext()
    if (this.fillsWindow && !connectNavStack().isSplitMode && this.layout.keyboardHeight <= 0) {
      this.updateViewport({ left: viewport.left, top: viewport.top,
        width: ui.px2vp(this.layout.mainWindowWidthPx), height: ui.px2vp(this.layout.mainWindowHeightPx) })
    } else {
      this.updateViewport(viewport)
    }
  }

  private areaChanged(area: Area): void {
    const viewport = viewportFromArea(area)
    if (!viewport) return
    const ui = this.getUIContext()
    this.fillsWindow = Math.round(ui.vp2px(viewport.width)) === this.layout.mainWindowWidthPx &&
      Math.round(ui.vp2px(viewport.height)) === this.layout.mainWindowHeightPx
    this.viewport = viewport
    this.updateViewport(viewport)
  }

  private updateViewport(viewport: CutoutRect, initial: boolean = false): void {
    const width = viewport.width
    const height = viewport.height
    if (width <= 0 || height <= 0 || this.updatingViewport) return
    const side = this.layout.sidePadding(0, viewport)
    const top = this.layout.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT
    const bottom = this.layout.bottomAvoidHeight + ThemeConstants.SPACE_XL
    if (width === this.measuredWidth && height === this.viewportHeight && top === this.publishedTop &&
      bottom === this.publishedBottom && side.left === this.leftCutout && side.right === this.rightCutout) return
    const hadViewport = this.measuredWidth > 0
    const keepReadingPoint = hadViewport && this.layout.keyboardHeight <= 0
    const previousOffset = this.scrollY
    const columns = this.activeLayoutCols()
    const count = this.vm.itemCount
    const stride = this.cellRect(0, columns).height + ThemeConstants.SPACE_SM
    const oldEntries = keepReadingPoint ? this.windowedEntries(false) : []
    if (!keepReadingPoint) this.readingPoint = undefined
    if (!hadViewport && this.handoff) {
      this.readingPoint = this.handoff.pending
      this.handoff.pending = undefined
    } else if (keepReadingPoint && !this.readingPoint && previousOffset > 0.5) {
      this.readingPoint = this.pointAt(previousOffset, columns)
    }
    const point = this.readingPoint
    const index = point ? this.vm.visibleIndexForImagePage(point.page) : -1
    const nextGridWidth = Math.max(1, width - side.left - side.right)
    const nextColumns = galleryWaterfallColumnCount(nextGridWidth, this.effectiveMinWidth(),
      ThemeConstants.SPACE_SM, ThemeConstants.SPACE_MD)
    const nextCell = computeThumbGridRect(Math.max(0, index), nextGridWidth, ThemeConstants.SPACE_MD,
      0, ThemeConstants.SPACE_SM, nextColumns, this.tileLabelH)
    const nextHeight = top + computeThumbGridTotalHeight(count, nextGridWidth, ThemeConstants.SPACE_MD,
      0, ThemeConstants.SPACE_SM, nextColumns, this.tileLabelH) + THUMB_FOOTER_RESERVE_H + bottom
    const target = Math.min(Math.max(0, nextHeight - height), Math.max(0, point && index >= 0 ?
      top + nextCell.y + point.rowFraction * (nextCell.height + ThemeConstants.SPACE_SM) - height * point.viewportFraction :
      previousOffset))
    const publish = (nextEpoch: number): void => {
      this.measuredWidth = width
      this.viewportHeight = height
      this.leftCutout = side.left
      this.rightCutout = side.right
      this.publishedTop = top
      this.publishedBottom = bottom
      this.layoutCols = 0
      this.flightTargetCols = 0
      this.flightContainerH = 0
      this.pendingTargetScrollY = -1
      this.motionEpoch = nextEpoch
      this.retainedPages = oldEntries.map((entry: WindowThumbEntry): number => entry.image.page)
      this.scrollY = target
      this.readingScrollOffset = target
      this.pendingWindowScroll = undefined
      if (!initial && Math.abs(target - previousOffset) > 0.01) {
        this.pendingWindowScroll = target
        this.scroller.scrollTo({ xOffset: 0, yOffset: target, animation: false })
      }
    }
    this.updatingViewport = true
    try {
      if (hadViewport) this.thumbMotion.publishWindowLayout(this.motionEpoch, publish)
      else publish(this.motionEpoch)
    } finally {
      this.updatingViewport = false
    }
  }

  private onViewportScrolled(): void {
    if (this.updatingViewport) return
    // Elastic travel beyond the last row must not shift the saved reading point.
    const offset = Math.max(0, Math.min(this.scroller.currentOffset().yOffset,
      this.totalContentHeight() - this.viewportHeight))
    const userScroll = this.pendingUserScroll
    this.pendingUserScroll = false
    const ui = this.getUIContext()
    if (this.pendingWindowScroll !== undefined) {
      const target = this.pendingWindowScroll
      this.pendingWindowScroll = undefined
      if (!userScroll) {
        this.scrollY = offset
        this.readingScrollOffset = offset
        if (Math.abs(ui.vp2px(offset - target)) > 1) this.maybeLoadNearTail()
        return
      }
    }
    const moved = offset - this.readingScrollOffset
    // Like GalleryFeedCanvas, count genuine scroll against the window's published offset.
    // A clamp or pixel rounding belongs to layout, even when the viewport changes in two passes.
    if (Math.abs(ui.vp2px(moved)) > 1) {
      const point = this.readingPoint
      if (point && userScroll && this.viewportHeight > 0) {
        point.viewportFraction -= moved / this.viewportHeight
        if (point.viewportFraction < 0 || point.viewportFraction > 1) this.readingPoint = undefined
      } else if (point && !this.handoff) {
        this.readingPoint = undefined
      }
      this.readingScrollOffset = offset
      this.retainedPages = []
    }
    if (this.scrollY === offset) return
    this.scrollY = offset
    this.maybeLoadNearTail()
  }

  private cellRect(index: number, cols: number): ThumbnailGridRect {
    return computeThumbGridRect(
      index,
      this.gridWidth(),
      ThemeConstants.SPACE_MD,
      0,
      ThemeConstants.SPACE_SM,
      cols,
      this.tileLabelH,
    )
  }

  private gridHeight(count: number, cols: number): number {
    return computeThumbGridTotalHeight(
      count,
      this.gridWidth(),
      ThemeConstants.SPACE_MD,
      0,
      ThemeConstants.SPACE_SM,
      cols,
      this.tileLabelH,
    )
  }

  private totalContentHeight(): number {
    const count: number = this.vm.itemCount
    const activeH: number = this.flightContainerH > 0
      ? this.flightContainerH
      : this.gridHeight(count, this.activeLayoutCols())
    return this.topPadding() + activeH + THUMB_FOOTER_RESERVE_H + this.bottomPadding()
  }

  private footerTopY(): number {
    const count: number = this.vm.itemCount
    const activeH: number = this.flightContainerH > 0
      ? this.flightContainerH
      : this.gridHeight(count, this.activeLayoutCols())
    return this.topPadding() + activeH
  }

  private visibleRange(count: number, cols: number, viewY: number, viewH: number): number[] {
    if (count <= 0) {
      return [0, -1]
    }
    const safeCols: number = Math.max(1, cols)
    const gap: number = ThemeConstants.SPACE_SM
    const cell: ThumbnailGridRect = this.cellRect(0, safeCols)
    const rowStride: number = Math.max(1, cell.height + gap)
    const topPad: number = this.topPadding()
    const relTop: number = Math.max(0, viewY - topPad)
    const relBottom: number = Math.max(relTop, viewY + Math.max(viewH, 600) - topPad)
    const firstRow: number = Math.max(0, Math.floor(relTop / rowStride) - THUMB_WINDOW_BUFFER_ROWS)
    const lastRow: number = Math.ceil(relBottom / rowStride) + THUMB_WINDOW_BUFFER_ROWS
    const start: number = Math.max(0, firstRow * safeCols)
    const end: number = Math.min(count - 1, (lastRow + 1) * safeCols - 1)
    return [start, end]
  }

  private windowedEntries(includeRetained: boolean = true): WindowThumbEntry[] {
    // Reading vm.itemCount subscribes @ComponentV2 to page loads/appends cleanly.
    const count: number = this.vm.itemCount
    if (count <= 0) {
      return []
    }
    const baseRange: number[] = this.visibleRange(count, this.activeLayoutCols(), this.scrollY, this.viewportHeight)
    let start: number = baseRange[0]
    let end: number = baseRange[1]
    if (this.flightTargetCols > 0) {
      const targetY: number = this.pendingTargetScrollY >= 0 ? this.pendingTargetScrollY : this.scrollY
      const targetRange: number[] = this.visibleRange(count, this.flightTargetCols, targetY, this.viewportHeight)
      start = Math.min(start, targetRange[0])
      end = Math.max(end, targetRange[1])
    }
    const items: EhGalleryImage[] = this.vm.dataSource.getAll()
    const safeEnd: number = Math.min(end, items.length - 1)
    const out: WindowThumbEntry[] = []
    for (let i: number = start; i <= safeEnd; i++) {
      out.push({ image: items[i], index: i })
    }
    if (includeRetained) {
      for (const page of this.retainedPages) {
        const index = this.vm.visibleIndexForImagePage(page)
        if (index >= 0 && (index < start || index > safeEnd) && index < items.length) {
          out.push({ image: items[index], index })
        }
      }
      out.sort((a: WindowThumbEntry, b: WindowThumbEntry): number => a.index - b.index)
    }
    return out
  }

  private maybeLoadNearTail(): void {
    const count: number = this.vm.itemCount
    if (count <= 0 || this.vm.loading || this.vm.error.length > 0 || !this.vm.hasMore()) {
      return
    }
    const range: number[] = this.visibleRange(count, this.activeLayoutCols(), this.scrollY, this.viewportHeight)
    if (range[1] >= count - 1) {
      this.vm.loadNext()
    }
  }

  private computeAnchoredTargetScrollY(baseCols: number, targetCols: number, count: number): number {
    if (this.scrollY <= 0.5 || count <= 0) {
      return 0
    }
    const topPad: number = this.topPadding()
    const gap: number = ThemeConstants.SPACE_SM
    const fingerY: number = this.pinchStartCenterY > 0 ? this.pinchStartCenterY : this.viewportHeight * 0.45
    const baseCell: ThumbnailGridRect = this.cellRect(0, baseCols)
    const rowStride: number = Math.max(1, baseCell.height + gap)
    const relY: number = Math.max(0, this.scrollY + fingerY - topPad)
    const anchorRow: number = Math.max(0, Math.floor(relY / rowStride))
    const anchorIndex: number = Math.min(count - 1, anchorRow * Math.max(1, baseCols))
    const baseAnchor: ThumbnailGridRect = this.cellRect(anchorIndex, baseCols)
    const targetAnchor: ThumbnailGridRect = this.cellRect(anchorIndex, targetCols)
    const frac: number = Math.max(0, Math.min(1, (this.scrollY + fingerY - topPad - baseAnchor.y) / Math.max(1, baseAnchor.height)))
    const newTotalContentH: number = topPad + this.gridHeight(count, targetCols) + THUMB_FOOTER_RESERVE_H + this.bottomPadding()
    const maxScroll: number = Math.max(0, newTotalContentH - Math.max(1, this.viewportHeight))
    const rawTarget: number = topPad + targetAnchor.y + frac * targetAnchor.height - fingerY
    return Math.max(0, Math.min(maxScroll, rawTarget))
  }

  private applyPinch(scale: number): void {
    if (this.pinchCommitted || this.measuredWidth <= 0) {
      return
    }
    const next: number = clampColumnWidth(this.pinchStartW * scale)
    const cols: number = galleryWaterfallColumnCount(
      this.gridWidth(),
      next,
      ThemeConstants.SPACE_SM,
      ThemeConstants.SPACE_MD,
    )
    if (cols !== this.pinchStartCols) {
      this.pinchCommitted = true
      const baseCols: number = this.activeLayoutCols()
      if (this.layoutCols <= 0) {
        this.layoutCols = baseCols
      }
      const count: number = this.vm.itemCount
      const targetScrollY: number = this.computeAnchoredTargetScrollY(baseCols, cols, count)
      const scrollDelta: number = targetScrollY - this.scrollY
      this.pendingTargetScrollY = targetScrollY
      this.flightTargetCols = cols

      // Collect the union of base and target windows so every incoming tile is already mounted
      // during flight (zero dark loading spinners on 2->3).
      const baseRange: number[] = this.visibleRange(count, baseCols, this.scrollY, this.viewportHeight)
      const targetRange: number[] = this.visibleRange(count, cols, targetScrollY, this.viewportHeight)
      const startIdx: number = Math.min(baseRange[0], targetRange[0])
      const items: EhGalleryImage[] = this.vm.dataSource.getAll()
      const endIdx: number = Math.min(Math.max(baseRange[1], targetRange[1]), items.length - 1)
      const ids: string[] = []
      const baseRects: Map<string, ThumbnailGridRect> = new Map()
      const targetRects: Map<string, ThumbnailGridRect> = new Map()
      for (let i: number = startIdx; i <= endIdx; i++) {
        const img: EhGalleryImage = items[i]
        const id: string = this.tileMotionId(img)
        ids.push(id)
        const baseR: ThumbnailGridRect = this.cellRect(i, baseCols)
        const nextR: ThumbnailGridRect = this.cellRect(i, cols)
        baseRects.set(id, baseR)
        targetRects.set(id, {
          x: nextR.x,
          y: nextR.y - scrollDelta,
          width: nextR.width,
          height: nextR.height,
        })
      }

      const oldTotalH: number = this.gridHeight(count, baseCols)
      const newTotalH: number = this.gridHeight(count, cols)
      this.flightContainerH = Math.max(oldTotalH, newTotalH)
      this.listMode.setWidthFor(ListMode.THUMBNAIL_GRID, next)
      const runEpoch: number = this.motionEpoch
      this.thumbMotion.playFromRestToTarget(
        this.getUIContext(),
        ids,
        baseRects,
        targetRects,
        runEpoch,
        (): void => {
          const finalScrollY: number = this.pendingTargetScrollY
          const nextEpoch: number = this.motionEpoch + 1
          this.layoutCols = 0
          this.flightTargetCols = 0
          this.flightContainerH = 0
          this.pendingTargetScrollY = -1
          this.motionEpoch = nextEpoch
          this.thumbMotion.releaseOldEpochs(nextEpoch)
          if (finalScrollY >= 0 && Math.abs(finalScrollY - this.scrollY) > 0.5) {
            this.scrollY = finalScrollY
            this.scroller.scrollTo({ xOffset: 0, yOffset: finalScrollY })
          }
        },
      )
      this.getUIContext()
        .getPromptAction()
        .showToast({
          message:
            cols > this.pinchStartCols
              ? $r('app.string.column_density_more')
              : $r('app.string.column_density_fewer'),
          duration: 800,
        })
    } else if (this.layoutCols <= 0) {
      this.listMode.setWidthFor(ListMode.THUMBNAIL_GRID, next)
    }
  }

  private async loadPreviousPreviewPage(): Promise<void> {
    const firstImagePage: number = await this.vm.loadPreviousPreviewPage()
    if (firstImagePage <= 0) {
      return
    }
    const targetIndex: number = this.vm.visibleIndexForImagePage(firstImagePage)
    if (targetIndex < 0) {
      return
    }
    this.readingPoint = undefined
    setTimeout(() => {
      const targetY: number = this.topPadding() + this.cellRect(targetIndex, this.activeLayoutCols()).y
      this.scroller.scrollTo({ xOffset: 0, yOffset: Math.max(0, targetY - ThemeConstants.SPACE_SM) })
    }, 50)
  }

  private async refreshThumbnailLoads(): Promise<void> {
    this.thumbnailReloadToken += 1
    await this.loadPreviousPreviewPage()
  }

  private detailTileInput(entry: WindowThumbEntry): GalleryDetailTileInput {
    const id = this.tileMotionId(entry.image)
    return {
      image: entry.image,
      reloadToken: this.thumbnailReloadToken,
      loadDuringDetailPush: false,
      explicitWidth: this.cellRect(entry.index, this.activeLayoutCols()).width,
      sourceId: ReaderThumbnailTransitionCoordinator.sourceId(this.transitionScope, entry.image.page - 1),
      imageMotion: this.thumbMotion.imageModifierFor(id, this.motionEpoch),
      labelMotion: this.thumbMotion.labelModifierFor(id, this.motionEpoch),
      radiusMotion: this.thumbMotion.radiusModifierFor(id, this.motionEpoch),
      onTap: () => this.onOpen(entry.image),
    }
  }

  build() {
    PullRefresh({
      scroller: this.scroller,
      controller: this.controller,
      indicatorTop: this.layout.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT / 2,
      bottomIndicatorBottom: this.layout.bottomAvoidHeight + ThemeConstants.SPACE_XL,
      onRefresh: async () => {
        await this.refreshThumbnailLoads()
      },
      onBottomRefresh: async () => {
        await this.vm.loadNext()
      },
      canStartBottomRefresh: () => this.vm.hasMore(),
      onScrollEnableChange: (enabled: boolean) => {
        this.scrollEnabled = enabled
      },
      onNativeSpringEdgesChange: (edges: number) => {
        this.nativeSpringEdges = edges
      },
    }) {
      Scroll(this.scroller) {
        Stack({ alignContent: Alignment.TopStart }) {
          ForEach(
            this.windowedEntries(),
            (entry: WindowThumbEntry) => {
              Stack({ alignContent: Alignment.TopStart }) {
                if (this.thumbnailHost && this.thumbnailHost.contains(entry.image.page)) {
                  GalleryDetailThumbnailTile({ host: this.thumbnailHost, input: this.detailTileInput(entry) })
                } else {
                  GalleryDetailTile(this.detailTileInput(entry))
                }
              }
              .width(this.cellRect(entry.index, this.activeLayoutCols()).width)
              .height(this.cellRect(entry.index, this.activeLayoutCols()).height)
              .position({
                x: this.leftCutout + this.cellRect(entry.index, this.activeLayoutCols()).x,
                y: this.topPadding() + this.cellRect(entry.index, this.activeLayoutCols()).y,
              })
              .id(this.tileMotionId(entry.image))
              .attributeModifier(this.thumbMotion.modifierFor(this.tileMotionId(entry.image), this.motionEpoch))
            },
            (entry: WindowThumbEntry) => `${entry.image.page}`,
          )
          Column() {
            LoadingFooter({
              isLoading: this.vm.loading,
              hasMore: this.vm.hasMore(),
              isError: this.vm.error.length > 0 && this.vm.hasMore(),
              onRetry: () => {
                this.vm.loadNext()
              },
            })
          }
          .width(this.gridWidth())
          .position({ x: this.leftCutout, y: this.footerTopY() })
        }
        .width('100%')
        .height(this.totalContentHeight())
        .clip(false)
      }
      .scrollable(ScrollDirection.Vertical)
      .initialOffset({ yOffset: this.initialScrollY })
      .enableScrollInteraction(this.scrollEnabled)
      .backToTop(this.backToTop)
      .scrollBar(BarState.Off)
      .width('100%')
      .height('100%')
      .edgeEffect(this.nativeSpringEdges === 0 ? EdgeEffect.None : EdgeEffect.Spring, {
        alwaysEnabled: true,
        effectEdge: this.nativeSpringEdges || EffectEdge.END,
      })
      .clip(false)
      .onAreaChange((_oldValue: Area, area: Area) => this.areaChanged(area))
      .onDidScroll(() => this.onViewportScrolled())
      .onScrollStop(() => { this.userScrolling = false })
      .onWillScroll((_xOffset: number, _yOffset: number, _state: ScrollState, source: ScrollSource) => {
        if (isDirectUserScroll(source)) {
          if (!this.userScrolling) this.readingPoint = undefined
          this.userScrolling = true
          this.pendingUserScroll = true
          this.onUserScroll?.()
        }
      })
      .onReachEnd(() => {
        this.vm.loadNext()
      })
      .gesture(
        PinchGesture({ fingers: 2 })
          .onActionStart((event: GestureEvent) => {
            this.pinchStartRawOverride = this.listMode.overrideWidthFor(ListMode.THUMBNAIL_GRID)
            this.pinchStartW = this.effectiveMinWidth()
            this.pinchStartCols = this.currentColumns()
            this.pinchStartCenterY = event.pinchCenterY
            this.pinchCommitted = false
          })
          .onActionUpdate((event: GestureEvent) => {
            this.applyPinch(event.scale)
          })
          .onActionEnd(() => {
            ListModeSettings.setColumnWidth(this.ctx(), ListMode.THUMBNAIL_GRID, this.effectiveMinWidth())
            this.pinchCommitted = false
          })
          .onActionCancel(() => {
            const nextEpoch: number = this.motionEpoch + 1
            this.layoutCols = 0
            this.flightTargetCols = 0
            this.flightContainerH = 0
            this.pendingTargetScrollY = -1
            this.listMode.setWidthFor(ListMode.THUMBNAIL_GRID, this.pinchStartRawOverride)
            this.thumbMotion.reset()
            this.motionEpoch = nextEpoch
            this.thumbMotion.releaseOldEpochs(nextEpoch)
            this.pinchCommitted = false
          }),
      )
    }
  }
}

/**
 * The separate all-thumbnails page (eros_fe galleryAllThumbnails). The detail page shows only the
 * first preview page as a peek and links here; this page owns the full paged thumbnail grid so a
 * thousand-page gallery never inflates the detail. Uses GalleryAllThumbnailsContent's unified
 * windowed Stack canvas; tapping a thumb opens the reader at that page.
 */
@ComponentV2
export struct GalleryAllThumbnailsPage {
  @Local vm: AllThumbnailsViewModel = new AllThumbnailsViewModel();
  @Local params: AllThumbnailsParams = new AllThumbnailsParams();
  @Local layout: LayoutSafeAreaState = connectLayoutSafeArea();
  @Local listMode: ListModeState = connectListMode();
  @Local jumpPageText: string = '';
  @Local jumpError: string = '';
  @Local pageWidth: number = 0;
  private jumpSubmitting: boolean = false;
  private stack: NavPathStack = connectNavStack().stack;
  private readerTransitionScope: string =
    ReaderThumbnailTransitionCoordinator.allocateScope('all-thumbnails');
  private scroller: Scroller = new Scroller();
  private refreshController: PullRefreshController = new PullRefreshController();
  private jumpDialogController: CustomDialogController = new CustomDialogController({
    builder: CustomContentDialog({
      primaryTitle: $r('app.string.gallery_preview_jump'),
      contentBuilder: () => {
        this.JumpDialogContent()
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
          value: $r('app.string.gallery_preview_jump'),
          buttonStyle: ButtonStyleMode.TEXTUAL,
          action: () => {
            this.confirmJump()
          },
        },
      ],
    }),
    autoCancel: true,
    alignment: DialogAlignment.Center,
    customStyle: false,
  });

  private openReader(img: EhGalleryImage): void {
    const pageZeroBased: number = img.page > 0 ? img.page - 1 : 0
    const params: ReaderParams = new ReaderParams(
      this.params.gid,
      this.params.token,
      pageZeroBased,
      this.params.fileCount,
      this.params.title,
      this.vm.loadedImages(),
      this.vm.loadedPreviewPages(),
      this.vm.seedPerPage(),
      this.vm.loadedPreviewPageNumbers(),
      img.sUrl,
    )
    params.sourceLanguage = this.params.sourceLanguage
    ReaderThumbnailTransitionCoordinator.open(
      this.getUIContext(),
      this.readerTransitionScope,
      this.params.gid,
      pageZeroBased,
      img,
      params,
      (animated: boolean) => {
        connectReaderOverlayNavigation().open(params, animated)
      },
    )
  }

  private previewTitleBar(): Record<string, Object> {
    const title: Record<string, Object> = { 'mainTitle': AppStrings.get('gallery_preview') }
    const content: Record<string, Object> = { 'title': title, 'menu': this.jumpMenu() }
    return immersiveTitleBarOpts(content)
  }

  private jumpMenu(): Record<string, Object> {
    const firstInner: Record<string, Object> = {
      'label': $r('app.string.gallery_preview_first_page'),
      'icon': $r('sys.symbol.arrow_up_circle'),
      'isEnabled': true,
      'action': () => {
        this.backToFirstPage()
      },
    }
    const jumpInner: Record<string, Object> = {
      'label': $r('app.string.gallery_preview_jump'),
      'icon': $r('sys.symbol.arrow_right'),
      'isEnabled': true,
      'action': () => {
        this.openJumpDialog()
      },
    }
    const items: Record<string, Object>[] = [
      { 'content': firstInner },
      { 'content': jumpInner },
    ]
    return { 'value': items, 'maxCount': 2 }
  }

  @Local private pageViewport: CutoutRect | undefined = undefined;

  private scrollToItemIndex(targetIndex: number): void {
    if (targetIndex < 0) {
      return
    }
    const side: ContentSidePadding = this.pageViewport ? this.layout.sidePadding(0, this.pageViewport) :
      { left: 0, right: 0 }
    const w: number = this.pageWidth > 0 ? Math.max(1, this.pageWidth - side.left - side.right) : 364
    const overrideW: number = this.listMode.overrideWidthFor(ListMode.THUMBNAIL_GRID)
    const minW: number = overrideW > 0 ? overrideW : ThemeConstants.PREVIEW_THUMB_MIN_W
    const cols: number = galleryWaterfallColumnCount(w, minW, ThemeConstants.SPACE_SM, ThemeConstants.SPACE_MD)
    const rect: ThumbnailGridRect = computeThumbGridRect(
      targetIndex,
      w,
      ThemeConstants.SPACE_MD,
      0,
      ThemeConstants.SPACE_SM,
      cols,
      THUMBNAIL_DEFAULT_LABEL_H,
    )
    const topPad: number = this.layout.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT
    this.scroller.scrollTo({ xOffset: 0, yOffset: Math.max(0, topPad + rect.y - ThemeConstants.SPACE_SM) })
  }

  private async backToFirstPage(): Promise<void> {
    await this.vm.loadImagePage(1)
    setTimeout(() => {
      this.scroller.scrollTo({ xOffset: 0, yOffset: 0 })
    }, 50)
  }

  private scrollToImagePage(pageOneBased: number): void {
    const targetIndex: number = this.vm.visibleIndexForImagePage(pageOneBased)
    if (targetIndex < 0) {
      return
    }
    setTimeout(() => {
      this.scrollToItemIndex(targetIndex)
    }, 50)
  }

  private positionInitialImagePage(): void {
    const page: number = this.params.initialImagePage
    if (page <= 1) {
      return
    }
    if (this.vm.visibleIndexForImagePage(page) >= 0) {
      this.scrollToImagePage(page)
      return
    }
    this.vm.loadImagePage(page).then((loaded: boolean) => {
      if (loaded) {
        this.scrollToImagePage(page)
      }
    })
  }

  private maxImagePage(): number {
    return this.params.fileCount > 0 ? this.params.fileCount : this.vm.itemCount
  }

  private defaultJumpPage(): number {
    const maxPage: number = this.maxImagePage()
    if (maxPage <= 0) {
      return 1
    }
    return Math.min(maxPage, this.vm.itemCount + 1)
  }

  private openJumpDialog(): void {
    this.jumpPageText = `${this.defaultJumpPage()}`
    this.jumpError = ''
    this.jumpDialogController.open()
  }

  private closeJumpDialog(): void {
    try {
      this.jumpDialogController.close()
    } catch (_error) {
      // Dialog may already be dismissed by tapping outside.
    }
  }

  private jumpHelpText(): string {
    const maxPage: number = this.maxImagePage()
    if (maxPage <= 0) {
      return AppStrings.get('gallery_preview_jump_help')
    }
    return `${AppStrings.get('gallery_preview_jump_help')} 1 - ${maxPage}`
  }

  private confirmJump(): void {
    if (this.jumpSubmitting) {
      return
    }
    const page: number = Number.parseInt(this.jumpPageText, 10)
    const maxPage: number = this.maxImagePage()
    if (Number.isNaN(page) || page <= 0 || (maxPage > 0 && page > maxPage)) {
      this.jumpError = AppStrings.get('gallery_preview_jump_invalid')
      return
    }
    this.jumpSubmitting = true
    this.vm.loadImagePage(page)
      .then((loaded: boolean) => {
        this.jumpSubmitting = false
        if (!loaded) {
          this.jumpError = AppStrings.get('common_load_failed')
          return
        }
        this.closeJumpDialog()
        const targetIndex: number = this.vm.visibleIndexForImagePage(page)
        setTimeout(() => {
          this.scrollToItemIndex(targetIndex)
        }, 50)
      })
      .catch((_error: Error) => {
        this.jumpSubmitting = false
        this.jumpError = AppStrings.get('common_load_failed')
      })
  }

  @Builder
  JumpDialogContent() {
    PageJumpDialogContent({
      helpText: this.jumpHelpText(),
      value: this.jumpPageText,
      placeholder: $r('app.string.gallery_preview_jump_placeholder'),
      errorText: this.jumpError,
      onChange: (value: string) => {
        this.jumpPageText = value
        this.jumpError = ''
      },
    })
  }

  build() {
    HdsNavDestination() {
      Stack() {
        GalleryAllThumbnailsContent({
          vm: this.vm,
          scroller: this.scroller,
          controller: this.refreshController,
          transitionScope: this.readerTransitionScope,
          onOpen: (img: EhGalleryImage) => {
            this.openReader(img)
          },
        })
      }
      .width('100%')
      .height('100%')
      .onAreaChange((_oldValue: Area, newValue: Area) => {
        this.pageViewport = viewportFromArea(newValue)
        const w: number = Number(newValue.width)
        if (w > 0 && Math.abs(this.pageWidth - w) > 0.5) {
          this.pageWidth = w
        }
      })
    }
    .titleBar(this.previewTitleBar())
    .onBackPressed((): boolean => ReaderTrialEntryRelay.cancelPending(connectSiteMode().isEx ? 'ex' : 'eh', this.params.gid))
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    .onReady((context: NavDestinationContext) => {
      const p = context.pathInfo.param as AllThumbnailsParams
      if (p !== undefined && p.gid.length > 0) {
        this.params = p
        this.vm.seed(p)
        this.positionInitialImagePage()
      }
    })
  }
}
