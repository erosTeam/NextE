import { systemDateTime } from '@kit.BasicServicesKit'
import { AttributeUpdater, FrameCallback, UIContext } from '@kit.ArkUI'
import { appMotion, MotionPolicy } from './MotionSettings'

export interface ThumbnailGridRect {
  x: number
  y: number
  width: number
  height: number
}

export const THUMBNAIL_TILE_ASPECT: number = 1.4
export const THUMBNAIL_DEFAULT_LABEL_H: number = 16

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
    }
  }

  setPose(tx: number, ty: number, sx: number, sy: number): void {
    this.hasTransform = true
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
    this.tx = 0
    this.ty = 0
    this.sx = 1
    this.sy = 1
  }
}

interface ActiveThumbnailFlight {
  id: string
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
  private captured: Map<string, ThumbnailGridRect> = new Map()
  private predictedTo: Map<string, ThumbnailGridRect> = new Map()
  private activeFlights: Map<string, ActiveThumbnailFlight> = new Map()
  private revision: number = 0
  private moving: boolean = false
  private armedSync: boolean = false

  modifierFor(id: string): ThumbnailGridItemUpdater {
    let updater = this.updaters.get(id)
    if (!updater) {
      updater = new ThumbnailGridItemUpdater()
      this.updaters.set(id, updater)
    }
    return updater
  }

  /**
   * Synchronously arm inverse transforms BEFORE mutating column state so ArkUI's
   * very first frame after column change (T1#1) renders every tile at its exact
   * old screen rectangle with zero black gap or 1-frame layout flash.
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
      this.modifierFor(id).setPose(dx, dy, from.width / to.width, from.height / to.height)
    })
    this.armedSync = true
  }

  /**
   * Self-owned absolute Stack animation (GalleryPreviewGrid): both oldRects and
   * targetRects are mathematically exact, so there is zero wait for postFrameCallback
   * layout measurement and zero possibility of a 1-frame layout flash.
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
        this.modifierFor(id).reset()
        continue
      }
      const delay = interrupted ? 0 : MotionPolicy.delayFor(rank++)
      const flight: ActiveThumbnailFlight = {
        id,
        from,
        to,
        delay,
        live: { x: from.x, y: from.y, width: from.width, height: from.height },
      }
      this.modifierFor(id).setPose(dx, dy, from.width / to.width, from.height / to.height)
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
    this.startLoop(ui, rev, flights, onSettled)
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
    this.captured = new Map()
    this.predictedTo = new Map()
    this.armedSync = false
    this.revision += 1
    const rev = this.revision
    // Reconcile the predicted pose against actual post-layout Grid coordinates.
    // Because predictAndArm() already set the inverse transform before setWidthFor(),
    // T1#1 renders seamlessly with zero flash while this callback only corrects any
    // scroll-clamping delta.
    ui.postFrameCallback(new ThumbnailMotionFrame((): void => {
      if (rev !== this.revision) return
      const flights: ActiveThumbnailFlight[] = []
      const nextMap: Map<string, ActiveThumbnailFlight> = new Map()
      let rank = 0
      for (const id of ids) {
        const from = before.get(id)
        // Prefer real post-layout rect when available; fall back to predicted rect.
        const measuredTo = this.measure(ui, id)
        // Note: getRectangleById returns pre-transform layout box in window coords.
        const to = measuredTo ?? predicted.get(id)
        if (!from || !to || to.width <= 0 || to.height <= 0) {
          if (hadSyncArm) this.modifierFor(id).reset()
          continue
        }
        const dx = from.x - to.x
        const dy = from.y - to.y
        const dw = Math.abs(from.width - to.width)
        const dh = Math.abs(from.height - to.height)
        if (Math.abs(dx) < 0.5 && Math.abs(dy) < 0.5 && dw < 0.5 && dh < 0.5) {
          this.modifierFor(id).reset()
          continue
        }
        const delay = interrupted ? 0 : MotionPolicy.delayFor(rank++)
        const flight: ActiveThumbnailFlight = {
          id,
          from,
          to,
          delay,
          live: { x: from.x, y: from.y, width: from.width, height: from.height },
        }
        this.modifierFor(id).setPose(dx, dy, from.width / to.width, from.height / to.height)
        flights.push(flight)
        nextMap.set(id, flight)
      }
      if (flights.length === 0) {
        this.moving = false
        this.activeFlights.clear()
        return
      }
      this.activeFlights = nextMap
      this.moving = true
      this.startLoop(ui, rev, flights)
    }))
  }

  private startLoop(
    ui: UIContext,
    rev: number,
    flights: ActiveThumbnailFlight[],
    onSettled?: () => void,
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
        this.modifierFor(flight.id).setPose(
          lx - flight.to.x,
          ly - flight.to.y,
          lw / flight.to.width,
          lh / flight.to.height,
        )
      }
      if (!done) {
        ui.postFrameCallback(new ThumbnailMotionFrame(tick))
        return
      }
      this.moving = false
      this.activeFlights.clear()
      for (const flight of flights) {
        this.modifierFor(flight.id).reset()
      }
      if (onSettled) onSettled()
    }
    ui.postFrameCallback(new ThumbnailMotionFrame(tick))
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
