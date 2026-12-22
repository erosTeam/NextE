import { AppStorageV2 } from '@kit.ArkUI'
import { text as graphicsText } from '@kit.ArkGraphics2D'
import { image } from '@kit.ImageKit'
import { GalleryDetailTransitionMode } from './GalleryDetailTransitionSettingsState'

import { EhGallery } from '../model/EhGallery'
import { ThemeConstants } from '../theme/ThemeConstants'

interface HeadingTail {
  end: number
  x: number
}

export class GalleryHeadingRun {
  sourceOnly: boolean = false
  targetOnly: boolean = false

  // Use the actual final line, including native word breaking before
  // ellipsis. Fitting glyph advances to column width admits extra punctuation.
  static tail(ui: UIContext, controller: TextController): HeadingTail {
    const layout = controller.getLayoutManager()
    const n = layout.getLineCount()
    const last = layout.getLineMetrics(n - 1)
    // The ellipsis is a replacement glyph. Subtracting its advance
    // again loses the last visible punctuation on both transitions.
    const x = last.left + last.width
    let y = last.height / 2
    for (let i = 0; i < n - 1; i++) y += layout.getLineMetrics(i).height
    const end = layout.getGlyphPositionAtCoordinate(x, y).position
    return { end, x: ui.px2vp(x) }
  }

  value: string
  sx: number
  sy: number
  tx: number
  ty: number

  static left(ui: UIContext, controller: TextController, start: number, end: number): number {
    const boxes = controller.getLayoutManager().getRectsForRange({ start, end },
      graphicsText.RectWidthStyle.TIGHT, graphicsText.RectHeightStyle.TIGHT)
    return boxes.length > 0 ? ui.px2vp(boxes[0].rect.left) : -1
  }

  static cuts(value: string, a: number[], b: number[]): number[] {
    return a.concat(b, [value.length]).sort((i: number, j: number) => i - j)
  }

  constructor(value: string, sx: number, sy: number, tx: number, ty: number) {
    this.value = value
    this.sx = sx
    this.sy = sy
    this.tx = tx
    this.ty = ty
  }
}

// Full, unellipsized field identity belongs to the route. Each endpoint
// still lays out its own Text, including the Japanese-primary detail case.
@ObservedV2
export class GalleryHeadingFlight {
  // A matching uploader uses its own measured endpoints on the same route clock.
  @Trace uploader?: GalleryHeadingFlight
  @Trace meta?: EhGallery
  @Trace metaOffset: number = 0
  @Trace text: string = ''
  english: string = ''
  japanese: string = ''
  @Trace source: string = ''
  mode: string = ''
  @Trace omit: string = ''
  @Trace target: string = ''
  @Trace active: boolean = false
  @Trace x: number = 0
  @Trace y: number = 0
  @Trace width: number = 0
  @Trace size: number = 0
  @Trace line: number = 0
  @Trace lines: number = 2
  @Trace wrapped: string = ''
  @Trace runs: GalleryHeadingRun[] = []
  @Trace atDetail: boolean = false
  private sourceBreaks: number[] = []
  private targetBreaks: number[] = []
  // Only mounted Text nodes own layout. Resolve their current IDs at
  // measurement time, since a feed cell can be reused for another work.
  static readonly layouts: Map<TextController, () => string> = new Map<TextController, () => string>()

  private breaks(id: string): number[] {
    const starts: number[] = []
    try {
      GalleryHeadingFlight.layouts.forEach((name: () => string, controller: TextController) => {
        if (name() !== id) return
        const layout = controller.getLayoutManager()
        for (let i = 1; i < layout.getLineCount(); i++) starts.push(layout.getLineMetrics(i).startIndex)
      })
    } catch (_) {
      return []
    }
    return starts
  }

  // PREPARING already owns the visible text before the detail node mounts.
  // Keep the source layout in that first draw. Once both layouts exist,
  // keep explicit breaks only for identical, untruncated paragraphs.
  sourceLines(ui: UIContext): string {
    if (!this.sourceBreaks.length || this.text.includes('\n') || !this.fits(ui, false)) return ''
    let start = 0
    const rows: string[] = []
    for (const index of this.sourceBreaks) {
      if (index <= start || index >= this.text.length) return ''
      rows.push(this.text.slice(start, index))
      start = index
    }
    rows.push(this.text.slice(start))
    return rows.join('\n')
  }

  private runLeft(ui: UIContext, id: string, start: number, end: number): number {
    let left = -1
    GalleryHeadingFlight.layouts.forEach((name: () => string, controller: TextController) => {
      if (name() !== id) return
      left = GalleryHeadingRun.left(ui, controller, start, end)
    })
    return left
  }

  private measuredTail(ui: UIContext, detail: boolean): HeadingTail {
    if (this.fits(ui, detail)) return { end: this.text.length, x: 0 }
    const id = detail ? this.target : this.source
    for (const entry of GalleryHeadingFlight.layouts) {
      if (entry[1]() === id) return GalleryHeadingRun.tail(ui, entry[0])
    }
    return { end: 0, x: 0 }
  }

  // Shared glyphs travel once. Only the suffix outside one of the
  // native ellipsis boundaries belongs exclusively to the other end.
  private measuredRuns(ui: UIContext): GalleryHeadingRun[] {
    if (!this.source || !this.target || this.text.includes('\n')) return []
    const result: GalleryHeadingRun[] = []
    const sh = this.mode === 'simpleList' ? ThemeConstants.LINE_HEIGHT_BODY :
      this.mode === 'list' ? ThemeConstants.LINE_HEIGHT_TITLE : this.sourceLine
    const th = this.sub ? ThemeConstants.LINE_HEIGHT_BODY : ThemeConstants.LINE_HEIGHT_TITLE
    try {
      const a = this.measuredTail(ui, false)
      const b = this.measuredTail(ui, true)
      if (a.end <= 0 || b.end <= 0 || a.end > this.text.length || b.end > this.text.length) return []
      if (a.end === this.text.length && b.end === a.end && this.sourceBreaks.join(',') === this.targetBreaks.join(',')) return []
      const cuts = GalleryHeadingRun.cuts(this.text, this.sourceBreaks.concat([a.end]), this.targetBreaks.concat([b.end]))
      const add = (text: string, sx: number, sy: number, tx: number, ty: number): void => {
        const run = new GalleryHeadingRun(text, sx < 0 ? tx : sx, sx < 0 ? ty : sy, tx < 0 ? sx : tx, tx < 0 ? sy : ty)
        run.sourceOnly = tx < 0
        run.targetOnly = sx < 0
        result.push(run)
      }
      let start = 0
      for (const end of cuts) {
        if (end === start) continue
        if (start >= Math.max(a.end, b.end)) break
        if (end > this.text.length || end < start) return []
        const sx = start < a.end ? this.runLeft(ui, this.source, start, end) : -1
        const tx = start < b.end ? this.runLeft(ui, this.target, start, end) : -1
        if ((start < a.end && sx < 0) || (start < b.end && tx < 0)) return []
        const sy = sh * this.sourceBreaks.filter((n: number) => n <= start).length
        const ty = th * this.targetBreaks.filter((n: number) => n <= start).length
        add(this.text.slice(start, end), sx, sy, tx, ty)
        start = end
      }
      if (a.end < this.text.length || b.end < this.text.length) {
        add('…', a.end < this.text.length ? a.x : -1, sh * this.sourceBreaks.length,
          b.end < this.text.length ? b.x : -1, th * this.targetBreaks.length)
      }
    } catch (_) {
      return []
    }
    return result
  }

