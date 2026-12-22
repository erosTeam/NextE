import { curves, FrameCallback, UIContext, UIUtils } from '@kit.ArkUI'
import { appMotion, AppMotionProfile, MotionPolicy } from './MotionSettings'
import { PinchRect } from './PinchColumnAnchor'

// Safety cap for the frame-driven pinch-anchor retry (32 frames ≈ 0.5s at 60fps). The retry only
// runs when the new column layout is not yet measurable synchronously after apply; it ends on the
// first frame where the anchor cover rect is readable. This is a frame condition, not a fixed delay.
const PINCH_ANCHOR_MAX_FRAMES: number = 32
const PINCH_ANCHOR_APPLY_TOLERANCE: number = 0.25
const PINCH_ANCHOR_STABLE_TOLERANCE: number = 0.5
const PINCH_ANCHOR_MAX_SCROLLS: number = 2

class MotionSettleFrame extends FrameCallback {
  private readonly run: (time: number) => void

  constructor(run: (time: number) => void) {
    super()
    this.run = run
  }

  onFrame(_frameTimeInNano: number): void {
    this.run(_frameTimeInNano)
  }

  onIdle(_timeLeftInNano: number): void {}
}

/**
 * List adaptive cards publish their cover-slot height in the same frame the motion starts; predict
 * the resulting stretched image box (width equal to the cover, height filling the slot) so the
 * start poses match the first rendered layout instead of the transient minimum-height box.
 */
function predictListImageBoxes(items: GalleryLayoutItem[]): void {
  for (let i = 0; i < items.length; i++) {
    const parts: Map<string, GalleryBox> = items[i].parts
    const cover: GalleryBox | undefined = parts.get('cover')
    const image: GalleryBox | undefined = parts.get('image')
    if (cover === undefined || image === undefined) continue
    if (!(cover.width > 0 && cover.height > 0 && image.width > 0 && image.height > 0)) continue
    if (Math.abs(image.width - cover.width) <= 0.5 && image.height < cover.height - 0.5) {
      parts.set('image', { x: cover.x, y: cover.y, width: cover.width, height: cover.height })
    }
  }
}

/**
 * Port of Koma's LibraryGridMotion (entry/src/main/ets/state/LibraryGridMotion.ets) for NextE's
 * gallery: one shared container-swap motion for the menu switch (grid <-> waterfall) and the pinch
 * column change.
 *
 * Reused from Koma verbatim in shape (see line cites):
 *  - measuredBox / readParts (232-246): nodes are measured with getFrameNodeById ->
 *    getMeasuredSize() + getPositionToWindow() (px -> vp), never getRectangleById.
 *  - visibleItems (256-304): walk out from the pivot in both directions from the scroller's real
 *    item rects; a cached (empty) rect falls back to the measured cover.
 *  - cardStep (337-379): the cover BOX translates only; the IMAGE scales by old/new width+height;
 *    the cover radius is compensated 1/sqrt(sx*sy) (129-131); the title only takes the font-size
 *    ratio (never stretched); a new part starts at ENTER (alpha 0).
 *  - play (570-599): one animateTo per stagger start (rank*22 ms, capped at rank 10), the last rank
 *    releases the sequence.
 *  - changeColumns order (836-892): old geometry measured before -> ONE animateTo transaction that
 *    applies the layout change, measures the new geometry and starts the spring.
 *  - container swap (861-872): Koma's `replaceList` path — when the switch mounts a different
 *    native container (NextE: GridItem <-> FlowItem), the anchor's new rect is read in the new
 *    container and the scroll corrected inside the same transaction.
 *
 * NextE adaptations (explicit, not assumed away):
 *  - Home keeps the FlowItem and clipped image in one native tree across three modes.
 *    Other surfaces can still replace a container, so the adapter supplies their reveal policy.
 *  - NextE has Grid / WaterFlow / List containers; GalleryLayoutViewport is their only difference.
 *    WaterFlow has no listGroup/getItemRectInGroup, so coverRect uses the scroller's item rect.
 */

/** On-screen box in vp (window coords for parts, scroller-local for item rects). */
export interface GalleryBox {
  x: number
  y: number
  width: number
  height: number
}

export interface GalleryLayoutItem {
  /** Compact captions are descendants of the translated cover. */
  titleOnCover?: boolean
  index: number
  id: string
  rect: GalleryBox
  parts: Map<string, GalleryBox>
}

export type GalleryLayoutMotionMode = 'staggered' | 'synchronized' | 'off'

/** One applied pose for an item container or a card part. */
export interface GalleryPose {
  x: number
  y: number
  sx: number
  sy: number
  alpha: number
  width?: number
  height?: number
}

/** Container adapter: the only place the Grid / WaterFlow / List differences live. */
export interface GalleryLayoutViewport {
  /** Identifies the live container+scroller (Koma: sequence.scroller). */
  containerKey: string
  itemCount: number
  windowHeight: number
  motion: GalleryLayoutMotionMode
  /** Real item rect in scroller-local vp (undefined when the cell is not mounted). */
  itemRect(index: number): GalleryBox | undefined
  /** Stable work id at index (undefined when the row is not addressable). */
  workIdAt(index: number): string | undefined
  /** Mounted node ids for a work part: 'cover' | 'image' | 'title'. */
  partNodeId(workId: string, part: string): string | undefined
  /** Current vertical scroll offset (vp) and a synchronous scroll correction for an anchor work. */
  offset?(): number
  scrollBy?(dy: number): void
  /** Center of the container's currently visible content range after a layout swap. */
  visiblePivot?(): number
  /**
   * Koma replaceList helper for lazily built containers (List): synchronously scroll missing
   * retained works into view to measure their target boxes, then restore the scroll offset.
   * Returned boxes are expressed at the restored scroll offset.
   */
  revealMeasure?(missingIds: string[]): GalleryLayoutItem[]
  /** List-style containers settle card metrics one frame after mounting; re-measure before springing. */
  settleNextFrame?(): boolean
  /**
   * Visible viewport rectangle in window vp (the same coordinate space as measured cover boxes).
   * ReplaceList anchoring uses this instead of assuming scroller-local itemRect equals window vp.
   */
  viewportFrame?(): GalleryBox | undefined
  /** Koma centerWork: bring the anchored work back into the new container's window by index. */
  centerWork?(index: number): void
  waterfallRelayout?(): boolean
  permanentFeed?(): boolean
  slidingWindow?(): boolean
  titleOnCover?(): boolean
}

const GALLERY_PARTS: string[] = ['cover', 'image', 'title']

/** Koma measuredBox (LibraryGridMotion.ets:232-239). */
export function galleryMeasuredBox(ui: UIContext, id: string): GalleryBox | undefined {
  const node = ui.getFrameNodeById(id)
  if (!node) return undefined
  const size = node.getMeasuredSize()
  if (size.width <= 0 || size.height <= 0) return undefined
  const origin = node.getPositionToWindow()
  return { x: origin.x, y: origin.y, width: ui.px2vp(size.width), height: ui.px2vp(size.height) }
}

/** Koma readParts (LibraryGridMotion.ets:241-246). */
export function galleryReadParts(ui: UIContext, view: GalleryLayoutViewport, workId: string,
  parts: Map<string, GalleryBox>): void {
  for (const part of GALLERY_PARTS) {
    const nodeId: string | undefined = view.partNodeId(workId, part)
    if (nodeId === undefined || nodeId.length === 0) continue
    const box: GalleryBox | undefined = galleryMeasuredBox(ui, nodeId)
    if (box !== undefined) parts.set(part, box)
  }
}

/** Koma visibleItems (LibraryGridMotion.ets:256-304), adapted to the viewport adapter. */
export function galleryVisibleItems(ui: UIContext, view: GalleryLayoutViewport, pivot: number,
  retained?: Set<string>): GalleryLayoutItem[] {
  const items: GalleryLayoutItem[] = []
  const height: number = view.windowHeight
  if (view.itemCount <= 0) return items
  const frame = view.viewportFrame?.()
  const left: number = frame?.x ?? 0
  const top: number = frame?.y ?? 0
  const safePivot: number = Math.max(0, Math.min(pivot, view.itemCount - 1))
  for (const direction of [1, -1]) {
    for (let i = direction === 1 ? safePivot : safePivot - 1; i >= 0 && i < view.itemCount; i += direction) {
      try {
        const measured: GalleryBox | undefined = view.itemRect(i)
        const cached: boolean = measured === undefined || measured.width <= 0 || measured.height <= 0
        if (cached && height <= 0) break
        const id: string | undefined = view.workIdAt(i)
        if (id === undefined) {
          if (cached) break
          continue
        }
        const parts: Map<string, GalleryBox> = new Map<string, GalleryBox>()
        galleryReadParts(ui, view, id, parts)
        let rect: GalleryBox
        if (cached) {
          // Grid/WaterFlow.getItemRect can exclude a cached row. Use the measured cover only while it
          // is on the expected side of the window; a work that was visible before the change is kept
          // even when its target box falls outside the viewport (Koma extension retention).
          const cover: GalleryBox | undefined = parts.get('cover')
          if (cover === undefined) break
          // A cache node at (0,0) may belong to an earlier layout. As in Koma, accept only
          // positions beyond the edge we are walking towards, even for retained works.
          if (direction > 0 ? cover.y < top + height : cover.y >= top) break
          if (retained !== undefined && !retained.has(id)) break
          // A cached FlowItem includes its whole caption. A cover is only
          // the slot inside it, even if both have the same top-left point.
          const body = view.permanentFeed?.() ? galleryMeasuredBox(ui, id + ':item') : cover
          if (!body || (direction > 0 ? body.y < top + height : body.y >= top)) break
          rect = { x: body.x - left, y: body.y - top, width: body.width, height: body.height }
        } else {
          rect = measured as GalleryBox
        }
        items.push({ index: i, id: id, rect: rect, parts: parts, titleOnCover: view.titleOnCover?.() })
      } catch (_error) {
        // Controllers can throw at the end of a short section; keep the mounted cells already read.
        break
      }
    }
  }
  return items.sort((a: GalleryLayoutItem, b: GalleryLayoutItem): number => a.index - b.index)
}

const GALLERY_REPLACE_ANCHOR_MAX_FRAMES: number = 32

interface GalleryReplaceAnchor {
  id: string
  index: number
  /** Vertical fraction inside the work's real cover box at the viewport center. */
  fraction: number
}

/**
 * Koma replaceList anchorAt: pick the work hit by the viewport center from the real visible cover
 * boxes in one coordinate space (window vp, as measured by galleryReadParts / galleryMeasuredBox).
 * A center in a gap (row/column gap or below a cover) snaps to the nearest cover edge and clamps
 * the fraction to that edge instead of aligning an unrelated cover center.
 */
