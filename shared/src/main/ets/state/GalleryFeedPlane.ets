import { GALLERY_COVER_RATIO_MIN, galleryWaterfallColumnCount } from '../utils/GalleryColumns'
import { ThemeConstants as T } from '../theme/ThemeConstants'
import { isFeedRow, isFeedOverlay, ListMode } from './ListModeState'

// All y values are content coordinates. There is exactly one scroll offset.
// Native layout never assigns a lane, even between two frames of a spring.
export const FEED_CONTAIN_EPS: number = 1e-3

export function feedModeUsesLetterbox(mode: string): boolean {
  return mode !== ListMode.WATERFALL_COMPACT
}

// Single source of truth matching origin/main (0ca09528) cover fit policies across all 6 modes.
export function feedModeIsContain(mode: string, sourceRatio: number, coverWidth: number, coverHeight: number): boolean {
  if (!(sourceRatio > 0)) return false
  if (mode === ListMode.WATERFALL_COMPACT) return true
  if (mode === ListMode.LIST) {
    const slotRatio = coverHeight > 0 ? coverWidth / coverHeight : T.LIST_CARD_COVER_ASPECT
    return sourceRatio - slotRatio > 0.28 || slotRatio - sourceRatio > 0.2
  }
  if (mode === ListMode.GRID || mode === ListMode.SIMPLE_LIST) {
    const inv = 1 / sourceRatio
    return inv <= 0.8 || inv >= 2.2
  }
  return sourceRatio < GALLERY_COVER_RATIO_MIN
}

export function feedBoxIsContain(box: FeedBox): boolean {
  return box.imageWidth < box.coverWidth - FEED_CONTAIN_EPS || box.imageHeight < box.coverHeight - FEED_CONTAIN_EPS
}

export function modeCoverCorners(mode: string): [number, number, number, number] {
  if (mode === ListMode.LIST) return [T.RADIUS_MD, 0, T.RADIUS_MD, 0]
  if (mode === ListMode.SIMPLE_LIST) return [T.THUMB_RADIUS, T.THUMB_RADIUS, T.THUMB_RADIUS, T.THUMB_RADIUS]
  if (mode === ListMode.GRID) return [T.GALLERY_GRID_CARD_RADIUS, T.GALLERY_GRID_CARD_RADIUS, 0, 0]
  if (mode === ListMode.COVER_WALL) {
    return [T.GALLERY_GRID_CARD_RADIUS, T.GALLERY_GRID_CARD_RADIUS, T.GALLERY_GRID_CARD_RADIUS, T.GALLERY_GRID_CARD_RADIUS]
  }
  if (mode === ListMode.WATERFALL) return [T.RADIUS_CARD, T.RADIUS_CARD, 0, 0]
  if (mode === ListMode.WATERFALL_COMPACT) return [T.RADIUS_CARD, T.RADIUS_CARD, T.RADIUS_CARD, T.RADIUS_CARD]
  return [0, 0, 0, 0]
}

export function modeCaptionCorners(mode: string): [number, number, number, number] {
  if (mode === ListMode.LIST) return [0, T.RADIUS_MD, 0, T.RADIUS_MD]
  if (mode === ListMode.GRID) return [0, 0, T.GALLERY_GRID_CARD_RADIUS, T.GALLERY_GRID_CARD_RADIUS]
  if (mode === ListMode.WATERFALL) return [0, 0, T.RADIUS_CARD, T.RADIUS_CARD]
  return [0, 0, 0, 0]
}

export function modeThumbRadius(mode: string): number {
  if (mode === ListMode.LIST) return 0
  if (mode === ListMode.COVER_WALL) return T.GALLERY_GRID_CARD_RADIUS
  return T.THUMB_RADIUS
}

export function modeDetailSourceRadius(mode: string): number {
  if (mode === ListMode.LIST) return T.RADIUS_MD
  if (mode === ListMode.SIMPLE_LIST) return T.THUMB_RADIUS
  if (mode === ListMode.GRID || mode === ListMode.COVER_WALL) return T.GALLERY_GRID_CARD_RADIUS
  return T.RADIUS_CARD
}

