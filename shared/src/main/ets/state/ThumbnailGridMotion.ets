import { systemDateTime } from '@kit.BasicServicesKit'
import { AttributeUpdater, FrameCallback, UIContext, UIUtils } from '@kit.ArkUI'
import { appMotion, MotionPolicy } from './MotionSettings'
import { ThemeConstants } from '../theme/ThemeConstants'

export interface ThumbnailGridRect {
  x: number
  y: number
  width: number
  height: number
}

export interface ThumbnailTilePose {
  moveX: number
  moveY: number
  scale: number
  labelX: number
  labelY: number
  radius: number
}

export const THUMBNAIL_TILE_ASPECT: number = 1.4
export const THUMBNAIL_DEFAULT_LABEL_H: number = 16

/**
 * Split tile pose for a fixed-base thumbnail canvas. The wrapper translates, the 1.4 image
 * frame scales uniformly, the fixed-size page label shifts to the target layout position, and
 * the rounded content radius compensates the scale so its visible radius stays constant.
 * A live cell equal to the target cell therefore matches the settled re-laid-out cell exactly.
 */
export function computeThumbnailTilePose(base: ThumbnailGridRect, live: ThumbnailGridRect): ThumbnailTilePose {
  const baseW: number = Math.max(1e-3, base.width)
  const scale: number = Math.max(0.01, live.width / baseW)
  const deltaW: number = live.width - base.width
  return {
    moveX: live.x - base.x,
    moveY: live.y - base.y,
    scale,
    labelX: deltaW / 2,
    labelY: deltaW * THUMBNAIL_TILE_ASPECT,
    radius: ThemeConstants.THUMB_RADIUS / scale,
  }
}

/**
 * Pure grid-cell geometry matching PreviewThumbTile (width × (width * 1.4 + labelH)).
 * Shared by GalleryPreviewGrid's absolute Stack and GalleryAllThumbnailsPage's
 * synchronous pre-commit inverse transform so T1#1 never flashes the new column layout.
 */
export function computeThumbGridRect(
  index: number,
  gridWidth: number,
  padX: number,
  padY: number,
  gap: number,
  cols: number,
  labelHeight: number = THUMBNAIL_DEFAULT_LABEL_H,
): ThumbnailGridRect {
  const safeCols: number = Math.max(1, cols)
  const contentW: number = Math.max(1, gridWidth - 2 * padX)
  const cellW: number = Math.max(1, (contentW - (safeCols - 1) * gap) / safeCols)
  const cellH: number = cellW * THUMBNAIL_TILE_ASPECT + Math.max(0, labelHeight)
  const row: number = Math.floor(index / safeCols)
  const col: number = index % safeCols
  return {
    x: padX + col * (cellW + gap),
    y: padY + row * (cellH + gap),
    width: cellW,
    height: cellH,
  }
}

export function computeThumbGridTotalHeight(
  count: number,
  gridWidth: number,
  padX: number,
  padY: number,
  gap: number,
  cols: number,
  labelHeight: number = THUMBNAIL_DEFAULT_LABEL_H,
): number {
  if (count <= 0) return 0
  const safeCols: number = Math.max(1, cols)
  const rows: number = Math.ceil(count / safeCols)
  const cell: ThumbnailGridRect = computeThumbGridRect(0, gridWidth, padX, padY, gap, safeCols, labelHeight)
  return padY * 2 + rows * cell.height + Math.max(0, rows - 1) * gap
}

class ThumbnailMotionFrame extends FrameCallback {
  private readonly tick: () => void

  constructor(tick: () => void) {
    super()
    this.tick = tick
  }

  onFrame(_frameTimeInNano: number): void {
    this.tick()
  }
}

/**
 * Render-layer transform driver for thumbnail grid column-change reflow.
 * Mutates only translate/scale on the attached ArkUI attribute object so
 * animations run smoothly with zero @Trace churn per frame.
 */
