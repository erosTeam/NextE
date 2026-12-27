import { ContentSidePadding, CutoutRect, viewportFromArea } from '../utils/ContentCutout'
import { common } from '@kit.AbilityKit'
import { FrameCallback } from '@kit.ArkUI'
import { ThemeConstants } from '../theme/ThemeConstants'
import { PullRefresh, PullRefreshController } from './PullRefresh'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { connectListMode, ListMode, ListModeState } from '../state/ListModeState'
import { ListModeSettings } from '../settings/ListModeSettings'
import { galleryWaterfallColumnCount, clampColumnWidth } from '../utils/GalleryColumns'
import { LoadingFooter } from './LoadingFooter'
import { isUserScrollSource } from '../utils/ScrollUserInput'
import { GalleryListReorderState } from '../state/GalleryListReorderState'
import {
  GalleryPinchColumnRequest,
  runGalleryPinchColumnChange,
} from '../state/GalleryLayoutMotion'
import {
  capturePinchAnchor,
  applyPinchAnchor,
  isPinchAnchorMeasurable,
  pinchCoverRect,
  PinchAnchorState,
  PinchRect,
} from '../state/PinchColumnAnchor'

// Bounded wait for the post-column-change frame poll: ~0.5s at 60fps. Only a safety cap; the pass
// normally ends on the first frame where the anchor's box is measurable and the dy is stable.
const PINCH_ANCHOR_MAX_FRAMES: number = 32

// Koma extension (SourceMangaGrid.motionRows): during a container-swap motion the incoming grid
// keeps extra preloaded rows mounted (and displayable) so every previously visible work can hand
// off from its old geometry. Outside GalleryListBody (no state) nothing is changed.
class GridMotionCacheModifier implements AttributeModifier<GridAttribute> {
  private readonly state: GalleryListReorderState | undefined
  private readonly columnsFn: () => number
  private readonly minCachedRows: number

  constructor(state: GalleryListReorderState | undefined, columnsFn: () => number, minCachedRows: number = 0) {
    this.state = state
    this.columnsFn = columnsFn
    this.minCachedRows = minCachedRows
  }

  applyNormalAttribute(node: GridAttribute): void {
    if (this.state === undefined && this.minCachedRows <= 0) return
    const held: number = this.state !== undefined ? this.state.heldItems : 0
    if (held > 0) {
      const cols: number = Math.max(1, this.columnsFn())
      node.cachedCount(Math.max(this.minCachedRows, 3, Math.ceil(held / cols)), true)
    } else if (this.minCachedRows > 0) {
      node.cachedCount(this.minCachedRows, true)
    } else {
      node.cachedCount(3, false)
    }
  }
}

class PinchAnchorFrame extends FrameCallback {
  private readonly run: () => void

  constructor(run: () => void) {
    super()
    this.run = run
  }

  onFrame(_frameTimeInNano: number): void {
    this.run()
  }

  onIdle(_timeLeftInNano: number): void {}
}

/**
 * Grid sibling of PullRefreshListScaffold: a responsive Grid inside the same generic PullRefresh.
 * Top/bottom immersive chrome space is modeled as real full-row GridItems instead of Grid padding or
 * non-content scroll offsets. HDS title-bar auto-hide binds to the same Scroller, so the reserve must
 * be normal scroll content that contributes to the first scroll gesture.
 */