export interface FeedBox {
  x: number
  y: number
  width: number
  height: number
  insetX: number
  insetY: number
  coverWidth: number
  coverHeight: number
  imageWidth: number
  imageHeight: number
  mode: string
  textX: number
  textY: number
  ink?: FeedInk
  travelling?: boolean
}

// Same painted slot in the same mode. A republished plane may keep the live box
// object, so cards whose slot did not move do not re-render.
export function feedSameSlot(a: FeedBox, b: FeedBox): boolean {
  return a.mode === b.mode && a.travelling === b.travelling && a.x === b.x && a.y === b.y &&
    a.width === b.width && a.height === b.height && a.insetX === b.insetX && a.insetY === b.insetY &&
    a.coverWidth === b.coverWidth && a.coverHeight === b.coverHeight &&
    a.imageWidth === b.imageWidth && a.imageHeight === b.imageHeight && a.textX === b.textX && a.textY === b.textY
}

// Distinguish the natural layout slot (measuring children) from ink. A
// slot may need space for the taller endpoint. It never steers the image,
// title or other painted parts, even on the first frame of a reversal.
export interface CaptionField {
  x: number
  y: number
  size: number
  alpha: number
  maxWidth?: number
}

export interface CaptionRun {
  alpha: number
  ellipsis?: boolean
  value: string
  x: number
  y: number
}

export interface FeedInk {
  runs?: CaptionRun[]
  runHeight?: number
  measuredHeight?: number
  surfaceHeight?: number
  tags?: CaptionField[]
  note?: CaptionField
  date?: CaptionField
  rating?: CaptionField
  value?: CaptionField
  author?: CaptionField
  category?: CaptionField
  favorite?: CaptionField
  pages?: CaptionField
  language?: CaptionField
  tile: number
  simple: number
  regular: number
  list: number
  grid?: number
  compact?: number
  wall?: number
  coverCorners?: [number, number, number, number]
  captionCorners?: [number, number, number, number]
  thumbRadius?: number
  letterboxAlpha?: number
  x: number
  y: number
  width: number
  size: number
  line: number
  lines: number
  alpha: number
  metaX: number
  metaY: number
  metaWidth: number
  style: string
}

export function feedInk(box: FeedBox, meta: number, titleHeight: number): FeedInk {
  const mode = box.mode
  const compact = mode === ListMode.WATERFALL_COMPACT
  const simple = mode === ListMode.SIMPLE_LIST
  const grid = mode === ListMode.GRID
  const list = mode === ListMode.LIST
  const wall = mode === ListMode.COVER_WALL
  const left = simple ? 0 : grid ? T.SPACE_XS : T.SPACE_SM
  const right = list ? T.SPACE_MD : simple ? box.insetX : left
  const top = compact ? box.height - T.SPACE_SM - titleHeight : box.textY +
    (simple || grid ? 0 : list ? T.SPACE_SM : meta + T.SPACE_XS)
  const size = simple ? T.FONT_SIZE_META : T.FONT_SIZE_BODY
  const letterboxAlpha = feedModeUsesLetterbox(mode) && feedBoxIsContain(box) ? 1 : 0
  return { simple: simple ? 1 : 0, tile: grid || mode === ListMode.WATERFALL ? 1 : 0,
    regular: mode === ListMode.WATERFALL ? 1 : 0, list: list ? 1 : 0,
    grid: grid ? 1 : 0, compact: compact ? 1 : 0, wall: wall ? 1 : 0,
    coverCorners: modeCoverCorners(mode),
    captionCorners: modeCaptionCorners(mode),
    thumbRadius: modeThumbRadius(mode),
    letterboxAlpha,
    x: box.textX + left, y: top, width: box.width - box.textX - left - right,
    size, line: simple ? T.LINE_HEIGHT_BODY : list ? T.LINE_HEIGHT_TITLE : 0,
    lines: mode === ListMode.WATERFALL ? 3 : 2, alpha: wall ? 0 : 1,
    metaX: box.textX, metaY: box.textY, metaWidth: box.width - box.textX - (simple ? box.insetX : 0),
    style: mode }
}

