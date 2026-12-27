import { ContentSidePadding, CutoutRect, viewportFromArea } from '../utils/ContentCutout'
import { common } from '@kit.AbilityKit'
import { display, FrameCallback } from '@kit.ArkUI'
import { ThemeConstants } from '../theme/ThemeConstants'
import { PullRefresh, PullRefreshController } from './PullRefresh'
import {
  connectLayoutSafeArea,
  LayoutSafeAreaState,
  LayoutSafeAreaBridge,
} from '../state/LayoutSafeAreaState'
import { connectListMode, ListModeState } from '../state/ListModeState'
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

const WATER_FLOW_CACHE_ROWS: number = 2
const WATER_FLOW_MAX_CACHE_ITEMS: number = 8
// Bounded wait for the post-column-change frame poll: ~0.5s at 60fps. Only a safety cap; the pass
// normally ends on the first frame where the anchor's box is measurable and the dy is stable.
const PINCH_ANCHOR_MAX_FRAMES: number = 32

// Koma extension for WaterFlow: keep enough preloaded FlowItems mounted (and visible) during a
// container-swap motion to retain every previously visible work. Other callers are untouched.
class WaterFlowMotionCacheModifier implements AttributeModifier<WaterFlowAttribute> {
  private readonly state: GalleryListReorderState | undefined
  private readonly defaultCountFn: () => number

  constructor(state: GalleryListReorderState | undefined, defaultCountFn: () => number) {
    this.state = state
    this.defaultCountFn = defaultCountFn
  }

  applyNormalAttribute(node: WaterFlowAttribute): void {
    const held: number = this.state?.heldItems ?? 0
    if (held > 0) {
      node.cachedCount(Math.max(this.defaultCountFn(), held), true)
    } else {
      node.cachedCount(this.defaultCountFn(), false)
    }
  }
}

// UIContext.postFrameCallback needs a FrameCallback subclass (same pattern as the reader
// transition coordinator). It is passed through so the scaffold can poll frames.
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
 * WaterFlow sibling of PullRefreshGridScaffold for gallery cards: same refresh, paging, safe-area,
 * and responsive column model, but native masonry placement for variable-height cover-first cards.
 * The top reserve is real scroll content so HDS title-bar auto-hide sees the first scroll gesture;
 * the bottom reserve uses WaterFlow's native footer instead of a non-content end offset.
 */
