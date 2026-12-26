import { AttributeUpdater } from '@kit.ArkUI'
import { FeedBox, feedBoxIsContain } from '../state/GalleryFeedPlane'
import { ContentTransitionType } from '@ohos/imageknifepro'
import { image } from '@kit.ImageKit'
import { ThemeConstants } from '../theme/ThemeConstants'
import { EhConstants } from '../constants/EhConstants'
import { GalleryCoverLease, galleryCoverBitmapCache } from '../services/GalleryCoverBitmapCache'
import { CoverColorService } from '../services/CoverColorService'
import { connectCoverBackground, CoverBackgroundState } from '../state/CoverBackgroundState'
import { connectGalleryCoverRetry, GalleryCoverRetryState } from '../state/GalleryCoverRetryState'
import {
  connectGalleryDetailTransition,
  GalleryDetailTransitionPhase,
  GalleryDetailTransitionState,
} from '../state/GalleryDetailTransitionState'
import {
  EH_THUMBNAIL_CONNECT_TIMEOUT_MS,
  EH_THUMBNAIL_READ_TIMEOUT_MS,
} from '../services/ImagePipelineTypes'
import { EhImageKnifeImage, EH_IMAGE_PRIORITY_LOW } from './EhImageKnifeImage'
import { FeedCommonUpdater } from './GalleryFeedMotionRig'

export const THUMBNAIL_VISUAL_AUTO: number = 0
export const THUMBNAIL_VISUAL_LOADING: number = 1
export const THUMBNAIL_VISUAL_ERROR: number = 2

const COVER_LOADER_SIZE: number = 22
const COVER_ERROR_ICON_SIZE: number = 24
const GRID_COVER_MIN_CONTAIN_SOURCE_RATIO: number = 0.8
const GRID_COVER_MAX_CONTAIN_SOURCE_RATIO: number = 2.2
const THUMBNAIL_MAX_RETRIES: number = 1
const THUMBNAIL_RETRY_DELAY_MS: number = 200
const THUMBNAIL_SETTLE_TIMEOUT_MS: number = 8000

/**
 * Gallery thumbnail. M1 loads the ehgt.org/s.exhentai.org thumb URL directly (public CDN, no auth).
 * A grey backing + a centered spinner (only while loading, via overlay) stand in for an unresolved
 * cover (eros_fe CoverImg: systemGrey5 + CupertinoActivityIndicator) so it's never a transparent hole.
 *
 * In stretch mode the Image sets NO height of its own so an `ItemAlign.Stretch` parent stretches it to
 * the sibling column's height — using height('100%') here would resolve against the list viewport and
 * blow the card up to full-screen, so we must NOT wrap it in a sized container.
 */
class RestImageModifier implements AttributeModifier<CommonAttribute> {
  applyNormalAttribute(_node: CommonAttribute): void {}
}
const REST_IMAGE_MODIFIER: AttributeModifier<CommonAttribute> = new RestImageModifier()

