import { common } from '@kit.AbilityKit'
import { ContentTransitionType } from '@ohos/imageknifepro'
import { ThemeConstants } from '../theme/ThemeConstants'
import { EhConstants } from '../constants/EhConstants'
import { EhImageKnifeImage, EH_IMAGE_PRIORITY_LOW } from './EhImageKnifeImage'
import { EhImageContentSource, EhThumbnailSnapshotSource } from './EhThumbnailSnapshotSource'
import {
  EH_THUMBNAIL_CONNECT_TIMEOUT_MS,
  EH_THUMBNAIL_READ_TIMEOUT_MS,
} from '../services/ImagePipelineTypes'
import { ImageBlockDecision } from '../model/ImageBlockRule'
import { ImageBlockRuntimeService } from '../services/ImageBlockRuntimeService'
import {
  ImageBlockRuntimeState,
  connectImageBlockRuntime,
} from '../state/ImageBlockRuntimeState'
import {
  GalleryDetailTransitionPhase,
  GalleryDetailTransitionState,
  connectGalleryDetailTransition,
} from '../state/GalleryDetailTransitionState'

/**
 * Renders ONE EH preview thumbnail. EH serves a whole preview page's thumbnails as a single sprite
 * sheet; each preview is the sub-rect (offsetX, 0, thumbW, thumbH). We use a container whose CSS-like
 * background (image + size + position) shows exactly that sub-rect, scaled by a single factor — the
 * eros_fe sourceRect crop done natively. Without sprite metadata it falls back to the whole image.
 *
 * The box is sized to the thumb's TRUE aspect so there is never blank padding around it:
 *  - width mode (default): factor = displayWidth / thumbWidth; box = displayWidth × (thumbHeight·factor)
 *  - fitHeight mode:       factor = displayHeight / thumbHeight; box = (thumbWidth·factor) × displayHeight
 * eros_fe's ThumbHorizontalList uses the fitHeight model (a fixed row height, width follows each thumb's
 * aspect) so portrait/landscape previews sit side by side with no white border.
 */
const IMAGE_BLOCK_COMPUTE_DELAY_MS: number = 120
const SPRITE_THUMB_ERROR_ICON_SIZE: number = 22
const SPRITE_THUMB_MAX_RETRIES: number = 1
const SPRITE_THUMB_RETRY_DELAY_MS: number = 200
const SPRITE_THUMB_SETTLE_TIMEOUT_MS: number = 8000

@ComponentV2
export struct EhSpriteThumbnail {
  @Param url: string = '';
  @Param thumbWidth: number = 0;
  @Param thumbHeight: number = 0;
  @Param offsetX: number = 0;
  @Param imageKey: string = '';
  @Param spriteWidth: number = 0;
  @Param spriteHeight: number = 0;
  /** Passed through from the parser; transport sprite cropping alone is insufficient. */
  @Param previewGeometryWholePage: boolean = false;
  @Param displayWidth: number = 78;
  @Param displayHeight: number = 0;
  @Param enableImageBlock: boolean = false;
  @Param forceImageBlocked: boolean = false;
  @Param imageBlockRevision: number = 0;
  // A page refresh increments this token so failed/recycled tiles rebuild their ImageKnife request even
  // when the sprite URL and stable LazyForEach key are unchanged.
  @Param reloadToken: number = 0;
  @Event onImageBlockStateChange: (blocked: boolean) => void = () => {};
  @Event onImageBlockDecisionChange: (decision: ImageBlockDecision) => void = () => {};
  @Event onSnapshotSourceChange: (source: EhThumbnailSnapshotSource | null) => void = () => {};
  // When true the thumb is sized by displayHeight (row-height layout) and its width follows the true
  // aspect; otherwise it is sized by displayWidth and its height follows the true aspect. Either way the
  // box matches the thumb exactly — no fixed-height overhang that would show a blank strip.
  @Param fitHeight: boolean = false;
  @Param radius: number = ThemeConstants.THUMB_RADIUS;
  // GalleryPreviewGrid owns its own initial-row/batched mounting policy. Those mounted tiles may load
  // during the detail push; other sprite-thumbnail callers retain the global transition hold.
  @Param loadDuringDetailPush: boolean = false;
  // The sprite sheet's REAL decoded pixel size (from Image.onComplete); 0 until the sheet loads. The sheet
  // is scaled UNIFORMLY by `factor` relative to THESE real pixels — never Fill-stretched to the parsed
  // max-extent — so the cropped thumb is never axis-distorted when the sheet canvas has padding beyond the
  // last cell (the parsed spriteWidth/spriteHeight can under-measure the true canvas).
  @Local sheetRealW: number = 0;
  @Local sheetRealH: number = 0;
  @Local loaded: boolean = false;
  @Local failed: boolean = false;
  // Page refresh may offer a retry token, but only a tile that has actually failed consumes it.
  // Successful or in-flight images retain their current pixels and request state across outer refreshes.
  @Local activeReloadToken: number = 0;
  @Local imageBlocked: boolean = false;
  @Local imageBlockRuntime: ImageBlockRuntimeState = connectImageBlockRuntime();
  @Local galleryDetailTransition: GalleryDetailTransitionState = connectGalleryDetailTransition();
  private blockSeq: number = 0;
  private lastBlockKey: string = '';
  private computeTimerId: number = 0;
  private snapshotMounted: boolean = false;
  private snapshotEpoch: number = 0;
  private snapshotContent: EhImageContentSource | null = null;