  private retainLines(ui: UIContext): void {
    this.runs = this.measuredRuns(ui)
    this.wrapped = this.sourceBreaks.join(',') === this.targetBreaks.join(',') && this.fits(ui, true)
      ? this.sourceLines(ui) : ''
  }
  @Trace secondary: boolean = false
  @Trace bold: boolean = false
  @Trace onCover: boolean = false
  @Trace ready: boolean = false
  private sx: number = 0
  private sy: number = 0
  private sw: number = 0
  private sourceLine: number = 0
  private tx: number = 0
  private ty: number = 0
  private tw: number = 0
  private rows: number = 0
  private sub: boolean = false

  measure(ui: UIContext, id: string, detail: boolean, secondary: boolean = false): boolean {
    try {
      const geometry = ui.getComponentUtils()
      const rect = geometry.getRectangleById(id)
      const root = geometry.getRectangleById('nexte-root-navigation')
      const x = rect.windowOffset.x - root.windowOffset.x
      const y = rect.windowOffset.y - root.windowOffset.y
      if (rect.size.width <= 0 || rect.size.height <= 0 || y < -1 || x < -1 ||
        x + rect.size.width > root.size.width + 1 || y + rect.size.height > root.size.height + 1) return false
      if (detail) {
        this.tx = ui.px2vp(x)
        this.ty = ui.px2vp(y)
        this.tw = ui.px2vp(rect.size.width)
        this.sub = secondary
        this.rows = secondary ? 2 : Math.max(1, Math.round(ui.px2vp(rect.size.height) / ThemeConstants.LINE_HEIGHT_TITLE))
        this.target = id
        this.targetBreaks = this.breaks(id)
      } else {
        this.sx = ui.px2vp(x)
        this.sy = ui.px2vp(y)
        // The source uploader is intrinsic 10fp text, not a column. Animating
        // that tight width while the glyphs are still 12fp adds a transient
        // ellipsis on POP. Measure the actual shared column on both passes.
        const column = id.endsWith('-uploader')
          ? geometry.getRectangleById(id.slice(0, -9) + '-heading') : rect
        // A natural line is not zero. Interpolating to zero collapses
        // the uploader during the last frames before the live row takes over.
        this.sourceLine = id.endsWith('-uploader') ? ui.px2vp(rect.size.height) :
          ui.px2vp(Number(ui.getMeasureUtils().measureTextSize({
            textContent: '0', fontSize: ThemeConstants.FONT_SIZE_BODY,
          }).height))
        if (this.sourceLine <= 0) return false
        this.sourceBreaks = this.breaks(id)
        if (this.mode === 'waterfall') {
          const meta = geometry.getRectangleById(id + '-meta')
          this.metaOffset = ui.px2vp(meta.windowOffset.y - rect.windowOffset.y)
        }
        this.sw = ui.px2vp(column.windowOffset.x + column.size.width - rect.windowOffset.x)
        if (this.sw <= 0) return false
        if (this.active && this.target) this.retainLines(ui)
      }
      return true
    } catch (_) {
      return false
    }
  }

  begin(ui: UIContext, target: string, returning: boolean): void {
    this.active = false
    if (!this.omit || !target || !this.text) return
    if (!this.measure(ui, target + '-primary', true) && !this.measure(ui, target + '-secondary', true, true)) return
    if (this.uploader) {
      this.uploader.active = this.uploader.measure(ui, target + '-uploader', true)
    }
    this.place(returning)
    // ArkUI switches maxLines discretely but interpolates the column
    // width and type size. Do not truncate an otherwise complete title
    // just because a wrap moved before the animated width caught up.
    this.retainLines(ui)
    this.active = true
  }

  private fits(ui: UIContext, detail: boolean): boolean {
    const width = detail ? this.tw : this.sw
    const size = detail ? (this.sub ? ThemeConstants.FONT_SIZE_CAPTION : ThemeConstants.FONT_SIZE_TITLE) :
      (this.mode === 'simpleList' ? ThemeConstants.FONT_SIZE_META : ThemeConstants.FONT_SIZE_BODY)
    const weight = (detail ? !this.sub : this.mode === 'waterfallCompact') ? FontWeight.Medium : FontWeight.Normal
    const lines = detail ? this.rows : (this.mode === 'waterfall' ? 3 : 2)
    const measure = ui.getMeasureUtils()
    const full = measure.measureTextSize({ textContent: this.text, fontSize: size, fontWeight: weight,
      constraintWidth: width })
    const limited = measure.measureTextSize({ textContent: this.text, fontSize: size, fontWeight: weight,
      constraintWidth: width, maxLines: lines })
    return Number(full.height) > 0 && Number(full.height) === Number(limited.height)
  }

  // Either matching title flies in root coordinates. Its sibling belongs to the
  // same text group, so the page must carry their measured baseline separation.
  contentOffsetY(windowY: number): number {
    return this.active ? this.y - this.ty - windowY : 0
  }

  place(detail: boolean): void {
    this.atDetail = detail
    const simple = this.mode === 'simpleList'
    if (this.uploader && (!detail || this.uploader.active)) this.uploader.place(detail)
    this.x = detail ? this.tx : this.sx
    this.y = detail ? this.ty : this.sy
    this.width = detail ? this.tw : this.sw
    if (this.source.endsWith('-uploader')) {
      this.secondary = true
      this.bold = detail
      this.size = simple && !detail ? ThemeConstants.FONT_SIZE_TINY : ThemeConstants.FONT_SIZE_CAPTION
      this.line = detail ? ThemeConstants.LINE_HEIGHT_BODY : this.sourceLine
      this.lines = 1
      return
    }
    this.secondary = detail && this.sub
    this.onCover = !detail && this.mode === 'waterfallCompact'
    this.bold = detail ? !this.sub : this.onCover
    this.size = detail ? (this.sub ? ThemeConstants.FONT_SIZE_CAPTION : ThemeConstants.FONT_SIZE_TITLE) :
      (simple ? ThemeConstants.FONT_SIZE_META : ThemeConstants.FONT_SIZE_BODY)
    this.line = detail ? (this.sub ? ThemeConstants.LINE_HEIGHT_BODY : ThemeConstants.LINE_HEIGHT_TITLE) :
      (simple ? ThemeConstants.LINE_HEIGHT_BODY : this.mode === 'list' ? ThemeConstants.LINE_HEIGHT_TITLE : this.sourceLine)
    this.lines = detail ? this.rows : (this.mode === 'waterfall' ? 3 : 2)
  }
}

