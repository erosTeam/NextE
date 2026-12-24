import { AppStorageV2 } from '@kit.ArkUI'
import { image } from '@kit.ImageKit'
import { EhGalleryImage } from '../model/EhGalleryImage'
import { readButtonMotionPose, ReadButtonMotionPose, ReadButtonMotionRect } from '../navigation/ReadButtonMotionPose'

export enum ReaderThumbnailTransitionPhase {
  IDLE = 'idle',
  WAITING_READER = 'waitingReader',
  OPENING = 'opening',
  OPEN_PROXY_HANDOFF = 'openProxyHandoff',
  WAITING_READER_CONTENT = 'waitingReaderContent',
  OPEN_HANDOFF = 'openHandoff',
  REVERSING_OPEN = 'reversingOpen',
  OPEN = 'open',
  PREPARING_CLOSE = 'preparingClose',
  CLOSING = 'closing',
  CLOSE_HANDOFF = 'closeHandoff',
}

/** Runtime-only shared-element state for a preview thumbnail <-> Reader handoff. */
@ObservedV2
export class ReaderThumbnailTransitionState {
  @Trace phase: ReaderThumbnailTransitionPhase = ReaderThumbnailTransitionPhase.IDLE
  @Trace sourceScope: string = ''
  @Trace sourceComponentId: string = ''
  @Trace galleryId: string = ''
  @Trace currentIndex: number = 0
  @Trace image: EhGalleryImage = new EhGalleryImage()
  @Trace rootWidth: number = 0
  @Trace rootHeight: number = 0
  @Trace sourceX: number = 0
  @Trace sourceY: number = 0
  @Trace sourceWidth: number = 0
  @Trace sourceHeight: number = 0
  @Trace sourceRadius: number = 0
  @Trace proxyX: number = 0
  @Trace proxyY: number = 0
  @Trace proxyWidth: number = 0
  @Trace proxyHeight: number = 0
  @Trace proxyRadius: number | BorderRadiuses = 0
  @Trace overlayOpacity: number = 1
  @Trace backdropOpacity: number = 1
  @Trace openingProxyOpacity: number = 1
  @Trace openingReaderImageOpacity: number = 1
  @Trace closeTargetSnapshotOpacity: number = 0
  @Trace private buttonArrived: boolean = false
  @Trace private buttonInkHandedOff: boolean = false
  @Trace buttonPlateOpacity: number = 1
  @Trace buttonArtworkOpacity: number = 1
  @Trace readerImageReady: boolean = false
  @Trace presentationEpoch: number = 0
  @Trace presentationGalleryId: string = ''
  @Trace readerSnapshotAspectRatio: number = 1
  // Direct visible sources (detail read button, completed download card) are fixed nodes instead
  // of page-indexed thumbnails. An empty kind keeps the thumbnail path byte-for-byte unchanged.
  @Trace directSurfaceKind: string = ''
  @Trace directTint: ResourceColor = Color.Transparent
  @Trace directLabelWidth: number = 0
  @Trace directLabelHeight: number = 0
  // HDS capsule wrappers include transparent activity padding around the visible pill.
  @Trace directGeometryInset: number = 0
  directLabelComponentId: string = ''
  buttonTravel: number = 0
  buttonOpeningShowsLoading: boolean = false
  buttonCornerProgress: number = 0
  closeButtonArtwork: image.PixelMap | undefined = undefined
  @Trace cardScale: number = 1
  @Trace cardOffsetX: number = 0
  @Trace cardOffsetY: number = 0
  @Trace liveCardPage: boolean = false
  private pendingDirectFlight: (() => void) | undefined = undefined
  directMaterial: image.PixelMap | undefined = undefined
  sourceSnapshot: image.PixelMap | undefined = undefined
  openingReverseSnapshot: image.PixelMap | undefined = undefined
  closeTargetSnapshot: image.PixelMap | undefined = undefined
  readerSnapshot: image.PixelMap | undefined = undefined
  private closeTargetX: number = 0
  private closeTargetY: number = 0
  private closeTargetWidth: number = 0
  private closeTargetHeight: number = 0
  private closeTargetRadius: number = 0
  private openTargetX: number = 0
  private openTargetY: number = 0
  private openTargetWidth: number = 0
  private openTargetHeight: number = 0
  private openTargetRadius: number | BorderRadiuses = 0
  private fullyVisibleSourceIds: Set<string> = new Set<string>()
  private rootCloseProxy: boolean = false

  active(): boolean {
    return this.phase !== ReaderThumbnailTransitionPhase.IDLE
  }

  waitingReader(): boolean {
    return this.phase === ReaderThumbnailTransitionPhase.WAITING_READER
  }

  opening(): boolean {
    return this.phase === ReaderThumbnailTransitionPhase.OPENING
  }

  opened(): boolean {
    return this.phase === ReaderThumbnailTransitionPhase.OPEN
  }

  normalCloseReadyFor(galleryId: string): boolean {
    return galleryId.length > 0 &&
      this.galleryId === galleryId &&
      this.sourceScope.length > 0 &&
      (this.directSurfaceKind.length > 0 ||
        this.fullyVisibleSourceIds.has(`${this.sourceScope}-page-${this.currentIndex}`)) &&
      this.phase === ReaderThumbnailTransitionPhase.OPEN
  }

