import { EhGallery } from '../model/EhGallery'
import { image } from '@kit.ImageKit'
import { FrameCallback, UIUtils } from '@kit.ArkUI'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import {
  GalleryHeadingFlight,
  connectGalleryDetailTransition,
  GalleryDetailTransitionPhase,
} from '../state/GalleryDetailTransitionState'
import {
  connectGalleryDetailTransitionSettings,
  GalleryDetailTransitionMode,
} from '../state/GalleryDetailTransitionSettingsState'
import { connectNavStack } from '../state/NavStackHolder'
import { ListMode } from '../state/ListModeState'
import { ThemeConstants } from '../theme/ThemeConstants'

const SOURCE_CAPTURE_TIMEOUT_MS: number = 4500

class GalleryDetailCaptureFrameCallback extends FrameCallback {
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
 * Shared launcher for every gallery-card -> GalleryDetail transition surface. Pages only provide
 * the real card node id and their existing navigation action; capture, eligibility and cleanup stay
 * identical across Home, Toplist, Favorites, Search and Viewed History.
 */
export class GalleryDetailTransitionCoordinator {
  static readonly ROOT_TABS_SURFACE_ID: string = 'nexte-root-tabs-transition-surface'
  private static scopeSeed: number = 0
  private static preparationSeed: number = 0
  private static openingPreparation: number = 0

  static afterFrame(uiContext: UIContext, action: () => void): void {
    uiContext.postFrameCallback(new GalleryDetailCaptureFrameCallback(action))
  }

  static syncDetailCoverTarget(uiContext: UIContext): boolean {
    const transition = connectGalleryDetailTransition()
    if (!transition.isCoverExpand() || transition.targetCoverComponentId.length === 0) {
      return false
    }
    try {
      const rootRect = uiContext.getComponentUtils().getRectangleById('nexte-root-navigation')
      const coverRect = uiContext.getComponentUtils()
        .getRectangleById(transition.targetCoverComponentId)
      const rootWidth: number = uiContext.px2vp(rootRect.size.width)
      const rootHeight: number = uiContext.px2vp(rootRect.size.height)
      const width: number = uiContext.px2vp(coverRect.size.width)
      const height: number = uiContext.px2vp(coverRect.size.height)
      if (width <= 0 || height <= 0) {
        return transition.coverTargetReadyForRoot(rootWidth, rootHeight)
      }
      const x: number = uiContext.px2vp(coverRect.windowOffset.x - rootRect.windowOffset.x)
      const y: number = uiContext.px2vp(coverRect.windowOffset.y - rootRect.windowOffset.y)
      if (x + width <= 0 || y + height <= 0 || x >= rootWidth || y >= rootHeight) {
        transition.clearCoverTarget()
        return false
      }
      transition.setCoverTarget(
        x,
        y,
        width,
        height,
        ThemeConstants.DETAIL_COVER_RADIUS,
        rootWidth,
        rootHeight,
      )
      return true
    } catch (_error) {
      return false
    }
  }

  static sourceGeometryNeedsRefresh(uiContext: UIContext): boolean {
    const transition = connectGalleryDetailTransition()
    if (
      !transition.eligible ||
      transition.phase !== GalleryDetailTransitionPhase.OPEN ||
      transition.sourceComponentId.length === 0
    ) {
      return false
    }
    try {
      const rootRect = uiContext.getComponentUtils().getRectangleById('nexte-root-navigation')
      const rootWidth: number = uiContext.px2vp(rootRect.size.width)
      const rootHeight: number = uiContext.px2vp(rootRect.size.height)
      if (Math.abs(rootWidth - transition.rootWidth) > 0.5 ||
        Math.abs(rootHeight - transition.rootHeight) > 0.5) {
        return true
      }
      const source = uiContext.getComponentUtils().getRectangleById(transition.sourceComponentId)
      const x: number = uiContext.px2vp(source.windowOffset.x - rootRect.windowOffset.x)
      const y: number = uiContext.px2vp(source.windowOffset.y - rootRect.windowOffset.y)
      const width: number = uiContext.px2vp(source.size.width)
      const height: number = uiContext.px2vp(source.size.height)
      return width > 0 && height > 0 && (
        Math.abs(x - transition.handoffX) > 0.5 || Math.abs(y - transition.handoffY) > 0.5 ||
        Math.abs(width - transition.handoffWidth) > 0.5 || Math.abs(height - transition.handoffHeight) > 0.5
      )
    } catch (_error) {
      return false
    }
  }