@ComponentV2
export struct EhThumbnail {
  @Param url: string = '';
  @Param thumbWidth: number = 90;
  @Param thumbHeight: number = 127;
  @Param radius: number = ThemeConstants.THUMB_RADIUS;
  @Param fillHeight: boolean = false;
  @Param stretchHeight: boolean = false;
  // When > 0 the cover is full-width with this w/h ratio (the grid card's cell-filling cover), so a
  // grid thumbnail gets the same grey backing + load spinner as the list cover instead of a bare Image.
  // (Named coverRatio, not aspectRatio — the latter collides with the built-in component attribute.)
  @Param coverRatio: number = 0;
  // A permanent feed slot owns its aspect and clip. ImageKnife watches fit
  // and radius as request options, so mode changes must only resize the slot.
  @Param feedBox: FeedBox | undefined = undefined;
  @Param feedSlot: boolean = false;
  @Param feedClipId: string = '';
  @Param feedRigActive: boolean = false;
  @Param feedClipUpdater: FeedCommonUpdater | undefined = undefined;
  @Param feedImageUpdater: FeedCommonUpdater | undefined = undefined;
  @Param feedCachedImageUpdater: FeedCommonUpdater | undefined = undefined;
  @Param feedBgUpdater: FeedCommonUpdater | undefined = undefined;
  @Param feedOverlayUpdater: FeedCommonUpdater | undefined = undefined;
  @Param feedCanvasWidth: number = 0;
  @Param feedCanvasHeight: number = 0;
  @Param feedKeepLetterbox: boolean = false;
  @Param feedBaseImageWidth: number = 0;
  @Param feedBaseImageHeight: number = 0;
  // Force crop inside a coverRatio slot. Waterfall uses this with a clamped source ratio: the card height
  // remains bounded for extreme strip covers, but the image itself crops instead of letterboxing grey.
  @Param forceCoverFit: boolean = false;
  // Fit the WHOLE cover inside its frame instead of center-cropping. When source dimensions are known,
  // the frame is only a transparent layout slot; the visible image is sized to the real cover aspect and
  // clipped to its own rounded boundary. This avoids a permanent grey letterbox container around a loaded
  // cover while preserving the real image/proportion.
  @Param containFit: boolean = false;
  @Param sourceWidth: number = 0;
  @Param sourceHeight: number = 0;
  // Optional transition probe for the actually painted image surface. Callers that animate a cover
  // must measure/snapshot this node rather than the potentially off-aspect transparent layout slot.
  @Param surfaceId: string = '';
  // Opt-in: fill an off-aspect (Contain) cover's letterbox gaps with a background instead of leaving them
  // transparent/grey. Only the browsing-list surfaces (list/grid/waterfall cards) pass true; detail header,
  // preview grids, etc. keep the default false so they are untouched. The fill is the cover-color gradient
  // by default, or a blurred copy of the cover when the user enables blurringOfCoverBackground.
  @Param letterboxBackground: boolean = false;
  // Internal QA probe only. Default AUTO preserves production network/image behavior.
  @Param visualState: number = THUMBNAIL_VISUAL_AUTO;
  // Fired when the cover bitmap has been painted (loaded) — used by the reorder host to hand a
  // target card over only after its own image is displayable at the aligned geometry.
  @Event onCoverReady: () => void = () => {};
  // Koma cardStep (LibraryGridMotion.ets:366-367): the cover BOX only translates; the bitmap
  // inside scales by old/new sizes (set by the reorder controller). Applied on the image node.
  @Param imageLayoutModifier: AttributeModifier<CommonAttribute> = REST_IMAGE_MODIFIER;
  // Gallery cards keep the decoded cover bitmap in the shared cover cache so the same visible work can
  // paint immediately in another layout and a reused card never shows the previous work (Koma model).
  @Param retainCoverBitmap: boolean = false;
  // Image load failed: NOT a success handover; the host releases the old picture so the card's
  // own error state shows instead of holding forever.
  @Event onCoverFailed: () => void = () => {};
  // Cover painted yet? Drives the placeholder spinner. Resets when the row is recycled to a new url.
  @Local loaded: boolean = false;
  @Local failed: boolean = false;
  @Local reloadToken: number = 0;
  @Local cachedCover: image.PixelMap | undefined = undefined;
  private cachedLease: GalleryCoverLease | undefined = undefined;
  // The cover's extracted dominant color (packed 0xAARRGGBB), 0 until resolved. Backs the gradient fill.
  @Local coverBgColor: number = 0;
  // Cover-background preference (gradient vs blur). Read in build()/maybeResolveCoverColor so a live toggle
  // re-flows the fill.
  @Local coverBgState: CoverBackgroundState = connectCoverBackground();
  @Local coverRetryState: GalleryCoverRetryState = connectGalleryCoverRetry();
  @Local galleryDetailTransition: GalleryDetailTransitionState = connectGalleryDetailTransition();

  aboutToAppear(): void {
    this.applyVisualState()
    this.syncCachedCover()
    this.maybeResolveCoverColor()
  }

  // @ReusableV2 children are reused by the card pool without running aboutToAppear or @Monitor('url').
  // Reset the painted-cover state for the new owner here so the previous work's bitmap/colour/spinner
  // state is never carried into this card (Koma CachedCoverImage releases the old lease on owner change).
  aboutToReuse(): void {
    this.loaded = false
    this.failed = false
    this.coverBgColor = 0
    this.syncCachedCover()
    this.maybeResolveCoverColor()
  }

  aboutToDisappear(): void {
    // Component tree is leaving: return the ownership lease without mutating render state.
    const lease: GalleryCoverLease | undefined = this.cachedLease
    this.cachedLease = undefined
    galleryCoverBitmapCache.release(lease)
  }

  aboutToRecycle(): void {
    this.releaseCachedCover()
  }