function mixQuad(
  a: [number, number, number, number],
  b: [number, number, number, number],
  t: number,
): [number, number, number, number] {
  return [
    a[0] + (b[0] - a[0]) * t,
    a[1] + (b[1] - a[1]) * t,
    a[2] + (b[2] - a[2]) * t,
    a[3] + (b[3] - a[3]) * t,
  ]
}

function mixInk(a: FeedBox, b: FeedBox, t: number): FeedInk | undefined {
  if (!a.ink || !b.ink) return undefined
  const first = a.ink
  const last = b.ink
  const mix = (x: number, y: number): number => x + (y - x) * t
  // A wall has no caption. Keep the other endpoint's typography, but synthesize
  // that caption at the wall's own meta origin so every field travels with the
  // card instead of being painted at its future list coordinates over another
  // card's old cover. The same rule covers the reverse flight to a wall.
  const moved = (field: CaptionField | undefined, dx: number, dy: number): CaptionField | undefined =>
    field ? { x: field.x + dx, y: field.y + dy, size: field.size, alpha: 0, maxWidth: field.maxWidth } : undefined
  const anchorInk = (visible: FeedInk, empty: FeedInk): FeedInk => {
    const dx = empty.metaX - visible.metaX
    const dy = empty.metaY - visible.metaY
    return {
      tags: visible.tags?.map((tag: CaptionField): CaptionField => moved(tag, dx, dy)!),
      note: moved(visible.note, dx, dy),
      date: moved(visible.date, dx, dy),
      rating: moved(visible.rating, dx, dy),
      value: moved(visible.value, dx, dy),
      author: moved(visible.author, dx, dy),
      category: moved(visible.category, dx, dy),
      favorite: moved(visible.favorite, dx, dy),
      pages: moved(visible.pages, dx, dy),
      language: moved(visible.language, dx, dy),
      tile: empty.tile,
      simple: empty.simple,
      regular: empty.regular,
      list: empty.list,
      grid: empty.grid,
      compact: empty.compact,
      wall: empty.wall,
      coverCorners: empty.coverCorners,
      captionCorners: empty.captionCorners,
      thumbRadius: empty.thumbRadius,
      letterboxAlpha: empty.letterboxAlpha,
      x: visible.x + dx,
      y: visible.y + dy,
      width: Math.max(0, empty.metaWidth - Math.max(0, visible.metaWidth - visible.width)),
      size: visible.size,
      line: visible.line,
      lines: visible.lines,
      alpha: 0,
      runs: visible.runs?.map((run: CaptionRun): CaptionRun => ({
        value: run.value, x: run.x + dx, y: run.y + dy, alpha: run.alpha, ellipsis: run.ellipsis,
      })),
      surfaceHeight: visible.surfaceHeight,
      measuredHeight: empty.measuredHeight,
      metaX: empty.metaX,
      metaY: empty.metaY,
      metaWidth: empty.metaWidth,
      style: empty.style,
    }
  }
  const firstInk: FeedInk = first.alpha === 0 && last.alpha > 0 ? anchorInk(last, first) : first
  const lastInk: FeedInk = last.alpha === 0 && first.alpha > 0 ? anchorInk(first, last) : last
  const listFlight: boolean = a.mode === ListMode.LIST || b.mode === ListMode.LIST ||
    !!a.ink.list || !!b.ink.list
  const waterfallFlight: boolean = a.mode === ListMode.WATERFALL || b.mode === ListMode.WATERFALL ||
    (a.ink.regular ?? 0) > 0 || (b.ink.regular ?? 0) > 0
  const dx = lastInk.x - firstInk.x
  const dy = lastInk.y - firstInk.y
  // A date is above the waterfall title but below the grid title. Moving
  // the whole caption would change slots immediately. Use the same t as the
  // cover for each shared field, including when reversing in flight.
  const field = (a?: CaptionField, b?: CaptionField, fadesWithParent: boolean = false): CaptionField | undefined => {
    const from = a ?? b
    const to = b ?? a
    if (!from || !to) return undefined
    // One-sided fields belong to the moving caption until they leave.
    // Two measured endpoints always use their own direct path.
    return { x: mix(from.x - (a ? 0 : dx), to.x + (b ? 0 : dx)),
      y: mix(from.y - (a ? 0 : dy), to.y + (b ? 0 : dy)), size: mix(from.size, to.size),
      // A field painted under an already-fading parent (the single star under
      // `regular`, tags/note under `tile`/`fadeAlpha`) keeps its own opacity to
      // avoid fading twice. Direct fields including `value` follow the flight.
      alpha: fadesWithParent && waterfallFlight && !listFlight && (!a || !b) ?
        (a?.alpha ?? b?.alpha ?? 0) : mix(a?.alpha ?? 0, b?.alpha ?? 0),
      maxWidth: from.maxWidth !== undefined || to.maxWidth !== undefined ?
        mix(from.maxWidth ?? to.maxWidth ?? 0, to.maxWidth ?? from.maxWidth ?? 0) : undefined }
  }
  const runs = firstInk.runs && lastInk.runs ? firstInk.runs.map((r: CaptionRun, i: number): CaptionRun => {
    const to = lastInk.runs![i]
    return { value: r.value, x: mix(r.x, to.x), y: mix(r.y, to.y),
      alpha: mix(r.alpha, to.alpha), ellipsis: r.ellipsis }
  }) : undefined
  const fc = first.coverCorners ?? modeCoverCorners(a.mode)
  const lc = last.coverCorners ?? modeCoverCorners(b.mode)
  const fcc = first.captionCorners ?? modeCaptionCorners(a.mode)
  const lcc = last.captionCorners ?? modeCaptionCorners(b.mode)
  const ftr = first.thumbRadius ?? modeThumbRadius(a.mode)
  const ltr = last.thumbRadius ?? modeThumbRadius(b.mode)
  const flb = first.letterboxAlpha ?? (feedModeUsesLetterbox(a.mode) && feedBoxIsContain(a) ? 1 : 0)
  const llb = last.letterboxAlpha ?? (feedModeUsesLetterbox(b.mode) && feedBoxIsContain(b) ? 1 : 0)
  return {
    runs,
    // 201 #565–566: fading glyphs can already be on the last destination
    // line. Its layout space follows the card, including a mid-flight turn.
    runHeight: runs && firstInk.runHeight !== undefined && lastInk.runHeight !== undefined ?
      mix(firstInk.runHeight, lastInk.runHeight) : undefined,
    surfaceHeight: mix(first.surfaceHeight ?? a.height - first.metaY, last.surfaceHeight ?? b.height - last.metaY),
    tags: (firstInk.tags ?? lastInk.tags)?.map((tag: CaptionField, i: number): CaptionField =>
      field(firstInk.tags?.[i], lastInk.tags?.[i], true)!),
    note: field(firstInk.note, lastInk.note, true),
    date: field(firstInk.date, lastInk.date), rating: field(firstInk.rating, lastInk.rating, true),
    value: field(firstInk.value, lastInk.value), author: field(firstInk.author, lastInk.author),
    category: field(firstInk.category, lastInk.category), favorite: field(firstInk.favorite, lastInk.favorite),
    pages: field(firstInk.pages, lastInk.pages), language: field(firstInk.language, lastInk.language),
    tile: mix(first.tile, last.tile),
    simple: mix(first.simple, last.simple),
    regular: mix(first.regular, last.regular), list: mix(first.list, last.list),
    grid: mix(first.grid ?? (a.mode === ListMode.GRID ? 1 : 0), last.grid ?? (b.mode === ListMode.GRID ? 1 : 0)),
    compact: mix(first.compact ?? (a.mode === ListMode.WATERFALL_COMPACT ? 1 : 0),
      last.compact ?? (b.mode === ListMode.WATERFALL_COMPACT ? 1 : 0)),
    wall: mix(first.wall ?? (a.mode === ListMode.COVER_WALL ? 1 : 0),
      last.wall ?? (b.mode === ListMode.COVER_WALL ? 1 : 0)),
    coverCorners: mixQuad(fc, lc, t),
    captionCorners: mixQuad(fcc, lcc, t),
    thumbRadius: mix(ftr, ltr),
    letterboxAlpha: mix(flb, llb),
    x: mix(firstInk.x, lastInk.x), y: mix(firstInk.y, lastInk.y), width: mix(firstInk.width, lastInk.width),
    size: mix(firstInk.size, lastInk.size), line: mix(firstInk.line, lastInk.line),
    lines: Math.max(firstInk.lines, lastInk.lines), alpha: mix(first.alpha, last.alpha),
    metaX: mix(first.metaX, last.metaX), metaY: mix(first.metaY, last.metaY),
    metaWidth: mix(first.metaWidth, last.metaWidth),
    style: last.alpha === 0 ? first.style : last.style,
  }
}



