import { BuilderNode, FrameNode, ColorMetrics, UIContext } from '@kit.ArkUI'
import { GalleryCoverPrefetchDataSource } from '../utils/GalleryCoverPrefetchDataSource'
import { EhGallery } from '../model/EhGallery'
import { GalleryDetailTransitionCoordinator } from '../navigation/GalleryDetailTransitionCoordinator'
import { GalleryHeadingRun, connectGalleryDetailTransition, GalleryDetailTransitionState } from '../state/GalleryDetailTransitionState'
import { connectGalleryListReorder, GalleryListReorderState } from '../state/GalleryListReorderState'
import { isGalleryFeedMode, isFeedRow, isFeedOverlay, ListMode } from '../state/ListModeState'
import { connectNavStack, NavStackHolder } from '../state/NavStackHolder'
import { TagTranslationSettingsState } from '../state/TagTranslationSettingsState'
import { UserTagSignal } from '../state/UserTagSignal'
import { ThemeConstants } from '../theme/ThemeConstants'
import { CaptionField, CaptionRun, FeedBox, FeedInk, feedInk } from '../state/GalleryFeedPlane'
import { FeedCardRig } from './GalleryFeedMotionRig'
import { EhThumbnail } from './EhThumbnail'
import { EhConstants } from '../constants/EhConstants'
import { RatingStars } from './RatingStars'
import { GallerySimpleCard } from './GallerySimpleCard'
import { GalleryCard } from './GalleryCard'
import { GalleryCoverCount, GalleryGridCard } from './GalleryGridCard'
import { GalleryWaterfallCard } from './GalleryWaterfallCard'
import {
  CATEGORY_BADGE_TEXT_ANGLE,
  CATEGORY_BADGE_COMPACT_TEXT_CENTER_X_RATIO,
  CATEGORY_BADGE_COMPACT_TEXT_CENTER_Y_RATIO,
  GalleryCategoryCornerBadge,
} from './GalleryCategoryCornerBadge'

// The window retains this object and its keyed card across layout changes.
// The caption may change mode. The bitmap, clip and hit target never do.
@ObservedV2
export class FeedCell {
  readonly id: string
  advancing: boolean = false
  readonly rig: FeedCardRig = new FeedCardRig()
  flightBox?: FeedBox = undefined
  @Trace rigEpoch: number = 0
  @Trace box: FeedBox
  @Trace leaving: boolean = false
  @Trace row: EhGallery
  @Trace focused: boolean = false
  @Trace inMotion: boolean = false
  get mode(): string { return this.box.mode }
  get incoming(): string {
    if (!this.inMotion || this.targetKnown || !this.measureKey || this.measureKey.startsWith(this.mode + ':')) return ''
    return this.measureKey.split(':')[0]
  }
  get textWidth(): number { return this.box.width - this.box.textX }
  @Trace targetWidth: number
  @Trace targetKnown: boolean = false
  @Trace measureWidth: number
  @Trace measureKey: string

  constructor(id: string, box: FeedBox, key: string, row: EhGallery) {
    this.row = row
    this.id = id
    this.box = box
    this.targetWidth = box.width
    this.measureWidth = box.width - box.textX
    this.measureKey = key
  }
}

@ObservedV2
export class GalleryFeedLayout {
  @Trace mode: string = ListMode.LIST
  @Trace rows: Map<string, EhGallery> = new Map<string, EhGallery>()
  @Trace revision: number = 0
  position?: (index: number) => number

  // Each retained page owns its subscription. Rebinding between feed modes
  // would publish a data change in the middle of a layout-only transition.
  private bound: boolean = false
  moving: boolean = false

  static supports(mode: string): boolean {
    return isGalleryFeedMode(mode)
  }

  bind(source: GalleryCoverPrefetchDataSource, scope: string, mode: string): void {
    if (!GalleryFeedLayout.supports(mode)) {
      this.detach(source)
      return
    }
    this.mode = mode
    if (this.bound) return
    this.bound = true
    source.bindFeed((row: EhGallery): string => scope + ':' + row.gid,
      (rows: EhGallery[]): void => this.replace(rows))
  }

  detach(source: GalleryCoverPrefetchDataSource): void {
    if (!this.bound) return
    this.bound = false
    source.bindFeed()
    this.replace([])
  }

  replace(rows: EhGallery[]): void {
    const next = new Map<string, EhGallery>()
    rows.forEach((row: EhGallery): void => { next.set(row.gid, row) })
    this.rows = next
    this.revision++
  }
}

interface CaptionInput {
  key: string
  gallery: EhGallery
  width: number
  tagSig: UserTagSignal
  tagTranslation: TagTranslationSettingsState
}

// r35 f1377: a hidden sibling still had a layout at the visible origin.
// Layout the actual off-tree caption once. Blank, wrapped tags and fixed
// clipping belong to ListInfo, so the row footer cannot be inferred from
// cover height. FrameNode offsets are vp, constraints and sizes are px.
function captionPositions(node: FrameNode, x: number, y: number, parts: Map<string, CaptionField>): void {
  const id = node.getId()
  if (id && id.startsWith('feed-probe:')) {
    parts.set(id.slice('feed-probe:'.length), { x, y, size: 0, alpha: 1 })
  }
  const count = node.getChildrenCount()
  for (let i = 0; i < count; i++) {
    const child = node.getChild(i)
    if (!child) continue
    const pos = child.getPositionToParent()
    captionPositions(child, x + Number(pos.x), y + Number(pos.y), parts)
  }
}

export function measureFeedCaption(ui: UIContext, cell: FeedCell, gallery: EhGallery,
  tagSig: UserTagSignal, tagTranslation: TagTranslationSettingsState,
  parts?: Map<string, CaptionField>): number {
  const width = ui.vp2px(cell.measureWidth)
  const input: CaptionInput = { key: parts ? 'feed-probe' : '', gallery: gallery, width: cell.targetWidth,
    tagSig: tagSig, tagTranslation: tagTranslation }
  const node = new BuilderNode<[CaptionInput]>(ui)
  try {
    if ((parts ? cell.mode : cell.incoming) === ListMode.LIST) {
      node.build(wrapBuilder<[CaptionInput]>(detachedListCaption), input)
    } else {
      node.build(wrapBuilder<[CaptionInput]>(detachedWaterfallCaption), input)
    }
    const root = node.getFrameNode()
    if (!root) return 0
    root.measure({ minSize: { width: width, height: 0 }, maxSize: { width: width, height: Infinity },
      percentReference: { width: width, height: 0 } })
    const size = root.getMeasuredSize()
    if (parts && root.layout) {
      root.layout({ x: 0, y: 0 })
      captionPositions(root, 0, 0, parts)
    }
    return size.width > 0 && Number.isFinite(size.height) && size.height > 0 ? ui.px2vp(size.height) : 0
  } catch (_error) {
    // Never cache an estimate as a measured height. The live caption
    // still reports a natural size when the actual mode reaches it.
    return 0
  } finally {
    node.dispose()
  }
}