  static async prepareIndependentPopSurface(uiContext: UIContext): Promise<boolean> {
    const transition = connectGalleryDetailTransition()
    const revision: number = transition.revision()
    let snapshot: image.PixelMap | undefined = undefined
    try {
      const rootRect = uiContext.getComponentUtils().getRectangleById('nexte-root-navigation')
      const rootWidth: number = uiContext.px2vp(rootRect.size.width)
      const rootHeight: number = uiContext.px2vp(rootRect.size.height)
      if (rootWidth <= 0 || rootHeight <= 0) {
        return false
      }
      // The moving heading is a sibling of navigation. Commit its ownership
      // before retaining detail pixels for a POP that rebinds the source.
      if (transition.heading.active) {
        await new Promise<void>((resolve): void => GalleryDetailTransitionCoordinator.afterFrame(uiContext, resolve))
        if (transition.revision() !== revision) return false
      }
      snapshot = await uiContext.getComponentSnapshot()
        .get('nexte-root-navigation', { waitUntilRenderFinished: true })
      if (transition.revision() !== revision ||
        !transition.prepareIndependentPopSurface(snapshot, rootWidth, rootHeight)) {
        snapshot.release().catch((_error: Error) => {})
        return false
      }
      snapshot = undefined
      return true
    } catch (error) {
      if (snapshot !== undefined) {
        snapshot.release().catch((_releaseError: Error) => {})
      }
      DiagnosticLogger.info(
        'gallery-detail-transition',
        'detail_surface_snapshot_failed',
        `gid=${transition.galleryId} error=${error}`,
      )
      return false
    }
  }

