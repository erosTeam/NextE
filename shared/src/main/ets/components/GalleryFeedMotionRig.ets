import { AttributeUpdater, ColorMetrics, RectShape } from '@kit.ArkUI'
import { ThemeConstants as T } from '../theme/ThemeConstants'
import { isFeedOverlay, isFeedRow, ListMode } from '../state/ListModeState'
import {
  CaptionField,
  CaptionRun,
  FeedBox,
  FeedInk,
  feedBoxIsContain,
  feedInk,
  feedModeUsesLetterbox,
  modeCaptionCorners,
  modeCoverCorners,
  modeThumbRadius,
} from '../state/GalleryFeedPlane'
import { CATEGORY_BADGE_TEXT_ANGLE } from './GalleryCategoryCornerBadge'

export interface RgbaColor {
  r: number
  g: number
  b: number
  a: number
}

export function parseRgbaColor(color: ResourceColor): RgbaColor | undefined {
  if (color === Color.Transparent) {
    return { r: 0, g: 0, b: 0, a: 0 }
  }
  try {
    const resolved = ColorMetrics.resourceColor(color)
    return { r: resolved.red, g: resolved.green, b: resolved.blue, a: resolved.alpha / 255 }
  } catch (_) {
    return undefined
  }
}

function clampByte(value: number): number {
  if (value <= 0) return 0
  if (value >= 255) return 255
  return Math.round(value)
}

function clampUnit(value: number): number {
  if (value <= 0) return 0
  if (value >= 1) return 1
  return value
}

function toHexByte(value: number): string {
  const s = clampByte(value).toString(16)
  return s.length === 1 ? '0' + s : s
}

export function mixRgbaHex(from: RgbaColor | undefined, to: RgbaColor | undefined, amount: number): string | undefined {
  if (!from && !to) return undefined
  const t = clampUnit(amount)
  if (t <= 0) {
    if (!from) return undefined
    return '#' + toHexByte(from.a * 255) + toHexByte(from.r) + toHexByte(from.g) + toHexByte(from.b)
  }
  if (t >= 1) {
    if (!to) return undefined
    return '#' + toHexByte(to.a * 255) + toHexByte(to.r) + toHexByte(to.g) + toHexByte(to.b)
  }
  const a = from ?? { r: to!.r, g: to!.g, b: to!.b, a: 0 }
  const b = to ?? { r: from!.r, g: from!.g, b: from!.b, a: 0 }
  if (a.a <= 0 && b.a > 0) {
    return '#' + toHexByte(t * b.a * 255) + toHexByte(b.r) + toHexByte(b.g) + toHexByte(b.b)
  }
  if (b.a <= 0 && a.a > 0) {
    return '#' + toHexByte((1 - t) * a.a * 255) + toHexByte(a.r) + toHexByte(a.g) + toHexByte(a.b)
  }
  const r = a.r + (b.r - a.r) * t
  const g = a.g + (b.g - a.g) * t
  const bl = a.b + (b.b - a.b) * t
  const al = a.a + (b.a - a.a) * t
  return '#' + toHexByte(al * 255) + toHexByte(r) + toHexByte(g) + toHexByte(bl)
}

export function rgbaWithAlpha(color: RgbaColor | undefined, alpha: number): string | undefined {
  if (!color) return undefined
  const a = clampUnit(alpha * color.a)
  return '#' + toHexByte(a * 255) + toHexByte(color.r) + toHexByte(color.g) + toHexByte(color.b)
}

export function blackAlphaHex(alpha: number): string {
  return '#' + toHexByte(clampUnit(alpha) * 255) + '000000'
}

export interface ClipRectSpec {
  width: number
  height: number
  topLeft: number
  topRight: number
  bottomLeft: number
  bottomRight: number
}

function buildRectShape(spec: ClipRectSpec): RectShape {
  const w = Math.max(0.1, spec.width)
  const h = Math.max(0.1, spec.height)
  const cap = Math.min(w, h) / 2
  const tl = Math.max(0, Math.min(cap, spec.topLeft))
  const tr = Math.max(0, Math.min(cap, spec.topRight))
  const bl = Math.max(0, Math.min(cap, spec.bottomLeft))
  const br = Math.max(0, Math.min(cap, spec.bottomRight))
  const shape = new RectShape({ width: w, height: h })
  if (tl > 0 || tr > 0 || bl > 0 || br > 0) {
    // Device 201 ArkUI runtime interprets RectShape.radius clockwise as [tl, tr, br, bl]
    // (opposite to the SDK .d.ts comment).
    shape.radius([tl, tr, br, bl])
  }
  return shape
}

function nativeRadius(spec: ClipRectSpec): BorderRadiuses {
  return {
    topLeft: spec.topLeft,
    topRight: spec.topRight,
    bottomLeft: spec.bottomLeft,
    bottomRight: spec.bottomRight,
  }
}

export function computeCoverCorners(ink: FeedInk, _grid: boolean, mode: string = ''): ClipRectSpec {
  const c = ink.coverCorners ?? modeCoverCorners(mode)
  return {
    width: 0,
    height: 0,
    topLeft: c[0],
    topRight: c[1],
    bottomLeft: c[2],
    bottomRight: c[3],
  }
}

export function computeCaptionCorners(ink: FeedInk, mode: string = ''): ClipRectSpec {
  const c = ink.captionCorners ?? modeCaptionCorners(mode)
  return {
    width: 0,
    height: 0,
    topLeft: c[0],
    topRight: c[1],
    bottomLeft: c[2],
    bottomRight: c[3],
  }
}

/**
 * Direct ArkUI attribute bridge. Never mutates @Trace state during flight.
 * Only live native boundaries and flowing captions need layout updates.
 */
export class FeedCommonUpdater extends AttributeUpdater<CommonAttribute> {
  baseX: number = 0
  baseY: number = 0
  originX: number = 0
  originY: number = 0
  hasTx: boolean = false
  tx: number = 0
  ty: number = 0
  hasScale: boolean = false
  sx: number = 1
  sy: number = 1
  centerX: string = '0%'
  centerY: string = '0%'
  hasRotate: boolean = false
  angle: number = 0
  hasOpacity: boolean = false
  alpha: number = 1
  hasBg: boolean = false
  bg?: ResourceColor = undefined
  hasClip: boolean = false
  clipSpec?: ClipRectSpec = undefined
  clearClip: boolean = false
  // Cover/thumb boundary nodes use their own current node size + native
  // clip(true)/borderRadius. Mocks without borderRadius keep the legacy
  // clipShape path so geometry assertions remain comparable.
  nativeBoundary: boolean = false
  hasSize: boolean = false
  w: number = 0
  h: number = 0
  hasZ: boolean = false
  zIdx: number = 0
  private attached: boolean = false
  private pushed: boolean = false
  private defer: boolean = false

  override initializeModifier(instance: CommonAttribute): void {
    this.attached = true
    this.flush(instance)
  }

  override applyNormalAttribute(instance: CommonAttribute): void {
    this.attached = true
    this.flush(instance)
  }

  private flush(instance: CommonAttribute): void {
    const native = this.nativeBoundary && typeof instance.borderRadius === 'function'
    if (this.hasSize && !native) {
      instance.width(this.w)
      if (this.h > 0) instance.height(this.h)
    }
    if (this.hasTx) instance.translate({ x: this.tx - this.baseX - this.originX, y: this.ty - this.baseY - this.originY })
    if (this.hasScale) instance.scale({ x: this.sx, y: this.sy, centerX: this.centerX, centerY: this.centerY })
    if (this.hasRotate) instance.rotate({ angle: this.angle })
    if (this.hasOpacity) instance.opacity(this.alpha)
    if (this.hasZ) instance.zIndex(this.zIdx)
    if (this.hasBg && this.bg !== undefined) instance.backgroundColor(this.bg)
    if (this.hasClip && this.clipSpec) {
      if (native) {
        instance.width(Math.max(0.1, this.clipSpec.width))
        instance.height(Math.max(0.1, this.clipSpec.height))
        instance.borderRadius(nativeRadius(this.clipSpec))
      } else {
        instance.clipShape(buildRectShape(this.clipSpec))
      }
    } else if (this.clearClip) {
      if (native) {
        instance.borderRadius({ topLeft: 0, topRight: 0, bottomLeft: 0, bottomRight: 0 })
      } else {
        instance.clipShape(undefined)
      }
    }
    this.pushed = true
  }

  setFlowWidth(width: number): void {
    if (this.hasSize && this.w === width) return
    this.hasSize = true
    this.w = width
    this.h = 0
    if (!this.defer && this.attribute) this.attribute.width(width)
  }