function galleryReplaceAnchorAtCenter(items: GalleryLayoutItem[], frame: GalleryBox): GalleryReplaceAnchor | undefined {
  if (!(frame.width > 0 && frame.height > 0)) return undefined
  const centerX: number = frame.x + frame.width / 2
  const centerY: number = frame.y + frame.height / 2
  let best: GalleryReplaceAnchor | undefined = undefined
  let bestDistance: number = Number.POSITIVE_INFINITY
  for (let i = 0; i < items.length; i++) {
    const it: GalleryLayoutItem = items[i]
    const cover: GalleryBox | undefined = it.parts.get('cover')
    if (cover === undefined || !(cover.width > 0 && cover.height > 0)) continue
    const dx: number = centerX < cover.x ? cover.x - centerX :
      (centerX > cover.x + cover.width ? centerX - (cover.x + cover.width) : 0)
    const dy: number = centerY < cover.y ? cover.y - centerY :
      (centerY > cover.y + cover.height ? centerY - (cover.y + cover.height) : 0)
    const distance: number = dx * dx + dy * dy
    if (distance >= bestDistance) continue
    const rawFraction: number = (centerY - cover.y) / cover.height
    const fraction: number = Math.max(0, Math.min(1, rawFraction))
    bestDistance = distance
    best = { id: it.id, index: it.index, fraction: fraction }
  }
  return best
}

/** Koma radiusScale (LibraryGridMotion.ets:126-131). */
export function galleryRadiusScale(sx: number, sy: number): number {
  const product: number = sx * sy
  if (product <= 0) return 1
  return 1 / Math.sqrt(product)
}

export function galleryPose(x: number = 0, y: number = 0, sx: number = 1, sy: number = sx,
  alpha: number = 1): GalleryPose {
  return { x: x, y: y, sx: sx, sy: sy, alpha: alpha }
}

export function galleryRestPose(): GalleryPose {
  return galleryPose(0, 0, 1, 1, 1)
}

export function galleryPoseIsRest(p: GalleryPose): boolean {
  return Math.abs(p.x) < 0.01 && Math.abs(p.y) < 0.01 && Math.abs(p.sx - 1) < 0.001 &&
    Math.abs(p.sy - 1) < 0.001 && p.alpha === 1
}

export interface GalleryCardStep {
  /** Item container translation (only when the row moved: Koma `moveRow`). */
  item: GalleryPose
  /** Part poses keyed by part name ('cover' | 'image' | 'title' | ...). */
  parts: Map<string, GalleryPose>
}

/**
 * Koma cardStep (LibraryGridMotion.ets:337-379) for one surviving work across a layout switch.
 * The cover box only translates (its old-minus-new delta minus the item delta when the container
 * already translates); the image inside takes the old/new size ratios; the title takes the
 * font-size ratio; a part present only in the target enters.
 */
export function galleryCardStep(from: GalleryLayoutItem, to: GalleryLayoutItem,
  titleScale: number = 1, itemMoves: boolean = true): GalleryCardStep {
  const rowX: number = itemMoves ? from.rect.x - to.rect.x : 0
  const rowY: number = itemMoves ? from.rect.y - to.rect.y : 0
  const step: GalleryCardStep = { item: galleryPose(rowX, rowY, 1, 1, 1), parts: new Map<string, GalleryPose>() }
  const oldCover = from.parts.get('cover')
  const newCover = to.parts.get('cover')
  // The image modifier belongs to EhThumbnail's clipped surface. The detail id inside
  // that surface measures a fitted bitmap, which may be inset or absent during reuse.
  // Only the cover owns the remaining window delta after the item has moved.
  const coverX = oldCover && newCover ? oldCover.x - newCover.x - rowX : 0
  const coverY = oldCover && newCover ? oldCover.y - newCover.y - rowY : 0
  if (oldCover && newCover && newCover.width > 0 && newCover.height > 0) {
    // Badges stay at their original size and track the moving right/bottom edges.
    step.parts.set('edge', galleryPose(oldCover.width - newCover.width, oldCover.height - newCover.height))
    const image = galleryPose(0, 0, oldCover.width / newCover.width, oldCover.height / newCover.height)
    image.width = oldCover.width
    image.height = oldCover.height
    step.parts.set('image', image)
  }
  to.parts.forEach((end: GalleryBox, part: string): void => {
    if (part === 'image' && step.parts.has('image')) return
    const start: GalleryBox | undefined = from.parts.get(part)
    if (start === undefined) {
      step.parts.set(part, galleryPose(0, 0, 1, 1, 0))
      return
    }
    if (part === 'image') {
      step.parts.set(part, galleryPose(start.x - end.x - rowX, start.y - end.y - rowY,
        end.width > 0 ? start.width / end.width : 1,
        end.height > 0 ? start.height / end.height : 1))
    } else if (part === 'title') {
      const title = galleryPose(start.x - end.x - rowX - (to.titleOnCover ? coverX : 0),
        start.y - end.y - rowY - (to.titleOnCover ? coverY : 0), titleScale, titleScale)
      title.width = start.width
      title.height = start.height
      step.parts.set(part, title)
    } else {
      step.parts.set(part, galleryPose(start.x - end.x - rowX, start.y - end.y - rowY))
    }
  })
  return step
}

/** A resolved motion: what to animate, per work id (index kept for the container item modifier). */
export interface GalleryMotionStep {
  index: number
  id: string
  item: GalleryPose
  parts: Map<string, GalleryPose>
}

export class GalleryMotionPlan {
  readonly containerKey: string
  readonly steps: Map<string, GalleryMotionStep> = new Map<string, GalleryMotionStep>()
  phase: string = 'move'

  constructor(containerKey: string) {
    this.containerKey = containerKey
  }
}

/**
 * Pure comparison producing the motion plan (Koma moveItems 601-649): survivors start at their
 * measured old box, new works enter at their landing spot (Koma ENTER), and unchanged works are
 * omitted. `before` must have been captured BEFORE the layout state mutation.
 */
function galleryOutside(box: GalleryBox, height: number): number {
  if (height <= 0) return 0
  return box.y >= height ? 1 : (box.y + box.height <= 0 ? -1 : 0)
}

export function planGalleryMotion(containerKey: string, before: GalleryLayoutItem[],
  after: GalleryLayoutItem[], titleScale: number = 1, windowHeight: number = 0): GalleryMotionPlan {
  const plan: GalleryMotionPlan = new GalleryMotionPlan(containerKey)
  const origins: Map<string, GalleryLayoutItem> = new Map<string, GalleryLayoutItem>()
  for (const item of before) origins.set(item.id, item)
  for (const end of after) {
    const start: GalleryLayoutItem | undefined = origins.get(end.id)
    if (start === undefined) {
      if (galleryOutside(end.rect, windowHeight) !== 0) continue
      // Koma entryAtEdge: an item arriving outside the old window starts at the measured viewport
      // edge on its side and springs into place instead of fading in at its landing spot.
      let dy: number = 0
      const cover: GalleryBox | undefined = end.parts.get('cover')
      if (cover !== undefined && windowHeight > 0 && before.length > 0) {
        if (end.index > before[before.length - 1].index) {
          dy = Math.max(0, windowHeight - cover.y)
        } else if (end.index < before[0].index) {
          let bottom: number = cover.y + cover.height
          end.parts.forEach((box: GalleryBox): void => {
            bottom = Math.max(bottom, box.y + box.height)
          })
          dy = -Math.max(0, bottom)
        }
      }
      if (Math.abs(dy) > 0.25) {
        const restParts: Map<string, GalleryPose> = new Map<string, GalleryPose>()
        end.parts.forEach((_box: GalleryBox, part: string): void => {
          restParts.set(part, galleryRestPose())
        })
        plan.steps.set(end.id, { index: end.index, id: end.id, item: galleryPose(0, dy, 1, 1, 1),
          parts: restParts })
        continue
      }
      const parts: Map<string, GalleryPose> = new Map<string, GalleryPose>()
      end.parts.forEach((_box: GalleryBox, part: string): void => {
        parts.set(part, galleryPose(0, 0, 1, 1, 0))
      })
      plan.steps.set(end.id, { index: end.index, id: end.id, item: galleryPose(0, 0, 1, 1, 0), parts: parts })
      continue
    }
    let sizeChanged: boolean = false
    end.parts.forEach((box: GalleryBox, part: string): void => {
      const old: GalleryBox | undefined = start.parts.get(part)
      if (old === undefined || Math.abs(old.width - box.width) > 0.5 ||
        Math.abs(old.height - box.height) > 0.5 || Math.abs(old.x - box.x) > 0.5 ||
        Math.abs(old.y - box.y) > 0.5) {
        sizeChanged = true
      }
    })
    const dx: number = start.rect.x - end.rect.x
    const dy: number = start.rect.y - end.rect.y
    // Koma moveItems: a work that stays outside the same window edge on both sides does not move.
    const endEdge: number = galleryOutside(end.rect, windowHeight)
    if (endEdge !== 0 && galleryOutside(start.rect, windowHeight) === endEdge) continue
    if (Math.abs(dx) < 0.25 && Math.abs(dy) < 0.25 && !sizeChanged) continue
    const card: GalleryCardStep = galleryCardStep(start, end, titleScale, true)
    plan.steps.set(end.id, { index: end.index, id: end.id, item: card.item, parts: card.parts })
  }
  return plan
}