  isDirectSurface(): boolean {
    return this.directSurfaceKind.length > 0
  }

  /**
   * The live node that owns the return rectangle. Page-indexed thumbnails resolve through the
   * scope; a direct source measures its own visible button or card at close time.
   */
  closeTargetComponentId(): string {
    return this.directSurfaceKind.length > 0
      ? this.sourceComponentId
      : `${this.sourceScope}-page-${this.currentIndex}`
  }

  /** A direct source can be present and unobstructed on its own page; no list-style visibility report exists. */
  closeAllowedFor(galleryId: string): boolean {
    if (this.directSurfaceKind.length > 0) {
      return galleryId.length > 0 && this.galleryId === galleryId &&
        this.sourceComponentId.length > 0 && this.phase === ReaderThumbnailTransitionPhase.OPEN
    }
    return this.normalCloseReadyFor(galleryId)
  }

  directLabelScaleX(): number {
    return this.directLabelWidth > 0 ? Math.min(3, this.proxyWidth / this.directLabelWidth) : 1
  }

  directLabelScaleY(): number {
    const scaleX = this.directLabelScaleX()
    return this.directLabelHeight > 0
      ? Math.min(scaleX * 1.3, this.proxyHeight / this.directLabelHeight)
      : 1
  }

  buttonArtworkScaleX(): number {
    return this.sourceWidth > 0 ? Math.min(3, this.proxyWidth / this.sourceWidth) : 1
  }

  buttonArtworkScaleY(): number {
    return this.sourceHeight > 0
      ? Math.min(this.buttonArtworkScaleX() * 1.3, this.proxyHeight / this.sourceHeight) : 1
  }

  /**
   * A retained List/Grid child may stay mounted after ancestor clipping moves
   * it outside the viewport. Normal close flights require a completely visible
   * landing surface; immediate opening reversal keeps using click-time geometry.
   */
  reportSourceVisibility(componentId: string, fullyVisible: boolean): void {
    if (componentId.length === 0) {
      return
    }
    if (fullyVisible) {
      this.fullyVisibleSourceIds.add(componentId)
    } else {
      this.fullyVisibleSourceIds.delete(componentId)
    }
  }

  openingHandoff(): boolean {
    return this.phase === ReaderThumbnailTransitionPhase.OPEN_HANDOFF
  }

  waitingReaderContent(): boolean {
    return this.phase === ReaderThumbnailTransitionPhase.WAITING_READER_CONTENT
  }

  openingProxyHandoff(): boolean {
    return this.phase === ReaderThumbnailTransitionPhase.OPEN_PROXY_HANDOFF
  }

  readerOpeningProxyVisible(): boolean {
    return this.directSurfaceKind.length === 0 && (this.phase === ReaderThumbnailTransitionPhase.OPEN_PROXY_HANDOFF ||
      this.phase === ReaderThumbnailTransitionPhase.WAITING_READER_CONTENT ||
      this.phase === ReaderThumbnailTransitionPhase.OPEN_HANDOFF)
  }

  openingCanReverse(): boolean {
    return this.phase === ReaderThumbnailTransitionPhase.OPENING ||
      this.phase === ReaderThumbnailTransitionPhase.OPEN_PROXY_HANDOFF ||
      this.phase === ReaderThumbnailTransitionPhase.WAITING_READER_CONTENT ||
      this.phase === ReaderThumbnailTransitionPhase.OPEN_HANDOFF
  }

  openingReverse(): boolean {
    return this.phase === ReaderThumbnailTransitionPhase.REVERSING_OPEN
  }

  targetVisible(): boolean {
    return this.phase === ReaderThumbnailTransitionPhase.OPENING ||
      this.phase === ReaderThumbnailTransitionPhase.OPEN_PROXY_HANDOFF ||
      this.phase === ReaderThumbnailTransitionPhase.REVERSING_OPEN
  }

  rootProxyVisible(): boolean {
    // The Reader placeholder is already mounted at OPEN_PROXY_HANDOFF. After
    // that frame, it owns waiting pixels below loading/chrome, as in Legacy.
    // Root ownership of the independent return proxy is unchanged.
    // A direct source has no page-shaped thumbnail placeholder inside Reader; keep the root
    // proxy above the loading canvas until the first real Reader frame is observed, then fade it.
    // HDS glass is translucent. Once sourceHidden() releases the real
    // button, a second snapshot over it doubles the glyphs and tint.
    if ((this.buttonArrived && this.directSurfaceKind === 'button') ||
      this.buttonWindowComposed() || this.buttonCloseMorph() ||
      (this.materialButtonClip() && this.closeHandoff())) return false
    return this.targetVisible() || (this.rootCloseProxy && this.closingProxyVisible()) ||
      (this.directSurfaceKind.length > 0 &&
        (this.phase === ReaderThumbnailTransitionPhase.WAITING_READER_CONTENT ||
          this.phase === ReaderThumbnailTransitionPhase.OPEN_HANDOFF))
  }

  closeProxyOwnedByRoot(): boolean {
    return this.rootCloseProxy
  }

  closingProxyVisible(): boolean {
    return this.phase === ReaderThumbnailTransitionPhase.PREPARING_CLOSE ||
      this.phase === ReaderThumbnailTransitionPhase.CLOSING ||
      this.phase === ReaderThumbnailTransitionPhase.CLOSE_HANDOFF
  }