  @Monitor('url', 'imageKey', 'thumbWidth', 'thumbHeight', 'offsetX', 'spriteWidth', 'spriteHeight',
    'activeReloadToken', 'fitHeight', 'displayWidth', 'displayHeight', 'radius', 'previewGeometryWholePage',
    'loaded', 'failed', 'imageBlocked', 'forceImageBlocked')
  onSnapshotInputChanged(): void {
    this.snapshotEpoch++
    this.publishSnapshotSource()
  }

  private snapshotIdentity(): string {
    return JSON.stringify([this.url, this.imageKey, `${this.thumbWidth}`, `${this.thumbHeight}`,
      `${this.offsetX}`, `${this.spriteWidth}`, `${this.spriteHeight}`, `${this.activeReloadToken}`,
      `${this.fitHeight}`, `${this.displayWidth}`, `${this.displayHeight}`, `${this.radius}`,
      `${this.previewGeometryWholePage}`])
  }

  private snapshotEligible(content: EhImageContentSource): boolean {
    if (!this.snapshotMounted || !content.isCurrent() || content.url !== EhConstants.cdnThumb(this.url) ||
      content.reloadToken !== this.activeReloadToken || !this.loaded || this.failed ||
      this.forceImageBlocked || this.imageBlocked || this.url.length === 0) return false
    const dimensions: number[] = [this.thumbWidth, this.thumbHeight, this.offsetX, this.spriteWidth, this.spriteHeight]
    if (dimensions.some((value: number): boolean => !Number.isFinite(value) || value < 0)) return false
    if (this.spriteWidth > 0 && this.thumbWidth > 0 && this.thumbHeight > 0) {
      return this.sheetRealW === content.width && this.sheetRealH === content.height &&
        this.offsetX + this.thumbWidth <= content.width && this.thumbHeight <= content.height
    }
    // The legacy whole-image Cover branch still describes only its displayed pixels, not original coverage.
    return true
  }

  private onThumbContentReady(content: EhImageContentSource): void {
    if (!this.snapshotMounted || !content.isCurrent() || content.url !== EhConstants.cdnThumb(this.url) ||
      content.reloadToken !== this.activeReloadToken) return
    this.snapshotContent = content
    this.snapshotEpoch++
    this.publishSnapshotSource()
  }

  private publishSnapshotSource(): void {
    const content: EhImageContentSource | null = this.snapshotContent
    if (content === null || !this.snapshotEligible(content)) {
      this.onSnapshotSourceChange(null)
      return
    }
    const epoch: number = this.snapshotEpoch
    const identity: string = this.snapshotIdentity()
    this.onSnapshotSourceChange(new EhThumbnailSnapshotSource(this.url, this.imageKey,
      this.thumbWidth, this.thumbHeight, this.offsetX, this.spriteWidth, this.spriteHeight,
      this.previewGeometryWholePage,
      (): boolean => epoch === this.snapshotEpoch && identity === this.snapshotIdentity() &&
        content === this.snapshotContent && this.snapshotEligible(content)))
  }