export interface CachedTitleLayout {
  breaks: number[]
  visible: number
  mark?: CaptionRun
}

class CaptionLayout {
  value: string
  ink: FeedInk
  controller: TextController = new TextController()
  breaks: number[] = []
  visible: number
  mark?: CaptionRun

  constructor(value: string, ink: FeedInk) {
    this.value = value
    this.visible = value.length
    this.ink = ink
  }

  applyCached(cached: CachedTitleLayout): void {
    this.breaks = cached.breaks.slice()
    this.visible = cached.visible
    this.mark = cached.mark ? { value: cached.mark.value, ellipsis: cached.mark.ellipsis,
      x: cached.mark.x, y: cached.mark.y, alpha: cached.mark.alpha } : undefined
  }

  toCached(): CachedTitleLayout {
    return {
      breaks: this.breaks.slice(),
      visible: this.visible,
      mark: this.mark ? { value: this.mark.value, ellipsis: this.mark.ellipsis,
        x: this.mark.x, y: this.mark.y, alpha: this.mark.alpha } : undefined,
    }
  }

  measure(ui: UIContext, node: BuilderNode<[CaptionLayout]>): boolean {
    const width = ui.vp2px(this.ink.width)
    node.build(wrapBuilder<[CaptionLayout]>(detachedTitle), this)
    const root = node.getFrameNode()
    if (!root) return false
    root.measure({ minSize: { width, height: 0 }, maxSize: { width, height: Infinity },
      percentReference: { width, height: 0 } })
    root.layout({ x: 0, y: 0 })
    const layout = this.controller.getLayoutManager()
    const n = layout.getLineCount()
    if (!n) return false
    for (let i = 1; i < n; i++) this.breaks.push(layout.getLineMetrics(i).startIndex)
    if (n === this.ink.lines) {
      const bold = this.ink.style === ListMode.WATERFALL_COMPACT
      const natural = ui.getMeasureUtils().measureTextSize({ textContent: this.value, fontSize: this.ink.size,
        fontWeight: bold ? 500 : 400, constraintWidth: this.ink.width, lineHeight: this.ink.line })
      if (Number(natural.height) > Math.ceil(ui.vp2px(this.ink.line * n))) {
        const tail = GalleryHeadingRun.tail(ui, this.controller)
        if (tail.end <= 0 || tail.end >= this.value.length) return false
        this.visible = tail.end
        this.breaks.push(tail.end)
        this.mark = { value: '…', ellipsis: true, x: tail.x, y: this.ink.line * (n - 1), alpha: 1 }
      }
    }
    return true
  }

  split(ui: UIContext, cuts: number[]): CaptionRun[] {
    const result: CaptionRun[] = []
    let start = 0
    for (const end of cuts) {
      if (end === start) continue
      if (start >= this.visible) break
      const x = GalleryHeadingRun.left(ui, this.controller, start, end)
      if (x < 0) return []
      const y = this.ink.line * this.breaks.filter((n: number) => n <= start).length
      result.push({ value: this.value.slice(start, end), x, y, alpha: 1 })
      start = end
    }
    return result
  }
}

// Measure the endpoint with its actual line budget, including truncation.
@Builder
function detachedTitle(input: CaptionLayout) {
  Text(input.value, { controller: input.controller })
    .fontSize(input.ink.size)
    .fontWeight(input.ink.style === ListMode.WATERFALL_COMPACT ? FontWeight.Medium : FontWeight.Normal)
    .maxLines(input.ink.lines)
    .textOverflow({ overflow: TextOverflow.Ellipsis })
    .lineHeight(input.ink.line)
    .width('100%')
}

export interface TitleRunPairCache {
  start: CaptionRun[]
  end: CaptionRun[]
}

export function measureTitleRuns(ui: UIContext, value: string, a?: FeedInk, b?: FeedInk,
  pairCache?: Map<string, TitleRunPairCache>, cacheKeyPrefix?: string): void {
  if (!a || !b || !a.alpha || !b.alpha || !value || value.includes('\n') ||
    (a.width === b.width && a.size === b.size && !a.runs)) return
  const pairKey = pairCache && cacheKeyPrefix && !a.runs ?
    cacheKeyPrefix + '|' + a.style + ':' + a.width.toFixed(1) + ':' + a.size + ':' + a.lines +
    '>' + b.style + ':' + b.width.toFixed(1) + ':' + b.size + ':' + b.lines : ''
  if (pairKey && pairCache) {
    const hit = pairCache.get(pairKey)
    if (hit) {
      a.runs = hit.start.map((r: CaptionRun): CaptionRun => {
        return { value: r.value, x: r.x, y: r.y, alpha: r.alpha, ellipsis: r.ellipsis }
      })
      b.runs = hit.end.map((r: CaptionRun): CaptionRun => {
        return { value: r.value, x: r.x, y: r.y, alpha: r.alpha, ellipsis: r.ellipsis }
      })
      return
    }
  }
  // A single line at both ends needs no detached paragraph.
  const wraps = (ink: FeedInk): boolean => {
    const measure = ui.getMeasureUtils()
    const weight = ink.style === ListMode.WATERFALL_COMPACT ? 500 : 400
    const full = measure.measureTextSize({ textContent: value, fontSize: ink.size, fontWeight: weight,
      constraintWidth: ink.width })
    const single = measure.measureTextSize({ textContent: value, fontSize: ink.size, fontWeight: weight })
    return Number(full.height) > Number(single.height)
  }
  if (!a.runs && !wraps(a) && !wraps(b)) return
  const left = new BuilderNode<[CaptionLayout]>(ui)
  const right = new BuilderNode<[CaptionLayout]>(ui)
  try {
    const from = new CaptionLayout(value, a)
    const to = new CaptionLayout(value, b)
    if (!to.measure(ui, right)) return
    if (a.runs) {
      let offset = 0
      for (const span of a.runs) {
        if (span.ellipsis) {
          from.mark = span
          continue
        }
        if (offset) from.breaks.push(offset)
        offset += span.value.length
      }
    } else if (!from.measure(ui, left)) return
    if (!from.breaks.length && !to.breaks.length) return
    const cuts = GalleryHeadingRun.cuts(value, from.breaks, to.breaks)
    const start = a.runs ? a.runs.filter((span: CaptionRun): boolean => !span.ellipsis) : from.split(ui, cuts)
    const end = to.split(ui, cuts)
    if (!start.length || !end.length) return
    // Fields visible at one end only use the same ownership as date and
    // uploader. Common text retains one glyph run and both actual origins.
    const absent = (span: CaptionRun): CaptionRun => {
      return { value: span.value, x: span.x, y: span.y, alpha: 0, ellipsis: span.ellipsis }
    }
    if (a.runs && start.some((r: CaptionRun, i: number) => i < end.length && r.value !== end[i].value)) return
    while (start.length < end.length) start.push(absent(end[start.length]))
    while (end.length < start.length) end.push(absent(start[end.length]))
    if (from.mark || to.mark) {
      start.push(from.mark ?? absent(to.mark!))
      end.push(to.mark ?? absent(from.mark!))
    }
    if (start.length === end.length) {
      a.runs = start
      b.runs = end
      if (pairKey && pairCache) {
        pairCache.set(pairKey, {
          start: start.map((r: CaptionRun): CaptionRun => {
            return { value: r.value, x: r.x, y: r.y, alpha: r.alpha, ellipsis: r.ellipsis }
          }),
          end: end.map((r: CaptionRun): CaptionRun => {
            return { value: r.value, x: r.x, y: r.y, alpha: r.alpha, ellipsis: r.ellipsis }
          }),
        })
      }
    }
  } catch (_) {
    // An unavailable layout keeps the regular Text path.
  } finally {
    left.dispose()
    right.dispose()
  }
}