  setSize(width: number, height: number): void {
    const safeW = Math.max(0.1, width)
    const safeH = Math.max(0.1, height)
    if (this.pushed && this.hasSize && Math.abs(this.w - safeW) < 1e-3 && Math.abs(this.h - safeH) < 1e-3) return
    this.hasSize = true
    this.w = safeW
    this.h = safeH
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      const native = this.nativeBoundary && typeof attr.borderRadius === 'function'
      if (!native) {
        attr.width(safeW)
        attr.height(safeH)
      }
      this.pushed = true
    }
  }

  setBase(x: number, y: number): void {
    this.baseX = x
    this.baseY = y
    this.pushed = false
  }

  // Real caption nodes keep their endpoint flow base inside the card; the
  // moving caption wrapper also follows metaX/metaY. Subtract the base meta
  // origin together with translate so the node lands on the live ink position.
  setOrigin(x: number, y: number): void {
    if (this.originX === x && this.originY === y) return
    this.originX = x
    this.originY = y
    if (this.pushed) this.pushed = false
  }

  setTranslate(x: number, y: number): void {
    if (this.pushed && this.hasTx && Math.abs(this.tx - x) < 1e-4 && Math.abs(this.ty - y) < 1e-4) return
    this.hasTx = true
    this.tx = x
    this.ty = y
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.translate({ x: x - this.baseX - this.originX, y: y - this.baseY - this.originY })
      this.pushed = true
    }
  }

  setScale(sx: number, sy: number, centerX: string = '0%', centerY: string = '0%'): void {
    if (this.pushed && this.hasScale && Math.abs(this.sx - sx) < 1e-4 && Math.abs(this.sy - sy) < 1e-4 &&
      this.centerX === centerX && this.centerY === centerY) return
    this.hasScale = true
    this.sx = sx
    this.sy = sy
    this.centerX = centerX
    this.centerY = centerY
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.scale({ x: sx, y: sy, centerX, centerY })
      this.pushed = true
    }
  }

  setRotate(angle: number): void {
    if (this.pushed && this.hasRotate && Math.abs(this.angle - angle) < 1e-3) return
    this.hasRotate = true
    this.angle = angle
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.rotate({ angle })
      this.pushed = true
    }
  }

  setOpacity(alpha: number): void {
    const clamped = clampUnit(alpha)
    if (this.pushed && this.hasOpacity && Math.abs(this.alpha - clamped) < 1e-4) return
    this.hasOpacity = true
    this.alpha = clamped
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.opacity(clamped)
      this.pushed = true
    }
  }

  setZIndex(z: number): void {
    if (this.pushed && this.hasZ && this.zIdx === z) return
    this.hasZ = true
    this.zIdx = z
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.zIndex(z)
      this.pushed = true
    }
  }

  setBackgroundColor(color: ResourceColor): void {
    if (this.pushed && this.hasBg && this.bg === color) return
    this.hasBg = true
    this.bg = color
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.backgroundColor(color)
      this.pushed = true
    }
  }

  // Declarative projection of the same updater-owned pose. A V2 rebuild during
  // a layout handoff reads this atomically; it must not fall back to stale
  // flight attributes when imperative writes are deferred to the transaction end.
  renderX(): number {
    return this.tx - this.baseX - this.originX
  }

  renderY(): number {
    return this.ty - this.baseY - this.originY
  }

  renderWidth(fallback: number): number {
    return this.hasSize ? this.w : fallback
  }

  renderHeight(fallback: number): number {
    return this.hasSize ? this.h : fallback
  }

  renderAlpha(): number {
    return this.hasOpacity ? this.alpha : 1
  }

  renderBackground(fallback: ResourceColor): ResourceColor {
    return this.hasBg && this.bg !== undefined ? this.bg : fallback
  }

  renderShape(): RectShape {
    const spec: ClipRectSpec = this.clipSpec ??
      { width: Math.max(0.1, this.hasSize ? this.w : 0.1), height: Math.max(0.1, this.hasSize ? this.h : 0.1),
        topLeft: 0, topRight: 0, bottomLeft: 0, bottomRight: 0 }
    return buildRectShape(spec)
  }

  renderShapeOrOpen(): RectShape {
    return this.hasClip && this.clipSpec ? buildRectShape(this.clipSpec) : new RectShape({ width: 100000, height: 100000 })
  }

  renderBoundaryWidth(fallback: number): number {
    return this.nativeBoundary && this.hasClip && this.clipSpec ?
      Math.max(0.1, this.clipSpec.width) : this.renderWidth(fallback)
  }

  renderBoundaryHeight(fallback: number): number {
    return this.nativeBoundary && this.hasClip && this.clipSpec ?
      Math.max(0.1, this.clipSpec.height) : this.renderHeight(fallback)
  }

  renderCanvasWidth(fallback: number): number {
    return this.hasSize ? this.w : fallback
  }

  renderCanvasHeight(fallback: number): number {
    return this.hasSize ? this.h : fallback
  }

  renderBorderRadius(): BorderRadiuses {
    const spec = this.clipSpec
    if (!spec) return { topLeft: 0, topRight: 0, bottomLeft: 0, bottomRight: 0 }
    return nativeRadius(spec)
  }

  renderRadius(fallback: number = 0): number {
    return this.clipSpec ? this.clipSpec.topLeft : fallback
  }

  renderScaleX(): number {
    return this.hasScale ? this.sx : 1
  }

  renderScaleY(): number {
    return this.hasScale ? this.sy : 1
  }

  renderScaleCenterX(): string {
    return this.centerX
  }

  renderScaleCenterY(): string {
    return this.centerY
  }

  renderZIndex(): number {
    return this.hasZ ? this.zIdx : 0
  }

  setClipRect(spec: ClipRectSpec): void {
    this.clearClip = false
    if (this.pushed && this.hasClip && this.clipSpec &&
      Math.abs(this.clipSpec.width - spec.width) < 1e-3 &&
      Math.abs(this.clipSpec.height - spec.height) < 1e-3 &&
      Math.abs(this.clipSpec.topLeft - spec.topLeft) < 1e-3 &&
      Math.abs(this.clipSpec.topRight - spec.topRight) < 1e-3 &&
      Math.abs(this.clipSpec.bottomLeft - spec.bottomLeft) < 1e-3 &&
      Math.abs(this.clipSpec.bottomRight - spec.bottomRight) < 1e-3) return
    this.hasClip = true
    this.clipSpec = spec
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      if (this.nativeBoundary && typeof attr.borderRadius === 'function') {
        attr.width(Math.max(0.1, spec.width))
        attr.height(Math.max(0.1, spec.height))
        attr.borderRadius(nativeRadius(spec))
      } else {
        attr.clipShape(buildRectShape(spec))
      }
      this.pushed = true
    }
  }

  reset(keepClip: boolean = false): void {
    const defer: boolean = this.defer
    const attr = defer ? undefined : this.attribute
    if (attr && this.attached) {
      if (this.hasTx) attr.translate({ x: 0, y: 0 })
      if (this.hasScale) attr.scale({ x: 1, y: 1, centerX: this.centerX, centerY: this.centerY })
      if (this.hasRotate) attr.rotate({ angle: 0 })
      if (this.hasOpacity) attr.opacity(1)
      if (this.hasZ) attr.zIndex(0)
      if (!keepClip && this.hasClip) attr.clipShape(undefined)
    }
    const hadTx: boolean = this.hasTx
    const hadScale: boolean = this.hasScale
    const hadRotate: boolean = this.hasRotate
    const hadOpacity: boolean = this.hasOpacity
    const hadZ: boolean = this.hasZ
    const hadClip: boolean = this.hasClip
    this.baseX = 0
    this.baseY = 0
    this.originX = 0
    this.originY = 0
    this.hasTx = defer ? hadTx : false
    this.tx = 0
    this.ty = 0
    this.hasScale = defer ? hadScale : false
    this.sx = 1
    this.sy = 1
    this.centerX = '0%'
    this.centerY = '0%'
    this.hasRotate = defer ? hadRotate : false
    this.angle = 0
    this.hasOpacity = defer ? hadOpacity : false
    this.alpha = 1
    this.hasZ = defer ? hadZ : false
    this.zIdx = 0
    this.hasBg = false
    this.bg = undefined
    if (!keepClip) {
      this.hasClip = false
      this.clipSpec = undefined
      this.clearClip = defer && hadClip
    } else {
      this.clearClip = false
    }
    this.pushed = false
  }

  setDeferred(value: boolean): void {
    this.defer = value
  }

  flushNow(): void {
    if (this.defer) return
    const attr = this.attribute
    if (attr) {
      this.flush(attr)
    }
  }
}

export class FeedTextUpdater extends AttributeUpdater<TextAttribute> {
  baseX: number = 0
  baseY: number = 0
  originX: number = 0
  originY: number = 0
  hasTx: boolean = false
  tx: number = 0
  ty: number = 0
  hasScale: boolean = false
  sx: number = 1
  sy: number = 1
  centerX: string = '0%'
  centerY: string = '0%'
  hasRotate: boolean = false
  angle: number = 0
  hasOpacity: boolean = false
  alpha: number = 1
  hasColor: boolean = false
  color?: ResourceColor = undefined
  hasWeight: boolean = false
  weight: number | string = 400
  private runHeight?: number = undefined
  hasLineHeight: boolean = false
  lineHeight: number = 0
  hasWidth: boolean = false
  width: number = 0
  hasMaxW: boolean = false
  maxW: number = 0
  hasRange: boolean = false
  rangeMin: number = 0
  rangeMax: number = 0
  hasAlign: boolean = false
  alignEnd: boolean = false
  hasZ: boolean = false
  zIdx: number = 0
  private attached: boolean = false
  private pushed: boolean = false
  private defer: boolean = false

  override initializeModifier(instance: TextAttribute): void {
    this.attached = true
    this.flush(instance)
  }

  override applyNormalAttribute(instance: TextAttribute): void {
    this.attached = true
    this.flush(instance)
  }

  private flush(instance: TextAttribute): void {
    if (this.hasTx) instance.translate({ x: this.tx - this.baseX - this.originX, y: this.ty - this.baseY - this.originY })
    if (this.hasScale) instance.scale({ x: this.sx, y: this.sy, centerX: this.centerX, centerY: this.centerY })
    if (this.hasRotate) instance.rotate({ angle: this.angle })
    if (this.hasOpacity) instance.opacity(this.alpha)
    if (this.hasColor && this.color !== undefined) instance.fontColor(this.color)
    if (this.hasWeight) instance.fontWeight(this.weight)
    if (this.hasLineHeight && this.lineHeight > 0) instance.lineHeight(this.lineHeight)
    if (this.hasWidth && this.width > 0) instance.width(this.width)
    if (this.runHeight !== undefined) this.writeRunHeight(instance)
    else if (this.hasRange) instance.constraintSize({ minWidth: this.rangeMin, maxWidth: this.rangeMax })
    else if (this.hasMaxW && this.maxW > 0) instance.constraintSize({ maxWidth: this.maxW })
    if (this.hasAlign) instance.textAlign(this.alignEnd ? TextAlign.End : TextAlign.Start)
    if (this.hasZ) instance.zIndex(this.zIdx)
    this.pushed = true
  }

  setBase(x: number, y: number): void {
    this.baseX = x
    this.baseY = y
    this.pushed = false
  }

  setOrigin(x: number, y: number): void {
    if (this.originX === x && this.originY === y) return
    this.originX = x
    this.originY = y
    if (this.pushed) this.pushed = false
  }

