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
  PullRefreshGridScaffold,
  PullRefreshController,
  AppStrings,
  ListMode,
  immersiveTitleBarOpts,
  ReaderThumbnailTransitionCoordinator,
  PageJumpDialogContent,
  ThumbnailGridMotionController,
  ThumbnailGridRect,
  computeThumbGridRect,
  connectListMode,
  ListModeState,
  galleryWaterfallColumnCount,
  THUMBNAIL_DEFAULT_LABEL_H,
  THUMBNAIL_TILE_ASPECT,
} from 'shared'
import { AllThumbnailsViewModel } from '../viewmodel/AllThumbnailsViewModel'

/**
 * Reusable full-thumbnail browsing surface. Its host owns the ViewModel, Scroller, refresh controller,
 * route shell, title actions, and sheets; this component only renders the existing paged grid and
 * forwards thumbnail activation. Keeping those owners outside lets another page mount the same surface
 * without duplicating navigation chrome or losing paging state when the surface is recomposed.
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
  @Local thumbnailReloadToken: number = 0;
  @Local gridMeasuredWidth: number = 0;
  @Local motionEpoch: number = 0;
  @Local listMode: ListModeState = connectListMode();
  private thumbMotion: ThumbnailGridMotionController = new ThumbnailGridMotionController();

  private currentCellWidth(): number {
    if (this.gridMeasuredWidth <= 0) return 0
    const overrideW: number = this.listMode.overrideWidthFor(ListMode.THUMBNAIL_GRID)
    const minW: number = overrideW > 0 ? overrideW : ThemeConstants.PREVIEW_THUMB_MIN_W
    const cols: number = galleryWaterfallColumnCount(
      this.gridMeasuredWidth,
      minW,
      ThemeConstants.SPACE_SM,
      ThemeConstants.SPACE_MD,
    )
    return computeThumbGridRect(
      0,
      this.gridMeasuredWidth,
      ThemeConstants.SPACE_MD,
      0,
      ThemeConstants.SPACE_SM,
      cols,
      THUMBNAIL_DEFAULT_LABEL_H,
    ).width
  }

  private armPredictedPinch(nextCols: number, gridWidth: number): void {
    const ui = this.getUIContext()
    const loaded: EhGalleryImage[] = this.vm.loadedImages()
    const ids: string[] = loaded.map((img: EhGalleryImage): string => this.tileMotionId(img))
    this.thumbMotion.capture(ui, ids)
    const w: number = gridWidth > 0 ? gridWidth : this.gridMeasuredWidth
    if (w <= 0 || nextCols <= 0) {
      return
    }
    const oldRects: Map<string, ThumbnailGridRect> = new Map()
    const predRects: Map<string, ThumbnailGridRect> = new Map()
    const padX: number = ThemeConstants.SPACE_MD
    const gap: number = ThemeConstants.SPACE_SM
    const oldOverride: number = this.listMode.overrideWidthFor(ListMode.THUMBNAIL_GRID)
    const oldMinW: number = oldOverride > 0 ? oldOverride : ThemeConstants.PREVIEW_THUMB_MIN_W
    const oldCols: number = galleryWaterfallColumnCount(w, oldMinW, gap, padX)
    let originY: number = NaN
    let labelH: number = THUMBNAIL_DEFAULT_LABEL_H
    // Measure visible oldRects and calibrate row-0 top origin & actual label height.
    for (let i: number = 0; i < loaded.length; i++) {
      const id: string = ids[i]
      try {
        const rect = ui.getComponentUtils().getRectangleById(id)
        const rw: number = ui.px2vp(rect.size.width)
        const rh: number = ui.px2vp(rect.size.height)
        if (rw > 0 && rh > 0) {
          const rx: number = ui.px2vp(rect.windowOffset.x)
          const ry: number = ui.px2vp(rect.windowOffset.y)
          oldRects.set(id, { x: rx, y: ry, width: rw, height: rh })
          if (Number.isNaN(originY)) {
            labelH = Math.max(0, rh - rw * THUMBNAIL_TILE_ASPECT)
            const oldRow: number = Math.floor(i / Math.max(1, oldCols))
            originY = ry - oldRow * (rh + gap)
          }
        }
      } catch (_ignored) {
        // Offscreen LazyForEach item; skip.
      }
    }
    if (oldRects.size === 0 || Number.isNaN(originY)) {
      return
    }
    for (let i: number = 0; i < loaded.length; i++) {
      const id: string = ids[i]
      if (!oldRects.has(id)) continue
      const pred: ThumbnailGridRect = computeThumbGridRect(i, w, padX, 0, gap, nextCols, labelH)
      predRects.set(id, { x: pred.x, y: originY + pred.y, width: pred.width, height: pred.height })
    }
    // Prepare fresh updaters in JS memory WITHOUT touching live attached attributes, then
    // bump motionEpoch in the same synchronous JS turn as setWidthFor so ArkUI commits
    // columnsTemplate, explicitWidth, and initial inverse transform atomically on T1#1.
    const nextEpoch: number = this.motionEpoch + 1
    this.thumbMotion.armForNextBuild(nextEpoch, oldRects, predRects)
    this.motionEpoch = nextEpoch
  }

  aboutToDisappear(): void {
    this.thumbMotion.reset()
  }

  private tileMotionId(img: EhGalleryImage): string {
    return `all-thumbs-motion-${this.transitionScope}-${img.page}`
  }

  private loadedMotionIds(): string[] {
    return this.vm.loadedImages().map((img: EhGalleryImage): string => this.tileMotionId(img))
  }

  private loadNextIfTailAppeared(index: number): void {
    if (index < this.vm.itemCount - 1) {
      return
    }
    if (!this.vm.loading && this.vm.error.length === 0 && this.vm.hasMore()) {
      this.vm.loadNext()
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
      this.scroller.scrollToIndex(targetIndex)
    }, 50)
  }

  private async refreshThumbnailLoads(): Promise<void> {
    this.thumbnailReloadToken += 1
    await this.loadPreviousPreviewPage()
  }

  build() {
    PullRefreshGridScaffold({
      scroller: this.scroller,
      backToTop: this.backToTop,
      // Responsive: ArkUI derives columns from the pane width + min comfortable thumb width. Tiles
      // consume their actual cell width locally; this surface does not hand-calculate columns or cells.
      minColumnWidth: ThemeConstants.PREVIEW_THUMB_MIN_W,
      pinchModeKey: ListMode.THUMBNAIL_GRID,
      itemCount: this.vm.itemCount,
      bottomPadding: ThemeConstants.SPACE_XL,
      controller: this.controller,
      onRefresh: async () => {
        await this.refreshThumbnailLoads()
      },
      onBottomRefresh: async () => {
        await this.vm.loadNext()
      },
      canStartBottomRefresh: () => this.vm.hasMore(),
      onReachEnd: () => {
        this.vm.loadNext()
      },
      showFooter: true,
      footerIsLoading: this.vm.loading,
      footerHasMore: this.vm.hasMore(),
      footerIsError: this.vm.error.length > 0 && this.vm.hasMore(),
      onFooterRetry: () => {
        this.vm.loadNext()
      },
      onUserScroll: () => {
        if (this.onUserScroll) {
          this.onUserScroll()
        }
      },
      onGridWidthMeasured: (width: number) => {
        if (width > 0 && Math.abs(this.gridMeasuredWidth - width) > 0.5) {
          this.gridMeasuredWidth = width
        }
      },
      onBeforePinchColumnChange: (nextCols?: number, _nextMinWidth?: number, gridWidth?: number) => {
        if (nextCols !== undefined && nextCols > 0) {
          this.armPredictedPinch(nextCols, gridWidth ?? this.gridMeasuredWidth)
        } else {
          this.thumbMotion.capture(this.getUIContext(), this.loadedMotionIds())
        }
      },
      onAfterPinchColumnChange: () => {
        this.thumbMotion.play(this.getUIContext(), this.loadedMotionIds())
      },
      onPinchCancel: () => {
        const nextEpoch: number = this.motionEpoch + 1
        this.thumbMotion.reset()
        this.motionEpoch = nextEpoch
        this.thumbMotion.releaseOldEpochs(nextEpoch)
      },
    }) {
      LazyForEach(
        this.vm.dataSource,
        (img: EhGalleryImage, index: number) => {
          GridItem() {
            PreviewThumbTile({
              image: img,
              reloadToken: this.thumbnailReloadToken,
              explicitWidth: this.currentCellWidth(),
              transitionSourceId: ReaderThumbnailTransitionCoordinator.sourceId(
                this.transitionScope,
                img.page - 1,
              ),
              onTap: () => {
                this.onOpen(img)
              },
            })
          }
          .id(this.tileMotionId(img))
          .attributeModifier(this.thumbMotion.modifierFor(this.tileMotionId(img), this.motionEpoch))
          .onAppear(() => {
            this.loadNextIfTailAppeared(index)
          })
        },
        (img: EhGalleryImage) => `${img.page}`,
      )
    }
  }
}

/**
 * The separate all-thumbnails page (eros_fe galleryAllThumbnails). The detail page shows only the
 * first preview page as a peek and links here; this page owns the full paged thumbnail grid so a
 * thousand-page gallery never inflates the detail. Native PullRefreshGridScaffold; tapping a thumb
 * opens the reader at that page. Page jump and first-page return live in the title bar; bidirectional
 * previous-page pull is a follow-up.
 */
@ComponentV2
export struct GalleryAllThumbnailsPage {
  @Local vm: AllThumbnailsViewModel = new AllThumbnailsViewModel();
  @Local params: AllThumbnailsParams = new AllThumbnailsParams();
  @Local jumpPageText: string = '';
  @Local jumpError: string = '';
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

  private async backToFirstPage(): Promise<void> {
    await this.vm.loadImagePage(1)
    const targetIndex: number = this.vm.visibleIndexForImagePage(1)
    if (targetIndex < 0) {
      return
    }
    setTimeout(() => {
      this.scroller.scrollToIndex(targetIndex)
    }, 50)
  }

  private scrollToImagePage(pageOneBased: number): void {
    const targetIndex: number = this.vm.visibleIndexForImagePage(pageOneBased)
    if (targetIndex < 0) {
      return
    }
    setTimeout(() => {
      this.scroller.scrollToIndex(targetIndex)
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
          if (targetIndex >= 0) {
            this.scroller.scrollToIndex(targetIndex)
          }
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
