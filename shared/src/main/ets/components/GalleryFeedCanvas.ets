import { ContentSidePadding, CutoutRect, viewportFromArea } from '../utils/ContentCutout'
import { common } from '@kit.AbilityKit'
import { systemDateTime } from '@kit.BasicServicesKit'
import { FrameCallback, UIUtils } from '@kit.ArkUI'
import { ThemeConstants as T } from '../theme/ThemeConstants'
import { EhGallery } from '../model/EhGallery'
import { connectLayoutSafeArea, LayoutSafeAreaState, LayoutSafeAreaBridge } from '../state/LayoutSafeAreaState'
import { connectListMode, isFeedOverlay, isFeedRow, ListMode, ListModeState } from '../state/ListModeState'
import { ListModeSettings } from '../settings/ListModeSettings'
import { connectGalleryListReorder, ReorderRect } from '../state/GalleryListReorderState'
import { UserTagSignal } from '../state/UserTagSignal'
import { TagTranslationSettingsState } from '../state/TagTranslationSettingsState'
import { MotionPolicy, appMotion } from '../state/MotionSettings'
import { CaptionField, FeedAnchor, FeedBox, feedInk, FeedPlane, feedCardWidth, feedRowColumnCount, FeedWork, feedAt, feedAnchor, feedInterpolate, feedOrigins, feedOutside, feedSameSlot } from '../state/GalleryFeedPlane'
import { galleryCompactCoverRatio, galleryClampedCoverRatio, galleryWaterfallColumnCount, clampColumnWidth } from '../utils/GalleryColumns'
import { isUserScrollSource } from '../utils/ScrollUserInput'
import { FeedCell, GalleryFeedCard, GalleryFeedLayout, measureFeedCaption, measureTitleRuns, TitleRunPairCache } from './GalleryFeedCard'
import { FeedCaptionExit, FeedRigPalette, FeedRigTextMetrics, parseRgbaColor, RgbaColor } from './GalleryFeedMotionRig'
import { EhConstants } from '../constants/EhConstants'
import { connectNavStack, NavStackHolder } from '../state/NavStackHolder'
import {
  CATEGORY_BADGE_W, CATEGORY_BADGE_H, CATEGORY_BADGE_TEXT_SIZE,
  CATEGORY_BADGE_COMPACT_TEXT_CENTER_X_RATIO, CATEGORY_BADGE_COMPACT_TEXT_CENTER_Y_RATIO,
  CATEGORY_BADGE_DEFAULT_TEXT_CENTER_X_RATIO, CATEGORY_BADGE_DEFAULT_TEXT_CENTER_Y_RATIO
} from './GalleryCategoryCornerBadge'
import { CardEmptyState } from './PageState'
import { LoadingFooter } from './LoadingFooter'
import { PullRefresh, PullRefreshController } from './PullRefresh'
import { WATERFALL_TAG_STRIP_HEIGHT } from './GalleryWaterfallCard'

// After a flight the cards return to their static layout a few per frame, and new
// offscreen prefetch cards mount at most this many per frame while the canvas rests.
const SETTLE_RELEASE_BATCH: number = 3
const PREFETCH_MOUNT_BATCH: number = 2

interface ResizeFocus {
  id: string
  fraction: number
  viewportFraction: number
  scrollFraction: number
  offset: number
  followScroll: boolean
}

class FeedClock extends FrameCallback {
  private tick: (time: number) => void
  constructor(tick: (time: number) => void) {
    super()
    this.tick = tick
  }
  onFrame(time: number): void { this.tick(time) }
}

// Scroll owns only the vertical offset. Every ordinary home mode uses the same
// positioned children, including for touch, accessibility and detail transitions.
@ComponentV2
export struct GalleryFeedCanvas {
  @Require @Param feed: GalleryFeedLayout
  @Require @Param scope: string
  @Require @Param tagSig: UserTagSignal
  @Require @Param tagTranslation: TagTranslationSettingsState
  @Require @Param scroller: Scroller
  @Require @Param controller: PullRefreshController
  @Param highlightPrimary: boolean = true
  @Param emptyMessage: Resource | undefined = undefined
  @Event populationVersion: () => number = () => 0
  @Event populationScope: () => string = () => ''
  private owner: string = ''
  @Event allowReorder: () => boolean = () => true
  @Event onLayoutSettled: () => void = () => {}
  @Param active: boolean = false
  @Param backToTop: boolean = true
  @Param topPadding: number = 0
  @Param bottomPadding: number = 0
  @Param floatingBottomClearance: number = 0
  @Param footerIsLoading: boolean = false
  @Param footerHasMore: boolean = true
  @Param footerIsError: boolean = false
  @Event onRefresh: () => Promise<void> = async () => {}
  @Event onBottomRefresh: () => Promise<void> = async () => {}
  @Event canStartBottomRefresh: () => boolean = () => false
  @Event onLoad: () => void = () => {}
  @Event onFooterRetry: () => void = () => {}
  @Event onScrollIndex: (first: number, last: number) => void = () => {}
  @Event onDidScroll: (offset: number, state: ScrollState) => void = () => {}
  @Event onUserScroll: () => void = () => {}
  @Event open: (row: EhGallery, mode: string, sourceCurrent: () => boolean) => void = () => {}

  @Local private list: ListModeState = connectListMode()
  @Local private layout: LayoutSafeAreaState = connectLayoutSafeArea()
  private nav: NavStackHolder = connectNavStack()
  private pendingReorder?: () => void
  private lastPopulation: number = -1
  private reorder = connectGalleryListReorder()
  @Local private leaving: FeedCell[] = []
  // Cards still holding their final rig pose after a flight, released a few per frame.
  private settling: FeedCell[] = []
  private prefetchPending: boolean = false
  private waitForScrollToMountReserve?: number
  @Local private cells: FeedCell[] = []
  // Mounted under the same keys, without contributing painted origins.
  @Local private warmCells: FeedCell[] = []
  private warmScope: string = ''
  @Local private extent: number = 1
  @Local private footer: number = 0
  @Local private scrollEnabled: boolean = true
  @Local private edges: number = EffectEdge.START | EffectEdge.END
  private viewportWidth: number = 0
  private viewport: CutoutRect | undefined = undefined
  private leftCutout: number = 0
  private rightCutout: number = 0

  private usableWidth(): number {
    return Math.max(1, this.viewportWidth - this.leftCutout - this.rightCutout)
  }
  private viewportHeight: number = 0
  private columns: number = 0
  private mode: string = ''
  private scrollY: number = 0
  private revision: number = 0
  // Per-page ownership: a retained tab must not suppress another page's
  // population animation just because the global reorder sink is busy.
  private get moving(): boolean { return this.feed.moving }
  private set moving(value: boolean) { this.feed.moving = value }
  private retarget?: (plane: FeedPlane, origins: Map<string, FeedBox>) => void
  private deferredPose?: (id: string) => FeedBox | undefined
  private viewportMoved?: () => void
  private updating: boolean = false
  private mounted: boolean = false
  private plane?: FeedPlane
  private planeRows?: Map<string, EhGallery>
  private indices: Map<string, number> = new Map<string, number>()
  private captionParts = new Map<string, Map<string, CaptionField>>()
  private titleRunPairCache = new Map<string, TitleRunPairCache>()
  private lineHeightCache = new Map<number, number>()
  private textWidthCache = new Map<string, number>()
  private categoryColorCache = new Map<string, RgbaColor>()
  private paletteCache?: FeedRigPalette = undefined
  private measured: Map<string, number> = new Map<string, number>()
  private estimates: Map<string, number> = new Map<string, number>()
  private shape: string = ''
  private range: string = ''
  private pinch?: FeedAnchor
  private lastPinch?: FeedAnchor
  private pinchX: number = 0
  private startWidth: number = 0
  private pinchMode: string = ''
  private initialOverride: number = 0
  private committed: boolean = false
  private pinchChange: boolean = false
  private anchor?: FeedAnchor
  // A new column count can put a different work under the viewport centre.
  // Retain the original work and its relative screen position until navigation.
  private resizeFocus?: ResizeFocus
  private fillsWindow: boolean = false
  private keyboardResized: boolean = false
  // A window-layout publication changes declarative layout and rest modifier
  // state in one transaction. Queue the imperative rest writes until the V2
  // rebuild/layout has been flushed so old-layout nodes never paint a rest
  // backdrop (white caption surface) ahead of their new content.
  private deferRest: boolean = false
  private pendingRest: FeedCell[] = []
  private rotationHold: boolean = false
  private scrolling: boolean = false
  private pendingMeasure: boolean = false
  private inViewport: boolean = false
  private layoutPending: boolean = false
  private detachFirstDraw?: () => void

  aboutToAppear(): void {
    this.mounted = true
    this.feed.position = (index: number): number => {
      const plan = this.plane
      return plan?.boxes.get(plan.order[index])?.y ?? 0
    }
  }

  aboutToDisappear(): void {
    this.stopPendingReorder()
    this.mounted = false
    this.resizeFocus = undefined
    this.scrolling = false
    this.pendingMeasure = false
    this.feed.position = undefined
    this.warmCells = []
    this.warmScope = ''
    this.cancel()
  }

  // R69 f287: window replacement removed the last painted cards before
  // incoming opacity had even been applied. Keep only visible departures
  // in the SAME keyed ForEach, below the new interactive window.
  private clearLeaving(): void {
    for (const cell of this.leaving) {
      if (cell.leaving) this.reorder.restoreDeparture(this.scope + ':' + cell.id)
    }
    if (this.leaving.length) this.leaving = []
  }

  private stopPendingReorder(): void {
    this.clearLeaving()
    this.pendingReorder?.()
    this.pendingReorder = undefined
  }

  private cellRigActive(cell: FeedCell): boolean {
    return cell.rigEpoch >= 0 && cell.inMotion && cell.rig.active
  }

  private resetAllRigs(settleBoxes?: Map<string, FeedBox>): void {
    this.settling = []
    this.prefetchPending = false
    for (const cell of this.cells) {
      const end = settleBoxes?.get(cell.id) ?? cell.rig.liveBox
      if (end && cell.box !== end) cell.box = end
      this.releaseCell(cell, end)
    }
  }