  setTranslate(x: number, y: number): void {
    if (this.pushed && this.hasTx && Math.abs(this.tx - x) < 1e-4 && Math.abs(this.ty - y) < 1e-4) return
    this.hasTx = true
    this.tx = x
    this.ty = y
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.translate({ x: x - this.baseX - this.originX, y: y - this.baseY - this.originY })
      this.pushed = true
    }
  }

  setScale(sx: number, sy: number, centerX: string = '0%', centerY: string = '0%'): void {
    if (this.pushed && this.hasScale && Math.abs(this.sx - sx) < 1e-4 && Math.abs(this.sy - sy) < 1e-4 &&
      this.centerX === centerX && this.centerY === centerY) return
    this.hasScale = true
    this.sx = sx
    this.sy = sy
    this.centerX = centerX
    this.centerY = centerY
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.scale({ x: sx, y: sy, centerX, centerY })
      this.pushed = true
    }
  }

  setRotate(angle: number): void {
    if (this.pushed && this.hasRotate && Math.abs(this.angle - angle) < 1e-3) return
    this.hasRotate = true
    this.angle = angle
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.rotate({ angle })
      this.pushed = true
    }
  }

  setOpacity(alpha: number): void {
    const clamped = clampUnit(alpha)
    if (this.pushed && this.hasOpacity && Math.abs(this.alpha - clamped) < 1e-4) return
    this.hasOpacity = true
    this.alpha = clamped
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.opacity(clamped)
      this.pushed = true
    }
  }

  setFontColor(color: ResourceColor): void {
    if (this.pushed && this.hasColor && this.color === color) return
    this.hasColor = true
    this.color = color
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.fontColor(color)
      this.pushed = true
    }
  }

  setFontWeight(weight: number | string): void {
    if (this.pushed && this.hasWeight && this.weight === weight) return
    this.hasWeight = true
    this.weight = weight
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.fontWeight(weight)
      this.pushed = true
    }
  }

  setLineHeight(lineHeight: number): void {
    if (lineHeight <= 0) return
    if (this.pushed && this.hasLineHeight && Math.abs(this.lineHeight - lineHeight) < 1e-4) return
    this.hasLineHeight = true
    this.lineHeight = lineHeight
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.lineHeight(lineHeight)
      this.pushed = true
    }
  }

  setWidth(width: number): void {
    if (width <= 0) return
    if (this.pushed && this.hasWidth && Math.abs(this.width - width) < 1e-4) return
    this.hasWidth = true
    this.width = width
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.width(width)
      this.pushed = true
    }
  }

  setMaxWidth(width: number): void {
    const w = Math.max(1, width)
    if (this.pushed && this.hasMaxW && Math.abs(this.maxW - w) < 1e-4) return
    this.hasMaxW = true
    this.maxW = w
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.constraintSize({ maxWidth: w })
      this.pushed = true
    }
  }

  // The original Text still occupies its place in the Column while split
  // glyphs own the ink. Reserve exactly their line box, not a guessed wrap.
  private writeRunHeight(attr: TextAttribute): void {
    const h = this.runHeight
    if (h) attr.constraintSize({ minHeight: h, maxHeight: h })
    else attr.constraintSize({})
  }

  setRunHeight(height: number): void {
    if (this.runHeight === height) return
    this.runHeight = height
    if (!this.defer && this.attribute) this.writeRunHeight(this.attribute)
  }

  // Waterfall dates are right-aligned inside a slot whose width follows the
  // column spring. Range and alignment are one render pose: writing only
  // maxWidth leaves the declarative minWidth stale, and resetting one field
  // without the other lets a reused date node keep a previous slot/alignment.
  setRange(minWidth: number, maxWidth: number, alignEnd: boolean): void {
    const min = Math.max(0, minWidth)
    const max = Math.max(min, maxWidth)
    if (this.pushed && this.hasRange && this.hasAlign &&
      Math.abs(this.rangeMin - min) < 1e-4 && Math.abs(this.rangeMax - max) < 1e-4 &&
      this.alignEnd === alignEnd) return
    this.hasRange = true
    this.rangeMin = min
    this.rangeMax = max
    this.hasAlign = true
    this.alignEnd = alignEnd
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.constraintSize({ minWidth: min, maxWidth: max })
      attr.textAlign(alignEnd ? TextAlign.End : TextAlign.Start)
      this.pushed = true
    }
  }

  setZIndex(z: number): void {
    if (this.pushed && this.hasZ && this.zIdx === z) return
    this.hasZ = true
    this.zIdx = z
    const attr = this.defer ? undefined : this.attribute
    if (attr) {
      attr.zIndex(z)
      this.pushed = true
    }
  }

  reset(): void {
    if (this.runHeight !== undefined) this.setRunHeight(0)
    const defer: boolean = this.defer
    const attr = defer ? undefined : this.attribute
    if (attr && this.attached) {
      if (this.hasTx) attr.translate({ x: 0, y: 0 })
      if (this.hasScale) attr.scale({ x: 1, y: 1, centerX: this.centerX, centerY: this.centerY })
      if (this.hasRotate) attr.rotate({ angle: 0 })
      if (this.hasOpacity) attr.opacity(1)
      if (this.hasZ) attr.zIndex(0)
    }
    const hadTx: boolean = this.hasTx
    const hadScale: boolean = this.hasScale
    const hadRotate: boolean = this.hasRotate
    const hadOpacity: boolean = this.hasOpacity
    const hadZ: boolean = this.hasZ
    this.baseX = 0
    this.baseY = 0
    this.originX = 0
    this.originY = 0
    this.hasTx = defer ? hadTx : false
    this.tx = 0
    this.ty = 0
    this.hasScale = defer ? hadScale : false
    this.sx = 1
    this.sy = 1
    this.centerX = '0%'
    this.centerY = '0%'
    this.hasRotate = defer ? hadRotate : false
    this.angle = 0
    this.hasOpacity = defer ? hadOpacity : false
    this.alpha = 1
    this.hasColor = false
    this.color = undefined
    this.hasWeight = false
    this.weight = 400
    this.hasLineHeight = false
    this.lineHeight = 0
    this.hasWidth = false
    this.width = 0
    this.hasMaxW = false
    this.maxW = 0
    this.hasRange = false
    this.rangeMin = 0
    this.rangeMax = 0
    this.hasAlign = false
    this.alignEnd = false
    this.hasZ = defer ? hadZ : false
    this.zIdx = 0
    this.pushed = false
  }

  setDeferred(value: boolean): void {
    this.defer = value
  }

  flushNow(): void {
    if (this.defer) return
    const attr = this.attribute
    if (attr) {
      this.flush(attr)
    }
  }
}


export interface FeedRigPalette {
  card?: RgbaColor
  fontPrimary?: RgbaColor
  fontSecondary?: RgbaColor
  fontEmphasize?: RgbaColor
  fontTertiary?: RgbaColor
  textOnBrand?: RgbaColor
  categoryBg?: RgbaColor
}

export interface FeedRigTextMetrics {
  categoryWidth: number
  categoryHeight: number
  pagesWidth: number
  pagesHeight: number
}

// Render-only attributes applied to the real caption nodes. The same nodes
// stay mounted from flight through handoff and rest; no separate moving copy
// owns the title, uploader, rating, date or footer.
export interface FeedFieldRig {
  title: FeedTextUpdater
  titleRuns: FeedTextUpdater[]
  titleRunTexts: string[]
  note: FeedTextUpdater
  date: FeedTextUpdater
  ratingRegular: FeedCommonUpdater
  ratingRow: FeedCommonUpdater
  value: FeedTextUpdater
  author: FeedTextUpdater
  category: FeedTextUpdater
  pages: FeedTextUpdater
  favorite: FeedCommonUpdater
  language: FeedTextUpdater
  hasStar: boolean
  hasRatingRow: boolean
  hasValue: boolean
  hasAuthor: boolean
  hasCategory: boolean
  hasPages: boolean
  hasFavorite: boolean
  hasLanguage: boolean
  hasNote: boolean
  hasTags: boolean
  fieldBaseMetaX: number
  fieldBaseMetaY: number
}

// Only the mounted row still owns ink when rotation takes over a flight
// to the wall. Keep its original layout base and clip, not a copy of its
// fields. reset() leaves these bindings behind for the keyed card to use.
export class FeedCaptionExit {
  readonly mode: string
  readonly host: FeedCommonUpdater
  readonly clip: FeedCommonUpdater
  readonly width: number

  constructor(rig: FeedCardRig) {
    this.mode = rig.naturalCaptionMode
    this.host = rig.staticCaption
    this.clip = rig.tagClip
    this.width = rig.staticCaptionW
  }

  project(wall: FeedBox): void {
    // Project in applySync and flush with the cover after the V2 pass.
    // Keep the same local origin as feedInterpolate's empty endpoint.
    this.host.setDeferred(true)
    this.host.setTranslate(wall.textX, wall.textY)
    this.host.setOpacity(0)
    this.host.setDeferred(false)
  }
}

/**
 * Per-card render-layer motion driver. One instance stays bound to one keyed FeedCell.
 * `arm()` prepares immutable flight geometry & palette once per transition; `apply()`
 * pushes per-frame poses straight to AttributeUpdater instances with zero @Trace writes.
 */
export class FeedCardRig {
  active: boolean = false
  liveBox?: FeedBox = undefined
  rigMode: string = ''
  shapeKey: string = ''