  closeHandoff(): boolean {
    return this.phase === ReaderThumbnailTransitionPhase.CLOSE_HANDOFF
  }

  // A snapshot omits the native glass rim. With a page to fade out above
  // the measured button, use the real glass only once the page reaches it.
  closeOnLiveButton(): boolean {
    return this.buttonCloseMorph() || (this.closingProxyVisible() && this.rootCloseProxy &&
      this.materialButtonClip() && this.readerSnapshot !== undefined && this.closeTargetSnapshot !== undefined)
  }

  buttonCloseMorph(): boolean {
    return this.closingProxyVisible() && this.rootCloseProxy && this.directSurfaceKind === 'button' &&
      this.closeButtonArtwork !== undefined
  }

  buttonWindowComposed(): boolean {
    if (this.buttonArrived && this.directGeometryInset <= 0) return false
    return this.directSurfaceKind === 'button' && (this.targetVisible() ||
      (this.buttonCloseMorph() && !this.closeHandoff()) ||
      this.phase === ReaderThumbnailTransitionPhase.WAITING_READER_CONTENT ||
      this.phase === ReaderThumbnailTransitionPhase.OPEN_HANDOFF)
  }

  buttonArtworkVisible(): boolean {
    return !this.buttonArrived || this.directGeometryInset > 0
  }

  sourceButtonInkHidden(labelId: string): boolean {
    return this.buttonArrived && this.directGeometryInset > 0 && !this.buttonInkHandedOff &&
      this.directLabelComponentId === labelId && labelId.length > 0 && this.buttonWindowComposed()
  }

  sourceHidden(componentId: string): boolean {
    // R96: while the page is still approaching, the button can lie outside its bounds.
    if (componentId === this.sourceComponentId && this.buttonArrived) return false
    return componentId.length > 0 && componentId === this.sourceComponentId &&
      (this.phase === ReaderThumbnailTransitionPhase.OPENING ||
        this.phase === ReaderThumbnailTransitionPhase.OPEN_PROXY_HANDOFF ||
        this.phase === ReaderThumbnailTransitionPhase.WAITING_READER_CONTENT ||
        this.phase === ReaderThumbnailTransitionPhase.OPEN_HANDOFF ||
        this.phase === ReaderThumbnailTransitionPhase.REVERSING_OPEN ||
        this.phase === ReaderThumbnailTransitionPhase.PREPARING_CLOSE ||
        this.phase === ReaderThumbnailTransitionPhase.CLOSING)
  }

  presentationSettledFor(galleryId: string): boolean {
    return galleryId.length > 0 && this.presentationGalleryId === galleryId
  }

  markPresentationSettled(galleryId: string): boolean {
    if (galleryId.length === 0 || this.presentationSettledFor(galleryId)) {
      return false
    }
    this.presentationGalleryId = galleryId
    this.presentationEpoch += 1
    return true
  }

  readerImageHidden(page: number): boolean {
    return page > 0 && page === this.image.page &&
      (this.phase === ReaderThumbnailTransitionPhase.OPENING ||
        this.phase === ReaderThumbnailTransitionPhase.OPEN_PROXY_HANDOFF ||
        this.phase === ReaderThumbnailTransitionPhase.WAITING_READER_CONTENT ||
        this.phase === ReaderThumbnailTransitionPhase.REVERSING_OPEN)
  }

  readerImageOpacity(page: number): number {
    if (page <= 0 || page !== this.image.page) {
      return 1
    }
    if (this.liveCardPage && this.openingCanReverse()) return 1
    // The composed button window owns the fade. Hiding the leaf separately
    // would reveal the empty canvas during entry or an interrupted return.
    if (this.buttonWindowComposed()) return 1
    if (this.rootCloseProxy && (this.phase === ReaderThumbnailTransitionPhase.WAITING_READER_CONTENT ||
      this.phase === ReaderThumbnailTransitionPhase.OPEN_HANDOFF)) {
      // ReaderEntryTransition still hides the selected part until its decode
      // and exact-page guards commit reveal. The root proxy covers it while
      // the fully opaque native image has a chance to paint underneath.
      return 1
    }
    if (this.phase === ReaderThumbnailTransitionPhase.OPEN_HANDOFF) {
      return this.openingReaderImageOpacity
    }
    return this.readerImageHidden(page) ? 0 : 1
  }

  /**
   * The shared Reader has no close-proxy host of its own. Once the root proxy
   * has been prepared, its captured pixels are the only permitted Reader-body
   * owner until the target thumbnail receives the close handoff. Keep the
   * route mounted for its close callback and its canvas for the backdrop fade;
   * only controls and live Reader content yield here.
   */
  readerBodyOpacity(): number {
    return this.rootCloseProxy && this.closingProxyVisible() && !this.buttonWindowComposed() ? 0 : 1
  }

  private imageRatio(image: EhGalleryImage): number {
    if (image.thumbWidth > 0 && image.thumbHeight > 0) {
      return image.thumbWidth / image.thumbHeight
    }
    return this.rootHeight > 0 ? this.rootWidth / this.rootHeight : 1
  }