  private releaseCell(cell: FeedCell, restBox?: FeedBox, defer: boolean = false): void {
    cell.flightBox = undefined
    const target = restBox ?? cell.box
    if (defer) cell.rig.deferAttributeWrites(true)
    try {
      if (cell.rig.active) {
        const toWall = defer && cell.holdHeading && target.mode === ListMode.COVER_WALL
        if (toWall && this.cellRigActive(cell) && cell.rig.naturalCaptionMode) {
          cell.captionExit = new FeedCaptionExit(cell.rig)
        }
        cell.rig.reset(target, toWall)
        cell.rigEpoch++
      } else if (target) {
        const row = this.feed.rows.get(cell.id)
        const selected = this.highlightPrimary && !!row &&
          !!this.nav?.isPrimaryPaneGallerySelected?.(row.gid, row.token)
        const cardBg: ResourceColor = selected ? $r('app.color.navigation_item_selected') :
          (target.mode === ListMode.SIMPLE_LIST ? Color.Transparent : $r('app.color.card_background'))
        cell.rig.applyRest(target, selected, cardBg)
      }
      if (cell.inMotion) cell.inMotion = false
    } finally {
      if (defer) cell.rig.deferAttributeWrites(false)
    }
  }

  // Clearing translation against the flight base jumps back a column. Leaving
  // it to a static modifier can instead apply it twice. Publish the whole batch
  // first, including the caption and its backing, then explicitly flush rest.
  private settleBatch(count: number): void {
    if (!this.settling.length) return
    const revision = this.revision
    // Take ownership before synchronous V2 callbacks can drain the remainder.
    const batch = this.settling.splice(0, count)
    let released = 0
    try {
      UIUtils.applySync((): void => {
        for (const cell of batch) {
          const end = this.plane?.boxes.get(cell.id)
          if (end && cell.box !== end) cell.box = end
          this.releaseCell(cell, end, true)
          released++
        }
      })
    } catch (error) {
      if (this.mounted && this.revision === revision) {
        this.settling = batch.slice(released).concat(this.settling)
      }
      throw error as Error
    } finally {
      for (let i = 0; i < released && this.mounted && this.revision === revision; i++) {
        const cell = batch[i]
        if (!cell.inMotion && !cell.rig.active) cell.rig.flushDeferredAttributes()
      }
    }
  }

  // Only a new layout needs all static bases before replacing the plane.
  private finishSettle(): boolean {
    this.prefetchPending = false
    if (!this.settling.length) return true
    const revision = this.revision
    this.settleBatch(this.settling.length)
    // A synchronous monitor may have replaced this layout or disposed it.
    return this.mounted && this.revision === revision
  }

  private releaseRotationHold(): void {
    if (!this.rotationHold && !this.cells.some((cell: FeedCell): boolean => cell.holdHeading)) return
    this.rotationHold = false
    for (const cell of this.cells) {
      if (cell.captionExit) cell.captionExit = undefined
      if (cell.holdHeading) cell.holdHeading = false
    }
  }

  private restorePrefetch(batch: number): void {
    this.prefetchPending = false
    this.window(undefined, this.viewportHeight, false, false, batch)
  }

  private settleStep(): void {
    if (!this.mounted) return
    this.releaseRotationHold()
    const revision = this.revision
    this.settleBatch(SETTLE_RELEASE_BATCH)
    if (!this.mounted || this.revision !== revision) return
    if (this.settling.length) {
      this.getUIContext().postFrameCallback(new FeedClock((): void => {
        if (this.mounted && revision === this.revision && this.settling.length) {
          this.settleStep()
        }
      }))
      return
    }
    if (this.prefetchPending) this.restorePrefetch(PREFETCH_MOUNT_BATCH)
  }

  private cancel(preserveRigs: boolean = false): void {
    this.detachFirstDraw?.()
    this.retarget = undefined
    this.deferredPose = undefined
    this.viewportMoved = undefined
    this.revision++
    if (!preserveRigs && (this.moving || this.settling.length > 0)) {
      this.resetAllRigs()
      if (this.moving) this.reorder.releaseHold()
      this.moving = false
    }
  }

  private clearCaches(): void {
    this.captionParts.clear()
    this.titleRunPairCache.clear()
    this.lineHeightCache.clear()
    this.textWidthCache.clear()
    this.estimates.clear()
    this.paletteCache = undefined
  }

  private cachedLineHeight(size: number, fontWeight: number = 400): number {
    const key = size * 1000 + fontWeight
    const hit = this.lineHeightCache.get(key)
    if (hit !== undefined) return hit
    const ui = this.getUIContext()
    const val = ui.getMeasureUtils ?
      ui.px2vp(Number(ui.getMeasureUtils().measureTextSize({ textContent: '国Ag0', fontSize: size, fontWeight }).height)) : 0
    this.lineHeightCache.set(key, val)
    return val
  }

  private cachedTextWidth(text: string, fontSize: number, fontWeight: number = 400): number {
    const key = fontSize + ':' + fontWeight + ':' + text
    const hit = this.textWidthCache.get(key)
    if (hit !== undefined) return hit
    const ui = this.getUIContext()
    const val = ui.getMeasureUtils ?
      ui.px2vp(Number(ui.getMeasureUtils().measureTextSize({ textContent: text, fontSize, fontWeight }).width)) : 0
    this.textWidthCache.set(key, val)
    return val
  }

  private resolvePalette(): FeedRigPalette {
    if (this.paletteCache) return this.paletteCache
    const palette: FeedRigPalette = {
      card: parseRgbaColor($r('app.color.card_background')),
      fontPrimary: parseRgbaColor($r('sys.color.font_primary')),
      fontSecondary: parseRgbaColor($r('sys.color.font_secondary')),
      fontEmphasize: parseRgbaColor($r('sys.color.font_emphasize')),
      fontTertiary: parseRgbaColor($r('sys.color.font_tertiary')),
      textOnBrand: parseRgbaColor(T.TEXT_ON_BRAND),
    }
    this.paletteCache = palette
    return palette
  }

  private armCellRig(cell: FeedCell, start: FeedBox, end: FeedBox, row: EhGallery | undefined,
    reuseExtents: boolean): void {
    const si = start.ink
    const ei = end.ink
    const catSize = Math.max(si?.category?.size ?? 0, ei?.category?.size ?? 0, T.FONT_SIZE_TINY)
    const pagesSize = Math.max(si?.pages?.size ?? 0, ei?.pages?.size ?? 0, T.FONT_SIZE_TINY)
    const catWeight = ei?.style === ListMode.LIST ? 500 : 400
    const pagesWeight = isFeedRow(ei?.style ?? end.mode) ? 400 : 500
    const metrics: FeedRigTextMetrics = {
      categoryWidth: row?.category ? this.cachedTextWidth(row.category, catSize, catWeight) : 0,
      categoryHeight: this.cachedLineHeight(catSize),
      pagesWidth: row?.fileCount ? this.cachedTextWidth(row.fileCount + 'P', pagesSize, pagesWeight) : 0,
      pagesHeight: this.cachedLineHeight(pagesSize),
    }
    const selected = this.highlightPrimary && !!row &&
      !!this.nav?.isPrimaryPaneGallerySelected?.(row.gid, row.token)
    const cardBg: ResourceColor = selected ? $r('app.color.navigation_item_selected') :
      (end.mode === ListMode.SIMPLE_LIST && start.mode === ListMode.SIMPLE_LIST ? Color.Transparent : $r('app.color.card_background'))
    const palette = this.resolvePalette()
    if (row?.category) {
      let catColor = this.categoryColorCache.get(row.category)
      if (!catColor) {
        catColor = parseRgbaColor(EhConstants.categoryColor(row.category))
        if (catColor) this.categoryColorCache.set(row.category, catColor)
      }
      palette.categoryBg = catColor
    }
    // Prepare a snapshot containing the resolved ink endpoints so GalleryFeedCard builds once.
    const mixedStart = si && ei ? feedInterpolate(start, end, 1e-6) : start
    if (start.ink && !mixedStart.ink) mixedStart.ink = start.ink
    const staleRigMode = reuseExtents && start.mode === end.mode && !start.travelling &&
      cell.rig.rigMode.length > 0 && cell.rig.rigMode !== end.mode
    // A list or simple row always carries the rating cluster, so only the raw
    // endpoints can tell whether the waterfall end really owns the single star.
    const starEnds = !!((si?.rating && si.regular > 0) || (ei?.rating && ei.regular > 0))
    const shapeChanged = cell.rig.arm(mixedStart, end, selected, cardBg, palette, metrics,
      reuseExtents && !staleRigMode, starEnds)
    cell.rig.apply(mixedStart)
    cell.rig.liveBox = start
    cell.flightBox = mixedStart
    if (shapeChanged || !cell.inMotion) {
      cell.inMotion = true
      cell.rigEpoch++
    }
  }

  private minimum(): number {
    const value = this.list.overrideWidthFor(this.feed.mode)
    if (value > 0) return value
    if (this.feed.mode === ListMode.COVER_WALL) return T.GALLERY_COVER_WALL_MIN_W
    if (this.feed.mode === ListMode.WATERFALL_COMPACT) return T.GALLERY_WATERFALL_COMPACT_MIN_W
    return this.feed.mode === ListMode.GRID ? T.GALLERY_GRID_MIN_W : T.GALLERY_WATERFALL_MIN_W
  }

  private count(minimum: number): number {
    return isFeedRow(this.feed.mode) ? feedRowColumnCount(this.usableWidth()) :
      galleryWaterfallColumnCount(this.usableWidth(), minimum, T.GALLERY_GRID_GAP, T.GALLERY_GRID_GAP)
  }

  livePose(id: string): FeedBox | undefined {
    const cell = this.cells.find((item: FeedCell): boolean => item.id === id)
    if (!cell) return this.deferredPose?.(id)
    if (cell.rig.active && cell.rig.liveBox) return cell.rig.liveBox
    return this.deferredPose?.(id) ?? cell.box
  }

  private current(): Map<string, FeedBox> {
    const boxes = new Map<string, FeedBox>()
    for (const cell of this.cells) {
      const live = cell.rig.active && cell.rig.liveBox ? cell.rig.liveBox : undefined
      boxes.set(cell.id, live ?? this.deferredPose?.(cell.id) ?? cell.box)
    }
    return boxes
  }

  private center(): FeedAnchor | undefined {
    if (this.scrollY <= 0) return undefined
    return feedAnchor(this.current(), this.scrollY, this.leftCutout + this.usableWidth() / 2, this.viewportHeight / 2)
  }