export class ThumbnailGridItemUpdater extends AttributeUpdater<CommonAttribute> {
  hasTransform: boolean = false
  writeIdentityOnInit: boolean = false
  tx: number = 0
  ty: number = 0
  sx: number = 1
  sy: number = 1
  private attached: boolean = false

  override initializeModifier(instance: CommonAttribute): void {
    this.attached = true
    this.flush(instance)
  }

  override applyNormalAttribute(instance: CommonAttribute): void {
    this.attached = true
    this.flush(instance)
  }

  private flush(instance: CommonAttribute): void {
    if (this.hasTransform) {
      instance.translate({ x: this.tx, y: this.ty })
      instance.scale({ x: this.sx, y: this.sy, centerX: '0%', centerY: '0%' })
    } else if (this.writeIdentityOnInit) {
      instance.translate({ x: 0, y: 0 })
      instance.scale({ x: 1, y: 1, centerX: '0%', centerY: '0%' })
    }
  }

  seedPose(tx: number, ty: number, sx: number, sy: number): void {
    this.hasTransform = true
    this.writeIdentityOnInit = false
    this.tx = tx
    this.ty = ty
    this.sx = sx
    this.sy = sy
  }

  seedIdentity(): void {
    this.hasTransform = false
    this.writeIdentityOnInit = true
    this.tx = 0
    this.ty = 0
    this.sx = 1
    this.sy = 1
  }

  setPose(tx: number, ty: number, sx: number, sy: number): void {
    this.hasTransform = true
    this.writeIdentityOnInit = false
    this.tx = tx
    this.ty = ty
    this.sx = sx
    this.sy = sy
    const attr = this.attribute
    if (attr) {
      attr.translate({ x: tx, y: ty })
      attr.scale({ x: sx, y: sy, centerX: '0%', centerY: '0%' })
    }
  }

  reset(): void {
    const attr = this.attribute
    if (attr && this.attached && this.hasTransform) {
      attr.translate({ x: 0, y: 0 })
      attr.scale({ x: 1, y: 1, centerX: '0%', centerY: '0%' })
    }
    this.hasTransform = false
    this.writeIdentityOnInit = false
    this.tx = 0
    this.ty = 0
    this.sx = 1
    this.sy = 1
  }
}

/**
 * Uniform scale updater for the thumbnail image frame. The fixed 16vp page label below the
 * frame made the legacy whole-tile scale non-uniform (sx != sy), so the image frame scales
 * uniformly about its top-left corner while the label keeps its real font size and shifts
 * independently. At t=1 the image frame visually equals the re-laid-out target frame.
 */
export class ThumbnailGridImageUpdater extends AttributeUpdater<CommonAttribute> {
  hasScale: boolean = false
  writeIdentityOnInit: boolean = false
  s: number = 1
  private attached: boolean = false

  override initializeModifier(instance: CommonAttribute): void {
    this.attached = true
    this.flush(instance)
  }

  override applyNormalAttribute(instance: CommonAttribute): void {
    this.attached = true
    this.flush(instance)
  }

  private flush(instance: CommonAttribute): void {
    if (this.hasScale) {
      instance.scale({ x: this.s, y: this.s, centerX: '0%', centerY: '0%' })
    } else if (this.writeIdentityOnInit) {
      instance.scale({ x: 1, y: 1, centerX: '0%', centerY: '0%' })
    }
  }

  seedIdentity(): void {
    this.hasScale = false
    this.writeIdentityOnInit = true
    this.s = 1
  }

  setScale(scale: number): void {
    const safe = Math.max(0.01, scale)
    this.hasScale = true
    this.writeIdentityOnInit = false
    this.s = safe
    const attr = this.attribute
    if (attr) {
      attr.scale({ x: safe, y: safe, centerX: '0%', centerY: '0%' })
    }
  }

  reset(): void {
    const attr = this.attribute
    if (attr && this.attached && this.hasScale) {
      attr.scale({ x: 1, y: 1, centerX: '0%', centerY: '0%' })
    }
    this.hasScale = false
    this.writeIdentityOnInit = false
    this.s = 1
  }
}