// Work outwards from the pressed work. Its normalized cover point is the
// interpolation of the two measured points (including any real scroll cap).
// No neighbour may subsequently move it. Resolve the whole card including text.
export function galleryFeedFrame(before: GalleryLayoutItem[], after: GalleryLayoutItem[],
  progress: (id: string) => number, separateLanes: boolean = true, anchorId: string = ''): GalleryLayoutItem[] {
  const targets = new Map<string, GalleryLayoutItem>()
  for (const item of after) targets.set(item.id, item)
  const origins = new Map<string, GalleryLayoutItem>()
  for (const item of before) origins.set(item.id, item)
  const frame: GalleryLayoutItem[] = []
  const pivot = separateLanes ? after.findIndex((item: GalleryLayoutItem): boolean => item.id === anchorId) : -1
  const ordered = pivot > 0 ? after.slice(0, pivot + 1).reverse().concat(after.slice(pivot + 1)) : after
  // Exchange lanes on a shared clock. The vertical paths retain each
  // work's own stagger. Only neighbours changing sides need clearance.
  let phase = 0
  let moving = 0
  if (separateLanes) {
    for (const work of ordered) {
      if (!origins.has(work.id)) continue
      phase += progress(work.id)
      moving++
    }
    if (moving > 0) phase /= moving
  }
  // The odds of lateral travel are the cube of the clock odds. Invert
  // that same curve to compute the exact first/last edge contact below.
  const lateral = phase ** 3 / (phase ** 3 + (1 - phase) ** 3)
  const clearanceTime = (gap: number): number => Math.cbrt(gap) / (Math.cbrt(gap) + Math.cbrt(1 - gap))
  for (const target of ordered) {
    const old = origins.get(target.id)
    if (!old) continue
    const travel = progress(target.id)
    const p = separateLanes ? lateral : travel
    const mix = (a: GalleryBox, b: GalleryBox): GalleryBox => {
      return { x: a.x + (b.x - a.x) * p, y: a.y + (b.y - a.y) * p,
        width: a.width + (b.width - a.width) * p, height: a.height + (b.height - a.height) * p }
    }
    const box = mix(old.rect, target.rect)
    const initialY = box.y
    if (separateLanes && target.id !== anchorId) box.y = old.rect.y + (target.rect.y - old.rect.y) * travel
    const above = target.index < (targets.get(anchorId)?.index ?? -1)
    for (const previous of frame) {
      if (!separateLanes) break
      const a = previous.rect
      const start = origins.get(previous.id)!.rect
      const end = targets.get(previous.id)!.rect
      const left = start.x - old.rect.x - old.rect.width
      const right = old.rect.x - start.x - start.width
      const endsLeft = end.x - target.rect.x - target.rect.width
      const endsRight = target.rect.x - end.x - end.width
      // A separating horizontal axis at both ends is preserved by the
      // common lateral interpolation, including different column widths.
      if ((left >= 0 && endsLeft >= 0) || (right >= 0 && endsRight >= 0)) continue
      const oldOverlap = above ? old.rect.y + old.rect.height - start.y : start.y + start.height - old.rect.y
      const newOverlap = above ? target.rect.y + target.rect.height - end.y : end.y + end.height - target.rect.y
      // Clear the caption before the first horizontal contact, and don't
      // let it descend again until the destination lanes are separate.
      const exit = left >= 0 ? left / (left - endsLeft) : right >= 0 ? right / (right - endsRight) : 0
      const enter = endsLeft >= 0 ? endsLeft / (endsLeft - left) : endsRight >= 0 ? endsRight / (endsRight - right) : 0
      const leave = phase === 0 ? 1 : exit > 0 ? Math.max(0, 1 - phase / clearanceTime(exit)) : 0
      const arrive = phase === 1 ? 1 : enter > 0 ? Math.max(0, 1 - (1 - phase) / clearanceTime(enter)) : 0
      const allowance = Math.max(0, oldOverlap) * leave + Math.max(0, newOverlap) * arrive
      if (above) box.y = Math.min(box.y, a.y - box.height + allowance)
      else box.y = Math.max(box.y, a.y + a.height - allowance)
    }
    const parts = new Map<string, GalleryBox>()
    target.parts.forEach((end: GalleryBox, name: string): void => {
      const part = mix(old.parts.get(name) ?? end, end)
      part.y += box.y - initialY
      parts.set(name, part)
    })
    frame.push({ id: target.id, index: target.index, rect: box, parts: parts })
  }
  return pivot > 0 ? frame.sort((a: GalleryLayoutItem, b: GalleryLayoutItem): number => a.index - b.index) : frame
}

/** Applies poses to the live attributes (cards / scaffolds implement this via AttributeModifier). */
export interface GalleryMotionSink {
  /** Publish the starting poses (called in a zero-duration transaction, then the springs run). */
  begin(plan: GalleryMotionPlan): void
  applyItem(index: number, id: string, pose: GalleryPose): void
  applyPart(id: string, part: string, pose: GalleryPose): void
  /** The last spring finished: release the pose states (Koma's sequence release). */
  finish(): void
  /** Koma extension: temporarily retain at least this many old visible works in the new container. */
  hold?(items: number): void
  releaseHold?(): void
  /** Publish measured target cover heights before the first frame so incoming cards are stable. */
  syncCoverHeights?(items: GalleryLayoutItem[]): void
}

/**
 * One pinch column-change request handed to the same controller the menu layout switch uses.
 * The scaffold owns the gesture state (captured anchor, top guard / reverse reuse) and supplies the
 * primitive scroller callbacks; the controller owns the single anchor correction and the motion
 * plan so the menu and pinch paths cannot drift or apply two corrections.
 */
export class GalleryPinchColumnRequest {
  readonly anchorId: string
  readonly fraction: number
  readonly anchorY: number
  readonly topGuard: boolean
  /** Gallery index (0-based) of the anchored work, or -1 when there is no usable anchor. */
  readonly anchorIndex: number
  readonly moreColumns: boolean
  /** Cover-part rect of the anchored work relative to the scroller (scaffold `rectOfRaw`). */
  readonly rectOfId: (id: string) => PinchRect | undefined
  /** Koma centerWork: bring the anchored work back into the new layout's window by index. */
  readonly centerId: (id: string) => void
  /** Reports the measured anchor top after correction/verification (Koma `previous.top`). */
  readonly onCorrected?: (id: string, targetTop: number, appliedDy: number) => void
  /** Cover height measured when the anchor was captured (0 disables the new-layout height gate). */
  readonly capturedHeight: number

  constructor(anchorId: string, fraction: number, anchorY: number, topGuard: boolean,
    anchorIndex: number, moreColumns: boolean,
    rectOfId: (id: string) => PinchRect | undefined,
    centerId: (id: string) => void,
    onCorrected?: (id: string, targetTop: number, appliedDy: number) => void,
    capturedHeight: number = 0) {
    this.anchorId = anchorId
    this.fraction = fraction
    this.anchorY = anchorY
    this.topGuard = topGuard
    this.anchorIndex = anchorIndex
    this.moreColumns = moreColumns
    this.rectOfId = rectOfId
    this.centerId = centerId
    this.onCorrected = onCorrected
    this.capturedHeight = capturedHeight
  }

  anchorActive(): boolean {
    return !this.topGuard && this.anchorId.length > 0 && this.anchorIndex >= 0 &&
      this.fraction >= 0 && this.fraction <= 1
  }
}

class PinchAnchorCorrectionState {
  centered: boolean = false
  verifying: boolean = false
  lastDy: number = NaN
  lastHeight: number = 0
  applied: number = 0
  scrolls: number = 0
}

const PINCH_ATTEMPT_READY: number = 0
const PINCH_ATTEMPT_DONE: number = 1
const PINCH_ATTEMPT_VERIFY: number = 2

/** State shared by the synchronous handoff, the deferred-layout handoff and scroll verification. */
class PinchHandoffState {
  applied: number = 0
  scrolls: number = 0
  rect: PinchRect | undefined = undefined
  finished: boolean = false
}

/**
 * Shared controller (Koma's `sequence` + `play`): capture old geometry before the change, then run
 * exactly one animateTo transaction that performs the state change, measures the new geometry and
 * starts the staggered springs. The revision guard drops stale finish callbacks.
 */
export class GalleryLayoutMotionController {
  private revision: number = 0
  private plan: GalleryMotionPlan | undefined = undefined
  private oldEdge: number = 0
  private feedFrame: GalleryLayoutItem[] = []
  private feedAnchorId: string = ''
  isAnimating(): boolean {
    return this.plan !== undefined
  }

  /** Koma heldEdge (LibraryGridMotion.ets:487-489): old decode edge while the motion is running. */
  heldEdge(fallback: number): number {
    return this.plan !== undefined && this.oldEdge > 0 ? this.oldEdge : fallback
  }

  private detachLayout?: () => void

  private stopWatchingLayout(): void {
    this.detachLayout?.()
    this.detachLayout = undefined
  }

  reset(): void {
    this.stopWatchingLayout()
    this.feedFrame = []
    this.revision++
    this.plan = undefined
  }

  /** Measure old geometry now (must run before the layout state is mutated). */
  capture(ui: UIContext, view: GalleryLayoutViewport, pivot: number, nextDecodeEdge: number = 0): GalleryLayoutItem[] {
    this.oldEdge = nextDecodeEdge
    const mounted = galleryVisibleItems(ui, view, pivot)
    if (!view.permanentFeed?.() || this.feedFrame.length === 0) return mounted
    const drawn = new Map<string, GalleryLayoutItem>()
    for (const item of this.feedFrame) drawn.set(item.id, item)
    return mounted.map((item: GalleryLayoutItem): GalleryLayoutItem => drawn.get(item.id) ?? item)
  }

  /**
   * Koma changeColumns order: one animateTo that applies the layout change and then measures and
   * plays. `apply` runs inside the transaction so the new geometry is read after the change has
   * been committed to the tree.
   */
  change(ui: UIContext, view: GalleryLayoutViewport, before: GalleryLayoutItem[], pivot: number,
    apply: () => void, sink: GalleryMotionSink, titleScale: number = 1,
    pinch?: GalleryPinchColumnRequest): void {
    const change = (): void => this.changeLayout(ui, view, before, pivot, apply, sink, titleScale, pinch)
    if (!view.permanentFeed?.() || before.length === 0 || view.motion === 'off') {
      change()
      return
    }
    // Layout, measured scroll and inverse poses must not close separate
    // native transactions. applySync still lets us read intermediate layout.
    ui.animateTo({ duration: 0 }, (): void => {
      this.committingFeed = true
      try {
        change()
      } finally {
        this.committingFeed = false
      }
    })
  }

  private committingFeed: boolean = false

  private commitNow(ui: UIContext, update: () => void): void {
    if (this.committingFeed) update()
    else ui.animateTo({ duration: 0 }, update)
  }