  // Only unseen widths need an estimate. Real text is measured once, at the
  // destination width, and its result stays local to this mode and work.
  private caption(row: EhGallery, width: number): number {
    if (isFeedOverlay(this.mode) || this.mode === ListMode.SIMPLE_LIST) return 0
    if (this.mode === ListMode.GRID) return T.GALLERY_GRID_INFO_HEIGHT
    if (this.mode === ListMode.LIST) return T.LIST_CARD_FIXED_HEIGHT
    const measured = this.measured.get(this.shape + row.gid)
    if (measured !== undefined) return measured
    const key = this.shape + row.gid
    const cached = this.estimates.get(key)
    if (cached !== undefined) return cached
    const ui = this.getUIContext()
    const measure = ui.getMeasureUtils()
    const title = measure.measureTextSize({ textContent: row.title(), fontSize: T.FONT_SIZE_BODY,
      constraintWidth: width - 2 * T.SPACE_SM, maxLines: 3 })
    const line = measure.measureTextSize({ textContent: '0', fontSize: T.FONT_SIZE_CAPTION })
    const meta = ui.px2vp(Number(line.height))
    const value = meta + T.SPACE_XS + ui.px2vp(Number(title.height)) + T.SPACE_SM +
      (row.favNote.length ? meta + T.SPACE_XS : 0) +
      (row.simpleTags.length ? WATERFALL_TAG_STRIP_HEIGHT + T.SPACE_XS : 0)
    this.estimates.set(key, value)
    return value
  }

  private measureFlight(start: FeedBox, end: FeedBox, row: EhGallery): void {
    const footer = isFeedRow(start.mode) || isFeedRow(end.mode) || !!start.ink?.pages
    const listFlight = start.mode === ListMode.LIST || end.mode === ListMode.LIST || !!start.ink?.list
    const startCaption = (start.mode === ListMode.WATERFALL && end.mode !== ListMode.WATERFALL_COMPACT) ||
      (start.mode === ListMode.LIST && listFlight)
    const endCaption = end.mode === ListMode.WATERFALL ||
      (end.mode === ListMode.LIST && listFlight)
    this.measureInk(start, row, true, footer, listFlight, startCaption)
    this.measureInk(end, row, false, footer, listFlight, endCaption)
    measureTitleRuns(this.getUIContext(), row.title(), start.ink, end.ink, this.titleRunPairCache, row.gid)
  }

  // Rotation handoff keeps the merged moving caption nodes alive through the
  // system transaction so the old rig and the new static caption never coexist.
  // Their rest endpoint must therefore carry the same complete measured ink a
  // normal flight end gets; makePlane boxes alone only hold base geometry.
  private prepareHandoffInk(next: FeedPlane): void {
    for (const cell of this.cells) {
      if (!cell.rig.active && !cell.holdHeading) continue
      const end = next.boxes.get(cell.id)
      const row = this.feed.rows.get(cell.id)
      if (!end || end.travelling || !row) continue
      const start = cell.box
      const footer = isFeedRow(start.mode) || isFeedRow(end.mode) || !!start.ink?.pages
      const listFlight = start.mode === ListMode.LIST || end.mode === ListMode.LIST || !!start.ink?.list
      const endCaption = end.mode === ListMode.WATERFALL ||
        (end.mode === ListMode.LIST && listFlight)
      this.measureInk(end, row, false, footer, listFlight, endCaption)
    }
  }

  private measureInk(box: FeedBox, row: EhGallery, live: boolean, footer: boolean, listFlight: boolean,
    captionFields: boolean): void {
    if (box.travelling) return
    const ui = this.getUIContext()
    const ink = feedInk(box, 0, 0)
    box.ink = ink
    if (!ink.alpha || !ui.getMeasureUtils) return
    const measure = ui.getMeasureUtils()
    const line = (size: number, weight: number = 400): number => this.cachedLineHeight(size, weight)
    if (!ink.line) ink.line = line(ink.size, box.mode === ListMode.WATERFALL_COMPACT ? 500 : 400)
    const titleWeight = box.mode === ListMode.WATERFALL_COMPACT ? 500 : 400
    const h = ui.px2vp(Number(measure.measureTextSize({ textContent: row.title(), fontSize: ink.size,
      fontWeight: titleWeight, constraintWidth: ink.width, maxLines: ink.lines }).height))
    if (box.mode === ListMode.WATERFALL) ink.y += line(T.FONT_SIZE_CAPTION)
    if (box.mode === ListMode.WATERFALL_COMPACT) ink.y -= h
    if (box.mode === ListMode.GRID) ink.y += Math.max(0, (T.GALLERY_GRID_TITLE_HEIGHT - h) / 2)
        // One native readback per card, shared by every field below.
        const nodeKey = this.scope + ':' + row.gid
        let cardX = Number.NaN
        let cardY = 0
        let cardW = 0
        const item = (): boolean => {
          if (!Number.isNaN(cardX)) return cardW > 0
          const card = ui.getComponentUtils().getRectangleById(nodeKey + ':item')
          cardX = ui.px2vp(card.windowOffset.x)
          cardY = ui.px2vp(card.windowOffset.y)
          cardW = ui.px2vp(card.size.width)
          return cardW > 0
        }
    if (!isFeedOverlay(box.mode)) {
      const simple = box.mode === ListMode.SIMPLE_LIST
      const grid = box.mode === ListMode.GRID
      const list = box.mode === ListMode.LIST
      const waterfall = box.mode === ListMode.WATERFALL
      const key = this.shape + row.gid
      const parts = new Map<string, CaptionField>()
      if (!live && ((listFlight && (list || (waterfall && (row.simpleTags.length || row.favNote)))) ||
        (captionFields && waterfall && (row.simpleTags.length || row.favNote)))) {
        const cached = this.captionParts.get(key)
        let height = this.measured.get(key) ?? 0
        if (cached) {
          cached.forEach((field: CaptionField, name: string): void => { parts.set(name, field) })
        } else {
          height = measureFeedCaption(ui, box, row, this.tagSig, this.tagTranslation, parts)
          if (height > 0) this.captionParts.set(key, parts)
        }
        if (height > 0) {
          ink.measuredHeight = height
          ink.surfaceHeight = list ? Math.max(height, box.coverHeight) : height
        }
      }
      const size = simple ? T.FONT_SIZE_TINY : T.FONT_SIZE_CAPTION
      const lineHeight = line(size)
      const fileCount = row.fileCount ?? ''
      const postTime = row.postTime ?? ''
      const dateText = grid && postTime.length === 0 ?
        (fileCount.length > 0 ? `${fileCount}P` : (row.category ?? '')) : (postTime || row.category || '')
      const dateWidth = this.cachedTextWidth(dateText, size)
      const foot = simple ? box.textY + T.SIMPLE_THUMB_H : box.height - T.SPACE_SM
      const categoryHeight = lineHeight + (simple ? 2 : row.category ? 6 : 0)
      const dateY = grid ? box.textY + T.GALLERY_GRID_TITLE_HEIGHT + T.SPACE_XS +
        (T.GALLERY_GRID_META_HEIGHT - lineHeight) / 2 : waterfall ? box.textY :
        foot - (categoryHeight + lineHeight) / 2
      const part = (name: string, x: number, y: number, font: number): CaptionField => {
        const measured = parts.get(name)
        if (measured) return { x: measured.x + box.textX, y: measured.y + box.textY, size: font, alpha: 1 }
        if (live) {
          try {
            const hasItem = item()
            const field = ui.getComponentUtils().getRectangleById(name === 'author' ?
              this.scope + '-' + box.mode + '-' + row.gid + '-cover-uploader' : nodeKey + ':' + name)
            if (field.size.width > 0 && field.size.height > 0 && hasItem) {
              x = ui.px2vp(field.windowOffset.x) - cardX
              y = ui.px2vp(field.windowOffset.y) - cardY +
                (grid && name === 'date' ? (ui.px2vp(field.size.height) - lineHeight) / 2 : 0)
            }
          } catch (_) {
            // Virtual rows use the same metrics as a newly measured destination.
          }
        }
        return { x, y, size: font, alpha: 1 }
      }
      if (captionFields && (waterfall || list)) {
        if (row.favNote) ink.note = part('note', ink.x, ink.y + h + T.SPACE_XS, size)
        if (row.simpleTags.length) {
          ink.tags = []
          for (let i = 0; i < Math.min(8, row.simpleTags.length); i++) {
            ink.tags.push(part(waterfall && i === 1 ? 'secondTag' : 'chip' + i,
              ink.x, ink.y + h + T.SPACE_XS, size))
          }
        }
      }
      const hasWaterfallRating = waterfall && (row.ratingFallBack > 0 || row.rating > 0)
      const ratingEndX = hasWaterfallRating ?
        ink.x + T.FONT_SIZE_CAPTION + T.SPACE_XS +
        this.cachedTextWidth((row.ratingFallBack || row.rating).toFixed(2), size, 500) :
        ink.x
      const wfDateRawX = Math.max(ratingEndX + (hasWaterfallRating ? T.SPACE_XS : 0), ink.x + ink.width - dateWidth)
      const wfDateMaxW = Math.max(0, ink.x + ink.width - wfDateRawX)
      // Waterfall date.x is the slot box's left edge: a live endpoint reads its
      // actual rectangle (rating end to card edge), while a detached endpoint
      // uses the content-width box at the same right edge. maxWidth is always
      // right - x, so right-aligned text ends at the same card edge and
      // interpolating x and maxWidth keeps x + maxWidth continuous.
      if (row.postTime || (grid && fileCount.length > 0)) {
        const dx = grid ? ink.x : (waterfall ? wfDateRawX : ink.x + ink.width - dateWidth)
        ink.date = part('date', dx, dateY, size)
        if (waterfall) {
          if (hasWaterfallRating) {
            ink.date.x = Math.max(ink.date.x, ratingEndX + T.SPACE_XS)
          }
          ink.date.maxWidth = Math.max(0, ink.x + ink.width - ink.date.x)
        }
      }
      if (row.category && (simple || list)) {
        ink.category = part('category', ink.x, foot - categoryHeight, size)
      } else if (row.category && !row.postTime && (waterfall || (grid && !row.fileCount))) {
        const dx = grid ? ink.x : (waterfall ? wfDateRawX : ink.x + ink.width - dateWidth)
        ink.category = part('date', dx, dateY, size)
        if (waterfall) {
          if (hasWaterfallRating) {
            ink.category.x = Math.max(ink.category.x, ratingEndX + T.SPACE_XS)
          }
          ink.category.maxWidth = Math.max(0, ink.x + ink.width - ink.category.x)
        }
      }
      // The row and cover show the same page count and favourite. Use
      // their live origins and the native footer metrics at the other end.
      if (footer) {
        const inRow = simple || list
        const heart = !!(row.favcat || row.favTitle)
        const heartSize = inRow ? T.FONT_SIZE_CAPTION : T.FONT_SIZE_BODY
        const font = list ? T.FONT_SIZE_CAPTION : T.FONT_SIZE_TINY
        const widthOf = (text: string, fontSize: number, weight: number): number =>
          this.cachedTextWidth(text, fontSize, weight)
        const textHeight = line(font)
        const center = inRow ? foot - categoryHeight - T.SPACE_XS -
          Math.max(simple ? T.FONT_SIZE_CAPTION : 16, textHeight) / 2 :
          box.coverHeight - T.SPACE_XS - 3 - Math.max(heart ? heartSize : 0, textHeight) / 2
        const edge = inRow ? ink.x + ink.width : box.coverWidth - T.SPACE_XS - 7
        const pageX = edge - widthOf(row.fileCount + 'P', font, inRow ? 400 : 500)
        ink.pages = part('pages', pageX, center - textHeight / 2, font)
        let right = pageX - T.SPACE_XS
        if (inRow && row.translated) {
          const langWidth = widthOf(row.translated, font, 400)
          right -= langWidth + (simple ? T.SPACE_XS : 0)
          ink.language = part('language', right, center - textHeight / 2, font)
          ink.language.x += langWidth / 2
          ink.language.y += textHeight / 2
          right -= T.SPACE_XS
        }
        if (!inRow && row.translated) {
          const cx = grid ? CATEGORY_BADGE_COMPACT_TEXT_CENTER_X_RATIO : CATEGORY_BADGE_DEFAULT_TEXT_CENTER_X_RATIO
          const cy = grid ? CATEGORY_BADGE_COMPACT_TEXT_CENTER_Y_RATIO : CATEGORY_BADGE_DEFAULT_TEXT_CENTER_Y_RATIO
          ink.language = { x: box.coverWidth - CATEGORY_BADGE_W * (1 - cx),
            y: CATEGORY_BADGE_H * cy, size: CATEGORY_BADGE_TEXT_SIZE, alpha: 1 }
        }
        if (heart) {
          const x = simple ? ink.x + 5 * heartSize + 2 * T.SPACE_XS +
            widthOf(row.ratingFallBack.toFixed(2), font, 400) : right - heartSize
          ink.favorite = part('favorite', x, center - heartSize / 2, heartSize)
        }
      }
      if (!grid && (!waterfall || row.ratingFallBack > 0 || row.rating > 0)) {
        const star = list ? 16 : T.FONT_SIZE_CAPTION
        const ratingY = waterfall ? box.textY : foot - categoryHeight - T.SPACE_XS - Math.max(star, lineHeight)
        ink.rating = part('rating', ink.x, ratingY, star)
        if (!list) ink.value = part('value', ink.x + star * (simple ? 5 : 1) + T.SPACE_XS, ratingY, size)
      }
      if (isFeedRow(box.mode) && row.displayUploader?.()) {
        const lines = Math.max(1, Math.min(2, Math.round(h / line(ink.size))))
        ink.author = part('author', ink.x, ink.y + lines * ink.line + T.SPACE_XS, size)
      }
    }
    if (!live) return
    try {
      const hasItem = item()
      const title = ui.getComponentUtils().getRectangleById(this.scope + '-' + box.mode + '-' + row.gid + '-cover-heading')
      if (title.size.width <= 0 || title.size.height <= 0 || !hasItem) return
      ink.x = ui.px2vp(title.windowOffset.x) - cardX
      ink.y = ui.px2vp(title.windowOffset.y) - cardY + (box.mode === ListMode.GRID ?
        Math.max(0, (ui.px2vp(title.size.height) - h) / 2) : 0)
      ink.width = ui.px2vp(title.size.width)
    } catch (_) {
      // Unmounted edge cells use the same natural layout metrics as the target.
    }
  }