  // Immutable layout extents used only while `active` so nodes never change width/height mid-flight.
  hostW: number = 0
  hostH: number = 0
  maxCoverW: number = 0
  maxCoverH: number = 0
  baseImgW: number = 0
  baseImgH: number = 0
  baseMetaW: number = 0
  baseMetaH: number = 0
  fieldBaseMetaX: number = 0
  fieldBaseMetaY: number = 0
  staticCaptionW: number = 0
  baseTitleW: number = 0
  baseTitleSize: number = T.FONT_SIZE_BODY
  baseTitleLine: number = 0
  baseTitleLines: number = 2
  baseTitleStyle: string = ''
  baseCatSize: number = T.FONT_SIZE_CAPTION
  basePagesSize: number = T.FONT_SIZE_TINY
  baseLangSize: number = T.FONT_SIZE_TINY
  baseFavSize: number = T.FONT_SIZE_CAPTION
  baseStarSize: number = T.FONT_SIZE_CAPTION
  baseValueSize: number = T.FONT_SIZE_CAPTION
  baseDateSize: number = T.FONT_SIZE_CAPTION
  baseDateMaxW: number = 0
  baseAuthorSize: number = T.FONT_SIZE_CAPTION
  catTextW: number = 0
  catTextH: number = 0
  pagesTextW: number = 0
  pagesTextH: number = 0
  hasFav: boolean = false
  hasStar: boolean = false
  keepLetterbox: boolean = false
  hasSelected: boolean = false
  isWall: boolean = false
  isGrid: boolean = false
  isSimple: boolean = false
  isRow: boolean = false
  isListFlight: boolean = false
  hasTagNoteFlight: boolean = false
  hasMovingFooter: boolean = false
  hasRatingRow: boolean = false
  hasValue: boolean = false
  hasAuthor: boolean = false
  hasCategory: boolean = false
  hasPages: boolean = false
  hasFavorite: boolean = false
  hasLanguage: boolean = false
  hasNote: boolean = false
  hasTags: boolean = false
  // Real caption component whose tag nodes stay mounted through the flight.
  tagLayoutMode: string = ''
  flowingTags: boolean = false
  naturalCaptionMode: string = ''
  // True when either endpoint is the compact waterfall overlay. The overlay subtree stays
  // mounted across the whole flight (including leaving compact) so its scrim and caption
  // fade with ink.compact instead of unmounting on frame 0.
  hasCompactOverlay: boolean = false
  cardTitle: boolean = false
  cardBgResource: ResourceColor = $r('app.color.card_background')
  palette: FeedRigPalette = {}

  readonly host: FeedCommonUpdater = new FeedCommonUpdater()
  readonly cover: FeedCommonUpdater = new FeedCommonUpdater()
  readonly thumbClip: FeedCommonUpdater = new FeedCommonUpdater()
  readonly image: FeedCommonUpdater = new FeedCommonUpdater()
  readonly cachedImage: FeedCommonUpdater = new FeedCommonUpdater()
  readonly coverBg: FeedCommonUpdater = new FeedCommonUpdater()
  readonly coverOverlay: FeedCommonUpdater = new FeedCommonUpdater()
  readonly badge: FeedCommonUpdater = new FeedCommonUpdater()
  readonly coverCount: FeedCommonUpdater = new FeedCommonUpdater()
  readonly compactOverlay: FeedCommonUpdater = new FeedCommonUpdater()
  readonly captionSurface: FeedCommonUpdater = new FeedCommonUpdater()
  staticCaption: FeedCommonUpdater = new FeedCommonUpdater()
  tagClip: FeedCommonUpdater = new FeedCommonUpdater()
  readonly divider: FeedCommonUpdater = new FeedCommonUpdater()
  note: FeedTextUpdater = new FeedTextUpdater()
  date: FeedTextUpdater = new FeedTextUpdater()
  ratingRegular: FeedCommonUpdater = new FeedCommonUpdater()
  ratingRow: FeedCommonUpdater = new FeedCommonUpdater()
  value: FeedTextUpdater = new FeedTextUpdater()
  author: FeedTextUpdater = new FeedTextUpdater()
  categoryBg: FeedCommonUpdater = new FeedCommonUpdater()
  category: FeedTextUpdater = new FeedTextUpdater()
  pagesBg: FeedCommonUpdater = new FeedCommonUpdater()
  pages: FeedTextUpdater = new FeedTextUpdater()
  favorite: FeedCommonUpdater = new FeedCommonUpdater()
  language: FeedTextUpdater = new FeedTextUpdater()
  title: FeedTextUpdater = new FeedTextUpdater()
  titleRuns: FeedTextUpdater[] = []
  tags: FeedTextUpdater[] = []
  titleRunTexts: string[] = []

  constructor() {
    this.cover.nativeBoundary = true
    this.thumbClip.nativeBoundary = true
  }

  private renewMovingUpdaters(runCount: number, tagCount: number): void {
    this.note = new FeedTextUpdater()
    this.date = new FeedTextUpdater()
    this.ratingRegular = new FeedCommonUpdater()
    this.ratingRow = new FeedCommonUpdater()
    this.value = new FeedTextUpdater()
    this.author = new FeedTextUpdater()
    this.categoryBg = new FeedCommonUpdater()
    this.category = new FeedTextUpdater()
    this.pagesBg = new FeedCommonUpdater()
    this.pages = new FeedTextUpdater()
    this.favorite = new FeedCommonUpdater()
    this.language = new FeedTextUpdater()
    this.title = new FeedTextUpdater()
    this.titleRuns = []
    this.tags = []
    this.ensureTitleRuns(runCount)
    this.ensureTags(tagCount)
  }

  ensureTitleRuns(count: number): FeedTextUpdater[] {
    while (this.titleRuns.length < count) {
      this.titleRuns.push(new FeedTextUpdater())
    }
    return this.titleRuns
  }

  ensureTags(count: number): FeedTextUpdater[] {
    while (this.tags.length < count) {
      this.tags.push(new FeedTextUpdater())
    }
    return this.tags
  }

  deferAttributeWrites(value: boolean): void {
    this.host.setDeferred(value)
    this.cover.setDeferred(value)
    this.thumbClip.setDeferred(value)
    this.image.setDeferred(value)
    this.cachedImage.setDeferred(value)
    this.coverBg.setDeferred(value)
    this.coverOverlay.setDeferred(value)
    this.badge.setDeferred(value)
    this.coverCount.setDeferred(value)
    this.compactOverlay.setDeferred(value)
    this.captionSurface.setDeferred(value)
    this.staticCaption.setDeferred(value)
    this.tagClip.setDeferred(value)
    this.divider.setDeferred(value)
    this.note.setDeferred(value)
    this.date.setDeferred(value)
    this.ratingRegular.setDeferred(value)
    this.ratingRow.setDeferred(value)
    this.value.setDeferred(value)
    this.author.setDeferred(value)
    this.categoryBg.setDeferred(value)
    this.category.setDeferred(value)
    this.pagesBg.setDeferred(value)
    this.pages.setDeferred(value)
    this.favorite.setDeferred(value)
    this.language.setDeferred(value)
    this.title.setDeferred(value)
    for (const run of this.titleRuns) run.setDeferred(value)
    for (const tag of this.tags) tag.setDeferred(value)
  }

  flushDeferredAttributes(): void {
    this.host.flushNow()
    this.cover.flushNow()
    this.thumbClip.flushNow()
    this.image.flushNow()
    this.cachedImage.flushNow()
    this.coverBg.flushNow()
    this.coverOverlay.flushNow()
    this.badge.flushNow()
    this.coverCount.flushNow()
    this.compactOverlay.flushNow()
    this.captionSurface.flushNow()
    this.staticCaption.flushNow()
    this.tagClip.flushNow()
    this.divider.flushNow()
    this.note.flushNow()
    this.date.flushNow()
    this.ratingRegular.flushNow()
    this.ratingRow.flushNow()
    this.value.flushNow()
    this.author.flushNow()
    this.categoryBg.flushNow()
    this.category.flushNow()
    this.pagesBg.flushNow()
    this.pages.flushNow()
    this.favorite.flushNow()
    this.language.flushNow()
    this.title.flushNow()
    for (const run of this.titleRuns) run.flushNow()
    for (const tag of this.tags) tag.flushNow()
  }

  computeShapeKey(start: FeedBox, end: FeedBox): string {
    const si = start.ink
    const ei = end.ink
    const fromRow = isFeedRow(start.mode)
    const toRow = isFeedRow(end.mode)
    const mode = (!fromRow && toRow) ||
      (end.mode === ListMode.COVER_WALL && !isFeedOverlay(start.mode)) ||
      (start.mode === ListMode.WATERFALL && end.mode === ListMode.GRID) ?
      start.mode : end.mode
    const hasRuns = !!(si?.runs?.length || ei?.runs?.length)
    const runKey = hasRuns ? (si?.runs?.length ?? ei?.runs?.length ?? 0) : 0
    const listFlight = !!(si?.list || ei?.list)
    const hasNote = !!(si?.note || ei?.note)
    const tagCount = Math.max(si?.tags?.length ?? 0, ei?.tags?.length ?? 0)
    const hasDate = !!(si?.date || ei?.date)
    const hasRating = !!(si?.rating || ei?.rating)
    const hasValue = !!(si?.value || ei?.value)
    const hasAuthor = !!(si?.author || ei?.author)
    const hasCat = !!(si?.category || ei?.category)
    const hasPages = !!(si?.pages || ei?.pages)
    const hasFav = !!(si?.favorite || ei?.favorite)
    const hasLang = !!(si?.language || ei?.language)
    return mode + '|' + runKey + '|' + (listFlight ? 1 : 0) + '|' + (hasNote ? 1 : 0) + '|' +
      tagCount + '|' + (hasDate ? 1 : 0) + '|' + (hasRating ? 1 : 0) + '|' +
      (hasValue ? 1 : 0) + '|' + (hasAuthor ? 1 : 0) + '|' + (hasCat ? 1 : 0) + '|' +
      (hasPages ? 1 : 0) + '|' + (hasFav ? 1 : 0) + '|' + (hasLang ? 1 : 0) + '|' +
      (start.mode === ListMode.LIST || end.mode === ListMode.LIST || (si?.list ?? 0) > 0 || (ei?.list ?? 0) > 0 ? 1 : 0) + '|' +
      (start.mode === ListMode.SIMPLE_LIST || end.mode === ListMode.SIMPLE_LIST || (si?.simple ?? 0) > 0 || (ei?.simple ?? 0) > 0 ? 1 : 0) + '|' +
      (start.mode === ListMode.WATERFALL_COMPACT || end.mode === ListMode.WATERFALL_COMPACT ? 1 : 0)
  }