  private changeLayout(ui: UIContext, view: GalleryLayoutViewport, before: GalleryLayoutItem[], pivot: number,
    apply: () => void, sink: GalleryMotionSink, titleScale: number, pinch?: GalleryPinchColumnRequest): void {
    this.stopWatchingLayout()
    const revision: number = ++this.revision
    if (this.plan !== undefined) {
      // A new change interrupts an active motion or a provisional start-pose plan: release the
      // old pose state before arming the new transaction (otherwise an empty new plan could leave
      // stale provisional poses applied).
      sink.finish()
    }
    this.plan = undefined
    this.feedFrame = []
    this.feedAnchorId = pinch?.anchorActive() ? pinch.anchorId : ''
    if (view.motion === 'off' || before.length === 0) {
      if (pinch === undefined) {
        apply()
        return
      }
      const syncRan: boolean = this.applyPinchTransaction(ui, view, apply, pinch)
      if (pinch.anchorActive()) {
        if (syncRan) {
          const state: PinchHandoffState = new PinchHandoffState()
          const outcome: number = this.attemptPinchAnchorCorrectionSync(ui, view, pinch, state)
          if (outcome === PINCH_ATTEMPT_DONE) {
            state.finished = true
            if (state.rect !== undefined) {
              this.reportPinchAnchorCorrection(pinch, state.rect, state.applied)
            }
            return
          }
          const noop: () => void = (): void => {}
          if (outcome === PINCH_ATTEMPT_VERIFY) {
            this.schedulePinchVerificationFrame(ui, view, pinch, revision, state, 1, noop, noop)
            return
          }
          this.schedulePinchDeferredHandoff(ui, view, pinch, revision, state, 1, noop, noop, noop)
          return
        }
        this.startPinchAnchorCorrection(ui, view, pinch, revision, (): void => {}, (): void => {})
      }
      return
    }
    // Koma extension: keep the old visible works alive in the incoming container during the motion.
    const height: number = view.windowHeight
    const retained: Set<string> = new Set<string>()
    let retainedVisible: number = 0
    for (let i = 0; i < before.length; i++) {
      const it: GalleryLayoutItem = before[i]
      if (height <= 0 || (it.rect.y < height && it.rect.y + it.rect.height > 0)) {
        retained.add(it.id)
        retainedVisible++
      }
    }
    // Expand the existing native window before a change can recycle the outgoing rows.
    // Sliding sections on other surfaces still need the atomic cache + layout update below.
    const preheld = retainedVisible > 0 && view.permanentFeed?.() === true
    if (preheld) {
      this.commitNow(ui, (): void => {
        this.applyLayoutSync((): void => { sink.hold?.(retainedVisible) })
      })
    }
    // A WaterFlow layout may finish between applySync and the next frame
    // callback. Publish the inverse at layout completion too, before waiting
    // for scroll verification. Ignore reentrant layouts caused by the poses.
    if (preheld && ui.getUIObserver) {
      const observer = ui.getUIObserver()
      const onLayout = (): void => {
        if (revision !== this.revision || this.committingFeed) return
        this.committingFeed = true
        try {
          this.publishProvisionalPoses(ui, view, before, pivot, retained, titleScale, height, sink, revision)
        } finally {
          this.committingFeed = false
        }
      }
      observer.on('didLayout', onLayout)
      this.detachLayout = (): void => { observer.off('didLayout', onLayout) }
    }
    const applyRetained = (): void => {
      // Change cache visibility and column count in the SAME native layout. A separate
      // cache pass can rebuild a sliding section after its destinations were measured.
      if (!preheld && retainedVisible > 0) sink.hold?.(retainedVisible)
      apply()
    }
    const profile: AppMotionProfile = appMotion()
    if (pinch !== undefined) {
      const afterPivot: number = pinch.anchorActive() && pinch.anchorIndex >= 0 ? pinch.anchorIndex :
        (view.visiblePivot !== undefined ? view.visiblePivot() : pivot)
      const finishChange: () => void = (): void => {
        this.completeChange(ui, view, before, afterPivot, retained, titleScale, height, sink,
          revision, profile)
      }
      // Koma changeColumns handoff: apply the new width and center the work under the fingers in one
      // zero-duration transaction. V2 state is marked dirty synchronously so the new layout and its
      // measured boxes are readable before the next frame can paint the uncorrected target; the
      // measured anchor correction, motion plan and start poses are then published in this same
      // turn. If the new layout is still not observable (layout pass deferred or target virtualized),
      // the first frame callback that observes the new layout measures/corrects/publishes before
      // that frame paints, and a scroll that is not consumed synchronously is verified on frames
      // (bounded) rather than reported as corrected. If UIUtils is unavailable (runtime harness),
      // keep the existing frame state machine unchanged.
      const syncRan: boolean = this.applyPinchTransaction(ui, view, applyRetained, pinch)
      if (pinch.anchorActive()) {
        if (syncRan) {
          const state: PinchHandoffState = new PinchHandoffState()
          const outcome: number = this.attemptPinchAnchorCorrectionSync(ui, view, pinch, state)
          if (outcome === PINCH_ATTEMPT_DONE) {
            state.finished = true
            if (state.rect !== undefined) {
              this.reportPinchAnchorCorrection(pinch, state.rect, state.applied)
            }
            finishChange()
            return
          }
          if (outcome === PINCH_ATTEMPT_VERIFY) {
            // Keep the old pictures on screen with start poses while the unconsumed/clamped scroll
            // is verified; do not report success or start springs for an unverified landing.
            this.publishProvisionalPoses(ui, view, before, afterPivot, retained, titleScale,
              height, sink, revision)
            this.schedulePinchVerificationFrame(ui, view, pinch, revision, state, 1, finishChange,
              finishChange)
            return
          }
          const onProvisional: () => void = (): void => {
            this.publishProvisionalPoses(ui, view, before, afterPivot, retained, titleScale,
              height, sink, revision)
          }
          if (view.permanentFeed?.()) onProvisional()
          this.schedulePinchDeferredHandoff(ui, view, pinch, revision, state, 1, onProvisional,
            finishChange, finishChange)
          return
        }
        // No UIUtils in this runtime harness: preserve the original frame-verified state machine.
        this.startPinchAnchorCorrection(ui, view, pinch, revision, finishChange, finishChange)
        return
      }
      if (syncRan && pinch.anchorId.length > 0 && !this.pinchLayoutChanged(pinch)) {
        // Top-guard pinch has no anchor correction, but a deferred layout must still be measured and
        // its start poses published in the first frame where the new layout is observable.
        this.completePinchWhenLayoutReady(ui, view, pinch, revision, 1, finishChange, finishChange)
        return
      }
      finishChange()
      return
    }
    // Koma replaceList anchor: hit-test the viewport center against real cover boxes in window vp,
    // keep the same work and its cover fraction at that visible point across the container swap,
    // then centerWork the work into the new container and correct the scroll. Top guard: at the very
    // top there is no scroll room above, so leave the list pinned to the top as before.
    const oldOffset: number = view.offset !== undefined ? view.offset() : 0
    const frame: GalleryBox | undefined = view.viewportFrame !== undefined ? view.viewportFrame() : undefined
    let replaceAnchor: GalleryReplaceAnchor | undefined = undefined
    if (oldOffset > 0.25 && frame !== undefined && height > 0) {
      replaceAnchor = galleryReplaceAnchorAtCenter(before, frame)
    }
    // Koma changeColumns order: the apply runs in its own transaction; after mounting the new
    // container, centerWork brings the anchored work into that container's window.
    this.commitNow(ui, (): void => {
      this.applyLayoutSync(applyRetained)
      if (replaceAnchor !== undefined && view.centerWork !== undefined &&
        !((view.slidingWindow?.() || view.permanentFeed?.()) && view.itemRect(replaceAnchor.index) !== undefined)) {
        view.centerWork(replaceAnchor.index)
      }
    })
    const afterPivot: number = replaceAnchor !== undefined ? replaceAnchor.index :
      (view.visiblePivot !== undefined ? view.visiblePivot() : pivot)
    const mountMenu = (attempt: number): void => {
      if (revision !== this.revision) return
      // Profile monitors can deliver the new mode after the caller returns.
      // A mounted old cover alone is not proof of an incoming layout.
      if (preheld && this.detachLayout && attempt < GALLERY_REPLACE_ANCHOR_MAX_FRAMES) {
        const after = this.measureAfterItems(ui, view, afterPivot, retained)
        if (!planGalleryMotion(view.containerKey, before, after, titleScale, height).steps.size) {
          ui.postFrameCallback(new MotionSettleFrame((): void => mountMenu(attempt + 1)))
          return
        }
      }
      if (replaceAnchor === undefined || frame === undefined || view.scrollBy === undefined) {
        this.completeChange(ui, view, before, afterPivot, retained, titleScale, height, sink,
          revision, profile)
        return
      }
      const targetCover: GalleryBox | undefined = this.measureReplaceAnchorCover(ui, view, replaceAnchor)
      if (targetCover === undefined) {
        // Target virtualization: wait for the new container to mount the anchor's cover, re-centering
        // on frames until measurable (bounded, no fixed delay).
        if (view.permanentFeed?.()) {
          this.publishProvisionalPoses(ui, view, before, afterPivot, retained, titleScale, height, sink, revision)
        }
        this.retryReplaceAnchor(ui, view, before, afterPivot, retained, titleScale, height, sink,
          revision, profile, replaceAnchor, frame, 1)
        return
      }
      this.finishReplaceAnchor(ui, view, before, afterPivot, retained, titleScale, height, sink,
        revision, profile, replaceAnchor, frame, targetCover)
    }
    mountMenu(0)
  }

  /**
   * V2 state normally marks its observed UI dirty in a later microtask, so animateTo sees the old
   * layout and the new layout would paint unposed before postFrame callbacks finish. official API 22
   * UIUtils.applySync marks the state and re-renders UI nodes synchronously (Koma commits targets
   * with the same API inside animateTo), letting the shared handoff measure and publish in the same
   * turn. When the API is unavailable (runtime harness) or rejects, fall back to a plain apply so
   * the frame-verified correction keeps working.
   */
  private applyLayoutSync(apply: () => void): boolean {
    let entered: boolean = false
    let completed: boolean = false
    try {
      UIUtils.applySync((): void => {
        entered = true
        apply()
        completed = true
      })
    } catch (error) {
      if (!entered) {
        apply()
        return false
      }
      if (!completed) {
        throw error as Error
      }
    }
    if (entered && completed) {
      // applySync already renders the modified V2 nodes; flushUIUpdates is an idempotent guard for
      // any pending UI dirty work before measuring in the same transaction. If the platform still
      // defers the layout pass, the measured-height gate below hands off to the frame handoff.
      try {
        UIUtils.flushUIUpdates()
      } catch (_error) {
      }
      return true
    }
    return false
  }

  private pinchLayoutChanged(pinch: GalleryPinchColumnRequest): boolean {
    const rect: PinchRect | undefined = pinch.rectOfId(pinch.anchorId)
    if (rect === undefined || rect.height <= 0) {
      return false
    }
    return pinch.capturedHeight <= 0 ||
      Math.abs(rect.height - pinch.capturedHeight) > PINCH_ANCHOR_STABLE_TOLERANCE
  }

  private applyPinchTransaction(ui: UIContext, view: GalleryLayoutViewport, apply: () => void,
    pinch: GalleryPinchColumnRequest): boolean {
    let syncRan: boolean = false
    this.commitNow(ui, (): void => {
      syncRan = this.applyLayoutSync(apply)
      if (pinch.anchorActive()) {
        // Do not scroll the old layout when the V2 tree has not refreshed yet: centering old
        // geometry would shift the old picture while the new layout is still pending. The
        // deferred handoff centers once the new layout is observable instead.
        // WaterFlow.SLIDING_WINDOW can reassign lanes after a jump and realign its
        // sections on scroll stop. A mounted anchor only needs the measured residual.
        if (!view.slidingWindow?.() && !view.permanentFeed?.() && (!syncRan || this.pinchLayoutChanged(pinch))) {
          try {
            pinch.centerId(pinch.anchorId)
          } catch (_error) {
          }
        }
      }
    })
    return syncRan
  }

