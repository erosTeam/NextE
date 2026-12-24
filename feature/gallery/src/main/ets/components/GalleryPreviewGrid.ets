import { common } from '@kit.AbilityKit'
import { FrameCallback } from '@kit.ArkUI'
import {
  ThemeConstants,
  EhGalleryImage,
  EhSpriteThumbnail,
  PreviewThumbTile,
  GroupedListSection,
  ListMode,
  ListModeSettings,
  ListModeState,
  connectListMode,
  clampColumnWidth,
  galleryWaterfallColumnCount,
  connectReaderThumbnailTransition,
  ReaderThumbnailTransitionCoordinator,
  ReaderThumbnailTransitionState,
  EhConstants,
  ImagePipelineService,
  EH_IMAGE_PRIORITY_LOW,
  GalleryDetailTransitionPhase,
  GalleryDetailTransitionState,
  connectGalleryDetailTransition,
  ReaderTrialEntryRelay,
  ReaderTrialEntrySourceHandle,
  ReaderTrialThumbnailIdentity,
  EhThumbnailSnapshotSource,
  SiteModeState,
  connectSiteMode,
  ThumbnailGridMotionController,
  ThumbnailGridRect,
  computeThumbGridRect,
  computeThumbGridTotalHeight,
  THUMBNAIL_DEFAULT_LABEL_H,
} from 'shared'

// Horizontal-mode row thumb height (eros_fe ThumbHorizontalList ~200 incl. labels): each thumb keeps
// its true aspect at this height so its width varies with no white-border padding.
const PREVIEW_H: number = 150
const PREVIEW_RENDER_BATCH_SIZE: number = 3

/** Ownership-only extraction: the existing source/content Stacks retain their native tree and geometry. */
@ComponentV2
struct GalleryPreviewHorizontalSource {
  @Require @Param image: EhGalleryImage;
  @Param sourceId: string = '';
  @Param displayWidth: number = 0;
  @Param reloadToken: number = 0;
  @Local private readerTransition: ReaderThumbnailTransitionState = connectReaderThumbnailTransition();
  @Local private siteMode: SiteModeState = connectSiteMode();
  private mounted: boolean = false;
  private handle: ReaderTrialEntrySourceHandle | null = null;
  private snapshot: EhThumbnailSnapshotSource | null = null;

  @Monitor('image', 'sourceId', 'siteMode.isEx')
  private syncSource(): void {
    if (this.handle !== null) ReaderTrialEntryRelay.unbindSource(this.handle)
    this.handle = null
    if (!this.mounted || this.sourceId.length === 0) return
    const sourceId = this.sourceId
    const identity = new ReaderTrialThumbnailIdentity(this.image)
    const handle = ReaderTrialEntryRelay.bindSource(sourceId, this.image,
      (): boolean => this.mounted && this.sourceId === sourceId && identity.matches(this.image) &&
        !this.readerTransition.sourceHidden(sourceId))
    this.handle = handle
    ReaderTrialEntryRelay.updateSnapshot(handle, this.snapshot)
  }

  private onSnapshot(source: EhThumbnailSnapshotSource | null): void {
    if (source === null) {
      if (this.snapshot === null || !this.snapshot.isCurrent()) this.snapshot = null
    } else if (source.isCurrent() && new ReaderTrialThumbnailIdentity(this.image).matchesSnapshot(source)) {
      this.snapshot = source
    }
    if (this.handle !== null) ReaderTrialEntryRelay.updateSnapshot(this.handle, this.snapshot)
  }