export interface FeedWork {
  id: string
  source: number
  ratio: number
  caption: number
}

export interface FeedAnchor {
  id: string
  fraction: number
  y: number
}

// Fit another banner only when each column can keep at least 320vp, including on device 103 in portrait.
export function feedRowColumnCount(width: number): number {
  return galleryWaterfallColumnCount(Math.max(1, width), 320, T.SPACE_SM, T.SPACE_MD)
}

function feedHorizontalGap(mode: string): number {
  return isFeedRow(mode) ? T.SPACE_SM : T.GALLERY_GRID_GAP
}

export function feedCardWidth(mode: string, width: number, columns: number): number {
  const gap = feedHorizontalGap(mode)
  const inset = isFeedRow(mode) ? T.SPACE_MD : gap
  return Math.max(1, (width - 2 * inset - (columns - 1) * gap) / columns)
}

export class FeedPlane {
  boxes: Map<string, FeedBox> = new Map<string, FeedBox>()
  order: string[] = []
  height: number = 0
  footer: number = 0
  // Per-lane monotone rows let a fling query only the viewport and its cache.
  private lanes: string[][] = []
  constructor(works: FeedWork[], mode: string, width: number, columns: number, top: number, bottom: number, left: number = 0) {
    const row = isFeedRow(mode)
    const simple = mode === ListMode.SIMPLE_LIST
    const overlay = isFeedOverlay(mode)
    const insetX = simple ? T.SPACE_MD : 0
    const insetY = simple ? T.SPACE_SM : 0
    const grid = mode === ListMode.GRID
    const gap = simple ? 0 : row ? T.SPACE_SM : T.GALLERY_GRID_GAP
    const horizontalGap = feedHorizontalGap(mode)
    const inset = row ? T.SPACE_MD : horizontalGap
    const count = row ? feedRowColumnCount(width) : Math.max(1, columns)
    const w = feedCardWidth(mode, width, count)
    let rowTop = top + gap
    const ends: number[] = []
    for (let i = 0; i < count; i++) {
      this.lanes.push([])
      ends.push(top + (row || grid ? gap : 0))
    }
    for (const work of works) {
      if (this.boxes.has(work.id)) continue
      let lane = grid || row ? this.order.length % count : 0
      if (row && lane === 0) rowTop = Math.max(...ends)
      if (!grid && !row) {
        for (let i = 1; i < count; i++) if (ends[i] < ends[lane]) lane = i
      }
      const cw = simple ? T.SIMPLE_THUMB_W : row ? Math.min(w / 3, T.LIST_CARD_WIDE_COVER_WIDTH) : w
      const ch = simple ? T.SIMPLE_THUMB_H : row ? T.LIST_CARD_FIXED_HEIGHT : w / (grid ? T.GALLERY_GRID_COVER_RATIO : work.ratio)
      const ty = simple ? insetY : overlay ? ch : row ? 0 : ch + (grid ? T.SPACE_XS : T.SPACE_SM)
      const h = simple ? ch + 2 * insetY + T.SIMPLE_DIVIDER : row || overlay ? ch : ty + (grid ? T.GALLERY_GRID_INFO_HEIGHT : work.caption)
      // Resolve static fit only at the endpoints. A transient slot ratio
      // cannot decide which part of the original bitmap should be visible.
      const r = work.source
      const contain = feedModeIsContain(mode, r, cw, ch)
      const imageWidth = r > 0 ? (contain ? Math.min(cw, ch * r) : Math.max(cw, ch * r)) : cw
      this.boxes.set(work.id, { x: left + inset + lane * (w + horizontalGap), y: row ? rowTop : ends[lane], width: w, height: h,
        insetX: insetX, insetY: insetY, coverWidth: cw, coverHeight: ch, mode: mode, imageWidth: imageWidth,
        imageHeight: r > 0 ? imageWidth / r : ch, textX: simple ? insetX + cw + T.SPACE_SM : row ? cw : 0, textY: ty })
      this.lanes[lane].push(work.id)
      this.order.push(work.id)
      ends[lane] = (row ? rowTop : ends[lane]) + h + gap
    }
    this.footer = Math.max(...ends) - (!grid && !row && works.length ? gap : 0)
    this.height = this.footer + bottom + T.FOOTER_HEIGHT + (row ? gap : 0)
  }