/** Runtime-only state for the optional gallery card -> GalleryDetail transition. */
export enum GalleryDetailTransitionPhase {
  IDLE = 'idle',
  PREPARING = 'preparing',
  OPENING = 'opening',
  OPEN = 'open',
  CLOSING = 'closing',
  POST_POP_HANDOFF = 'post_pop_handoff',
}

/**
 * Stable OPEN-state payload retained while a deeper list -> detail transition owns the render proxy.
 * PixelMaps move into this context instead of being copied or released; the parent route receives the
 * same resources again after the child detail returns to its source list.
 */
class SuspendedGalleryDetailTransitionContext {
  heading: GalleryHeadingFlight = new GalleryHeadingFlight()
  mode: string = GalleryDetailTransitionMode.SEAMLESS
  galleryId: string = ''
  routeDestinationId: string = ''
  sourceComponentId: string = ''
  sourceCoverComponentId: string = ''
  sourceSurfaceComponentId: string = ''
  preserveSourceCoverBackground: boolean = false
  targetCoverComponentId: string = ''
  handoffX: number = 0
  handoffY: number = 0
  handoffWidth: number = 0
  handoffHeight: number = 0
  rootWidth: number = 0
  rootHeight: number = 0
  collapsedScaleX: number = 1
  collapsedScaleY: number = 1
  collapsedTranslateX: number = 0
  collapsedTranslateY: number = 0
  collapsedRadius: number = 0
  sourceCoverX: number = 0
  sourceCoverY: number = 0
  sourceCoverWidth: number = 0
  sourceCoverHeight: number = 0
  sourceCoverRadius: number = 0
  targetCoverX: number = 0
  targetCoverY: number = 0
  targetCoverWidth: number = 0
  targetCoverHeight: number = 0
  targetCoverRadius: number = 0
  targetCoverRootWidth: number = 0
  targetCoverRootHeight: number = 0
  targetCoverReady: boolean = false
  coverUrl: string = ''
  sourceSnapshotX: number = 0
  sourceSnapshotY: number = 0
  sourceSnapshotWidth: number = 0
  sourceSnapshotHeight: number = 0
  sourceSnapshotFreshForCurrentRoot: boolean = false
  sourceSnapshot: image.PixelMap | undefined = undefined
  cardSnapshot: image.PixelMap | undefined = undefined
  coverSnapshot: image.PixelMap | undefined = undefined
}

@ObservedV2
export class GalleryDetailTransitionState {
  @Trace heading: GalleryHeadingFlight = new GalleryHeadingFlight()
  @Trace eligible: boolean = false
  @Trace phase: GalleryDetailTransitionPhase = GalleryDetailTransitionPhase.IDLE
  @Trace mode: string = GalleryDetailTransitionMode.SEAMLESS
  @Trace galleryId: string = ''
  @Trace routeDestinationId: string = ''
  @Trace sourceComponentId: string = ''
  @Trace sourceCoverComponentId: string = ''
  sourceSurfaceComponentId: string = ''
  @Trace preserveSourceCoverBackground: boolean = false
  @Trace sourceCoverRecaptureHidden: boolean = false
  @Trace targetCoverComponentId: string = ''
  @Trace handoffX: number = 0
  @Trace handoffY: number = 0
  @Trace handoffWidth: number = 0
  @Trace handoffHeight: number = 0
  @Trace scaleX: number = 1
  @Trace scaleY: number = 1
  @Trace translateX: number = 0
  @Trace translateY: number = 0
  @Trace radius: number | BorderRadiuses = 0
  @Trace sourceSurfaceScale: number = 1
  @Trace sourceSurfaceBrightness: number = 1
  @Trace cardOpacity: number = 0
  @Trace contentOpacity: number = 1
  @Trace chromeVisible: boolean = true
  @Trace clipX: number = 0
  @Trace clipY: number = 0
  @Trace clipWidth: number = 0
  @Trace clipHeight: number = 0
  @Trace flightCoverX: number = 0
  @Trace flightCoverY: number = 0
  @Trace flightCoverWidth: number = 0
  @Trace flightCoverHeight: number = 0
  @Trace flightCoverRadius: number = 0
  @Trace targetCoverReady: boolean = false
  @Trace coverPopPrepared: boolean = false
  @Trace coverFadePopFallback: boolean = false
  @Trace fallbackCoverOpacity: number = 0
  @Trace coverResourceReady: boolean = false
  @Trace coverUrl: string = ''
  @Trace independentPopSurfaceActive: boolean = false
  sourceSnapshot: image.PixelMap | undefined = undefined
  detailSnapshot: image.PixelMap | undefined = undefined
  cardSnapshot: image.PixelMap | undefined = undefined
  coverSnapshot: image.PixelMap | undefined = undefined
  @Trace sourceSnapshotX: number = 0
  @Trace sourceSnapshotY: number = 0
  @Trace sourceSnapshotWidth: number = 0
  @Trace sourceSnapshotHeight: number = 0
  private sourceSnapshotFreshForCurrentRoot: boolean = false

  @Trace rootWidth: number = 0
  @Trace rootHeight: number = 0
  private collapsedScaleX: number = 1
  private collapsedScaleY: number = 1
  private collapsedTranslateX: number = 0
  private collapsedTranslateY: number = 0
  private collapsedRadius: number = 0
  @Trace sourceCoverX: number = 0
  @Trace sourceCoverY: number = 0
  @Trace sourceCoverWidth: number = 0
  @Trace sourceCoverHeight: number = 0
  @Trace sourceCoverRadius: number = 0
  @Trace targetCoverX: number = 0
  @Trace targetCoverY: number = 0
  @Trace targetCoverWidth: number = 0
  @Trace targetCoverHeight: number = 0
  @Trace targetCoverRadius: number = 0
  private targetCoverRootWidth: number = 0
  private targetCoverRootHeight: number = 0
  private suspendedContexts: SuspendedGalleryDetailTransitionContext[] = []
  private contextRevision: number = 0

  revision(): number {
    return this.contextRevision
  }

