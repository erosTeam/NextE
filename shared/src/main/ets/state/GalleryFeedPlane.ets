import { GALLERY_COVER_RATIO_MIN } from '../utils/GalleryColumns'
import { ThemeConstants as T } from '../theme/ThemeConstants'
import { isFeedRow, isFeedOverlay, ListMode } from './ListModeState'

// All y values are content coordinates. There is exactly one scroll offset.
// Native layout never assigns a lane, even between two frames of a spring.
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

export class FeedPlane {
  boxes: Map<string, FeedBox> = new Map<string, FeedBox>()
  order: string[] = []
  height: number = 0
  footer: number = 0
  // Per-lane monotone rows let a fling query only the viewport and its cache.
  private lanes: string[][] = []

  constructor(works: FeedWork[], mode: string, width: number, columns: number, top: number, bottom: number) {
    const row = isFeedRow(mode)
    const simple = mode === ListMode.SIMPLE_LIST
    const overlay = isFeedOverlay(mode)
    const insetX = simple ? T.SPACE_MD : 0
    const insetY = simple ? T.SPACE_SM : 0
    const grid = mode === ListMode.GRID
    const gap = simple ? 0 : row ? T.SPACE_SM : T.GALLERY_GRID_GAP
    const inset = row ? T.SPACE_MD : gap
    const count = row ? 1 : Math.max(1, columns)
    const w = Math.max(1, (width - 2 * inset - (count - 1) * gap) / count)
    const ends: number[] = []
    for (let i = 0; i < count; i++) {
      this.lanes.push([])
      ends.push(top + (row || grid ? gap : 0))
    }
    for (const work of works) {
      if (this.boxes.has(work.id)) continue
      let lane = grid ? this.order.length % count : 0
      if (!grid) {
        for (let i = 1; i < count; i++) if (ends[i] < ends[lane]) lane = i
      }
      const cw = simple ? T.SIMPLE_THUMB_W : row ? Math.min(w / 3, T.LIST_CARD_WIDE_COVER_WIDTH) : w
      const ch = simple ? T.SIMPLE_THUMB_H : row ? work.caption : w / (grid ? T.GALLERY_GRID_COVER_RATIO : work.ratio)
      const ty = simple ? insetY : overlay ? ch : row ? 0 : ch + (grid ? T.SPACE_XS : T.SPACE_SM)
      const h = simple ? ch + 2 * insetY + T.SIMPLE_DIVIDER : overlay ? ch : ty + (grid ? T.GALLERY_GRID_INFO_HEIGHT : work.caption)
      // Resolve static fit only at the endpoints. A transient slot ratio
      // cannot decide which part of the original bitmap should be visible.
      const r = work.source
      const contain = row && !simple ? r - cw / ch > 0.28 || cw / ch - r > 0.2 :
        (grid || simple) ? 1 / r <= 0.8 || 1 / r >= 2.2 : r < GALLERY_COVER_RATIO_MIN
      const imageWidth = r > 0 ? (contain ? Math.min(cw, ch * r) : Math.max(cw, ch * r)) : cw
      this.boxes.set(work.id, { x: inset + lane * (w + gap), y: ends[lane], width: w, height: h,
        insetX: insetX, insetY: insetY, coverWidth: cw, coverHeight: ch, mode: mode, imageWidth: imageWidth,
        imageHeight: r > 0 ? imageWidth / r : ch, textX: simple ? insetX + cw + T.SPACE_SM : row ? cw : 0, textY: ty })
      this.lanes[lane].push(work.id)
      this.order.push(work.id)
      ends[lane] += h + gap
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
    best = { id: id, fraction: Math.max(0, Math.min(1, point / box.coverHeight)), y: y }
  })
  return best
}

export function feedAt(box: FeedBox, y: number): FeedBox {
  return { x: box.x, y: y, width: box.width, height: box.height, coverWidth: box.coverWidth,
    insetX: box.insetX, insetY: box.insetY, coverHeight: box.coverHeight, mode: box.mode,
    imageWidth: box.imageWidth, imageHeight: box.imageHeight, textX: box.textX, textY: box.textY }
}

export function feedInterpolate(a: FeedBox, b: FeedBox, t: number): FeedBox {
  if (t <= 0) return a
  if (t >= 1) return b
  const mix = (x: number, y: number): number => x + (y - x) * t
  const width = mix(a.width, b.width)
  let height = mix(a.height, b.height)
  const cw = mix(a.coverWidth, b.coverWidth)
  const ch = mix(a.coverHeight, b.coverHeight)
  // The two clear rectangles form an L. Linear interpolation of the text
  // origin through that L would put the title *inside* the bitmap.
  const fromRow = isFeedRow(a.mode)
  const toRow = isFeedRow(b.mode)
  const mode = t < 0.5 ? a.mode : b.mode
  const insetX = mix(a.insetX, b.insetX)
  const insetY = mix(a.insetY, b.insetY)
  const gap = mode === ListMode.GRID ? T.SPACE_XS : isFeedOverlay(mode) ? 0 : T.SPACE_SM
  if (fromRow !== toRow) {
    // A caption cannot surrender half of its rows on the way to the
    // other side of the cover. Keep its full measured block until the
    // side column has half its final width, then release the reserve.
    // The remaining distance may start at a live (interrupted) frame.
    const row = fromRow ? a : b
    const column = fromRow ? b : a
    const rowPhase = fromRow ? 1 - t : t
    const reserve = column.height - column.coverHeight
    const release = Math.max(0, rowPhase * 2 - 1)
    height = ch + reserve * (1 - release) + (row.height - row.coverHeight) * rowPhase
  } else if (!fromRow && a.mode !== b.mode && !isFeedOverlay(a.mode) && !isFeedOverlay(b.mode)) {
    // Grid and waterfall share the lower slot. Exchange the text only
    // while it can still fit the taller of the two descriptions.
    const oldBlock = a.height - a.coverHeight
    const newBlock = b.height - b.coverHeight
    const u = oldBlock > newBlock ? Math.max(0, t * 2 - 1) : Math.min(1, t * 2)
    height = ch + oldBlock + (newBlock - oldBlock) * u
  }
  return { x: mix(a.x, b.x), y: mix(a.y, b.y), width: width, height: height,
    coverWidth: cw, coverHeight: ch, mode: mode, insetX: insetX, insetY: insetY,
    imageWidth: mix(a.imageWidth, b.imageWidth), imageHeight: mix(a.imageHeight, b.imageHeight),
    textX: isFeedRow(mode) ? insetX + cw + (mode === ListMode.SIMPLE_LIST ? T.SPACE_SM : 0) : 0,
    textY: isFeedRow(mode) ? insetY : ch + gap }
}

// Top is linear. Bottom is linear on either side of the caption
// handoff at 1/2. Both ends can be above the viewport while the
// retained text block still enters it, or on opposite sides of it.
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
  offset: number, height: number): Map<string, FeedBox> {
  const origins = new Map<string, FeedBox>()
  current.forEach((box: FeedBox, id: string): void => {
    if (target.boxes.has(id)) origins.set(id, feedAt(box, box.y + (offset - oldOffset)))
  })
  for (const id of target.window(offset, height, height)) {
    if (origins.has(id)) continue
    const box = target.boxes.get(id)!
    const above = box.y + box.height / 2 < offset + height / 2
    origins.set(id, feedAt(box, above ? Math.min(box.y, offset - box.height) : Math.max(box.y, offset + height)))
  }
  return origins
}