  @Monitor('url')
  onUrlChange() {
    this.clearComputeTimer()
    this.sheetRealW = 0
    this.sheetRealH = 0
    this.loaded = false
    this.failed = false
    this.activeReloadToken = 0
    this.imageBlocked = false
    this.checkImageBlock()
  }

  @Monitor('enableImageBlock')
  onImageBlockToggle() {
    this.imageBlocked = false
    this.checkImageBlock()
  }

  @Monitor('imageBlockRevision')
  onImageBlockRevisionChange() {
    this.checkImageBlock()
  }

  @Monitor('reloadToken')
  onReloadRequested(): void {
    if (!this.loaded || !this.failed) {
      return
    }
    this.sheetRealW = 0
    this.sheetRealH = 0
    this.loaded = false
    this.failed = false
    this.activeReloadToken = this.reloadToken
  }

  @Monitor('imageBlockRuntime.signal')
  onImageBlockRuntimeChange() {
    this.checkImageBlock()
  }

  aboutToAppear(): void {
    this.snapshotMounted = true
    this.snapshotEpoch++
    this.publishSnapshotSource()
    this.checkImageBlock()
    // A bounded automatic hash queue can discard stale waiting work during a rapid scroll. Cached sprite
    // images may not emit onComplete again when this recycled tile becomes visible, so re-queue one
    // best-effort compute pass here instead of leaving the tile permanently cache-only.
    if (this.loaded && !this.failed) {
      this.scheduleImageBlockCompute()
    }
  }

  aboutToDisappear(): void {
    this.snapshotMounted = false
    this.snapshotEpoch++
    this.snapshotContent = null
    this.onSnapshotSourceChange(null)
    this.clearComputeTimer()
    this.blockSeq++
  }

  // Sprite scale factor: thumb's source dimension → its display dimension.
  private factor(): number {
    if (this.fitHeight) {
      return this.thumbHeight > 0 ? this.displayHeight / this.thumbHeight : 1
    }
    return this.thumbWidth > 0 ? this.displayWidth / this.thumbWidth : 1
  }

  private boxWidth(): number {
    if (this.fitHeight && (this.thumbWidth <= 0 || this.thumbHeight <= 0)) {
      return this.displayHeight * this.wholeImageAspect()
    }
    return this.fitHeight ? this.thumbWidth * this.factor() : this.displayWidth
  }

  private boxHeight(): number {
    if (!this.fitHeight && (this.thumbWidth <= 0 || this.thumbHeight <= 0)) {
      return this.displayWidth / this.wholeImageAspect()
    }
    return this.fitHeight ? this.displayHeight : this.thumbHeight * this.factor()
  }

  // The whole sheet rendered at a UNIFORM scale = (real decoded pixels) × factor. Same `factor` on BOTH
  // axes ⇒ the cropped source rect keeps its true proportion (no axis distortion). Before the sheet loads,
  // fall back to the parsed extent (spriteWidth/spriteHeight) — identical when the canvas is tightly packed,
  // and corrected to the true uniform scale the instant onComplete reports the real pixel size.
  private sheetRenderWidth(): number {
    return (this.sheetRealW > 0 ? this.sheetRealW : this.spriteWidth) * this.factor()
  }

  private sheetRenderHeight(): number {
    return (this.sheetRealH > 0 ? this.sheetRealH : this.spriteHeight) * this.factor()
  }

  private wholeImageAspect(): number {
    return this.thumbWidth > 0 && this.thumbHeight > 0 ? this.thumbWidth / this.thumbHeight : 0.7
  }

  private imageBlockKey(): string {
    return `${this.imageKey}:${this.url}:${this.thumbWidth}:${this.thumbHeight}:${this.offsetX}:${this.spriteWidth}:${this.spriteHeight}:${this.imageBlockRevision}:${this.imageBlockRuntime.signal}`
  }

