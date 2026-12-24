import { common } from '@kit.AbilityKit'
import { HdsNavDestination } from '@kit.UIDesignKit'
import { CustomContentDialog } from '@kit.ArkUI'
import {
  ThemeConstants,
  ReaderTrialEntryRelay,
  connectSiteMode,
  EhGalleryImage,
  PreviewThumbTile,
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
  ListModeState,
  galleryWaterfallColumnCount,
  clampColumnWidth,
  THUMBNAIL_DEFAULT_LABEL_H,
} from 'shared'
import { AllThumbnailsViewModel } from '../viewmodel/AllThumbnailsViewModel'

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
  @Event onOpen: (image: EhGalleryImage) => void = (_image: EhGalleryImage) => {};
  @Event onUserScroll?: () => void;
  @Local private layout: LayoutSafeAreaState = connectLayoutSafeArea();
  @Local private listMode: ListModeState = connectListMode();
  @Local private thumbnailReloadToken: number = 0;
  @Local private measuredWidth: number = 0;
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

  aboutToDisappear(): void {
    this.thumbMotion.reset()
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private topPadding(): number {
    return this.layout.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT
  }

  private bottomPadding(): number {
    return this.layout.bottomAvoidHeight + ThemeConstants.SPACE_XL
  }

  private gridWidth(): number {
    return this.measuredWidth > 0 ? this.measuredWidth : 364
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

  private windowedEntries(): WindowThumbEntry[] {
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
    setTimeout(() => {
      const targetY: number = this.topPadding() + this.cellRect(targetIndex, this.activeLayoutCols()).y
      this.scroller.scrollTo({ xOffset: 0, yOffset: Math.max(0, targetY - ThemeConstants.SPACE_SM) })
    }, 50)
  }

  private async refreshThumbnailLoads(): Promise<void> {
    this.thumbnailReloadToken += 1
    await this.loadPreviousPreviewPage()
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
                PreviewThumbTile({
                  image: entry.image,
                  reloadToken: this.thumbnailReloadToken,
                  explicitWidth: this.cellRect(entry.index, this.activeLayoutCols()).width,
                  transitionSourceId: ReaderThumbnailTransitionCoordinator.sourceId(
                    this.transitionScope,
                    entry.image.page - 1,
                  ),
                  imageScaleMotion: this.thumbMotion.imageModifierFor(this.tileMotionId(entry.image), this.motionEpoch),
                  labelShiftMotion: this.thumbMotion.labelModifierFor(this.tileMotionId(entry.image), this.motionEpoch),
                  radiusMotion: this.thumbMotion.radiusModifierFor(this.tileMotionId(entry.image), this.motionEpoch),
                  onTap: () => {
                    this.onOpen(entry.image)
                  },
                })
              }
              .width(this.cellRect(entry.index, this.activeLayoutCols()).width)
              .height(this.cellRect(entry.index, this.activeLayoutCols()).height)
              .position({
                x: this.cellRect(entry.index, this.activeLayoutCols()).x,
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
          .width('100%')
          .position({ x: 0, y: this.footerTopY() })
        }
        .width('100%')
        .height(this.totalContentHeight())
        .clip(false)
      }
      .scrollable(ScrollDirection.Vertical)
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
      .onAreaChange((_oldValue: Area, newValue: Area) => {
        const w: number = Number.parseFloat(`${newValue.width}`)
        const h: number = Number.parseFloat(`${newValue.height}`)
        if (w > 0 && Math.abs(this.measuredWidth - w) > 0.5) {
          this.measuredWidth = w
        }
        if (h > 0 && Math.abs(this.viewportHeight - h) > 0.5) {
          this.viewportHeight = h
        }
      })
      .onDidScroll((_xOffset: number, _yOffset: number) => {
        const nextY: number = Math.max(0, this.scroller.currentOffset().yOffset)
        if (Math.abs(nextY - this.scrollY) > 0.5) {
          this.scrollY = nextY
          this.maybeLoadNearTail()
        }
      })
      .onWillScroll((_xOffset: number, _yOffset: number, _state: ScrollState, source: ScrollSource) => {
        if (this.onUserScroll && isDirectUserScroll(source)) {
          this.onUserScroll()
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

  private scrollToItemIndex(targetIndex: number): void {
    if (targetIndex < 0) {
      return
    }
    const w: number = this.pageWidth > 0 ? this.pageWidth : 364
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
        const w: number = Number.parseFloat(`${newValue.width}`)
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
