import { AnimatorResult, FrameCallback, UIUtils, curves } from '@kit.ArkUI'
import { image } from '@kit.ImageKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { EhGalleryImage } from '../model/EhGalleryImage'
import { ReaderParams } from '../model/RouteParams'
import { appMotion, AppMotionProfile } from '../state/MotionSettings'
import { connectGalleryDetailTransitionSettings } from '../state/GalleryDetailTransitionSettingsState'
import {
  connectReaderThumbnailTransition,
  ReaderThumbnailTransitionState,
} from '../state/ReaderThumbnailTransitionState'
import { ThemeConstants } from '../theme/ThemeConstants'
import { screenCornerRadii } from '../utils/ScreenCorners'
import { ReadButtonMotionRect } from './ReadButtonMotionPose'
import { ReaderTrialEntryRelay, ReaderTrialEntrySource } from './ReaderTrialEntryRelay'

const READER_THUMBNAIL_FLIGHT_DURATION_MS: number = 300
const READER_NEIGHBOR_REVEAL_DURATION_MS: number = 140
const READER_OPEN_CONTENT_HANDOFF_FRACTION: number = 0.22
const READER_CLOSE_TARGET_HANDOFF_START: number = 0.55
const READER_CLOSE_TARGET_HANDOFF_END: number = 0.90
const READER_TARGET_LAYOUT_STABLE_FRAMES: number = 2
const READER_TARGET_LAYOUT_MAX_FRAMES: number = 60
const READ_BUTTON_MATERIAL_HANDOFF_MS: number = 90
const READ_BUTTON_OPEN_CURVE: curves.ICurve = curves.cubicBezierCurve(0.30, 0.45, 0.18, 1)
const READ_BUTTON_CLOSE_CURVE: curves.ICurve = curves.cubicBezierCurve(0.04, 0.79, 0.44, 1)

class ReaderThumbnailTransitionFrameCallback extends FrameCallback {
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

/** The exact component-local crop used by the Reader snapshot and its live window rectangle. */
class ReaderSnapshotRegion {
  readonly left: number
  readonly top: number
  readonly right: number
  readonly bottom: number
  readonly windowX: number
  readonly windowY: number

  constructor(
    left: number,
    top: number,
    right: number,
    bottom: number,
    windowX: number,
    windowY: number,
  ) {
    this.left = left
    this.top = top
    this.right = right
    this.bottom = bottom
    this.windowX = windowX
    this.windowY = windowY
  }
}

class ReaderSnapshotCapture {
  readonly snapshot: image.PixelMap
  readonly region: ReaderSnapshotRegion

  constructor(
    snapshot: image.PixelMap,
    region: ReaderSnapshotRegion,
  ) {
    this.snapshot = snapshot
    this.region = region
  }
}

/**
 * One shared speed clock for every Reader thumbnail flight segment. The profile is
 * read once when a flight starts (not per frame) so changing the speed setting
 * cannot jump an already-running transition. The ratio between segments is kept
 * identical to the base motion so the handoff stays on the same spatial progress.
 */
function readerFlightProfile(): AppMotionProfile {
  return appMotion()
}

function readerFlightDuration(motion: AppMotionProfile): number {
  return motion.duration(READER_THUMBNAIL_FLIGHT_DURATION_MS)
}

/** Coordinates the real thumbnail node with one root-level Reader flight proxy. */
export class ReaderThumbnailTransitionCoordinator {
  private static scopeSeed: number = 0
  private static buttonAnimator: AnimatorResult | undefined = undefined
  static readonly DIRECT_KIND_BUTTON: string = 'button'
  static readonly DIRECT_KIND_CARD: string = 'card'

  private static playReadButtonMotion(uiContext: UIContext, duration: number, opening: boolean,
    current: () => boolean, draw: (progress: number, time: number) => void, finish: () => void): void {
    ReaderThumbnailTransitionCoordinator.buttonAnimator?.cancel()
    const animator = uiContext.createAnimator({ duration: duration, easing: 'linear', delay: 0, fill: 'forwards',
      direction: 'normal', iterations: 1, begin: 0, end: 1 })
    ReaderThumbnailTransitionCoordinator.buttonAnimator = animator
    const curve = opening ? READ_BUTTON_OPEN_CURVE : READ_BUTTON_CLOSE_CURVE
    animator.onFrame = (time: number): void => {
      if (!current() || ReaderThumbnailTransitionCoordinator.buttonAnimator !== animator) return
      const travel = Math.min(1, Math.max(0, curve.interpolate(opening ? Math.pow(time, 1.6) : time)))
      draw(opening ? travel : Math.sqrt(1 - travel), time)
    }
    animator.onFinish = (): void => {
      if (ReaderThumbnailTransitionCoordinator.buttonAnimator !== animator) return
      ReaderThumbnailTransitionCoordinator.buttonAnimator = undefined
      if (!current()) return
      draw(opening ? 1 : 0, 1)
      finish()
    }
    animator.play()
  }

  private static finishReadButtonMotion(uiContext: UIContext, transition: ReaderThumbnailTransitionState,
    motion: AppMotionProfile, finish: () => void): void {
    const scope = transition.sourceScope
    // Keep the sharp artwork at the measured endpoint while the native glass
    // returns. Native HDS ink needs a render pass after its visibility changes.
    transition.beginButtonMaterialHandoff()
    uiContext.postFrameCallback(new ReaderThumbnailTransitionFrameCallback((): void => {
      if (transition.sourceScope !== scope) return
      if (transition.directGeometryInset <= 0) {
        transition.finishButtonPlate()
        transition.finishButtonInkHandoff()
        finish()
        return
      }
      uiContext.animateTo({
        duration: motion.duration(READ_BUTTON_MATERIAL_HANDOFF_MS),
        curve: Curve.EaseOut,
        onFinish: (): void => {
          if (transition.sourceScope !== scope) return
          UIUtils.applySync((): void => { transition.finishButtonInkHandoff() })
          // Keep the aligned artwork above the native control until it paints.
          uiContext.postFrameCallback(new ReaderThumbnailTransitionFrameCallback((): void => {
            if (transition.sourceScope !== scope) return
            uiContext.postFrameCallback(new ReaderThumbnailTransitionFrameCallback((): void => {
              if (transition.sourceScope === scope) finish()
            }))
          }))
        },
      }, (): void => transition.finishButtonPlate())
    }))
  }