  private checkImageBlock(computeWhenMissing: boolean = false): void {
    if (!this.enableImageBlock || this.url.length === 0) {
      this.lastBlockKey = ''
      this.imageBlocked = false
      this.onImageBlockStateChange(false)
      this.onImageBlockDecisionChange(new ImageBlockDecision())
      return
    }
    const key: string = `${this.imageBlockKey()}:${computeWhenMissing ? 'compute' : 'cache'}`
    if (key === this.lastBlockKey) {
      return
    }
    this.lastBlockKey = key
    const seq: number = ++this.blockSeq
    ImageBlockRuntimeService.decisionForThumbnail(
      this.getUIContext().getHostContext() as common.UIAbilityContext,
      this.url,
      this.thumbWidth,
      this.thumbHeight,
      this.offsetX,
      this.spriteWidth,
      this.spriteHeight,
      this.imageKey,
      computeWhenMissing,
    )
      .then((decision) => {
        if (seq === this.blockSeq) {
          this.imageBlocked = decision.blocked
          this.onImageBlockStateChange(decision.blocked)
          this.onImageBlockDecisionChange(decision)
        }
      })
      .catch((_error: Error) => {
        if (seq === this.blockSeq) {
          this.imageBlocked = false
          this.onImageBlockStateChange(false)
          this.onImageBlockDecisionChange(new ImageBlockDecision())
        }
      })
  }

  private onThumbImageInfo(width: number, height: number): void {
    if (width <= 0 || height <= 0) {
      return
    }
    if (this.sheetRealW !== width) {
      this.sheetRealW = width
    }
    if (this.sheetRealH !== height) {
      this.sheetRealH = height
    }
  }

  private onThumbComplete(): void {
    this.loaded = true
    this.failed = false
    this.scheduleImageBlockCompute()
  }

  private onThumbError(): void {
    this.loaded = true
    this.failed = true
  }

  private scheduleImageBlockCompute(): void {
    this.clearComputeTimer()
    if (!this.enableImageBlock || this.url.length === 0) {
      return
    }
    this.computeTimerId = setTimeout((): void => {
      this.computeTimerId = 0
      this.checkImageBlock(true)
    }, IMAGE_BLOCK_COMPUTE_DELAY_MS)
  }

  private clearComputeTimer(): void {
    if (this.computeTimerId > 0) {
      clearTimeout(this.computeTimerId)
      this.computeTimerId = 0
    }
  }

  private holdNativeImageForDetailPush(): boolean {
    if (this.loadDuringDetailPush || !this.galleryDetailTransition.eligible) {
      return false
    }
    return this.galleryDetailTransition.phase === GalleryDetailTransitionPhase.PREPARING ||
      this.galleryDetailTransition.phase === GalleryDetailTransitionPhase.OPENING
  }

  @Builder
  private statusOverlay() {
    if (!this.loaded || this.failed) {
      Stack({ alignContent: Alignment.Center }) {
        if (this.failed) {
          SymbolGlyph($r('sys.symbol.picture'))
            .fontSize(SPRITE_THUMB_ERROR_ICON_SIZE)
            .fontColor([$r('sys.color.font_tertiary')])
        } else {
          LoadingProgress()
            .width(ThemeConstants.LOADING_SIZE_SMALL)
            .height(ThemeConstants.LOADING_SIZE_SMALL)
            .color($r('sys.color.font_tertiary'))
        }
      }
      .width(this.boxWidth())
      .height(this.boxHeight())
      .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
      .borderRadius(this.radius)
      .clip(true)
    }
  }