  static refreshSourceGeometryForPop(
    uiContext: UIContext,
    onComplete: (success: boolean) => void,
  ): void {
    const transition = connectGalleryDetailTransition()
    const revision: number = transition.revision()
    const current = (): boolean => transition.revision() === revision &&
      transition.phase === GalleryDetailTransitionPhase.OPEN
    const componentId: string = transition.beginSourceRecapture()
    if (componentId.length === 0) {
      onComplete(false)
      return
    }

    let rootWidth: number = 0
    let rootHeight: number = 0
    let sourceX: number = 0
    let sourceY: number = 0
    let sourceWidth: number = 0
    let sourceHeight: number = 0
    let coverX: number = 0
    let coverY: number = 0
    let coverWidth: number = 0
    let coverHeight: number = 0
    let coverSnapshot: image.PixelMap | undefined = undefined
    let sourceSurfaceX: number = 0
    let sourceSurfaceY: number = 0
    let sourceSurfaceWidth: number = 0
    let sourceSurfaceHeight: number = 0
    let currentSourceSnapshot: image.PixelMap | undefined = undefined
    let cardSnapshot: image.PixelMap | undefined = undefined

    const finishAfterHiddenFrame: (success: boolean) => void = (success: boolean): void => {
      uiContext.postFrameCallback(new GalleryDetailCaptureFrameCallback((): void => {
        onComplete(success && current())
      }))
    }
    const fail: (reason: string) => void = (reason: string): void => {
      if (coverSnapshot !== undefined) {
        coverSnapshot.release().catch((_releaseError: Error) => {})
        coverSnapshot = undefined
      }
      if (currentSourceSnapshot !== undefined) {
        currentSourceSnapshot.release().catch((_releaseError: Error) => {})
        currentSourceSnapshot = undefined
      }
      if (cardSnapshot !== undefined) {
        cardSnapshot.release().catch((_releaseError: Error) => {})
        cardSnapshot = undefined
      }
      if (current()) {
        transition.cancelSourceRecapture(componentId)
      }
      DiagnosticLogger.info(
        'gallery-detail-transition',
        'source_recapture_failed',
        `gid=${transition.galleryId} source=${componentId} reason=${reason}`,
      )
      finishAfterHiddenFrame(false)
    }
    const captureSourceSurface = async (): Promise<void> => {
      if (
        transition.independentPopSurfaceActive ||
        transition.sourceSurfaceComponentId.length === 0 ||
        currentSourceSnapshot !== undefined
      ) {
        return
      }
      try {
        const rootRect = uiContext.getComponentUtils().getRectangleById('nexte-root-navigation')
        const sourceSurfaceRect = uiContext.getComponentUtils()
          .getRectangleById(transition.sourceSurfaceComponentId)
        sourceSurfaceWidth = uiContext.px2vp(sourceSurfaceRect.size.width)
        sourceSurfaceHeight = uiContext.px2vp(sourceSurfaceRect.size.height)
        sourceSurfaceX = uiContext.px2vp(
          sourceSurfaceRect.windowOffset.x - rootRect.windowOffset.x,
        )
        sourceSurfaceY = uiContext.px2vp(
          sourceSurfaceRect.windowOffset.y - rootRect.windowOffset.y,
        )
        if (sourceSurfaceWidth > 0 && sourceSurfaceHeight > 0) {
          currentSourceSnapshot = await uiContext.getComponentSnapshot()
            .get(transition.sourceSurfaceComponentId, { waitUntilRenderFinished: true })
        }
      } catch (surfaceError) {
        DiagnosticLogger.info(
          'gallery-detail-transition',
          'source_surface_snapshot_failed',
          `gid=${transition.galleryId} source=${transition.sourceSurfaceComponentId} ` +
            `error=${surfaceError}`,
        )
      }
    }
    const completeAfterSourceHidden = async (): Promise<void> => {
      try {
        if (!current()) {
          fail('route_cancelled')
          return
        }
        await captureSourceSurface()
        if (
          !current() || cardSnapshot === undefined ||
          (!transition.independentPopSurfaceActive &&
            (currentSourceSnapshot === undefined ||
              sourceSurfaceWidth <= 0 ||
              sourceSurfaceHeight <= 0))
        ) {
          fail('missing_current_source_surface')
          return
        }
        const completed: boolean = transition.completeSourceRecapture(
          componentId,
          rootWidth,
          rootHeight,
          sourceX,
          sourceY,
          sourceWidth,
          sourceHeight,
          cardSnapshot,
          coverX,
          coverY,
          coverWidth,
          coverHeight,
          ThemeConstants.THUMB_RADIUS,
          coverSnapshot,
          currentSourceSnapshot,
          sourceSurfaceX,
          sourceSurfaceY,
          sourceSurfaceWidth,
          sourceSurfaceHeight,
        )
        if (!completed) {
          cardSnapshot.release().catch((_releaseError: Error) => {})
          if (coverSnapshot !== undefined) {
            coverSnapshot.release().catch((_releaseError: Error) => {})
          }
          if (currentSourceSnapshot !== undefined) {
            currentSourceSnapshot.release().catch((_releaseError: Error) => {})
          }
          cardSnapshot = undefined
          coverSnapshot = undefined
          currentSourceSnapshot = undefined
          finishAfterHiddenFrame(false)
          return
        }
        cardSnapshot = undefined
        coverSnapshot = undefined
        currentSourceSnapshot = undefined
        DiagnosticLogger.info(
          'gallery-detail-transition',
          'source_recaptured',
          `gid=${transition.galleryId} source=${componentId} root=${rootWidth}x${rootHeight} ` +
            `card=${sourceX},${sourceY},${sourceWidth}x${sourceHeight}`,
        )
        finishAfterHiddenFrame(true)
      } catch (error) {
        fail(`${error}`)
      }
    }
    const captureCard = async (): Promise<void> => {
      try {
        if (!current()) {
          fail('route_cancelled')
          return
        }
        // POP can reorder history while the detail route is open. Its source
        // must be measured after the real list has rebound the same key.
        if (transition.heading.active &&
          !transition.heading.measure(uiContext, transition.heading.source, false)) {
          transition.heading.active = false
          transition.heading.omit = ''
          transition.heading.ready = false
        }
        const author = transition.heading.uploader
        if (author && !author.measure(uiContext, author.source, false)) {
          transition.heading.uploader = undefined
        }
        cardSnapshot = await uiContext.getComponentSnapshot()
          .get(componentId, { waitUntilRenderFinished: true })
        let hidden: boolean = false
        if (current()) {
          UIUtils.applySync((): void => { hidden = transition.hideSourceForSurfaceCapture(componentId) })
        }
        if (!hidden) {
          fail('source_hide_before_surface_capture_failed')
          return
        }
        // The destination list is now active, but its virtualized item still needs rendered-frame
        // barriers after the source card becomes Hidden. Independent POP renders that live list
        // directly; only the legacy in-route path needs a captured source surface afterward.
        uiContext.postFrameCallback(new GalleryDetailCaptureFrameCallback((): void => {
          uiContext.postFrameCallback(new GalleryDetailCaptureFrameCallback(
            completeAfterSourceHidden,
          ))
        }))
      } catch (error) {
        fail(`${error}`)
      }
    }

    // Rendering the retained source behind the still-opaque detail page gives ComponentUtils and
    // ComponentSnapshot the actual post-rotation card. No coordinate rotation or cached portrait
    // aspect is inferred here.
    uiContext.postFrameCallback(new GalleryDetailCaptureFrameCallback(async (): Promise<void> => {
      try {
        if (!current()) {
          fail('route_cancelled')
          return
        }
        const rootRect = uiContext.getComponentUtils().getRectangleById('nexte-root-navigation')
        const sourceRect = uiContext.getComponentUtils().getRectangleById(componentId)
        rootWidth = uiContext.px2vp(rootRect.size.width)
        rootHeight = uiContext.px2vp(rootRect.size.height)
        sourceWidth = uiContext.px2vp(sourceRect.size.width)
        sourceHeight = uiContext.px2vp(sourceRect.size.height)
        sourceX = uiContext.px2vp(sourceRect.windowOffset.x - rootRect.windowOffset.x)
        sourceY = uiContext.px2vp(sourceRect.windowOffset.y - rootRect.windowOffset.y)
        if (rootWidth <= 0 || rootHeight <= 0 || sourceWidth <= 0 || sourceHeight <= 0 ||
          sourceX >= rootWidth || sourceY >= rootHeight ||
          sourceX + sourceWidth <= 0 || sourceY + sourceHeight <= 0) {
          fail('invalid_current_geometry')
          return
        }

        if (transition.isCoverExpand()) {
          if (transition.sourceCoverComponentId.length === 0) {
            fail('missing_source_cover_id')
            return
          }
          const coverRect = uiContext.getComponentUtils()
            .getRectangleById(transition.sourceCoverComponentId)
          coverWidth = uiContext.px2vp(coverRect.size.width)
          coverHeight = uiContext.px2vp(coverRect.size.height)
          coverX = uiContext.px2vp(coverRect.windowOffset.x - rootRect.windowOffset.x)
          coverY = uiContext.px2vp(coverRect.windowOffset.y - rootRect.windowOffset.y)
          if (coverWidth <= 0 || coverHeight <= 0) {
            fail('invalid_current_cover_geometry')
            return
          }
          coverSnapshot = await uiContext.getComponentSnapshot()
            .get(transition.sourceCoverComponentId, { waitUntilRenderFinished: true })
        }

        if (transition.isCoverExpand() && transition.preserveSourceCoverBackground) {
          uiContext.postFrameCallback(new GalleryDetailCaptureFrameCallback((): void => {
            uiContext.postFrameCallback(new GalleryDetailCaptureFrameCallback((): void => {
              if (!current()) {
                fail('route_cancelled')
                return
              }
              UIUtils.applySync((): void => { transition.hideSourceCoverForRecapture() })
              uiContext.postFrameCallback(new GalleryDetailCaptureFrameCallback(captureCard))
            }))
          }))
          return
        }
        // A retained list item can expose cached image/tag render groups one frame before ordinary
        // Text and Symbol children. Capture both the card and its current list surface only after two
        // further rendered-frame boundaries; this is a paint barrier, not a millisecond delay.
        uiContext.postFrameCallback(new GalleryDetailCaptureFrameCallback((): void => {
          uiContext.postFrameCallback(new GalleryDetailCaptureFrameCallback(captureCard))
        }))
      } catch (error) {
        fail(`${error}`)
      }
    }))
  }