/**
 * Translate-only updater for the fixed-size page label. While the image frame scales
 * uniformly, the label moves to the target layout spot ((lw-w0)/2, (lw-w0)*1.4) without ever
 * being scaled, so its font size and baseline match the settled grid exactly.
 */
export class ThumbnailGridLabelUpdater extends AttributeUpdater<CommonAttribute> {
  hasShift: boolean = false
  writeIdentityOnInit: boolean = false
  tx: number = 0
  ty: number = 0
  private attached: boolean = false

  override initializeModifier(instance: CommonAttribute): void {
    this.attached = true
    this.flush(instance)
  }

  override applyNormalAttribute(instance: CommonAttribute): void {
    this.attached = true
    this.flush(instance)
  }

  private flush(instance: CommonAttribute): void {
    if (this.hasShift) {
      instance.translate({ x: this.tx, y: this.ty })
    } else if (this.writeIdentityOnInit) {
      instance.translate({ x: 0, y: 0 })
    }
  }

  seedIdentity(): void {
    this.hasShift = false
    this.writeIdentityOnInit = true
    this.tx = 0
    this.ty = 0
  }

  setTranslate(tx: number, ty: number): void {
    this.hasShift = true
    this.writeIdentityOnInit = false
    this.tx = tx
    this.ty = ty
    const attr = this.attribute
    if (attr) {
      attr.translate({ x: tx, y: ty })
    }
  }

  reset(): void {
    const attr = this.attribute
    if (attr && this.attached && this.hasShift) {
      attr.translate({ x: 0, y: 0 })
    }
    this.hasShift = false
    this.writeIdentityOnInit = false
    this.tx = 0
    this.ty = 0
  }
}

/**
 * Corner-radius compensator for the rounded thumbnail content node. The image frame is scaled
 * uniformly during flight; dividing the radius by that scale keeps the visible corner radius
 * equal to the settled THUMB_RADIUS instead of snapping from 8*s back to 8 at commit.
 */
export class ThumbnailGridRadiusUpdater extends AttributeUpdater<CommonAttribute> {
  hasRadius: boolean = false
  writeIdentityOnInit: boolean = false
  radius: number = ThemeConstants.THUMB_RADIUS
  private attached: boolean = false

  override initializeModifier(instance: CommonAttribute): void {
    this.attached = true
    this.flush(instance)
  }

  override applyNormalAttribute(instance: CommonAttribute): void {
    this.attached = true
    this.flush(instance)
  }

  private flush(instance: CommonAttribute): void {
    if (this.hasRadius) {
      instance.borderRadius(this.radius)
    } else if (this.writeIdentityOnInit) {
      instance.borderRadius(ThemeConstants.THUMB_RADIUS)
    }
  }

  seedIdentity(): void {
    this.hasRadius = false
    this.writeIdentityOnInit = true
    this.radius = ThemeConstants.THUMB_RADIUS
  }

  setRadius(radius: number): void {
    this.hasRadius = true
    this.writeIdentityOnInit = false
    this.radius = radius
    const attr = this.attribute
    if (attr) {
      attr.borderRadius(radius)
    }
  }

  reset(): void {
    const attr = this.attribute
    if (attr && this.attached && this.hasRadius) {
      attr.borderRadius(ThemeConstants.THUMB_RADIUS)
    }
    this.hasRadius = false
    this.writeIdentityOnInit = false
    this.radius = ThemeConstants.THUMB_RADIUS
  }
}

interface ActiveThumbnailFlight {
  id: string
  base: ThumbnailGridRect
  from: ThumbnailGridRect
  to: ThumbnailGridRect
  delay: number
  live: ThumbnailGridRect
}

/**
 * Lightweight continuous column-change motion controller shared by the detail
 * inline preview grid and the full all-thumbnails grid. Reuses the app's
 * unified MotionPolicy / appMotion() speed, stagger/synchronized, and off modes.
 */