  private prepareFullscreenProxy(
    image: EhGalleryImage,
    requestedRatio: number = 0,
    availableWidth: number = 0,
    availableHeight: number = 0,
  ): void {
    const ratio: number = requestedRatio > 0 ? requestedRatio : this.imageRatio(image)
    const proxyHostWidth: number = availableWidth > 0 ? availableWidth : this.rootWidth
    const proxyHostHeight: number = availableHeight > 0 ? availableHeight : this.rootHeight
    const rootRatio: number = proxyHostHeight > 0
      ? proxyHostWidth / proxyHostHeight
      : ratio
    this.proxyWidth = rootRatio > ratio
      ? proxyHostHeight * ratio
      : proxyHostWidth
    this.proxyHeight = ratio > 0 ? this.proxyWidth / ratio : proxyHostHeight
    this.proxyX = (proxyHostWidth - this.proxyWidth) / 2
    this.proxyY = (proxyHostHeight - this.proxyHeight) / 2
    this.proxyRadius = 0
  }

  arm(
    sourceScope: string,
    sourceComponentId: string,
    galleryId: string,
    index: number,
    image: EhGalleryImage,
    rootWidth: number,
    rootHeight: number,
    sourceX: number,
    sourceY: number,
    sourceWidth: number,
    sourceHeight: number,
    sourceRadius: number,
    sourceSnapshot: image.PixelMap,
  ): void {
    this.rootCloseProxy = false
    this.sourceScope = sourceScope
    this.sourceComponentId = sourceComponentId
    this.galleryId = galleryId
    this.currentIndex = index
    this.image = image.copy()
    this.rootWidth = rootWidth
    this.rootHeight = rootHeight
    this.sourceX = sourceX
    this.sourceY = sourceY
    this.sourceWidth = sourceWidth
    this.sourceHeight = sourceHeight
    this.sourceRadius = sourceRadius
    this.sourceSnapshot = sourceSnapshot
    this.prepareFullscreenProxy(image)
    this.openTargetX = this.proxyX
    this.openTargetY = this.proxyY
    this.openTargetWidth = this.proxyWidth
    this.openTargetHeight = this.proxyHeight
    this.openTargetRadius = this.proxyRadius
    this.proxyX = sourceX
    this.proxyY = sourceY
    this.proxyWidth = sourceWidth
    this.proxyHeight = sourceHeight
    this.proxyRadius = sourceRadius
    this.overlayOpacity = 0
    this.backdropOpacity = 1
    this.openingProxyOpacity = 1
    this.openingReaderImageOpacity = 0
    this.buttonArrived = false
    this.closeTargetSnapshotOpacity = 0
    this.readerImageReady = false
    this.phase = ReaderThumbnailTransitionPhase.WAITING_READER
  }

  /** Shared Reader owns its forward flight; retain only the live return-target family. */
  armReturn(
    sourceScope: string,
    sourceComponentId: string,
    galleryId: string,
    index: number,
    image: EhGalleryImage,
    rootWidth: number,
    rootHeight: number,
  ): void {
    this.rootCloseProxy = true
    this.sourceScope = sourceScope
    this.sourceComponentId = sourceComponentId
    this.galleryId = galleryId
    this.currentIndex = index
    this.image = image.copy()
    this.rootWidth = rootWidth
    this.rootHeight = rootHeight
    this.overlayOpacity = 1
    this.backdropOpacity = 1
    this.openingProxyOpacity = 1
    this.openingReaderImageOpacity = 1
    this.buttonArrived = false
    this.closeTargetSnapshotOpacity = 0
    this.readerImageReady = false
    this.phase = ReaderThumbnailTransitionPhase.OPEN
  }

  /**
   * Arms an opening whose visible source is a fixed button or card rather than a page thumbnail.
   * The proxy window expands from the measured source to the full reader viewport and stays the
   * only owner until the reader reports its first real page.
   */
  armDirect(
    sourceScope: string,
    sourceComponentId: string,
    kind: string,
    tint: ResourceColor,
    galleryId: string,
    index: number,
    image: EhGalleryImage,
    rootWidth: number,
    rootHeight: number,
    sourceX: number,
    sourceY: number,
    sourceWidth: number,
    sourceHeight: number,
    sourceRadius: number,
    sourceSnapshot: image.PixelMap,
    geometryInset: number,
    labelWidth: number,
    labelHeight: number,
  ): void {
    this.rootCloseProxy = false
    this.directSurfaceKind = kind
    this.directTint = tint
    this.directLabelWidth = labelWidth
    this.directLabelHeight = labelHeight
    this.directGeometryInset = geometryInset
    this.sourceScope = sourceScope
    this.sourceComponentId = sourceComponentId
    this.galleryId = galleryId
    this.currentIndex = index
    this.image = image.copy()
    this.rootWidth = rootWidth
    this.rootHeight = rootHeight
    this.sourceX = sourceX
    this.sourceY = sourceY
    this.sourceWidth = sourceWidth
    this.sourceHeight = sourceHeight
    this.sourceRadius = sourceRadius
    this.sourceSnapshot = sourceSnapshot
    this.openTargetX = 0
    this.openTargetY = 0
    this.openTargetWidth = rootWidth
    this.openTargetHeight = rootHeight
    this.openTargetRadius = 0
    this.proxyX = sourceX
    this.proxyY = sourceY
    this.proxyWidth = sourceWidth
    this.proxyHeight = sourceHeight
    this.proxyRadius = sourceRadius
    this.overlayOpacity = 0
    this.backdropOpacity = 1
    this.openingProxyOpacity = 1
    this.openingReaderImageOpacity = 0
    this.buttonArrived = false
    this.closeTargetSnapshotOpacity = 0
    this.readerImageReady = false
    this.phase = ReaderThumbnailTransitionPhase.WAITING_READER
  }