  static finishPostPopHandoff(
    uiContext: UIContext,
    onComplete: () => void,
  ): boolean {
    const transition = connectGalleryDetailTransition()
    if (!transition.beginPostPopHandoff()) {
      return false
    }
    uiContext.postFrameCallback(new GalleryDetailCaptureFrameCallback((): void => {
      if (!transition.postPopHandoffActive()) {
        return
      }
      uiContext.postFrameCallback(new GalleryDetailCaptureFrameCallback((): void => {
        if (transition.postPopHandoffActive()) {
          onComplete()
        }
      }))
    }))
    return true
  }

  static finishNavigationBeforeIndependentPop(
    uiContext: UIContext,
    finishNavigation: () => void,
    onSourceReady: () => void,
  ): void {
    const transition = connectGalleryDetailTransition()
    // First render the opaque detail snapshot above Navigation. Only then finish POP so the real source
    // route and its HDS chrome can become active underneath without exposing an intermediate frame.
    uiContext.postFrameCallback(new GalleryDetailCaptureFrameCallback((): void => {
      if (!transition.independentPopSurfaceVisible()) {
        return
      }
      finishNavigation()
      // HDS applies the destination route and its title/tab chrome on rendered-frame boundaries. Wait
      // for two such boundaries before shrinking the snapshot; no visual millisecond delay is inferred.
      uiContext.postFrameCallback(new GalleryDetailCaptureFrameCallback((): void => {
        uiContext.postFrameCallback(new GalleryDetailCaptureFrameCallback((): void => {
          if (transition.independentPopSurfaceVisible()) {
            onSourceReady()
          }
        }))
      }))
    }))
  }