  /**
   * Koma anchor correction when the new layout is observable in this call. Reports success
   * (PINCH_ATTEMPT_DONE) only when the measured residual is within tolerance (or there is no scroll
   * primitive). A scroll that is not consumed synchronously, or residual left at the scroll cap,
   * returns PINCH_ATTEMPT_VERIFY so the caller keeps old pictures with start poses and verifies the
   * real measured landing on frames instead of misreporting the residual as corrected.
   */
  private attemptPinchAnchorCorrectionSync(ui: UIContext, view: GalleryLayoutViewport,
    pinch: GalleryPinchColumnRequest, state: PinchHandoffState): number {
    const first: PinchRect | undefined = pinch.rectOfId(pinch.anchorId)
    if (first === undefined || first.height <= 0) {
      return PINCH_ATTEMPT_READY
    }
    const layoutChanged: boolean = pinch.capturedHeight <= 0 ||
      Math.abs(first.height - pinch.capturedHeight) > PINCH_ANCHOR_STABLE_TOLERANCE
    if (!layoutChanged) {
      return PINCH_ATTEMPT_READY
    }
    let rect: PinchRect = first
    while (true) {
      const dy: number = rect.y + pinch.fraction * rect.height - pinch.anchorY
      if (Math.abs(dy) <= PINCH_ANCHOR_APPLY_TOLERANCE || view.scrollBy === undefined) {
        state.rect = rect
        // In a multi-section sliding window a synchronous rect is provisional:
        // the native pass can still change lanes, even at zero vertical residual.
        // Publish old geometry now and re-read all destinations in the verification
        // callback before releasing the poses. Never reapply a consumed scroll.
        return view.slidingWindow?.() ? PINCH_ATTEMPT_VERIFY : PINCH_ATTEMPT_DONE
      }
      if (state.scrolls >= PINCH_ANCHOR_MAX_SCROLLS) {
        state.rect = rect
        return PINCH_ATTEMPT_VERIFY
      }
      const beforeY: number = rect.y
      const beforeHeight: number = rect.height
      this.scrollPinchAnchorBy(ui, view, dy)
      state.applied = state.applied + dy
      state.scrolls = state.scrolls + 1
      const next: PinchRect | undefined = pinch.rectOfId(pinch.anchorId)
      if (next === undefined || next.height <= 0) {
        state.rect = undefined
        return PINCH_ATTEMPT_VERIFY
      }
      rect = next
      const moved: boolean = Math.abs(next.y - beforeY) > 0.001 ||
        Math.abs(next.height - beforeHeight) > 0.001
      if (!moved) {
        // The scroller has not consumed this scroll yet: never loop the same request in this turn
        // and never report the unchanged rect as a corrected landing.
        state.rect = rect
        return PINCH_ATTEMPT_VERIFY
      }
    }
  }

  private reportPinchAnchorCorrection(pinch: GalleryPinchColumnRequest, rect: PinchRect,
    applied: number): void {
    if (pinch.onCorrected !== undefined) {
      try {
        pinch.onCorrected(pinch.anchorId, rect.y, applied)
      } catch (_error) {
      }
    }
  }

  private finishPinchVerified(pinch: GalleryPinchColumnRequest, state: PinchHandoffState,
    rect: PinchRect, onVerified: () => void): void {
    if (state.finished) {
      return
    }
    state.finished = true
    state.rect = rect
    this.reportPinchAnchorCorrection(pinch, rect, state.applied)
    onVerified()
  }

  // FlowItem measures the target. Its translated hit region must instead match
  // the work being drawn, even when an old two-column cover is wider than that target.
  private feedHitBounds(plan: GalleryMotionPlan, before: GalleryLayoutItem[], after: GalleryLayoutItem[]): void {
    const old = new Map<string, GalleryLayoutItem>()
    for (const item of before) old.set(item.id, item)
    for (const item of after) {
      const pose = plan.steps.get(item.id)?.item
      const start = old.get(item.id)
      if (!pose || !start) continue
      pose.width = item.rect.width
      pose.height = item.rect.height
      pose.sx = start.rect.width / item.rect.width
      pose.sy = start.rect.height / item.rect.height
    }
  }

  private publishProvisionalPoses(ui: UIContext, view: GalleryLayoutViewport,
    before: GalleryLayoutItem[], afterPivot: number, retained: Set<string>, titleScale: number,
    height: number, sink: GalleryMotionSink, revision: number): void {
    if (revision !== this.revision) {
      return
    }
    const after: GalleryLayoutItem[] = this.measureAfterItems(ui, view, afterPivot, retained)
    if (view.settleNextFrame?.() && sink.syncCoverHeights !== undefined && after.length > 0) {
      this.commitNow(ui, (): void => {
        sink.syncCoverHeights!(after)
      })
      predictListImageBoxes(after)
    }
    const plan: GalleryMotionPlan = planGalleryMotion(view.containerKey, before, after, titleScale,
      height)
    if (plan.steps.size === 0) {
      return
    }
    if (view.permanentFeed?.()) {
      this.feedHitBounds(plan, before, after)
      this.feedFrame = before
    }
    this.plan = plan
    this.commitNow(ui, (): void => {
      this.applyLayoutSync((): void => { sink.begin(plan) })
    })
  }

  private completePinchWhenLayoutReady(ui: UIContext, view: GalleryLayoutViewport,
    pinch: GalleryPinchColumnRequest, revision: number, attempt: number, onReady: () => void,
    onExhausted: () => void): void {
    if (attempt > PINCH_ANCHOR_MAX_FRAMES) {
      onExhausted()
      return
    }
    ui.postFrameCallback(new MotionSettleFrame((): void => {
      if (revision !== this.revision) {
        return
      }
      if (pinch.anchorId.length > 0 && !this.pinchLayoutChanged(pinch)) {
        this.completePinchWhenLayoutReady(ui, view, pinch, revision, attempt + 1, onReady, onExhausted)
        return
      }
      onReady()
    }))
  }

  private schedulePinchDeferredHandoff(ui: UIContext, view: GalleryLayoutViewport,
    pinch: GalleryPinchColumnRequest, revision: number, state: PinchHandoffState, attempt: number,
    onProvisional: () => void, onVerified: () => void, onExhausted: () => void): void {
    if (state.finished) {
      return
    }
    if (attempt > PINCH_ANCHOR_MAX_FRAMES) {
      onExhausted()
      return
    }
    ui.postFrameCallback(new MotionSettleFrame((): void => {
      if (revision !== this.revision || state.finished) {
        return
      }
      this.stepPinchDeferredHandoff(ui, view, pinch, revision, state, attempt, onProvisional,
        onVerified, onExhausted)
    }))
  }

  private stepPinchDeferredHandoff(ui: UIContext, view: GalleryLayoutViewport,
    pinch: GalleryPinchColumnRequest, revision: number, state: PinchHandoffState, attempt: number,
    onProvisional: () => void, onVerified: () => void, onExhausted: () => void): void {
    const current: PinchRect | undefined = pinch.rectOfId(pinch.anchorId)
    if (current === undefined || current.height <= 0) {
      // Target virtualized in the pending tree: center to bring it into the window on frames.
      this.centerPinchAnchor(ui, pinch)
      if (view.permanentFeed?.()) onProvisional()
      this.schedulePinchDeferredHandoff(ui, view, pinch, revision, state, attempt + 1,
        onProvisional, onVerified, onExhausted)
      return
    }
    const layoutChanged: boolean = pinch.capturedHeight <= 0 ||
      Math.abs(current.height - pinch.capturedHeight) > PINCH_ANCHOR_STABLE_TOLERANCE
    if (!layoutChanged) {
      // Still the old layout; keep the old picture untouched until the new layout is observable.
      this.schedulePinchDeferredHandoff(ui, view, pinch, revision, state, attempt + 1,
        onProvisional, onVerified, onExhausted)
      return
    }
    // New layout is observable in this frame callback (before that frame paints): center in the new
    // layout synchronously, correct from measured boxes, and publish start poses in this same turn.
    if (!view.slidingWindow?.() && !view.permanentFeed?.()) this.centerPinchAnchor(ui, pinch)
    const centeredRect: PinchRect | undefined = pinch.rectOfId(pinch.anchorId)
    if (centeredRect === undefined || centeredRect.height <= 0) {
      this.schedulePinchDeferredHandoff(ui, view, pinch, revision, state, attempt + 1,
        onProvisional, onVerified, onExhausted)
      return
    }
    const outcome: number = this.attemptPinchAnchorCorrectionSync(ui, view, pinch, state)
    if (outcome === PINCH_ATTEMPT_DONE) {
      state.finished = true
      if (state.rect !== undefined) {
        this.reportPinchAnchorCorrection(pinch, state.rect, state.applied)
      }
      onVerified()
      return
    }
    if (outcome === PINCH_ATTEMPT_VERIFY) {
      onProvisional()
      this.schedulePinchVerificationFrame(ui, view, pinch, revision, state, 1, onVerified, onExhausted)
      return
    }
    this.schedulePinchDeferredHandoff(ui, view, pinch, revision, state, attempt + 1,
      onProvisional, onVerified, onExhausted)
  }

  private schedulePinchVerificationFrame(ui: UIContext, view: GalleryLayoutViewport,
    pinch: GalleryPinchColumnRequest, revision: number, state: PinchHandoffState, attempt: number,
    onVerified: () => void, onExhausted: () => void): void {
    if (state.finished) {
      return
    }
    if (attempt > PINCH_ANCHOR_MAX_FRAMES) {
      if (state.rect !== undefined) {
        this.finishPinchVerified(pinch, state, state.rect, onVerified)
      } else {
        onExhausted()
      }
      return
    }
    ui.postFrameCallback(new MotionSettleFrame((): void => {
      if (revision !== this.revision || state.finished) {
        return
      }
      this.stepPinchVerificationFrame(ui, view, pinch, revision, state, attempt, onVerified,
        onExhausted)
    }))
  }

  private stepPinchVerificationFrame(ui: UIContext, view: GalleryLayoutViewport,
    pinch: GalleryPinchColumnRequest, revision: number, state: PinchHandoffState, attempt: number,
    onVerified: () => void, onExhausted: () => void): void {
    const rect: PinchRect | undefined = pinch.rectOfId(pinch.anchorId)
    if (rect === undefined || rect.height <= 0) {
      this.schedulePinchVerificationFrame(ui, view, pinch, revision, state, attempt + 1,
        onVerified, onExhausted)
      return
    }
    state.rect = rect
    const dy: number = rect.y + pinch.fraction * rect.height - pinch.anchorY
    if (Math.abs(dy) <= PINCH_ANCHOR_APPLY_TOLERANCE || view.scrollBy === undefined ||
      state.scrolls >= PINCH_ANCHOR_MAX_SCROLLS) {
      this.finishPinchVerified(pinch, state, rect, onVerified)
      return
    }
    const beforeY: number = rect.y
    const beforeHeight: number = rect.height
    this.scrollPinchAnchorBy(ui, view, dy)
    state.applied = state.applied + dy
    state.scrolls = state.scrolls + 1
    const next: PinchRect | undefined = pinch.rectOfId(pinch.anchorId)
    if (next === undefined || next.height <= 0) {
      this.schedulePinchVerificationFrame(ui, view, pinch, revision, state, attempt + 1,
        onVerified, onExhausted)
      return
    }
    state.rect = next
    const nextDy: number = next.y + pinch.fraction * next.height - pinch.anchorY
    if (Math.abs(nextDy) <= PINCH_ANCHOR_APPLY_TOLERANCE) {
      this.finishPinchVerified(pinch, state, next, onVerified)
      return
    }
    const moved: boolean = Math.abs(next.y - beforeY) > 0.001 ||
      Math.abs(next.height - beforeHeight) > 0.001
    if (moved && state.scrolls >= PINCH_ANCHOR_MAX_SCROLLS) {
      this.finishPinchVerified(pinch, state, next, onVerified)
      return
    }
    // If the scroll was not consumed yet, verify on the next frame; if it was consumed but more
    // scroll budget remains, retry once per frame with the residual against measured boxes.
    this.schedulePinchVerificationFrame(ui, view, pinch, revision, state, attempt + 1,
      onVerified, onExhausted)
  }

