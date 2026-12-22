import { systemDateTime } from '@kit.BasicServicesKit'
import { AttributeUpdater, FrameCallback, UIContext } from '@kit.ArkUI'
import { appMotion, MotionPolicy } from './MotionSettings'

export interface ThumbnailGridRect {
  x: number
  y: number
  width: number
  height: number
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
  private activeFlights: Map<string, ActiveThumbnailFlight> = new Map()
  private revision: number = 0
  private moving: boolean = false

  modifierFor(id: string): ThumbnailGridItemUpdater {
    let updater = this.updaters.get(id)
    if (!updater) {
      updater = new ThumbnailGridItemUpdater()
      this.updaters.set(id, updater)
    }
    return updater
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
  }

  play(ui: UIContext, ids: string[]): void {
    if (!MotionPolicy.animated() || this.captured.size === 0) {
      this.captured.clear()
      this.reset()
      return
    }
    const interrupted = this.moving
    const before = this.captured
    this.captured = new Map()
    this.revision += 1
    const rev = this.revision
    // Wait one frame for ArkUI Grid to commit the new columnsTemplate geometry.
    ui.postFrameCallback(new ThumbnailMotionFrame((): void => {
      if (rev !== this.revision) return
      const flights: ActiveThumbnailFlight[] = []
      const nextMap: Map<string, ActiveThumbnailFlight> = new Map()
      let rank = 0
      for (const id of ids) {
        const from = before.get(id)
        const to = this.measure(ui, id)
        if (!from || !to || to.width <= 0 || to.height <= 0) {
          continue
        }
        const dx = from.x - to.x
        const dy = from.y - to.y
        const dw = Math.abs(from.width - to.width)
        const dh = Math.abs(from.height - to.height)
        if (Math.abs(dx) < 0.5 && Math.abs(dy) < 0.5 && dw < 0.5 && dh < 0.5) {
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
      }
      ui.postFrameCallback(new ThumbnailMotionFrame(tick))
    }))
  }

  reset(): void {
    this.revision += 1
    this.moving = false
    this.captured.clear()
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