  /**
   * Opens a new route-owned transition slot. An already-open parent is moved to the suspended stack
   * without releasing its snapshots; transient animation phases are deliberately not nestable.
   */
  beginRouteContext(): boolean {
    if (this.eligible) {
      if (
        this.phase !== GalleryDetailTransitionPhase.OPEN ||
        this.independentPopSurfaceActive ||
        this.detailSnapshot !== undefined
      ) {
        return false
      }
      const context: SuspendedGalleryDetailTransitionContext =
        new SuspendedGalleryDetailTransitionContext()
      context.heading = this.heading
      context.mode = this.mode
      context.galleryId = this.galleryId
      context.routeDestinationId = this.routeDestinationId
      context.sourceComponentId = this.sourceComponentId
      context.sourceCoverComponentId = this.sourceCoverComponentId
      context.sourceSurfaceComponentId = this.sourceSurfaceComponentId
      context.preserveSourceCoverBackground = this.preserveSourceCoverBackground
      context.targetCoverComponentId = this.targetCoverComponentId
      context.handoffX = this.handoffX
      context.handoffY = this.handoffY
      context.handoffWidth = this.handoffWidth
      context.handoffHeight = this.handoffHeight
      context.rootWidth = this.rootWidth
      context.rootHeight = this.rootHeight
      context.collapsedScaleX = this.collapsedScaleX
      context.collapsedScaleY = this.collapsedScaleY
      context.collapsedTranslateX = this.collapsedTranslateX
      context.collapsedTranslateY = this.collapsedTranslateY
      context.collapsedRadius = this.collapsedRadius
      context.sourceCoverX = this.sourceCoverX
      context.sourceCoverY = this.sourceCoverY
      context.sourceCoverWidth = this.sourceCoverWidth
      context.sourceCoverHeight = this.sourceCoverHeight
      context.sourceCoverRadius = this.sourceCoverRadius
      context.targetCoverX = this.targetCoverX
      context.targetCoverY = this.targetCoverY
      context.targetCoverWidth = this.targetCoverWidth
      context.targetCoverHeight = this.targetCoverHeight
      context.targetCoverRadius = this.targetCoverRadius
      context.targetCoverRootWidth = this.targetCoverRootWidth
      context.targetCoverRootHeight = this.targetCoverRootHeight
      context.targetCoverReady = this.targetCoverReady
      context.coverUrl = this.coverUrl
      context.sourceSnapshotX = this.sourceSnapshotX
      context.sourceSnapshotY = this.sourceSnapshotY
      context.sourceSnapshotWidth = this.sourceSnapshotWidth
      context.sourceSnapshotHeight = this.sourceSnapshotHeight
      context.sourceSnapshotFreshForCurrentRoot = this.sourceSnapshotFreshForCurrentRoot
      context.sourceSnapshot = this.sourceSnapshot
      context.cardSnapshot = this.cardSnapshot
      context.coverSnapshot = this.coverSnapshot
      this.sourceSnapshot = undefined
      this.cardSnapshot = undefined
      this.coverSnapshot = undefined
      this.suspendedContexts.push(context)
    } else {
      this.releaseCurrentSnapshots()
    }
    this.clearCurrentFields()
    return true
  }

  bindRouteDestination(navDestinationId: string): void {
    if (!this.eligible || navDestinationId.length === 0) {
      return
    }
    this.routeDestinationId = navDestinationId
  }

  ownsRoute(galleryId: string, navDestinationId: string): boolean {
    if (!this.eligible || galleryId.length === 0 || galleryId !== this.galleryId) {
      return false
    }
    return this.routeDestinationId.length === 0 ||
      (navDestinationId.length > 0 && navDestinationId === this.routeDestinationId)
  }

  /** Split exposes the source pane while retaining the route's portrait return context. */
  hidesSource(componentId: string, isSplitMode: boolean): boolean {
    return componentId.length > 0 && this.sourceComponentId === componentId &&
      !(isSplitMode && this.phase === GalleryDetailTransitionPhase.OPEN)
  }

  /** Discard only the removed destination; a same-gallery parent is a different route. */
  discardRouteContext(galleryId: string, navDestinationId: string): void {
    if (galleryId.length === 0 || navDestinationId.length === 0) {
      return
    }
    // Remove matching suspended slots first so finishRouteContext cannot restore a removed route.
    for (let i: number = this.suspendedContexts.length - 1; i >= 0; i--) {
      const context: SuspendedGalleryDetailTransitionContext = this.suspendedContexts[i]
      if (context.galleryId === galleryId && context.routeDestinationId === navDestinationId) {
        this.suspendedContexts.splice(i, 1)
        this.releaseSuspendedContext(context)
      }
    }
    if (this.galleryId === galleryId && this.routeDestinationId === navDestinationId) {
      this.finishRouteContext()
    }
  }

  suspendedDepth(): number {
    return this.suspendedContexts.length
  }

  /** Releases the current child context and restores the nearest retained parent, if one exists. */
  finishRouteContext(): void {
    this.releaseCurrentSnapshots()
    this.clearCurrentFields()
    const context: SuspendedGalleryDetailTransitionContext | undefined = this.suspendedContexts.pop()
    if (context === undefined) {
      return
    }
    this.heading = context.heading
    this.mode = context.mode
    this.galleryId = context.galleryId
    this.routeDestinationId = context.routeDestinationId
    this.sourceComponentId = context.sourceComponentId
    this.sourceCoverComponentId = context.sourceCoverComponentId
    this.sourceSurfaceComponentId = context.sourceSurfaceComponentId
    this.preserveSourceCoverBackground = context.preserveSourceCoverBackground
    this.targetCoverComponentId = context.targetCoverComponentId
    this.handoffX = context.handoffX
    this.handoffY = context.handoffY
    this.handoffWidth = context.handoffWidth
    this.handoffHeight = context.handoffHeight
    this.rootWidth = context.rootWidth
    this.rootHeight = context.rootHeight
    this.collapsedScaleX = context.collapsedScaleX
    this.collapsedScaleY = context.collapsedScaleY
    this.collapsedTranslateX = context.collapsedTranslateX
    this.collapsedTranslateY = context.collapsedTranslateY
    this.collapsedRadius = context.collapsedRadius
    this.sourceCoverX = context.sourceCoverX
    this.sourceCoverY = context.sourceCoverY
    this.sourceCoverWidth = context.sourceCoverWidth
    this.sourceCoverHeight = context.sourceCoverHeight
    this.sourceCoverRadius = context.sourceCoverRadius
    this.targetCoverX = context.targetCoverX
    this.targetCoverY = context.targetCoverY
    this.targetCoverWidth = context.targetCoverWidth
    this.targetCoverHeight = context.targetCoverHeight
    this.targetCoverRadius = context.targetCoverRadius
    this.targetCoverRootWidth = context.targetCoverRootWidth
    this.targetCoverRootHeight = context.targetCoverRootHeight
    this.targetCoverReady = context.targetCoverReady
    this.coverUrl = context.coverUrl
    this.sourceSnapshotX = context.sourceSnapshotX
    this.sourceSnapshotY = context.sourceSnapshotY
    this.sourceSnapshotWidth = context.sourceSnapshotWidth
    this.sourceSnapshotHeight = context.sourceSnapshotHeight
    this.sourceSnapshotFreshForCurrentRoot = context.sourceSnapshotFreshForCurrentRoot
    this.sourceSnapshot = context.sourceSnapshot
    this.cardSnapshot = context.cardSnapshot
    this.coverSnapshot = context.coverSnapshot
    this.scaleX = 1
    this.scaleY = 1
    this.translateX = 0
    this.translateY = 0
    this.radius = 0
    this.cardOpacity = 0
    this.contentOpacity = 1
    this.chromeVisible = true
    this.clipX = 0
    this.clipY = 0
    this.clipWidth = this.rootWidth
    this.clipHeight = this.rootHeight
    if (this.targetCoverReady) {
      this.flightCoverX = this.targetCoverX
      this.flightCoverY = this.targetCoverY
      this.flightCoverWidth = this.targetCoverWidth
      this.flightCoverHeight = this.targetCoverHeight
      this.flightCoverRadius = this.targetCoverRadius
    } else {
      this.flightCoverX = this.sourceCoverX
      this.flightCoverY = this.sourceCoverY
      this.flightCoverWidth = this.sourceCoverWidth
      this.flightCoverHeight = this.sourceCoverHeight
      this.flightCoverRadius = this.sourceCoverRadius
    }
    this.heading.active = false
    this.phase = GalleryDetailTransitionPhase.OPEN
    this.eligible = true
  }