@ComponentV2
export struct PullRefreshGridScaffold {
  @BuilderParam content: () => void;
  layout: LayoutSafeAreaState = connectLayoutSafeArea();
  @Param scroller: Scroller = new Scroller();
  // Fixed fallback column count, used only when minColumnWidth <= 0 (no responsive sizing requested).
  @Param columns: number = 2;
  // When > 0, the column count is DERIVED responsively from the measured content width and this
  // minimum comfortable column width (vp) — eros_fe max-cross-axis-extent model — instead of `columns`.
  @Param minColumnWidth: number = 0;
  // When set to a grid-like ListMode key, two-finger pinch adjusts that
  // mode's stored column width (and the scaffold renders that override). Empty = pinch disabled.
  @Param pinchModeKey: string = '';
  // Koma extension hold for the container-swap motion (GalleryListBody only).
  @Param reorderMotion?: GalleryListReorderState = undefined;
  // Non-empty only when this scaffold belongs to the active list body that owns the shared Koma
  // layout-motion controller; pinch column changes then run through that same controller as the menu.
  @Param pinchMotionOwnerKey: string = '';
  listMode: ListModeState = connectListMode();
  // Pinch = ONE proportional notch per gesture (commit once). Stores the raw scaled width — never snapped
  // to a column boundary, so it adapts across screen sizes. pinchStartCols only gates the toast.
  private pinchStartW: number = 0;
  private pinchStartRawOverride: number = 0;
  private pinchStartCols: number = 0;
  private pinchCommitted: boolean = false;
  private pinchAnchor: PinchAnchorState = new PinchAnchorState();
  private pinchAnchorToken: number = 0;
  private pinchAnchorTries: number = 0;
  private pinchAnchorLastDy: number = NaN;
  private pinchAnchorMoreColumns: boolean = false;
  private pinchAnchorCentered: boolean = false;
  // Last corrected work (Koma LibraryGridMotion.previous): a reverse pinch that lands on the same
  // work while it is still at the same row reuses this anchor instead of picking a different card.
  private pinchPreviousId: string = '';
  private pinchPreviousX: number = NaN;
  private pinchPreviousTop: number = NaN;
  // The x (vp, scroller-relative) the current anchor was captured at (Koma |previous.x - x| < gap).
  private pinchCaptureX: number = NaN;
  @Local measuredWidth: number = 0;
  @Param gap: number = ThemeConstants.SPACE_SM;
  @Param horizontalPadding: number = ThemeConstants.SPACE_MD;
  @Param bottomPadding: number = ThemeConstants.SPACE_XL;
  // Extra top inset above the status-bar + title-bar reserve (e.g. a pinned title-bar bottomBuilder).
  @Param topPadding: number = 0;
  @Param itemCount: number = 0;
  @Param nearEndThreshold: number = 0;
  @Param showFooter: boolean = false;
  @Param footerIsLoading: boolean = false;
  @Param footerHasMore: boolean = true;
  @Param footerIsError: boolean = false;
  // Defaults to ArkUI's API 18+ vertical behavior. Wide gallery detail passes an explicit owner gate.
  @Param backToTop: boolean = true;
  @Param controller: PullRefreshController = new PullRefreshController();
  @Local scrollEnabled: boolean = true;
  @Event onRefresh?: () => Promise<void>;
  @Event onBottomRefresh?: () => Promise<void>;
  @Event canStartBottomRefresh?: () => boolean;
  @Event onReachEnd?: () => void;
  @Event onNearEnd?: () => void;
  @Event onFooterRetry?: () => void;
  @Event onScrollIndex?: (start: number, end: number) => void;
  @Event onDidScroll?: (offset: number, state: ScrollState) => void;
  @Event onUserScroll?: () => void;
  // Pinch column-change anchor: map between gallery index and stable item id (the list body owns the data).
  @Event itemIdAt?: (index: number) => string;
  @Event indexOfItemId?: (id: string) => number;
  // Cover-part w/h ratio at a gallery index (the part the fingers press on). Grid cards always crop
  // the cover into GALLERY_GRID_COVER_RATIO; the callback lets the list body declare that explicitly.
  @Event coverRatioAt?: (index: number) => number;
  @Event onBeforePinchColumnChange?: (nextCols?: number, nextMinWidth?: number, gridWidth?: number) => void;
  @Event onAfterPinchColumnChange?: () => void;
  @Event onGridWidthMeasured?: (width: number) => void;
  @Event onPinchCancel?: () => void;

  @Local private nativeSpringEdges: number = EffectEdge.START | EffectEdge.END

  @Local private contentViewport: CutoutRect | undefined = undefined
  @Param floatingBottomClearance: number = 0

  private contentSides(): ContentSidePadding {
    return this.contentViewport ? this.layout.sidePadding(this.horizontalPadding, this.contentViewport,
      true, this.floatingBottomClearance) : { left: this.horizontalPadding, right: this.horizontalPadding }
  }