  arm(start: FeedBox, end: FeedBox, selected: boolean, cardBg: ResourceColor,
    palette: FeedRigPalette, metrics: FeedRigTextMetrics, reuseExtents: boolean = false,
    starEnds?: boolean): boolean {
    const si = start.ink ?? feedInk(start, 0, 0)
    const ei = end.ink ?? feedInk(end, 0, 0)
    const fromRow = isFeedRow(start.mode)
    const toRow = isFeedRow(end.mode)
    const mode = (!fromRow && toRow) ||
      (end.mode === ListMode.COVER_WALL && !isFeedOverlay(start.mode)) ||
      (start.mode === ListMode.WATERFALL && end.mode === ListMode.GRID) ?
      start.mode : end.mode
    const list = si.list > 0 || ei.list > 0
    const simple = si.simple > 0 || ei.simple > 0
    const wall = (si.wall ?? 0) > 0 || (ei.wall ?? 0) > 0
    const anotherCaption = si.regular + ei.regular + (si.grid ?? 0) + (ei.grid ?? 0) +
      (si.compact ?? 0) + (ei.compact ?? 0) > 0
    const natural = wall && list !== simple && !anotherCaption ?
      (list ? ListMode.LIST : ListMode.SIMPLE_LIST) : ''
    const previousNatural = this.naturalCaptionMode
    const startOwnsCaption = natural !== '' && end.mode === ListMode.COVER_WALL
    const naturalWidth = startOwnsCaption && start.travelling && previousNatural === natural ?
      this.staticCaptionW : startOwnsCaption ? si.metaWidth : ei.metaWidth
    this.naturalCaptionMode = natural
    const prevShapeKey = this.shapeKey
    const prevRigMode = this.rigMode
    const prevStaticCaptionW = this.staticCaptionW
    const prevTagLayoutMode = this.tagLayoutMode
    const nextShapeKey = this.computeShapeKey(start, end)
    this.shapeKey = nextShapeKey
    this.rigMode = mode
    this.isWall = mode === ListMode.COVER_WALL
    this.isGrid = mode === ListMode.GRID
    this.isSimple = mode === ListMode.SIMPLE_LIST
    this.isRow = isFeedRow(mode)
    this.isListFlight = (si.list > 0 || ei.list > 0)
    this.hasTagNoteFlight = (start.mode === ListMode.LIST && end.mode === ListMode.WATERFALL) ||
      (start.mode === ListMode.WATERFALL && end.mode === ListMode.LIST) ||
      (this.isListFlight && !!(si.tags?.length || ei.tags?.length || si.note || ei.note))
    const peakMetaW = Math.max(si.metaWidth, ei.metaWidth)
    // Keep the destination's real caption component mounted through the flight
    // (or the retained non-overlay side when the destination has no caption/tags,
    // e.g. a wall/overlay). Lay it out at that endpoint width so the existing tag
    // nodes have a known flow base; translate them to the interpolated ink.
    const endRenderable = end.mode !== ListMode.SIMPLE_LIST && !isFeedOverlay(end.mode)
    const startRenderable = start.mode !== ListMode.SIMPLE_LIST && !isFeedOverlay(start.mode)
    const endHasTags = !!(ei.tags && ei.tags.length)
    const startHasTags = !!(si.tags && si.tags.length)
    const preferEnd = endRenderable && (endHasTags || !startHasTags)
    const preferStart = !preferEnd && (startRenderable && startHasTags || !endRenderable && startRenderable)
    const nextTagMode = preferEnd ? end.mode : preferStart ? start.mode :
      endRenderable ? end.mode : startRenderable ? start.mode : ''
    const nextTagInk = preferStart ? si : ei
    const nextStaticCaptionW = natural ? naturalWidth : nextTagInk.metaWidth
    this.tagLayoutMode = nextTagMode
    // GallerySimpleCard owns its own natural flow even though it has no tag
    // layout. Use that same endpoint for the wrapper and every child field.
    const layoutStart = this.isSimple ? start.mode === ListMode.SIMPLE_LIST &&
      end.mode !== ListMode.SIMPLE_LIST : preferStart && !preferEnd
    this.hasRatingRow = !!(si.rating || ei.rating) &&
      (si.simple > 0 || ei.simple > 0 || si.list > 0 || ei.list > 0)
    this.hasValue = !!(si.value || ei.value)
    this.hasAuthor = !!(si.author || ei.author)
    this.hasCategory = !!(si.category || ei.category)
    this.hasPages = !!(si.pages || ei.pages)
    this.hasFavorite = !!(si.favorite || ei.favorite)
    this.hasLanguage = !!(si.language || ei.language)
    this.hasNote = !!(si.note || ei.note)
    this.hasTags = Math.max(si.tags?.length ?? 0, ei.tags?.length ?? 0) > 0
    const runInk = (layoutStart ? si : ei).runs ? (layoutStart ? si : ei) :
      ((layoutStart ? ei : si).runs ? (layoutStart ? ei : si) : undefined)
    this.titleRunTexts = runInk?.runs?.map((r: CaptionRun): string => r.value) ?? []
    const peakCoverW = Math.max(start.coverWidth, end.coverWidth)
    const peakCoverH = Math.max(start.coverHeight, end.coverHeight)
    // Leaving compact, arm() receives an interpolated start box whose mode is already the destination
    // mode, so the endpoint mode check alone dropped the overlay on frame 0 instead of fading it with
    // ink.compact. A compact ink value on either endpoint keeps the overlay mounted for the whole flight.
    const nextHasCompactOverlay = start.mode === ListMode.WATERFALL_COMPACT ||
      end.mode === ListMode.WATERFALL_COMPACT || (si.compact ?? 0) > 0 || (ei.compact ?? 0) > 0
    // A mixed start already carries the destination mode. Only a pure
    // waterfall resize can use the same native Column at both ends.
    const flow = start.mode === ListMode.WATERFALL && end.mode === ListMode.WATERFALL &&
      si.regular === 1 && ei.regular === 1 && startHasTags && endHasTags
    // Canvas has already mixed the start toward the destination. The ink still
    // identifies both waterfall endpoints, even on a turn back to the same mode.
    // Other captions retain their own field origins and stacking order.
    const cardTitle = !list && !simple && !wall && !si.grid && !ei.grid && si.alpha > 0 && ei.alpha > 0 &&
      ((end.mode === ListMode.WATERFALL_COMPACT && si.regular > 0) ||
        (end.mode === ListMode.WATERFALL && (si.compact ?? 0) > 0))
    const shapeChanged = !reuseExtents || prevShapeKey !== nextShapeKey || prevRigMode !== mode ||
      previousNatural !== natural || this.flowingTags !== flow || this.cardTitle !== cardTitle
    this.cardTitle = cardTitle
    if (this.flowingTags && shapeChanged) this.title.reset()
    this.flowingTags = flow
    // Reversing without a remount leaves the split runs' declared origins
    // unchanged. Their relative offsets must still use that same parent.
    if (!flow || shapeChanged) {
      this.fieldBaseMetaX = layoutStart ? si.metaX : ei.metaX
      this.fieldBaseMetaY = layoutStart ? si.metaY : ei.metaY
    }
    if (!flow) this.tagClip.hasSize = false
    this.hasMovingFooter = !!(si.pages || ei.pages) &&
      ((!this.isRow && (si.simple > 0 || ei.simple > 0)) || this.isListFlight)
    this.hasCompactOverlay = nextHasCompactOverlay
    this.hasSelected = selected
    this.cardBgResource = cardBg
    this.palette = palette
    this.catTextW = metrics.categoryWidth
    this.catTextH = metrics.categoryHeight
    this.pagesTextW = metrics.pagesWidth
    this.pagesTextH = metrics.pagesHeight
    this.hasFav = !!(si.favorite || ei.favorite)
    this.keepLetterbox = (feedModeUsesLetterbox(start.mode) && feedBoxIsContain(start)) ||
      (feedModeUsesLetterbox(end.mode) && feedBoxIsContain(end))
    // Only a waterfall end that really shows a star owns the single glyph. A list
    // or simple row always carries the five-star cluster, whatever the rating is.
    this.hasStar = starEnds ?? !!((si.rating && si.regular > 0) || (ei.rating && ei.regular > 0))

    const peakHostW = Math.max(start.width, end.width)
    const peakHostH = Math.max(start.height, end.height,
      this.isListFlight ? Math.max(start.coverHeight, end.coverHeight,
        (si.metaY + (si.surfaceHeight ?? 0)), (ei.metaY + (ei.surfaceHeight ?? 0))) : 0)
    const peakMetaH = Math.max(
      this.isListFlight ? Math.max(si.surfaceHeight ?? 0, ei.surfaceHeight ?? 0) : 0,
      start.height - start.textY, end.height - end.textY) + T.SPACE_SM

    // On reversal, only grow extents if needed so mounted nodes never shrink/reflow mid-flight.
    if (shapeChanged) {
      this.hostW = peakHostW
      this.hostH = peakHostH
      this.maxCoverW = peakCoverW
      this.maxCoverH = peakCoverH
      this.baseImgW = Math.max(start.imageWidth, end.imageWidth, 1)
      this.baseImgH = Math.max(start.imageHeight, end.imageHeight, 1)
      this.baseMetaW = peakMetaW
      this.baseMetaH = peakMetaH
      this.staticCaptionW = nextStaticCaptionW
      this.baseTitleW = Math.max(si.width, ei.width, 1)
      this.baseTitleSize = Math.max(si.size, ei.size, 1)
      this.baseTitleLine = Math.max(si.line, ei.line, 0)
      this.baseTitleLines = Math.max(si.lines, ei.lines, 2)
      this.baseTitleStyle = ei.style
      this.baseCatSize = Math.max(si.category?.size ?? 0, ei.category?.size ?? 0, T.FONT_SIZE_TINY)
      this.basePagesSize = Math.max(si.pages?.size ?? 0, ei.pages?.size ?? 0, T.FONT_SIZE_TINY)
      this.baseLangSize = Math.max(si.language?.size ?? 0, ei.language?.size ?? 0, T.FONT_SIZE_TINY)
      this.baseFavSize = Math.max(si.favorite?.size ?? 0, ei.favorite?.size ?? 0, T.FONT_SIZE_CAPTION)
      this.baseStarSize = Math.max(si.rating?.size ?? 0, ei.rating?.size ?? 0, T.FONT_SIZE_CAPTION)
      this.baseValueSize = Math.max(si.value?.size ?? 0, ei.value?.size ?? 0, T.FONT_SIZE_TINY)
      this.baseDateSize = Math.max(si.date?.size ?? 0, ei.date?.size ?? 0, T.FONT_SIZE_TINY)
      this.baseDateMaxW = ei.date?.maxWidth ?? si.date?.maxWidth ?? 0
      this.baseAuthorSize = Math.max(si.author?.size ?? 0, ei.author?.size ?? 0, T.FONT_SIZE_TINY)
    } else {
      this.hostW = Math.max(this.hostW, peakHostW)
      this.hostH = Math.max(this.hostH, peakHostH)
      this.maxCoverW = Math.max(this.maxCoverW, peakCoverW)
      this.maxCoverH = Math.max(this.maxCoverH, peakCoverH)
      this.baseMetaW = Math.max(this.baseMetaW, peakMetaW)
      this.baseMetaH = Math.max(this.baseMetaH, peakMetaH)
      this.staticCaptionW = natural ? nextStaticCaptionW : Math.max(this.staticCaptionW, nextStaticCaptionW)
    }

    const runCount = Math.max(si.runs?.length ?? 0, ei.runs?.length ?? 0)
    const tagCount = Math.max(si.tags?.length ?? 0, ei.tags?.length ?? 0)
    if (shapeChanged) {
      this.renewMovingUpdaters(runCount, tagCount)
    } else {
      if (runCount > 0) this.ensureTitleRuns(runCount)
      if (tagCount > 0) this.ensureTags(tagCount)
    }

    // Anchor every node's initial declarative position to its exact start pose
    // so frame 0 renders accurately even before AttributeUpdater attaches.
    // During an in-place reversal with an unchanged shapeKey, keep the mounted
    // declarative baseX/baseY fixed so translate(tx - base) stays exact with zero jump.
    const hadBase = this.active
    if (shapeChanged || !hadBase) {
      this.host.setBase(start.x, start.y)
      this.cover.setBase(start.insetX, start.insetY)
      const startGap = !this.isRow ? Math.max(0, start.textY - start.coverHeight - start.insetY) : 0
      this.captionSurface.setBase(si.metaX, si.metaY - startGap)
      this.staticCaption.setBase(si.metaX, si.metaY)
    }
    if (shapeChanged && !natural) {
      const choose = (a?: CaptionField, b?: CaptionField): CaptionField | undefined =>
        layoutStart ? (a ?? b) : (b ?? a)
      const base = (field: CaptionField | undefined, updater: FeedCommonUpdater | FeedTextUpdater): void => {
        if (field) updater.setBase(field.x, field.y)
      }
      base(choose(si.note, ei.note), this.note)
      if (!si.note) this.note.setOpacity(0)
      base(choose(si.date, ei.date), this.date)
      if (!si.date) this.date.setOpacity(0)
      const ratingF = choose(si.rating, ei.rating)
      base(ratingF, this.ratingRegular)
      base(ratingF, this.ratingRow)
      if (!si.rating || si.regular <= 0) this.ratingRegular.setOpacity(0)
      if (!si.rating || si.simple + si.list <= 0) this.ratingRow.setOpacity(0)
      base(choose(si.value, ei.value), this.value)
      if (!si.value) this.value.setOpacity(0)
      base(choose(si.author, ei.author), this.author)
      if (!si.author) this.author.setOpacity(0)
      const catF = choose(si.category, ei.category)
      base(catF, this.categoryBg)
      base(catF, this.category)
      if (!si.category) {
        this.categoryBg.setOpacity(0)
        this.category.setOpacity(0)
      }
      base(choose(si.pages, ei.pages), this.pagesBg)
      base(choose(si.pages, ei.pages), this.pages)
      if (!si.pages) {
        this.pagesBg.setOpacity(0)
        this.pages.setOpacity(0)
      }
      base(choose(si.favorite, ei.favorite), this.favorite)
      if (!si.favorite) this.favorite.setOpacity(0)
      base(choose(si.language, ei.language), this.language)
      if (!si.language) this.language.setOpacity(0)
      if (runInk?.runs && runInk.runs.length > 0) {
        for (let i = 0; i < runInk.runs.length && i < this.titleRuns.length; i++) {
          this.titleRuns[i].setBase(runInk.x + runInk.runs[i].x, runInk.y + runInk.runs[i].y)
        }
      } else {
        const titleBase: FeedInk = layoutStart ? si : ei
        this.title.setBase(titleBase.x, titleBase.y)
      }
    }

    // Tags live on the real static caption component. Its flow layout is fixed
    // at the retained endpoint width, so base the existing updaters there and
    // let render-only translate map each frame to the interpolated ink.
    if (!natural && !flow && (shapeChanged || this.staticCaptionW !== prevStaticCaptionW ||
      this.tagLayoutMode !== prevTagLayoutMode)) {
      const tagsLen = Math.max(si.tags?.length ?? 0, ei.tags?.length ?? 0)
      for (let i = 0; i < tagsLen && i < this.tags.length; i++) {
        const baseInk = nextTagInk.tags?.[i] !== undefined ? nextTagInk :
          si.tags?.[i] !== undefined ? si : ei
        const tf = baseInk.tags?.[i]
        if (tf) {
          this.tags[i].setBase(tf.x - baseInk.metaX, tf.y - baseInk.metaY)
        }
      }
    }

    this.active = true
    this.cover.setZIndex(2)
    this.apply(start)
    return shapeChanged
  }

