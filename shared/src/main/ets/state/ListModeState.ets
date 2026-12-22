import { AppStorageV2 } from '@kit.ArkUI'

/** Gallery-list render modes (eros_fe ListModeEnum). */
export enum ListMode {
  LIST = 'list', // medium rows
  SIMPLE_LIST = 'simpleList', // compact rows
  GRID = 'grid',
  WATERFALL = 'waterfall',
  WATERFALL_COMPACT = 'waterfallCompact',
  COVER_WALL = 'coverWall',
  THUMBNAIL_GRID = 'thumbnailGrid',
}

// Only the six gallery menu modes share a scroll and keyed image. Reader
// thumbnail grids have a separate density setting and a separate host.
export function isGalleryFeedMode(mode: string): boolean {
  return mode === ListMode.LIST || mode === ListMode.SIMPLE_LIST || mode === ListMode.GRID ||
    mode === ListMode.WATERFALL || mode === ListMode.WATERFALL_COMPACT || mode === ListMode.COVER_WALL
}

export function isFeedRow(mode: string): boolean {
  return mode === ListMode.LIST || mode === ListMode.SIMPLE_LIST
}

export function isFeedOverlay(mode: string): boolean {
  return mode === ListMode.WATERFALL_COMPACT || mode === ListMode.COVER_WALL
}

/**
 * Reactive gallery-list view mode. Restored from preferences (ListModeSettings) at startup;
 * the list scaffold reads it to switch between List / Grid / WaterFlow renderers.
 *
 * `fixedHeight` is the orthogonal eros_fe `fixedHeightOfListItems` axis (only meaningful in LIST mode):
 * true → every list row is pinned to one portrait-cover height (uniform rhythm; title/tags clip to fit
 * above a foot-anchored meta block); false → the row grows with its content (adaptive). Default TRUE to
 * match eros_fe, whose `_fixedHeightOfListItems` defaults to true (fixed rows are the out-of-box look).
 */
@ObservedV2
export class ListModeState {
  @Trace mode: string = ListMode.LIST
  @Trace fixedHeight: boolean = true
  // Bumped only when a layout change is committed (view mode / fixed-row height / column width
  // release from a pinch or slider). The gallery list reads this to move the same survivors from
  // their old position to the new one; it is not bumped for the in-progress pinch ticks.
  @Trace layoutRevision: number = 0

  /** Mark a committed layout change for the reorder motion consumer. */
  commitLayoutRevision(): void {
    this.layoutRevision = this.layoutRevision + 1
  }
  // Per-mode minimum column width (vp) override for grid-like surfaces, set by the pinch
  // gesture / settings slider. 0 = use the built-in base width (ThemeConstants.GALLERY_*_MIN_W).
  // Width (not column count) is stored so column count stays a derived value — auto-adapts to
  // foldable / orientation width changes instead of fixing a count that would crowd or strand cells.
  @Trace gridColW: number = 0
  @Trace waterfallColW: number = 0
  @Trace waterfallCompactColW: number = 0
  @Trace coverWallColW: number = 0
  @Trace thumbnailColW: number = 0

  /** Override width for a grid-like mode, or 0 when none is set. */
  overrideWidthFor(mode: string): number {
    if (mode === ListMode.GRID) {
      return this.gridColW
    }
    if (mode === ListMode.WATERFALL) {
      return this.waterfallColW
    }
    if (mode === ListMode.WATERFALL_COMPACT) {
      return this.waterfallCompactColW
    }
    if (mode === ListMode.COVER_WALL) {
      return this.coverWallColW
    }
    if (mode === ListMode.THUMBNAIL_GRID) {
      return this.thumbnailColW
    }
    return 0
  }

  /** Live (in-memory) width set used during a pinch drag; ListModeSettings persists on release. */
  setWidthFor(mode: string, width: number): void {
    if (mode === ListMode.GRID) {
      this.gridColW = width
    } else if (mode === ListMode.WATERFALL) {
      this.waterfallColW = width
    } else if (mode === ListMode.WATERFALL_COMPACT) {
      this.waterfallCompactColW = width
    } else if (mode === ListMode.COVER_WALL) {
      this.coverWallColW = width
    } else if (mode === ListMode.THUMBNAIL_GRID) {
      this.thumbnailColW = width
    }
  }
}

const LIST_MODE_KEY: string = 'v2_listMode'

export function connectListMode(): ListModeState {
  return AppStorageV2.connect(ListModeState, LIST_MODE_KEY, () => new ListModeState())!
}