  /**
   * The shared reader has no local close-proxy host of its own, so the root
   * navigation owns the return flight for a session claimed this way. Legacy
   * Reader keeps the local ownership that arm() establishes.
   */
  adoptRootCloseProxy(): void {
    this.rootCloseProxy = true
  }

  updateRootSize(width: number, height: number): void {
    if (width > 0 && height > 0) {
      this.rootWidth = width
      this.rootHeight = height
    }
  }

  // Direct downloads also have a real, measured cover. Only the button
  // needs HDS material. Both routes must keep the live page inside the flight.
  directReaderClip(): boolean {
    return this.buttonWindowComposed() || this.materialButtonClip() ||
      (this.directSurfaceKind === 'button' && this.waitingReader()) || (this.directSurfaceKind === 'card' &&
      (this.waitingReader() || this.targetVisible() || this.closingProxyVisible()))
  }

  materialButtonClip(): boolean {
    return this.directSurfaceKind === 'button' && this.directGeometryInset > 0 &&
      this.directLabelWidth > 0 && this.directLabelHeight > 0 &&
      (this.waitingReader() || this.targetVisible() || this.closingProxyVisible())
  }

  // Keep the original button in place while the live route decodes under its clip.
  // A slow or failed request must still expose Reader's own loading and retry UI.
  scheduleOpeningFlight(begin: () => void, budget: number): void {
    if (!this.directReaderClip() || this.readerImageReady || budget <= 0) {
      begin()
      return
    }
    const release = (): void => {
      if (this.pendingDirectFlight !== release) return
      this.pendingDirectFlight = undefined
      if (this.opening()) begin()
    }
    this.pendingDirectFlight = release
    setTimeout(release, budget)
  }

  // A task cover and its first page can contain identical print at different
  // scales. Fit the painted reader leaf to the source, then animate that one
  // live page to its own geometry. Never blend two sizes of the same text.
  fitCardPage(x: number, y: number, width: number, height: number): void {
    if (this.directSurfaceKind !== 'card' || this.liveCardPage ||
      !(this.waitingReader() || this.opening()) || this.proxyWidth !== this.sourceWidth ||
      !Number.isFinite(x + y + width + height) || width <= 0 || height <= 0) return
    this.cardScale = Math.max(this.sourceWidth / width, this.sourceHeight / height)
    this.cardOffsetX = this.sourceWidth / 2 - (x + width / 2) * this.cardScale
    this.cardOffsetY = this.sourceHeight / 2 - (y + height / 2) * this.cardScale
    this.liveCardPage = true
  }

  takeCardPage(): void {
    if (!this.liveCardPage || !this.readerImageReady) return
    this.overlayOpacity = 1
    this.openingProxyOpacity = 0
  }

  prepareOpening(): void {
    // Change ownership outside animateTo. The real thumbnail stops painting while the root proxy is
    // still at the identical source rectangle, so the source itself can never fade under the flight.
    this.phase = ReaderThumbnailTransitionPhase.OPENING
  }

  startOpeningFlight(): void {
    this.cardScale = 1
    this.cardOffsetX = 0
    this.cardOffsetY = 0
    this.overlayOpacity = 1
    this.proxyX = this.openTargetX
    this.proxyY = this.openTargetY
    this.proxyWidth = this.openTargetWidth
    this.proxyHeight = this.openTargetHeight
    this.proxyRadius = this.openTargetRadius
  }

  setButtonScreenRadius(radius: number | BorderRadiuses): void {
    this.openTargetRadius = radius
  }

  paintButtonOpening(progress: number, cornerProgress: number): void {
    this.buttonTravel = progress
    this.buttonCornerProgress = cornerProgress
    const button: ReadButtonMotionRect = {
      x: this.sourceX, y: this.sourceY, width: this.sourceWidth, height: this.sourceHeight, radius: this.sourceRadius,
    }
    const reader: ReadButtonMotionRect = {
      x: this.openTargetX, y: this.openTargetY, width: this.openTargetWidth, height: this.openTargetHeight,
      radius: this.openTargetRadius,
    }
    const pose = readButtonMotionPose(button, reader, progress, cornerProgress, true, this.buttonOpeningShowsLoading)
    this.setButtonPose(pose)
    this.overlayOpacity = pose.readerOpacity
  }

  paintButtonClosing(reader: ReadButtonMotionRect, progress: number, cornerProgress: number,
    readerLoading: boolean): void {
    const button: ReadButtonMotionRect = {
      x: this.closeTargetX, y: this.closeTargetY, width: this.closeTargetWidth, height: this.closeTargetHeight,
      radius: this.closeTargetRadius,
    }
    const pose = readButtonMotionPose(button, reader, progress, cornerProgress, false, readerLoading)
    this.setButtonPose(pose)
    this.overlayOpacity = pose.readerOpacity
  }

  private setButtonPose(pose: ReadButtonMotionPose): void {
    this.proxyX = pose.x
    this.proxyY = pose.y
    this.proxyWidth = pose.width
    this.proxyHeight = pose.height
    this.proxyRadius = pose.radius
    this.buttonArtworkOpacity = pose.artworkOpacity
  }