export class ThumbnailGridMotionController {
  private readonly updaters: Map<string, ThumbnailGridItemUpdater> = new Map()
  private readonly imageUpdaters: Map<string, ThumbnailGridImageUpdater> = new Map()
  private readonly labelUpdaters: Map<string, ThumbnailGridLabelUpdater> = new Map()
  private readonly radiusUpdaters: Map<string, ThumbnailGridRadiusUpdater> = new Map()
  private captured: Map<string, ThumbnailGridRect> = new Map()
  private predictedTo: Map<string, ThumbnailGridRect> = new Map()
  private activeFlights: Map<string, ActiveThumbnailFlight> = new Map()
  private revision: number = 0
  private moving: boolean = false
  private armedSync: boolean = false
  private currentEpoch: number = 0

  private updaterKey(id: string, epoch: number): string {
    return `${epoch}:${id}`
  }

  modifierFor(id: string, epoch: number = 0): ThumbnailGridItemUpdater {
    const key = this.updaterKey(id, epoch)
    let updater = this.updaters.get(key)
    if (!updater) {
      updater = new ThumbnailGridItemUpdater()
      if (epoch > 0) {
        updater.seedIdentity()
      }
      this.updaters.set(key, updater)
    }
    return updater
  }

  imageModifierFor(id: string, epoch: number = 0): ThumbnailGridImageUpdater {
    const key = this.updaterKey(id, epoch)
    let updater = this.imageUpdaters.get(key)
    if (!updater) {
      updater = new ThumbnailGridImageUpdater()
      if (epoch > 0) {
        updater.seedIdentity()
      }
      this.imageUpdaters.set(key, updater)
    }
    return updater
  }

  labelModifierFor(id: string, epoch: number = 0): ThumbnailGridLabelUpdater {
    const key = this.updaterKey(id, epoch)
    let updater = this.labelUpdaters.get(key)
    if (!updater) {
      updater = new ThumbnailGridLabelUpdater()
      if (epoch > 0) {
        updater.seedIdentity()
      }
      this.labelUpdaters.set(key, updater)
    }
    return updater
  }

  radiusModifierFor(id: string, epoch: number = 0): ThumbnailGridRadiusUpdater {
    const key = this.updaterKey(id, epoch)
    let updater = this.radiusUpdaters.get(key)
    if (!updater) {
      updater = new ThumbnailGridRadiusUpdater()
      if (epoch > 0) {
        updater.seedIdentity()
      }
      this.radiusUpdaters.set(key, updater)
    }
    return updater
  }

  private pruneOldEpochs(keepEpoch: number): void {
    const prefix = `${keepEpoch}:`
    const stale: string[] = []
    this.updaters.forEach((_u: ThumbnailGridItemUpdater, key: string): void => {
      if (!key.startsWith(prefix)) {
        stale.push(key)
      }
    })
    for (const key of stale) {
      this.updaters.delete(key)
    }
    const staleImages: string[] = []
    this.imageUpdaters.forEach((_u: ThumbnailGridImageUpdater, key: string): void => {
      if (!key.startsWith(prefix)) {
        staleImages.push(key)
      }
    })
    for (const key of staleImages) {
      this.imageUpdaters.delete(key)
    }
    const staleLabels: string[] = []
    this.labelUpdaters.forEach((_u: ThumbnailGridLabelUpdater, key: string): void => {
      if (!key.startsWith(prefix)) {
        staleLabels.push(key)
      }
    })
    for (const key of staleLabels) {
      this.labelUpdaters.delete(key)
    }
    const staleRadii: string[] = []
    this.radiusUpdaters.forEach((_u: ThumbnailGridRadiusUpdater, key: string): void => {
      if (!key.startsWith(prefix)) {
        staleRadii.push(key)
      }
    })
    for (const key of staleRadii) {
      this.radiusUpdaters.delete(key)
    }
  }