  private measureReplaceAnchorCover(ui: UIContext, view: GalleryLayoutViewport,
    anchor: GalleryReplaceAnchor): GalleryBox | undefined {
    const nodeId: string | undefined = view.partNodeId(anchor.id, 'cover')
    if (nodeId !== undefined) {
      const box: GalleryBox | undefined = galleryMeasuredBox(ui, nodeId)
      if (box !== undefined && box.width > 0 && box.height > 0) return box
    }
    if (view.revealMeasure !== undefined) {
      try {
        const revealed: GalleryLayoutItem[] = view.revealMeasure([anchor.id])
        for (let i = 0; i < revealed.length; i++) {
          if (revealed[i].id !== anchor.id) continue
          const cover: GalleryBox | undefined = revealed[i].parts.get('cover')
          if (cover !== undefined && cover.width > 0 && cover.height > 0) return cover
        }
      } catch (_error) {
      }
    }
    return undefined
  }

  private correctReplaceAnchor(ui: UIContext, view: GalleryLayoutViewport,
    anchor: GalleryReplaceAnchor, frame: GalleryBox, cover: GalleryBox): void {
    const centerY: number = frame.y + frame.height / 2
    let dy: number = cover.y + anchor.fraction * cover.height - centerY
    const offsetNow: number | undefined = view.offset !== undefined ? view.offset() : undefined
    if (offsetNow !== undefined && dy < 0 && !view.slidingWindow?.()) {
      const roomUp: number = offsetNow > 0 ? offsetNow : 0
      if (-dy > roomUp) dy = -roomUp
    }
    if (Math.abs(dy) > 0.25 && view.scrollBy !== undefined) {
      this.commitNow(ui, (): void => {
        view.scrollBy!(dy)
      })
    }
  }

  private finishReplaceAnchor(ui: UIContext, view: GalleryLayoutViewport, before: GalleryLayoutItem[],
    pivot: number, retained: Set<string>, titleScale: number, height: number, sink: GalleryMotionSink,
    revision: number, profile: AppMotionProfile, anchor: GalleryReplaceAnchor, frame: GalleryBox,
    cover: GalleryBox): void {
    this.correctReplaceAnchor(ui, view, anchor, frame, cover)
    const finish = (): void => {
      this.completeChange(ui, view, before, pivot, retained, titleScale, height, sink, revision, profile)
    }
    if (!view.slidingWindow?.()) {
      finish()
      return
    }
    // Menu and pinch both have to rebase the old poses when a sliding section
    // realigns. Recheck the actual cover, never replay the original scroll delta.
    this.publishProvisionalPoses(ui, view, before, pivot, retained, titleScale, height, sink, revision)
    ui.postFrameCallback(new MotionSettleFrame((): void => {
      if (revision !== this.revision) return
      if (view.workIdAt(anchor.index) !== anchor.id) {
        this.stopWatchingLayout()
        this.plan = undefined
        sink.finish()
        return
      }
      const current = this.measureReplaceAnchorCover(ui, view, anchor)
      if (current !== undefined) this.correctReplaceAnchor(ui, view, anchor, frame, current)
      finish()
    }))
  }

  private retryReplaceAnchor(ui: UIContext, view: GalleryLayoutViewport, before: GalleryLayoutItem[],
    afterPivot: number, retained: Set<string>, titleScale: number, height: number,
    sink: GalleryMotionSink, revision: number, profile: AppMotionProfile,
    anchor: GalleryReplaceAnchor, frame: GalleryBox, attempt: number): void {
    ui.postFrameCallback(new MotionSettleFrame((): void => {
      if (revision !== this.revision) return
      if (view.centerWork !== undefined) {
        this.commitNow(ui, (): void => {
          view.centerWork!(anchor.index)
        })
      }
      const cover: GalleryBox | undefined = this.measureReplaceAnchorCover(ui, view, anchor)
      if (cover !== undefined) {
        this.finishReplaceAnchor(ui, view, before, afterPivot, retained, titleScale, height, sink,
          revision, profile, anchor, frame, cover)
        return
      }
      if (view.permanentFeed?.()) {
        this.publishProvisionalPoses(ui, view, before, afterPivot, retained, titleScale, height, sink, revision)
      }
      if (attempt + 1 < GALLERY_REPLACE_ANCHOR_MAX_FRAMES) {
        this.retryReplaceAnchor(ui, view, before, afterPivot, retained, titleScale, height, sink,
          revision, profile, anchor, frame, attempt + 1)
        return
      }
      this.completeChange(ui, view, before, afterPivot, retained, titleScale, height, sink,
        revision, profile)
    }))
  }

  // Koma changeColumns anchor correction adapted to NextE's state-driven layout change: the width
  // write is not observable synchronously in getItemRect (WaterFlow/Grid can still report the OLD
  // column-count box in the same callback). A bare rect is therefore not proof the new layout has
  // landed. Poll post-frame callbacks until the measured cover height differs from the captured
  // gesture-start height and the correction dy is stable across consecutive frames; then scroll and
  // verify the actual post-scroll rect before reporting the measured top for reverse reuse. No
  // fixed delay, no threshold change, and no forced reuse of an old work.
  private startPinchAnchorCorrection(ui: UIContext, view: GalleryLayoutViewport,
    pinch: GalleryPinchColumnRequest, revision: number, onReady: () => void,
    onExhausted: () => void): void {
    const state: PinchAnchorCorrectionState = new PinchAnchorCorrectionState()
    this.schedulePinchAnchorStep(ui, view, pinch, revision, state, 1, onReady, onExhausted)
  }

  private schedulePinchAnchorStep(ui: UIContext, view: GalleryLayoutViewport,
    pinch: GalleryPinchColumnRequest, revision: number, state: PinchAnchorCorrectionState,
    attempt: number, onReady: () => void, onExhausted: () => void): void {
    if (attempt > PINCH_ANCHOR_MAX_FRAMES) {
      onExhausted()
      return
    }
    ui.postFrameCallback(new MotionSettleFrame((): void => {
      if (revision !== this.revision) {
        return
      }
      this.stepPinchAnchorCorrection(ui, view, pinch, revision, state, attempt, onReady, onExhausted)
    }))
  }

  private stepPinchAnchorCorrection(ui: UIContext, view: GalleryLayoutViewport,
    pinch: GalleryPinchColumnRequest, revision: number, state: PinchAnchorCorrectionState,
    attempt: number, onReady: () => void, onExhausted: () => void): void {
    if (revision !== this.revision) {
      return
    }
    const rect: PinchRect | undefined = pinch.rectOfId(pinch.anchorId)
    if (rect === undefined || rect.height <= 0) {
      state.centered = false
      state.verifying = false
      this.resetPinchAnchorSample(state)
      this.centerPinchAnchor(ui, pinch)
      this.schedulePinchAnchorStep(ui, view, pinch, revision, state, attempt + 1, onReady, onExhausted)
      return
    }
    if (!state.centered) {
      state.centered = true
      this.resetPinchAnchorSample(state)
      this.centerPinchAnchor(ui, pinch)
      this.schedulePinchAnchorStep(ui, view, pinch, revision, state, attempt + 1, onReady, onExhausted)
      return
    }
    const layoutChanged: boolean = pinch.capturedHeight <= 0 ||
      Math.abs(rect.height - pinch.capturedHeight) > PINCH_ANCHOR_STABLE_TOLERANCE
    if (!layoutChanged) {
      // Still the old column-count geometry; never correct against it.
      this.resetPinchAnchorSample(state)
      this.schedulePinchAnchorStep(ui, view, pinch, revision, state, attempt + 1, onReady, onExhausted)
      return
    }
    const dy: number = rect.y + pinch.fraction * rect.height - pinch.anchorY
    if (!this.observePinchAnchorSample(state, rect.height, dy)) {
      this.schedulePinchAnchorStep(ui, view, pinch, revision, state, attempt + 1, onReady, onExhausted)
      return
    }
    if (!state.verifying) {
      if (Math.abs(dy) <= PINCH_ANCHOR_APPLY_TOLERANCE || view.scrollBy === undefined) {
        this.finishPinchAnchorCorrection(pinch, state, rect, onReady)
        return
      }
      this.scrollPinchAnchorBy(ui, view, dy)
      state.applied = state.applied + dy
      state.scrolls = state.scrolls + 1
      state.verifying = true
      this.resetPinchAnchorSample(state)
      this.schedulePinchAnchorStep(ui, view, pinch, revision, state, attempt + 1, onReady, onExhausted)
      return
    }
    // Verification phase: only the actually measured post-scroll box counts as success.
    if (Math.abs(dy) <= PINCH_ANCHOR_APPLY_TOLERANCE) {
      this.finishPinchAnchorCorrection(pinch, state, rect, onReady)
      return
    }
    if (state.scrolls < PINCH_ANCHOR_MAX_SCROLLS && view.scrollBy !== undefined) {
      this.scrollPinchAnchorBy(ui, view, dy)
      state.applied = state.applied + dy
      state.scrolls = state.scrolls + 1
      this.resetPinchAnchorSample(state)
      this.schedulePinchAnchorStep(ui, view, pinch, revision, state, attempt + 1, onReady, onExhausted)
      return
    }
    // Clamped/ignored scroll: report the measured top so reverse reuse checks real geometry.
    this.finishPinchAnchorCorrection(pinch, state, rect, onReady)
  }

  private observePinchAnchorSample(state: PinchAnchorCorrectionState, height: number,
    dy: number): boolean {
    const sameHeight: boolean = state.lastHeight > 0 &&
      Math.abs(height - state.lastHeight) <= PINCH_ANCHOR_STABLE_TOLERANCE
    const sameDy: boolean = !Number.isNaN(state.lastDy) &&
      Math.abs(dy - state.lastDy) <= PINCH_ANCHOR_STABLE_TOLERANCE
    state.lastHeight = height
    state.lastDy = dy
    return sameHeight && sameDy
  }

  private resetPinchAnchorSample(state: PinchAnchorCorrectionState): void {
    state.lastHeight = 0
    state.lastDy = NaN
  }

  private centerPinchAnchor(ui: UIContext, pinch: GalleryPinchColumnRequest): void {
    this.commitNow(ui, (): void => {
      try {
        pinch.centerId(pinch.anchorId)
      } catch (_error) {
      }
    })
  }

  private scrollPinchAnchorBy(ui: UIContext, view: GalleryLayoutViewport, dy: number): void {
    this.commitNow(ui, (): void => {
      try {
        if (view.scrollBy !== undefined) {
          view.scrollBy(dy)
        }
      } catch (_error) {
      }
    })
  }

  private finishPinchAnchorCorrection(pinch: GalleryPinchColumnRequest,
    state: PinchAnchorCorrectionState, rect: PinchRect, onReady: () => void): void {
    if (pinch.onCorrected !== undefined) {
      try {
        pinch.onCorrected(pinch.anchorId, rect.y, state.applied)
      } catch (_error) {
      }
    }
    onReady()
  }