  private makePlane(): FeedPlane {
    const width = feedCardWidth(this.mode, this.usableWidth(), this.columns)
    this.shape = this.mode + ':' + width + ':'
    const works: FeedWork[] = []
    this.planeRows = this.feed.rows
    this.indices.clear()
    this.feed.rows.forEach((item: EhGallery, id: string): void => {
      this.indices.set(id, works.length)
      works.push({ id: id, source: item.imgHeight > 0 ? item.imgWidth / item.imgHeight : 0,
        ratio: this.mode === ListMode.WATERFALL_COMPACT ? galleryCompactCoverRatio(item.imgWidth, item.imgHeight) :
          galleryClampedCoverRatio(item.imgWidth, item.imgHeight),
        caption: this.caption(item, width) })
    })
    return new FeedPlane(works, this.mode, this.usableWidth(), this.columns,
      this.layout.topAvoidHeight + T.TITLE_BAR_HEIGHT + this.topPadding,
      this.layout.bottomAvoidHeight + this.bottomPadding, this.leftCutout)
  }

  @Computed
  private get activeColW(): number {
    return this.list.overrideWidthFor(this.feed.mode)
  }

  @Monitor('feed.mode', 'activeColW')
  changed(): void {
    this.releaseRotationHold()
    if (this.columns !== this.count(this.minimum()) || this.mode !== this.feed.mode) {
      this.resizeFocus = undefined
      this.waitForScrollToMountReserve = undefined
      // R102: 82 caption measures before first movement belonged to three
      // other retained pages. Keep their keyed cells and scroll position.
      // Swiper can expose a neighbour before its selection becomes active.
      if (!this.active && !this.inViewport && this.plane) {
        this.layoutPending = true
        return
      }
      // Observe the actual commit before relayout cancels the previous clock.
      if (this.active && this.pinchChange && this.columns !== this.count(this.minimum())) {
        this.reorder.feedCommit?.(this.scope, this.columns, this.count(this.minimum()), this.moving, this.revision)
      }
      this.relayout(true, this.pinchChange && this.pinch ? this.pinch : this.center(),
        false, false, false, this.mode !== this.feed.mode)
      this.pinchChange = false
      this.pinch = undefined
    }
  }

  @Monitor('feed.revision', 'topPadding', 'bottomPadding', 'layout.topAvoidHeight', 'layout.bottomAvoidHeight')
  reloaded(): void {
    this.range = ''
    // New pages can replace content under the same identity. Measurements
    // of an old title or tag set must not survive that replacement.
    if (this.plane && this.plane.order.length > 0 && !this.feed.rows.has(this.plane.order[0])) {
      this.measured.clear()
      this.lastPinch = undefined
    }
    // Pagination publishes batches on successive frames. Only reuse estimates
    // when the entire existing prefix still has the same identity and order.
    const order = this.plane?.order
    const rows = this.feed.rows
    let append = !!order && order.length > 0 && rows.size > order.length &&
      this.lastPopulation === this.populationVersion()
    if (append && order) {
      let i = 0
      for (const entry of rows) {
        if (i === order.length) break
        if (entry[0] !== order[i++] || this.planeRows?.get(entry[0]) !== entry[1]) {
          append = false
          break
        }
      }
    }
    // Insets can arrive separately from the size notification. With the same
    // rows, refine the current flight without restarting its stagger or clock.
    const insetsOnly = this.planeRows === rows && this.lastPopulation === this.populationVersion()
    if (!append && !insetsOnly) {
      this.resizeFocus = undefined
      this.clearCaches()
    }
    // relayout releases the hold on data changes. An inset-only pass
    // is still part of the same window handoff.
    const anchor = this.moving ? this.anchor : this.center()
    this.relayout(this.moving, anchor, append || insetsOnly, insetsOnly && !this.moving)
  }

  private syncRetainedLayout(): void {
    if (!this.layoutPending) return
    this.layoutPending = false
    if (this.mode !== this.feed.mode || this.columns !== this.count(this.minimum())) this.relayout(false, this.center())
  }

  @Monitor('active')
  foreground(): void {
    if (this.active) this.syncRetainedLayout()
    if (!this.active) {
      this.stopPendingReorder()
      this.scrollStopped()
    }
    if (!this.active && this.moving) this.relayout(false, this.center())
  }

  private record(key: string, height: number): void {
    if (!this.mounted || !key.startsWith(this.shape) ||
      this.mode === ListMode.LIST || !(height > 0)) return
    const id = key.slice(this.shape.length)
    if (this.warmCells.some((cell: FeedCell): boolean => cell.id === id)) return
    if (this.measured.get(key) === height) return
    if (this.measured.has(key)) this.captionParts.delete(key)
    this.measured.set(key, height)
    const box = this.plane?.boxes.get(id)
    const row = this.feed.rows.get(id)
    // Compare the effective layout, not an animated minimum or a stale
    // sub-floor measurement. No new plane if the actual row is unchanged.
    if (box && row && box.textY + this.caption(row, box.width) === box.height) {
      const live = this.cells.find((cell: FeedCell): boolean => cell.id === id)
      if (live && live.measureKey === key) live.targetKnown = true
      return
    }
    if (this.pendingMeasure) return
    this.pendingMeasure = true
    // ArkUI can drain promises between siblings (r32 rev9). The current
    // spring consumes the whole batch before advancing any work.
    this.scheduleMeasure()
  }

  private scrollStopped(): void {
    this.scrolling = false
    if (this.resizeFocus) this.resizeFocus.followScroll = false
    if (this.pendingMeasure) this.scheduleMeasure()
  }

  private scheduleMeasure(): void {
    // Waterfall caption refinement waits for the native scroll to stop.
    if (this.moving || this.scrolling) return
    Promise.resolve().then((): void => {
      if (!this.mounted || this.moving || this.scrolling || !this.pendingMeasure) return
      this.pendingMeasure = false
      this.relayout(false, this.scrolling ? undefined : this.center(), true)
    })
  }

  private reorderRects(boxes: Map<string, FeedBox>, offset: number): Map<string, ReorderRect> {
    const rects = new Map<string, ReorderRect>()
    boxes.forEach((box: FeedBox, id: string): void => {
      rects.set(this.scope + ':' + id, { x: box.x, y: box.y - offset, width: box.width, height: box.height })
    })
    return rects
  }