@ComponentV2
export struct PullRefreshWaterFlowScaffold {
  @BuilderParam content: () => void;
  layout: LayoutSafeAreaState = connectLayoutSafeArea();
  @Param scroller: Scroller = new Scroller();
  @Param minColumnWidth: number = 0;
  // When set to a grid-like ListMode key (including both waterfall variants), two-finger pinch adjusts that mode's stored
  // column width (and the scaffold renders that override). Empty = pinch disabled (e.g. thumbnails grid).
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
  // Pending column-change anchor correction: bumped on every column change (so an older
  // scheduled pass is dropped) and retried frame-by-frame until the new layout is measurable.
  // Not a fixed delay: the correction is applied only when the layout has actually landed
  // (the anchor's item box exists with its new width/height and the measured dy is stable).
  private pinchAnchorToken: number = 0;
  private pinchAnchorTries: number = 0;
  private pinchAnchorLastDy: number = NaN;
  private pinchAnchorMoreColumns: boolean = false;
  // Last applied anchor (Koma LibraryGridMotion.previous): a reverse pinch can put another column
  // under the same fingers. Reuse the work only while its identity and on-screen row still match
  // the anchor that was actually corrected, so the reverse gesture does not jump to a new work.
  private pinchPreviousId: string = '';
  private pinchPreviousX: number = NaN;
  private pinchPreviousTop: number = NaN;
  // The x (vp, scroller-relative) the current anchor was captured at, so a reverse pinch can be
  // matched against the same finger column (Koma |previous.x - pinch.x| < gap).
  private pinchCaptureX: number = NaN;
  // Koma changeColumns centerWork: whether this correction pass already centred the anchored work
  private pinchAnchorCentered: boolean = false;
  @Local measuredWidth: number = 0;
  @Param gap: number = ThemeConstants.SPACE_SM;
  @Param horizontalPadding: number = ThemeConstants.SPACE_MD;
  @Param bottomPadding: number = ThemeConstants.SPACE_XL;
  @Param topPadding: number = 0;
  @Param itemCount: number = 0;
  @Param nearEndThreshold: number = 0;
  // WaterFlow rows contain a device- and pinch-dependent number of items. A row-based threshold keeps
  // paging lead time stable across portrait phones and wide tablets instead of prefetching less than one
  // row on a seven-column layout.
  @Param nearEndRows: number = 0;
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
  // Cover-part w/h ratio at a gallery index (the part the fingers press on). The list body supplies
  // the same ratio the card uses for its cover box; undefined falls back to the whole item box.
  @Event coverRatioAt?: (index: number) => number;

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
      WaterFlow({
        scroller: this.scroller,
        sections: this.waterFlowSections(),
        layoutMode: WaterFlowLayoutMode.SLIDING_WINDOW,
      }) {
        this.TopSpacer()
        this.content()
        this.BottomSpacer()
      }
      .columnsGap(this.gap)
      .rowsGap(this.gap)
      // Keep roughly two upcoming rows on narrow layouts, capped at eight cards so wide layouts do not
      // build almost twice as many off-screen cards as portrait. Reuse and cover prefetch stay independent.
      .attributeModifier(new WaterFlowMotionCacheModifier(this.reorderMotion, (): number => this.cachedItemCount()))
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
            if (this.pinchModeKey.length === 0) return
            this.pinchStartRawOverride = this.listMode.overrideWidthFor(this.pinchModeKey)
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
              ListModeSettings.setColumnWidth(
                this.ctx(),
                this.pinchModeKey,
                this.effectiveMinWidth(),
              )
            }
            this.pinchCommitted = false
          })
          .onActionCancel(() => {
            if (this.pinchModeKey.length > 0) {
              this.listMode.setWidthFor(this.pinchModeKey, this.pinchStartRawOverride)
            }
            this.pinchCommitted = false
          }),
      )
      .onAreaChange((_oldValue: Area, newValue: Area) => {
        this.contentViewport = viewportFromArea(newValue)
        const w: number = this.parseAreaWidth(newValue)
        this.measuredWidth = w
        // Warm the shared cache so the next remount can pick the correct column count on its first frame.
        if (w > 0) {
          LayoutSafeAreaBridge.publishGalleryContentWidth(w)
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

  // Recreating WaterFlowSections on cache release or a sub-threshold width tick
  // can invalidate the sliding window without a real change in section geometry.
  private sectionShape: string = ''
  private currentSections: WaterFlowSections = new WaterFlowSections()

  private waterFlowSections(): WaterFlowSections {
    const columns: number = this.contentColumnCount()
    const shape = `${this.itemCount}:${columns}:${this.gap}`
    if (shape === this.sectionShape) return this.currentSections
    const sections: WaterFlowSections = new WaterFlowSections()
    const opts: SectionOptions[] = []
    opts.push({
      itemsCount: 1,
      crossCount: 1,
      rowsGap: 0,
      columnsGap: 0,
    })
    // Avoid a zero-item content section; the empty state only needs the top and bottom spacers.
    if (this.itemCount > 0) {
      opts.push({
        itemsCount: this.itemCount,
        crossCount: columns,
        rowsGap: this.gap,
        columnsGap: this.gap,
      })
    }
    opts.push({
      itemsCount: 1,
      crossCount: 1,
      rowsGap: 0,
      columnsGap: 0,
    })
    sections.splice(0, 0, opts)
    this.currentSections = sections
    this.sectionShape = shape
    return sections
  }

  private contentColumnCount(): number {
    return galleryWaterfallColumnCount(
      this.effectiveMeasuredWidth(),
      this.effectiveMinWidth(),
      this.gap,
      (this.contentSides().left + this.contentSides().right) / 2,
    )
  }

  private cachedItemCount(): number {
    return Math.min(
      WATER_FLOW_MAX_CACHE_ITEMS,
      Math.max(1, this.contentColumnCount() * WATER_FLOW_CACHE_ROWS),
    )
  }

  // Width to derive the column count from on the FIRST frame, before onAreaChange has measured this
  // component. Prefer the real measurement; before that the shared cached gallery width (precise, kept
  // fresh / invalidated on fold by EntryAbility); last resort the live screen width — anything but the
  // fixed 2-column default the pure helper falls back to when handed 0.
  private effectiveMeasuredWidth(): number {
    if (this.measuredWidth > 0) {
      return this.measuredWidth
    }
    if (this.layout.galleryContentWidth > 0) {
      return this.layout.galleryContentWidth
    }
    return this.screenWidthFallback()
  }

  private screenWidthFallback(): number {
    try {
      return this.getUIContext().px2vp(display.getDefaultDisplaySync().width)
    } catch (_error) {
      return 0
    }
  }

  // Pinch/slider override (when pinchModeKey set) wins over the base minColumnWidth param.
  private effectiveMinWidth(): number {
    if (this.pinchModeKey.length > 0) {
      const override: number = this.listMode.overrideWidthFor(this.pinchModeKey)
      if (override > 0) {
        return override
      }
    }
    return this.minColumnWidth > 0 ? this.minColumnWidth : ThemeConstants.GALLERY_WATERFALL_MIN_W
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
      // Actual cross-column pinch shares the menu's Koma motion controller (capture -> apply ->
      // single anchor correction -> plan/play). The pre-threshold width updates above stay direct
      // so the grid follows the fingers before the threshold; pages without a bound controller
      // keep the local anchor-correction fallback.
      if (!this.runSharedPinchColumnChange(next, cols > this.pinchStartCols)) {
        this.listMode.setWidthFor(this.pinchModeKey, next)
        this.beginPinchAnchorCorrection(cols > this.pinchStartCols)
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
  // vertical position, keep its identity instead of picking a different card. Returns undefined to
  // fall back to a fresh capture.
  private reuseReverseAnchor(x: number, y: number, idAt: (raw: number) => string,
    rectOf: (raw: number) => PinchRect | undefined): PinchAnchorState | undefined {
    if (this.pinchPreviousId.length === 0 || Number.isNaN(this.pinchPreviousTop)) {
      return undefined
    }
    // Koma anchorAt: reuse the corrected work only when the reverse gesture lands near the same
    // x (within one column gap); a pinch elsewhere must capture whatever is under the fingers.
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
    this.pinchPreviousX = x
    return anchor
  }

  // Top guard (Koma anchorAt): at the very top there is no scroll room above, so a pinch is never
  // corrected there. Read the live offset at gesture start (and again at apply time, in case a
  // scroll began while the layout was settling).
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
    if (this.coverRatioAt === undefined) {
      return 0
    }
    const ratio: number = this.coverRatioAt(this.galleryIndex(raw))
    return ratio > 0 ? ratio : 0
  }

  // The anchor rect is the COVER PART (cover image box), not the whole item box: the card adds a
  // variable-height info block under the cover, so a whole-item fraction slides the cover content
  // under the fingers after the column change (measured up to ~100px in the r12 recording). When
  // the caller supplies no cover ratio, keep the legacy whole-item box.
  private rectOfRaw(raw: number): PinchRect | undefined {
    try {
      const item: RectResult | undefined = this.scroller.getItemRect(raw) as RectResult | undefined
      if (item === undefined || item === null) {
        return undefined
      }
      const ratio: number = this.coverRatioFor(raw)
      const cover: PinchRect | undefined = pinchCoverRect({ y: item.y, width: item.width }, ratio)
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
  // performs the column change, reading the new layout synchronously in that transaction. Here
  // the width write (setWidthFor) is a state change; its re-layout is not observable synchronously
  // from this callback. So instead of a fixed delay (setTimeout(0) ran before the layout landed:
  // run-023 applied dy=0 109ms after capture; run-022 already had the new width but the rect read
  // inside the deferred tick was still the old layout and the correction was a no-op), we poll
  // frame-by-frame with postFrameCallback and apply only when the anchor's measured box is valid
  // (exists in the visible layout, height > 0) and the required dy has settled to the same value
  // on two consecutive frames — that is the measurable proof that the new column layout landed.
  // The pass is abandoned after PINCH_ANCHOR_MAX_FRAMES without a valid layout.
  // `moreColumns` records the direction of this column change. Only a forward (spread -> more
  // columns) or reverse (close -> fewer columns) pinch is relevant; the direction is logged so a
  // trial can tell a "reversed pinch puts another column under the same fingers" case apart from
  // a forward pinch. The anchor is reused only while its work is still under the finger y.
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
    // Not measurable yet (new layout still measuring / item virtualized): try again next frame.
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
    // A settled new layout yields a stable dy across two consecutive frames. The first frame after
    // the width write can still report the old geometry (dy == 0); require both a measurable box
    // and a stable non-zero dy (or a stable zero with a measurable box: the anchor is already in
    // its target place and nothing must move).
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
      // One correction per column change; a second correction would double-move (the scroller may
      // clamp at an edge, which is why the dy is not assumed to be applied exactly).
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

  @Builder
  private TopSpacer() {
    FlowItem() {
      Column() {
        Blank().height(this.topSpacerHeight())
      }.width('100%')
    }.width('100%')
  }

  @Builder
  private BottomSpacer() {
    FlowItem() {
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
      }.width('100%')
    }.width('100%')
    .onAppear(() => {
      this.maybeLoadOnTailAppear()
    })
  }

  private parseAreaWidth(value: Area): number {
    const parsed: number = Number.parseFloat(`${value.width}`)
    return parsed > 0 ? parsed : 0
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
    const threshold: number = this.effectiveNearEndThreshold()
    if (this.itemCount <= 0 || threshold <= 0) {
      return
    }
    if (end < this.itemCount - 1 - threshold) {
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

  private effectiveNearEndThreshold(): number {
    const rows: number = Math.max(0, Math.floor(this.nearEndRows))
    return Math.max(this.nearEndThreshold, this.contentColumnCount() * rows)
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