  apply(box: FeedBox): void {
    this.liveBox = box
    const ink = box.ink ?? feedInk(box, 0, 0)
    const travelling = box.travelling === true

    // 1. Host translation in content coordinates (no layout position mutation).
    this.host.setTranslate(box.x, box.y)

    if (!this.active) return

    // 2. Cover box: atomic size + translate + exact 4-corner clipShape + backing color.
    const coverCorners = computeCoverCorners(ink, this.isGrid, this.rigMode)
    coverCorners.width = box.coverWidth
    coverCorners.height = box.coverHeight
    this.cover.setSize(this.maxCoverW, this.maxCoverH)
    this.cover.setTranslate(box.insetX, box.insetY)
    this.cover.setClipRect(coverCorners)
    this.cover.setZIndex(2)
    const solidBackingAlpha = clampUnit(1 - ink.simple - (ink.wall ?? 0))
    if (this.hasSelected) {
      this.cover.setBackgroundColor(this.cardBgResource)
    } else if (solidBackingAlpha <= 0) {
      this.cover.setBackgroundColor(Color.Transparent)
    } else if (solidBackingAlpha >= 1) {
      this.cover.setBackgroundColor(this.palette.card ? (mixRgbaHex(this.palette.card, this.palette.card, 1) ?? this.cardBgResource) : this.cardBgResource)
    } else {
      const hex = mixRgbaHex({ r: 0, g: 0, b: 0, a: 0 }, this.palette.card, solidBackingAlpha)
      this.cover.setBackgroundColor(hex ?? this.cardBgResource)
    }

    // 3. Inner thumbnail clip + uniform bitmap scaling (center-aligned inside maxCoverW x maxCoverH).
    const thumbRadius = ink.thumbRadius ?? modeThumbRadius(this.rigMode)
    this.thumbClip.setClipRect({
      width: box.coverWidth,
      height: box.coverHeight,
      topLeft: thumbRadius,
      topRight: thumbRadius,
      bottomLeft: thumbRadius,
      bottomRight: thumbRadius,
    })
    const imgSx = this.baseImgW > 0 ? box.imageWidth / this.baseImgW : 1
    const imgSy = this.baseImgH > 0 ? box.imageHeight / this.baseImgH : 1
    const imgTx = (box.coverWidth - this.maxCoverW) / 2
    const imgTy = (box.coverHeight - this.maxCoverH) / 2
    this.image.setSize(this.baseImgW, this.baseImgH)
    this.image.setTranslate(imgTx, imgTy)
    this.image.setScale(imgSx, imgSy, '50%', '50%')
    this.cachedImage.setSize(this.baseImgW, this.baseImgH)
    this.cachedImage.setTranslate(imgTx, imgTy)
    this.cachedImage.setScale(imgSx, imgSy, '50%', '50%')
    this.coverOverlay.setTranslate(imgTx, imgTy)
    const bgSx = this.maxCoverW > 0 ? box.coverWidth / this.maxCoverW : 1
    const bgSy = this.maxCoverH > 0 ? box.coverHeight / this.maxCoverH : 1
    const bgAlpha = ink.letterboxAlpha ?? (feedModeUsesLetterbox(box.mode) && feedBoxIsContain(box) ? 1 : 0)
    this.coverBg.setTranslate(imgTx, imgTy)
    this.coverBg.setScale(bgSx, bgSy, '50%', '50%')
    this.coverBg.setOpacity(bgAlpha)

    // 4. Cover-attached badges & compact overlay track cover right/bottom edges.
    if (!this.isRow) {
      const badgeAlpha = clampUnit(1 - ink.simple - ink.list)
      this.badge.setTranslate(box.coverWidth - this.maxCoverW, 0)
      this.badge.setOpacity(badgeAlpha)
      this.coverCount.setTranslate(box.coverWidth - this.maxCoverW, box.coverHeight - this.maxCoverH)
      this.coverCount.setOpacity(ink.tile)
    }
    if (this.hasCompactOverlay) {
      // Cover() is a Stack({ alignContent: TopEnd }), so the overlay child is right-aligned at
      // maxCoverW - coverWidth. Size the overlay to the cover's *current* clip rect and
      // compensate that alignment, so its caption reflows at the real cover width and the
      // bottom scrim/clip follow the current cover instead of scaling a fixed layout.
      this.compactOverlay.setSize(box.coverWidth, box.coverHeight)
      this.compactOverlay.setTranslate(box.coverWidth - this.maxCoverW, 0)
      this.compactOverlay.setScale(1, 1, '0%', '100%')
      this.compactOverlay.setOpacity(clampUnit(ink.compact ?? (box.mode === ListMode.WATERFALL_COMPACT ? 1 : 0)))
    }

    // 5. Caption backing surface & static caption subtree.
    // staticCaption ALWAYS anchors at real content origin (metaX, metaY) with padding.top === 0.
    // Only the backing captionSurface extends upward by `gap`, eliminating the 4vp/8vp settle drop.
    const gap = !this.isRow ? Math.max(0, box.textY - box.coverHeight - box.insetY) : 0
    const capAlpha = clampUnit(ink.tile + ink.list)
    const divScale = this.hostW > 0 ? box.width / this.hostW : 1
    this.divider.setTranslate(0, box.height - T.SIMPLE_DIVIDER)
    this.divider.setScale(divScale, 1, '0%', '0%')
    this.divider.setOpacity(clampUnit(ink.simple))
    this.staticCaption.setTranslate(ink.metaX, ink.metaY)
    this.staticCaption.setOpacity(this.naturalCaptionMode ? clampUnit(ink.alpha) : 1)
    let contentFade = 1
    if (this.isListFlight) {
      const capH = Math.max(0.1, (ink.surfaceHeight ?? (box.height - ink.metaY)) + gap)
      const capW = Math.max(0.1, ink.metaWidth)
      const capCorners = computeCaptionCorners(ink, this.rigMode)
      capCorners.width = capW
      capCorners.height = capH
      this.captionSurface.setTranslate(ink.metaX, ink.metaY - gap)
      this.captionSurface.setClipRect(capCorners)
      this.captionSurface.setOpacity(capAlpha)
      if (!this.naturalCaptionMode && ink.note) {
        this.setFieldOrigin(this.note, ink)
        this.note.setTranslate(ink.note.x, ink.note.y)
        this.note.setOpacity(ink.note.alpha)
        const noteHex = mixRgbaHex(this.palette.fontSecondary, this.palette.fontEmphasize, ink.list)
        if (noteHex) this.note.setFontColor(noteHex)
      }
    } else if (this.isSimple) {
      contentFade = clampUnit(ink.simple)
      const capCorners = computeCaptionCorners(ink, this.rigMode)
      capCorners.width = Math.max(0.1, ink.metaWidth)
      capCorners.height = Math.max(0.1, box.height - ink.metaY + gap)
      this.captionSurface.setTranslate(ink.metaX, ink.metaY - gap)
      this.captionSurface.setClipRect(capCorners)
      this.captionSurface.setOpacity(capAlpha)
    } else {
      const crossRest = !travelling && this.rigMode !== box.mode
      const fadeAlpha = this.rigMode === ListMode.WATERFALL && (ink.grid ?? 0) > 0 ? ink.regular : ink.tile
      contentFade = travelling ? fadeAlpha : (crossRest ? 0 : 1)
      const capH = Math.max(0.1, box.height - (ink.metaY - gap), this.isRow ? box.coverHeight : 0)
      const capW = Math.max(0.1, ink.metaWidth)
      const capCorners = computeCaptionCorners(ink, this.rigMode)
      capCorners.width = capW
      capCorners.height = capH
      this.captionSurface.setTranslate(ink.metaX, ink.metaY - gap)
      this.captionSurface.setClipRect(capCorners)
      this.captionSurface.setOpacity(travelling ? ink.tile : (crossRest ? 0 : 1))
    }

    // Tags/notes travel the same path in every mode, not only list flights:
    // the unified moving-caption branch is their only owner whenever the
    // heading is moving (including grid/waterfall and cover-wall handoffs).
    if (!this.naturalCaptionMode && !this.flowingTags && ink.note) {
      this.setFieldOrigin(this.note, ink)
      this.note.setTranslate(ink.note.x, ink.note.y)
      this.note.setOpacity(ink.note.alpha * contentFade)
      const noteHex = mixRgbaHex(this.palette.fontSecondary, this.palette.fontEmphasize, ink.list)
      if (noteHex) this.note.setFontColor(noteHex)
    }
    if (ink.tags) {
      // 201 #831/#837: endpoint-positioned chips can cross the last line
      // and a peak-width Scroll can draw past the backing surface. Size the
      // actual caption parent, leaving its height and both tag rows native.
      if (this.flowingTags) this.tagClip.setFlowWidth(ink.metaWidth)
      for (let i = 0; !this.naturalCaptionMode && !this.flowingTags && i < ink.tags.length && i < this.tags.length; i++) {
        const chip = ink.tags[i]
        this.tags[i].setTranslate(chip.x - ink.metaX, chip.y - ink.metaY)
        this.tags[i].setOpacity(chip.alpha * contentFade)
      }
      // Waterfall's two horizontal tag rows keep every chip at its natural width;
      // the whole tag area is clipped by the live caption content boundary instead
      // of shrinking each chip to the remaining width (which turned them into
      // individual ellipses). The origin stays relative to metaX/metaY.
      this.tagClip.setClipRect({
        width: Math.max(0.1, ink.x - ink.metaX + ink.width),
        height: Math.max(0.1, ink.surfaceHeight ?? (box.height - ink.metaY)),
        topLeft: 0, topRight: 0, bottomLeft: 0, bottomRight: 0,
      })
    } else if (this.tagClip.hasClip) {
      this.tagClip.reset()
    }

    if (!travelling || this.naturalCaptionMode) return

    if (this.flowingTags) {
      if (ink.runs?.length) this.applyHeading(ink)
      return
    }

    // 6. Travelling fields (render-only translate + opacity + uniform scale/rotate).
    if (ink.date) {
      const ds = this.baseDateSize > 0 ? ink.date.size / this.baseDateSize : 1
      this.setFieldOrigin(this.date, ink)
      this.date.setTranslate(ink.date.x, ink.date.y)
      this.date.setScale(ds, ds, '0%', '0%')
      this.date.setOpacity(ink.date.alpha)
      if (ink.style === ListMode.WATERFALL) {
        const slot = Math.max(0, ink.date.maxWidth ?? 0)
        this.date.setRange(slot, slot, true)
      } else {
        this.date.setRange(0, this.baseDateMaxW > 0 ? this.baseDateMaxW : 10000, false)
      }
    }
    if (ink.rating) {
      const rs = this.baseStarSize > 0 ? ink.rating.size / this.baseStarSize : 1
      this.setFieldOrigin(this.ratingRegular, ink)
      this.setFieldOrigin(this.ratingRow, ink)
      this.ratingRegular.setTranslate(ink.rating.x, ink.rating.y)
      this.ratingRegular.setScale(rs, rs, '0%', '0%')
      this.ratingRegular.setOpacity(this.hasStar ? ink.regular * ink.rating.alpha : 0)
      this.ratingRow.setTranslate(ink.rating.x, ink.rating.y)
      this.ratingRow.setScale(rs, rs, '0%', '0%')
      this.ratingRow.setOpacity(ink.simple + ink.list)
    }
    if (ink.value) {
      const vs = this.baseValueSize > 0 ? ink.value.size / this.baseValueSize : 1
      this.setFieldOrigin(this.value, ink)
      this.value.setTranslate(ink.value.x, ink.value.y)
      this.value.setScale(vs, vs, '0%', '0%')
      this.value.setOpacity(ink.value.alpha)
    }
    if (ink.author) {
      const aus = this.baseAuthorSize > 0 ? ink.author.size / this.baseAuthorSize : 1
      this.setFieldOrigin(this.author, ink)
      this.author.setTranslate(ink.author.x, ink.author.y)
      this.author.setScale(aus, aus, '0%', '0%')
      this.author.setOpacity(ink.author.alpha)
    }
    if (ink.category && (!this.isRow || ink.list > 0)) {
      const bgAlpha = clampUnit(ink.simple + ink.list)
      const padX = 6 * ink.simple + T.SPACE_SM * ink.list
      const padY = ink.simple + 3 * ink.list
      const cs = this.baseCatSize > 0 ? ink.category.size / this.baseCatSize : 1
      const pillW = Math.max(0.1, this.catTextW * cs + 2 * padX)
      const pillH = Math.max(0.1, this.catTextH * cs + 2 * padY)
      const pillR = T.RADIUS_SM * ink.simple + T.LIST_TAG_RADIUS * ink.list
      this.categoryBg.setTranslate(ink.category.x, ink.category.y)
      this.categoryBg.setClipRect({
        width: pillW, height: pillH,
        topLeft: pillR, topRight: pillR, bottomLeft: pillR, bottomRight: pillR,
      })
      this.categoryBg.setOpacity(ink.category.alpha * bgAlpha)
      this.setFieldOrigin(this.category, ink)
      this.category.setTranslate(ink.category.x, ink.category.y)
      this.category.setScale(cs, cs, '0%', '0%')
      this.category.setOpacity(ink.category.alpha)
      const catTextHex = mixRgbaHex(this.palette.fontSecondary, this.palette.textOnBrand, bgAlpha)
      if (catTextHex) this.category.setFontColor(catTextHex)
    }
    if (this.hasMovingFooter && ink.pages) {
      const padLeft = (7 + (this.hasFav ? T.FONT_SIZE_BODY + T.SPACE_XS : 0)) * ink.tile
      const padRight = 7 * ink.tile
      const padY = 3 * ink.tile
      const ps = this.basePagesSize > 0 ? ink.pages.size / this.basePagesSize : 1
      this.pagesBg.setTranslate(ink.pages.x - padLeft, ink.pages.y - padY)
      this.pagesBg.setClipRect({
        width: Math.max(0.1, this.pagesTextW * ps + padLeft + padRight),
        height: Math.max(0.1, this.pagesTextH * ps + 2 * padY),
        topLeft: T.RADIUS_MD, topRight: T.RADIUS_MD, bottomLeft: T.RADIUS_MD, bottomRight: T.RADIUS_MD,
      })
      this.pagesBg.setBackgroundColor(blackAlphaHex(0.48 * ink.tile))
      this.pagesBg.setOpacity(ink.pages.alpha)
      this.setFieldOrigin(this.pages, ink)
      this.pages.setTranslate(ink.pages.x, ink.pages.y)
      this.pages.setScale(ps, ps, '0%', '0%')
      this.pages.setOpacity(ink.pages.alpha)
      const pagesTextHex = mixRgbaHex(this.palette.fontSecondary, this.palette.textOnBrand, ink.tile)
      if (pagesTextHex) this.pages.setFontColor(pagesTextHex)
      if (ink.favorite) {
        const fs = this.baseFavSize > 0 ? ink.favorite.size / this.baseFavSize : 1
        this.setFieldOrigin(this.favorite, ink)
        this.favorite.setTranslate(ink.favorite.x, ink.favorite.y)
        this.favorite.setScale(fs, fs, '0%', '0%')
        this.favorite.setOpacity(ink.favorite.alpha)
      }
      if (ink.language) {
        const ls = this.baseLangSize > 0 ? ink.language.size / this.baseLangSize : 1
        this.setFieldOrigin(this.language, ink)
        this.language.setTranslate(ink.language.x, ink.language.y)
        this.language.setScale(ls, ls, '50%', '50%')
        // Corner badge remains attached to the cover triangle. The moving language
        // label only represents the horizontal row-mode text, never flying at 45 degrees.
        this.language.setRotate(0)
        this.language.setOpacity(ink.language.alpha * clampUnit(ink.simple + ink.list))
        const langTextHex = mixRgbaHex(this.palette.fontTertiary, this.palette.textOnBrand, ink.tile)
        if (langTextHex) this.language.setFontColor(langTextHex)
      }
    }

    this.applyHeading(ink)
  }