  @Builder
  private blockedThumb() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.spriteWidth > 0 && this.thumbWidth > 0 && this.thumbHeight > 0) {
        Stack({ alignContent: Alignment.TopStart }) {
          Stack({ alignContent: Alignment.TopStart }) {
            EhImageKnifeImage({
              src: EhConstants.cdnThumb(this.url),
              widthValue: '100%',
              heightValue: '100%',
              objectFit: ImageFit.Fill,
              priority: EH_IMAGE_PRIORITY_LOW,
              maxRetries: SPRITE_THUMB_MAX_RETRIES,
              retryDelayMs: SPRITE_THUMB_RETRY_DELAY_MS,
              settleTimeoutMs: SPRITE_THUMB_SETTLE_TIMEOUT_MS,
              connectTimeoutMs: EH_THUMBNAIL_CONNECT_TIMEOUT_MS,
              readTimeoutMs: EH_THUMBNAIL_READ_TIMEOUT_MS,
              reloadToken: this.activeReloadToken,
              onImageInfo: (width: number, height: number) => {
                this.onThumbImageInfo(width, height)
              },
            })
              .blur(18)
              .opacity(0.9)
          }
          .width(this.sheetRenderWidth())
          .height(this.sheetRenderHeight())
          .offset({ x: -(this.offsetX * this.factor()), y: 0 })
        }
        .width(this.boxWidth())
        .height(this.boxHeight())
      } else if (this.fitHeight) {
        EhImageKnifeImage({
          src: EhConstants.cdnThumb(this.url),
          widthValue: '100%',
          heightValue: '100%',
          objectFit: ImageFit.Cover,
          priority: EH_IMAGE_PRIORITY_LOW,
          maxRetries: SPRITE_THUMB_MAX_RETRIES,
          retryDelayMs: SPRITE_THUMB_RETRY_DELAY_MS,
          settleTimeoutMs: SPRITE_THUMB_SETTLE_TIMEOUT_MS,
          connectTimeoutMs: EH_THUMBNAIL_CONNECT_TIMEOUT_MS,
          readTimeoutMs: EH_THUMBNAIL_READ_TIMEOUT_MS,
          reloadToken: this.activeReloadToken,
        })
          .blur(18)
          .opacity(0.9)
      } else {
        EhImageKnifeImage({
          src: EhConstants.cdnThumb(this.url),
          widthValue: '100%',
          heightValue: '100%',
          objectFit: ImageFit.Cover,
          priority: EH_IMAGE_PRIORITY_LOW,
          maxRetries: SPRITE_THUMB_MAX_RETRIES,
          retryDelayMs: SPRITE_THUMB_RETRY_DELAY_MS,
          settleTimeoutMs: SPRITE_THUMB_SETTLE_TIMEOUT_MS,
          connectTimeoutMs: EH_THUMBNAIL_CONNECT_TIMEOUT_MS,
          readTimeoutMs: EH_THUMBNAIL_READ_TIMEOUT_MS,
          reloadToken: this.activeReloadToken,
        })
          .blur(18)
          .opacity(0.9)
      }
      Column()
        .width(this.boxWidth())
        .height(this.boxHeight())
        .backgroundColor('#33000000')
      SymbolGlyph($r('sys.symbol.eye_slash'))
        .fontSize(ThemeConstants.SYMBOL_SIZE_PROMINENT)
        .fontColor([Color.White])
    }
    .width(this.boxWidth())
    .height(this.boxHeight())
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    .borderRadius(this.radius)
    .clip(true)
  }

  build() {
    // Building every native sprite node in the first GalleryDetail layout made the navigation frame do
    // tens of milliseconds of extra list-item measurement. The transition state is the semantic
    // boundary: keep the image component's own loading surface during PREPARING/OPENING, then mount the
    // real node as soon as Navigation reports OPEN. No page-owned flag or guessed millisecond delay.
    if (this.forceImageBlocked || this.imageBlocked) {
      this.blockedThumb()
    } else if (this.holdNativeImageForDetailPush() && !this.loaded) {
      this.statusOverlay()
    } else if (this.spriteWidth > 0 && this.thumbWidth > 0 && this.thumbHeight > 0) {
      // Crop ONE thumb out of EH's sprite sheet. The sheet is an Image CHILD (not a backgroundImage)
      // inside a fixed box that clips to `radius`. This is deliberate: on HarmonyOS a backgroundImage is
      // NOT clipped by borderRadius + clip(true) (device-verified — the thumb rendered square), but Image
      // CONTENT is. The sheet is scaled UNIFORMLY by `factor` from its REAL decoded pixels (not Fill-fitted
      // to the parsed max-extent, which would compress an axis when the canvas has padding) and shifted left
      // to this thumb's column; the box is exactly the scaled thumb, so only this thumb shows — undistorted,
      // rounded.
      Stack({ alignContent: Alignment.TopStart }) {
        // Host Stack owns dynamic sheetRenderWidth/Height + offset so the native ContentSlot
        // always fills '100%' x '100%' synchronously with ArkUI V2 frame & motionEpoch updates.
        Stack({ alignContent: Alignment.TopStart }) {
          EhImageKnifeImage({
            src: EhConstants.cdnThumb(this.url),
            widthValue: '100%',
            heightValue: '100%',
            objectFit: ImageFit.Fill,
            contentTransition: ContentTransitionType.OPACITY,
            maxRetries: SPRITE_THUMB_MAX_RETRIES,
            retryDelayMs: SPRITE_THUMB_RETRY_DELAY_MS,
            settleTimeoutMs: SPRITE_THUMB_SETTLE_TIMEOUT_MS,
            connectTimeoutMs: EH_THUMBNAIL_CONNECT_TIMEOUT_MS,
            readTimeoutMs: EH_THUMBNAIL_READ_TIMEOUT_MS,
            reloadToken: this.activeReloadToken,
            onComplete: () => {
              this.onThumbComplete()
            },
            onContentReady: (content: EhImageContentSource) => {
              this.onThumbContentReady(content)
            },
            onImageInfo: (width: number, height: number) => {
              this.onThumbImageInfo(width, height)
            },
            onError: () => {
              this.onThumbError()
            },
          })
        }
        .width(this.sheetRenderWidth())
        .height(this.sheetRenderHeight())
        .offset({ x: -(this.offsetX * this.factor()), y: 0 })
        this.statusOverlay()
      }
      .width(this.boxWidth())
      .height(this.boxHeight())
      .borderRadius(this.radius)
      .clip(true)
    } else if (this.fitHeight) {
      // No sprite metadata (legacy/large-thumb layout): whole image, height-driven. clip(true) so the
      // Cover-fit image is actually rounded to `radius` — borderRadius alone does not clip an Image.
      Stack({ alignContent: Alignment.Center }) {
        EhImageKnifeImage({
          src: EhConstants.cdnThumb(this.url),
          widthValue: '100%',
          heightValue: '100%',
          objectFit: ImageFit.Cover,
          radius: this.radius,
          contentTransition: ContentTransitionType.OPACITY,
          maxRetries: SPRITE_THUMB_MAX_RETRIES,
          retryDelayMs: SPRITE_THUMB_RETRY_DELAY_MS,
          settleTimeoutMs: SPRITE_THUMB_SETTLE_TIMEOUT_MS,
          connectTimeoutMs: EH_THUMBNAIL_CONNECT_TIMEOUT_MS,
          readTimeoutMs: EH_THUMBNAIL_READ_TIMEOUT_MS,
          reloadToken: this.activeReloadToken,
          onComplete: () => {
            this.onThumbComplete()
          },
          onContentReady: (content: EhImageContentSource) => {
            this.onThumbContentReady(content)
          },
          onImageInfo: (width: number, height: number) => {
            this.onThumbImageInfo(width, height)
          },
          onError: () => {
            this.onThumbError()
          },
        })
        this.statusOverlay()
      }
      .width(this.boxWidth())
      .height(this.boxHeight())
      .borderRadius(this.radius)
      .clip(true)
    } else {
      // No sprite metadata: whole image, width-driven (same clip(true) so the radius actually rounds).
      Stack({ alignContent: Alignment.Center }) {
        EhImageKnifeImage({
          src: EhConstants.cdnThumb(this.url),
          widthValue: '100%',
          heightValue: '100%',
          objectFit: ImageFit.Cover,
          radius: this.radius,
          contentTransition: ContentTransitionType.OPACITY,
          maxRetries: SPRITE_THUMB_MAX_RETRIES,
          retryDelayMs: SPRITE_THUMB_RETRY_DELAY_MS,
          settleTimeoutMs: SPRITE_THUMB_SETTLE_TIMEOUT_MS,
          connectTimeoutMs: EH_THUMBNAIL_CONNECT_TIMEOUT_MS,
          readTimeoutMs: EH_THUMBNAIL_READ_TIMEOUT_MS,
          reloadToken: this.activeReloadToken,
          onComplete: () => {
            this.onThumbComplete()
          },
          onContentReady: (content: EhImageContentSource) => {
            this.onThumbContentReady(content)
          },
          onImageInfo: (width: number, height: number) => {
            this.onThumbImageInfo(width, height)
          },
          onError: () => {
            this.onThumbError()
          },
        })
        this.statusOverlay()
      }
      .width(this.boxWidth())
      .height(this.boxHeight())
      .borderRadius(this.radius)
      .clip(true)
    }
  }
}