  beginSourceHandoff(
    mode: string,
    componentId: string,
    sourceCoverComponentId: string,
    sourceSurfaceComponentId: string,
    preserveSourceCoverBackground: boolean,
    targetCoverComponentId: string,
    x: number,
    y: number,
    width: number,
    height: number,
    cardSnapshot: image.PixelMap,
    coverX: number,
    coverY: number,
    coverWidth: number,
    coverHeight: number,
    coverRadius: number,
    coverSnapshot: image.PixelMap | undefined,
    coverUrl: string,
  ): void {
    this.mode = mode
    this.sourceComponentId = preserveSourceCoverBackground || this.heading.omit ? '' : componentId
    this.sourceCoverComponentId = sourceCoverComponentId
    this.sourceSurfaceComponentId = sourceSurfaceComponentId
    this.preserveSourceCoverBackground = preserveSourceCoverBackground
    this.targetCoverComponentId = targetCoverComponentId
    this.handoffX = x
    this.handoffY = y
    this.handoffWidth = width
    this.handoffHeight = height
    this.cardSnapshot = cardSnapshot
    this.sourceCoverX = coverX
    this.sourceCoverY = coverY
    this.sourceCoverWidth = coverWidth
    this.sourceCoverHeight = coverHeight
    this.sourceCoverRadius = coverRadius
    this.flightCoverX = coverX
    this.flightCoverY = coverY
    this.flightCoverWidth = coverWidth
    this.flightCoverHeight = coverHeight
    this.flightCoverRadius = coverRadius
    this.coverSnapshot = coverSnapshot
    this.coverUrl = coverUrl
    this.coverFadePopFallback = false
    this.fallbackCoverOpacity = 0
    this.coverResourceReady = false
    this.sourceSnapshotFreshForCurrentRoot = false
    if (preserveSourceCoverBackground) {
      // Keep the click-time flight visible while one frame is used to recapture the live card with only
      // its foreground image transparent. The clip starts at the source card, matching the later surface.
      this.clipX = x
      this.clipY = y
      this.clipWidth = width
      this.clipHeight = height
      this.radius = coverRadius
      this.cardOpacity = 1
    }
    this.phase = GalleryDetailTransitionPhase.PREPARING
  }

  completePreservedSourceCardSnapshot(
    componentId: string,
    replacement: image.PixelMap | undefined,
  ): void {
    if ((!this.preserveSourceCoverBackground && !this.heading.omit) || this.phase !== GalleryDetailTransitionPhase.PREPARING) {
      if (replacement !== undefined) {
        replacement.release().catch((_error: Error) => {})
      }
      return
    }
    if (replacement !== undefined) {
      const previous: image.PixelMap | undefined = this.cardSnapshot
      this.cardSnapshot = replacement
      this.heading.ready = this.heading.omit.length > 0
      if (this.heading.ready) this.heading.place(false)
      if (previous !== undefined) {
        previous.release().catch((_error: Error) => {})
      }
    } else {
      this.preserveSourceCoverBackground = false
      this.heading = new GalleryHeadingFlight()
    }
    this.sourceComponentId = componentId
  }

  beginSourceRecapture(): string {
    if (
      !this.eligible ||
      this.phase !== GalleryDetailTransitionPhase.OPEN ||
      this.sourceComponentId.length === 0
    ) {
      return ''
    }
    const componentId: string = this.sourceComponentId
    // The retained list item is normally Visibility.Hidden. Clear only its runtime hide key so the
    // current post-rotation card can render behind the opaque detail page for one capture frame.
    this.sourceComponentId = ''
    this.sourceCoverRecaptureHidden = false
    return componentId
  }

  prepareIndependentPopSurface(
    snapshot: image.PixelMap,
    rootWidth: number,
    rootHeight: number,
  ): boolean {
    if (
      !this.eligible ||
      !this.isCoverExpand() ||
      this.phase !== GalleryDetailTransitionPhase.OPEN ||
      rootWidth <= 0 ||
      rootHeight <= 0
    ) {
      return false
    }
    const previous: image.PixelMap | undefined = this.detailSnapshot
    // Publish the captured surface and the geometry that produced it as one renderable state. After
    // rotation the previous transition geometry belongs to the old orientation; exposing the new
    // PixelMap before these values would stretch it for one or more frames.
    this.detailSnapshot = snapshot
    this.rootWidth = rootWidth
    this.rootHeight = rootHeight
    this.clipX = 0
    this.clipY = 0
    this.clipWidth = rootWidth
    this.clipHeight = rootHeight
    this.radius = 0
    this.independentPopSurfaceActive = true
    if (previous !== undefined) {
      previous.release().catch((_error: Error) => {})
    }
    return true
  }

  independentPopSurfaceVisible(): boolean {
    return this.independentPopSurfaceActive &&
      this.detailSnapshot !== undefined &&
      (this.phase === GalleryDetailTransitionPhase.OPEN ||
        this.phase === GalleryDetailTransitionPhase.CLOSING ||
        this.phase === GalleryDetailTransitionPhase.POST_POP_HANDOFF)
  }

  hideSourceForSurfaceCapture(componentId: string): boolean {
    if (
      !this.eligible ||
      this.phase !== GalleryDetailTransitionPhase.OPEN ||
      componentId.length === 0 ||
      this.sourceComponentId.length > 0
    ) {
      return false
    }
    // Geometry/card pixels have been captured from the now-active destination route. Hide the real
    // source card again before capturing the destination surface used below the closing animation.
    this.sourceCoverRecaptureHidden = false
    this.sourceComponentId = componentId
    return true
  }