  private unmountSource(): void {
    this.mounted = false
    if (this.handle !== null) ReaderTrialEntryRelay.unbindSource(this.handle)
    this.handle = null
    this.snapshot = null
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Stack({ alignContent: Alignment.Center }) {
        EhSpriteThumbnail({
          url: this.image.thumbUrl,
          thumbWidth: this.image.thumbWidth,
          thumbHeight: this.image.thumbHeight,
          offsetX: this.image.thumbOffsetX,
          imageKey: this.image.imgkey,
          spriteWidth: this.image.spriteWidth,
          spriteHeight: this.image.spriteHeight,
          previewGeometryWholePage: this.image.previewGeometryWholePage,
          fitHeight: true,
          displayHeight: PREVIEW_H,
          loadDuringDetailPush: true,
          enableImageBlock: true,
          reloadToken: this.reloadToken,
          radius: 0,
          onSnapshotSourceChange: (source: EhThumbnailSnapshotSource | null): void => { this.onSnapshot(source) },
        })
      }
      .id(ReaderThumbnailTransitionCoordinator.sourceSnapshotId(this.sourceId))
      .width('100%')
      .height('100%')
    }
    .id(this.sourceId)
    .onAppear((): void => { this.mounted = true; this.syncSource() })
    .onDisAppear((): void => { this.unmountSource() })
    .width(this.displayWidth)
    .height(PREVIEW_H)
    .borderRadius(ThemeConstants.THUMB_RADIUS)
    .clip(true)
    .visibility(this.readerTransition.sourceHidden(this.sourceId) ? Visibility.Hidden : Visibility.Visible)
    .onVisibleAreaChange([0.0, 1.0], (isExpanding: boolean, currentRatio: number): void => {
      console.info(
        `[NextEVisReport] id=${this.sourceId} expanding=${isExpanding}` +
        ` ratio=${currentRatio.toFixed(4)} phase=${this.readerTransition.phase}`,
      )
      this.readerTransition.reportSourceVisibility(this.sourceId, isExpanding && currentRatio >= 0.999)
    })
  }
}

class GalleryPreviewRenderFrameCallback extends FrameCallback {
  private action: () => void

  constructor(action: () => void) {
    super()
    this.action = action
  }

  onFrame(_frameTimeInNano: number): void {}

  onIdle(_timeLeftInNano: number): void {
    this.action()
  }
}

/**
 * Detail-page preview section — eros_fe ThumbTile + GalleryBody dispatch, restored to its three modes
 * driven by the two thumbnail settings the parent passes in (both default false → GRID):
 *   - hidden=true     → NO inline previews; the tappable "查看全部 >" header AND a centered "more previews"
 *                       button both open all-thumbnails (eros_fe hidden-inline MorePreviewButton).
 *   - horizontal=true → a tappable "预览 (n) 查看全部 >" header that opens all-thumbnails, over a horizontal
 *                       scrolling row of fixed-height thumbs (eros_fe ThumbHorizontalList).
 *   - else (GRID)     → the SAME tappable "查看全部 >" header + an inline wrap-grid peek of the first preview
 *                       page + a centered "更多预览/没有更多预览" button below (eros_fe ThumbSliverGrid + MorePreviewButton).
 * The all-thumbnails page is reachable via the header in EVERY mode (and the button in grid/hidden);
 * onOpen(page0) opens the reader.
 */
@ComponentV2
export struct GalleryPreviewGrid {
  @Require @Param images: EhGalleryImage[];
  @Param total: number = 0;
  @Param hasMore: boolean = false;
  @Param horizontal: boolean = false;
  @Param hidden: boolean = false;
  @Param thumbnailReloadToken: number = 0;
  @Param transitionScope: string = '';
  @Local listMode: ListModeState = connectListMode();
  @Local readerTransition: ReaderThumbnailTransitionState = connectReaderThumbnailTransition();
  @Local galleryDetailTransition: GalleryDetailTransitionState = connectGalleryDetailTransition();
  @Local measuredWidth: number = 0;
  @Local flightContainerH: number = 0;
  @Local layoutCols: number = 0;
  @Local motionEpoch: number = 0;
  @Local tileLabelH: number = THUMBNAIL_DEFAULT_LABEL_H;
  // Keep one visible row in the initial tree so a cached detail never paints an empty preview card.
  // Only the remaining tiles wait for the transition boundary and idle-frame batching.
  @Local renderedImageCount: number = PREVIEW_RENDER_BATCH_SIZE;
  @Event onOpen: (image: EhGalleryImage) => void = (_image: EhGalleryImage) => {};
  @Event onMore: (initialImagePage: number) => void = (_initialImagePage: number) => {};
  private pinchStartW: number = 0;
  private pinchStartRawOverride: number = 0;
  private pinchStartCols: number = 0;
  private pinchCommitted: boolean = false;
  private thumbMotion: ThumbnailGridMotionController = new ThumbnailGridMotionController();
  private preloadedSpriteUrls: string[] = [];
  private renderBatchScheduled: boolean = false;
  private renderBatchEpoch: number = 0;

  aboutToAppear(): void {
    this.preloadSpriteSheets()
    this.scheduleNextRenderBatch()
  }

  aboutToDisappear(): void {
    this.renderBatchEpoch += 1
    this.renderBatchScheduled = false
    this.thumbMotion.reset()
  }

  @Monitor('images')
  onPreviewImagesChanged(): void {
    this.preloadSpriteSheets()
    this.scheduleNextRenderBatch()
  }