// The adaptive list floor belongs to the destination width, even when the
// same child is placed at the current animated width (r27, 4419204). No animated
// minHeight/maxHeight on this subtree: ArkUI can retain the previous
// constraint even after a second measure with an omitted height (r25).
@ComponentV2
struct FeedCaption {
  @Require @Param available: number
  @Require @Param target: number
  @Require @Param measurement: string
  @Event measured: (key: string, height: number) => void = () => {}
  @BuilderParam content: () => void
  @Param targetKnown: boolean = false
  @Param room: number = 0
  @Param clearance: number = 0
  private shift: number = 0
  private stats: GalleryListReorderState = connectGalleryListReorder()

  onMeasureSize(_self: GeometryInfo, children: Measurable[], _constraints: ConstraintSizeOptions): SizeResult {
    if (!children[0]) return { width: this.available, height: 0 }
    // The first waterfall frame can have less room than both tag rows.
    // Never inherit that temporary height when measuring either width.
    // Only the destination's natural height goes into the plane cache.
    // Always leave this same child measured at its actual drawing width.
    const key = this.measurement
    // During motion the target width is constant. Once sampled, only
    // remeasure the drawing width. At rest the single real measure still
    // observes later title/tag changes.
    // A wrapping title can acquire an extra line between column widths.
    // Spend only the gap above the caption, never the image or neighbour.
    const place = (size: SizeResult): SizeResult => {
      this.shift = Math.min(this.clearance, Math.max(0, Number(size.height) - this.room))
      return size
    }
    if (this.stats?.feedTick) this.stats.feedMeasures++
    if (key.length > 0 && (!this.targetKnown || this.target === this.available)) {
      if (this.stats?.feedTick && this.target !== this.available) this.stats.feedExtraMeasures++
      const size = children[0].measure({ minWidth: this.target, maxWidth: this.target, minHeight: 0, maxHeight: Infinity })
      const height = Number(size.height)
      Promise.resolve().then((): void => this.measured(key, height))
      if (this.target === this.available) return place(size)
    }
    return place(children[0].measure({ minWidth: this.available, maxWidth: this.available, minHeight: 0, maxHeight: Infinity }))
  }

  onPlaceChildren(_self: GeometryInfo, children: Layoutable[], _constraints: ConstraintSizeOptions): void {
    children[0]?.layout({ x: 0, y: -this.shift })
  }

  build() {
    this.content()
  }
}

@ComponentV2
export struct GalleryFeedCard {
  @Param highlightPrimary: boolean = true;
  @Require @Param feed: GalleryFeedLayout;
  @Require @Param scope: string;
  @Require @Param tagSig: UserTagSignal;
  @Require @Param tagTranslation: TagTranslationSettingsState;
  @Local private detailTransition: GalleryDetailTransitionState = connectGalleryDetailTransition()
  @Local private nav: NavStackHolder = connectNavStack()
  @Require @Param cell: FeedCell
  @Event measured: (key: string, height: number) => void = () => {}
  private reorder: GalleryListReorderState = connectGalleryListReorder()

  @Computed
  get gallery(): EhGallery {
    return this.feed.rows.get(this.cell.id) ?? this.cell.row
  }

  @Computed
  get rigActive(): boolean {
    return this.cell.rigEpoch >= 0 && this.cell.inMotion && this.cell.rig.active
  }

  // flightBox is a plain field, so a @Computed here would cache the ink of the
  // card's first flight forever. Read the current flight on every render.
  get flightInk(): FeedInk {
    const box = this.cell.flightBox ?? this.cell.box
    return box.ink ?? feedInk(box, 0, 0)
  }

  get ink(): FeedInk {
    return this.rigActive ? this.flightInk : (this.cell.box.ink ?? feedInk(this.cell.box, 0, 0))
  }