  /**
   * Prepare fresh updaters in JS memory for the NEXT motionEpoch BEFORE mutating
   * columnsTemplate / explicitWidth / motionEpoch in the same synchronous JS turn.
   * Never mutates already-attached live AttributeUpdater instances, eliminating
   * the 1-frame early reverse-scale overshoot on ArkUI Grid/LazyForEach.
   */
  armForNextBuild(
    nextEpoch: number,
    oldRects: Map<string, ThumbnailGridRect>,
    targetRects: Map<string, ThumbnailGridRect>,
  ): void {
    this.captured = oldRects
    this.predictedTo = targetRects
    this.armedSync = false
    this.currentEpoch = nextEpoch
    if (!MotionPolicy.animated() || oldRects.size === 0 || targetRects.size === 0) {
      return
    }
    targetRects.forEach((to: ThumbnailGridRect, id: string): void => {
      const from = oldRects.get(id)
      const updater = new ThumbnailGridItemUpdater()
      if (!from || to.width <= 0 || to.height <= 0) {
        updater.seedIdentity()
        this.updaters.set(this.updaterKey(id, nextEpoch), updater)
        return
      }
      const dx = from.x - to.x
      const dy = from.y - to.y
      const dw = Math.abs(from.width - to.width)
      const dh = Math.abs(from.height - to.height)
      if (Math.abs(dx) < 0.5 && Math.abs(dy) < 0.5 && dw < 0.5 && dh < 0.5) {
        updater.seedIdentity()
      } else {
        updater.seedPose(dx, dy, from.width / to.width, from.height / to.height)
      }
      this.updaters.set(this.updaterKey(id, nextEpoch), updater)
    })
    this.armedSync = true
  }

  /**
   * Fixed-base forward animation for GalleryPreviewGrid's absolute Stack canvas:
   * declarative layoutCols stays pinned at oldCols during flight, so tiles start
   * at (0, 0, 1, 1) (zero T1#1 jump) and animate smoothly to targetRects relative
   * to baseRects. On settle, onSettled() atomically commits layoutCols = targetCols
   * and bumps motionEpoch to swap in fresh identity updaters without imperative reset().
   */
  playFromRestToTarget(
    ui: UIContext,
    ids: string[],
    baseRects: Map<string, ThumbnailGridRect>,
    targetRects: Map<string, ThumbnailGridRect>,
    epoch: number,
    onSettled?: () => void,
  ): void {
    this.currentEpoch = epoch
    if (!MotionPolicy.animated()) {
      this.moving = false
      this.activeFlights.clear()
      if (onSettled) onSettled()
      return
    }
    const interrupted = this.moving
    this.revision += 1
    const rev = this.revision
    const flights: ActiveThumbnailFlight[] = []
    const nextMap: Map<string, ActiveThumbnailFlight> = new Map()
    let rank = 0
    for (const id of ids) {
      const base = baseRects.get(id)
      const to = targetRects.get(id)
      if (!base || !to || base.width <= 0 || base.height <= 0) continue
      const liveFlight = this.activeFlights.get(id)
      const from: ThumbnailGridRect = interrupted && liveFlight
        ? { x: liveFlight.live.x, y: liveFlight.live.y, width: liveFlight.live.width, height: liveFlight.live.height }
        : { x: base.x, y: base.y, width: base.width, height: base.height }
      const dx = from.x - to.x
      const dy = from.y - to.y
      const dw = Math.abs(from.width - to.width)
      const dh = Math.abs(from.height - to.height)
      if (Math.abs(dx) < 0.5 && Math.abs(dy) < 0.5 && dw < 0.5 && dh < 0.5) {
        this.applyTilePose(id, epoch, base, to)
        continue
      }
      const delay = interrupted ? 0 : MotionPolicy.delayFor(rank++)
      const flight: ActiveThumbnailFlight = {
        id,
        base,
        from,
        to,
        delay,
        live: { x: from.x, y: from.y, width: from.width, height: from.height },
      }
      this.applyTilePose(id, epoch, base, from)
      flights.push(flight)
      nextMap.set(id, flight)
    }
    if (flights.length === 0) {
      this.moving = false
      this.activeFlights.clear()
      if (onSettled) onSettled()
      return
    }
    this.activeFlights = nextMap
    this.moving = true
    this.startLoop(ui, rev, epoch, flights, false, onSettled, true)
  }

