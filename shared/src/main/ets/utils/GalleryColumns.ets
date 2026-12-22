import { ThemeConstants } from '../theme/ThemeConstants'

/**
 * Single source of truth for the gallery WaterFlow column count, shared by PullRefreshWaterFlowScaffold
 * and the settings-page live preview so the preview can never drift from what the list actually renders.
 * (The Grid path uses native `repeat(auto-fit, <minW>vp)` and derives its own count, so the preview
 * mirrors it by using the identical Grid template rather than re-deriving an integer here.)
 */
export function galleryWaterfallColumnCount(
  measuredWidth: number,
  minWidth: number,
  gap: number,
  horizontalPadding: number,
): number {
  if (measuredWidth <= 0) {
    return 2
  }
  const contentWidth: number = Math.max(minWidth, measuredWidth - horizontalPadding * 2)
  const count: number = Math.floor((contentWidth + gap) / (minWidth + gap))
  return Math.max(1, count)
}

/** Clamp a pinch/slider column min-width to the supported range. */
export function clampColumnWidth(width: number): number {
  return Math.min(
    ThemeConstants.GALLERY_COL_MIN_W_CEIL,
    Math.max(ThemeConstants.GALLERY_COL_MIN_W_FLOOR, width),
  )
}


/**
 * Clamped cover w/h ratio used by the cover-first cards that crop into a bounded landscape/portrait
 * window (regular waterfall, cover wall, grid). Shared by the cards (which lay out the cover box)
 * and the pinch-anchor geometry (which needs the same cover-part height to keep the cover content
 * under the fingers across a column change) — one source of truth, never re-derived separately.
 */
export const GALLERY_COVER_RATIO_MIN: number = 0.5
export const GALLERY_COVER_RATIO_MAX: number = 1.35

export function galleryClampedCoverRatio(imgWidth: number, imgHeight: number): number {
  if (imgWidth <= 0 || imgHeight <= 0) {
    return ThemeConstants.GALLERY_GRID_COVER_RATIO
  }
  const ratio: number = imgWidth / imgHeight
  if (ratio < GALLERY_COVER_RATIO_MIN) {
    return GALLERY_COVER_RATIO_MIN
  }
  if (ratio > GALLERY_COVER_RATIO_MAX) {
    return GALLERY_COVER_RATIO_MAX
  }
  return ratio
}

/** Unclamped source w/h ratio used by the compact waterfall card (falls back to the grid ratio). */
export function galleryCompactCoverRatio(imgWidth: number, imgHeight: number): number {
  if (imgWidth <= 0 || imgHeight <= 0) {
    return ThemeConstants.GALLERY_GRID_COVER_RATIO
  }
  return imgWidth / imgHeight
}