  private measureAfterItems(ui: UIContext, view: GalleryLayoutViewport, afterPivot: number,
    retained: Set<string>): GalleryLayoutItem[] {
    const after: GalleryLayoutItem[] = galleryVisibleItems(ui, view, afterPivot, retained)
    if (view.revealMeasure !== undefined && retained.size > 0) {
      const have: Set<string> = new Set<string>()
      after.forEach((it: GalleryLayoutItem): void => {
        have.add(it.id)
      })
      const missing: string[] = []
      retained.forEach((id: string): void => {
        if (!have.has(id)) missing.push(id)
      })
      if (missing.length > 0) {
        const extra: GalleryLayoutItem[] = view.revealMeasure(missing)
        if (extra.length > 0) {
          extra.forEach((it: GalleryLayoutItem): void => {
            if (!have.has(it.id)) {
              after.push(it)
              have.add(it.id)
            }
          })
          after.sort((a: GalleryLayoutItem, b: GalleryLayoutItem): number => a.index - b.index)
        }
      }
    }
    if (view.permanentFeed?.() && this.plan !== undefined) {
      // During provisional poses :title measures the outgoing text. The
      // native column still reserves its actual target width and bottom.
      for (const item of after) {
        const cover = item.parts.get('cover')
        const title = item.parts.get('title')
        if (!cover || !title || title.y < cover.y + cover.height) continue
        const reserved = item.rect.height - (title.y - cover.y)
        if (reserved > 0) {
          title.width = item.rect.width
          title.height = reserved
        }
      }
    }
    return after
  }

  private completeChange(ui: UIContext, view: GalleryLayoutViewport, before: GalleryLayoutItem[],
    afterPivot: number, retained: Set<string>, titleScale: number, height: number,
    sink: GalleryMotionSink, revision: number, profile: AppMotionProfile, attempt: number = 0): void {
    if (revision !== this.revision) {
      return
    }
    const after: GalleryLayoutItem[] = this.measureAfterItems(ui, view, afterPivot, retained)
    // getItemRect may be ready before its child. Publish the mounted works
    // immediately and let the first frame with a measured cover own that part.
    if (view.permanentFeed?.() && attempt < GALLERY_REPLACE_ANCHOR_MAX_FRAMES &&
      after.some((item: GalleryLayoutItem): boolean => retained.has(item.id) && !item.parts.has('cover'))) {
      this.publishProvisionalPoses(ui, view, before, afterPivot, retained, titleScale, height, sink, revision)
      ui.postFrameCallback(new MotionSettleFrame((): void => {
        this.completeChange(ui, view, before, afterPivot, retained, titleScale, height, sink, revision, profile,
          attempt + 1)
      }))
      return
    }
    this.stopWatchingLayout()
    if (view.settleNextFrame?.() && sink.syncCoverHeights !== undefined && after.length > 0) {
      // Publish the measured row/cover heights in a zero-duration transaction so the incoming cards
      // lay out with their final adaptive height before the first frame, and predict their stretched
      // image boxes for the start poses.
      this.commitNow(ui, (): void => {
        sink.syncCoverHeights!(after)
      })
      predictListImageBoxes(after)
    }
    const plan: GalleryMotionPlan = planGalleryMotion(view.containerKey, before, after, titleScale, height)
    if (plan.steps.size === 0) {
      this.feedFrame = []
      if (this.plan !== undefined) {
        this.plan = undefined
        sink.finish()
      }
      if (sink.releaseHold !== undefined) sink.releaseHold()
      return
    }
    if (view.permanentFeed?.()) {
      this.feedHitBounds(plan, before, after)
      this.feedFrame = before
    }
    this.plan = plan
    this.commitNow(ui, (): void => {
      this.applyLayoutSync((): void => { sink.begin(plan) })
    })
    if (view.permanentFeed?.()) {
      this.playFeed(ui, plan, before, after, sink, profile, revision, view.waterfallRelayout?.() === true)
      return
    }
    const needsSettle: boolean = view.settleNextFrame !== undefined && view.settleNextFrame()
    if (needsSettle) {
      // The first frame keeps the old geometry with plan0's start poses. One frame later the new
      // List cards have their measured (adaptive) cover height; re-measure and re-arm the start poses
      // against those final boxes before the springs run, so the geometry never jumps mid-motion.
      ui.postFrameCallback(new MotionSettleFrame((): void => {
        if (revision !== this.revision || this.plan !== plan) return
        const settlePivot: number = view.visiblePivot !== undefined ? view.visiblePivot() : afterPivot
        const after2: GalleryLayoutItem[] = galleryVisibleItems(ui, view, settlePivot, retained)
        if (after2.length === 0) {
          this.plan = undefined
          sink.finish()
          if (sink.releaseHold !== undefined) sink.releaseHold()
          return
        }
        const plan2: GalleryMotionPlan = planGalleryMotion(view.containerKey, before, after2, titleScale, height)
        if (sink.syncCoverHeights !== undefined) {
          sink.syncCoverHeights(after2)
        }
        if (plan2.steps.size === 0) {
          this.plan = undefined
          sink.finish()
          if (sink.releaseHold !== undefined) sink.releaseHold()
          return
        }
        this.plan = plan2
        this.commitNow(ui, (): void => {
          this.applyLayoutSync((): void => { sink.begin(plan2) })
        })
        this.play(ui, plan2, sink, profile, revision)
      }))
    } else {
      this.play(ui, plan, sink, profile, revision)
    }
  }

  /**
   * NextE adaptation of changeColumns for the monitor path: the layout mutation was already made
   * by the menu/settings owner, so this measures the new geometry now and starts the same stagger
   * springs. Kept alongside `change` so a future move of the display-mode state into the list body
   * can use the single-transaction form directly.
   */
  playCaptured(ui: UIContext, view: GalleryLayoutViewport, before: GalleryLayoutItem[], pivot: number,
    sink: GalleryMotionSink, titleScale: number = 1): void {
    this.stopWatchingLayout()
    const revision: number = ++this.revision
    this.plan = undefined
    if (view.motion === 'off' || before.length === 0) {
      return
    }
    const height: number = view.windowHeight
    const retained: Set<string> = new Set<string>()
    for (let i = 0; i < before.length; i++) {
      const it: GalleryLayoutItem = before[i]
      if (height <= 0 || (it.rect.y < height && it.rect.y + it.rect.height > 0)) retained.add(it.id)
    }
    const after: GalleryLayoutItem[] = galleryVisibleItems(ui, view, pivot, retained)
    const plan: GalleryMotionPlan = planGalleryMotion(view.containerKey, before, after, titleScale, height)
    if (plan.steps.size === 0) {
      return
    }
    this.plan = plan
    const profile: AppMotionProfile = appMotion()
    this.commitNow(ui, (): void => {
      this.applyLayoutSync((): void => { sink.begin(plan) })
    })
    this.play(ui, plan, sink, profile, revision)
  }

  // The feed changes the measured clip, not the bitmap transform. Keep the last
  // published geometry for immediate reversal; the scroller only knows the target.
  private playFeed(ui: UIContext, plan: GalleryMotionPlan, before: GalleryLayoutItem[],
    after: GalleryLayoutItem[], sink: GalleryMotionSink, profile: AppMotionProfile, revision: number,
    separateLanes: boolean): void {
    const delays = new Map<string, number>()
    const targets = new Map<string, GalleryLayoutItem>()
    for (const item of after) targets.set(item.id, item)
    plan.steps.forEach((step: GalleryMotionStep): void => { delays.set(step.id, MotionPolicy.delayFor(delays.size)) })
    this.feedFrame = before
    let first = -1
    const tick = (timestamp: number): void => {
      if (revision !== this.revision || this.plan !== plan) return
      if (first < 0) first = timestamp
      const elapsed = (timestamp - first) / 1000000
      const fractions = new Map<string, number>()
      let done = true
      delays.forEach((delay: number, id: string): void => {
        const time = Math.max(0, elapsed - delay) / 1000
        const phase = 2 * Math.PI * time / profile.response
        const decay = Math.exp(-profile.damping * phase)
        const frequency = Math.sqrt(Math.max(0, 1 - profile.damping * profile.damping))
        const wave = frequency > 0 ? Math.cos(frequency * phase) +
          profile.damping * Math.sin(frequency * phase) / frequency : 1 + phase
        const fraction = Math.min(1, 1 - decay * wave)
        fractions.set(id, fraction)
        if (fraction < 1 && time * 1000 < profile.duration(900)) done = false
      })
      if (done) {
        this.feedFrame = []
        this.plan = undefined
        sink.finish()
        sink.releaseHold?.()
        return
      }
      this.feedFrame = galleryFeedFrame(before, after, (id: string): number => fractions.get(id) ?? 1, separateLanes, this.feedAnchorId)
      const current = new Map<string, GalleryLayoutItem>()
      for (const item of this.feedFrame) current.set(item.id, item)
      this.applyLayoutSync((): void => {
        plan.steps.forEach((step: GalleryMotionStep): void => {
          const value = current.get(step.id)
          const target = targets.get(step.id)
          const rest = 1 - (fractions.get(step.id) ?? 1)
          const blend = (pose: GalleryPose): GalleryPose =>
            galleryPose(pose.x * rest, pose.y * rest, 1 + (pose.sx - 1) * rest,
              1 + (pose.sy - 1) * rest, 1 + (pose.alpha - 1) * rest)
          const live = value && target ? galleryCardStep(value, target) : undefined
          if (live && value && target) {
            live.item.width = target.rect.width
            live.item.height = target.rect.height
            live.item.sx = value.rect.width / target.rect.width
            live.item.sy = value.rect.height / target.rect.height
          }
          sink.applyItem(step.index, step.id, live?.item ?? blend(step.item))
          step.parts.forEach((pose: GalleryPose, name: string): void => {
            sink.applyPart(step.id, name, pose.alpha === 0 ? blend(pose) : live?.parts.get(name) ?? blend(pose))
          })
        })
      })
      ui.postFrameCallback(new MotionSettleFrame(tick))
    }
    ui.postFrameCallback(new MotionSettleFrame(tick))
  }

  /** Koma play (LibraryGridMotion.ets:570-599): one native transaction per stagger start. */
  private play(ui: UIContext, plan: GalleryMotionPlan, sink: GalleryMotionSink,
    profile: AppMotionProfile, revision: number): void {
    const steps: GalleryMotionStep[] = Array.from(plan.steps.values())
    if (steps.length === 0) return
    const last: number = MotionPolicy.delayFor(1) > 0 ? Math.min(steps.length - 1, 10) : 0
    for (let rank = 0; rank <= last; rank++) {
      const options: AnimateParam = {
        curve: curves.springMotion(profile.response, profile.damping),
        duration: MotionPolicy.duration(),
        delay: MotionPolicy.delayFor(rank),
      }
      if (rank === last) {
        options.onFinish = (): void => {
          if (revision !== this.revision || this.plan !== plan) return
          this.plan = undefined
          sink.finish()
          if (sink.releaseHold !== undefined) sink.releaseHold()
        }
      }
      const start: number = rank
      const end: number = rank === last ? steps.length : rank + 1
      ui.animateTo(options, (): void => {
        for (let i = start; i < end; i++) {
          const step: GalleryMotionStep = steps[i]
          sink.applyItem(step.index, step.id, galleryRestPose())
          step.parts.forEach((_pose: GalleryPose, part: string): void => {
            sink.applyPart(step.id, part, galleryRestPose())
          })
        }
      })
    }
  }
}