  /**
   * Split tile pose for the fixed-base preview/all-thumbnails canvas:
   * - wrapper moves by translate only (never non-uniformly scaled);
   * - the 1.4 image frame scales uniformly with the current cell width;
   * - the fixed 16vp label shifts to the target layout spot without scaling;
   * - the rounded content's radius is divided by the scale so its visible radius stays constant.
   * At t=1 the visual geometry equals the settled re-laid-out target cell exactly.
   */
  private applyTilePose(id: string, epoch: number, base: ThumbnailGridRect, live: ThumbnailGridRect): void {
    const pose: ThumbnailTilePose = computeThumbnailTilePose(base, live)
    this.modifierFor(id, epoch).setPose(pose.moveX, pose.moveY, 1, 1)
    this.imageModifierFor(id, epoch).setScale(pose.scale)
    this.labelModifierFor(id, epoch).setTranslate(pose.labelX, pose.labelY)
    this.radiusModifierFor(id, epoch).setRadius(pose.radius)
  }

  /**
   * Synchronously arm inverse transforms BEFORE mutating column state.
   * Kept for backwards compatibility; prefer armForNextBuild + motionEpoch on Grid.
   */
  predictAndArm(
    oldRects: Map<string, ThumbnailGridRect>,
    targetRects: Map<string, ThumbnailGridRect>,
  ): void {
    this.captured = oldRects
    this.predictedTo = targetRects
    this.armedSync = false
    if (!MotionPolicy.animated() || oldRects.size === 0 || targetRects.size === 0) {
      return
    }
    targetRects.forEach((to: ThumbnailGridRect, id: string): void => {
      const from = oldRects.get(id)
      if (!from || to.width <= 0 || to.height <= 0) return
      const dx = from.x - to.x
      const dy = from.y - to.y
      const dw = Math.abs(from.width - to.width)
      const dh = Math.abs(from.height - to.height)
      if (Math.abs(dx) < 0.5 && Math.abs(dy) < 0.5 && dw < 0.5 && dh < 0.5) return
      this.modifierFor(id, this.currentEpoch).setPose(dx, dy, from.width / to.width, from.height / to.height)
    })
    this.armedSync = true
  }

  /**
   * Self-owned absolute Stack animation (inverse-transform variant).
   */
  playImmediate(
    ui: UIContext,
    ids: string[],
    oldRects: Map<string, ThumbnailGridRect>,
    targetRects: Map<string, ThumbnailGridRect>,
    onSettled?: () => void,
  ): void {
    if (!MotionPolicy.animated()) {
      this.reset()
      if (onSettled) onSettled()
      return
    }
    const interrupted = this.moving
    this.revision += 1
    const rev = this.revision
    const epoch = this.currentEpoch
    const flights: ActiveThumbnailFlight[] = []
    const nextMap: Map<string, ActiveThumbnailFlight> = new Map()
    let rank = 0
    for (const id of ids) {
      const liveFlight = this.activeFlights.get(id)
      const from: ThumbnailGridRect | undefined = interrupted && liveFlight
        ? { x: liveFlight.live.x, y: liveFlight.live.y, width: liveFlight.live.width, height: liveFlight.live.height }
        : oldRects.get(id)
      const to = targetRects.get(id)
      if (!from || !to || to.width <= 0 || to.height <= 0) continue
      const dx = from.x - to.x
      const dy = from.y - to.y
      const dw = Math.abs(from.width - to.width)
      const dh = Math.abs(from.height - to.height)
      if (Math.abs(dx) < 0.5 && Math.abs(dy) < 0.5 && dw < 0.5 && dh < 0.5) {
        this.modifierFor(id, epoch).reset()
        continue
      }
      const delay = interrupted ? 0 : MotionPolicy.delayFor(rank++)
      const flight: ActiveThumbnailFlight = {
        id,
        base: to,
        from,
        to,
        delay,
        live: { x: from.x, y: from.y, width: from.width, height: from.height },
      }
      this.modifierFor(id, epoch).setPose(dx, dy, from.width / to.width, from.height / to.height)
      flights.push(flight)
      nextMap.set(id, flight)
    }
    if (flights.length === 0) {
      this.moving = false
      this.activeFlights.clear()
      if (onSettled) onSettled()
      return
    }
    this.activeFlights = nextMap
    this.moving = true
    this.startLoop(ui, rev, epoch, flights, true, onSettled)
  }