  // A fullscreen feed can join the system rotation transaction. Waiting for
  // its own area callback publishes the new scroll origin a frame too late.
  // A pane, by contrast, must use its actual constraints, never window width.
  @Monitor('layout.mainWindowWidthPx', 'layout.mainWindowHeightPx', 'layout.cutoutLayout', 'floatingBottomClearance')
  windowResized(): void {
    if (!this.active || !this.plane || this.layout.keyboardHeight > 0) return
    const ui = this.getUIContext()
    if (this.fillsWindow) {
      this.resize(ui.px2vp(this.layout.mainWindowWidthPx), ui.px2vp(this.layout.mainWindowHeightPx))
    } else if (this.viewport) {
      this.resize(this.viewportWidth, this.viewportHeight)
    }
  }

  private surfaceSized(width: number, height: number): void {
    const ui = this.getUIContext()
    this.fillsWindow = Math.round(ui.vp2px(width)) === this.layout.mainWindowWidthPx &&
      Math.round(ui.vp2px(height)) === this.layout.mainWindowHeightPx
    this.resize(width, height)
  }

  private resize(width: number, height: number): void {
    if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) return
    const viewport: CutoutRect | undefined = this.viewport ?
      { left: this.viewport.left, top: this.viewport.top, width, height } : undefined
    const side: ContentSidePadding = viewport ? this.layout.sidePadding(0, viewport, true, this.floatingBottomClearance) :
      { left: 0, right: 0 }
    if (width === this.viewportWidth && height === this.viewportHeight &&
      side.left === this.leftCutout && side.right === this.rightCutout) return
    const hadWidth = this.viewportWidth > 0
    const delta = width - side.left - side.right - this.viewportWidth + this.leftCutout + this.rightCutout
    const center = this.center()
    const keyboard = this.layout.keyboardHeight > 0
    const keyboardResize = keyboard || (this.keyboardResized && delta === 0)
    this.keyboardResized = keyboard
    if (keyboardResize) this.resizeFocus = undefined
    if (!this.resizeFocus && center && this.viewportHeight > 0 && !keyboardResize) {
      const point: ResizeFocus = { id: center.id, fraction: center.fraction,
        viewportFraction: center.y / this.viewportHeight, scrollFraction: 0, offset: this.scrollY,
        followScroll: this.scrolling }
      this.resizeFocus = point
      // A pane can deliver height first. Keep the old focus only within
      // this layout pass unless a matching width actually arrives.
      if (delta === 0) {
        this.getUIContext().postFrameCallback(new FeedClock((): void => {
          if (this.resizeFocus === point && this.viewportWidth === width) this.resizeFocus = undefined
        }))
      }
    }
    // Use the same relative reading point on both halves of a split
    // notification, whether the pane grows or shrinks. A live gesture
    // still owns its own anchor until the column width changes.
    const focus = this.moving && delta === 0 ? undefined : this.resizeFocus
    let anchor = this.moving ? this.anchor : center
    if (focus && this.feed.rows.has(focus.id)) {
      focus.viewportFraction -= focus.scrollFraction
      focus.scrollFraction = 0
      anchor = { id: focus.id, fraction: focus.fraction, y: focus.viewportFraction * height }
    }
    if (delta !== 0) {
      this.measured.clear()
      this.clearCaches()
      this.lastPinch = undefined
    }
    this.viewportWidth = width
    this.viewportHeight = height
    this.leftCutout = side.left
    this.rightCutout = side.right
    if (this.active || this.inViewport) LayoutSafeAreaBridge.publishGalleryContentWidth(this.usableWidth())
    const preserveGesture = this.moving && delta === 0
    this.relayout(preserveGesture, anchor, delta === 0, !preserveGesture, hadWidth && delta !== 0)
  }

  private relayout(animate: boolean, anchor?: FeedAnchor, refine: boolean = false,
    windowLayout: boolean = false, widthChanged: boolean = false, menu: boolean = false): void {
    if (!this.mounted || this.viewportWidth <= 0 || this.viewportHeight <= 0) return
    if (!this.finishSettle()) return
    this.pendingMeasure = false
    const before = this.current()
    const old = this.scrollY
    // Read the VM at publication, independent of parent monitor ordering.
    // Appends, caption corrections and active layout springs keep their own paths.
    const version = this.populationVersion()
    const sameRows = this.planeRows === this.feed.rows && version === this.lastPopulation
    if (!sameRows) this.waitForScrollToMountReserve = undefined
    // Rotation can expose a newly mounted offscreen placeholder in the old
    // window image. Keep the existing reserve, but wait for real scrolling
    // before extending it. Follow-up size/inset passes share this boundary.
    if (widthChanged && sameRows && before.size > 0) this.waitForScrollToMountReserve = old
    const owner = version === this.lastPopulation ? this.owner : this.populationScope()
    const reorder = owner === this.owner && version !== this.lastPopulation && this.lastPopulation >= 0 && before.size > 0 &&
      !animate && !this.moving && this.active && this.mode === this.feed.mode && this.allowReorder() &&
      MotionPolicy.animated()
    if (version !== this.lastPopulation) this.owner = owner
    const outgoing = reorder ? this.cells : undefined
    const previous = this.pendingReorder
    const superseded = animate || version !== this.lastPopulation || !this.active || !this.feed.rows.size
    if (superseded) this.pendingReorder = undefined
    this.lastPopulation = version
    let startReorder: () => void = (): void => {}
    // R59: animateTo can write identity before V2 applies the inverse pose.
    // Arm inside publication; leave the attribute pass before starting springs.
    const stage = (cancel: () => void): () => void => {
      this.pendingReorder = cancel
      let queued = false
      return (): void => {
        if (queued || this.pendingReorder !== cancel) return
        queued = true
        this.getUIContext().postFrameCallback(new FeedClock((): void => {
          if (this.pendingReorder !== cancel) return
          this.pendingReorder = undefined
          if (this.mounted && this.active && version === this.populationVersion() &&
            !this.moving && MotionPolicy.animated()) {
            startReorder()
          } else {
            cancel()
            this.clearLeaving()
          }
        }))
      }
    }
    const play = animate && this.active && before.size > 0 && MotionPolicy.animated()
    const resume = refine && play && this.mode === this.feed.mode &&
      this.columns === this.count(this.minimum()) ? this.retarget : undefined
    const modeChanged = this.mode !== this.feed.mode
    const interrupted = this.moving
    const inPlaceReversal = play && interrupted && !resume
    // Window rotation takes over the visible pose. Resetting here would
    // paint a flying card as a solid rest surface at its old coordinates.
    const handoff = windowLayout && interrupted && !play
    if (!resume) this.cancel(inPlaceReversal || handoff)
    if (handoff) this.reorder.releaseHold()
    if (!windowLayout) this.releaseRotationHold()
    if (handoff) {
      this.rotationHold = true
      for (const cell of this.cells) {
        if (cell.rig.active) cell.holdHeading = true
      }
    }
    this.anchor = anchor
    this.columns = this.count(this.minimum())
    this.mode = this.feed.mode
    const next = this.makePlane()
    const target = this.scrolling && refine ? old : next.offset(anchor, old, this.viewportHeight)
    const offset = Math.abs(target - old) < 1e-6 ? old : target
    if (handoff || this.rotationHold) this.prepareHandoffInk(next)
    const previousPlane = this.plane
    this.plane = next
    this.updating = true
    const origins = play ? feedOrigins(before, next, old, offset, this.viewportHeight, this.indices, previousPlane) : new Map<string, FeedBox>()
    const priorWindow = inPlaceReversal && previousPlane ?
      new Set<string>(previousPlane.window(old, this.viewportHeight, this.viewportHeight)) : undefined
    if (play) origins.forEach((start: FeedBox, id: string): void => {
      const end = next.boxes.get(id)
      const row = this.feed.rows.get(id)
      if (!end || !row) return
      // A new gesture inherits the live window, not every window visited
      // by interrupted flights. Keep both endpoint reserves and any path
      // crossing them, even if neither endpoint itself is on screen.
      if (priorWindow && !priorWindow.has(id) && id !== anchor?.id &&
        feedOutside(start, end, offset - this.viewportHeight, offset + 2 * this.viewportHeight)) {
        origins.delete(id)
        return
      }
      if (start.mode === end.mode && !start.travelling &&
        start.width === end.width && start.coverWidth === end.coverWidth && start.coverHeight === end.coverHeight) return
      if (!feedOutside(start, end, offset, offset + this.viewportHeight)) {
        this.measureFlight(start, end, row)
      }
    })
    const warm = new Set<string>()
    if (play && menu && sameRows) {
      const visible = next.window(offset, this.viewportHeight)
      if (visible.length > 0) {
        let first = Number.POSITIVE_INFINITY
        let last = -1
        for (const id of visible) {
          const index = this.indices.get(id)!
          first = Math.min(first, index)
          last = Math.max(last, index)
        }
        origins.forEach((start: FeedBox, id: string): void => {
          const index = this.indices.get(id)!
          const nearby = (index < first && index >= first - this.columns) ||
            (index > last && index <= last + this.columns)
          const end = next.boxes.get(id)
          if (nearby && end && feedOutside(start, end, offset, offset + this.viewportHeight)) warm.add(id)
        })
      }
    }
    this.moving = play
    if (play && !resume && !inPlaceReversal) this.reorder.hold(origins.size)
    // A taller document can require a larger scroll range. Extend it while
    // the old nodes still own their old positions. Publish the new content
    // origin and all compensated live boxes in one native transaction.
    const publish = (): void => {
      this.scrollY = offset
      // A clamped layout target is the next scroll origin, never reading progress.
      if (this.resizeFocus && offset !== old) this.resizeFocus.offset = offset
      if (offset !== old && this.waitForScrollToMountReserve !== undefined) {
        this.waitForScrollToMountReserve = offset
      }
      this.extent = next.height
      this.footer = next.footer
      // Prefetched rows are not painted endpoints (R74 f19–22). During play,
      // mount only the viewport and the cards already in flight.
      this.window(origins, play || outgoing || (!superseded && this.leaving.length > 0) ? 0 : this.viewportHeight,
        inPlaceReversal, play, this.moving ? 0 : PREFETCH_MOUNT_BATCH, warm)
      // Arm in the same transaction: ArkUI builds frame 0 once, directly with
      // rigActive=true (no bare target flash, no second full-tree rebuild).
      if (play && !resume) this.armWindow(origins, next, offset, interrupted)
      // A caption refinement can move the document origin before the
      // next tick (even while staggered cards are waiting at phase zero).
      // Compensate the live host with Scroll, without rearming its contents.
      if (resume && offset !== old) {
        for (const cell of this.cells) {
          const start = origins.get(cell.id)
          if (!start || !cell.rig.active) continue
          cell.rig.liveBox = start
          cell.rig.host.setTranslate(start.x, start.y)
        }
      }
      if (superseded) this.clearLeaving()
      if (reorder) {
        // Capture this batch only. A superseded spring must not release newer cards.
        let batch: FeedCell[] = []
        const finish = (): void => {
          if (this.leaving === batch) {
            if (this.mounted && !this.moving) this.window()
            this.clearLeaving()
          }
        }
        const painted = this.reorderRects(before, old)
        if (outgoing) {
          painted.forEach((rect: ReorderRect, key: string): void => {
            if (rect.y >= this.viewportHeight || rect.y + (rect.height ?? 0) <= 0) painted.delete(key)
          })
        }
        startReorder = this.reorder.prepare(this.getUIContext(), painted,
          this.reorderRects(this.current(), offset),
          (key: string): number => this.indices.get(key.slice(this.scope.length + 1)) ?? 0,
          { x: 0, y: 0, width: this.viewportWidth, height: this.viewportHeight }, stage,
          outgoing ? finish : undefined)
        if (outgoing && this.pendingReorder) {
          this.leaving = outgoing.filter((cell: FeedCell): boolean =>
            cell.box.y + cell.box.height > old && cell.box.y < old + this.viewportHeight &&
            !this.cells.includes(cell))
          batch = this.leaving
          for (const cell of this.leaving) {
            cell.leaving = true
            cell.measureKey = ''
            if (offset !== old) cell.box = feedAt(cell.box, cell.box.y + offset - old)
          }
        }
      }
      if (offset !== old) this.scroller.scrollTo({ xOffset: 0, yOffset: offset, animation: false })
    }
    if (windowLayout) {
      this.deferRest = true
      this.pendingRest = []
    }
    try {
      // The app motion preference controls our own springs. Do not
      // cancel the system rotation with a nested zero-duration transaction.
      if (windowLayout) {
        UIUtils.applySync(publish)
      } else if (offset === old) {
        publish()
      } else {
        this.getUIContext().animateTo({ duration: 0 }, (): void => {
          if (this.extent < offset + this.viewportHeight && offset > old) {
            try {
              UIUtils.applySync((): void => { this.extent = next.height })
              UIUtils.flushUIUpdates()
            } catch (_error) {
              this.extent = next.height
            }
          }
          let published = false
          try {
            UIUtils.applySync((): void => {
              published = true
              publish()
            })
          } catch (error) {
            if (published) throw error as Error
            publish()
          }
        })
      }
    } finally {
      this.updating = false
      if (this.deferRest) {
        this.deferRest = false
        const pending = this.pendingRest
        this.pendingRest = []
        for (const cell of pending) {
          cell.rig.flushDeferredAttributes()
          cell.captionExit?.host.flushNow()
        }
      }
    }
    if (previous !== this.pendingReorder) previous?.()
    if (!this.pendingReorder) startReorder()
    // Run outside the scroll transaction. All target heights enter the
    // same pending batch before the spring advances, even on reversal.
    if (play) {
      for (const cell of this.cells) {
        if (!cell.incoming || this.mode === ListMode.LIST) continue
        const end = next.boxes.get(cell.id)!
        const height = end.ink?.measuredHeight ??
          measureFeedCaption(this.getUIContext(), end, this.feed.rows.get(cell.id)!, this.tagSig, this.tagTranslation)
        if (this.reorder.feedTick) this.reorder.feedExtraMeasures++
        if (height > 0) this.record(cell.measureKey, height)
      }
    }
    if (resume) resume(next, origins)
    else if (play) this.play(next, origins, interrupted, modeChanged)
  }

  // Every retained cell of the new window starts the flight from its own
  // compensated origin. Offscreen deferred cards leave the rig so they can
  // never stay painted at a pre-scroll coordinate.
  private armWindow(origins: Map<string, FeedBox>, next: FeedPlane, offset: number, interrupted: boolean): void {
    for (const cell of this.cells) {
      const id = cell.id
      const from = origins.get(id)
      const end = next.boxes.get(id)
      if (!from || !end) continue
      if (!cell.focused && feedOutside(from, end, offset, offset + this.viewportHeight)) {
        if (cell.rig.active) {
          cell.rig.reset(from)
          cell.rigEpoch++
        }
        if (cell.box !== from) cell.box = from
        continue
      }
      this.armCellRig(cell, from, end, this.feed.rows.get(id), interrupted && cell.rig.active)
    }
  }

  // batch > 0 mounts at most that many new offscreen cells per frame while the
  // canvas rests and defers the rest to the next frames.
  private window(origins?: Map<string, FeedBox>, reserve: number = this.viewportHeight,
    preserveLiveBoxes: boolean = false, skipNewOffscreen: boolean = false, batch: number = 0,
    warm?: Set<string>): void {
    const plane = this.plane
    if (!plane) return
    // #859: switching a flying card's base in onDidScroll can expose its
    // old column for one frame, even with applySync. Only the frame clock
    // releases these instances. Newcomers already use document coordinates.
    const scrollingFlight = this.moving && !origins
    const settling = !origins && this.settling.length > 0
    const moving = this.moving && !scrollingFlight
    const ids = plane.window(this.scrollY, this.viewportHeight, reserve)
    if (scrollingFlight || settling) {
      for (const cell of settling ? this.settling : this.cells) {
        if ((settling || cell.inMotion) && !ids.includes(cell.id)) ids.push(cell.id)
      }
    }
    if (origins) origins.forEach((_box: FeedBox, id: string): void => {
      if (ids.indexOf(id) < 0) ids.push(id)
    })
    ids.sort((a: string, b: string): number => this.indices.get(a)! - this.indices.get(b)!)
    const existing = new Map<string, FeedCell>()
    for (const cell of this.leaving) existing.set(cell.id, cell)
    for (const cell of this.cells) existing.set(cell.id, cell)
    const cells: FeedCell[] = []
    const oldWarm = new Map<string, FeedCell>()
    if (this.warmScope === this.scope) {
      for (const cell of this.warmCells) oldWarm.set(cell.id, cell)
    }
    this.warmScope = this.scope
    const warmCells: FeedCell[] = []
    const revision = this.revision
    let fresh = 0
    let deferred = false
    for (const id of ids) {
      const end = plane.boxes.get(id)!
      const box = origins?.get(id) ?? end
      const prev = existing.get(id)
      const row = this.feed.rows.get(id)!
      const warmed = oldWarm.get(id)
      if (warmed) warmed.row = row
      const held = settling && prev !== undefined && this.settling.includes(prev)
      // A deferred card has no moving host. If either its stale slot or its
      // destination enters, let the ordinary static path place it immediately.
      if (prev && ((scrollingFlight && prev.inMotion) || (held && (prev.rig.active ||
        feedOutside(prev.box, end, this.scrollY, this.scrollY + this.viewportHeight))))) {
        cells.push(prev)
        continue
      }
      if ((skipNewOffscreen || this.waitForScrollToMountReserve !== undefined) && !prev &&
        !(this.moving && this.anchor?.id === id) &&
        feedOutside(box, end, this.scrollY, this.scrollY + this.viewportHeight)) {
        if (warmed || warm?.has(id)) {
          const cell = warmed ?? new FeedCell(id, box, this.shape + id, row)
          cell.box = box
          warmCells.push(cell)
        }
        continue
      }
      // Visible newcomers always mount now; only offscreen prefetch waits.
      if (batch > 0 && !prev && fresh >= batch &&
        feedOutside(box, end, this.scrollY, this.scrollY + this.viewportHeight)) {
        deferred = true
        if (warmed) {
          warmed.box = box
          warmCells.push(warmed)
        }
        continue
      }
      if (batch > 0 && !prev) fresh++
      const cell = prev ?? warmed ?? new FeedCell(id, box, this.shape + id, row)
      cell.row = row
      if (cell.leaving) {
        this.reorder.restoreDeparture(this.scope + ':' + id)
        cell.leaving = false
      }
      if (!preserveLiveBoxes && cell.box !== box && (this.moving || !feedSameSlot(cell.box, box))) cell.box = box
      if (preserveLiveBoxes) cell.rig.liveBox = box
      // Release only surviving cards, directly at their new geometry in
      // the window transaction. Detached cards keep their last drawn pose.
      if (!this.moving && cell.rig.active) {
        this.releaseCell(cell, end, this.deferRest)
        if (this.deferRest) this.pendingRest.push(cell)
      } else if (!moving && !cell.rig.active) {
        const selected = this.highlightPrimary && !!this.nav?.isPrimaryPaneGallerySelected?.(row.gid, row.token)
        if (cell.rig.liveBox !== cell.box || cell.rig.hasSelected !== selected) {
          const cardBg: ResourceColor = selected ? $r('app.color.navigation_item_selected') :
            (box.mode === ListMode.SIMPLE_LIST ? Color.Transparent : $r('app.color.card_background'))
          if (this.deferRest) cell.rig.deferAttributeWrites(true)
          try {
            cell.rig.applyRest(cell.box, selected, cardBg)
          } finally {
            if (this.deferRest) cell.rig.deferAttributeWrites(false)
          }
          if (this.deferRest) this.pendingRest.push(cell)
        }
      }
      if (this.deferRest) cell.captionExit?.project(end)
      if (!held && cell.inMotion !== moving) cell.inMotion = moving
      const focused = this.moving && this.anchor?.id === id
      if (cell.focused !== focused) cell.focused = focused
      this.destination(cell, end)
      cells.push(cell)
    }
    if (cells.length !== this.cells.length || cells.some((cell: FeedCell, i: number) => cell !== this.cells[i])) {
      this.cells = cells
    }
    if (warmCells.length !== this.warmCells.length ||
      warmCells.some((cell: FeedCell, i: number): boolean => cell !== this.warmCells[i])) this.warmCells = warmCells
    if (!this.moving || scrollingFlight) this.report()
    if (deferred && !scrollingFlight && !settling) {
      // Obsolete once anything else republished the window (it restores its own reserve).
      const scheduled = this.cells
      this.getUIContext().postFrameCallback(new FeedClock((): void => {
        if (this.mounted && !this.moving && this.revision === revision && this.cells === scheduled) {
          this.window(undefined, reserve, false, false, batch)
        }
      }))
    }
  }

  private report(): void {
    const plan = this.plane
    if (!plan) return
    const visible = plan.window(this.scrollY, this.viewportHeight)
    if (!visible.length) return
    const indices = visible.map((id: string): number => this.indices.get(id)!)
    const first = Math.min(...indices)
    const last = Math.max(...indices)
    const range = first + ':' + last
    if (range === this.range) return
    this.range = range
    this.onScrollIndex(first, last)
    const lead = isFeedRow(this.mode) ? 0 : this.mode === ListMode.GRID ? 4 : Math.max(4, 2 * this.columns)
    if (last >= this.feed.rows.size - 1 - lead && this.canStartBottomRefresh()) this.onLoad()
  }

  private destination(cell: FeedCell, end: FeedBox): void {
    if (end.mode === ListMode.LIST) cell.targetWidth = end.width
    cell.measureWidth = end.width - end.textX
    const natural = this.mode === ListMode.WATERFALL
    cell.measureKey = natural ? this.shape + cell.id : ''
    cell.targetKnown = this.measured.has(cell.measureKey)
  }

  private play(next: FeedPlane, origins: Map<string, FeedBox>, interrupted: boolean, modeChanged: boolean): void {
    const rev = this.revision
    const profile = appMotion()
    let first = -1
    let rank = 0
    const delays = this.cells.map((cell: FeedCell): number => {
      const box = origins.get(cell.id) ?? cell.rig.liveBox ?? cell.box
      const target = next.boxes.get(cell.id)!
      const visible = (value: FeedBox): boolean =>
        value.y < this.scrollY + this.viewportHeight && value.y + value.height > this.scrollY
      const delay = visible(box) || visible(target) ? MotionPolicy.delayFor(rank++) : 0
      // R69 213–221: only a fresh start should queue. A live neighbour
      // has already spent its stagger slot and must follow the reversal.
      // R120 891–901: changing mode can also interrupt a live card. Only
      // a pinch owns its anchor before movement; a new menu anchor may still be waiting.
      const resume = interrupted && (cell.advancing || (this.pinchChange && cell.focused))
      cell.advancing = false
      return resume ? 0 : delay
    })
    const progress = (elapsed: number, i: number): number => {
      const age = Math.max(0, elapsed - delays[i])
      const phase = 2 * Math.PI * age / (1000 * profile.response)
      const f = Math.sqrt(Math.max(0, 1 - profile.damping * profile.damping))
      const wave = f > 0 ? Math.cos(f * phase) + profile.damping * Math.sin(f * phase) / f : 1 + phase
      return age >= profile.duration(900) ? 1 : Math.min(1, 1 - Math.exp(-profile.damping * phase) * wave)
    }
    // Late natural measurements can change lanes and the scroll origin.
    // Rebase from what is painted, keeping the original clock, deadlines
    // and per-work stagger even if the retained window changes order.
    const indices = new Map<string, number>()
    this.cells.forEach((cell: FeedCell, i: number): void => { indices.set(cell.id, i) })
    const phaseFor = (id: string, elapsed: number): number => {
      const index = indices.get(id)
      return progress(elapsed, index ?? 0)
    }
    const base = new Map<string, number>()
    let lastElapsed = 0
    let retargets = 0
    // Keep all nodes and their destination measurements. Only publish
    // geometry for paths that can reach this viewport. A rebase or
    // interruption needs the logical pose, not the last offscreen write.
    const deferred = new Set<string>()
    const offstage = new Set<string>()
    const progressSinceBase = (id: string, phase: number): number => {
      const start = base.get(id) ?? 0
      return phase >= 1 ? 1 : (phase - start) / (1 - start)
    }
    const pose = (id: string): FeedBox => feedInterpolate(origins.get(id)!, next.boxes.get(id)!,
      progressSinceBase(id, phaseFor(id, lastElapsed)))
    this.deferredPose = (id: string): FeedBox | undefined => deferred.has(id) || offstage.has(id) ? pose(id) : undefined
    const classify = (): void => {
      for (const cell of this.cells) {
        if (!indices.has(cell.id)) continue
        const id = cell.id
        const from = origins.get(id)!
        const end = next.boxes.get(id)!
        if (!cell.focused && feedOutside(from, end,
          this.scrollY, this.scrollY + this.viewportHeight)) {
          offstage.delete(id)
          deferred.add(id)
          // Never leave an offscreen deferred card stranded at a stale pre-scroll rig coordinate.
          if (cell.rig.active) {
            cell.rig.reset(from)
            cell.rigEpoch++
          }
          if (cell.box !== from) cell.box = from
        } else if (deferred.delete(id) || offstage.delete(id)) {
          // Scrolling may expose a retained node between spring ticks.
          const row = this.feed.rows.get(id)
          if (row && !end.ink && (from.travelling || from.mode !== end.mode)) this.measureFlight(from, end, row)
          const live = pose(id)
          this.armCellRig(cell, live, end, row, interrupted && cell.rig.active)
        } else if (!cell.rig.active) {
          const row = this.feed.rows.get(id)
          this.armCellRig(cell, from, end, row, interrupted && cell.rig.active)
        }
      }
    }
    classify()
    this.viewportMoved = classify
    this.retarget = (plane: FeedPlane, live: Map<string, FeedBox>): void => {
      retargets++
      next = plane
      origins = live
      for (const cell of this.cells) {
        if (!live.has(cell.id)) continue
        if (!indices.has(cell.id)) indices.set(cell.id, 0)
        base.set(cell.id, phaseFor(cell.id, lastElapsed))
      }
      deferred.clear()
      offstage.clear()
      classify()
    }
    const tick = (): void => {
      if (rev !== this.revision) return
      if (this.pendingMeasure && !this.scrolling) {
        this.relayout(true, this.anchor, true)
        if (rev !== this.revision) return
      }
      // R96: the first vsync can predate target measurement by hundreds of ms.
      // Start at the actual publication, using one monotonic clock for all cells.
      const time = systemDateTime.getUptime(systemDateTime.TimeType.ACTIVE, true)
      if (first < 0) {
        first = time
        // R100: switching modes can still measure the outgoing and incoming
        // layouts after onFrame (403 ms before the first grid → waterfall draw).
        // Stamp that first draw once, never re-time a running spring or a pinch
        // or a mid-flight reversal (which already has live mounted rigs).
        const ui = this.getUIContext()
        if (modeChanged && !interrupted && ui.getUIObserver) {
          const observer = ui.getUIObserver()
          const begin = (): void => {
            if (rev !== this.revision) return
            first = systemDateTime.getUptime(systemDateTime.TimeType.ACTIVE, true)
            this.detachFirstDraw?.()
          }
          this.detachFirstDraw = (): void => {
            observer.off('willDraw', begin)
            this.detachFirstDraw = undefined
          }
          observer.on('willDraw', begin)
        }
      } else {
        this.detachFirstDraw?.()
      }
      const elapsed = (time - first) / 1000000
      let done = true
      for (const cell of this.cells) {
        if (indices.has(cell.id) && phaseFor(cell.id, elapsed) < 1) {
          done = false
          break
        }
      }
      const interval = elapsed - lastElapsed
      lastElapsed = elapsed
      const record = this.active ? this.reorder.feedTick : undefined
      const at = record ? Date.now() : 0
      let poses = ''
      this.cells.forEach((cell: FeedCell): void => {
        if (!indices.has(cell.id)) return
        const phase = phaseFor(cell.id, elapsed)
        cell.advancing = false
        if (deferred.has(cell.id)) return
        const t = progressSinceBase(cell.id, phase)
        // Crossings are intentional. Both axes and cover geometry follow
        // the same spring from the live pose, independent of neighbours.
        const from = cell.rig.liveBox ?? cell.box
        if (t > 0) {
          const originBox = origins.get(cell.id)!
          const endBox = next.boxes.get(cell.id)!
          const effectiveT = t >= 1 && (originBox.mode !== endBox.mode || originBox.travelling || originBox.ink || endBox.ink) ?
            1 - 1e-6 : t
          const current = feedInterpolate(originBox, endBox, effectiveT)
          // R103: an item may leave long before its staggered neighbours.
          // Publish its actual exit frame, then keep only the clock running
          // offscreen. Scroll and reversal still read the exact live pose.
          // After cancel() no spring callback can catch an offstage host up
          // on reverse scroll. Give it its final pose on the original clock.
          if (!done && !cell.focused && ((current.y >= this.scrollY + this.viewportHeight &&
            from.y >= this.scrollY + this.viewportHeight) ||
            (current.y + current.height <= this.scrollY && from.y + from.height <= this.scrollY))) {
            offstage.add(cell.id)
            return
          }
          offstage.delete(cell.id)
          cell.rig.apply(current)
          cell.advancing = phase < 1 && (from.x !== current.x || from.y !== current.y ||
            from.width !== current.width || from.height !== current.height)
        }
        const live = cell.rig.liveBox ?? cell.box
        if (record && live.y < this.scrollY + this.viewportHeight &&
          live.y + live.height > this.scrollY) {
          poses += cell.id + ',' + live.x.toFixed(2) + ',' + (live.y - this.scrollY).toFixed(2) + ',' +
            live.width.toFixed(2) + ',' + live.height.toFixed(2) + ',' + phase.toFixed(4) + '|'
        }
        if (cell.focused && this.reorder.feedSample) {
          const index = indices.get(cell.id) ?? 0
          this.reorder.feedSample(this.scope, cell.id, rev, elapsed, delays[index], retargets,
            live.x, live.coverWidth, phase)
        }
      })
      if (record) {
        record(this.scope, at, rev, elapsed, interval, retargets, this.reorder.feedMeasures,
          this.reorder.feedExtraMeasures, poses)
        this.reorder.feedMeasures = 0
        this.reorder.feedExtraMeasures = 0
      }
      if (!done) {
        this.getUIContext().postFrameCallback(new FeedClock(tick))
        return
      }
      if (this.moving) this.reorder.releaseHold()
      this.cancel(true)
      this.moving = false
      const settledRevision = this.revision
      this.onLayoutSettled()
      if (!this.mounted || this.revision !== settledRevision) return
      // The cards already rest at their final pose. They return to the static
      // layout a few per frame instead of one long rebuild, then the prefetch
      // window returns the same way instead of one synchronous three-screen build.
      this.settling = this.cells.filter((cell: FeedCell): boolean => cell.rig.active || cell.inMotion)
      this.prefetchPending = true
      this.settleStep()
    }
    this.getUIContext().postFrameCallback(new FeedClock(tick))
  }

  private beginPinch(x: number, y: number): void {
    this.pinchMode = this.mode
    this.initialOverride = this.list.overrideWidthFor(this.mode)
    this.startWidth = this.minimum()
    this.committed = false
    this.pinch = undefined
    if (isFeedRow(this.mode)) return
    const boxes = this.current()
    const previous = Math.abs(x - this.pinchX) < T.GALLERY_GRID_GAP ? this.lastPinch?.id : undefined
    this.pinchX = x
    const anchor = feedAnchor(boxes, this.scrollY, x, y, previous)
    if (!anchor) return
    const box = boxes.get(anchor.id)!
    if (anchor.id !== previous && (x < box.x || x > box.x + box.width)) return
    if (y + this.scrollY < box.y || y + this.scrollY > box.y + box.height) return
    this.pinch = anchor
  }

  // As in Koma LibraryCoverGridAdjustment, only End commits. Cancel restores
  // the raw override (including the default sentinel) without writing preferences.
  private cancelPinch(): void {
    const mode = this.pinchMode
    if (!mode) return
    this.pinchMode = ''
    this.pinchChange = mode === this.mode && mode === this.feed.mode && this.columns !== this.count(this.startWidth)
    this.pinch = this.pinchChange ? this.lastPinch : undefined
    this.list.setWidthFor(mode, this.initialOverride)
  }

  private updatePinch(scale: number): void {
    if (isFeedRow(this.mode) || this.committed || !this.startWidth) return
    const value = clampColumnWidth(this.startWidth * scale)
    const count = this.count(value)
    if (count !== this.columns) {
      this.committed = true
      this.pinchChange = true
      this.lastPinch = this.pinch
      try {
        this.getUIContext().getPromptAction().showToast({ message: count > this.columns ?
          $r('app.string.column_density_more') : $r('app.string.column_density_fewer') })
      } catch (_error) {
        // Width persistence does not depend on the optional toast.
      }
    }
    this.list.setWidthFor(this.mode, value)
  }

  // Move the original point through the viewport. A gap or caption can put
  // another cover nearer the centre even though the reader never crossed it.
  private followReadingPoint(focus: ResizeFocus, y: number): boolean {
    const plane = this.plane
    const box = plane?.boxes.get(focus.id)
    if (!plane || !box || y <= 0) return false
    const height = this.viewportHeight
    const offset = Math.max(0, Math.min(y, plane.height - height))
    const moved = focus.scrollFraction + (offset - focus.offset) / height
    const top = box.y + box.insetY
    const point = top + box.coverHeight * focus.fraction
    const projected = focus.viewportFraction - moved
    if (point < offset || point > offset + height || projected < 0 || projected > 1) return false
    // A different column may already have occupied the centre at reflow.
    // Yield only if the new reading candidate actually entered during this scroll.
    const end = point + moved * height
    if (end < top || end > top + box.coverHeight) {
      const candidate = this.center()
      const other = candidate ? plane.boxes.get(candidate.id) : undefined
      if (other && other !== box) {
        const edge = other.y + other.insetY
        const bottom = edge + other.coverHeight
        if (moved > 0 ? edge > point && edge <= end : bottom < point && bottom >= end) return false
      }
    }
    focus.offset = offset
    focus.scrollFraction = moved
    return true
  }

  private scroll(state: ScrollState): void {
    if (!this.mounted || this.updating) return
    const y = this.scroller.currentOffset().yOffset
    if (y !== this.scrollY) {
      this.stopPendingReorder()
      // Relayout records its scrollTo target before the native callback.
      // Ignore residual rounding on the physical pixel grid.
      const actualScroll = Math.abs(this.getUIContext().vp2px(y - this.scrollY)) > 1
      const reserveOrigin = this.waitForScrollToMountReserve
      const restoreReserve = reserveOrigin !== undefined &&
        Math.abs(this.getUIContext().vp2px(y - reserveOrigin)) > 1
      if (actualScroll || restoreReserve) this.releaseRotationHold()
      if (restoreReserve) this.waitForScrollToMountReserve = undefined
      this.scrollY = y
      const focus = this.resizeFocus
      if (focus && (state !== ScrollState.Idle || actualScroll || restoreReserve) &&
        (!focus.followScroll || !this.followReadingPoint(focus, y))) this.resizeFocus = undefined
      if (this.moving) {
        this.anchor = undefined
        this.viewportMoved?.()
      }
      if (this.moving || this.settling.length || restoreReserve) {
        this.window(undefined, this.viewportHeight, false, false, PREFETCH_MOUNT_BATCH)
      } else this.window()
    }
    // The canvas follows the spring. Home tab visibility follows only in-range movement.
    this.onDidScroll(Math.max(0, Math.min(y, this.extent - this.viewportHeight)), state)
  }

  private renderCells(): FeedCell[] {
    const resident = this.warmScope === this.scope && this.warmCells.length > 0 ?
      this.cells.concat(this.warmCells).sort((a: FeedCell, b: FeedCell): number =>
      this.indices.get(a.id)! - this.indices.get(b.id)!) : this.cells
    if (!this.leaving.length) return resident
    return resident.concat(this.leaving.filter((cell: FeedCell): boolean => cell.leaving))
  }

  build() {
    if (this.emptyMessage && !this.leaving.length) {
      CardEmptyState({ message: this.emptyMessage })
    } else {
      this.ListSurface()
    }
  }

  @Builder
  private ListSurface() {
    PullRefresh({
      scroller: this.scroller,
      controller: this.controller,
      indicatorTop: this.layout.topAvoidHeight + T.TITLE_BAR_HEIGHT / 2 + this.topPadding,
      bottomIndicatorBottom: this.layout.bottomAvoidHeight + this.bottomPadding,
      onRefresh: () => this.onRefresh(),
      onBottomRefresh: () => this.onBottomRefresh(),
      canStartBottomRefresh: () => this.canStartBottomRefresh(),
      onScrollEnableChange: (enabled: boolean) => { this.scrollEnabled = enabled },
      onNativeSpringEdgesChange: (edges: number) => { this.edges = edges },
    }) {
      Scroll(this.scroller) {
        Stack({ alignContent: Alignment.TopStart }) {
          ForEach(this.renderCells(), (cell: FeedCell) => {
            Stack({ alignContent: Alignment.TopStart }) {
              GalleryFeedCard({ highlightPrimary: this.highlightPrimary, cell: cell, feed: this.feed, scope: this.scope,
                tagSig: this.tagSig, tagTranslation: this.tagTranslation,
                measured: (key: string, height: number) => this.record(key, height) })
            }
            // The data-reorder modifier only owns ordinary page replacement.
            // During active layout/column motion, cell.rig.host drives translate
            // directly on the render layer without @Trace rerender or FlushLayout.
            .id(this.scope + ':' + cell.id + ':item')
            .width(this.cellRigActive(cell) ? cell.rig.hostW : cell.box.width)
            .height(this.cellRigActive(cell) ? cell.rig.hostH : cell.box.height)
            .attributeModifier(this.cellRigActive(cell) ? cell.rig.host :
              this.reorder.canvasItemModifierFor(this.scope + ':' + cell.id))
            .zIndex(cell.leaving ? -1 : cell.focused ? 1 : 0)
            .hitTestBehavior(this.warmCells.includes(cell) ? HitTestMode.BLOCK_DESCENDANTS :
              cell.leaving ? HitTestMode.None : HitTestMode.Default)
            .accessibilityLevel(cell.leaving || this.warmCells.includes(cell) ? 'no-hide-descendants' : 'auto')
            .position(this.cellRigActive(cell) ?
              { x: cell.rig.host.baseX, y: cell.rig.host.baseY } : { x: cell.box.x, y: cell.box.y })
            .onClick(() => {
              if (cell.leaving || this.warmCells.includes(cell)) return
              const row = this.feed.rows.get(cell.id)
              if (!row) return
              // A retained page can lose the foreground without a Navigation push.
              // Paging may replace the row object while keeping the same work.
              const gid = cell.id
              const token = row.token
              this.open(row, cell.mode, (): boolean =>
                this.mounted && this.active && this.feed.rows.get(gid)?.token === token)
            })
          }, (cell: FeedCell): string => this.scope + ':' + cell.id)
          if (!this.emptyMessage) {
            LoadingFooter({ isLoading: this.footerIsLoading, hasMore: this.footerHasMore,
              isError: this.footerIsError, onRetry: () => this.onFooterRetry() })
              .position({ x: 0, y: this.footer })
          }
        }
        .width('100%')
        .height(this.extent)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.TopStart)
      .scrollBar(BarState.Off)
      .backToTop(this.backToTop)
      .enableScrollInteraction(this.scrollEnabled)
      .edgeEffect(this.edges === 0 ? EdgeEffect.None : EdgeEffect.Spring,
        { alwaysEnabled: true, effectEdge: this.edges || EffectEdge.END })
      .clip(false)
      .gesture(PinchGesture({ fingers: 2 })
        .onActionStart((event: GestureEvent) => this.beginPinch(event.pinchCenterX, event.pinchCenterY))
        .onActionUpdate((event: GestureEvent) => this.updatePinch(event.scale))
        .onActionEnd(() => {
          this.pinchMode = ''
          if (!isFeedRow(this.mode)) {
            ListModeSettings.setColumnWidth(this.getUIContext().getHostContext() as common.UIAbilityContext,
              this.mode, this.minimum())
          }
          if (!this.committed) this.pinch = undefined
        })
        .onActionCancel(() => { this.cancelPinch() }))
      .onVisibleAreaChange([0], (_expanding: boolean, ratio: number) => {
        this.inViewport = ratio > 0
        if (this.inViewport) this.syncRetainedLayout()
      })
      .onSizeChange((_old: SizeOptions, area: SizeOptions) => {
        this.surfaceSized(Number.parseFloat(`${area.width}`), Number.parseFloat(`${area.height}`))
      })
      .onAreaChange((_old: Area, area: Area) => {
        this.viewport = viewportFromArea(area)
        if (this.viewport) this.resize(this.viewport.width, this.viewport.height)
      })
      .onReachEnd(() => { if (this.plane && this.canStartBottomRefresh()) this.onLoad() })
      .onScrollStart(() => {
        // Never carry a previous scroll's preference into a new gesture.
        if (this.resizeFocus) this.resizeFocus.followScroll = false
        this.scrolling = true
      })
      .onScrollStop(() => { this.scrollStopped() })
      .onDidScroll((_x: number, _y: number, state: ScrollState) => this.scroll(state))
      .onWillScroll((_x: number, _y: number, _state: ScrollState, source: ScrollSource) => {
        if (isUserScrollSource(source)) {
          this.lastPinch = undefined
          this.onUserScroll()
        }
      })
    }
  }
}