  static allocateScope(owner: string): string {
    ReaderThumbnailTransitionCoordinator.scopeSeed += 1
    return `reader-thumb-${owner}-${ReaderThumbnailTransitionCoordinator.scopeSeed}`
  }

  static sourceId(scope: string, index: number): string {
    return `${scope}-page-${index}`
  }

  static sourceSnapshotId(sourceComponentId: string): string {
    return sourceComponentId.length > 0 ? `${sourceComponentId}-content` : ''
  }

  static closeProxyHostId(): string {
    return 'reader_key_surface'
  }

  // Both rails translate their parent for handedness. The centered rail also translates vertically.
  // Sample both axes together on entry, while waiting for layout and again at the return handoff.
  private static windowPositionPx(ui: UIContext, id: string, kind: string,
    layoutX: number, layoutY: number): [number, number] {
    if (kind !== ReaderThumbnailTransitionCoordinator.DIRECT_KIND_BUTTON) return [layoutX, layoutY]
    const position = ui.getFrameNodeById(id)?.getPositionToWindowWithTransform()
    if (!position || !Number.isFinite(position.x) || !Number.isFinite(position.y)) {
      throw new Error('Missing read button position')
    }
    return [ui.vp2px(position.x), ui.vp2px(position.y)]
  }

  static currentTargetLayoutKey(uiContext: UIContext): string {
    const transition: ReaderThumbnailTransitionState = connectReaderThumbnailTransition()
    if (transition.sourceScope.length === 0) {
      return ''
    }
    const targetId: string = transition.closeTargetComponentId()
    try {
      const targetRect = uiContext.getComponentUtils().getRectangleById(targetId)
      const proxyHostRect = uiContext.getComponentUtils().getRectangleById(
        transition.closeProxyOwnedByRoot()
          ? 'nexte-root-navigation'
          : ReaderThumbnailTransitionCoordinator.closeProxyHostId(),
      )
      if (
        targetRect.size.width <= 0 || targetRect.size.height <= 0 ||
        proxyHostRect.size.width <= 0 || proxyHostRect.size.height <= 0
      ) {
        return ''
      }
      const painted = ReaderThumbnailTransitionCoordinator.windowPositionPx(uiContext, targetId,
        transition.directSurfaceKind, targetRect.windowOffset.x, targetRect.windowOffset.y)
      return `${Math.round(painted[0])},${Math.round(painted[1])},` +
        `${Math.round(targetRect.size.width)},${Math.round(targetRect.size.height)};` +
        `${Math.round(proxyHostRect.windowOffset.x)},${Math.round(proxyHostRect.windowOffset.y)},` +
        `${Math.round(proxyHostRect.size.width)},${Math.round(proxyHostRect.size.height)}`
    } catch (_error) {
      return ''
    }
  }

  private static waitForTargetLayoutFrame(
    uiContext: UIContext,
    stableLayoutKey: string,
    stableFrames: number,
    remainingFrames: number,
    resolve: (ready: boolean) => void,
  ): void {
    uiContext.postFrameCallback(new ReaderThumbnailTransitionFrameCallback((): void => {
      const currentLayoutKey: string = ReaderThumbnailTransitionCoordinator.currentTargetLayoutKey(uiContext)
      const currentStableFrames: number = currentLayoutKey.length > 0
        ? (currentLayoutKey === stableLayoutKey ? stableFrames + 1 : 1)
        : 0
      if (currentStableFrames >= READER_TARGET_LAYOUT_STABLE_FRAMES) {
        DiagnosticLogger.info(
          'reader-transition',
          'close_target_layout_ready',
          `target=${currentLayoutKey}`,
        )
        resolve(true)
        return
      }
      if (remainingFrames <= 1) {
        DiagnosticLogger.info(
          'reader-transition',
          'close_target_layout_unsettled',
          `current=${currentLayoutKey}`,
        )
        resolve(false)
        return
      }
      ReaderThumbnailTransitionCoordinator.waitForTargetLayoutFrame(
        uiContext,
        currentLayoutKey,
        currentStableFrames,
        remainingFrames - 1,
        resolve,
      )
    }))
  }

  static waitForTargetLayoutCommit(
    uiContext: UIContext,
  ): Promise<boolean> {
    return new Promise<boolean>((resolve: (ready: boolean) => void): void => {
      ReaderThumbnailTransitionCoordinator.waitForTargetLayoutFrame(
        uiContext,
        '',
        0,
        READER_TARGET_LAYOUT_MAX_FRAMES,
        resolve,
      )
    })
  }

  private static componentAvailable(uiContext: UIContext, componentId: string): boolean {
    try {
      const rect = uiContext.getComponentUtils().getRectangleById(componentId)
      return rect.size.width > 0 && rect.size.height > 0
    } catch (_error) {
      return false
    }
  }

  private static captureSourceImage(
    uiContext: UIContext,
    componentId: string,
  ): image.PixelMap | undefined {
    try {
      return uiContext.getComponentSnapshot().getSync(componentId, {
        waitUntilRenderFinished: true,
      })
    } catch (error) {
      DiagnosticLogger.info(
        'reader-transition',
        'source_snapshot_failed',
        `component=${componentId} error=${error}`,
      )
      return undefined
    }
  }

  /** Captures a wrapper snapshot cropped to the visible source rectangle (HDS activity padding). */
  private static captureSourceImageRegion(
    uiContext: UIContext,
    componentId: string,
    inset: number,
    materialOnly: boolean = false,
  ): image.PixelMap | undefined {
    if (inset <= 0) {
      return ReaderThumbnailTransitionCoordinator.captureSourceImage(uiContext, componentId)
    }
    try {
      const rect = uiContext.getComponentUtils().getRectangleById(componentId)
      const insetPx: number = Math.round(uiContext.vp2px(inset))
      const left: number = insetPx
      const top: number = insetPx
      const right: number = Math.round(rect.size.width) - insetPx
      const bottom: number = Math.round(rect.size.height) - insetPx
      if (right <= left || bottom <= top) {
        return undefined
      }
      // The bottom content padding below the label is clear of glyphs and the capsule rim.
      // Stretch only that material sample, never the type or the icon.
      if (materialOnly) {
        const center = Math.round((left + right) / 2)
        const pad = Math.round(uiContext.vp2px(ThemeConstants.SPACE_XS))
        return uiContext.getComponentSnapshot().getSync(componentId, {
          waitUntilRenderFinished: true,
          region: { left: center - pad, right: center + pad, top: bottom - pad * 2, bottom: bottom - pad },
        })
      }
      return uiContext.getComponentSnapshot().getSync(componentId, {
        waitUntilRenderFinished: true,
        region: { left: left, top: top, right: right, bottom: bottom },
      })
    } catch (error) {
      DiagnosticLogger.info(
        'reader-transition',
        'source_snapshot_failed',
        `component=${componentId} error=${error}`,
      )
      return undefined
    }
  }