  private applyHeading(ink: FeedInk): void {
    if (ink.alpha > 0) {
      const ts = this.baseTitleSize > 0 ? ink.size / this.baseTitleSize : 1
      const compact = clampUnit(ink.compact ?? 0)
      const titleColor = this.hasCompactOverlay ?
        mixRgbaHex(this.palette.fontPrimary, this.palette.textOnBrand, compact) : undefined
      const titleWeight = Math.round(400 + 100 * compact)
      const titleZ = this.hasCompactOverlay ? 3 : 0
      if (ink.runs && ink.runs.length > 0) {
        for (let i = 0; i < ink.runs.length && i < this.titleRuns.length; i++) {
          const span: CaptionRun = ink.runs[i]
          const u = this.titleRuns[i]
          if (!this.cardTitle) this.setFieldOrigin(u, ink)
          u.setTranslate(ink.x + span.x, ink.y + span.y)
          u.setScale(ts, ts, '0%', '0%')
          u.setOpacity(ink.alpha * span.alpha)
          u.setZIndex(titleZ)
          if (this.hasCompactOverlay) {
            u.setLineHeight(ink.line)
            u.setFontWeight(titleWeight)
            if (titleColor) u.setFontColor(titleColor)
          }
        }
        if (this.flowingTags && ink.runHeight !== undefined) this.title.setRunHeight(ink.runHeight)
      }
      if (!this.cardTitle) this.setFieldOrigin(this.title, ink)
      this.title.setTranslate(ink.x, ink.y)
      this.title.setScale(ts, ts, '0%', '0%')
      this.title.setOpacity(ink.runs && ink.runs.length > 0 ? 0 : ink.alpha)
      this.title.setZIndex(titleZ)
      if (this.hasCompactOverlay) {
        this.title.setLineHeight(ink.line)
        this.title.setWidth(ink.width)
        this.title.setFontWeight(titleWeight)
        if (titleColor) this.title.setFontColor(titleColor)
      }
    }
  }