  hideSourceCoverForRecapture(): void {
    if (this.preserveSourceCoverBackground && this.phase === GalleryDetailTransitionPhase.OPEN) {
      // Wide covers own a real blur/gradient layer below the foreground image. Preserve that accepted
      // two-layer contract by hiding only the foreground before recapturing the card remainder.
      this.sourceCoverRecaptureHidden = true
    }
  }

  cancelSourceRecapture(componentId: string): void {
    this.sourceCoverRecaptureHidden = false
    if (
      this.eligible &&
      this.phase === GalleryDetailTransitionPhase.OPEN &&
      this.sourceComponentId.length === 0
    ) {
      this.sourceComponentId = componentId
    }
  }

  completeSourceRecapture(
    componentId: string,
    rootWidth: number,
    rootHeight: number,
    x: number,
    y: number,
    width: number,
    height: number,
    cardSnapshot: image.PixelMap,
    coverX: number,
    coverY: number,
    coverWidth: number,
    coverHeight: number,
    coverRadius: number,
    coverSnapshot: image.PixelMap | undefined,
    currentSourceSnapshot: image.PixelMap | undefined,
    sourceSnapshotX: number,
    sourceSnapshotY: number,
    sourceSnapshotWidth: number,
    sourceSnapshotHeight: number,
  ): boolean {
    if (
      !this.eligible ||
      this.phase !== GalleryDetailTransitionPhase.OPEN ||
      componentId.length === 0 ||
      rootWidth <= 0 ||
      rootHeight <= 0 ||
      width <= 0 ||
      height <= 0
    ) {
      this.cancelSourceRecapture(componentId)
      return false
    }

    const previousCardSnapshot: image.PixelMap | undefined = this.cardSnapshot
    this.cardSnapshot = cardSnapshot
    if (previousCardSnapshot !== undefined) {
      previousCardSnapshot.release().catch((_error: Error) => {})
    }
    if (coverSnapshot !== undefined) {
      const previousCoverSnapshot: image.PixelMap | undefined = this.coverSnapshot
      this.coverSnapshot = coverSnapshot
      if (previousCoverSnapshot !== undefined) {
        previousCoverSnapshot.release().catch((_error: Error) => {})
      }
    }
    if (
      currentSourceSnapshot !== undefined &&
      sourceSnapshotWidth > 0 &&
      sourceSnapshotHeight > 0
    ) {
      const previousSourceSnapshot: image.PixelMap | undefined = this.sourceSnapshot
      this.sourceSnapshot = currentSourceSnapshot
      this.sourceSnapshotX = sourceSnapshotX
      this.sourceSnapshotY = sourceSnapshotY
      this.sourceSnapshotWidth = sourceSnapshotWidth
      this.sourceSnapshotHeight = sourceSnapshotHeight
      this.sourceSnapshotFreshForCurrentRoot = true
      if (previousSourceSnapshot !== undefined) {
        previousSourceSnapshot.release().catch((_error: Error) => {})
      }
    }

    this.rootWidth = rootWidth
    this.rootHeight = rootHeight
    this.handoffX = x
    this.handoffY = y
    this.handoffWidth = width
    this.handoffHeight = height
    this.collapsedScaleX = Math.max(0.08, Math.min(1, width / rootWidth))
    this.collapsedScaleY = Math.max(0.08, Math.min(1, height / rootHeight))
    this.collapsedTranslateX = x + width / 2 - rootWidth / 2
    this.collapsedTranslateY = y + height / 2 - rootHeight / 2
    this.clipX = 0
    this.clipY = 0
    this.clipWidth = rootWidth
    this.clipHeight = rootHeight
    if (coverWidth > 0 && coverHeight > 0) {
      this.sourceCoverX = coverX
      this.sourceCoverY = coverY
      this.sourceCoverWidth = coverWidth
      this.sourceCoverHeight = coverHeight
      this.sourceCoverRadius = coverRadius
    }
    this.sourceCoverRecaptureHidden = false
    this.sourceComponentId = componentId
    return true
  }

  prepare(
    galleryId: string,
    scaleX: number,
    scaleY: number,
    translateX: number,
    translateY: number,
    radius: number,
    rootWidth: number,
    rootHeight: number,
    sourceSnapshot: image.PixelMap,
  ): void {
    this.galleryId = galleryId
    this.rootWidth = rootWidth
    this.rootHeight = rootHeight
    this.collapsedScaleX = scaleX
    this.collapsedScaleY = scaleY
    this.collapsedTranslateX = translateX
    this.collapsedTranslateY = translateY
    this.collapsedRadius = radius
    if (this.isCoverExpand()) {
      this.scaleX = 1
      this.scaleY = 1
      this.translateX = 0
      this.translateY = 0
      this.radius = this.collapsedRadius
      this.cardOpacity = 1
      // Matched text has a separate owner. Keep the original card and detail timing.
      this.contentOpacity = 0
      this.chromeVisible = true
    } else {
      this.scaleX = scaleX
      this.scaleY = scaleY
      this.translateX = translateX
      this.translateY = translateY
      this.radius = radius
      this.cardOpacity = 1
      this.contentOpacity = 0
      this.chromeVisible = false
    }
    this.setCollapsedWindowBounds()
    this.sourceSnapshot = sourceSnapshot
    this.sourceSnapshotX = 0
    this.sourceSnapshotY = 0
    this.sourceSnapshotWidth = rootWidth
    this.sourceSnapshotHeight = rootHeight
    this.sourceSnapshotFreshForCurrentRoot = false
    this.eligible = true
    this.phase = GalleryDetailTransitionPhase.OPENING
  }

  isCoverExpand(): boolean {
    return this.mode === GalleryDetailTransitionMode.COVER_EXPAND
  }

  coverFlightVisible(): boolean {
    return this.isCoverExpand() &&
      !this.coverFadePopFallback &&
      this.coverSnapshot !== undefined &&
      ((this.phase === GalleryDetailTransitionPhase.PREPARING &&
        this.preserveSourceCoverBackground) ||
        this.coverPopPrepared ||
        this.phase === GalleryDetailTransitionPhase.OPENING ||
        this.phase === GalleryDetailTransitionPhase.CLOSING ||
        this.phase === GalleryDetailTransitionPhase.POST_POP_HANDOFF)
  }

  coverMaskVisible(): boolean {
    return this.isCoverExpand() && (this.coverPopPrepared || this.coverFlightVisible())
  }

  fallbackCoverVisible(): boolean {
    return this.isCoverExpand() &&
      this.coverFadePopFallback &&
      this.coverSnapshot !== undefined &&
      (this.phase === GalleryDetailTransitionPhase.CLOSING ||
        this.phase === GalleryDetailTransitionPhase.POST_POP_HANDOFF)
  }