  @Monitor('hidden')
  onPreviewVisibilityChanged(): void {
    this.preloadSpriteSheets()
    this.scheduleNextRenderBatch()
  }

  @Monitor('galleryDetailTransition.phase')
  onGalleryDetailTransitionPhaseChanged(): void {
    this.scheduleNextRenderBatch()
  }

  private preloadSpriteSheets(): void {
    if (this.hidden) {
      return
    }
    // One preview page can contain many tiles backed by only a few sprite sheets. Warm each unique
    // sheet asynchronously while the detail transition runs; the tile nodes mount after Navigation
    // settles and reuse ImageKnife's memory/file cache instead of all decoding on the transition frame.
    this.images.forEach((image: EhGalleryImage) => {
      const url: string = EhConstants.cdnThumb(image.thumbUrl)
      if (url.length === 0 || this.preloadedSpriteUrls.includes(url)) {
        return
      }
      this.preloadedSpriteUrls.push(url)
      ImagePipelineService.preloadCover(url, EH_IMAGE_PRIORITY_LOW)
    })
  }

  private transitionAllowsTileRendering(): boolean {
    if (!this.galleryDetailTransition.eligible) {
      return true
    }
    return this.galleryDetailTransition.phase !== GalleryDetailTransitionPhase.PREPARING &&
      this.galleryDetailTransition.phase !== GalleryDetailTransitionPhase.OPENING
  }

  private scheduleNextRenderBatch(): void {
    if (
      this.hidden ||
      !this.transitionAllowsTileRendering() ||
      this.renderBatchScheduled ||
      this.renderedImageCount >= this.images.length
    ) {
      return
    }
    this.renderBatchScheduled = true
    const epoch: number = this.renderBatchEpoch
    this.getUIContext().postFrameCallback(new GalleryPreviewRenderFrameCallback((): void => {
      if (epoch !== this.renderBatchEpoch) {
        return
      }
      this.renderBatchScheduled = false
      if (!this.transitionAllowsTileRendering()) {
        return
      }
      this.renderedImageCount = Math.min(
        this.images.length,
        this.renderedImageCount + PREVIEW_RENDER_BATCH_SIZE,
      )
      this.scheduleNextRenderBatch()
    }))
  }

  private renderedImages(): EhGalleryImage[] {
    const out: EhGalleryImage[] = []
    const count: number = Math.min(this.renderedImageCount, this.images.length)
    for (let i: number = 0; i < count; i++) {
      out.push(this.images[i])
    }
    return out
  }

  private lastImagePage(): number {
    if (this.images.length === 0) {
      return 0
    }
    return this.images[this.images.length - 1].page
  }

  private horizontalThumbWidth(image: EhGalleryImage): number {
    if (image.thumbWidth > 0 && image.thumbHeight > 0) {
      return PREVIEW_H * image.thumbWidth / image.thumbHeight
    }
    return PREVIEW_H * 0.7
  }

  private transitionSourceId(image: EhGalleryImage): string {
    return ReaderThumbnailTransitionCoordinator.sourceId(this.transitionScope, image.page - 1)
  }