  build() {
    PullRefresh({
      scroller: this.scroller,
      controller: this.controller,
      indicatorTop:
        this.layout.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT / 2 + this.topPadding,
      bottomIndicatorBottom: this.layout.bottomAvoidHeight + this.bottomPadding,
      onRefresh: async () => {
        if (this.onRefresh) {
          await this.onRefresh()
        }
      },
      onBottomRefresh: async () => {
        if (this.onBottomRefresh) {
          await this.onBottomRefresh()
        }
      },
      canStartBottomRefresh: () => {
        if (this.canStartBottomRefresh) {
          return this.canStartBottomRefresh()
        }
        return false
      },
      onScrollEnableChange: (enabled: boolean) => {
        this.scrollEnabled = enabled
      },
      onNativeSpringEdgesChange: (edges: number) => {
        this.nativeSpringEdges = edges
      },
    }) {
      Grid(this.scroller, this.gridLayoutOptions()) {
        this.TopSpacer()
        this.content()
        this.BottomSpacer()
      }
      .columnsTemplate(this.columnsTemplate())
      .attributeModifier(new GridMotionCacheModifier(
        this.reorderMotion,
        (): number => this.currentColumns(),
        this.pinchModeKey === ListMode.THUMBNAIL_GRID ? 12 : 0,
      ))
      .columnsGap(this.gap)
      .rowsGap(this.gap)
      .enableScrollInteraction(this.scrollEnabled)
      .backToTop(this.backToTop)
      .scrollBar(BarState.Off)
      .width('100%')
      .height('100%')
      .padding(this.contentSides())
      .edgeEffect(this.nativeSpringEdges === 0 ? EdgeEffect.None : EdgeEffect.Spring, {
        alwaysEnabled: true,
        effectEdge: this.nativeSpringEdges || EffectEdge.END,
      })
      .clip(false)
      // Two-finger pinch continuously scales the column width (fingers:2 leaves single-finger scroll
      // untouched). Spread → bigger cards; pinch → smaller. The exact width is stored on release.
      .gesture(
        PinchGesture({ fingers: 2 })
          .onActionStart((event: GestureEvent) => {
            this.pinchStartRawOverride = this.pinchModeKey.length > 0
              ? this.listMode.overrideWidthFor(this.pinchModeKey)
              : 0
            this.pinchStartW = this.effectiveMinWidth()
            this.pinchStartCols = this.currentColumns()
            this.pinchCommitted = false
            this.capturePinch(event.pinchCenterX, event.pinchCenterY)
          })
          .onActionUpdate((event: GestureEvent) => {
            this.applyPinch(event.scale)
          })
          .onActionEnd(() => {
            if (this.pinchModeKey.length > 0) {
              ListModeSettings.setColumnWidth(this.ctx(), this.pinchModeKey, this.effectiveMinWidth())
            }
            this.pinchCommitted = false
          })
          .onActionCancel(() => {
            if (this.pinchModeKey.length > 0) {
              this.listMode.setWidthFor(this.pinchModeKey, this.pinchStartRawOverride)
            }
            if (this.onPinchCancel) {
              this.onPinchCancel()
            }
            this.pinchCommitted = false
          }),
      )
      .onAreaChange((_oldValue: Area, newValue: Area) => {
        this.contentViewport = viewportFromArea(newValue)
        const parsed: number = Number.parseFloat(`${newValue.width}`)
        this.measuredWidth = parsed > 0 ? parsed : 0
        if (this.onGridWidthMeasured && this.measuredWidth > 0) {
          this.onGridWidthMeasured(this.measuredWidth)
        }
      })
      .onReachEnd(() => {
        if (this.onReachEnd) {
          this.onReachEnd()
        }
      })
      .onDidScroll((_scrollOffset: number, scrollState: ScrollState) => {
        if (this.onDidScroll) {
          this.onDidScroll(this.scroller.currentOffset().yOffset, scrollState)
        }
      })
      .onWillScroll((_scrollOffset: number, _scrollState: ScrollState, source: ScrollSource) => {
        if (this.onUserScroll && isUserScrollSource(source)) {
          this.onUserScroll()
        }
      })
      .onScrollIndex((start: number, end: number) => {
        const adjustedStart: number = this.galleryIndex(start)
        const adjustedEnd: number = this.galleryIndex(end)
        if (this.onScrollIndex) {
          this.onScrollIndex(adjustedStart, adjustedEnd)
        }
        if (this.onDidScroll) {
          this.onDidScroll(this.scroller.currentOffset().yOffset, ScrollState.Scroll)
        }
        this.maybeLoadNearEnd(adjustedEnd)
      })
    }
  }