  window(offset: number, height: number, reserve: number = 0): string[] {
    const keys: string[] = []
    for (const lane of this.lanes) {
      let lo = 0
      let hi = lane.length
      while (lo < hi) {
        const mid = (lo + hi) >>> 1
        const box = this.boxes.get(lane[mid])!
        if (box.y + box.height <= offset - reserve) lo = mid + 1
        else hi = mid
      }
      for (let i = lo; i < lane.length; i++) {
        if (this.boxes.get(lane[i])!.y >= offset + height + reserve) break
        keys.push(lane[i])
      }
    }
    return keys
  }

  offset(anchor: FeedAnchor | undefined, previous: number, height: number): number {
    const card = anchor ? this.boxes.get(anchor.id) : undefined
    const value = anchor && card ? card.y + card.insetY + card.coverHeight * anchor.fraction - anchor.y : previous
    return Math.max(0, Math.min(value, this.height - height))
  }
}

export function feedAnchor(boxes: Map<string, FeedBox>, offset: number, x: number, y: number,
  previous: string = ''): FeedAnchor | undefined {
  let best: FeedAnchor | undefined
  let distance = Number.POSITIVE_INFINITY
  boxes.forEach((box: FeedBox, id: string): void => {
    const point = y + offset - box.y - box.insetY
    const dx = Math.max(0, box.x + box.insetX - x, x - box.x - box.insetX - box.coverWidth)
    const dy = Math.max(0, -point, point - box.coverHeight)
    const d = previous === id && dy === 0 ? -1 : dx * dx + dy * dy
    if (d >= distance) return
    distance = d
    // In a caption or gap, anchor the nearest cover edge at its actual
    // viewport position. Clamping only the fraction shifts even an unchanged plane.
    const inside = Math.max(0, Math.min(box.coverHeight, point))
    best = { id: id, fraction: inside / box.coverHeight, y: y + (inside - point) }
  })
  return best
}