  private static readerSnapshotRegion(
    uiContext: UIContext,
    componentId: string,
    intrinsicWidth: number,
    intrinsicHeight: number,
  ): ReaderSnapshotRegion | undefined {
    if (componentId.length === 0 || intrinsicWidth <= 0 || intrinsicHeight <= 0) {
      return undefined
    }
    const componentRect = uiContext.getComponentUtils().getRectangleById(componentId)
    const componentWidth: number = Math.floor(componentRect.size.width)
    const componentHeight: number = Math.floor(componentRect.size.height)
    if (componentWidth <= 0 || componentHeight <= 0) {
      return undefined
    }
    const ratio: number = intrinsicWidth / intrinsicHeight
    const displayWidth: number = componentWidth / componentHeight > ratio
      ? componentHeight * ratio
      : componentWidth
    const displayHeight: number = displayWidth / ratio
    const left: number = Math.max(0, Math.floor((componentWidth - displayWidth) / 2))
    const top: number = Math.max(0, Math.floor((componentHeight - displayHeight) / 2))
    const right: number = Math.min(componentWidth, Math.ceil(left + displayWidth))
    const bottom: number = Math.min(componentHeight, Math.ceil(top + displayHeight))
    if (right <= left || bottom <= top) {
      return undefined
    }
    return new ReaderSnapshotRegion(
      left,
      top,
      right,
      bottom,
      componentRect.windowOffset.x + left,
      componentRect.windowOffset.y + top,
    )
  }

  private static captureReaderImage(
    uiContext: UIContext,
    componentId: string,
    intrinsicWidth: number,
    intrinsicHeight: number,
  ): ReaderSnapshotCapture | undefined {
    try {
      const region = ReaderThumbnailTransitionCoordinator.readerSnapshotRegion(
        uiContext,
        componentId,
        intrinsicWidth,
        intrinsicHeight,
      )
      if (region === undefined) return undefined
      const snapshot = uiContext.getComponentSnapshot().getSync(componentId, {
        waitUntilRenderFinished: true,
        region: { left: region.left, right: region.right, top: region.top, bottom: region.bottom },
      })
      return new ReaderSnapshotCapture(snapshot, region)
    } catch (error) {
      DiagnosticLogger.info(
        'reader-transition',
        'reader_snapshot_failed',
        `component=${componentId} error=${error}`,
      )
      return undefined
    }
  }

  private static startOpeningHandoff(
    uiContext: UIContext,
    transition: ReaderThumbnailTransitionState,
  ): void {
    if (!transition.openingHandoff()) {
      return
    }
    const motion: AppMotionProfile = readerFlightProfile()
    if (transition.isDirectSurface() && transition.directSurfaceKind !== ReaderThumbnailTransitionCoordinator.DIRECT_KIND_CARD) {
      // The root proxy is the only owner above the already observed Reader frame. Fade it out so
      // the first real frame is revealed without an empty or duplicated frame.
      const directHandoffDuration: number = motion.duration(
        ThemeConstants.ANIM_DURATION * READER_OPEN_CONTENT_HANDOFF_FRACTION,
      )
      uiContext.animateTo({
        duration: directHandoffDuration,
        curve: Curve.EaseOut,
        onFinish: () => {
          if (transition.finishOpeningHandoff()) {
            DiagnosticLogger.info('reader-transition', 'open_finished_direct', `index=${transition.currentIndex}`)
          }
        },
      }, () => {
        transition.startDirectOpeningHandoff()
      })
      return
    }
    if (transition.closeProxyOwnedByRoot()) {
      // onComplete can precede the first painted original. Compose the full
      // opacity Reader image for one frame under the still-opaque outer
      // placeholder, then remove that placeholder on the following frame.
      // Do not crossfade unlike source/original pixels into a doubled image.
      uiContext.postFrameCallback(new ReaderThumbnailTransitionFrameCallback((): void => {
        if (!transition.openingHandoff()) {
          return
        }
        transition.startOpeningHandoff()
        uiContext.postFrameCallback(new ReaderThumbnailTransitionFrameCallback((): void => {
          if (transition.finishOpeningHandoff()) {
            DiagnosticLogger.info('reader-transition', 'open_finished_composed', `index=${transition.currentIndex}`)
          }
        }))
      }))
      return
    }
    // Keep the decoded image above an opaque thumbnail placeholder while it fades in. This makes
    // Image.onComplete's early callback harmless: an unpainted Image node is transparent, so it
    // cannot expose the black Reader canvas before its first bitmap reaches the display.
    const handoffDuration: number = motion.duration(
      ThemeConstants.ANIM_DURATION * READER_OPEN_CONTENT_HANDOFF_FRACTION,
    )
    uiContext.animateTo({
      duration: handoffDuration,
      curve: Curve.EaseOut,
      onFinish: () => {
        if (transition.finishOpeningHandoff()) {
          DiagnosticLogger.info('reader-transition', 'open_finished', `index=${transition.currentIndex}`)
        }
      },
    }, () => {
      transition.startOpeningHandoff()
    })
  }

  /** Paint the selected original at full opacity underneath the root-owned placeholder. */
  static revealRootOwnedOriginal(uiContext: UIContext, commitReveal: () => void, finished: () => void): void {
    // The normal ReaderEntryTransition fade changes selectedOpacity during
    // animateTo. A completed decode does not prove those intermediate pixels
    // have composited, so removing the placeholder can expose a dark blend.
    // Commit opaque content outside animation and require one painted frame
    // before the handoff state is notified.
    commitReveal()
    uiContext.postFrameCallback(new ReaderThumbnailTransitionFrameCallback((): void => { finished() }))
  }