  // Acquire the new owner's bitmap before the old lease is returned (the cached image is installed on
  // the render state first, so the old work's PixelMap is never bound to this card's new owner).
  private syncCachedCover(): void {
    const previous: GalleryCoverLease | undefined = this.cachedLease
    let nextLease: GalleryCoverLease | undefined = undefined
    if (this.retainCoverBitmap) {
      nextLease = galleryCoverBitmapCache.acquire(EhConstants.cdnThumb(this.url))
    }
    this.cachedLease = nextLease
    this.cachedCover = nextLease !== undefined ? nextLease.pixelMap : undefined
    galleryCoverBitmapCache.release(previous)
  }

  private releaseCachedCover(): void {
    const lease: GalleryCoverLease | undefined = this.cachedLease
    this.cachedLease = undefined
    this.cachedCover = undefined
    galleryCoverBitmapCache.release(lease)
  }

  @Monitor('url')
  onUrlChange() {
    if (this.visualState !== THUMBNAIL_VISUAL_AUTO) {
      this.applyVisualState()
      return
    }
    this.loaded = false
    this.failed = false
    // Recycled row: drop the previous cover's color and resolve the new one (cache hit repaints instantly).
    this.coverBgColor = 0
    this.syncCachedCover()
    this.maybeResolveCoverColor()
  }

  // Re-flow the gap fill when the user flips gradient ↔ blur at runtime: turning blur OFF needs a color.
  @Monitor('coverRatio')
  onCoverRatioChange(): void {
    // A retained feed clip changes on every frame. Only the fit policy or
    // source can change its letterbox eligibility while the slot is active.
    if (!this.feedSlot) this.maybeResolveCoverColor()
  }

  @Monitor('coverBgState.blurringOfCoverBackground', 'containFit', 'forceCoverFit')
  onCoverBgPrefChange() {
    this.maybeResolveCoverColor()
  }

  @Monitor('visualState')
  onVisualStateChange() {
    this.applyVisualState()
  }

  @Monitor('coverRetryState.epoch')
  onCoverRetryRequested(): void {
    if (this.visualState !== THUMBNAIL_VISUAL_AUTO || (this.loaded && !this.failed)) {
      return
    }
    this.loaded = false
    this.failed = false
    this.reloadToken += 1
  }

  private applyVisualState(): void {
    if (this.visualState === THUMBNAIL_VISUAL_LOADING) {
      this.loaded = false
      this.failed = false
    } else if (this.visualState === THUMBNAIL_VISUAL_ERROR) {
      this.loaded = true
      this.failed = true
    }
  }

  // Centered spinner, only while the cover is loading; collapses to nothing once it paints.
  @Builder
  loaderOverlay() {
    if (!this.loaded && !this.failed && this.cachedCover === undefined) {
      LoadingProgress()
        .width(COVER_LOADER_SIZE)
        .height(COVER_LOADER_SIZE)
        .color($r('sys.color.font_tertiary'))
    }
  }

  // Error fallback: keep the distinct cover placeholder visible, but show an explicit image marker so a
  // failed remote cover does not look like an intentionally blank loaded card.
  @Builder
  errorOverlay() {
    if (this.failed) {
      SymbolGlyph($r('sys.symbol.picture'))
        .fontSize(COVER_ERROR_ICON_SIZE)
        .fontColor([ThemeConstants.TEXT_TERTIARY])
    }
  }

