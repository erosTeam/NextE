import { BuilderNode, FrameNode, ColorMetrics, UIContext } from '@kit.ArkUI'
import { GalleryCoverPrefetchDataSource } from '../utils/GalleryCoverPrefetchDataSource'
import { EhGallery } from '../model/EhGallery'
import { SimpleTag } from '../model/SimpleTag'
import { GalleryDetailTransitionCoordinator } from '../navigation/GalleryDetailTransitionCoordinator'
import { GalleryHeadingRun, connectGalleryDetailTransition, GalleryDetailTransitionState } from '../state/GalleryDetailTransitionState'
import { connectGalleryListReorder, GalleryListReorderState } from '../state/GalleryListReorderState'
import { isGalleryFeedMode, isFeedRow, isFeedOverlay, ListMode } from '../state/ListModeState'
import { connectNavStack, NavStackHolder } from '../state/NavStackHolder'
import { TagTranslationSettingsState } from '../state/TagTranslationSettingsState'
import { UserTagSignal } from '../state/UserTagSignal'
import { EhUsertag } from '../model/EhMytags'
import { UserTagStore } from '../state/UserTagStore'
import { ThemeConstants } from '../theme/ThemeConstants'
import {
  CaptionField,
  CaptionRun,
  FeedBox,
  FeedInk,
  feedBoxIsContain,
  feedInk,
  feedModeUsesLetterbox,
} from '../state/GalleryFeedPlane'
import { FeedCaptionExit, FeedCardRig, FeedCommonUpdater } from './GalleryFeedMotionRig'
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
export function feedCaptionMode(rigActive: boolean, tagLayoutMode: string, cardMode: string): string {
  return rigActive && tagLayoutMode.length > 0 ? tagLayoutMode : cardMode
}

export function feedShowsStaticCaption(rigActive: boolean, tagLayoutMode: string, cardMode: string,
  simple: boolean): boolean {
  if (simple) return false
  const mode = feedCaptionMode(rigActive, tagLayoutMode, cardMode)
  return !isFeedOverlay(cardMode) || (!isFeedOverlay(mode) && mode !== ListMode.SIMPLE_LIST)
}

export function feedCaptionMeasurementKey(rigActive: boolean, measureKey: string, captionMode: string): string {
  return !rigActive && measureKey.startsWith(captionMode + ':') ? measureKey : ''
}

export function feedHeadingMoving(rigActive: boolean, flightTravelling: boolean, boxTravelling: boolean,
  holdHeading: boolean): boolean {
  // holdHeading preserves handoff ink and measurement continuity after a window
  // layout transaction; it is not a visual flight and must leave the real,
  // interactive caption subtree in charge of fields and hit targets.
  return rigActive ? flightTravelling === true : boxTravelling === true && !holdHeading
}

export function feedHidesCompactTags(rigActive: boolean, headingMoving: boolean, tagLayoutMode: string): boolean {
  // The compact cover overlay must not mount a second tag set when the real
  // waterfall/list caption already owns the tags for this flight.
  return rigActive && headingMoving &&
    (tagLayoutMode === ListMode.WATERFALL || tagLayoutMode === ListMode.LIST)
}

// Which fields the mounted real caption component owns for each owner mode.
// RigExtras renders an extra real node only when the owner component has no
// native node for that field, so one-sided fields are neither dropped nor
// bound twice.
export function feedRigNeedsExtra(owner: string, field: string): boolean {
  if (field === 'tags' || field === 'note') {
    return owner === ListMode.SIMPLE_LIST || owner === ListMode.GRID
  }
  if (field === 'star') {
    return owner === ListMode.LIST || owner === ListMode.SIMPLE_LIST || owner === ListMode.GRID
  }
  if (field === 'value') {
    return owner === ListMode.LIST || owner === ListMode.GRID
  }
  if (field === 'category') {
    return owner === ListMode.WATERFALL || owner === ListMode.GRID
  }
  if (field === 'ratingRow' || field === 'author' || field === 'favorite' ||
    field === 'language' || field === 'pages') {
    return owner === ListMode.WATERFALL || owner === ListMode.GRID
  }
  return false
}

// Grid and waterfall share one meta line: the date/page string takes that slot
// whenever it is present, so category needs an extra node only in that case.
export function feedRigNeedsCategoryExtra(owner: string, postTime: string, fileCount: string): boolean {
  if (!feedRigNeedsExtra(owner, 'category')) return false
  if (owner === ListMode.WATERFALL) return postTime.length > 0
  if (owner === ListMode.GRID) return postTime.length > 0 || fileCount.length > 0
  return false
}