  prepareCoverPop(targetVisible: boolean): void {
    if (this.isCoverExpand() && this.phase === GalleryDetailTransitionPhase.OPEN) {
      this.coverPopPrepared = targetVisible && this.targetCoverReady
      if (this.coverPopPrepared) {
        // The network-backed flight cover was unmounted after opening. Require its newly mounted
        // instance to report ready again, keeping the click-time snapshot underneath until then.
        this.coverResourceReady = false
        this.flightCoverX = this.targetCoverX
        this.flightCoverY = this.targetCoverY
        this.flightCoverWidth = this.targetCoverWidth
        this.flightCoverHeight = this.targetCoverHeight
        this.flightCoverRadius = this.targetCoverRadius
      }
    }
  }

  setCoverTarget(
    x: number,
    y: number,
    width: number,
    height: number,
    radius: number,
    rootWidth: number,
    rootHeight: number,
  ): void {
    if (
      !this.isCoverExpand() ||
      width <= 0 ||
      height <= 0 ||
      rootWidth <= 0 ||
      rootHeight <= 0
    ) {
      return
    }
    this.targetCoverX = x
    this.targetCoverY = y
    this.targetCoverWidth = width
    this.targetCoverHeight = height
    this.targetCoverRadius = radius
    this.targetCoverRootWidth = rootWidth
    this.targetCoverRootHeight = rootHeight
    this.targetCoverReady = true
  }

  coverTargetReadyForRoot(rootWidth: number, rootHeight: number): boolean {
    return this.targetCoverReady &&
      Math.abs(this.targetCoverRootWidth - rootWidth) <= 0.5 &&
      Math.abs(this.targetCoverRootHeight - rootHeight) <= 0.5
  }

  clearCoverTarget(): void {
    this.targetCoverReady = false
    this.targetCoverX = 0
    this.targetCoverY = 0
    this.targetCoverWidth = 0
    this.targetCoverHeight = 0
    this.targetCoverRadius = 0
    this.targetCoverRootWidth = 0
    this.targetCoverRootHeight = 0
  }

  markCoverResourceReady(): void {
    this.coverResourceReady = true
  }

  useSeamlessFallback(): void {
    this.mode = GalleryDetailTransitionMode.SEAMLESS
    this.targetCoverReady = false
    this.scaleX = this.collapsedScaleX
    this.scaleY = this.collapsedScaleY
    this.translateX = this.collapsedTranslateX
    this.translateY = this.collapsedTranslateY
    this.radius = this.collapsedRadius
    this.cardOpacity = 1
    this.contentOpacity = 0
    this.chromeVisible = false
    this.setCollapsedWindowBounds()
  }

  useCoverFadePopFallback(): void {
    if (!this.isCoverExpand()) {
      return
    }
    this.clearCoverTarget()
    this.coverFadePopFallback = true
    this.fallbackCoverOpacity = 0
    this.radius = 0
    this.cardOpacity = 0
    this.contentOpacity = 1
    this.chromeVisible = true
    this.clipX = 0
    this.clipY = 0
    this.clipWidth = this.rootWidth
    this.clipHeight = this.rootHeight
  }

  private setCollapsedWindowBounds(): void {
    this.radius = this.collapsedRadius
    if (this.isCoverExpand()) {
      this.clipX = this.handoffX
      this.clipY = this.handoffY
      this.clipWidth = this.handoffWidth
      this.clipHeight = this.handoffHeight
      return
    }
    // In seamless mode the content keeps its scale. The outer clip keeps the corners round.
    this.clipWidth = this.rootWidth * this.collapsedScaleX
    this.clipHeight = this.rootHeight * this.collapsedScaleY
    this.clipX = this.collapsedTranslateX + (this.rootWidth - this.clipWidth) / 2
    this.clipY = this.collapsedTranslateY + (this.rootHeight - this.clipHeight) / 2
  }

  expandWindow(screenRadius: number | BorderRadiuses = 0): void {
    if (this.heading.active) this.heading.place(true)
    this.clipX = 0
    this.clipY = 0
    this.clipWidth = this.rootWidth
    this.clipHeight = this.rootHeight
    this.radius = screenRadius
    if (this.isCoverExpand()) {
      if (this.targetCoverReady) {
        this.flightCoverX = this.targetCoverX
        this.flightCoverY = this.targetCoverY
        this.flightCoverWidth = this.targetCoverWidth
        this.flightCoverHeight = this.targetCoverHeight
        this.flightCoverRadius = this.targetCoverRadius
      }
      return
    }
    this.scaleX = 1
    this.scaleY = 1
    this.translateX = 0
    this.translateY = 0
  }

  crossfadeToDetail(): void {
    if (this.isCoverExpand()) {
      return
    }
    this.cardOpacity = 0
    this.contentOpacity = 1
    this.chromeVisible = true
  }

  crossfadeToCard(): void {
    if (this.isCoverExpand()) {
      return
    }
    this.cardOpacity = 1
    this.contentOpacity = 0
    this.chromeVisible = false
  }

  revealSourceCard(): void {
    if (!this.isCoverExpand()) {
      return
    }
    this.cardOpacity = 1
    this.contentOpacity = 0
    if (this.coverFadePopFallback) {
      this.fallbackCoverOpacity = 1
    }
  }

  hideSourceCard(): void {
    if (!this.isCoverExpand()) {
      return
    }
    this.cardOpacity = 0
    this.contentOpacity = 1
    this.fallbackCoverOpacity = 0
  }

  collapseWindow(): void {
    if (this.heading.active) this.heading.place(false)
    this.setCollapsedWindowBounds()
    if (this.isCoverExpand()) {
      this.flightCoverX = this.sourceCoverX
      this.flightCoverY = this.sourceCoverY
      this.flightCoverWidth = this.sourceCoverWidth
      this.flightCoverHeight = this.sourceCoverHeight
      this.flightCoverRadius = this.sourceCoverRadius
      return
    }
    this.scaleX = this.collapsedScaleX
    this.scaleY = this.collapsedScaleY
    this.translateX = this.collapsedTranslateX
    this.translateY = this.collapsedTranslateY
  }

  markPushSettled(success: boolean): void {
    if (this.phase !== GalleryDetailTransitionPhase.OPENING) {
      return
    }
    if (!success) {
      this.finishRouteContext()
      return
    }
    this.heading.active = false
    this.phase = GalleryDetailTransitionPhase.OPEN
    this.sourceSurfaceScale = 1
    this.sourceSurfaceBrightness = 1
    this.radius = 0
    if (this.isCoverExpand()) {
      this.radius = 0
      this.cardOpacity = 0
      this.contentOpacity = 1
    }
    this.crossfadeToDetail()
  }