export function feedAt(box: FeedBox, y: number): FeedBox {
  return { x: box.x, y: y, width: box.width, height: box.height, coverWidth: box.coverWidth,
    insetX: box.insetX, insetY: box.insetY, coverHeight: box.coverHeight, mode: box.mode,
    imageWidth: box.imageWidth, imageHeight: box.imageHeight, textX: box.textX, textY: box.textY, ink: box.ink, travelling: box.travelling }
}

export function feedInterpolate(a: FeedBox, b: FeedBox, t: number): FeedBox {
  if (t <= 0) return a
  if (t >= 1) return b
  const mix = (x: number, y: number): number => x + (y - x) * t
  const width = mix(a.width, b.width)
  let height = mix(a.height, b.height)
  const cw = mix(a.coverWidth, b.coverWidth)
  const ch = mix(a.coverHeight, b.coverHeight)
  // The natural measurement slot stays on the column side throughout
  // the move. Only ink is painted, with its own continuous coordinates.
  const fromRow = isFeedRow(a.mode)
  const toRow = isFeedRow(b.mode)
  const ink = mixInk(a, b, t)
  const mode = (!fromRow && toRow) ||
    (b.mode === ListMode.COVER_WALL && !isFeedOverlay(a.mode)) ||
    (a.mode === ListMode.WATERFALL && b.mode === ListMode.GRID) ? a.mode : b.mode
  const insetX = mix(a.insetX, b.insetX)
  const insetY = mix(a.insetY, b.insetY)
  const gap = mode === ListMode.GRID ? T.SPACE_XS : isFeedOverlay(mode) ? 0 : T.SPACE_SM
  if (fromRow !== toRow) {
    const column = fromRow ? b : a
    height = Math.max(height, ch + column.height - column.coverHeight)
  } else if (!fromRow && a.mode !== b.mode) {
    height = Math.max(height, ch + Math.max(a.height - a.coverHeight, b.height - b.coverHeight))
  }
  return { x: mix(a.x, b.x), y: mix(a.y, b.y), width: width, height: height,
    coverWidth: cw, coverHeight: ch, mode: mode, ink: ink, travelling: ink !== undefined, insetX: insetX, insetY: insetY,
    imageWidth: mix(a.imageWidth, b.imageWidth), imageHeight: mix(a.imageHeight, b.imageHeight),
    textX: isFeedRow(mode) ? insetX + cw + (mode === ListMode.SIMPLE_LIST ? T.SPACE_SM : 0) : 0,
    textY: isFeedRow(mode) ? insetY : ch + gap }
}