  @Builder
  coverOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      this.loaderOverlay()
      this.errorOverlay()
    }
  }

  private hasSourceSize(): boolean {
    return this.sourceWidth > 0 && this.sourceHeight > 0
  }

  private fittedByHeight(): boolean {
    if (!this.hasSourceSize()) {
      return false
    }
    return this.sourceHeight / this.sourceWidth > this.thumbHeight / this.thumbWidth
  }

  private fittedWidth(): number {
    if (!this.hasSourceSize()) {
      return this.thumbWidth
    }
    if (this.fittedByHeight()) {
      return (this.thumbHeight * this.sourceWidth) / this.sourceHeight
    }
    return this.thumbWidth
  }

  private fittedHeight(): number {
    if (!this.hasSourceSize()) {
      return this.thumbHeight
    }
    if (this.fittedByHeight()) {
      return this.thumbHeight
    }
    return (this.thumbWidth * this.sourceHeight) / this.sourceWidth
  }

  private coverObjectFit(): ImageFit {
    if (this.feedBox) {
      return feedBoxIsContain(this.feedBox) ? ImageFit.Contain : ImageFit.Cover
    }
    if (this.forceCoverFit) {
      return ImageFit.Cover
    }
    if (this.containFit) {
      return ImageFit.Contain
    }
    if (!this.hasSourceSize() || this.coverRatio <= 0) {
      return ImageFit.Cover
    }
    const sourceRatio: number = this.sourceHeight / this.sourceWidth
    if (sourceRatio <= GRID_COVER_MIN_CONTAIN_SOURCE_RATIO) {
      return ImageFit.Contain
    }
    if (sourceRatio >= GRID_COVER_MAX_CONTAIN_SOURCE_RATIO) {
      return ImageFit.Contain
    }
    return ImageFit.Cover
  }

  // Cover already fills the clipped surface. When both interpolated image
  // edges exceed that surface, apply only the remaining uniform zoom.
  private feedZoom(): number {
    if (!this.feedBox) return 1
    return Math.max(1, Math.min(this.feedBox.imageWidth / this.feedBox.coverWidth,
      this.feedBox.imageHeight / this.feedBox.coverHeight))
  }

  private coverRatioSurfaceWidth(): Length {
    if (this.feedBox) return Math.min(this.feedBox.imageWidth, this.feedBox.coverWidth)
    if (this.coverRatio <= 0 || this.coverObjectFit() !== ImageFit.Contain || !this.hasSourceSize()) {
      return '100%'
    }
    const sourceRatio: number = this.sourceWidth / this.sourceHeight
    if (sourceRatio >= this.coverRatio) {
      return '100%'
    }
    return `${Math.max(0, Math.min(100, sourceRatio / this.coverRatio * 100))}%`
  }

  private coverRatioSurfaceHeight(): Length {
    if (this.feedBox) return Math.min(this.feedBox.imageHeight, this.feedBox.coverHeight)
    if (this.coverRatio <= 0 || this.coverObjectFit() !== ImageFit.Contain || !this.hasSourceSize()) {
      return '100%'
    }
    const sourceRatio: number = this.sourceWidth / this.sourceHeight
    if (sourceRatio <= this.coverRatio) {
      return '100%'
    }
    return `${Math.max(0, Math.min(100, this.coverRatio / sourceRatio * 100))}%`
  }

  private coverRatioSurfaceObjectFit(): ImageFit {
    if (this.feedSlot) return ImageFit.Cover
    const objectFit: ImageFit = this.coverObjectFit()
    if (this.coverRatio > 0 && objectFit === ImageFit.Contain && this.hasSourceSize()) {
      return ImageFit.Fill
    }
    return objectFit
  }

  private transitionForegroundOpacity(): number {
    return this.galleryDetailTransition.preserveSourceCoverBackground &&
      (this.galleryDetailTransition.phase === GalleryDetailTransitionPhase.PREPARING ||
        this.galleryDetailTransition.sourceCoverRecaptureHidden) &&
      this.galleryDetailTransition.sourceCoverComponentId === this.surfaceId
      ? 0
      : 1
  }

  private backgroundSurfaceId(): string {
    return this.surfaceId.length > 0 ? `${this.surfaceId}-background` : ''
  }

  // True when this cover renders letterboxed (Contain) AND a gradient color is what fills the gaps — i.e.
  // the gap-fill is enabled, blur is off, and the active branch is a Contain one. Gates color extraction so
  // we never fetch+decode for covers that fill (Cover) or use the blurred-image fill.
  private needsCoverColorBg(): boolean {
    if ((!this.letterboxBackground && !this.feedKeepLetterbox) || this.coverBgState.blurringOfCoverBackground) {
      return false
    }
    if (this.feedSlot && this.feedKeepLetterbox) {
      return true
    }
    if (this.containFit && this.hasSourceSize() && !this.fillHeight && !this.stretchHeight) {
      return true
    }
    return this.coverRatio > 0 && this.coverObjectFit() === ImageFit.Contain
  }

  // Kick off (or reuse) the dominant-color extraction for the current cover. A cached color paints at once;
  // otherwise the async result is applied only if the row has not been recycled to a different url meanwhile.
  private maybeResolveCoverColor(): void {
    if (!this.needsCoverColorBg()) {
      return
    }
    const url: string = EhConstants.cdnThumb(this.url)
    const hit: number = CoverColorService.getInstance().cached(url)
    if (hit !== 0) {
      this.coverBgColor = hit
      return
    }
    CoverColorService.getInstance()
      .resolve(url)
      .then((color: number) => {
        if (EhConstants.cdnThumb(this.url) === url) {
          this.coverBgColor = color
        }
      })
  }

  // The fully-transparent twin of the extracted color for the gradient's bottom stop. Uses the '#AARRGGBB'
  // string form: a bare number like 0x00RRGGBB would be read as opaque RGB, not transparent.
  private fadeColor(): string {
    const rgb: number = this.coverBgColor & 0x00ffffff
    return '#00' + rgb.toString(16).padStart(6, '0')
  }

  // Bottom layer behind an off-aspect cover: a blurred Cover copy of the same image when the user enables
  // blurringOfCoverBackground, else a vertical gradient from the cover's dominant color fading to transparent
  // (so it blends into the card). Renders nothing until the image loads (blur) or the color resolves.
  @Builder
  coverBackgroundLayer() {
    if (this.coverBgState.blurringOfCoverBackground) {
      Stack({ alignContent: Alignment.Center }) {
        EhImageKnifeImage({
          src: EhConstants.cdnThumb(this.url),
          widthValue: '100%',
          heightValue: '100%',
          objectFit: ImageFit.Cover,
          radius: this.feedSlot ? 0 : this.radius,
          priority: EH_IMAGE_PRIORITY_LOW,
          connectTimeoutMs: EH_THUMBNAIL_CONNECT_TIMEOUT_MS,
          readTimeoutMs: EH_THUMBNAIL_READ_TIMEOUT_MS,
          reloadToken: this.reloadToken,
          retainBitmap: this.retainCoverBitmap,
        })
          .id(this.backgroundSurfaceId())
          .blur(ThemeConstants.COVER_BG_BLUR_RADIUS)
          .renderGroup(true)
      }
      .width('100%')
      .height('100%')
      .translate({ x: this.feedSlot && this.feedBgUpdater ? this.feedBgUpdater.renderX() : 0,
        y: this.feedSlot && this.feedBgUpdater ? this.feedBgUpdater.renderY() : 0 })
      .scale({
        x: this.feedSlot && this.feedBgUpdater ? this.feedBgUpdater.renderScaleX() : 1,
        y: this.feedSlot && this.feedBgUpdater ? this.feedBgUpdater.renderScaleY() : 1,
        centerX: this.feedSlot && this.feedBgUpdater ? this.feedBgUpdater.renderScaleCenterX() : '50%',
        centerY: this.feedSlot && this.feedBgUpdater ? this.feedBgUpdater.renderScaleCenterY() : '50%',
      })
      .opacity(this.feedSlot && this.feedBgUpdater ? this.feedBgUpdater.renderAlpha() : 1)
      .attributeModifier(this.feedSlot ? this.feedBgUpdater : undefined)
    } else if (this.coverBgColor !== 0) {
      Column()
        .id(this.backgroundSurfaceId())
        .width('100%')
        .height('100%')
        .borderRadius(this.feedSlot ? 0 : this.radius)
        .clip(!this.feedSlot)
        .translate({ x: this.feedSlot && this.feedBgUpdater ? this.feedBgUpdater.renderX() : 0,
          y: this.feedSlot && this.feedBgUpdater ? this.feedBgUpdater.renderY() : 0 })
        .scale({
          x: this.feedSlot && this.feedBgUpdater ? this.feedBgUpdater.renderScaleX() : 1,
          y: this.feedSlot && this.feedBgUpdater ? this.feedBgUpdater.renderScaleY() : 1,
          centerX: this.feedSlot && this.feedBgUpdater ? this.feedBgUpdater.renderScaleCenterX() : '50%',
          centerY: this.feedSlot && this.feedBgUpdater ? this.feedBgUpdater.renderScaleCenterY() : '50%',
        })
        .opacity(this.feedSlot && this.feedBgUpdater ? this.feedBgUpdater.renderAlpha() : 1)
        .linearGradient({
          direction: GradientDirection.Bottom,
          colors: [
            [this.coverBgColor, 0.0],
            [this.fadeColor(), 1.0],
          ],
        })
        .attributeModifier(this.feedSlot ? this.feedBgUpdater : undefined)
    }
  }

  @Builder
  private CachedFeedImage() {
    Image(this.cachedCover)
      .objectFit(ImageFit.Cover)
      .borderRadius(0)
      .width(this.feedCachedImageUpdater ?
        this.feedCachedImageUpdater.renderWidth(this.feedBaseImageWidth > 0 ?
          this.feedBaseImageWidth : (this.feedBox ? this.feedBox.imageWidth : this.thumbWidth)) : '100%')
      .height(this.feedCachedImageUpdater ?
        this.feedCachedImageUpdater.renderHeight(this.feedBaseImageHeight > 0 ?
          this.feedBaseImageHeight : (this.feedBox ? this.feedBox.imageHeight : this.thumbHeight)) : '100%')
      .translate({ x: this.feedCachedImageUpdater ? this.feedCachedImageUpdater.renderX() : 0,
        y: this.feedCachedImageUpdater ? this.feedCachedImageUpdater.renderY() : 0 })
      .scale({
        x: this.feedCachedImageUpdater ? this.feedCachedImageUpdater.renderScaleX() : 1,
        y: this.feedCachedImageUpdater ? this.feedCachedImageUpdater.renderScaleY() : 1,
        centerX: this.feedCachedImageUpdater ? this.feedCachedImageUpdater.renderScaleCenterX() : '50%',
        centerY: this.feedCachedImageUpdater ? this.feedCachedImageUpdater.renderScaleCenterY() : '50%',
      })
      .opacity(this.transitionForegroundOpacity())
      .attributeModifier(this.feedCachedImageUpdater)
  }

  @Builder
  private FeedSlotImage() {
    Stack({ alignContent: Alignment.Center }) {
      EhImageKnifeImage({
        src: EhConstants.cdnThumb(this.url),
        widthValue: '100%',
        heightValue: '100%',
        objectFit: this.coverRatioSurfaceObjectFit(),
        radius: 0,
        contentTransition: ContentTransitionType.OPACITY,
        maxRetries: THUMBNAIL_MAX_RETRIES,
        retryDelayMs: THUMBNAIL_RETRY_DELAY_MS,
        settleTimeoutMs: THUMBNAIL_SETTLE_TIMEOUT_MS,
        connectTimeoutMs: EH_THUMBNAIL_CONNECT_TIMEOUT_MS,
        readTimeoutMs: EH_THUMBNAIL_READ_TIMEOUT_MS,
        reloadToken: this.reloadToken,
        retainBitmap: this.retainCoverBitmap,
        onComplete: () => {
          this.loaded = true
          this.onCoverReady()
          this.failed = false
        },
        onError: () => {
          this.loaded = true
          this.onCoverFailed()
          this.failed = true
        },
      })
        .id(this.surfaceId)
    }
    .width(this.feedImageUpdater ?
      this.feedImageUpdater.renderWidth(this.feedBaseImageWidth > 0 ?
        this.feedBaseImageWidth : (this.feedBox ? this.feedBox.imageWidth : this.thumbWidth)) : '100%')
    .height(this.feedImageUpdater ?
      this.feedImageUpdater.renderHeight(this.feedBaseImageHeight > 0 ?
        this.feedBaseImageHeight : (this.feedBox ? this.feedBox.imageHeight : this.thumbHeight)) : '100%')
    .translate({ x: this.feedImageUpdater ? this.feedImageUpdater.renderX() : 0,
      y: this.feedImageUpdater ? this.feedImageUpdater.renderY() : 0 })
    .scale({
      x: this.feedImageUpdater ? this.feedImageUpdater.renderScaleX() : 1,
      y: this.feedImageUpdater ? this.feedImageUpdater.renderScaleY() : 1,
      centerX: this.feedImageUpdater ? this.feedImageUpdater.renderScaleCenterX() : '50%',
      centerY: this.feedImageUpdater ? this.feedImageUpdater.renderScaleCenterY() : '50%',
    })
    .opacity(this.transitionForegroundOpacity() * (this.loaded ? 1 : 0))
    .attributeModifier(this.feedImageUpdater)
  }

  @Builder
  cachedCoverRatioLayer() {
    if (this.cachedCover !== undefined && (!this.feedSlot || !this.loaded || this.failed)) {
      if (this.feedSlot) {
        this.CachedFeedImage()
      } else {
        Image(this.cachedCover)
          .width(this.coverRatioSurfaceWidth())
          .height(this.coverRatioSurfaceHeight())
          .objectFit(this.coverRatioSurfaceObjectFit())
          .scale({ x: this.feedZoom(), y: this.feedZoom() })
          .borderRadius(this.radius)
          .opacity(this.transitionForegroundOpacity())
      }
    }
  }

  @Builder
  cachedContainLayer() {
    if (this.cachedCover !== undefined) {
      Image(this.cachedCover)
        .width(this.fittedWidth())
        .height(this.fittedHeight())
        .objectFit(ImageFit.Fill)
        .borderRadius(this.radius)
        .opacity(this.transitionForegroundOpacity())
    }
  }

  @Builder
  cachedBoxLayer() {
    if (this.cachedCover !== undefined) {
      Image(this.cachedCover)
        .width(this.thumbWidth)
        .height(this.fillHeight ? '100%' : this.thumbHeight)
        .objectFit(this.containFit ? ImageFit.Contain : ImageFit.Cover)
        .borderRadius(this.radius)
        .opacity(this.transitionForegroundOpacity())
    }
  }

  build() {
    if (this.visualState !== THUMBNAIL_VISUAL_AUTO) {
      Stack({ alignContent: Alignment.Center }) {
        this.coverOverlay()
      }
      .width(this.thumbWidth)
      .height(this.thumbHeight)
      .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
      .borderRadius(this.radius)
      .clip(true)
    } else if (this.coverRatio > 0) {
      Stack({ alignContent: Alignment.Center }) {
        if ((this.feedSlot && this.feedKeepLetterbox) ||
          (this.letterboxBackground && this.coverObjectFit() === ImageFit.Contain)) {
          this.coverBackgroundLayer()
        }
        this.cachedCoverRatioLayer()
        if (this.feedSlot) {
          this.FeedSlotImage()
        } else {
          Stack({ alignContent: Alignment.Center }) {
            EhImageKnifeImage({
              src: EhConstants.cdnThumb(this.url),
              widthValue: this.coverRatioSurfaceWidth(),
              heightValue: this.coverRatioSurfaceHeight(),
              objectFit: this.coverRatioSurfaceObjectFit(),
              radius: this.radius,
              contentTransition: ContentTransitionType.OPACITY,
              maxRetries: THUMBNAIL_MAX_RETRIES,
              retryDelayMs: THUMBNAIL_RETRY_DELAY_MS,
              settleTimeoutMs: THUMBNAIL_SETTLE_TIMEOUT_MS,
              connectTimeoutMs: EH_THUMBNAIL_CONNECT_TIMEOUT_MS,
              readTimeoutMs: EH_THUMBNAIL_READ_TIMEOUT_MS,
              reloadToken: this.reloadToken,
              retainBitmap: this.retainCoverBitmap,
              onComplete: () => {
                this.loaded = true
                this.onCoverReady()
                this.failed = false
              },
              onError: () => {
                this.loaded = true
                this.onCoverFailed()
                this.failed = true
              },
            })
              .id(this.surfaceId)
          }
            .scale({ x: this.feedZoom(), y: this.feedZoom() })
            .opacity(this.transitionForegroundOpacity() * (this.loaded ? 1 : 0))
        }
        Stack({ alignContent: Alignment.Center }) {
          this.coverOverlay()
        }
          .width('100%')
          .height('100%')
          .translate({ x: this.feedSlot && this.feedOverlayUpdater ? this.feedOverlayUpdater.renderX() : 0,
            y: this.feedSlot && this.feedOverlayUpdater ? this.feedOverlayUpdater.renderY() : 0 })
          .attributeModifier(this.feedSlot ? this.feedOverlayUpdater : undefined)
          .hitTestBehavior(HitTestMode.None)
      }
      // Both feed dimensions come from the same real cover slot. Never
      // compose the native lane position or an old inverse pose with it.
      .constraintSize(this.feedSlot ?
        { minWidth: Math.max(1, this.feedCanvasWidth), maxWidth: Math.max(1, this.feedCanvasWidth),
          minHeight: Math.max(1, this.feedCanvasHeight), maxHeight: Math.max(1, this.feedCanvasHeight) } :
        { minWidth: '100%', maxWidth: '100%' })
      .id(this.feedClipId)
      .aspectRatio(this.feedSlot ? undefined : this.coverRatio)
      .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
      .borderRadius(this.feedSlot ? 0 : this.radius)
      .clip(this.feedSlot ? false : true)
      // Feed slots keep their permanent clipShape updater attached across rest and flight so
      // ArkUI never toggles between clipShape(undefined) and declarative borderRadius.
      .attributeModifier(this.feedSlot ? undefined : this.imageLayoutModifier)
    } else if (this.containFit && this.hasSourceSize() && !this.fillHeight && !this.stretchHeight) {
      // Transparent layout slot. Only the REAL image surface is visible; its size follows the EH cover
      // dimensions, and the radius clips that visible image instead of a permanent grey frame. When the
      // caller opts in, the otherwise-transparent gaps are filled by the cover-color gradient (or blur).
      Stack({ alignContent: Alignment.Center }) {
        if (this.letterboxBackground) {
          this.coverBackgroundLayer()
        }
        this.cachedContainLayer()
        EhImageKnifeImage({
          src: EhConstants.cdnThumb(this.url),
          widthValue: this.fittedWidth(),
          heightValue: this.fittedHeight(),
          objectFit: ImageFit.Fill,
          radius: this.radius,
          contentTransition: ContentTransitionType.OPACITY,
          maxRetries: THUMBNAIL_MAX_RETRIES,
          retryDelayMs: THUMBNAIL_RETRY_DELAY_MS,
          settleTimeoutMs: THUMBNAIL_SETTLE_TIMEOUT_MS,
          connectTimeoutMs: EH_THUMBNAIL_CONNECT_TIMEOUT_MS,
          readTimeoutMs: EH_THUMBNAIL_READ_TIMEOUT_MS,
          reloadToken: this.reloadToken,
          retainBitmap: this.retainCoverBitmap,
          onComplete: () => {
            this.loaded = true
            this.onCoverReady()
            this.failed = false
          },
          onError: () => {
            this.loaded = true
            this.onCoverFailed()
            this.failed = true
          },
        })
          .opacity(this.transitionForegroundOpacity() * (this.loaded ? 1 : 0))
          .id(this.surfaceId)
        this.coverOverlay()
      }
      .width(this.thumbWidth)
      .height(this.thumbHeight)
      .attributeModifier(this.imageLayoutModifier)
    } else if (this.stretchHeight) {
      EhImageKnifeImage({
        src: EhConstants.cdnThumb(this.url),
        widthValue: this.thumbWidth,
        heightValue: '100%',
        objectFit: this.containFit ? ImageFit.Contain : ImageFit.Cover,
        radius: this.radius,
        contentTransition: ContentTransitionType.OPACITY,
        maxRetries: THUMBNAIL_MAX_RETRIES,
        retryDelayMs: THUMBNAIL_RETRY_DELAY_MS,
        settleTimeoutMs: THUMBNAIL_SETTLE_TIMEOUT_MS,
        connectTimeoutMs: EH_THUMBNAIL_CONNECT_TIMEOUT_MS,
        readTimeoutMs: EH_THUMBNAIL_READ_TIMEOUT_MS,
        reloadToken: this.reloadToken,
        retainBitmap: this.retainCoverBitmap,
        onComplete: () => {
          this.loaded = true
          this.onCoverReady()
          this.failed = false
        },
        onError: () => {
          this.loaded = true
          this.onCoverFailed()
          this.failed = true
        },
      })
        .opacity(this.transitionForegroundOpacity() * (this.loaded ? 1 : 0))
        .id(this.surfaceId)
          .attributeModifier(this.imageLayoutModifier)
        .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
        .overlay(this.coverOverlay(), { align: Alignment.Center })
    } else {
      Stack({ alignContent: Alignment.Center }) {
        this.cachedBoxLayer()
        EhImageKnifeImage({
          src: EhConstants.cdnThumb(this.url),
          widthValue: this.thumbWidth,
          heightValue: this.fillHeight ? '100%' : this.thumbHeight,
          objectFit: this.containFit ? ImageFit.Contain : ImageFit.Cover,
          radius: this.radius,
          contentTransition: ContentTransitionType.OPACITY,
          maxRetries: THUMBNAIL_MAX_RETRIES,
          retryDelayMs: THUMBNAIL_RETRY_DELAY_MS,
          settleTimeoutMs: THUMBNAIL_SETTLE_TIMEOUT_MS,
          connectTimeoutMs: EH_THUMBNAIL_CONNECT_TIMEOUT_MS,
          readTimeoutMs: EH_THUMBNAIL_READ_TIMEOUT_MS,
          reloadToken: this.reloadToken,
          retainBitmap: this.retainCoverBitmap,
          onComplete: () => {
            this.loaded = true
            this.onCoverReady()
            this.failed = false
          },
          onError: () => {
            this.loaded = true
            this.onCoverFailed()
            this.failed = true
          },
        })
          .opacity(this.transitionForegroundOpacity() * (this.loaded ? 1 : 0))
          .id(this.surfaceId)
        this.coverOverlay()
      }
      .width(this.thumbWidth)
      .height(this.fillHeight ? '100%' : this.thumbHeight)
      .attributeModifier(this.imageLayoutModifier)
    }
  }
}