  private columnsTemplate(): string {
    const width: number = this.effectiveMinWidth()
    if (width > 0) {
      return `repeat(auto-fit, ${width}vp)`
    }
    const cols: number = this.columns
    const parts: string[] = []
    for (let i = 0; i < cols; i++) {
      parts.push('1fr')
    }
    return parts.join(' ')
  }

  // Pinch/slider override (when pinchModeKey set) wins over the base minColumnWidth param.
  private effectiveMinWidth(): number {
    if (this.pinchModeKey.length > 0) {
      const override: number = this.listMode.overrideWidthFor(this.pinchModeKey)
      if (override > 0) {
        return override
      }
    }
    return this.minColumnWidth
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private currentColumns(): number {
    return galleryWaterfallColumnCount(
      this.measuredWidth,
      this.effectiveMinWidth(),
      this.gap,
      (this.contentSides().left + this.contentSides().right) / 2,
    )
  }

  // Pinch IS the slider for minColumnWidth: width tracks the gesture continuously. The only constraint is
  // that one gesture may cross at most one column boundary — the instant the column count changes we lock
  // (pinchCommitted) so a single pinch can't skip from 3 to 5. The stored width is the organic value where
  // the gesture landed, never a snapped/computed boundary. Column count is read only to lock + toast.
  private applyPinch(scale: number): void {
    if (this.pinchModeKey.length === 0 || this.measuredWidth <= 0) {
      return
    }
    const next: number = clampColumnWidth(this.pinchStartW * scale)
    const cols: number = galleryWaterfallColumnCount(
      this.measuredWidth,
      next,
      this.gap,
      (this.contentSides().left + this.contentSides().right) / 2,
    )
    if (this.pinchCommitted) {
      // One gesture may cross at most one column boundary; later updates stay ignored.
      return
    }
    if (cols !== this.pinchStartCols) {
      this.pinchCommitted = true
      if (this.onBeforePinchColumnChange) {
        this.onBeforePinchColumnChange(cols, next, this.measuredWidth)
      }
      // Actual cross-column pinch shares the menu's Koma motion controller (capture -> apply ->
      // single anchor correction -> plan/play). The pre-threshold width updates above stay direct
      // so the grid follows the fingers before the threshold; pages without a bound controller
      // keep the local anchor-correction fallback.
      if (!this.runSharedPinchColumnChange(next, cols > this.pinchStartCols)) {
        this.listMode.setWidthFor(this.pinchModeKey, next)
        this.beginPinchAnchorCorrection(cols > this.pinchStartCols)
      }
      if (this.onAfterPinchColumnChange) {
        this.onAfterPinchColumnChange()
      }
      this.getUIContext()
        .getPromptAction()
        .showToast({
          message:
            cols > this.pinchStartCols
              ? $r('app.string.column_density_more')
              : $r('app.string.column_density_fewer'),
          duration: 800,
        })
    } else {
      this.listMode.setWidthFor(this.pinchModeKey, next)
    }
  }

  private runSharedPinchColumnChange(next: number, moreColumns: boolean): boolean {
    if (this.pinchMotionOwnerKey.length === 0) {
      return false
    }
    const anchor: PinchAnchorState = this.pinchAnchor
    const raw: number = anchor.id.length > 0 ? this.rawIndexOfId(anchor.id) : -1
    const anchorIndex: number = raw >= 1 ? raw - 1 : -1
    const request = new GalleryPinchColumnRequest(
      anchor.id,
      anchor.fraction,
      anchor.y,
      anchor.topGuard || !anchor.valid,
      anchorIndex,
      moreColumns,
      (id: string): PinchRect | undefined => {
        const index: number = this.rawIndexOfId(id)
        return index >= 0 ? this.rectOfRaw(index) : undefined
      },
      (id: string): void => {
        const index: number = this.rawIndexOfId(id)
        if (index >= 0) {
          this.centerPinchAnchor(index)
        }
      },
      (id: string, targetTop: number, _appliedDy: number): void => {
        // Koma's previous anchor keeps the corrected target top so a reverse pinch reuses it.
        this.pinchPreviousId = id
        this.pinchPreviousX = this.pinchCaptureX
        this.pinchPreviousTop = targetTop
      },
      this.pinchAnchor.height,
    )
    return runGalleryPinchColumnChange((): void => {
      this.listMode.setWidthFor(this.pinchModeKey, next)
    }, request, this.pinchMotionOwnerKey)
  }

  // Record the work under the pinch center (stable id + vertical fraction inside its box).
  private capturePinch(x: number, y: number): void {
    const itemId: ((index: number) => string) | undefined = this.itemIdAt
    if (itemId === undefined) {
      return
    }
    const idAt = (raw: number): string => {
      if (raw <= 0 || raw > this.itemCount) {
        return ''
      }
      return itemId(this.galleryIndex(raw))
    }
    const rectOf = (raw: number): PinchRect | undefined => this.rectOfRaw(raw)
    const reused: PinchAnchorState | undefined = this.reuseReverseAnchor(x, y, idAt, rectOf)
    if (reused !== undefined) {
      this.pinchAnchor = reused
    } else {
      this.pinchPreviousId = ''
      this.pinchPreviousX = NaN
      this.pinchPreviousTop = NaN
      this.pinchAnchor = capturePinchAnchor(x, y,
        (px: number, py: number): number => {
          try {
            return this.scroller.getItemIndex(px, py)
          } catch (_error) {
            return -1
          }
        }, rectOf, idAt, this.isAtTop())
    }
    this.pinchCaptureX = x
  }

  // Reverse-pinch anchor reuse (Koma anchorAt): when a pinch (or the fingers reversing direction)
  // lands again on the same work that was just corrected, and that work is still under the same
  // vertical position, keep its identity instead of picking a different card.
  private reuseReverseAnchor(x: number, y: number, idAt: (raw: number) => string,
    rectOf: (raw: number) => PinchRect | undefined): PinchAnchorState | undefined {
    if (this.pinchPreviousId.length === 0 || Number.isNaN(this.pinchPreviousTop)) {
      return undefined
    }
    // Koma anchorAt: only when the reverse gesture lands near the same column (within one gap).
    if (!Number.isNaN(this.pinchPreviousX) && this.pinchPreviousX > 0 &&
      Math.abs(x - this.pinchPreviousX) >= this.gap) {
      return undefined
    }
    const raw: number = this.rawIndexOfId(this.pinchPreviousId)
    if (raw < 0) {
      return undefined
    }
    const rect: PinchRect | undefined = rectOf(raw)
    if (rect === undefined || rect.height <= 0) {
      return undefined
    }
    const sameWork: boolean = idAt(raw) === this.pinchPreviousId
    const sameRow: boolean = Math.abs(rect.y - this.pinchPreviousTop) < 1
    const underFinger: boolean = y >= rect.y && y < rect.y + rect.height
    if (!sameWork || !sameRow || !underFinger) {
      return undefined
    }
    const anchor: PinchAnchorState = new PinchAnchorState()
    anchor.id = this.pinchPreviousId
    anchor.fraction = (y - rect.y) / rect.height
    anchor.height = rect.height
    anchor.y = y
    anchor.valid = true
    return anchor
  }

  // Top guard (Koma anchorAt): at the very top there is no scroll room above, so a pinch is never
  // corrected there.
  private isAtTop(): boolean {
    try {
      return this.scroller.currentOffset().yOffset <= 0.25
    } catch (_error) {
      return true
    }
  }

  private rawIndexOfId(id: string): number {
    const indexOf: ((id: string) => number) | undefined = this.indexOfItemId
    if (indexOf === undefined) {
      return -1
    }
    const galleryIndex: number = indexOf(id)
    if (galleryIndex < 0 || galleryIndex >= this.itemCount) {
      return -1
    }
    return galleryIndex + 1
  }

  private coverRatioFor(raw: number): number {
    const ratio: number | undefined = this.coverRatioAt !== undefined
      ? this.coverRatioAt(this.galleryIndex(raw))
      : undefined
    if (ratio !== undefined && ratio > 0) {
      return ratio
    }
    return ThemeConstants.GALLERY_GRID_COVER_RATIO
  }

  // The anchor rect is the COVER PART (cover image box), not the whole item box: the grid item adds
  // a fixed-height info block under the cover, so a whole-item fraction would slide the cover
  // content under the fingers after the column change (measured 32-43px before this fix).
  private rectOfRaw(raw: number): PinchRect | undefined {
    try {
      const item: RectResult | undefined = this.scroller.getItemRect(raw) as RectResult | undefined
      if (item === undefined || item === null) {
        return undefined
      }
      const cover: PinchRect | undefined = pinchCoverRect({ y: item.y, width: item.width }, this.coverRatioFor(raw))
      return cover !== undefined ? cover : { y: item.y, height: item.height }
    } catch (_error) {
      return undefined
    }
  }

  // Koma centerWork: scroll the anchored work back into the new layout's window by index.
  private centerPinchAnchor(raw: number): void {
    try {
      this.scroller.scrollToIndex(raw, false, ScrollAlign.CENTER)
    } catch (_error) {
      // scroller detached; the next frame retries
    }
  }

  // After the column layout changes: scroll so the anchored work keeps the same vertical fraction
  // under the same finger y. Koma's changeColumns calls scrollBy inside the same animateTo that
  // performs the column change (reading the new layout synchronously in that transaction). Here the
  // width write (setWidthFor) is a state change whose re-layout is not observable synchronously
  // from this callback, and setTimeout(0) runs before the new layout lands (run-023 applied dy=0
  // 109ms after capture; run-022 had the new width but the deferred rect read was still the old
  // layout). So poll with postFrameCallback (no fixed delay) and apply only when the anchor's
  // measured box is valid (exists in the visible layout, height > 0) and the required dy has
  // settled on two consecutive frames — the measurable proof the new column layout landed.
  private beginPinchAnchorCorrection(moreColumns: boolean): void {
    if (!this.pinchAnchor.valid || this.pinchAnchor.topGuard || this.indexOfItemId === undefined) {
      return
    }
    this.pinchAnchorToken = this.pinchAnchorToken + 1
    const token: number = this.pinchAnchorToken
    this.pinchAnchorTries = 0
    this.pinchAnchorLastDy = NaN
    this.pinchAnchorMoreColumns = moreColumns
    this.pinchAnchorCentered = false
    this.schedulePinchAnchorFrame(token)
  }

  private schedulePinchAnchorFrame(token: number): void {
    const ui: UIContext = this.getUIContext()
    ui.postFrameCallback(new PinchAnchorFrame((): void => {
      this.tryPinchAnchor(token)
    }))
  }

  private tryPinchAnchor(token: number): void {
    if (token !== this.pinchAnchorToken) {
      return
    }
    const anchor: PinchAnchorState = this.pinchAnchor
    // Top guard is decided when the gesture starts (Koma anchorAt). Do not re-test the live offset
    // here: a column change can clamp the scroll offset to the shorter new content, which would
    // silently skip the correction of an anchor that was legitimately captured mid-list.
    if (!anchor.valid || anchor.topGuard) {
      return
    }
    const raw: number = this.rawIndexOfId(anchor.id)
    if (raw < 0) {
      return
    }
    const rect: PinchRect | undefined = this.rectOfRaw(raw)
    if (!isPinchAnchorMeasurable(anchor, (id: string): number => this.rawIndexOfId(id),
      (rawIndex: number): PinchRect | undefined => this.rectOfRaw(rawIndex)) || rect === undefined) {
      // Koma changeColumns centerWork: a column change can push the anchored work out of the new
      // layout's virtual window (getItemRect then reports an empty box). Scroll to its index (centre)
      // each frame until it is measurable again; index-relative scrolling also recovers when the new
      // layout clamped the old offset (fewer rows after more columns).
      this.centerPinchAnchor(raw)
      this.pinchAnchorLastDy = NaN
      this.pinchAnchorTries = this.pinchAnchorTries + 1
      if (this.pinchAnchorTries <= PINCH_ANCHOR_MAX_FRAMES) {
        this.schedulePinchAnchorFrame(token)
      }
      return
    }
    // Koma changeColumns centerWork + follow-up transaction: once the new layout is measurable, start
    // the correction from a known centred position (independent of any offset clamp the new layout
    // did), then read the fresh rect on the next frame and scroll by the residual dy.
    if (!this.pinchAnchorCentered) {
      this.pinchAnchorCentered = true
      this.centerPinchAnchor(raw)
      this.pinchAnchorLastDy = NaN
      this.pinchAnchorTries = this.pinchAnchorTries + 1
      if (this.pinchAnchorTries <= PINCH_ANCHOR_MAX_FRAMES) {
        this.schedulePinchAnchorFrame(token)
      }
      return
    }
    const dy: number = rect.y + anchor.fraction * rect.height - anchor.y
    if (!Number.isNaN(this.pinchAnchorLastDy) && Math.abs(dy - this.pinchAnchorLastDy) <= 0.5) {
      if (Math.abs(dy) <= 0.25) {
        this.pinchAnchorToken = this.pinchAnchorToken + 1
        return
      }
      const applied: number = applyPinchAnchor(anchor,
        (id: string): number => this.rawIndexOfId(id),
        (rawIndex: number): PinchRect | undefined => this.rectOfRaw(rawIndex),
        (delta: number): void => {
          this.getUIContext().animateTo({ duration: 0 }, (): void => {
            this.scroller.scrollBy(0, delta)
          })
        })
      // Remember the corrected work + its intended new top (Koma `target.top = rect.y - dy;
      // previous = target`) so a reverse pinch on the same work reuses this anchor.
      this.pinchPreviousId = anchor.id
      this.pinchPreviousX = this.pinchCaptureX
      this.pinchPreviousTop = rect.y - applied
      this.pinchAnchorToken = this.pinchAnchorToken + 1
      return
    }
    this.pinchAnchorLastDy = dy
    this.pinchAnchorTries = this.pinchAnchorTries + 1
    if (this.pinchAnchorTries <= PINCH_ANCHOR_MAX_FRAMES) {
      this.schedulePinchAnchorFrame(token)
    }
  }

  private gridLayoutOptions(): GridLayoutOptions {
    return {
      regularSize: [1, 1],
      // The spacer items live at index 0 and itemCount + 1. Leaving onGetIrregularSizeByIndex unset
      // makes each irregular item span one full row in a vertical Grid, preserving native auto-fit
      // column sizing without calculating the current column count.
      irregularIndexes: [0, this.itemCount + 1],
    }
  }

  @Builder
  private TopSpacer() {
    GridItem() {
      Column() {
        Blank().height(this.topSpacerHeight())
      }
      .width('100%')
    }
    .clip(false)
  }

  @Builder
  private BottomSpacer() {
    GridItem() {
      Column() {
        if (this.showFooter) {
          LoadingFooter({
            isLoading: this.footerIsLoading,
            hasMore: this.footerHasMore,
            isError: this.footerIsError,
            onRetry: () => {
              if (this.onFooterRetry) {
                this.onFooterRetry()
              }
            },
          })
        }
        Blank().height(this.bottomSpacerHeight())
      }
      .width('100%')
    }
    .onAppear(() => {
      this.maybeLoadOnTailAppear()
    })
    .clip(false)
  }

  private topSpacerHeight(): number {
    return this.layout.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT + this.topPadding
  }

  private bottomSpacerHeight(): number {
    return this.layout.bottomAvoidHeight + this.bottomPadding
  }

  private galleryIndex(rawIndex: number): number {
    const index: number = rawIndex - 1
    if (index < 0) {
      return 0
    }
    if (this.itemCount > 0 && index >= this.itemCount) {
      return this.itemCount - 1
    }
    return index
  }

  private maybeLoadNearEnd(end: number): void {
    if (this.itemCount <= 0 || this.nearEndThreshold <= 0) {
      return
    }
    if (end < this.itemCount - 1 - this.nearEndThreshold) {
      return
    }
    if (this.canStartBottomRefresh && !this.canStartBottomRefresh()) {
      return
    }
    if (this.onNearEnd) {
      this.onNearEnd()
      return
    }
    if (this.onReachEnd) {
      this.onReachEnd()
    }
  }

  private maybeLoadOnTailAppear(): void {
    if (this.itemCount <= 0) {
      return
    }
    if (this.canStartBottomRefresh && !this.canStartBottomRefresh()) {
      return
    }
    if (this.onNearEnd) {
      this.onNearEnd()
      return
    }
    if (this.onReachEnd) {
      this.onReachEnd()
    }
  }
}