  /**
   * A shared Reader entry may resolve its real image part after the route is
   * mounted. Keep the root proxy as the owner, but land it on that measured
   * part instead of treating the full root as an implicit destination.
   */
  setOpeningTarget(x: number, y: number, width: number, height: number): boolean {
    if (!this.waitingReader() || !Number.isFinite(x) || !Number.isFinite(y) ||
      !Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) {
      console.info('[ThumbTransition] setOpeningTarget rejected waiting=' + this.waitingReader() +
        ' rect=' + x + ',' + y + ',' + width + ',' + height)
      return false
    }
    this.openTargetX = x
    this.openTargetY = y
    this.openTargetWidth = width
    this.openTargetHeight = height
    this.openTargetRadius = 0
    return true
  }

  finishOpeningFlight(): boolean {
    if (this.phase === ReaderThumbnailTransitionPhase.OPENING) {
      // Mount the identical Reader-owned placeholder below the root flight proxy first. The root
      // copy stays opaque for one frame, so the two render trees can exchange ownership without a
      // blank frame. Reader chrome is independent of the full-image decode after this handoff.
      this.phase = ReaderThumbnailTransitionPhase.OPEN_PROXY_HANDOFF
      console.info('[ThumbTransition] phase=open->proxyHandoff gallery=' + this.galleryId + ' page=' + this.currentIndex)
      return true
    }
    return false
  }

  finishOpeningProxyHandoff(): boolean {
    if (this.phase !== ReaderThumbnailTransitionPhase.OPEN_PROXY_HANDOFF) {
      return false
    }
    this.phase = ReaderThumbnailTransitionPhase.WAITING_READER_CONTENT
    const completed = this.completeOpeningIfReady()
    console.info('[ThumbTransition] phase=proxyHandoff->waitingContent ready=' + this.readerImageReady +
      ' completed=' + completed)
    return completed
  }

  markReaderImageReady(page: number): boolean {
    if (!this.active() || page <= 0) {
      console.info('[ThumbTransition] readerImageReady rejected active=' + this.active() +
        ' page=' + page + ' current=' + this.image.page)
      return false
    }
    if (this.image.page !== page) {
      if (this.directSurfaceKind.length === 0) {
        console.info('[ThumbTransition] readerImageReady rejected active=' + this.active() +
          ' page=' + page + ' current=' + this.image.page)
        return false
      }
      // The user already reached another page while the source placeholder still owned the
      // screen. A fixed source cannot follow pages; release the placeholder to the live reader.
      const duringProxyHandoff = this.phase === ReaderThumbnailTransitionPhase.OPEN_PROXY_HANDOFF
      this.phase = ReaderThumbnailTransitionPhase.OPEN
      this.openingProxyOpacity = 1
      this.readerImageReady = false
      if (duringProxyHandoff) {
        this.markPresentationSettled(this.galleryId)
      }
      return false
    }
    this.readerImageReady = true
    this.pendingDirectFlight?.()
    return this.completeOpeningIfReady()
  }

  private completeOpeningIfReady(): boolean {
    if (
      this.phase !== ReaderThumbnailTransitionPhase.WAITING_READER_CONTENT ||
      !this.readerImageReady
    ) {
      return false
    }
    // The Reader image is ready under the full-size proxy. Keep both at the identical geometry for
    // a short opacity handoff instead of replacing low-resolution thumbnail pixels in one frame.
    this.overlayOpacity = 1
    this.phase = ReaderThumbnailTransitionPhase.OPEN_HANDOFF
    console.info('[ThumbTransition] phase=waitingContent->handoff gallery=' + this.galleryId)
    return true
  }

  startOpeningHandoff(): void {
    if (this.phase === ReaderThumbnailTransitionPhase.OPEN_HANDOFF) {
      // The full-resolution image fades in above the still-opaque thumbnail placeholder. If the
      // Image node has decoded but has not painted its first bitmap yet, the placeholder remains
      // visible underneath instead of exposing the black Reader canvas.
      this.openingReaderImageOpacity = 1
    }
  }

  /**
   * A direct source has no in-Reader page-shaped placeholder. The reader image is already
   * observed underneath; fade the root source proxy out instead of dropping it in one frame.
   */
  startDirectOpeningHandoff(): void {
    if (this.phase === ReaderThumbnailTransitionPhase.OPEN_HANDOFF) {
      this.openingProxyOpacity = 0
    }
  }

  finishOpeningHandoff(): boolean {
    if (this.phase !== ReaderThumbnailTransitionPhase.OPEN_HANDOFF) {
      return false
    }
    this.phase = ReaderThumbnailTransitionPhase.OPEN
    this.openingProxyOpacity = 1
    this.openingReaderImageOpacity = 1
    return true
  }

  prepareOpeningReverse(reverseSnapshot: image.PixelMap | undefined = undefined): boolean {
    if (!this.openingCanReverse()) {
      return false
    }
    // If Back lands during the endpoint image handoff, atomically return visual ownership to the
    // click-time proxy before it moves. With a captured page the live Reader image is hidden, so there
    // is still exactly one image surface throughout the reverse flight.
    this.openingReverseSnapshot = reverseSnapshot
    this.openingProxyOpacity = 1
    this.openingReaderImageOpacity = 0
    this.phase = ReaderThumbnailTransitionPhase.REVERSING_OPEN
    return true
  }