// ---------------------------------------------------------------------------------------------
// Foreground host binding: each visible gallery surface owns one controller (Koma pages each own one
// LibraryGridMotion and bind their currentLibraryScroller; LibraryPage.ets:993-995, 2340-2360).
// Retained hidden pages deactivate their host, so they can never answer capture with empty nodes.
// Explicit owner keys route menu/pinch to one pane; an ownerless global settings change only resolves
// a single visible host and falls back to a plain apply when multiple split panes are visible.
// ---------------------------------------------------------------------------------------------

export interface GalleryLayoutOwner {
  /** Stable page identity (e.g. home source key); only the active owner may own the motion. */
  ownerKey: string
  /** The scroller currently bound to the visible container (Koma currentLibraryScroller). */
  scrollerKey: string
}

export const GALLERY_LAYOUT_ROOT_TAB_NONE: number = -1
export const GALLERY_LAYOUT_ROOT_TAB_HOME: number = 0
export const GALLERY_LAYOUT_ROOT_TAB_FAVORITES: number = 1
export const GALLERY_LAYOUT_ROOT_TAB_TOPLIST: number = 2

/**
 * Visibility rule for a root-tab gallery surface: the owning root tab must be selected and, in Stack
 * navigation, no destination may cover the tab content. Split navigation keeps the root pane visible
 * beside the secondary destination. Every host uses this one rule so hidden retained pages never bind.
 */
export function galleryLayoutRootTabVisible(rootTab: number, expectedRootTab: number,
  isSplitMode: boolean, secondaryRouteShowing: boolean): boolean {
  return rootTab === expectedRootTab && (isSplitMode || !secondaryRouteShowing)
}

let activeOwnerKey: string = ''

/** Called by the host when the selected page changes (source tab / bottom tab). */
export function setActiveGalleryLayoutOwner(ownerKey: string): void {
  activeOwnerKey = ownerKey
}

export function activeGalleryLayoutOwner(): string {
  return activeOwnerKey
}

/**
 * True when this list body is the one the menu currently targets. A body whose owner is not the
 * active page (or whose container scroller is not the bound one) must not capture or start motion.
 */
export function galleryLayoutOwnsMotion(ownerKey: string, scrollerKey: string): boolean {
  if (ownerKey.length === 0 || scrollerKey.length === 0) return false
  const host: GalleryLayoutHost | undefined = layoutHosts.get(ownerKey)
  return host !== undefined && host.ownerKey === ownerKey && host.scrollerKey === scrollerKey
}

/** Closure-backed viewport so the Grid / WaterFlow / List scaffolds stay the only layout-specific code. */
export class GalleryViewportAdapter implements GalleryLayoutViewport {
  containerKey: string
  itemCount: number
  windowHeight: number
  motion: GalleryLayoutMotionMode
  private rectAt: (index: number) => GalleryBox | undefined
  private idAt: (index: number) => string | undefined
  private nodeIdFor: (workId: string, part: string) => string | undefined
  private offsetFn?: () => number
  private scrollByFn?: (dy: number) => void
  private visiblePivotFn?: () => number
  private revealMeasureFn?: (missingIds: string[]) => GalleryLayoutItem[]
  private settleNextFrameFn?: () => boolean
  private viewportFrameFn?: () => GalleryBox | undefined
  private centerWorkFn?: (index: number) => void
  private slidingWindowFn?: () => boolean
  private waterfallRelayoutFn?: () => boolean
  private permanentFeedFn?: () => boolean
  private titleOnCoverFn?: () => boolean

  constructor(containerKey: string, itemCount: number, windowHeight: number, motion: GalleryLayoutMotionMode,
    rectAt: (index: number) => GalleryBox | undefined, idAt: (index: number) => string | undefined,
    nodeIdFor: (workId: string, part: string) => string | undefined,
    offset?: () => number, scrollBy?: (dy: number) => void,
    visiblePivot?: () => number, revealMeasure?: (missingIds: string[]) => GalleryLayoutItem[],
    settleNextFrame?: () => boolean, viewportFrame?: () => GalleryBox | undefined,
    centerWork?: (index: number) => void, slidingWindow?: () => boolean, titleOnCover?: () => boolean,
    permanentFeed?: () => boolean, waterfallRelayout?: () => boolean) {
    this.waterfallRelayoutFn = waterfallRelayout
    this.permanentFeedFn = permanentFeed
    this.containerKey = containerKey
    this.itemCount = itemCount
    this.windowHeight = windowHeight
    this.motion = motion
    this.rectAt = rectAt
    this.idAt = idAt
    this.nodeIdFor = nodeIdFor
    this.offsetFn = offset
    this.scrollByFn = scrollBy
    this.visiblePivotFn = visiblePivot
    this.revealMeasureFn = revealMeasure
    this.settleNextFrameFn = settleNextFrame
    this.viewportFrameFn = viewportFrame
    this.centerWorkFn = centerWork
    this.slidingWindowFn = slidingWindow
    this.titleOnCoverFn = titleOnCover
  }

  waterfallRelayout(): boolean {
    return this.waterfallRelayoutFn?.() ?? false
  }

  permanentFeed(): boolean {
    return this.permanentFeedFn?.() ?? false
  }

  slidingWindow(): boolean {
    return this.slidingWindowFn?.() ?? false
  }

  titleOnCover(): boolean {
    return this.titleOnCoverFn?.() ?? false
  }

  itemRect(index: number): GalleryBox | undefined {
    return this.rectAt(index)
  }

  workIdAt(index: number): string | undefined {
    return this.idAt(index)
  }

  partNodeId(workId: string, part: string): string | undefined {
    return this.nodeIdFor(workId, part)
  }

  offset(): number {
    return this.offsetFn !== undefined ? this.offsetFn() : 0
  }

  scrollBy(dy: number): void {
    if (this.scrollByFn !== undefined) this.scrollByFn(dy)
  }

  visiblePivot(): number {
    return this.visiblePivotFn !== undefined ? this.visiblePivotFn() : 0
  }

  revealMeasure(missingIds: string[]): GalleryLayoutItem[] {
    return this.revealMeasureFn !== undefined ? this.revealMeasureFn(missingIds) : []
  }

  settleNextFrame(): boolean {
    return this.settleNextFrameFn !== undefined ? this.settleNextFrameFn() : false
  }

  viewportFrame(): GalleryBox | undefined {
    return this.viewportFrameFn !== undefined ? this.viewportFrameFn() : undefined
  }

  centerWork(index: number): void {
    if (this.centerWorkFn !== undefined) this.centerWorkFn(index)
  }
}

/**
 * One visible gallery list surface bound to the layout menu / pinch flow (Koma pages each own one
 * LibraryGridMotion and `currentLibraryScroller()`). Pages bind only while their surface is visible:
 * root pages check root tab + destination coverage, pushed Search checks its onShown/onHidden state.
 * Retained hidden pages deactivate their host, so they can never answer a capture with empty nodes.
 */
export interface GalleryLayoutHost {
  ownsFeedPlane?(): boolean
  ownerKey: string
  scrollerKey: string
  ui(): UIContext
  viewport(): GalleryLayoutViewport
  controller(): GalleryLayoutMotionController
  sink(): GalleryMotionSink
  pivot(): number
}

const layoutHosts: Map<string, GalleryLayoutHost> = new Map<string, GalleryLayoutHost>()

export function bindGalleryLayoutHost(host: GalleryLayoutHost): void {
  if (host.ownerKey.length === 0) return
  layoutHosts.set(host.ownerKey, host)
  activeOwnerKey = host.ownerKey
}

export function unbindGalleryLayoutHost(ownerKey: string): void {
  layoutHosts.delete(ownerKey)
  if (activeOwnerKey === ownerKey) {
    activeOwnerKey = ''
  }
}

export function activeGalleryLayoutHost(ownerKey: string = ''): GalleryLayoutHost | undefined {
  if (ownerKey.length > 0) {
    const explicit: GalleryLayoutHost | undefined = layoutHosts.get(ownerKey)
    return explicit !== undefined && explicit.ownerKey === ownerKey ? explicit : undefined
  }
  // Ownerless callers are global settings writers (mode / fixed-row height). They may target the one
  // foreground gallery host, but never guess between multiple visible panes (split mode) or touch a
  // retained background page: ambiguity falls back to a plain apply.
  if (layoutHosts.size === 1) {
    return layoutHosts.values().next().value
  }
  return undefined
}

/**
 * Shared entry for every layout change (menu switch, fixed-row height, pinned mode): capture the
 * old geometry, mutate the layout inside the transition, measure the new geometry and play the
 * spring motion. Hosts absent (all gallery surfaces hidden/unmounted, or ambiguous split panes for
 * an ownerless global change) fall back to a plain apply.
 */
export function runGalleryLayoutChange(apply: () => void, ownerKey: string = ''): void {
  const host: GalleryLayoutHost | undefined = activeGalleryLayoutHost(ownerKey)
  // The canvas owns its before image in live cells. Do not also start a
  // native item-rect transition when the menu commits its observed mode.
  if (host === undefined || host.ownsFeedPlane?.()) {
    apply()
    return
  }
  const ui: UIContext = host.ui()
  const view: GalleryLayoutViewport = host.viewport()
  const pivot: number = host.pivot()
  const controller: GalleryLayoutMotionController = host.controller()
  const before: GalleryLayoutItem[] = controller.capture(ui, view, pivot)
  controller.change(ui, view, before, pivot, apply, host.sink(), 1)
}

/**
 * Pinch cross-column entry: uses the SAME active host/controller/sink as the menu layout switch
 * (`runGalleryLayoutChange`) so both paths play the same Koma pose springs. Returns false when the
 * pinch scaffold has no bound layout controller (other pages keep their local fallback anchor).
 */
export function runGalleryPinchColumnChange(apply: () => void, request: GalleryPinchColumnRequest,
  ownerKey: string = ''): boolean {
  if (ownerKey.length === 0) {
    return false
  }
  const host: GalleryLayoutHost | undefined = activeGalleryLayoutHost(ownerKey)
  if (host === undefined || host.ownerKey !== ownerKey) {
    return false
  }
  const ui: UIContext = host.ui()
  const view: GalleryLayoutViewport = host.viewport()
  const controller: GalleryLayoutMotionController = host.controller()
  const pivot: number = request.anchorActive() && request.anchorIndex >= 0 ? request.anchorIndex : host.pivot()
  const before: GalleryLayoutItem[] = controller.capture(ui, view, pivot)
  controller.change(ui, view, before, pivot, apply, host.sink(), 1, request)
  return true
}