  static open(
    uiContext: UIContext,
    sourceScope: string,
    galleryId: string,
    index: number,
    image: EhGalleryImage,
    params: ReaderParams,
    openReader: (animated: boolean) => void,
  ): void {
    const transition: ReaderThumbnailTransitionState = connectReaderThumbnailTransition()
    if (ReaderTrialEntryRelay.tryOpen(galleryId, index, image,
      ReaderThumbnailTransitionCoordinator.sourceId(sourceScope, index), params)) return
    ReaderThumbnailTransitionCoordinator.openClaimed(uiContext, sourceScope, galleryId, index,
      image, params, false, openReader)
  }

  /**
   * Entry startup without the relay intercept, for a production entry whose
   * claim the host already owns. The host-side epoch/navigation/visibility
   * guards already ran, and the relay must not re-enter the host claim path.
   * closeProxyOwnedByRoot selects the return-flight owner: the shared reader
   * has no local close-proxy host and keeps the root ownership that armReturn
   * granted, while the legacy Reader keeps arm()'s local ownership.
   */
  static openClaimed(
    uiContext: UIContext,
    sourceScope: string,
    galleryId: string,
    index: number,
    image: EhGalleryImage,
    params: ReaderParams,
    closeProxyOwnedByRoot: boolean,
    openReader: (animated: boolean) => void,
  ): void {
    const transition: ReaderThumbnailTransitionState = connectReaderThumbnailTransition()
    transition.reset()
    const sourceComponentId: string = ReaderThumbnailTransitionCoordinator.sourceId(sourceScope, index)
    if (
      !connectGalleryDetailTransitionSettings().readerThumbnailEnabled ||
      !ReaderThumbnailTransitionCoordinator.componentAvailable(uiContext, sourceComponentId)
    ) {
      openReader(true)
      return
    }
    try {
      const rootRect = uiContext.getComponentUtils().getRectangleById('nexte-root-navigation')
      const sourceRect = uiContext.getComponentUtils().getRectangleById(sourceComponentId)
      const rootWidth: number = uiContext.px2vp(rootRect.size.width)
      const rootHeight: number = uiContext.px2vp(rootRect.size.height)
      const sourceX: number = uiContext.px2vp(sourceRect.windowOffset.x - rootRect.windowOffset.x)
      const sourceY: number = uiContext.px2vp(sourceRect.windowOffset.y - rootRect.windowOffset.y)
      const sourceWidth: number = uiContext.px2vp(sourceRect.size.width)
      const sourceHeight: number = uiContext.px2vp(sourceRect.size.height)
      if (
        rootWidth <= 0 || rootHeight <= 0 ||
        sourceWidth <= 0 || sourceHeight <= 0
      ) {
        openReader(true)
        return
      }
      const sourceSnapshotComponentId: string =
        ReaderThumbnailTransitionCoordinator.sourceSnapshotId(sourceComponentId)
      const snapshotComponentId: string = ReaderThumbnailTransitionCoordinator.componentAvailable(
        uiContext,
        sourceSnapshotComponentId,
      )
        ? sourceSnapshotComponentId
        : sourceComponentId
      const sourceSnapshot: image.PixelMap | undefined =
        ReaderThumbnailTransitionCoordinator.captureSourceImage(
          uiContext,
          snapshotComponentId,
        )
      if (sourceSnapshot === undefined) {
        transition.reset()
        openReader(true)
        return
      }
      transition.arm(
        sourceScope,
        sourceComponentId,
        galleryId,
        index,
        image,
        rootWidth,
        rootHeight,
        sourceX,
        sourceY,
        sourceWidth,
        sourceHeight,
        ThemeConstants.THUMB_RADIUS,
        sourceSnapshot,
      )
      if (closeProxyOwnedByRoot) transition.adoptRootCloseProxy()
      DiagnosticLogger.info(
        'reader-transition',
        'armed',
        `gid=${galleryId} index=${index} source=${sourceComponentId}`,
      )
      openReader(false)
    } catch (error) {
      transition.reset()
      DiagnosticLogger.info('reader-transition', 'open_fallback', `${error}`)
      openReader(true)
    }
  }

  // Both rails wrap HDS glass in activity padding. Aspect ratio only
  // determines capsule geometry, never whether the label may stretch.
  static usesButtonMaterialSource(kind: string, inset: number, width: number, height: number): boolean {
    return kind === ReaderThumbnailTransitionCoordinator.DIRECT_KIND_BUTTON && inset > 0 && width > 0 && height > 0
  }