  startOpeningReverse(): void {
    if (!this.openingReverse()) {
      return
    }
    this.overlayOpacity = 0
    this.proxyX = this.sourceX
    this.proxyY = this.sourceY
    this.proxyWidth = this.sourceWidth
    this.proxyHeight = this.sourceHeight
    this.proxyRadius = this.sourceRadius
  }

  updateCurrent(galleryId: string, index: number, image: EhGalleryImage): void {
    if (!this.active() || this.galleryId !== galleryId || index < 0) {
      return
    }
    const pageChanged: boolean = this.currentIndex !== index
    const pageTurnDuringProxyHandoff: boolean = pageChanged &&
      this.phase === ReaderThumbnailTransitionPhase.OPEN_PROXY_HANDOFF
    this.currentIndex = index
    this.image = image.copy()
    if (pageChanged && (
      this.phase === ReaderThumbnailTransitionPhase.OPEN_PROXY_HANDOFF ||
      this.phase === ReaderThumbnailTransitionPhase.WAITING_READER_CONTENT ||
      this.phase === ReaderThumbnailTransitionPhase.OPEN_HANDOFF
    )) {
      // Once the user turns away from the entry page, the click-time thumbnail is no longer a
      // valid placeholder. Release visual ownership immediately so the new page's own loading UI
      // and gestures remain observable instead of appearing frozen behind the old thumbnail.
      this.phase = ReaderThumbnailTransitionPhase.OPEN
      this.openingProxyOpacity = 1
      this.readerImageReady = false
      // The scheduled handoff callback now sees OPEN and intentionally exits. Preserve the same
      // presentation-settled signal here so a page turn in that one-frame ownership window cannot
      // suppress progress publication for the rest of the Reader session.
      if (pageTurnDuringProxyHandoff) {
        this.markPresentationSettled(this.galleryId)
      }
    }
  }

  prepareClose(
    sourceComponentId: string,
    index: number,
    image: EhGalleryImage,
    proxyHostWidth: number,
    proxyHostHeight: number,
    targetX: number,
    targetY: number,
    targetWidth: number,
    targetHeight: number,
    targetRadius: number,
    readerSnapshot: image.PixelMap | undefined,
    readerSnapshotAspectRatio: number,
    readerStartX: number,
    readerStartY: number,
    readerStartWidth: number,
    readerStartHeight: number,
    closeTargetSnapshot: image.PixelMap | undefined,
    buttonScreenRadius: number | BorderRadiuses = 0,
  ): void {
    if (this.directSurfaceKind.length === 0) {
      // Thumbnail handoffs measure the same page-indexed node that owns the hide binding.
      // Direct sources keep the same node for both hiding and live return measurement.
      this.sourceComponentId = sourceComponentId
    }
    this.currentIndex = index
    this.image = image.copy()
    this.readerSnapshot = readerSnapshot
    this.readerSnapshotAspectRatio = readerSnapshot !== undefined
      ? readerSnapshotAspectRatio
      : this.imageRatio(image)
    this.closeTargetSnapshot = closeTargetSnapshot
    this.buttonArrived = false
    this.closeTargetSnapshotOpacity = 0
    this.prepareFullscreenProxy(
      image,
      this.readerSnapshotAspectRatio,
      proxyHostWidth,
      proxyHostHeight,
    )
    // A spread can still have a neighboring part visible when close begins. The
    // captured selected part must therefore start at its live Reader rectangle,
    // rather than being re-laid out as a newly fullscreen single page.
    if (this.closeButtonArtwork !== undefined) {
      this.proxyX = 0
      this.proxyY = 0
      this.proxyWidth = proxyHostWidth
      this.proxyHeight = proxyHostHeight
      this.proxyRadius = buttonScreenRadius
    } else if (readerSnapshot !== undefined && readerStartWidth > 0 && readerStartHeight > 0) {
      this.proxyX = readerStartX
      this.proxyY = readerStartY
      this.proxyWidth = readerStartWidth
      this.proxyHeight = readerStartHeight
      this.proxyRadius = 0
    }
    this.closeTargetX = targetX
    this.closeTargetY = targetY
    this.closeTargetWidth = targetWidth
    this.closeTargetHeight = targetHeight
    this.closeTargetRadius = targetRadius
    this.sourceX = targetX
    this.sourceY = targetY
    this.sourceWidth = targetWidth
    this.sourceHeight = targetHeight
    this.sourceRadius = targetRadius
    // Reader owns the close proxy because its NavDestination is composited above the root Stack.
    // Keep that surface visible; a root-level proxy can be hidden behind the native navigation layer.
    this.overlayOpacity = 1
    this.backdropOpacity = 1
    this.phase = ReaderThumbnailTransitionPhase.PREPARING_CLOSE
  }

  startClosing(poseDriven: boolean = false): void {
    this.phase = ReaderThumbnailTransitionPhase.CLOSING
    // The composed button window fades the canvas and leaf as a unit.
    if (poseDriven) return
    this.backdropOpacity = 0
    if (this.rootCloseProxy) this.overlayOpacity = 0
    this.proxyX = this.closeTargetX
    this.proxyY = this.closeTargetY
    this.proxyWidth = this.closeTargetWidth
    this.proxyHeight = this.closeTargetHeight
    this.proxyRadius = this.closeTargetRadius
  }

