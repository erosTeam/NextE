/**
 * Two-finger pinch column change anchor (waterfall / grid scaffolds).
 *
 * When a pinch crosses a column boundary the list re-lays every item; without correction the work
 * under the fingers jumps to a different row. Koma anchors on the work under the pinch center
 * (`anchorAt` + `changeColumns`): record that work's stable id and its vertical fraction inside
 * its own box, then after the new column layout lands scroll so the same work's same relative
 * point is again under the same finger y. A reverse pinch re-uses the same anchor; releasing the
 * fingers does not apply a second correction (the stored column width is the only commit).
 *
 * The "own box" the fingers actually press on is the COVER PART (the cover image box), never the
 * whole item box (cover + fixed-height title/meta text): a column change scales the cover with the
 * column width while the text/meta block keeps its height, so preserving a fraction of the whole
 * item box would still slide the cover content under the fingers (grid: 32-43px; waterfall: up to
 * ~100px). The scaffolds therefore pass the cover-part rect (item top + width / cover ratio) to
 * these helpers and the fraction is the finger position inside the cover part.
 *
 * This is the pure-bookkeeping side of that rule; the scaffolds read item rects from the native
 * Scroller (`getItemIndex` / `getItemRect`, component-relative vp) and call these helpers.
 * The helper stays pure: the scaffold decides WHEN the new layout has landed via the measured
 * item box (see `isPinchAnchorSettled`) rather than a fixed delay.
 */

/** One item box relative to the scroll component, vp. */
export interface PinchRect {
  y: number
  height: number
}

/** The measured item box (top + width) the cover part is derived from, vp. */
export interface PinchItemBox {
  y: number
  width: number
}

/**
 * The cover-part rect of a measured item: the card cover is full-width and keeps a fixed w/h ratio,
 * so its height is itemWidth / coverRatio. Returns undefined when the item has no measurable width
 * or the cover ratio is unknown (caller then falls back to the whole item box).
 */
export function pinchCoverRect(item: PinchItemBox, coverRatio: number): PinchRect | undefined {
  if (!(item.width > 0) || !(coverRatio > 0)) {
    return undefined
  }
  return { y: item.y, height: item.width / coverRatio }
}

export class PinchAnchorState {
  /** Stable item id under the pinch center; empty = no anchor. */
  id: string = ''
  /** Where the pinch center was inside the item box (0 = top edge, 1 = bottom edge). */
  fraction: number = 0
  /** Measured cover height (vp) when this anchor was captured; 0 when no box was measured. */
  height: number = 0
  /** Pinch center y, relative to the scroll component, vp. */
  y: number = 0
  /** Top-guard: the list was at the top when captured; no upward correction is allowed. */
  topGuard: boolean = false
  valid: boolean = false
}

/**
 * Capture the work under the pinch center. `rawIndexOf(x, y)` returns the raw child index
 * (including the leading spacer); the caller converts it to a gallery index. `rectOf(rawIndex)`
 * returns the work's COVER PART box relative to the scroller (see pinchCoverRect). Returns an
 * invalid anchor when nothing hits or when the finger y is not inside the cover part (there is no
 * cover content under the fingers to keep in place).
 * `atTop` (the list was at its top when the gesture began) keeps the top guard: a pinch at the
 * very top is not corrected (there is no scroll room above and Koma skips it too).
 */
export function capturePinchAnchor(
  x: number,
  y: number,
  rawIndexOf: (x: number, y: number) => number,
  rectOf: (rawIndex: number) => PinchRect | undefined,
  idAt: (rawIndex: number) => string,
  atTop: boolean = false,
): PinchAnchorState {
  const anchor: PinchAnchorState = new PinchAnchorState()
  if (atTop) {
    anchor.topGuard = true
    return anchor
  }
  const raw: number = rawIndexOf(x, y)
  if (raw < 0) {
    return anchor
  }
  const rect: PinchRect | undefined = rectOf(raw)
  if (rect === undefined || rect.height <= 0) {
    return anchor
  }
  if (y < rect.y || y >= rect.y + rect.height) {
    return anchor
  }
  const id: string = idAt(raw)
  if (id.length === 0) {
    return anchor
  }
  anchor.id = id
  anchor.fraction = (y - rect.y) / rect.height
  anchor.height = rect.height
  anchor.y = y
  anchor.valid = true
  return anchor
}

/**
 * After the new column layout is applied: scroll so the anchored work's same fraction is back at
 * the anchor's y. `rawIndexOfId(id)` resolves the (possibly new) raw child index for the work;
 * `rectOf(rawIndex)` reads its fresh box. Returns the dy that was applied (0 when nothing to do).
 * A stale rect (the anchor id no longer maps to a real box, or the box has no height yet while
 * the new layout is still measuring) does nothing: the caller retries on the next settled frame.
 */
export function applyPinchAnchor(
  anchor: PinchAnchorState,
  rawIndexOfId: (id: string) => number,
  rectOf: (rawIndex: number) => PinchRect | undefined,
  scrollBy: (dy: number) => void,
): number {
  if (!anchor.valid || anchor.id.length === 0 || anchor.topGuard) {
    return 0
  }
  const raw: number = rawIndexOfId(anchor.id)
  if (raw < 0) {
    return 0
  }
  const rect: PinchRect | undefined = rectOf(raw)
  if (rect === undefined || rect.height <= 0) {
    return 0
  }
  const dy: number = rect.y + anchor.fraction * rect.height - anchor.y
  if (Math.abs(dy) <= 0.25) {
    return 0
  }
  scrollBy(dy)
  return dy
}

/**
 * Has the new column layout actually landed for this anchor? True when the anchor's work still
 * exists in the visible geometry and its box is measurable with a real height. False means the
 * viewport is mid-relayout or the work is off-screen (virtualized) — the scaffold must not treat a
 * missing/zero box as "settled" and must not apply a stale dy.
 */
export function isPinchAnchorMeasurable(
  anchor: PinchAnchorState,
  rawIndexOfId: (id: string) => number,
  rectOf: (rawIndex: number) => PinchRect | undefined,
): boolean {
  if (!anchor.valid || anchor.id.length === 0 || anchor.topGuard) {
    return false
  }
  const raw: number = rawIndexOfId(anchor.id)
  if (raw < 0) {
    return false
  }
  const rect: PinchRect | undefined = rectOf(raw)
  return rect !== undefined && rect.height > 0
}