interface RigExtraPos {
  x: number
  y: number
}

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
  @Trace holdHeading: boolean = false
  @Trace captionExit?: FeedCaptionExit = undefined
  get captionHost(): FeedCommonUpdater { return this.captionExit?.host ?? this.rig.staticCaption }
  get captionClip(): FeedCommonUpdater { return this.captionExit?.clip ?? this.rig.tagClip }
  get captionWidth(): number { return this.captionExit?.width ?? this.rig.staticCaptionW }
  get cardTitle(): boolean {
    return this.rigEpoch >= 0 && this.inMotion && this.rig.active && this.rig.cardTitle
  }
  get cardTitleRuns(): string[] {
    return this.cardTitle ? this.rig.titleRunTexts : []
  }
  get naturalCaptionMode(): string {
    return this.captionExit?.mode ?? (this.rigEpoch >= 0 && this.inMotion && this.rig.active ?
      this.rig.naturalCaptionMode : '')
  }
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
  @Trace viewedTime: string = ''

  constructor(id: string, box: FeedBox, key: string, row: EhGallery, viewedTime: string = '') {
    this.row = row
    this.id = id
    this.box = box
    this.targetWidth = box.width
    this.measureWidth = box.width - box.textX
    this.measureKey = key
    this.viewedTime = viewedTime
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

export function measureFeedCaption(ui: UIContext, box: FeedBox, gallery: EhGallery,
  tagSig: UserTagSignal, tagTranslation: TagTranslationSettingsState,
  parts?: Map<string, CaptionField>): number {
  const width = ui.vp2px(box.width - box.textX)
  const input: CaptionInput = { key: parts ? 'feed-probe' : '', gallery: gallery, width: box.width,
    tagSig: tagSig, tagTranslation: tagTranslation }
  const node = new BuilderNode<[CaptionInput]>(ui)
  try {
    if (box.mode === ListMode.LIST) {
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
    // Count the actual laid-out lines before pairing adds absent glyphs at
    // the opposite endpoint's coordinates. A reversal keeps its live slot.
    this.ink.runHeight = n * this.ink.line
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
  startHeight?: number
  endHeight?: number
  start: CaptionRun[]
  end: CaptionRun[]
}

export function measureTitleRuns(ui: UIContext, value: string, a?: FeedInk, b?: FeedInk,
  pairCache?: Map<string, TitleRunPairCache>, cacheKeyPrefix?: string): void {
  if (!a || !b || !a.alpha || !b.alpha || !value || value.includes('\n') ||
    (a.width === b.width && a.size === b.size && a.lines === b.lines && !a.runs)) return
  const pairKey = pairCache && cacheKeyPrefix && !a.runs ?
    cacheKeyPrefix + '|' + a.style + ':' + a.width.toFixed(1) + ':' + a.size + ':' + a.lines +
    '>' + b.style + ':' + b.width.toFixed(1) + ':' + b.size + ':' + b.lines : ''
  if (pairKey && pairCache) {
    const hit = pairCache.get(pairKey)
    if (hit) {
      a.runHeight = hit.startHeight
      b.runHeight = hit.endHeight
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
          startHeight: a.runHeight, endHeight: b.runHeight,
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

// Natural caption measurement uses the destination width while the child is placed
// at the current animated width. The child owns its height constraints: ArkUI can retain the previous
// constraint even after a second measure with an omitted height (r25).
@ComponentV2
struct FeedCaption {
  @Require @Param available: number
  @Param flow: FeedCommonUpdater | undefined = undefined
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
    // This is the drawing width only. Never cache it as a destination.
    const available = this.flow?.renderWidth(this.available) ?? this.available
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
    if (key.length > 0 && (!this.targetKnown || this.target === available)) {
      if (this.stats?.feedTick && this.target !== available) this.stats.feedExtraMeasures++
      const size = children[0].measure({ minWidth: this.target, maxWidth: this.target, minHeight: 0, maxHeight: Infinity })
      const height = Number(size.height)
      Promise.resolve().then((): void => this.measured(key, height))
      if (this.target === available) return place(size)
    }
    return place(children[0].measure({ minWidth: available, maxWidth: available, minHeight: 0, maxHeight: Infinity }))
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

  aboutToAppear(): void {
    if (!this.rigActive) {
      this.cell.rig.applyRest(this.cell.box, this.selected(), this.cardColor())
    }
  }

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

  private titleColor(): ResourceColor {
    return this.tint($r('sys.color.font_primary'), ThemeConstants.TEXT_ON_BRAND, this.ink.compact ?? 0)
  }

  private titleWeight(): number {
    const compact = Math.max(0, Math.min(1, this.ink.compact ?? 0))
    return Math.round(400 + 100 * compact)
  }

  @Builder
  private MovingTitle(value: string, index: number) {
    Text(value)
      .fontSize(this.rigActive ? this.cell.rig.baseTitleSize : this.ink.size)
      .lineHeight(this.rigActive ?
        (this.cell.rig.baseTitleLine > 0 ? this.cell.rig.baseTitleLine : undefined) : this.ink.line)
      .maxLines(this.rigActive ? (index < 0 ? this.cell.rig.baseTitleLines : 1) :
        (index < 0 ? this.ink.lines : 1))
      .textOverflow({ overflow: index < 0 ? TextOverflow.Ellipsis : TextOverflow.Clip })
      .fontColor(this.titleColor())
      .fontWeight(this.titleWeight())
      .position(this.cell.cardTitle ?
        (index < 0 ?
          { x: this.cell.rig.title.baseX, y: this.cell.rig.title.baseY } :
          { x: this.cell.rig.titleRuns[index].baseX, y: this.cell.rig.titleRuns[index].baseY }) :
        { x: this.ink.x + (this.ink.runs?.[index]?.x ?? 0),
          y: this.ink.y + (this.ink.runs?.[index]?.y ?? 0) })
      .width(this.rigActive ? (index < 0 ? this.cell.rig.baseTitleW : undefined) :
        (index < 0 ? this.ink.width : undefined))
      .attributeModifier(this.cell.cardTitle ?
        (index < 0 ? this.cell.rig.title : this.cell.rig.titleRuns[index]) : undefined)
      .opacity(index < 0 ? this.cell.rig.title.alpha : this.cell.rig.titleRuns[index].alpha)
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no')
  }

  private keyForWork(): string {
    return `${this.scope}:${this.cell.id}`
  }

  private naturalCaptionMode(): string {
    return this.cell.naturalCaptionMode
  }

  private captionMode(): string {
    return this.naturalCaptionMode() || feedCaptionMode(this.rigActive, this.cell.rig.tagLayoutMode, this.cardMode)
  }

  private showsStaticCaption(): boolean {
    return this.naturalCaptionMode() === ListMode.LIST || feedShowsStaticCaption(this.rigActive, this.cell.rig.tagLayoutMode, this.cardMode, this.simple())
  }

  // The plane publishes a new box on every tick. Static layout branches,
  // source IDs and heading ownership change only at their own boundaries.
  @Computed
  get cardMode(): string {
    return this.rigActive && this.cell.rig.rigMode ? this.cell.rig.rigMode : this.cell.mode
  }

  // flightBox is a plain field, so @Computed would cache stale values across flights.
  get headingMoving(): boolean {
    return feedHeadingMoving(this.rigActive, this.cell.flightBox?.travelling === true,
      this.cell.box.travelling === true, this.cell.holdHeading)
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

  private rigTagLabel(t: SimpleTag): string {
    return this.tagTranslation.enabled ? t.display() : t.text
  }

  private rigTagBg(t: SimpleTag): ResourceColor {
    const u: EhUsertag | undefined = UserTagStore.getInstance().lookup(t.namespace, t.text)
    if (u !== undefined && u.colorCode.length > 0) return u.colorCode
    if (u !== undefined && u.fillColor.length > 0) return u.fillColor
    if (t.backgroundColor.length > 0) return t.backgroundColor
    return $r('sys.color.ohos_id_color_button_normal')
  }

  private rigTagText(t: SimpleTag): ResourceColor {
    const u: EhUsertag | undefined = UserTagStore.getInstance().lookup(t.namespace, t.text)
    if (u !== undefined && u.textColor.length > 0) return u.textColor
    if (t.color.length > 0) return t.color
    return $r('sys.color.font_secondary')
  }

  private rigRatingText(): string {
    if (this.gallery.ratingFallBack > 0) return this.gallery.ratingFallBack.toFixed(2)
    if (this.gallery.rating > 0) return this.gallery.rating.toFixed(2)
    return ''
  }

  private rigFieldPos(baseX: number, baseY: number): RigExtraPos {
    return { x: baseX - this.cell.rig.fieldBaseMetaX, y: baseY - this.cell.rig.fieldBaseMetaY }
  }

  // Real nodes for fields absent from the mounted endpoint card (cross-mode
  // one-sided fields) and real split title runs. Native target fields stay in
  // the endpoint component; this layer never duplicates a native field.
  @Builder
  private RigExtras(owner: string) {
    if (this.rigActive && !this.naturalCaptionMode()) {
      if (!this.cell.cardTitle && this.cell.rig.titleRunTexts.length > 0 &&
        this.cell.rig.titleRuns.length >= this.cell.rig.titleRunTexts.length) {
        ForEach(this.cell.rig.titleRunTexts, (text: string, index: number) => {
          Text(text)
            .position(this.rigFieldPos(this.cell.rig.titleRuns[index].baseX,
              this.cell.rig.titleRuns[index].baseY))
            .fontSize(this.cell.rig.baseTitleSize)
            .fontColor($r('sys.color.font_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Clip })
            .attributeModifier(this.cell.rig.titleRuns[index])
        }, (_text: string, index: number): string => String(index))
      }
      if (feedRigNeedsExtra(owner, 'tags') && this.cell.rig.hasTags) {
        ForEach(this.gallery.simpleTags.slice(0, Math.min(8, this.cell.rig.tags.length)),
          (tag: SimpleTag, index: number) => {
            Text(this.rigTagLabel(tag))
              .position({ x: this.cell.rig.tags[index].baseX, y: this.cell.rig.tags[index].baseY })
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(this.rigTagText(tag))
              .backgroundColor(this.rigTagBg(tag))
              .borderRadius(ThemeConstants.LIST_TAG_RADIUS)
              .padding({ left: 6, right: 6, top: 3, bottom: 3 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .lineHeight(ThemeConstants.CHIP_LINE_HEIGHT)
              .id(this.keyForWork() + ':chip' + index)
              .attributeModifier(this.cell.rig.tags[index])
              .hitTestBehavior(HitTestMode.None)
          }, (_tag: SimpleTag, index: number): string => String(index))
      }
      if (feedRigNeedsExtra(owner, 'note') && this.cell.rig.hasNote && this.gallery.favNote.length > 0) {
        Text($r('app.string.gallery_fav_note', this.gallery.favNote))
          .position(this.rigFieldPos(this.cell.rig.note.baseX, this.cell.rig.note.baseY))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .id(this.keyForWork() + ':note')
          .attributeModifier(this.cell.rig.note)
      }
      if (feedRigNeedsExtra(owner, 'star') && this.cell.rig.hasStar) {
        SymbolGlyph($r('sys.symbol.star_fill'))
          .position(this.rigFieldPos(this.cell.rig.ratingRegular.baseX, this.cell.rig.ratingRegular.baseY))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor([EhConstants.ratingStarColor(this.gallery.colorRating)])
          .id(this.keyForWork() + ':ratingSingle')
          .attributeModifier(this.cell.rig.ratingRegular)
      }
      if (feedRigNeedsExtra(owner, 'value') && this.cell.rig.hasValue &&
        this.rigRatingText().length > 0) {
        Text(this.rigRatingText())
          .position(this.rigFieldPos(this.cell.rig.value.baseX, this.cell.rig.value.baseY))
          .fontSize(this.cell.rig.baseValueSize)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.font_secondary'))
          .id(this.keyForWork() + ':value')
          .attributeModifier(this.cell.rig.value)
      }
      if (feedRigNeedsExtra(owner, 'ratingRow') && this.cell.rig.hasRatingRow) {
        Row() {
          RatingStars({ rating: this.gallery.ratingFallBack, colorRating: this.gallery.colorRating, starSize: 16 })
        }
        .position(this.rigFieldPos(this.cell.rig.ratingRow.baseX, this.cell.rig.ratingRow.baseY))
        .id(this.keyForWork() + ':ratingRow')
        .attributeModifier(this.cell.rig.ratingRow)
      }
      if (feedRigNeedsExtra(owner, 'author') && this.cell.rig.hasAuthor &&
        this.gallery.displayUploader().length > 0) {
        Text(this.gallery.displayUploader())
          .position(this.rigFieldPos(this.cell.rig.author.baseX, this.cell.rig.author.baseY))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .id(this.keyForWork() + ':author')
          .attributeModifier(this.cell.rig.author)
          .hitTestBehavior(HitTestMode.None)
      }
      if (feedRigNeedsExtra(owner, 'favorite') && this.cell.rig.hasFavorite &&
        (this.gallery.favcat.length > 0 || this.gallery.favTitle.length > 0)) {
        SymbolGlyph($r('sys.symbol.heart_fill'))
          .position(this.rigFieldPos(this.cell.rig.favorite.baseX, this.cell.rig.favorite.baseY))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor([this.gallery.favcat.length > 0 ? EhConstants.favCatColor(this.gallery.favcat) :
            ThemeConstants.FAV_HEART_DEFAULT])
          .id(this.keyForWork() + ':favorite')
          .attributeModifier(this.cell.rig.favorite)
      }
      if (feedRigNeedsExtra(owner, 'language') && this.cell.rig.hasLanguage &&
        this.gallery.translated.length > 0) {
        Text(this.gallery.translated)
          .position(this.rigFieldPos(this.cell.rig.language.baseX, this.cell.rig.language.baseY))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_tertiary'))
          .id(this.keyForWork() + ':language')
          .attributeModifier(this.cell.rig.language)
      }
      if (feedRigNeedsExtra(owner, 'pages') && this.cell.rig.hasPages &&
        this.gallery.fileCount.length > 0) {
        Text(`${this.gallery.fileCount}P`)
          .position(this.rigFieldPos(this.cell.rig.pages.baseX, this.cell.rig.pages.baseY))
          .fontSize(ThemeConstants.FONT_SIZE_TINY)
          .fontColor($r('sys.color.font_secondary'))
          .id(this.keyForWork() + ':pages')
          .attributeModifier(this.cell.rig.pages)
      }
      if (feedRigNeedsCategoryExtra(owner, this.gallery.postTime, this.gallery.fileCount) &&
        this.cell.rig.hasCategory && this.gallery.category.length > 0) {
        Text(this.gallery.category)
          .position(this.rigFieldPos(this.cell.rig.category.baseX, this.cell.rig.category.baseY))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.TEXT_ON_BRAND)
          .backgroundColor(EhConstants.categoryColor(this.gallery.category))
          .borderRadius(ThemeConstants.LIST_TAG_RADIUS)
          .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM, top: 3, bottom: 3 })
          .id(this.keyForWork() + ':category')
          .attributeModifier(this.cell.rig.category)
      }
    }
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
    // The current cover rect is the only visible boundary: a real native
    // clip(true)+borderRadius host moves with the live width/height, while the
    // legacy max frame stays inside it only as a coordinate canvas for the
    // measured image/background/overlay/badge poses.
    Stack({ alignContent: Alignment.TopStart }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        Stack({ alignContent: Alignment.TopStart }) {
          EhThumbnail({
            url: this.gallery.thumbUrl,
            retainCoverBitmap: true,
            feedSlot: true,
            feedRigActive: this.rigActive,
            feedClipId: this.keyForWork() + ':clip',
            feedBgUpdater: this.cell.rig.coverBg,
            feedKeepLetterbox: this.rigActive ? this.cell.rig.keepLetterbox :
              (feedModeUsesLetterbox(this.cell.box.mode) && feedBoxIsContain(this.cell.box)),
            feedImageUpdater: this.cell.rig.image,
            feedCachedImageUpdater: this.cell.rig.cachedImage,
            feedOverlayUpdater: this.cell.rig.coverOverlay,
            feedBaseImageWidth: this.rigActive ? this.cell.rig.baseImgW : 0,
            feedBaseImageHeight: this.rigActive ? this.cell.rig.baseImgH : 0,
            feedCanvasWidth: this.cell.rig.cover.renderCanvasWidth(this.cell.box.coverWidth),
            feedCanvasHeight: this.cell.rig.cover.renderCanvasHeight(this.cell.box.coverHeight),
            coverRatio: this.ratio(),
            sourceWidth: this.gallery.imgWidth,
            sourceHeight: this.gallery.imgHeight,
            feedBox: this.cell.box,
            containFit: feedModeUsesLetterbox(this.cell.box.mode) ? feedBoxIsContain(this.cell.box) : true,
            letterboxBackground: feedModeUsesLetterbox(this.cell.box.mode),
            radius: 0,
            surfaceId: GalleryDetailTransitionCoordinator.sourceCoverId(this.scope, this.cardMode, this.cell.id),
          })
            .brightness(isFeedOverlay(this.cardMode) && this.selected() ? 0.86 : 1)
        }
        .width(this.cell.rig.cover.renderBoundaryWidth(this.cell.box.coverWidth))
        .height(this.cell.rig.cover.renderBoundaryHeight(this.cell.box.coverHeight))
        .position({ x: 0, y: 0 })
        .clip(true)
        .borderRadius(this.cell.rig.thumbClip.renderBorderRadius())
        .attributeModifier(this.cell.rig.thumbClip)
        if (this.rigActive ? this.cell.rig.hasCompactOverlay : this.cardMode === ListMode.WATERFALL_COMPACT) {
          Stack({ alignContent: Alignment.BottomStart }) {
            GalleryWaterfallCard({ gallery: this.gallery, captionOnly: true,
              titleMoving: this.cell.cardTitle, headingMoving: this.rigActive && this.cell.rig.tagLayoutMode.length > 0,
              transitionCoverId: this.source() + '-cover', compact: true,
              reorderKey: this.keyForWork(), tagSig: this.tagSig, tagTranslation: this.tagTranslation,
              hideCompactTags: feedHidesCompactTags(this.rigActive, this.rigActive && this.cell.rig.tagLayoutMode.length > 0,
                this.cell.rig.tagLayoutMode),
              rigFields: this.rigActive && this.cell.rig.tagLayoutMode.length === 0 ? this.cell.rig : undefined })
          }
          .width(this.cell.rig.compactOverlay.renderWidth(this.cell.box.coverWidth))
          .height(this.cell.rig.compactOverlay.renderHeight(this.cell.box.coverHeight))
          .translate({ x: this.cell.rig.compactOverlay.renderX(), y: this.cell.rig.compactOverlay.renderY() })
          .scale({
            x: this.cell.rig.compactOverlay.renderScaleX(),
            y: this.cell.rig.compactOverlay.renderScaleY(),
            centerX: this.cell.rig.compactOverlay.renderScaleCenterX(),
            centerY: this.cell.rig.compactOverlay.renderScaleCenterY(),
          })
          .opacity(this.cell.rig.compactOverlay.renderAlpha())
          .attributeModifier(this.cell.rig.compactOverlay)
          .hitTestBehavior(HitTestMode.Transparent)
        }
        if (!this.row()) {
          if (this.grid() || this.wall()) {
            Stack({ alignContent: Alignment.TopStart }) {
              GalleryCategoryCornerBadge({ category: this.gallery.category,
                translated: this.gallery.translated,
                textCenterXRatio: CATEGORY_BADGE_COMPACT_TEXT_CENTER_X_RATIO,
                textCenterYRatio: CATEGORY_BADGE_COMPACT_TEXT_CENTER_Y_RATIO })
            }
            .translate({ x: this.cell.rig.badge.renderX(), y: this.cell.rig.badge.renderY() })
            .opacity(this.cell.rig.badge.renderAlpha())
            .attributeModifier(this.cell.rig.badge)
            .hitTestBehavior(HitTestMode.None)
          } else {
            Stack({ alignContent: Alignment.TopStart }) {
              GalleryCategoryCornerBadge({ category: this.gallery.category,
                translated: this.gallery.translated })
            }
            .translate({ x: this.cell.rig.badge.renderX(), y: this.cell.rig.badge.renderY() })
            .opacity(this.cell.rig.badge.renderAlpha())
            .attributeModifier(this.cell.rig.badge)
            .hitTestBehavior(HitTestMode.None)
          }
          if (!(this.rigActive ? this.cell.rig.hasMovingFooter : this.movingFooter()) && !isFeedOverlay(this.cardMode)) {
            Stack({ alignContent: Alignment.TopEnd }) {
              GalleryCoverCount({ gallery: this.gallery, reorderKey: this.keyForWork(),
                tileOpacity: this.rigActive ? 1 : this.ink.tile })
            }
            .width('100%')
            .height('100%')
            .translate({ x: this.cell.rig.coverCount.renderX(), y: this.cell.rig.coverCount.renderY() })
            .opacity(this.cell.rig.coverCount.renderAlpha())
            .attributeModifier(this.cell.rig.coverCount)
            .hitTestBehavior(HitTestMode.None)
          }
        }
      }
      .width(this.cell.rig.cover.renderCanvasWidth(this.cell.box.coverWidth))
      .height(this.cell.rig.cover.renderCanvasHeight(this.cell.box.coverHeight))
      .position({ x: 0, y: 0 })
    }
    .position(this.rigActive ? { x: this.cell.rig.cover.baseX, y: this.cell.rig.cover.baseY } :
      { x: this.cell.box.insetX, y: this.cell.box.insetY })
    .translate({ x: this.cell.rig.cover.renderX(), y: this.cell.rig.cover.renderY() })
    .width(this.cell.rig.cover.renderBoundaryWidth(this.cell.box.coverWidth))
    .height(this.cell.rig.cover.renderBoundaryHeight(this.cell.box.coverHeight))
    .backgroundColor(this.cell.rig.cover.renderBackground(Color.Transparent))
    .clip(true)
    .borderRadius(this.cell.rig.cover.renderBorderRadius())
    .opacity(this.cell.rig.cover.renderAlpha())
    .id(this.grid() ? this.source() : this.keyForWork() + ':cover')
    .visibility(this.grid() && this.hidden() ? Visibility.Hidden : Visibility.Visible)
    .attributeModifier(this.cell.rig.cover)
  }

  private movingFooter(): boolean {
    return this.headingMoving && !!this.ink.pages && ((!this.row() && this.ink.simple > 0) || this.ink.list > 0)
  }

  // Grid keeps its historical metadata line during motion: a dated grid shows
  // the date; an undated grid with a page count shows the same "NP" string as
  // GalleryGridCard.metaText() instead of dropping that line with the static
  // caption subtree.
  private dateText(): string {
    if (this.grid() && this.gallery.postTime.length === 0) {
      return this.gallery.fileCount.length > 0 ? `${this.gallery.fileCount}P` : this.gallery.category
    }
    return this.gallery.postTime
  }

  private flightDateWaterfall(): boolean {
    if (this.rigActive && this.cell.rig.date.hasAlign) return this.cell.rig.date.alignEnd
    return this.ink.style === ListMode.WATERFALL
  }

  private flightDateSlot(): number {
    if (this.rigActive && this.cell.rig.date.hasRange) return Math.max(0, this.cell.rig.date.rangeMax)
    return Math.max(0, this.ink.date?.maxWidth ?? 0)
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
        .opacity(this.cell.rig.categoryBg.alpha)
        .attributeModifier(this.cell.rig.categoryBg)
        .hitTestBehavior(HitTestMode.None)
      Text(this.gallery.category)
        .fontSize(this.cell.rig.baseCatSize)
        .fontWeight(this.ink.style === ListMode.LIST ? FontWeight.Medium : FontWeight.Normal)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .position({ x: this.cell.rig.category.baseX, y: this.cell.rig.category.baseY })
        .opacity(this.cell.rig.category.alpha)
        .attributeModifier(this.cell.rig.category)
        .hitTestBehavior(HitTestMode.None)
    }
    if (this.cell.rig.hasMovingFooter && this.ink.pages) {
      Column()
        .width(Math.max(0.1, this.cell.rig.pagesTextW + 14 +
          (this.cell.rig.hasFav ? ThemeConstants.FONT_SIZE_BODY + ThemeConstants.SPACE_XS : 0)))
        .height(Math.max(0.1, this.cell.rig.pagesTextH + 6))
        .position({ x: this.cell.rig.pagesBg.baseX, y: this.cell.rig.pagesBg.baseY })
        .opacity(this.cell.rig.pagesBg.alpha)
        .attributeModifier(this.cell.rig.pagesBg)
        .hitTestBehavior(HitTestMode.None)
      Text(`${this.gallery.fileCount}P`)
        .fontSize(this.cell.rig.basePagesSize)
        .fontWeight(isFeedRow(this.ink.style) ? FontWeight.Normal : FontWeight.Medium)
        .position({ x: this.cell.rig.pages.baseX, y: this.cell.rig.pages.baseY })
        .opacity(this.cell.rig.pages.alpha)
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
        .opacity(this.cell.rig.favorite.alpha)
        .attributeModifier(this.cell.rig.favorite)
        .hitTestBehavior(HitTestMode.None)
      }
      if (this.ink.language) {
        Text(this.gallery.translated)
          .fontSize(this.cell.rig.baseLangSize)
          .fontWeight(FontWeight.Normal)
          .maxLines(1)
          .textAlign(TextAlign.Center)
          .markAnchor({ x: '50%', y: '50%' })
          .position({ x: this.cell.rig.language.baseX, y: this.cell.rig.language.baseY })
          .opacity(this.cell.rig.language.alpha)
          .attributeModifier(this.cell.rig.language)
          .hitTestBehavior(HitTestMode.None)
      }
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
          .fontWeight(FontWeight.Normal)
          .fontColor($r('sys.color.font_tertiary'))
          .maxLines(1)
          .textAlign(TextAlign.Center)
          .markAnchor({ x: '50%', y: '50%' })
          .position({ x: this.ink.language.x, y: this.ink.language.y })
          .opacity(this.ink.language.alpha * Math.max(0, Math.min(1, this.ink.simple + this.ink.list)))
          .hitTestBehavior(HitTestMode.None)
      }
    }
  }

  @Builder
  private MovingFields() {
    if (this.ink.date) {
      Text(this.dateText())
        .fontSize(this.rigActive ? this.cell.rig.baseDateSize : this.ink.date.size)
        .fontColor(this.ink.style === ListMode.SIMPLE_LIST || this.ink.style === ListMode.LIST ?
          $r('sys.color.font_tertiary') : $r('sys.color.font_secondary'))
        .decoration({ type: this.gallery.expunged ? TextDecorationType.LineThrough : TextDecorationType.None })
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize(this.flightDateWaterfall() ? { minWidth: this.flightDateSlot(), maxWidth: this.flightDateSlot() } :
          { maxWidth: this.rigActive && this.cell.rig.baseDateMaxW > 0 ? this.cell.rig.baseDateMaxW : 10000 })
        .textAlign(this.flightDateWaterfall() ? TextAlign.End : TextAlign.Start)
        .position(this.rigActive ? { x: this.cell.rig.date.baseX, y: this.cell.rig.date.baseY } :
          { x: this.ink.date.x, y: this.ink.date.y })
        .opacity(this.rigActive ? this.cell.rig.date.alpha : this.ink.date.alpha)
        .attributeModifier(this.rigActive ? this.cell.rig.date : undefined)
        .hitTestBehavior(HitTestMode.None)
    }
    if (this.ink.rating) {
      if (this.rigActive ? this.cell.rig.hasStar : (this.ink.regular ?? 0) > 0) {
        Stack({ alignContent: Alignment.TopStart }) {
          SymbolGlyph($r('sys.symbol.star_fill'))
            .fontSize(this.rigActive ? this.cell.rig.baseStarSize : this.ink.rating.size)
            .fontColor([EhConstants.ratingStarColor(this.gallery.colorRating)])
        }
        .position(this.rigActive ? { x: this.cell.rig.ratingRegular.baseX, y: this.cell.rig.ratingRegular.baseY } :
          { x: this.ink.rating.x, y: this.ink.rating.y })
        .opacity(this.rigActive ? this.cell.rig.ratingRegular.alpha : this.ink.regular)
        .attributeModifier(this.rigActive ? this.cell.rig.ratingRegular : undefined)
        .hitTestBehavior(HitTestMode.None)
      }
      if (this.rigActive ? (this.ink.simple + this.ink.list > 0) : (this.ink.simple + this.ink.list > 0)) {
        Stack({ alignContent: Alignment.TopStart }) {
          RatingStars({ rating: this.gallery.ratingFallBack, colorRating: this.gallery.colorRating,
            starSize: this.rigActive ? this.cell.rig.baseStarSize : this.ink.rating.size })
        }
        .position(this.rigActive ? { x: this.cell.rig.ratingRow.baseX, y: this.cell.rig.ratingRow.baseY } :
          { x: this.ink.rating.x, y: this.ink.rating.y })
        .opacity(this.rigActive ? this.cell.rig.ratingRow.alpha : this.ink.simple + this.ink.list)
        .attributeModifier(this.rigActive ? this.cell.rig.ratingRow : undefined)
        .hitTestBehavior(HitTestMode.None)
      }
    }
    if (this.ink.value) {
      Text((this.gallery.ratingFallBack || this.gallery.rating).toFixed(2))
        .fontSize(this.rigActive ? this.cell.rig.baseValueSize : this.ink.value.size)
        .fontWeight(this.ink.style === ListMode.SIMPLE_LIST ? FontWeight.Normal : FontWeight.Medium)
        .fontColor(this.ink.style === ListMode.SIMPLE_LIST ? $r('sys.color.font_tertiary') : $r('sys.color.font_secondary'))
        .position(this.rigActive ? { x: this.cell.rig.value.baseX, y: this.cell.rig.value.baseY } :
          { x: this.ink.value.x, y: this.ink.value.y })
        .opacity(this.rigActive ? this.cell.rig.value.alpha : this.ink.value.alpha)
        .attributeModifier(this.rigActive ? this.cell.rig.value : undefined)
        .hitTestBehavior(HitTestMode.None)
    }
    if (this.ink.author) {
      Text(this.gallery.displayUploader())
        .fontSize(this.rigActive ? this.cell.rig.baseAuthorSize : this.ink.author.size)
        .fontColor($r('sys.color.font_secondary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width(this.rigActive ? this.cell.rig.baseTitleW : this.ink.width)
        .position(this.rigActive ? { x: this.cell.rig.author.baseX, y: this.cell.rig.author.baseY } :
          { x: this.ink.author.x, y: this.ink.author.y })
        .opacity(this.rigActive ? this.cell.rig.author.alpha : this.ink.author.alpha)
        .attributeModifier(this.rigActive ? this.cell.rig.author : undefined)
        .hitTestBehavior(HitTestMode.None)
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if ((this.rigActive && (!this.simple() || this.cell.rig.isListFlight)) ||
        (!this.rigActive && !this.simple() && !isFeedOverlay(this.cardMode))) {
        // The single caption backing for rest and flight. Its reserved layout size
        // (baseMetaW/baseMetaH) is clipped every frame to the card's actual
        // metaWidth/height, opacity and four corners by `captionSurface`.
        Column()
          .width(this.rigActive ? this.cell.rig.baseMetaW : this.ink.metaWidth)
          .height(this.rigActive ? this.cell.rig.baseMetaH :
            Math.max(0.1, this.cell.box.height - (this.ink.metaY - (!this.row() ? Math.max(0, this.cell.box.textY - this.cell.box.coverHeight - this.cell.box.insetY) : 0)), this.row() ? this.cell.box.coverHeight : 0))
          .backgroundColor(this.rigActive ? this.cell.rig.cardBgResource : this.cardColor())
        .position(this.rigActive ? { x: this.cell.rig.captionSurface.baseX, y: this.cell.rig.captionSurface.baseY } :
          { x: this.ink.metaX, y: this.ink.metaY - (!this.row() ? Math.max(0, this.cell.box.textY - this.cell.box.coverHeight - this.cell.box.insetY) : 0) })
        .translate({ x: this.cell.rig.captionSurface.renderX(), y: this.cell.rig.captionSurface.renderY() })
        .clipShape(this.cell.rig.captionSurface.renderShape())
        .opacity(this.cell.rig.captionSurface.renderAlpha())
        .borderRadius(0)
        .clip(false)
        .attributeModifier(this.cell.rig.captionSurface)
          .hitTestBehavior(HitTestMode.None)
      }
      this.Cover()
      // A caption child cannot cross the cover's clip or escape its fading
      // overlay. Only the shared title travels as a sibling of this real cover.
      if (this.cell.cardTitle) {
        if (this.cell.cardTitleRuns.length > 0) {
          ForEach(this.cell.cardTitleRuns, (text: string, index: number) => {
            this.MovingTitle(text, index)
          }, (text: string, index: number): string => index + ':' + text)
        } else {
          this.MovingTitle(this.gallery.title(), -1)
        }
      }
      if (this.simple() || this.naturalCaptionMode() === ListMode.SIMPLE_LIST) {
        Stack({ alignContent: Alignment.TopStart }) {
          GallerySimpleCard({ gallery: this.gallery, captionOnly: true, viewedTime: this.cell.viewedTime, headingMoving: false, transitionCoverId: this.source() + '-cover', reorderKey: this.keyForWork(),
            rigFields: this.rigActive && !this.naturalCaptionMode() ? this.cell.rig : undefined })
          this.RigExtras(ListMode.SIMPLE_LIST)
        }
          .width(Math.max(0, this.naturalCaptionMode() ? this.cell.captionWidth :
            this.rigActive ? this.cell.rig.baseMetaW : this.ink.metaWidth))
          .backgroundColor(Color.Transparent)
          .position(this.rigActive || this.cell.captionExit ? { x: this.cell.captionHost.baseX, y: this.cell.captionHost.baseY } :
            { x: this.ink.metaX, y: this.ink.metaY })
          .translate({ x: this.cell.captionHost.renderX(), y: this.cell.captionHost.renderY() })
          .opacity(this.cell.captionHost.renderAlpha())
          .attributeModifier(this.cell.captionHost)
          .hitTestBehavior(this.cell.captionExit ? HitTestMode.BLOCK_DESCENDANTS : HitTestMode.Default)
          .accessibilityLevel(this.cell.captionExit ? 'no-hide-descendants' : 'auto')
      } else if (this.showsStaticCaption()) {
        // The real caption component stays mounted through flight and landing.
        // Same-layout waterfall tags stay in the native Scroll at the live
        // width. Cross-mode tags retain their endpoint motion modifiers.
        Stack({ alignContent: Alignment.TopStart }) {
          Stack({ alignContent: Alignment.TopStart }) {
            FeedCaption({ available: this.rigActive || this.cell.captionExit ? this.cell.captionWidth : this.ink.metaWidth,
              flow: this.rigActive && this.cell.rig.flowingTags ? this.cell.captionClip : undefined,
              target: this.cell.measureWidth,
              targetKnown: this.rigActive ? true : this.cell.targetKnown,
              room: !this.rigActive && this.cell.inMotion && !this.row() && !this.grid() ? this.cell.box.height - this.cell.box.textY : 0,
              clearance: !this.rigActive && this.cell.inMotion && !this.row() && !this.grid() ? ThemeConstants.SPACE_SM : 0,
              measurement: feedCaptionMeasurementKey(this.rigActive, this.cell.measureKey, this.captionMode()),
              measured: this.measured }) {
              Row() {
                if (this.captionMode() === ListMode.LIST) {
                  GalleryCard({ gallery: this.gallery, captionOnly: true, headingMoving: false, transitionCoverId: this.source() + '-cover',
                    listContentWidth: this.cell.targetWidth, reorderKey: this.keyForWork(),
                    rigTags: this.rigActive && !this.naturalCaptionMode() ? this.cell.rig.tags : undefined,
                    rigFields: this.rigActive && !this.naturalCaptionMode() ? this.cell.rig : undefined })
                } else if (this.captionMode() === ListMode.GRID) {
                  GalleryGridCard({ gallery: this.gallery, captionOnly: true, headingMoving: false, transitionCoverId: this.source() + '-cover', reorderKey: this.keyForWork(),
                    rigFields: this.rigActive && !this.naturalCaptionMode() ? this.cell.rig : undefined })
                } else if (this.captionMode() !== ListMode.SIMPLE_LIST) {
                  GalleryWaterfallCard({ gallery: this.gallery, captionOnly: true, titleMoving: this.cell.cardTitle, transitionCoverId: this.source() + '-cover', reorderKey: this.keyForWork(),
                    tagSig: this.tagSig, tagTranslation: this.tagTranslation,
                    rigTags: this.rigActive && !this.cell.rig.flowingTags ? this.cell.rig.tags : undefined,
                    rigTagWidth: this.rigActive && !this.cell.rig.flowingTags ? this.cell.rig.baseMetaW : 0,
                    rigFields: this.rigActive && !this.naturalCaptionMode() ? this.cell.rig : undefined })
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
              .id(this.keyForWork() + ':caption')
            }
            this.RigExtras(this.captionMode())
          }
          .width(this.naturalCaptionMode() ? this.cell.captionWidth :
            this.rigActive ? this.cell.captionClip.renderWidth(this.cell.rig.baseMetaW) : this.ink.metaWidth)
          .constraintSize({ minHeight: this.rigActive ? this.cell.rig.baseMetaH : 0 })
          .clipShape(this.cell.captionClip.renderShapeOrOpen())
          .attributeModifier(this.cell.captionClip)
        }
        .padding({ top: 0 })
        .width(this.naturalCaptionMode() ? this.cell.captionWidth :
            this.rigActive ? this.cell.rig.baseMetaW : this.ink.metaWidth)
        .constraintSize({ minHeight: !this.rigActive && this.sideCaption() ? this.cell.box.coverHeight : 0 })
        .backgroundColor(Color.Transparent)
        // Only the backing captionSurface paints the card bottom and top gap;
        // staticCaption always anchors at the real content origin (metaX, metaY).
        .position(this.rigActive || this.cell.captionExit ? { x: this.cell.captionHost.baseX, y: this.cell.captionHost.baseY } :
          { x: this.ink.metaX, y: this.ink.metaY })
        .translate({ x: this.cell.captionHost.renderX(), y: this.cell.captionHost.renderY() })
        .opacity(this.cell.captionHost.renderAlpha())
        .attributeModifier(this.cell.captionHost)
        .hitTestBehavior(this.cell.captionExit ? HitTestMode.BLOCK_DESCENDANTS : HitTestMode.Default)
        .accessibilityLevel(this.cell.captionExit ? 'no-hide-descendants' : 'auto')
      }
      if (this.rigActive || this.simple()) {
        Column()
          .width(this.rigActive ? this.cell.rig.hostW : this.cell.box.width)
          .height(ThemeConstants.SIMPLE_DIVIDER)
          .backgroundColor(ThemeConstants.DIVIDER)
          .position({ x: 0, y: 0 })
          .attributeModifier(this.cell.rig.divider)
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .width(this.rigActive ? this.cell.rig.hostW : this.cell.box.width)
    .height(this.rigActive ? this.cell.rig.hostH : this.paintedHeight())
    .backgroundColor(Color.Transparent)
    .border({ width: 0 })
    .id(this.grid() ? this.keyForWork() + ':body' : this.source())
    .borderRadius(0)
    .clip(false)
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