  /**
   * Opens Reader from one existing visible control (the detail Read button or a completed
   * download card). No source candidate, off-screen geometry or snapshot failure falls back to
   * the normal animated route, so URL/deep-link/continuation entries are never routed here.
   */
  static openDirect(
    uiContext: UIContext,
    componentId: string,
    labelId: string,
    kind: string,
    tint: ResourceColor,
    radius: number,
    inset: number,
    galleryId: string,
    index: number,
    image: EhGalleryImage,
    params: ReaderParams,
    openReader: (animated: boolean) => void,
  ): void {
    const transition: ReaderThumbnailTransitionState = connectReaderThumbnailTransition()
    transition.reset()
    const isCard: boolean = kind === ReaderThumbnailTransitionCoordinator.DIRECT_KIND_CARD
    const isButton: boolean = kind === ReaderThumbnailTransitionCoordinator.DIRECT_KIND_BUTTON
    if (
      !connectGalleryDetailTransitionSettings().readerThumbnailEnabled ||
      componentId.length === 0 || (!isCard && !isButton) || (isButton && labelId.length === 0) ||
      galleryId.length === 0 || params.gid !== galleryId || index < 0 || params.index !== index ||
      !ReaderThumbnailTransitionCoordinator.componentAvailable(uiContext, componentId)
    ) {
      openReader(true)
      return
    }
    try {
      const rootRect = uiContext.getComponentUtils().getRectangleById('nexte-root-navigation')
      const componentRect = uiContext.getComponentUtils().getRectangleById(componentId)
      const rootWidth: number = uiContext.px2vp(rootRect.size.width)
      const rootHeight: number = uiContext.px2vp(rootRect.size.height)
      const insetPx: number = inset > 0 ? uiContext.vp2px(inset) : 0
      const sourceWidthPx: number = componentRect.size.width - insetPx * 2
      const sourceHeightPx: number = componentRect.size.height - insetPx * 2
      const painted = ReaderThumbnailTransitionCoordinator.windowPositionPx(uiContext, componentId, kind,
        componentRect.windowOffset.x, componentRect.windowOffset.y)
      const sourceX: number = uiContext.px2vp(painted[0] + insetPx - rootRect.windowOffset.x)
      const sourceY: number = uiContext.px2vp(painted[1] + insetPx - rootRect.windowOffset.y)
      const sourceWidth: number = uiContext.px2vp(sourceWidthPx)
      const sourceHeight: number = uiContext.px2vp(sourceHeightPx)
      if (
        rootWidth <= 0 || rootHeight <= 0 || sourceWidth <= 0 || sourceHeight <= 0 ||
        sourceX < -1 || sourceY < -1 || sourceX + sourceWidth > rootWidth + 1 ||
        sourceY + sourceHeight > rootHeight + 1
      ) {
        openReader(true)
        return
      }
      // HDS uses brand-coloured glyphs. Keep their actual material behind them, excluding
      // activity padding, instead of drawing them over a second plate of the same colour.
      const materialSource = ReaderThumbnailTransitionCoordinator.usesButtonMaterialSource(
        kind, inset, sourceWidth, sourceHeight)
      if (materialSource) {
        transition.directMaterial = ReaderThumbnailTransitionCoordinator.captureSourceImageRegion(
          uiContext, componentId, inset, true)
      }
      const sourceSnapshot = ReaderThumbnailTransitionCoordinator.captureSourceImage(
        uiContext, isCard ? componentId : labelId)
      if (sourceSnapshot === undefined) {
        transition.reset()
        openReader(true)
        return
      }
      const entryImage: EhGalleryImage = image.copy()
      if (entryImage.page !== index + 1) {
        entryImage.page = index + 1
      }
      const scope: string = ReaderThumbnailTransitionCoordinator.allocateScope('direct')
      transition.armDirect(
        scope,
        componentId,
        kind,
        tint,
        galleryId,
        index,
        entryImage,
        rootWidth,
        rootHeight,
        sourceX,
        sourceY,
        sourceWidth,
        sourceHeight,
        radius,
        sourceSnapshot,
        inset,
        isButton ? sourceWidth : 0,
        isButton ? sourceHeight : 0,
      )
      if (isButton) {
        transition.directLabelComponentId = labelId
        transition.setButtonScreenRadius(screenCornerRadii(uiContext))
      }
      // The shared Reader has no local close proxy; the root overlay keeps the return flight.
      transition.adoptRootCloseProxy()
      DiagnosticLogger.info(
        'reader-transition',
        'direct_armed',
        `gid=${galleryId} index=${index} kind=${kind} source=${componentId}`,
      )
      openReader(false)
    } catch (error) {
      transition.reset()
      DiagnosticLogger.info('reader-transition', 'open_fallback', `${error}`)
      openReader(true)
    }
  }

  /** Arms only a future return flight; ReaderEntryTransition remains the forward-flight owner. */
  static armSharedReturn(uiContext: UIContext, source: ReaderTrialEntrySource): boolean {
    const transition = connectReaderThumbnailTransition()
    transition.reset()
    const sourceScope = source.sourceScope()
    if (!connectGalleryDetailTransitionSettings().readerThumbnailEnabled || sourceScope.length === 0 ||
      !source.isCurrent() || !ReaderThumbnailTransitionCoordinator.componentAvailable(uiContext, source.sourceComponentId)) {
      return false
    }
    try {
      const rootRect = uiContext.getComponentUtils().getRectangleById('nexte-root-navigation')
      const rootWidth = uiContext.px2vp(rootRect.size.width)
      const rootHeight = uiContext.px2vp(rootRect.size.height)
      if (rootWidth <= 0 || rootHeight <= 0) return false
      transition.armReturn(sourceScope, source.sourceComponentId, source.galleryId,
        source.pageIndex, source.identity.image(), rootWidth, rootHeight)
      transition.markPresentationSettled(source.galleryId)
      return true
    } catch (_error) {
      transition.reset()
      return false
    }
  }

  /**
   * Applies reader-kit measured image geometry to the existing root-owned
   * forward proxy. The coordinates are window vp; the state stores them in
   * the root proxy's local space just like the close target does.
   */
  static setOpeningTarget(
    uiContext: UIContext,
    galleryId: string,
    targetWindowX: number,
    targetWindowY: number,
    targetWidth: number,
    targetHeight: number,
  ): boolean {
    const transition: ReaderThumbnailTransitionState = connectReaderThumbnailTransition()
    if (!transition.waitingReader() || transition.galleryId !== galleryId) {
      return false
    }
    try {
      const rootRect = uiContext.getComponentUtils().getRectangleById('nexte-root-navigation')
      const rootWidth = uiContext.px2vp(rootRect.size.width)
      const rootHeight = uiContext.px2vp(rootRect.size.height)
      if (rootWidth <= 0 || rootHeight <= 0 || targetWidth <= 0 || targetHeight <= 0) {
        return false
      }
      return transition.setOpeningTarget(
        targetWindowX - uiContext.px2vp(rootRect.windowOffset.x),
        targetWindowY - uiContext.px2vp(rootRect.windowOffset.y),
        targetWidth,
        targetHeight,
      )
    } catch (_error) {
      return false
    }
  }