  capture(ui: UIContext, ids: string[]): void {
    const out: Map<string, ThumbnailGridRect> = new Map()
    for (const id of ids) {
      const flight = this.activeFlights.get(id)
      if (flight && this.moving) {
        out.set(id, { x: flight.live.x, y: flight.live.y, width: flight.live.width, height: flight.live.height })
        continue
      }
      const rect = this.measure(ui, id)
      if (rect) {
        out.set(id, rect)
      }
    }
    this.captured = out
    this.predictedTo.clear()
    this.armedSync = false
  }

  play(ui: UIContext, ids: string[]): void {
    if (!MotionPolicy.animated() || this.captured.size === 0) {
      this.captured.clear()
      this.predictedTo.clear()
      this.armedSync = false
      this.reset()
      return
    }
    const interrupted = this.moving
    const before = this.captured
    const predicted = this.predictedTo
    const hadSyncArm = this.armedSync
    const epoch = this.currentEpoch
    this.captured = new Map()
    this.predictedTo = new Map()
    this.armedSync = false
    this.revision += 1
    const rev = this.revision
    // Reconcile the predicted pose against actual post-layout Grid coordinates.
    // Because armForNextBuild() attached fresh inverse-pose updaters on the same V2
    // frame as columnsTemplate/explicitWidth, T1#1 renders seamlessly with zero
    // overshoot and zero flash while this callback only corrects scroll-clamp deltas.
    ui.postFrameCallback(new ThumbnailMotionFrame((): void => {
      if (rev !== this.revision) return
      const flights: ActiveThumbnailFlight[] = []
      const nextMap: Map<string, ActiveThumbnailFlight> = new Map()
      let rank = 0
      for (const id of ids) {
        const from = before.get(id)
        const measuredTo = this.measure(ui, id)
        const to = measuredTo ?? predicted.get(id)
        if (!from || !to || to.width <= 0 || to.height <= 0) {
          if (hadSyncArm) this.modifierFor(id, epoch).reset()
          continue
        }
        const dx = from.x - to.x
        const dy = from.y - to.y
        const dw = Math.abs(from.width - to.width)
        const dh = Math.abs(from.height - to.height)
        if (Math.abs(dx) < 0.5 && Math.abs(dy) < 0.5 && dw < 0.5 && dh < 0.5) {
          this.modifierFor(id, epoch).reset()
          continue
        }
        const delay = interrupted ? 0 : MotionPolicy.delayFor(rank++)
        const flight: ActiveThumbnailFlight = {
          id,
          base: to,
          from,
          to,
          delay,
          live: { x: from.x, y: from.y, width: from.width, height: from.height },
        }
        this.modifierFor(id, epoch).setPose(dx, dy, from.width / to.width, from.height / to.height)
        flights.push(flight)
        nextMap.set(id, flight)
      }
      if (flights.length === 0) {
        this.moving = false
        this.activeFlights.clear()
        this.pruneOldEpochs(epoch)
        return
      }
      this.activeFlights = nextMap
      this.moving = true
      this.startLoop(ui, rev, epoch, flights, true)
    }))
  }