// A natural caption can extend beyond both endpoint reserves.
export function feedOutside(a: FeedBox, b: FeedBox, top: number, bottom: number): boolean {
  if (Math.min(a.y, b.y) >= bottom) return true
  if (Math.max(a.y + a.height, b.y + b.height) > top) return false
  if (a.mode === b.mode) return true
  const middle = feedInterpolate(a, b, 0.5)
  return middle.y + middle.height <= top
}

// Use the actual displayed box on reversal. Incoming rows start beyond the
// appropriate edge, never at a naked destination inside the viewport.
export function feedOrigins(current: Map<string, FeedBox>, target: FeedPlane, oldOffset: number,
  offset: number, height: number, indices: Map<string, number>, previous?: FeedPlane): Map<string, FeedBox> {
  const origins = new Map<string, FeedBox>()
  // Koma entryAtEdge uses source order, not the nearer edge of the destination.
  let first = Number.POSITIVE_INFINITY
  let last = -1
  current.forEach((box: FeedBox, id: string): void => {
    const index = indices.get(id)
    if (index === undefined) return
    first = Math.min(first, index)
    last = Math.max(last, index)
    origins.set(id, feedAt(box, box.y + (offset - oldOffset)))
  })
  for (const id of target.window(offset, height, height)) {
    if (origins.has(id)) continue
    const box = target.boxes.get(id)!
    const index = indices.get(id)!
    const old = previous?.boxes.get(id)
    if (last >= 0 && index < first) origins.set(id, feedAt(box, Math.min(box.y, offset - box.height)))
    else if (last >= 0 && index > last) origins.set(id, feedAt(box, Math.max(box.y, offset + height)))
    else origins.set(id, old ? feedAt(old, old.y + offset - oldOffset) : box)
  }
  return origins
}