  static startOpening(uiContext: UIContext, galleryId: string,
    onProxyAtTarget: (() => void) | null = null, diagnosticTrace: string = ''): void {
    const transition: ReaderThumbnailTransitionState = connectReaderThumbnailTransition()
    if (transition.waitingReader() && transition.galleryId !== galleryId) {
      DiagnosticLogger.info(
        'reader-transition',
        'open_gallery_mismatch',
        `expected=${transition.galleryId} actual=${galleryId}`,
      )
      transition.reset()
    }
    if (!transition.waitingReader()) {
      // With the default navigation transition there is no flight state. onShown already means the
      // Reader route owns the window; wait one rendered frame before publishing the initial page.
      uiContext.postFrameCallback(new ReaderThumbnailTransitionFrameCallback((): void => {
        transition.markPresentationSettled(galleryId)
      }))
      return
    }
    transition.prepareOpening()
    // First render the proxy at the source rectangle with the real thumbnail already hidden. Start
    // the flight only on the next frame so no implicit source snapshot or opacity interpolation can
    // create a second copy.
    const motion: AppMotionProfile = readerFlightProfile()
    const flightDuration: number = readerFlightDuration(motion)
    const scope = transition.sourceScope
    transition.scheduleOpeningFlight((): void => {
      uiContext.postFrameCallback(new ReaderThumbnailTransitionFrameCallback((): void => {
        if (!transition.opening() || transition.sourceScope !== scope) return
        if (transition.liveCardPage && transition.readerImageReady) {
          // R87: the following animateTo may otherwise absorb the ownership
          // change and blend a cover-sized crop with the fitted page. Commit
          // the live page at the source rectangle before expanding it.
          uiContext.animateTo({ duration: 0 }, (): void => {
            transition.takeCardPage()
          })
        }
        const finishFlight = (): void => {
          if (transition.sourceScope !== scope || !transition.finishOpeningFlight()) return
          if (onProxyAtTarget !== null) {
            // Reveal adjacent parts once the flight reaches the selected image.
            const revealNeighbor = onProxyAtTarget
            uiContext.animateTo({
              duration: motion.duration(READER_NEIGHBOR_REVEAL_DURATION_MS),
              curve: Curve.Linear,
            }, (): void => {
              revealNeighbor()
            })
          }
          DiagnosticLogger.info('reader-transition', 'open_proxy_handoff_started', `index=${transition.currentIndex}`)
          uiContext.postFrameCallback(new ReaderThumbnailTransitionFrameCallback((): void => {
            if (transition.sourceScope !== scope || !transition.openingProxyHandoff()) return
            const decodedHandoff: boolean = transition.finishOpeningProxyHandoff()
            transition.markPresentationSettled(galleryId)
            DiagnosticLogger.info(
              'reader-transition',
              decodedHandoff ? 'open_content_handoff_started' : 'open_flight_finished_waiting',
              `index=${transition.currentIndex}`,
            )
            if (decodedHandoff) {
              ReaderThumbnailTransitionCoordinator.startOpeningHandoff(uiContext, transition)
            }
          }))
        }
        if (transition.directSurfaceKind === ReaderThumbnailTransitionCoordinator.DIRECT_KIND_BUTTON) {
          // Freeze the artwork rule before motion. Decoding or reversing mid-flight
          // must not change the opacity at the current geometry.
          transition.buttonOpeningShowsLoading = !transition.readerImageReady
          DiagnosticLogger.info('reader-transition', 'open_flight_started',
            `index=${transition.currentIndex} kind=button`)
          ReaderThumbnailTransitionCoordinator.playReadButtonMotion(uiContext, flightDuration, true,
            (): boolean => transition.opening() && transition.sourceScope === scope,
            (progress: number, time: number): void => transition.paintButtonOpening(progress, time),
            finishFlight)
          return
        }
        uiContext.animateTo({
          duration: flightDuration,
          curve: Curve.Friction,
          onFinish: finishFlight,
        }, () => {
          transition.startOpeningFlight()
          DiagnosticLogger.info('reader-transition', 'open_flight_started',
            `index=${transition.currentIndex}${diagnosticTrace.length > 0 ? ` ${diagnosticTrace}` : ''}`)
        })
      }))
    }, flightDuration)
  }

  static reverseOpening(
    uiContext: UIContext,
    galleryId: string,
    readerSnapshotComponentId: string,
    readerIntrinsicWidth: number,
    readerIntrinsicHeight: number,
    closeReader: (animated: boolean) => void,
  ): boolean {
    const transition: ReaderThumbnailTransitionState = connectReaderThumbnailTransition()
    if (!transition.openingCanReverse() || transition.galleryId !== galleryId) {
      return false
    }
    const button = transition.directSurfaceKind === ReaderThumbnailTransitionCoordinator.DIRECT_KIND_BUTTON
    const reverseCapture: ReaderSnapshotCapture | undefined = !button && transition.openingHandoff()
      ? ReaderThumbnailTransitionCoordinator.captureReaderImage(
        uiContext,
        readerSnapshotComponentId,
        readerIntrinsicWidth,
        readerIntrinsicHeight,
      )
      : undefined
    const reverseSnapshot: image.PixelMap | undefined = reverseCapture?.snapshot
    if (!transition.prepareOpeningReverse(reverseSnapshot)) {
      if (reverseSnapshot !== undefined) {
        reverseSnapshot.release().catch((_error: Error) => {})
      }
      return false
    }
    DiagnosticLogger.info(
      'reader-transition',
      'open_reverse_requested',
      `index=${transition.currentIndex} readerSnapshot=${reverseSnapshot !== undefined}`,
    )
    // Let the ownership change paint first. The next animateTo retargets the same geometry and
    // opacity properties, so ArkUI continues from their current presentation values.
    const scope = transition.sourceScope
    const buttonTravel = transition.buttonTravel
    const buttonCornerProgress = transition.buttonCornerProgress
    uiContext.postFrameCallback(new ReaderThumbnailTransitionFrameCallback((): void => {
      if (!transition.openingReverse()) {
        return
      }
      const motion: AppMotionProfile = readerFlightProfile()
      if (button) {
        ReaderThumbnailTransitionCoordinator.playReadButtonMotion(uiContext, readerFlightDuration(motion), false,
          (): boolean => transition.openingReverse() && transition.sourceScope === scope,
          (progress: number, time: number): void =>
            transition.paintButtonOpening(buttonTravel * progress, buttonCornerProgress * (1 - time)),
          (): void => ReaderThumbnailTransitionCoordinator.finishReadButtonMotion(uiContext, transition, motion,
            (): void => closeReader(false)))
        return
      }
      uiContext.animateTo({
        duration: readerFlightDuration(motion),
        curve: Curve.Friction,
        onFinish: () => {
          if (!transition.openingReverse()) {
            return
          }
          DiagnosticLogger.info(
            'reader-transition',
            'open_reverse_finished',
            `index=${transition.currentIndex}`,
          )
          closeReader(false)
        },
      }, () => {
        transition.startOpeningReverse()
      })
    }))
    return true
  }

  static notifyReaderImageReady(uiContext: UIContext, galleryId: string, page: number): void {
    const transition: ReaderThumbnailTransitionState = connectReaderThumbnailTransition()
    if (transition.galleryId !== galleryId) {
      return
    }
    if (transition.markReaderImageReady(page)) {
      DiagnosticLogger.info('reader-transition', 'open_handoff_started', `index=${transition.currentIndex}`)
      ReaderThumbnailTransitionCoordinator.startOpeningHandoff(uiContext, transition)
    }
  }