  // Centered tappable entry into the all-thumbnails page (eros_fe MorePreviewButton). The label reflects
  // whether more pages remain, but the row always navigates.
  @Builder
  moreButton(initialImagePage: number) {
    Row({ space: ThemeConstants.SPACE_XS }) {
      Text(
        this.hasMore
          ? $r('app.string.detail_more_previews')
          : $r('app.string.detail_no_more_previews'),
      )
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor($r('sys.color.font_emphasize'))
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor([$r('sys.color.font_tertiary')])
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ top: ThemeConstants.SPACE_MD, bottom: ThemeConstants.SPACE_SM })
    .onClick(() => {
      this.onMore(initialImagePage)
    })
  }

  // Section header. `entry` = this header IS an all-thumbnails entry: show the visible "查看全部 >"
  // affordance and make the whole row tappable (→ onMore). All three modes pass entry=true so the header
  // is always a real, affordanced entry (no invisible tap target); GRID/HIDDEN also keep the button below.
  @Builder
  sectionHeader(entry: boolean) {
    Row({ space: ThemeConstants.SPACE_XS }) {
      Text($r('app.string.gallery_preview'))
        .fontSize(ThemeConstants.FONT_SIZE_TITLE)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))
      Text(`(${this.total > 0 ? this.total : this.images.length})`)
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor($r('sys.color.font_tertiary'))
      Blank()
      if (entry) {
        Text($r('app.string.detail_view_all'))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_emphasize'))
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor([$r('sys.color.font_tertiary')])
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      if (entry) {
        this.onMore(0)
      }
    })
  }

  // Horizontal scrolling row of fixed-height thumbs (each keeps true aspect).
  @Builder
  horizontalRow() {
    List({ space: ThemeConstants.SPACE_SM }) {
      ForEach(
        this.renderedImages(),
        (img: EhGalleryImage) => {
          ListItem() {
            Column({ space: 2 }) {
              Stack({ alignContent: Alignment.Center }) {
                GalleryPreviewHorizontalSource({
                  image: img,
                  sourceId: this.transitionSourceId(img),
                  displayWidth: this.horizontalThumbWidth(img),
                  reloadToken: this.thumbnailReloadToken,
                })
              }
              .width(this.horizontalThumbWidth(img))
              .height(PREVIEW_H)
              Text(`${img.page}`)
                .fontSize(ThemeConstants.FONT_SIZE_TINY)
                .fontColor($r('sys.color.font_tertiary'))
            }
            .alignItems(HorizontalAlign.Center)
            .onClick(() => {
              this.onOpen(img)
            })
          }
        },
        (img: EhGalleryImage) => `${img.page}`,
      )
    }
    .listDirection(Axis.Horizontal)
    .height(PREVIEW_H + 22)
    .width('100%')
    .scrollBar(BarState.Off)
  }

  // Inline grid peek of the first preview page. Responsive column count via columnsTemplate (a true Grid,
  // not a wrapping Flex) so tiles align in columns with uniform gap and the last row left-aligns naturally.
  private columnsTemplate(): string {
    return `repeat(auto-fit, ${this.effectiveMinWidth()}vp)`
  }

  private effectiveMinWidth(): number {
    const override: number = this.listMode.overrideWidthFor(ListMode.THUMBNAIL_GRID)
    return override > 0 ? override : ThemeConstants.PREVIEW_THUMB_MIN_W
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private currentColumns(): number {
    return galleryWaterfallColumnCount(
      this.measuredWidth,
      this.effectiveMinWidth(),
      ThemeConstants.SPACE_SM,
      0,
    )
  }

  private previewTileMotionId(image: EhGalleryImage): string {
    return `preview-motion-${this.transitionScope}-${image.page}`
  }

  private visiblePreviewTileIds(): string[] {
    return this.renderedImages().map((img: EhGalleryImage): string => this.previewTileMotionId(img))
  }

  private activeLayoutCols(): number {
    return this.layoutCols > 0 ? this.layoutCols : this.currentColumns()
  }

  private applyPinch(scale: number): void {
    if (this.pinchCommitted || this.measuredWidth <= 0) {
      return
    }
    const next: number = clampColumnWidth(this.pinchStartW * scale)
    const cols: number = galleryWaterfallColumnCount(
      this.measuredWidth,
      next,
      ThemeConstants.SPACE_SM,
      0,
    )
    if (cols !== this.pinchStartCols) {
      this.pinchCommitted = true
      const baseCols: number = this.activeLayoutCols()
      if (this.layoutCols <= 0) {
        this.layoutCols = baseCols
      }
      const items: EhGalleryImage[] = this.renderedImages()
      const ids: string[] = items.map((img: EhGalleryImage): string => this.previewTileMotionId(img))
      const baseRects: Map<string, ThumbnailGridRect> = new Map()
      const newRects: Map<string, ThumbnailGridRect> = new Map()
      for (let i: number = 0; i < items.length; i++) {
        const id: string = ids[i]
        baseRects.set(id, computeThumbGridRect(i, this.measuredWidth, 0, 0, ThemeConstants.SPACE_SM, baseCols, this.tileLabelH))
        newRects.set(id, computeThumbGridRect(i, this.measuredWidth, 0, 0, ThemeConstants.SPACE_SM, cols, this.tileLabelH))
      }
      const oldTotalH: number = computeThumbGridTotalHeight(items.length, this.measuredWidth, 0, 0, ThemeConstants.SPACE_SM, baseCols, this.tileLabelH)
      const newTotalH: number = computeThumbGridTotalHeight(items.length, this.measuredWidth, 0, 0, ThemeConstants.SPACE_SM, cols, this.tileLabelH)
      this.flightContainerH = Math.max(oldTotalH, newTotalH)
      // Keep declarative layoutCols pinned to baseCols throughout flight so T1#1 has zero
      // layout jump and zero reverse-scale overshoot; animate (0,0,1,1) -> target delta,
      // then atomically flip layoutCols + motionEpoch (identity updater) on settle.
      this.listMode.setWidthFor(ListMode.THUMBNAIL_GRID, next)
      const runEpoch: number = this.motionEpoch
      this.thumbMotion.playFromRestToTarget(
        this.getUIContext(),
        ids,
        baseRects,
        newRects,
        runEpoch,
        (): void => {
          const nextEpoch: number = this.motionEpoch + 1
          this.layoutCols = 0
          this.flightContainerH = 0
          this.motionEpoch = nextEpoch
          this.thumbMotion.releaseOldEpochs(nextEpoch)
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

  private gridCellRect(index: number): ThumbnailGridRect {
    const w: number = this.measuredWidth > 0 ? this.measuredWidth : 340
    return computeThumbGridRect(index, w, 0, 0, ThemeConstants.SPACE_SM, this.activeLayoutCols(), this.tileLabelH)
  }

  private gridContainerHeight(): number {
    if (this.flightContainerH > 0) {
      return this.flightContainerH
    }
    const w: number = this.measuredWidth > 0 ? this.measuredWidth : 340
    return computeThumbGridTotalHeight(
      this.renderedImages().length,
      w,
      0,
      0,
      ThemeConstants.SPACE_SM,
      this.activeLayoutCols(),
      this.tileLabelH,
    )
  }

  @Builder
  gridPeek() {
    Stack({ alignContent: Alignment.TopStart }) {
      ForEach(
        this.renderedImages(),
        (img: EhGalleryImage, index: number) => {
          Stack({ alignContent: Alignment.TopStart }) {
            PreviewThumbTile({
              image: img,
              reloadToken: this.thumbnailReloadToken,
              loadDuringDetailPush: true,
              explicitWidth: this.gridCellRect(index).width,
              transitionSourceId: this.transitionSourceId(img),
              imageScaleMotion: this.thumbMotion.imageModifierFor(this.previewTileMotionId(img), this.motionEpoch),
              labelShiftMotion: this.thumbMotion.labelModifierFor(this.previewTileMotionId(img), this.motionEpoch),
              radiusMotion: this.thumbMotion.radiusModifierFor(this.previewTileMotionId(img), this.motionEpoch),
              onTap: () => {
                this.onOpen(img)
              },
            })
          }
          .width(this.gridCellRect(index).width)
          .height(this.gridCellRect(index).height)
          .position({ x: this.gridCellRect(index).x, y: this.gridCellRect(index).y })
          .id(this.previewTileMotionId(img))
          .attributeModifier(this.thumbMotion.modifierFor(this.previewTileMotionId(img), this.motionEpoch))
        },
        (img: EhGalleryImage) => `${img.page}`,
      )
    }
    .width('100%')
    .height(this.gridContainerHeight())
    .clip(false)
    .gesture(
      PinchGesture({ fingers: 2 })
        .onActionStart(() => {
          this.pinchStartRawOverride = this.listMode.overrideWidthFor(ListMode.THUMBNAIL_GRID)
          this.pinchStartW = this.effectiveMinWidth()
          this.pinchStartCols = this.currentColumns()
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
          this.flightContainerH = 0
          this.listMode.setWidthFor(ListMode.THUMBNAIL_GRID, this.pinchStartRawOverride)
          this.thumbMotion.reset()
          this.motionEpoch = nextEpoch
          this.thumbMotion.releaseOldEpochs(nextEpoch)
          this.pinchCommitted = false
        }),
    )
    .onAreaChange((_oldValue: Area, newValue: Area) => {
      const parsed: number = Number.parseFloat(`${newValue.width}`)
      if (parsed > 0) {
        this.measuredWidth = parsed
      }
    })
  }

  build() {
    GroupedListSection({
      inset: ThemeConstants.SPACE_MD,
      surfaceColor: $r('app.color.gallery_detail_card_background'),
    }) {
      Column({ space: ThemeConstants.SPACE_SM }) {
        if (this.hidden) {
          // Hidden-inline: no previews — the tappable header AND the button below both open all-thumbnails
          // (eros_fe hideGalleryThumbnails still offers a MorePreviewButton).
          this.sectionHeader(true)
          this.moreButton(0)
        } else if (this.horizontal) {
          this.sectionHeader(true)
          this.horizontalRow()
        } else {
          // Default GRID: tappable header entry + inline first-page peek + the button below.
          this.sectionHeader(true)
          this.gridPeek()
          this.moreButton(this.lastImagePage())
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }
}