  @Builder
  private MovingTitleRig(value: string, index: number) {
    Text(value)
      .fontSize(this.cell.rig.baseTitleSize)
      .lineHeight(this.cell.rig.baseTitleLine > 0 ? this.cell.rig.baseTitleLine : undefined)
      .maxLines(index < 0 ? this.cell.rig.baseTitleLines : 1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .fontColor(this.cell.rig.baseTitleStyle === ListMode.WATERFALL_COMPACT ?
        ThemeConstants.TEXT_ON_BRAND : $r('sys.color.font_primary'))
      .fontWeight(this.cell.rig.baseTitleStyle === ListMode.WATERFALL_COMPACT ? FontWeight.Medium : FontWeight.Normal)
      .position(index < 0 ?
        { x: this.cell.rig.title.baseX, y: this.cell.rig.title.baseY } :
        { x: this.cell.rig.titleRuns[index].baseX, y: this.cell.rig.titleRuns[index].baseY })
      .width(index < 0 ? this.cell.rig.baseTitleW : undefined)
      .attributeModifier(index < 0 ? this.cell.rig.title : this.cell.rig.titleRuns[index])
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no')
  }

  @Builder
  private MovingTitle(value: string, index: number) {
    Text(value)
      .fontSize(this.ink.size)
      .lineHeight(this.ink.line)
      .maxLines(index < 0 ? this.ink.lines : 1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .fontColor(this.ink.style === ListMode.WATERFALL_COMPACT ?
        ThemeConstants.TEXT_ON_BRAND : $r('sys.color.font_primary'))
      .fontWeight(this.ink.style === ListMode.WATERFALL_COMPACT ? FontWeight.Medium : FontWeight.Normal)
      .position({ x: this.ink.x + (this.ink.runs?.[index]?.x ?? 0),
        y: this.ink.y + (this.ink.runs?.[index]?.y ?? 0) })
      .width(index < 0 ? this.ink.width : undefined)
      .opacity(this.ink.alpha * (this.ink.runs?.[index]?.alpha ?? 1))
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no')
  }

  private keyForWork(): string {
    return `${this.scope}:${this.cell.id}`
  }

  // The plane publishes a new box on every tick. Static layout branches,
  // source IDs and heading ownership change only at their own boundaries.
  @Computed
  get cardMode(): string {
    return this.rigActive && this.cell.rig.rigMode ? this.cell.rig.rigMode : this.cell.mode
  }

  @Computed
  get headingMoving(): boolean {
    return this.rigActive ? (this.cell.flightBox?.travelling === true) : (this.cell.box.travelling === true)
  }

  private row(): boolean {
    return isFeedRow(this.cardMode)
  }

  private simple(): boolean {
    return this.cardMode === ListMode.SIMPLE_LIST
  }

  private wall(): boolean {
    return this.cardMode === ListMode.COVER_WALL
  }

  private selected(): boolean {
    return this.highlightPrimary && this.nav.isPrimaryPaneGallerySelected(this.gallery.gid, this.gallery.token)
  }

  private grid(): boolean {
    return this.cardMode === ListMode.GRID
  }

  private source(): string {
    return GalleryDetailTransitionCoordinator.sourceId(this.scope, this.cardMode, this.cell.id)
  }

  private hidden(): boolean {
    return this.detailTransition.hidesSource(this.source(), this.nav.isSplitMode)
  }

  private ratio(): number {
    return this.cell.box.coverWidth / this.cell.box.coverHeight
  }

  // R74 menu 317–320: the caption has already moved right, but its
  // former lower slot is still reserved for layout and reversal. Paint
  // the two real children, never the unoccupied corner below the cover.
  private sideCaption(): boolean {
    return this.cardMode === ListMode.LIST && this.cell.box.height > this.cell.box.coverHeight
  }

  // R76 menu 6: switching back to a lower caption leaves the old side
  // column in the interpolated bounds. It is not part of the cover.
  private splitSurface(): boolean {
    return this.headingMoving || this.sideCaption() || (!this.row() && !isFeedOverlay(this.cardMode) &&
      this.cell.box.width > this.cell.box.coverWidth)
  }

  private captionGap(): number {
    return this.splitSurface() && !this.row() ?
      Math.max(0, this.cell.box.textY - this.cell.box.coverHeight - this.cell.box.insetY) : 0
  }

  private cardColor(): ResourceColor {
    return this.selected() ? $r('app.color.navigation_item_selected') :
      this.simple() ? Color.Transparent : $r('app.color.card_background')
  }

  // Keep the taller reversal reserve on the host, not on the painted
  // surface. Otherwise the lower two original corners snap in at rest.
  private paintedHeight(): number {
    if (this.headingMoving && this.ink.list > 0 && this.ink.surfaceHeight !== undefined) {
      return Math.max(this.cell.box.coverHeight, this.ink.metaY + this.ink.surfaceHeight)
    }
    return this.cell.box.height
  }

  private radius(): number {
    if (this.headingMoving && this.ink.list > 0) {
      return ThemeConstants.RADIUS_MD * this.ink.list + ThemeConstants.RADIUS_CARD * this.ink.regular +
        (this.ink.tile - this.ink.regular) * ThemeConstants.GALLERY_GRID_CARD_RADIUS
    }
    if (this.simple()) return 0
    if (this.row()) return ThemeConstants.RADIUS_MD
    return this.grid() || this.wall() ? ThemeConstants.GALLERY_GRID_CARD_RADIUS : ThemeConstants.RADIUS_CARD
  }

  // At rest the card clips the left pair in a list and the top pair in
  // waterfall. Those edges separate in flight (R119 1132). Carry exactly
  // those corners on the cover itself, including its fill and badges. The
  // original inner thumbnail still rounds its own bottom edge separately.
  private movingCoverEdge(): boolean {
    return this.headingMoving && this.ink.regular > 0 && (this.ink.list > 0 || this.ink.simple > 0)
  }

  private coverCorners(): BorderRadiuses | number {
    if (!this.movingCoverEdge()) {
      return this.grid() ? ThemeConstants.THUMB_RADIUS : 0
    }
    // R121 849–850: the simple row has only the rounded thumbnail, no
    // square card fill. Carry its corners and clear backing on reversal too.
    const simple = ThemeConstants.THUMB_RADIUS * this.ink.simple
    const left = ThemeConstants.RADIUS_MD * this.ink.list
    const top = ThemeConstants.RADIUS_CARD * this.ink.regular
    return { topLeft: left + top + simple, topRight: top + simple, bottomLeft: left + simple, bottomRight: simple }
  }

  private coverFill(): ResourceColor {
    if (!this.splitSurface()) return Color.Transparent
    if (this.movingCoverEdge() && this.ink.simple > 0 && !this.selected()) {
      return this.tint(Color.Transparent, this.cardColor(), 1 - this.ink.simple)
    }
    return this.cardColor()
  }

  // Single persistent cover subtree across rest and motion so EhThumbnail /
  // EhImageKnifeImage never unmount or re-trigger loading spinners.
  @Builder
  private Cover() {
    Stack({ alignContent: Alignment.TopEnd }) {
      EhThumbnail({
        url: this.gallery.thumbUrl,
        retainCoverBitmap: true,
        feedSlot: true,
        feedRigActive: this.rigActive,
        feedClipId: this.keyForWork() + ':clip',
        feedClipUpdater: this.rigActive ? this.cell.rig.thumbClip : undefined,
        feedImageUpdater: this.rigActive ? this.cell.rig.image : undefined,
        feedCachedImageUpdater: this.rigActive ? this.cell.rig.cachedImage : undefined,
        feedOverlayUpdater: this.rigActive ? this.cell.rig.coverOverlay : undefined,
        feedBaseImageWidth: this.rigActive ? this.cell.rig.baseImgW : 0,
        feedBaseImageHeight: this.rigActive ? this.cell.rig.baseImgH : 0,
        coverRatio: this.rigActive ? this.cell.rig.baseImgW / Math.max(1, this.cell.rig.baseImgH) : this.ratio(),
        sourceWidth: this.gallery.imgWidth,
        sourceHeight: this.gallery.imgHeight,
        feedBox: this.rigActive ? this.cell.flightBox : this.cell.box,
        containFit: this.rigActive ? (this.cell.flightBox ?
          (this.cell.flightBox.imageWidth < this.cell.flightBox.coverWidth ||
            this.cell.flightBox.imageHeight < this.cell.flightBox.coverHeight) : false) :
          (this.cell.box.imageWidth < this.cell.box.coverWidth ||
            this.cell.box.imageHeight < this.cell.box.coverHeight),
        letterboxBackground: true,
        radius: this.rigActive ? 0 : (this.wall() ? ThemeConstants.GALLERY_GRID_CARD_RADIUS :
          this.cardMode === ListMode.LIST ? 0 : ThemeConstants.THUMB_RADIUS * (1 - this.ink.list)),
        surfaceId: GalleryDetailTransitionCoordinator.sourceCoverId(this.scope, this.cardMode, this.cell.id),
      })
        .brightness(isFeedOverlay(this.cardMode) && this.selected() ? 0.86 : 1)
      if (this.cardMode === ListMode.WATERFALL_COMPACT) {
        Stack({ alignContent: Alignment.BottomStart }) {
          GalleryWaterfallCard({ gallery: this.gallery, captionOnly: true, headingMoving: this.headingMoving, transitionCoverId: this.source() + '-cover', compact: true,
            reorderKey: this.keyForWork(), tagSig: this.tagSig, tagTranslation: this.tagTranslation })
        }
        .width('100%')
        .height('100%')
        .attributeModifier(this.rigActive ? this.cell.rig.compactOverlay : undefined)
        .hitTestBehavior(HitTestMode.Transparent)
      }
      if (!this.row()) {
        if (this.grid() || this.wall()) {
          Stack({ alignContent: Alignment.TopStart }) {
            GalleryCategoryCornerBadge({ category: this.gallery.category,
              translated: (this.rigActive ? this.cell.rig.hasMovingFooter : this.movingFooter()) ? '' : this.gallery.translated,
              textCenterXRatio: CATEGORY_BADGE_COMPACT_TEXT_CENTER_X_RATIO,
              textCenterYRatio: CATEGORY_BADGE_COMPACT_TEXT_CENTER_Y_RATIO })
          }
          .opacity(this.rigActive ? 1 : (1 - this.ink.simple - this.ink.list))
          .translate(this.rigActive ? undefined : { x: this.reorder.edgeOffset(this.keyForWork(), false) })
          .attributeModifier(this.rigActive ? this.cell.rig.badge : undefined)
          .hitTestBehavior(HitTestMode.None)
        } else {
          Stack({ alignContent: Alignment.TopStart }) {
            GalleryCategoryCornerBadge({ category: this.gallery.category,
              translated: (this.rigActive ? this.cell.rig.hasMovingFooter : this.movingFooter()) ? '' : this.gallery.translated,
              topRightRadius: ThemeConstants.RADIUS_CARD })
          }
          .opacity(this.rigActive ? 1 : (1 - this.ink.simple - this.ink.list))
          .translate(this.rigActive ? undefined : { x: this.reorder.edgeOffset(this.keyForWork(), false) })
          .attributeModifier(this.rigActive ? this.cell.rig.badge : undefined)
          .hitTestBehavior(HitTestMode.None)
        }
        if (!(this.rigActive ? this.cell.rig.hasMovingFooter : this.movingFooter()) && !isFeedOverlay(this.cardMode)) {
          Stack({ alignContent: Alignment.TopEnd }) {
            GalleryCoverCount({ gallery: this.gallery, reorderKey: this.keyForWork(),
              tileOpacity: this.rigActive ? 1 : this.ink.tile })
          }
          .width('100%')
          .height('100%')
          .attributeModifier(this.rigActive ? this.cell.rig.coverCount : undefined)
          .hitTestBehavior(HitTestMode.None)
        }
      }
    }
    .position(this.rigActive ? { x: this.cell.rig.cover.baseX, y: this.cell.rig.cover.baseY } :
      { x: this.cell.box.insetX, y: this.cell.box.insetY })
    .width(this.rigActive ? this.cell.rig.maxCoverW : this.cell.box.coverWidth)
    .height(this.rigActive ? this.cell.rig.maxCoverH : this.cell.box.coverHeight)
    .backgroundColor(this.rigActive ? Color.Transparent : this.coverFill())
    .borderRadius(this.rigActive ? 0 : this.coverCorners())
    .clip(this.rigActive ? false : this.movingCoverEdge())
    .id(this.grid() ? this.source() : this.keyForWork() + ':cover')
    .visibility(this.grid() && this.hidden() ? Visibility.Hidden : Visibility.Visible)
    .attributeModifier(this.rigActive ? this.cell.rig.cover : this.reorder.coverModifierFor(this.keyForWork(), 0))
  }

  private movingFooter(): boolean {
    return this.headingMoving && !!this.ink.pages && ((!this.row() && this.ink.simple > 0) || this.ink.list > 0)
  }

  private tint(from: ResourceColor, to: ResourceColor, amount: number): ResourceColor {
    if (amount <= 0) return from
    if (amount >= 1) return to
    try {
      const b = ColorMetrics.resourceColor(to)
      if (from === Color.Transparent) return ColorMetrics.rgba(b.red, b.green, b.blue, amount * b.alpha / 255).color
      const a = ColorMetrics.resourceColor(from)
      const mix = (start: number, end: number): number => Math.round(start + (end - start) * amount)
      return ColorMetrics.rgba(mix(a.red, b.red), mix(a.green, b.green), mix(a.blue, b.blue),
        mix(a.alpha, b.alpha) / 255).color
    } catch (_) {
      // Let ArkUI resolve the original resource during a theme reload.
      return from
    }
  }

  private pagePad(): number {
    return (7 + (this.ink.favorite ? ThemeConstants.FONT_SIZE_BODY + ThemeConstants.SPACE_XS : 0)) * this.ink.tile
  }

  @Builder
  private MovingFooterRig() {
    if (this.ink.category && (!this.row() || this.cell.rig.isListFlight)) {
      Column()
        .width(Math.max(0.1, this.cell.rig.catTextW + 2 * ThemeConstants.SPACE_SM))
        .height(Math.max(0.1, this.cell.rig.catTextH + 6))
        .backgroundColor(EhConstants.categoryColor(this.gallery.category))
        .position({ x: this.cell.rig.categoryBg.baseX, y: this.cell.rig.categoryBg.baseY })
        .attributeModifier(this.cell.rig.categoryBg)
        .hitTestBehavior(HitTestMode.None)
      Text(this.gallery.category)
        .fontSize(this.cell.rig.baseCatSize)
        .fontWeight(this.ink.style === ListMode.LIST ? FontWeight.Medium : FontWeight.Normal)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .position({ x: this.cell.rig.category.baseX, y: this.cell.rig.category.baseY })
        .attributeModifier(this.cell.rig.category)
        .hitTestBehavior(HitTestMode.None)
    }
    if (this.cell.rig.hasMovingFooter && this.ink.pages) {
      Column()
        .width(Math.max(0.1, this.cell.rig.pagesTextW + 14 +
          (this.cell.rig.hasFav ? ThemeConstants.FONT_SIZE_BODY + ThemeConstants.SPACE_XS : 0)))
        .height(Math.max(0.1, this.cell.rig.pagesTextH + 6))
        .position({ x: this.cell.rig.pagesBg.baseX, y: this.cell.rig.pagesBg.baseY })
        .attributeModifier(this.cell.rig.pagesBg)
        .hitTestBehavior(HitTestMode.None)
      Text(`${this.gallery.fileCount}P`)
        .fontSize(this.cell.rig.basePagesSize)
        .fontWeight(isFeedRow(this.ink.style) ? FontWeight.Normal : FontWeight.Medium)
        .position({ x: this.cell.rig.pages.baseX, y: this.cell.rig.pages.baseY })
        .attributeModifier(this.cell.rig.pages)
        .hitTestBehavior(HitTestMode.None)
      if (this.ink.favorite) {
        Stack({ alignContent: Alignment.TopStart }) {
          SymbolGlyph($r('sys.symbol.heart_fill'))
            .fontSize(this.cell.rig.baseFavSize)
            .fontColor([this.gallery.favcat.length > 0 ?
              EhConstants.favCatColor(this.gallery.favcat) : ThemeConstants.FAV_HEART_DEFAULT])
        }
        .position({ x: this.cell.rig.favorite.baseX, y: this.cell.rig.favorite.baseY })
        .attributeModifier(this.cell.rig.favorite)
        .hitTestBehavior(HitTestMode.None)
      }
      if (this.ink.language) {
        Text(this.gallery.translated)
          .fontSize(this.cell.rig.baseLangSize)
          .fontWeight(isFeedRow(this.ink.style) ? FontWeight.Normal : FontWeight.Bold)
          .maxLines(1)
          .textAlign(TextAlign.Center)
          .markAnchor({ x: '50%', y: '50%' })
          .position({ x: this.cell.rig.language.baseX, y: this.cell.rig.language.baseY })
          .attributeModifier(this.cell.rig.language)
          .hitTestBehavior(HitTestMode.None)
      }
    }
  }

  @Builder
  private MovingFieldsRig() {
    if (this.ink.date) {
      Text(this.gallery.postTime)
        .fontSize(this.cell.rig.baseDateSize)
        .fontColor(this.ink.style === ListMode.SIMPLE_LIST || this.ink.style === ListMode.LIST ?
          $r('sys.color.font_tertiary') : $r('sys.color.font_secondary'))
        .decoration({ type: this.gallery.expunged ? TextDecorationType.LineThrough : TextDecorationType.None })
        .maxLines(1)
        .position({ x: this.cell.rig.date.baseX, y: this.cell.rig.date.baseY })
        .attributeModifier(this.cell.rig.date)
        .hitTestBehavior(HitTestMode.None)
    }
    if (this.ink.rating) {
      if (this.cell.rig.hasStar) {
        Stack({ alignContent: Alignment.TopStart }) {
          SymbolGlyph($r('sys.symbol.star_fill'))
            .fontSize(this.cell.rig.baseStarSize)
            .fontColor([EhConstants.ratingStarColor(this.gallery.colorRating)])
        }
        .position({ x: this.cell.rig.ratingRegular.baseX, y: this.cell.rig.ratingRegular.baseY })
        .attributeModifier(this.cell.rig.ratingRegular)
        .hitTestBehavior(HitTestMode.None)
      }
      if (this.ink.simple + this.ink.list > 0) {
        Stack({ alignContent: Alignment.TopStart }) {
          RatingStars({ rating: this.gallery.ratingFallBack, colorRating: this.gallery.colorRating,
            starSize: this.cell.rig.baseStarSize })
        }
        .position({ x: this.cell.rig.ratingRow.baseX, y: this.cell.rig.ratingRow.baseY })
        .attributeModifier(this.cell.rig.ratingRow)
        .hitTestBehavior(HitTestMode.None)
      }
    }
    if (this.ink.value) {
      Text((this.gallery.ratingFallBack || this.gallery.rating).toFixed(2))
        .fontSize(this.cell.rig.baseValueSize)
        .fontWeight(this.ink.style === ListMode.SIMPLE_LIST ? FontWeight.Normal : FontWeight.Medium)
        .fontColor(this.ink.style === ListMode.SIMPLE_LIST ? $r('sys.color.font_tertiary') : $r('sys.color.font_secondary'))
        .position({ x: this.cell.rig.value.baseX, y: this.cell.rig.value.baseY })
        .attributeModifier(this.cell.rig.value)
        .hitTestBehavior(HitTestMode.None)
    }
    if (this.ink.author) {
      Text(this.gallery.displayUploader())
        .fontSize(this.cell.rig.baseAuthorSize)
        .fontColor($r('sys.color.font_secondary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width(this.cell.rig.baseTitleW)
        .position({ x: this.cell.rig.author.baseX, y: this.cell.rig.author.baseY })
        .attributeModifier(this.cell.rig.author)
        .hitTestBehavior(HitTestMode.None)
    }
  }

  // R110 menu 5: the cover count and the simple footer were drawing
  // the same 51P. Each shared field now owns one run in card coordinates.
  @Builder
  private MovingFooter() {
    if (this.ink.category && (!this.row() || this.ink.list > 0)) {
      Text(this.gallery.category)
        .fontSize(this.ink.category.size)
        .fontWeight(this.ink.style === ListMode.LIST ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.tint($r('sys.color.font_secondary'), ThemeConstants.TEXT_ON_BRAND,
          this.ink.simple + this.ink.list))
        .padding({ left: 6 * this.ink.simple + ThemeConstants.SPACE_SM * this.ink.list,
          right: 6 * this.ink.simple + ThemeConstants.SPACE_SM * this.ink.list,
          top: this.ink.simple + 3 * this.ink.list, bottom: this.ink.simple + 3 * this.ink.list })
        .backgroundColor(this.tint(Color.Transparent, EhConstants.categoryColor(this.gallery.category),
          this.ink.simple + this.ink.list))
        .borderRadius(ThemeConstants.RADIUS_SM * this.ink.simple + ThemeConstants.LIST_TAG_RADIUS * this.ink.list)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .position({ x: this.ink.category.x, y: this.ink.category.y })
        .opacity(this.ink.category.alpha)
        .hitTestBehavior(HitTestMode.None)
    }
    if (this.movingFooter() && this.ink.pages) {
      Text(`${this.gallery.fileCount}P`)
        .fontSize(this.ink.pages.size)
        .fontWeight(isFeedRow(this.ink.style) ? FontWeight.Normal : FontWeight.Medium)
        .fontColor(this.tint($r('sys.color.font_secondary'), ThemeConstants.TEXT_ON_BRAND, this.ink.tile))
        .padding({ left: this.pagePad(), right: 7 * this.ink.tile, top: 3 * this.ink.tile, bottom: 3 * this.ink.tile })
        .borderRadius(ThemeConstants.RADIUS_MD)
        .backgroundColor(ColorMetrics.rgba(0, 0, 0, 0.48 * this.ink.tile).color)
        .position({ x: this.ink.pages.x - this.pagePad(), y: this.ink.pages.y - 3 * this.ink.tile })
        .opacity(this.ink.pages.alpha)
        .hitTestBehavior(HitTestMode.None)
      if (this.ink.favorite) {
        SymbolGlyph($r('sys.symbol.heart_fill'))
          .fontSize(this.ink.favorite.size)
          .fontColor([this.gallery.favcat.length > 0 ?
            EhConstants.favCatColor(this.gallery.favcat) : ThemeConstants.FAV_HEART_DEFAULT])
          .position({ x: this.ink.favorite.x, y: this.ink.favorite.y })
          .opacity(this.ink.favorite.alpha)
          .hitTestBehavior(HitTestMode.None)
      }
      if (this.ink.language) {
        Text(this.gallery.translated)
          .fontSize(this.ink.language.size)
          .fontWeight(isFeedRow(this.ink.style) ? FontWeight.Normal : FontWeight.Bold)
          .fontColor(this.tint($r('sys.color.font_tertiary'), ThemeConstants.TEXT_ON_BRAND, this.ink.tile))
          .maxLines(1)
          .textAlign(TextAlign.Center)
          .markAnchor({ x: '50%', y: '50%' })
          .rotate({ angle: CATEGORY_BADGE_TEXT_ANGLE * this.ink.tile })
          .position({ x: this.ink.language.x, y: this.ink.language.y })
          .opacity(this.ink.language.alpha)
          .hitTestBehavior(HitTestMode.None)
      }
    }
  }

  @Builder
  private MovingFields() {
    if (this.ink.date) {
      Text(this.gallery.postTime)
        .fontSize(this.ink.date.size)
        .fontColor(this.ink.style === ListMode.SIMPLE_LIST || this.ink.style === ListMode.LIST ?
          $r('sys.color.font_tertiary') : $r('sys.color.font_secondary'))
        .decoration({ type: this.gallery.expunged ? TextDecorationType.LineThrough : TextDecorationType.None })
        .maxLines(1)
        .position({ x: this.ink.date.x, y: this.ink.date.y })
        .opacity(this.ink.date.alpha)
        .hitTestBehavior(HitTestMode.None)
    }
    if (this.ink.rating) {
      if (this.ink.regular > 0) {
        SymbolGlyph($r('sys.symbol.star_fill'))
          .fontSize(this.ink.rating.size)
          .fontColor([EhConstants.ratingStarColor(this.gallery.colorRating)])
          .position({ x: this.ink.rating.x, y: this.ink.rating.y })
          .opacity(this.ink.regular)
          .hitTestBehavior(HitTestMode.None)
      }
      if (this.ink.simple + this.ink.list > 0) {
        RatingStars({ rating: this.gallery.ratingFallBack, colorRating: this.gallery.colorRating,
          starSize: this.ink.rating.size })
          .position({ x: this.ink.rating.x, y: this.ink.rating.y })
          .opacity(this.ink.simple + this.ink.list)
          .hitTestBehavior(HitTestMode.None)
      }
    }
    if (this.ink.value) {
      Text((this.gallery.ratingFallBack || this.gallery.rating).toFixed(2))
        .fontSize(this.ink.value.size)
        .fontWeight(this.ink.style === ListMode.SIMPLE_LIST ? FontWeight.Normal : FontWeight.Medium)
        .fontColor(this.ink.style === ListMode.SIMPLE_LIST ? $r('sys.color.font_tertiary') : $r('sys.color.font_secondary'))
        .position({ x: this.ink.value.x, y: this.ink.value.y })
        .opacity(this.ink.value.alpha)
        .hitTestBehavior(HitTestMode.None)
    }
    if (this.ink.author) {
      Text(this.gallery.displayUploader())
        .fontSize(this.ink.author.size)
        .fontColor($r('sys.color.font_secondary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width(this.ink.width)
        .position({ x: this.ink.author.x, y: this.ink.author.y })
        .opacity(this.ink.author.alpha)
        .hitTestBehavior(HitTestMode.None)
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.rigActive && (!this.row() && !isFeedOverlay(this.cardMode) || this.cell.rig.isListFlight)) {
        Column()
          .width(this.cell.rig.baseMetaW)
          .height(this.cell.rig.baseMetaH)
          .backgroundColor(this.cardColor())
          .position({ x: this.cell.rig.captionSurface.baseX, y: this.cell.rig.captionSurface.baseY })
          .attributeModifier(this.cell.rig.captionSurface)
          .hitTestBehavior(HitTestMode.None)
      }
      this.Cover()
      if (this.headingMoving && this.rigActive && this.cell.rig.isListFlight) {
        Stack({ alignContent: Alignment.TopStart }) {
          if (this.ink.tags) {
            GalleryCard({ gallery: this.gallery, flying: this.ink, rigTags: this.cell.rig.tags })
          }
          if (this.ink.note) {
            Text($r('app.string.gallery_fav_note', this.gallery.favNote))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .width(this.cell.rig.baseTitleW)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .position({ x: this.cell.rig.note.baseX, y: this.cell.rig.note.baseY })
              .attributeModifier(this.cell.rig.note)
          }
        }
        .width(this.cell.rig.baseMetaW)
        .height(this.cell.rig.baseMetaH)
        .position({ x: this.cell.rig.staticCaption.baseX, y: this.cell.rig.staticCaption.baseY })
        .attributeModifier(this.cell.rig.staticCaption)
        .hitTestBehavior(HitTestMode.None)
      } else if (this.headingMoving && !this.rigActive && this.ink.list > 0) {
        // The list and waterfall share a card surface. Follow only its
        // occupied caption rectangle, never the outer reversal reserve.
        Stack({ alignContent: Alignment.TopStart }) {
          if (this.ink.tags) {
            GalleryCard({ gallery: this.gallery, flying: this.ink })
          }
          if (this.ink.note) {
            Text($r('app.string.gallery_fav_note', this.gallery.favNote))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(this.tint($r('sys.color.font_secondary'), $r('sys.color.font_emphasize'), this.ink.list))
              .width(this.ink.width)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .position({ x: this.ink.note.x - this.ink.metaX, y: this.ink.note.y - this.ink.metaY })
              .opacity(this.ink.note.alpha)
          }
        }
        .width(this.ink.metaWidth)
        .height((this.ink.surfaceHeight ?? 0) + this.captionGap())
        .padding({ top: this.captionGap() })
        .backgroundColor(this.cardColor())
        .opacity(this.ink.tile + this.ink.list)
        .position({ x: this.ink.metaX, y: this.ink.metaY - this.captionGap() })
        .hitTestBehavior(HitTestMode.None)
      } else if (this.simple()) {
        Stack({ alignContent: Alignment.TopStart }) {
          GallerySimpleCard({ gallery: this.gallery, captionOnly: true, headingMoving: this.headingMoving, transitionCoverId: this.source() + '-cover', reorderKey: this.keyForWork() })
        }
          .width(Math.max(0, this.rigActive ? this.cell.rig.baseMetaW : this.ink.metaWidth))
          .backgroundColor(this.cell.inMotion && !this.selected() ?
            $r('sys.color.ohos_id_color_sub_background') : Color.Transparent)
          .position(this.rigActive ? { x: this.cell.rig.staticCaption.baseX, y: this.cell.rig.staticCaption.baseY } :
            { x: this.ink.metaX, y: this.ink.metaY })
          .attributeModifier(this.rigActive ? this.cell.rig.staticCaption : undefined)
        if (this.rigActive) {
          Column()
            .width(this.cell.rig.hostW)
            .height(ThemeConstants.SIMPLE_DIVIDER)
            .backgroundColor(ThemeConstants.DIVIDER)
            .position({ x: 0, y: 0 })
            .attributeModifier(this.cell.rig.divider)
            .hitTestBehavior(HitTestMode.None)
        }
      } else if (!isFeedOverlay(this.cardMode)) {
        Stack({ alignContent: Alignment.TopStart }) {
          FeedCaption({ available: this.rigActive ? this.cell.rig.staticCaptionW : this.ink.metaWidth,
            target: this.cell.measureWidth,
            targetKnown: this.rigActive ? true : this.cell.targetKnown,
            room: !this.rigActive && this.cell.inMotion && !this.row() && !this.grid() ? this.cell.box.height - this.cell.box.textY : 0,
            clearance: !this.rigActive && this.cell.inMotion && !this.row() && !this.grid() ? ThemeConstants.SPACE_SM : 0,
            measurement: !this.rigActive && this.cell.measureKey.startsWith(this.cardMode + ':') ?
              this.cell.measureKey : '',
            measured: this.measured }) {
            Row() {
              if (this.row()) {
                GalleryCard({ gallery: this.gallery, captionOnly: true, headingMoving: this.headingMoving, transitionCoverId: this.source() + '-cover',
                  listContentWidth: this.cell.targetWidth, reorderKey: this.keyForWork() })
              } else if (this.grid()) {
                GalleryGridCard({ gallery: this.gallery, captionOnly: true, headingMoving: this.headingMoving, transitionCoverId: this.source() + '-cover', reorderKey: this.keyForWork() })
              } else {
                GalleryWaterfallCard({ gallery: this.gallery, captionOnly: true, headingMoving: this.headingMoving, transitionCoverId: this.source() + '-cover', reorderKey: this.keyForWork(),
                  tagSig: this.tagSig, tagTranslation: this.tagTranslation })
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
            .id(this.keyForWork() + ':caption')
          }
        }
        .opacity(!this.rigActive && this.headingMoving ? this.ink.tile : 1)
        .padding({ top: this.rigActive ? 0 : this.captionGap() })
        .width(this.rigActive ? this.cell.rig.staticCaptionW : this.ink.metaWidth)
        .constraintSize({ minHeight: !this.rigActive && this.sideCaption() ? this.cell.box.coverHeight : 0 })
        .backgroundColor(!this.rigActive && this.splitSurface() ? this.cardColor() : Color.Transparent)
        // Only the outer card clips. A sized caption parent feeds its
        // transient remaining height back into the natural size (r28).
        .position(this.rigActive ? { x: this.cell.rig.staticCaption.baseX, y: this.cell.rig.staticCaption.baseY } :
          { x: this.ink.metaX, y: this.ink.metaY - this.captionGap() })
        .attributeModifier(this.rigActive ? this.cell.rig.staticCaption : undefined)
      }
      if (this.headingMoving) {
        if (this.rigActive) {
          this.MovingFieldsRig()
          this.MovingFooterRig()
        } else {
          this.MovingFields()
          this.MovingFooter()
        }
      }
      if (this.headingMoving && this.ink.alpha > 0) {
        if (this.ink.runs) {
          ForEach(this.ink.runs, (span: CaptionRun, i: number) => {
            if (this.rigActive) {
              this.MovingTitleRig(span.value, i)
            } else {
              this.MovingTitle(span.value, i)
            }
          }, (span: CaptionRun, i: number) => (this.rigActive ? this.cell.rigEpoch + ':' : '') + i + ':' + span.value)
        } else {
          if (this.rigActive) {
            this.MovingTitleRig(this.gallery.title(), -1)
          } else {
            this.MovingTitle(this.gallery.title(), -1)
          }
        }
      }
    }
    .width(this.rigActive ? this.cell.rig.hostW : this.cell.box.width)
    .height(this.rigActive ? this.cell.rig.hostH : this.paintedHeight())
    .backgroundColor(this.rigActive || this.wall() || this.splitSurface() ? Color.Transparent : this.cardColor())
    .border({ width: { bottom: !this.rigActive && this.simple() ? ThemeConstants.SIMPLE_DIVIDER : 0 }, color: ThemeConstants.DIVIDER })
    .id(this.grid() ? this.keyForWork() + ':body' : this.source())
    .borderRadius(this.rigActive ? 0 : this.radius())
    .clip(!this.rigActive)
    .visibility(!this.grid() && this.hidden() ? Visibility.Hidden : Visibility.Visible)
  }
}

@Builder
function detachedListCaption(input: CaptionInput) {
  Row() {
    GalleryCard({ gallery: input.gallery, captionOnly: true, reorderKey: input.key, listContentWidth: input.width })
  }
  .width('100%')
  .alignItems(VerticalAlign.Top)
}

// The generated @ReusableV2 call needs a ViewV2 receiver. A Row or an
// @Builder branch still dispatches it on the detached BuilderNode (R60).
@ComponentV2
struct WaterfallCaptionHost {
  @Require @Param input: CaptionInput

  build() {
    GalleryWaterfallCard({ gallery: this.input.gallery, captionOnly: true, reorderKey: this.input.key,
      tagSig: this.input.tagSig, tagTranslation: this.input.tagTranslation })
  }
}

@Builder
function detachedWaterfallCaption(input: CaptionInput) {
  Row() {
    WaterfallCaptionHost({ input: input })
  }
  .width('100%')
  .alignItems(VerticalAlign.Top)
}