  static close(
    uiContext: UIContext,
    galleryId: string,
    currentIndex: number,
    currentImage: EhGalleryImage,
    readerImageReady: boolean,
    readerSnapshotComponentId: string,
    readerIntrinsicWidth: number,
    readerIntrinsicHeight: number,
    closeReader: (animated: boolean) => void,
  ): boolean {
    const transition: ReaderThumbnailTransitionState = connectReaderThumbnailTransition()
    DiagnosticLogger.info(
      'reader-transition',
      'close_requested',
      `index=${currentIndex} phase=${transition.phase} scope=${transition.sourceScope}`,
    )
    if (transition.galleryId !== galleryId) {
      DiagnosticLogger.info(
        'reader-transition',
        'close_gallery_mismatch',
        `expected=${transition.galleryId} actual=${galleryId}`,
      )
      transition.reset()
      return false
    }
    if (!transition.closeAllowedFor(galleryId)) {
      return false
    }
    const targetId: string = transition.closeTargetComponentId()
    if (!ReaderThumbnailTransitionCoordinator.componentAvailable(uiContext, targetId)) {
      DiagnosticLogger.info(
        'reader-transition',
        'close_target_unavailable',
        `index=${currentIndex} target=${targetId}`,
      )
      transition.reset()
      return false
    }
    let targetX: number = 0
    let targetY: number = 0
    let targetWidth: number = 0
    let targetHeight: number = 0
    let proxyHostWidth: number = 0
    let proxyHostHeight: number = 0
    try {
      const targetRect = uiContext.getComponentUtils().getRectangleById(targetId)
      const proxyHostRect = uiContext.getComponentUtils().getRectangleById(transition.closeProxyOwnedByRoot()
        ? 'nexte-root-navigation' : ReaderThumbnailTransitionCoordinator.closeProxyHostId())
      const targetInset: number = transition.isDirectSurface() ? transition.directGeometryInset : 0
      const painted = ReaderThumbnailTransitionCoordinator.windowPositionPx(uiContext, targetId,
        transition.directSurfaceKind, targetRect.windowOffset.x, targetRect.windowOffset.y)
      targetX = uiContext.px2vp(painted[0] - proxyHostRect.windowOffset.x) + targetInset
      targetY = uiContext.px2vp(painted[1] - proxyHostRect.windowOffset.y) + targetInset
      targetWidth = uiContext.px2vp(targetRect.size.width) - targetInset * 2
      targetHeight = uiContext.px2vp(targetRect.size.height) - targetInset * 2
      proxyHostWidth = uiContext.px2vp(proxyHostRect.size.width)
      proxyHostHeight = uiContext.px2vp(proxyHostRect.size.height)
      if (transition.closeProxyOwnedByRoot()) transition.updateRootSize(proxyHostWidth, proxyHostHeight)
      if (
        targetWidth <= 0 || targetHeight <= 0 ||
        proxyHostWidth <= 0 || proxyHostHeight <= 0
      ) {
        transition.reset()
        return false
      }
      if (
        transition.isDirectSurface() &&
        (targetX < -1 || targetY < -1 ||
          targetX + targetWidth > proxyHostWidth + 1 ||
          targetY + targetHeight > proxyHostHeight + 1)
      ) {
        DiagnosticLogger.info(
          'reader-transition',
          'direct_source_offscreen',
          `index=${currentIndex} target=${targetId} local=${targetX},${targetY},${targetWidth},${targetHeight}`,
        )
        transition.reset()
        return false
      }
      DiagnosticLogger.info(
        'reader-transition',
        'close_target_measured',
        `targetWindow=${Math.round(painted[0])},${Math.round(painted[1])} ` +
          `proxyHostWindow=${Math.round(proxyHostRect.windowOffset.x)},` +
          `${Math.round(proxyHostRect.windowOffset.y)} ` +
          `local=${targetX},${targetY} size=${targetWidth},${targetHeight}`,
      )
    } catch (error) {
      DiagnosticLogger.info(
        'reader-transition',
        'close_target_measure_failed',
        `index=${currentIndex} target=${targetId} error=${error}`,
      )
      transition.reset()
      return false
    }
    // Koma keeps the live Reader in the same rounded window during return.
    // Measure the current button and capture just its ink, including the latest resume label.
    if (transition.directSurfaceKind === ReaderThumbnailTransitionCoordinator.DIRECT_KIND_BUTTON &&
      transition.closeProxyOwnedByRoot()) {
      transition.closeButtonArtwork = ReaderThumbnailTransitionCoordinator.captureSourceImage(
        uiContext, transition.directLabelComponentId)
      if (transition.closeButtonArtwork !== undefined && transition.directGeometryInset > 0) {
        // The opening sample can contain HDS's pressed highlight. The current
        // idle capsule owns the return colour, just as it owns the return bounds.
        const material = ReaderThumbnailTransitionCoordinator.captureSourceImageRegion(
          uiContext, targetId, transition.directGeometryInset, true)
        if (material !== undefined) {
          transition.directMaterial?.release().catch((_error: Error) => {})
          transition.directMaterial = material
        }
      }
    }
    const readerCapture: ReaderSnapshotCapture | undefined = readerImageReady && transition.closeButtonArtwork === undefined
      ? ReaderThumbnailTransitionCoordinator.captureReaderImage(
        uiContext,
        readerSnapshotComponentId,
        readerIntrinsicWidth,
        readerIntrinsicHeight,
      )
      : undefined
    const readerSnapshot: image.PixelMap | undefined = readerCapture?.snapshot
    let readerStartX: number = 0
    let readerStartY: number = 0
    let readerStartWidth: number = 0
    let readerStartHeight: number = 0
    if (readerCapture !== undefined) {
      try {
        const proxyHostRect = uiContext.getComponentUtils().getRectangleById(transition.closeProxyOwnedByRoot()
          ? 'nexte-root-navigation' : ReaderThumbnailTransitionCoordinator.closeProxyHostId())
        readerStartX = uiContext.px2vp(readerCapture.region.windowX - proxyHostRect.windowOffset.x)
        readerStartY = uiContext.px2vp(readerCapture.region.windowY - proxyHostRect.windowOffset.y)
        readerStartWidth = uiContext.px2vp(readerCapture.region.right - readerCapture.region.left)
        readerStartHeight = uiContext.px2vp(readerCapture.region.bottom - readerCapture.region.top)
        if (readerStartWidth <= 0 || readerStartHeight <= 0) {
          readerStartX = 0
          readerStartY = 0
          readerStartWidth = 0
          readerStartHeight = 0
        }
      } catch (_error) {
        readerStartX = 0
        readerStartY = 0
        readerStartWidth = 0
        readerStartHeight = 0
      }
    }
    let closeTargetSnapshot: image.PixelMap | undefined = undefined
    if (transition.closeButtonArtwork === undefined && transition.isDirectSurface()) {
      closeTargetSnapshot = ReaderThumbnailTransitionCoordinator.captureSourceImageRegion(
        uiContext,
        targetId,
        transition.directGeometryInset,
      )
    } else if (transition.closeButtonArtwork === undefined) {
      const closeTargetSnapshotComponentId: string =
        ReaderThumbnailTransitionCoordinator.sourceSnapshotId(targetId)
      const closeTargetSnapshotId: string = ReaderThumbnailTransitionCoordinator.componentAvailable(
        uiContext,
        closeTargetSnapshotComponentId,
      )
        ? closeTargetSnapshotComponentId
        : targetId
      closeTargetSnapshot =
        ReaderThumbnailTransitionCoordinator.captureSourceImage(uiContext, closeTargetSnapshotId)
    }
    if (readerSnapshot === undefined && closeTargetSnapshot === undefined && transition.closeButtonArtwork === undefined) {
      DiagnosticLogger.info(
        'reader-transition',
        'close_snapshots_unavailable',
        `index=${currentIndex} component=${readerSnapshotComponentId} target=${targetId}`,
      )
      transition.reset()
      return false
    }
    if (readerSnapshot === undefined && transition.closeButtonArtwork === undefined) {
      DiagnosticLogger.info(
        'reader-transition',
        'close_snapshot_fallback',
        `index=${currentIndex} component=${readerSnapshotComponentId} ready=${readerImageReady} ` +
          `targetSnapshot=${closeTargetSnapshot !== undefined}`,
      )
    }
    const targetRadius: number = transition.isDirectSurface()
      ? transition.sourceRadius
      : ThemeConstants.THUMB_RADIUS
    const screenRadius = transition.closeButtonArtwork !== undefined ? screenCornerRadii(uiContext) : 0
    transition.prepareClose(
      targetId,
      currentIndex,
      currentImage,
      proxyHostWidth,
      proxyHostHeight,
      targetX,
      targetY,
      targetWidth,
      targetHeight,
      targetRadius,
      readerSnapshot,
      readerSnapshot !== undefined && readerIntrinsicHeight > 0
        ? readerIntrinsicWidth / readerIntrinsicHeight
        : 0,
      readerStartX,
      readerStartY,
      readerStartWidth,
      readerStartHeight,
      closeTargetSnapshot,
      screenRadius,
    )
    uiContext.postFrameCallback(new ReaderThumbnailTransitionFrameCallback((): void => {
      // Index owns the root proxy while Reader owns this callback. Give the root subscriber a full
      // render pass, then start on the following frame so the prepared target really exists.
      uiContext.postFrameCallback(new ReaderThumbnailTransitionFrameCallback((): void => {
        if (!transition.active() || transition.sourceComponentId !== targetId) {
          return
        }
        const motion: AppMotionProfile = readerFlightProfile()
        const flightDuration: number = readerFlightDuration(motion)
        DiagnosticLogger.info('reader-transition', 'close_proxy_prepared', `index=${currentIndex}`)
        const live = transition.closeOnLiveButton()
        const finish = (): void => {
          DiagnosticLogger.info('reader-transition', 'close_finished', `index=${currentIndex}`)
          if (!transition.finishClosingFlight()) {
            return
          }
          // The state change above unhides the real thumbnail while the endpoint proxy still
          // covers it. Remove Reader only after that underlying frame has actually rendered.
          uiContext.postFrameCallback(new ReaderThumbnailTransitionFrameCallback((): void => {
            if (!transition.closeHandoff()) {
              return
            }
            DiagnosticLogger.info('reader-transition', 'close_handoff_ready', `index=${currentIndex}`)
            closeReader(false)
          }))
        }
        if (transition.buttonCloseMorph()) {
          const viewport: ReadButtonMotionRect = {
            x: 0, y: 0, width: proxyHostWidth, height: proxyHostHeight, radius: screenRadius,
          }
          const scope = transition.sourceScope
          const readerLoading = !transition.readerImageReady
          transition.startClosing(true)
          ReaderThumbnailTransitionCoordinator.playReadButtonMotion(uiContext, flightDuration, false,
            (): boolean => transition.buttonCloseMorph() && transition.sourceScope === scope,
            (progress: number, time: number): void =>
              transition.paintButtonClosing(viewport, progress, 1 - time, readerLoading),
            (): void => ReaderThumbnailTransitionCoordinator.finishReadButtonMotion(uiContext, transition, motion, finish))
          return
        }
        const handoff = (delay: number, settled: () => void): void => {
          uiContext.animateTo({
            delay: delay,
            duration: flightDuration * (READER_CLOSE_TARGET_HANDOFF_END - READER_CLOSE_TARGET_HANDOFF_START),
            curve: Curve.EaseInOut,
            onFinish: settled,
          }, (): void => { transition.showCloseTargetSnapshot() })
        }
        // R73 route 80–83: the live glass rim must not emerge inside a still larger page.
        uiContext.animateTo({
          duration: flightDuration,
          curve: Curve.Friction,
          onFinish: (): void => {
            if (!live) {
              finish()
              return
            }
            // R99/R101: changing visibility inside the page fade exposed the
            // Download label before HDS drew its backdrop. Restore the real
            // button at the endpoint, outside animateTo, under the opaque page.
            transition.restoreArrivedButton()
            uiContext.postFrameCallback(new ReaderThumbnailTransitionFrameCallback((): void => {
              if (transition.sourceComponentId === targetId && transition.closeOnLiveButton() &&
                !transition.closeHandoff()) handoff(0, finish)
            }))
          },
        }, (): void => { transition.startClosing() })
        if (!live && closeTargetSnapshot !== undefined) {
          handoff(flightDuration * READER_CLOSE_TARGET_HANDOFF_START, (): void => {})
        }
      }))
    }))
    return true
  }
}