  restoreArrivedButton(): void {
    if (this.phase === ReaderThumbnailTransitionPhase.CLOSING && this.closeOnLiveButton()) {
      this.buttonArrived = true
    }
  }

  beginButtonMaterialHandoff(): void {
    this.buttonArrived = true
  }

  finishButtonPlate(): void {
    this.buttonPlateOpacity = 0
  }

  finishButtonInkHandoff(): void {
    this.buttonInkHandedOff = true
  }

  showCloseTargetSnapshot(): void {
    if (this.phase === ReaderThumbnailTransitionPhase.CLOSING) {
      this.closeTargetSnapshotOpacity = 1
    }
  }

  finishClosingFlight(): boolean {
    if (this.phase !== ReaderThumbnailTransitionPhase.CLOSING) {
      return false
    }
    // Restore the real thumbnail under the fully opaque endpoint proxy. The proxy remains the
    // visible owner for one rendered frame, so removing Reader cannot expose a blank repaint gap.
    this.phase = ReaderThumbnailTransitionPhase.CLOSE_HANDOFF
    return true
  }

  proxyContentWidth(): number {
    if (this.proxyWidth <= 0 || this.proxyHeight <= 0 || this.readerSnapshotAspectRatio <= 0) {
      return 0
    }
    return this.proxyWidth / this.proxyHeight > this.readerSnapshotAspectRatio
      ? this.proxyHeight * this.readerSnapshotAspectRatio
      : this.proxyWidth
  }

  proxyContentHeight(): number {
    const width: number = this.proxyContentWidth()
    return this.readerSnapshotAspectRatio > 0 ? width / this.readerSnapshotAspectRatio : 0
  }

  reset(): void {
    this.liveCardPage = false
    this.cardScale = 1
    this.cardOffsetX = 0
    this.cardOffsetY = 0
    this.pendingDirectFlight = undefined
    this.directMaterial?.release().catch((_error: Error) => {})
    this.directMaterial = undefined
    const sourceSnapshot: image.PixelMap | undefined = this.sourceSnapshot
    const openingReverseSnapshot: image.PixelMap | undefined = this.openingReverseSnapshot
    const closeTargetSnapshot: image.PixelMap | undefined = this.closeTargetSnapshot
    const readerSnapshot: image.PixelMap | undefined = this.readerSnapshot
    this.sourceSnapshot = undefined
    this.openingReverseSnapshot = undefined
    this.closeTargetSnapshot = undefined
    this.readerSnapshot = undefined
    this.rootCloseProxy = false
    this.phase = ReaderThumbnailTransitionPhase.IDLE
    this.sourceScope = ''
    this.sourceComponentId = ''
    this.directSurfaceKind = ''
    this.directTint = Color.Transparent
    this.directLabelWidth = 0
    this.directLabelHeight = 0
    this.directGeometryInset = 0
    this.directLabelComponentId = ''
    this.buttonTravel = 0
    this.buttonOpeningShowsLoading = false
    this.buttonCornerProgress = 0
    this.closeButtonArtwork?.release().catch((_error: Error) => {})
    this.closeButtonArtwork = undefined
    this.galleryId = ''
    this.currentIndex = 0
    this.image = new EhGalleryImage()
    this.rootWidth = 0
    this.rootHeight = 0
    this.sourceX = 0
    this.sourceY = 0
    this.sourceWidth = 0
    this.sourceHeight = 0
    this.sourceRadius = 0
    this.proxyX = 0
    this.proxyY = 0
    this.proxyWidth = 0
    this.proxyHeight = 0
    this.proxyRadius = 0
    this.overlayOpacity = 1
    this.backdropOpacity = 1
    this.openingProxyOpacity = 1
    this.openingReaderImageOpacity = 1
    this.buttonArrived = false
    this.buttonPlateOpacity = 1
    this.buttonArtworkOpacity = 1
    this.buttonInkHandedOff = false
    this.closeTargetSnapshotOpacity = 0
    this.readerImageReady = false
    this.presentationGalleryId = ''
    this.readerSnapshotAspectRatio = 1
    this.closeTargetX = 0
    this.closeTargetY = 0
    this.closeTargetWidth = 0
    this.closeTargetHeight = 0
    this.closeTargetRadius = 0
    this.openTargetX = 0
    this.openTargetY = 0
    this.openTargetWidth = 0
    this.openTargetHeight = 0
    this.openTargetRadius = 0
    if (sourceSnapshot !== undefined) {
      sourceSnapshot.release().catch((_error: Error) => {})
    }
    if (openingReverseSnapshot !== undefined) {
      openingReverseSnapshot.release().catch((_error: Error) => {})
    }
    if (closeTargetSnapshot !== undefined) {
      closeTargetSnapshot.release().catch((_error: Error) => {})
    }
    if (readerSnapshot !== undefined) {
      readerSnapshot.release().catch((_error: Error) => {})
    }
  }
}

const READER_THUMBNAIL_TRANSITION_KEY: string = 'v2_readerThumbnailTransition'

export function connectReaderThumbnailTransition(): ReaderThumbnailTransitionState {
  return AppStorageV2.connect(
    ReaderThumbnailTransitionState,
    READER_THUMBNAIL_TRANSITION_KEY,
    () => new ReaderThumbnailTransitionState(),
  )!
}