  beginPop(screenRadius: number | BorderRadiuses = 0): void {
    this.expandWindow(screenRadius)
    if (this.isCoverExpand()) {
      this.cardOpacity = 0
    }
    this.coverPopPrepared = false
    this.phase = GalleryDetailTransitionPhase.CLOSING
  }

  beginPostPopHandoff(): boolean {
    if (
      !this.isCoverExpand() ||
      this.phase !== GalleryDetailTransitionPhase.CLOSING ||
      (!this.independentPopSurfaceActive &&
        (!this.sourceSnapshotFreshForCurrentRoot || this.sourceSnapshot === undefined))
    ) {
      return false
    }
    // Geometry recapture now runs only after POP has activated and rendered the destination list.
    // Keep that live list visible, keep only its source card hidden, and hold the landed card overlay
    // for two rendered frames before reset swaps it for the real card. Hiding the whole list here
    // leaves a blank handoff frame because the navigation surface sits above the list snapshot.
    this.phase = GalleryDetailTransitionPhase.POST_POP_HANDOFF
    return true
  }

  postPopHandoffActive(): boolean {
    return this.phase === GalleryDetailTransitionPhase.POST_POP_HANDOFF
  }

  markPopSettled(success: boolean): void {
    if (this.phase !== GalleryDetailTransitionPhase.CLOSING) {
      return
    }
    if (success) {
      this.finishRouteContext()
      return
    }
    this.heading.active = false
    this.phase = GalleryDetailTransitionPhase.OPEN
    this.sourceSurfaceScale = 1
    this.sourceSurfaceBrightness = 1
    this.coverFadePopFallback = false
    this.fallbackCoverOpacity = 0
    this.expandWindow()
    if (this.isCoverExpand()) {
      // A cancelled pop must return to the exact settled detail presentation. The close handoff may
      // already have hidden detail content and revealed the source-card remainder, so geometry alone
      // is not enough to recover the page.
      this.radius = 0
      this.cardOpacity = 0
      this.contentOpacity = 1
      this.chromeVisible = true
    }
    this.crossfadeToDetail()
  }

  private clearCurrentFields(): void {
    this.heading = new GalleryHeadingFlight()
    this.contextRevision += 1
    this.eligible = false
    this.phase = GalleryDetailTransitionPhase.IDLE
    this.mode = GalleryDetailTransitionMode.SEAMLESS
    this.galleryId = ''
    this.routeDestinationId = ''
    this.sourceComponentId = ''
    this.sourceCoverComponentId = ''
    this.sourceSurfaceComponentId = ''
    this.preserveSourceCoverBackground = false
    this.sourceCoverRecaptureHidden = false
    this.targetCoverComponentId = ''
    this.handoffX = 0
    this.handoffY = 0
    this.handoffWidth = 0
    this.handoffHeight = 0
    this.scaleX = 1
    this.scaleY = 1
    this.translateX = 0
    this.translateY = 0
    this.radius = 0
    this.sourceSurfaceScale = 1
    this.sourceSurfaceBrightness = 1
    this.cardOpacity = 0
    this.contentOpacity = 1
    this.chromeVisible = true
    this.clipX = 0
    this.clipY = 0
    this.clipWidth = 0
    this.clipHeight = 0
    this.flightCoverX = 0
    this.flightCoverY = 0
    this.flightCoverWidth = 0
    this.flightCoverHeight = 0
    this.flightCoverRadius = 0
    this.targetCoverReady = false
    this.coverPopPrepared = false
    this.coverFadePopFallback = false
    this.fallbackCoverOpacity = 0
    this.coverResourceReady = false
    this.coverUrl = ''
    this.independentPopSurfaceActive = false
    this.rootWidth = 0
    this.rootHeight = 0
    this.collapsedScaleX = 1
    this.collapsedScaleY = 1
    this.collapsedTranslateX = 0
    this.collapsedTranslateY = 0
    this.collapsedRadius = 0
    this.sourceCoverX = 0
    this.sourceCoverY = 0
    this.sourceCoverWidth = 0
    this.sourceCoverHeight = 0
    this.sourceCoverRadius = 0
    this.targetCoverX = 0
    this.targetCoverY = 0
    this.targetCoverWidth = 0
    this.targetCoverHeight = 0
    this.targetCoverRadius = 0
    this.targetCoverRootWidth = 0
    this.targetCoverRootHeight = 0
    this.sourceSnapshotX = 0
    this.sourceSnapshotY = 0
    this.sourceSnapshotWidth = 0
    this.sourceSnapshotHeight = 0
    this.sourceSnapshotFreshForCurrentRoot = false
    this.sourceSnapshot = undefined
    this.detailSnapshot = undefined
    this.cardSnapshot = undefined
    this.coverSnapshot = undefined
  }

  private releaseCurrentSnapshots(): void {
    const sourceSnapshot: image.PixelMap | undefined = this.sourceSnapshot
    const detailSnapshot: image.PixelMap | undefined = this.detailSnapshot
    const cardSnapshot: image.PixelMap | undefined = this.cardSnapshot
    const coverSnapshot: image.PixelMap | undefined = this.coverSnapshot
    this.sourceSnapshot = undefined
    this.detailSnapshot = undefined
    this.cardSnapshot = undefined
    this.coverSnapshot = undefined
    if (sourceSnapshot !== undefined) {
      sourceSnapshot.release().catch((_error: Error) => {})
    }
    if (detailSnapshot !== undefined) {
      detailSnapshot.release().catch((_error: Error) => {})
    }
    if (cardSnapshot !== undefined) {
      cardSnapshot.release().catch((_error: Error) => {})
    }
    if (coverSnapshot !== undefined) {
      coverSnapshot.release().catch((_error: Error) => {})
    }
  }

  private releaseSuspendedContext(context: SuspendedGalleryDetailTransitionContext): void {
    if (context.sourceSnapshot !== undefined) {
      context.sourceSnapshot.release().catch((_error: Error) => {})
    }
    if (context.cardSnapshot !== undefined) {
      context.cardSnapshot.release().catch((_error: Error) => {})
    }
    if (context.coverSnapshot !== undefined) {
      context.coverSnapshot.release().catch((_error: Error) => {})
    }
  }

  reset(): void {
    this.releaseCurrentSnapshots()
    this.clearCurrentFields()
    for (let i: number = 0; i < this.suspendedContexts.length; i++) {
      this.releaseSuspendedContext(this.suspendedContexts[i])
    }
    this.suspendedContexts = []
  }
}

const GALLERY_DETAIL_TRANSITION_KEY: string = 'v2_galleryDetailTransition'

export function connectGalleryDetailTransition(): GalleryDetailTransitionState {
  return AppStorageV2.connect(
    GalleryDetailTransitionState,
    GALLERY_DETAIL_TRANSITION_KEY,
    () => new GalleryDetailTransitionState(),
  )!
}