  private setFieldOrigin(u: FeedCommonUpdater | FeedTextUpdater, ink: FeedInk): void {
    // The real caption component is laid out at the retained endpoint while the
    // moving wrapper follows metaX/metaY. Its child nodes keep that endpoint
    // flow base, so subtract the base meta origin alongside translate.
    u.setOrigin(ink.metaX - this.fieldBaseMetaX, ink.metaY - this.fieldBaseMetaY)
  }

  applyRest(box: FeedBox, selected: boolean, cardBg: ResourceColor): void {
    this.active = false
    this.liveBox = box
    this.rigMode = box.mode
    this.isWall = box.mode === ListMode.COVER_WALL
    this.isGrid = box.mode === ListMode.GRID
    this.isSimple = box.mode === ListMode.SIMPLE_LIST
    this.isRow = isFeedRow(box.mode)
    this.isListFlight = false
    this.hasTagNoteFlight = false
    this.tagLayoutMode = ''
    this.naturalCaptionMode = ''
    this.flowingTags = false
    this.cardTitle = false
    this.tagClip.hasSize = false
    this.hasCompactOverlay = false
    this.hasSelected = selected
    this.cardBgResource = cardBg
    const cc = modeCoverCorners(box.mode)
    this.cover.setSize(box.coverWidth, box.coverHeight)
    this.cover.setBase(box.insetX, box.insetY)
    this.cover.setTranslate(box.insetX, box.insetY)
    this.cover.setClipRect({
      width: box.coverWidth,
      height: box.coverHeight,
      topLeft: cc[0], topRight: cc[1], bottomLeft: cc[2], bottomRight: cc[3],
    })
    this.cover.setBackgroundColor(selected ? cardBg : (this.isWall || this.isSimple ? Color.Transparent : cardBg))
    this.cover.setZIndex(0)
    const tr = modeThumbRadius(box.mode)
    if (this.tagClip.hasClip) this.tagClip.reset()
    this.thumbClip.setClipRect({
      width: box.coverWidth,
      height: box.coverHeight,
      topLeft: tr, topRight: tr, bottomLeft: tr, bottomRight: tr,
    })
    this.image.setSize(box.imageWidth, box.imageHeight)
    this.image.setTranslate(0, 0)
    this.image.setScale(1, 1, '50%', '50%')
    this.cachedImage.setSize(box.imageWidth, box.imageHeight)
    this.cachedImage.setTranslate(0, 0)
    this.cachedImage.setScale(1, 1, '50%', '50%')
    this.coverOverlay.setTranslate(0, 0)
    this.coverBg.setTranslate(0, 0)
    this.coverBg.setScale(1, 1, '50%', '50%')
    this.coverBg.setOpacity(feedModeUsesLetterbox(box.mode) && feedBoxIsContain(box) ? 1 : 0)
    this.badge.setTranslate(0, 0)
    this.badge.setOpacity(1)
    this.coverCount.setTranslate(0, 0)
    this.coverCount.setOpacity(1)
    this.compactOverlay.setSize(box.coverWidth, box.coverHeight)
    this.compactOverlay.setTranslate(0, 0)
    this.compactOverlay.setScale(1, 1, '0%', '100%')
    this.compactOverlay.setOpacity(1)
    const gap = !this.isRow ? Math.max(0, box.textY - box.coverHeight - box.insetY) : 0
    const metaW = box.width - box.textX - (this.isSimple ? box.insetX : 0)
    const capH = Math.max(0.1, box.height - (box.textY - gap), this.isRow ? box.coverHeight : 0)
    const capC = modeCaptionCorners(box.mode)
    this.captionSurface.setBase(box.textX, box.textY - gap)
    this.captionSurface.setTranslate(box.textX, box.textY - gap)
    this.captionSurface.setClipRect({
      width: Math.max(0.1, metaW), height: capH,
      topLeft: capC[0], topRight: capC[1], bottomLeft: capC[2], bottomRight: capC[3],
    })
    this.captionSurface.setOpacity(this.isSimple || isFeedOverlay(box.mode) ? 0 : 1)
    this.staticCaption.setBase(box.textX, box.textY)
    this.staticCaption.setTranslate(box.textX, box.textY)
    this.staticCaption.setOpacity(1)
    this.divider.setTranslate(0, box.height - T.SIMPLE_DIVIDER)
    this.divider.setScale(1, 1, '0%', '0%')
    this.divider.setOpacity(this.isSimple ? 1 : 0)
  }

  reset(restBox?: FeedBox, retireCaption: boolean = false): void {
    this.active = false
    this.liveBox = restBox
    this.rigMode = restBox ? restBox.mode : ''
    this.shapeKey = ''
    this.tagLayoutMode = ''
    this.naturalCaptionMode = ''
    this.flowingTags = false
    this.cardTitle = false
    this.tagClip.hasSize = false
    this.host.reset()
    // Keep permanent clipShape on cover / thumbClip / captionSurface (never write clipShape(undefined)).
    this.cover.reset(true)
    this.thumbClip.reset(true)
    this.image.reset()
    this.cachedImage.reset()
    this.coverBg.reset()
    this.coverOverlay.reset()
    this.badge.reset()
    this.coverCount.reset()
    this.compactOverlay.reset()
    this.captionSurface.reset(true)
    this.divider.reset()
    this.titleRunTexts = []
    if (retireCaption) {
      // Never reset outgoing fields to opaque. The cell owns any natural
      // row exit separately, so the next flight starts with clean bindings.
      this.staticCaption = new FeedCommonUpdater()
      this.tagClip = new FeedCommonUpdater()
      this.ratingRegular = new FeedCommonUpdater()
      this.ratingRow = new FeedCommonUpdater()
      this.categoryBg = new FeedCommonUpdater()
      this.pagesBg = new FeedCommonUpdater()
      this.favorite = new FeedCommonUpdater()
      this.note = new FeedTextUpdater()
      this.date = new FeedTextUpdater()
      this.value = new FeedTextUpdater()
      this.author = new FeedTextUpdater()
      this.category = new FeedTextUpdater()
      this.pages = new FeedTextUpdater()
      this.language = new FeedTextUpdater()
      this.title = new FeedTextUpdater()
      this.titleRuns = []
      this.tags = []
    } else {
      this.staticCaption.reset()
      this.tagClip.reset()
      this.note.reset()
      this.date.reset()
      this.ratingRegular.reset()
      this.ratingRow.reset()
      this.value.reset()
      this.author.reset()
      this.categoryBg.reset()
      this.category.reset()
      this.pagesBg.reset()
      this.pages.reset()
      this.favorite.reset()
      this.language.reset()
      this.title.reset()
      for (const u of this.titleRuns) u.reset()
      for (const u of this.tags) u.reset()
    }
    if (restBox) {
      this.applyRest(restBox, this.hasSelected, this.cardBgResource)
    }
  }
}