  static allocateScope(owner: string): string {
    GalleryDetailTransitionCoordinator.scopeSeed += 1
    return `gallery-list-${owner}-${GalleryDetailTransitionCoordinator.scopeSeed}`
  }

  static sourceId(scope: string, mode: string, galleryId: string): string {
    return `${scope}-${mode}-${galleryId}`
  }

  static sourceCoverId(scope: string, mode: string, galleryId: string): string {
    return `${GalleryDetailTransitionCoordinator.sourceId(scope, mode, galleryId)}-cover`
  }

  static sourceSurfaceId(scope: string, mode: string): string {
    return `${scope}-${mode}-surface`
  }

  static async open(
    uiContext: UIContext,
    componentId: string,
    galleryId: string,
    openDetail: () => void,
    sourceCoverComponentId: string = '',
    coverUrl: string = '',
    sourceSurfaceComponentId: string = '',
    sourceRadius: number = ThemeConstants.RADIUS_CARD,
    sourceCurrent: () => boolean = (): boolean => true,
    gallery?: EhGallery,
    sourceMode: string = '',
  ): Promise<void> {
    if (GalleryDetailTransitionCoordinator.openingPreparation !== 0) {
      return
    }
    const navStack = connectNavStack()
    const transition = connectGalleryDetailTransition()
    const selectedMode: string = connectGalleryDetailTransitionSettings().mode
    if (selectedMode === GalleryDetailTransitionMode.SYSTEM || navStack.isSplitMode ||
      !transition.beginRouteContext()) {
      openDetail()
      return
    }

    const preparation: number = ++GalleryDetailTransitionCoordinator.preparationSeed
    GalleryDetailTransitionCoordinator.openingPreparation = preparation
    const revision: number = transition.revision()
    const navigationRevision: number = navStack.navigationRevision
    const ownsPreparation = (): boolean => transition.revision() === revision &&
      GalleryDetailTransitionCoordinator.openingPreparation === preparation
    const sourceIsCurrent = (): boolean => navStack.navigationRevision === navigationRevision && sourceCurrent()
    const current = (): boolean => ownsPreparation() && sourceIsCurrent() && !navStack.isSplitMode
    const snapshot = uiContext.getComponentSnapshot()
    const frame = (): Promise<void> => new Promise<void>((resolve): void => {
      GalleryDetailTransitionCoordinator.afterFrame(uiContext, resolve)
    })
    const fallback = (): void => {
      if (!ownsPreparation()) {
        return
      }
      UIUtils.applySync((): void => { transition.finishRouteContext() })
      GalleryDetailTransitionCoordinator.openingPreparation = 0
      if (sourceIsCurrent()) {
        openDetail()
      }
    }
    const timeout: number = setTimeout(fallback, SOURCE_CAPTURE_TIMEOUT_MS)
    let card: image.PixelMap | undefined = undefined
    let cover: image.PixelMap | undefined = undefined
    let source: image.PixelMap | undefined = undefined

    try {
      const geometry = uiContext.getComponentUtils()
      const root = geometry.getRectangleById('nexte-root-navigation')
      const rect = geometry.getRectangleById(componentId)
      const rootWidth: number = uiContext.px2vp(root.size.width)
      const rootHeight: number = uiContext.px2vp(root.size.height)
      const width: number = uiContext.px2vp(rect.size.width)
      const height: number = uiContext.px2vp(rect.size.height)
      const x: number = uiContext.px2vp(rect.windowOffset.x - root.windowOffset.x)
      const y: number = uiContext.px2vp(rect.windowOffset.y - root.windowOffset.y)
      if (rootWidth <= 0 || rootHeight <= 0 || width <= 0 || height <= 0) {
        fallback()
        return
      }

      // An empty URL has no cached foreground. Keep the placeholder and error glyph
      // together via the same whole-card fallback as an unavailable cover snapshot.
      let mode: string = selectedMode === GalleryDetailTransitionMode.COVER_EXPAND && coverUrl.length === 0
        ? GalleryDetailTransitionMode.SEAMLESS : selectedMode
      let coverX: number = x
      let coverY: number = y
      let coverWidth: number = width
      let coverHeight: number = height
      let preserveBackground: boolean = false
      let coverSnapshot: Promise<image.PixelMap> | undefined = undefined
      if (mode === GalleryDetailTransitionMode.COVER_EXPAND) {
        try {
          const coverRect = geometry.getRectangleById(sourceCoverComponentId)
          coverWidth = uiContext.px2vp(coverRect.size.width)
          coverHeight = uiContext.px2vp(coverRect.size.height)
          coverX = uiContext.px2vp(coverRect.windowOffset.x - root.windowOffset.x)
          coverY = uiContext.px2vp(coverRect.windowOffset.y - root.windowOffset.y)
          if (coverWidth <= 0 || coverHeight <= 0) {
            throw new Error('cover_not_rendered')
          }
          coverSnapshot = snapshot.get(sourceCoverComponentId, { waitUntilRenderFinished: true })
          try {
            const background = geometry.getRectangleById(`${sourceCoverComponentId}-background`)
            preserveBackground = background.size.width > 0 && background.size.height > 0
          } catch {
            // A cover without a separate letterbox layer uses the card remainder.
          }
        } catch {
          mode = GalleryDetailTransitionMode.SEAMLESS
          coverSnapshot = undefined
        }
      }
      const cardSnapshot: Promise<image.PixelMap> = snapshot.get(componentId, { waitUntilRenderFinished: true })
      if (coverSnapshot !== undefined) {
        try {
          cover = await coverSnapshot
        } catch {
          mode = GalleryDetailTransitionMode.SEAMLESS
          cover = undefined
        }
      }
      card = await cardSnapshot
      if (!current()) {
        fallback()
        return
      }
      const heading = transition.heading
      heading.mode = sourceMode
      // Rotation can leave a transparent row caption mounted with a valid wall
      // rectangle. The wall owns only the cover, even before that Text unmounts.
      if (sourceMode !== ListMode.COVER_WALL && gallery && gallery.gid === galleryId && gallery.title().length > 0 &&
        sourceCoverComponentId.length > 0 && heading.measure(uiContext, sourceCoverComponentId + '-heading', false)) {
        heading.source = sourceCoverComponentId + '-heading'
        if (sourceMode === 'waterfall') heading.meta = gallery
        heading.text = gallery.title()
        heading.wrapped = heading.sourceLines(uiContext)
        heading.english = gallery.englishTitle
        heading.japanese = gallery.japaneseTitle
        const name = gallery.displayUploader()
        const id = sourceCoverComponentId + '-uploader'
        if (name && (sourceMode === 'simpleList' || sourceMode === 'list')) {
          const author = new GalleryHeadingFlight()
          if (author.measure(uiContext, id, false)) {
            author.source = id
            author.mode = sourceMode
            author.text = name
            heading.uploader = author
          }
        }
      }
      const capturedCard: image.PixelMap = card
      UIUtils.applySync((): void => {
        heading.omit = heading.source
        transition.beginSourceHandoff(mode, componentId, sourceCoverComponentId, sourceSurfaceComponentId,
          preserveBackground, `${componentId}-detail-cover`, x, y, width, height, capturedCard, coverX, coverY,
          coverWidth, coverHeight, ThemeConstants.THUMB_RADIUS, cover, coverUrl)
      })
      card = undefined
      cover = undefined
      if (preserveBackground || heading.omit.length > 0) {
        let replacement: image.PixelMap | undefined = undefined
        try {
          // The first retained bitmap still owns the title. The replacement must be
          // sampled after the live Text has relinquished it, not in the same transaction.
          await frame()
          if (!current()) {
            fallback()
            return
          }
          replacement = await snapshot.get(componentId, { waitUntilRenderFinished: true })
        } catch {
          // The original card remains available to protect the handoff.
        }
        if (!current()) {
          replacement?.release().catch((_error: Error) => {})
          fallback()
          return
        }
        UIUtils.applySync((): void => {
          transition.completePreservedSourceCardSnapshot(componentId, replacement)
        })
      }

      await frame()
      if (!current()) {
        fallback()
        return
      }
      source = await snapshot.get('nexte-root-navigation', { waitUntilRenderFinished: true })
      if (!current()) {
        fallback()
        return
      }
      const currentRoot = geometry.getRectangleById('nexte-root-navigation')
      const currentCard = geometry.getRectangleById(componentId)
      if (root.size.width !== currentRoot.size.width || root.size.height !== currentRoot.size.height ||
        rect.windowOffset.x !== currentCard.windowOffset.x || rect.windowOffset.y !== currentCard.windowOffset.y ||
        rect.size.width !== currentCard.size.width || rect.size.height !== currentCard.size.height) {
        fallback()
        return
      }
      const capturedSource: image.PixelMap = source
      UIUtils.applySync((): void => {
        transition.prepare(galleryId,
          Math.max(0.08, Math.min(1, width / rootWidth)), Math.max(0.08, Math.min(1, height / rootHeight)),
          x + width / 2 - rootWidth / 2, y + height / 2 - rootHeight / 2, sourceRadius, rootWidth, rootHeight,
          capturedSource)
      })
      source = undefined
      GalleryDetailTransitionCoordinator.openingPreparation = 0
      openDetail()
      setTimeout((): void => {
        if (transition.revision() === revision && transition.phase === GalleryDetailTransitionPhase.OPENING &&
          transition.routeDestinationId.length === 0) {
          transition.finishRouteContext()
        }
      }, SOURCE_CAPTURE_TIMEOUT_MS)
    } catch (error) {
      DiagnosticLogger.info('gallery-detail-transition', 'snapshot_failed', `gid=${galleryId} error=${error}`)
      fallback()
    } finally {
      clearTimeout(timeout)
      card?.release().catch((_error: Error) => {})
      cover?.release().catch((_error: Error) => {})
      source?.release().catch((_error: Error) => {})
      if (GalleryDetailTransitionCoordinator.openingPreparation === preparation) {
        GalleryDetailTransitionCoordinator.openingPreparation = 0
      }
    }
  }
}