  private startLoop(
    ui: UIContext,
    rev: number,
    epoch: number,
    flights: ActiveThumbnailFlight[],
    resetOnSettle: boolean,
    onSettled?: () => void,
    splitTilePose: boolean = false,
  ): void {
    const profile = appMotion()
    let first = -1
    const tick = (): void => {
      if (rev !== this.revision) return
      const now = systemDateTime.getUptime(systemDateTime.TimeType.ACTIVE, true)
      if (first < 0) first = now
      const elapsed = (now - first) / 1000000
      let done = true
      for (const flight of flights) {
        const age = Math.max(0, elapsed - flight.delay)
        const phase = 2 * Math.PI * age / (1000 * profile.response)
        const f = Math.sqrt(Math.max(0, 1 - profile.damping * profile.damping))
        const wave = f > 0 ? Math.cos(f * phase) + profile.damping * Math.sin(f * phase) / f : 1 + phase
        const t = age >= profile.duration(900) ? 1 : Math.min(1, 1 - Math.exp(-profile.damping * phase) * wave)
        if (t < 1) done = false
        const lx = flight.from.x + (flight.to.x - flight.from.x) * t
        const ly = flight.from.y + (flight.to.y - flight.from.y) * t
        const lw = flight.from.width + (flight.to.width - flight.from.width) * t
        const lh = flight.from.height + (flight.to.height - flight.from.height) * t
        flight.live = { x: lx, y: ly, width: lw, height: lh }
        if (splitTilePose) {
          this.applyTilePose(flight.id, epoch, flight.base, flight.live)
        } else {
          this.modifierFor(flight.id, epoch).setPose(
            lx - flight.base.x,
            ly - flight.base.y,
            lw / flight.base.width,
            lh / flight.base.height,
          )
        }
      }
      if (!done) {
        ui.postFrameCallback(new ThumbnailMotionFrame(tick))
        return
      }
      this.moving = false
      this.activeFlights.clear()
      if (resetOnSettle) {
        for (const flight of flights) {
          this.modifierFor(flight.id, epoch).reset()
        }
        this.pruneOldEpochs(epoch)
      }
      if (onSettled) onSettled()
    }
    ui.postFrameCallback(new ThumbnailMotionFrame(tick))
  }

  /**
   * Rotation owns the system transaction, as on GalleryFeedCanvas. Publish the actual
   * thumbnail boxes in it, independently of the preference for app-owned pinch springs.
   * If a spring was running, retire its clock without resetting the painted source pose.
   */
  publishWindowLayout(epoch: number, publish: (nextEpoch: number) => void): void {
    this.revision += 1
    this.moving = false
    this.activeFlights.clear()
    const nextEpoch = epoch + 1
    UIUtils.applySync((): void => publish(nextEpoch))
    this.releaseOldEpochs(nextEpoch)
  }

  releaseOldEpochs(keepEpoch: number): void {
    this.currentEpoch = keepEpoch
    this.pruneOldEpochs(keepEpoch)
  }

  reset(): void {
    this.revision += 1
    this.moving = false
    this.armedSync = false
    this.captured.clear()
    this.predictedTo.clear()
    this.activeFlights.clear()
    this.updaters.forEach((updater: ThumbnailGridItemUpdater): void => {
      updater.reset()
    })
    this.imageUpdaters.forEach((updater: ThumbnailGridImageUpdater): void => {
      updater.reset()
    })
    this.labelUpdaters.forEach((updater: ThumbnailGridLabelUpdater): void => {
      updater.reset()
    })
    this.radiusUpdaters.forEach((updater: ThumbnailGridRadiusUpdater): void => {
      updater.reset()
    })
  }

  private measure(ui: UIContext, id: string): ThumbnailGridRect | undefined {
    try {
      const rect = ui.getComponentUtils().getRectangleById(id)
      const width = ui.px2vp(rect.size.width)
      const height = ui.px2vp(rect.size.height)
      if (width <= 0 || height <= 0) return undefined
      return {
        x: ui.px2vp(rect.windowOffset.x),
        y: ui.px2vp(rect.windowOffset.y),
        width,
        height,
      }
    } catch (_error) {
      return undefined
    }
  }
}
