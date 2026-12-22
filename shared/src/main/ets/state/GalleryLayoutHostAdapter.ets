import { UIContext } from '@kit.ArkUI'
import {
  GalleryBox,
  GalleryLayoutHost,
  GalleryLayoutItem,
  GalleryLayoutMotionController,
  GalleryLayoutViewport,
  GalleryMotionPlan,
  GalleryMotionSink,
  GalleryPose,
  GalleryViewportAdapter,
  activeGalleryLayoutHost,
  bindGalleryLayoutHost,
  galleryMeasuredBox,
  unbindGalleryLayoutHost,
} from './GalleryLayoutMotion'
import { GalleryListReorderState } from './GalleryListReorderState'
import { connectMotionSettings } from './MotionSettings'
import { isFeedRow, isFeedOverlay, isGalleryFeedMode, ListMode } from './ListModeState'
import { GalleryDetailTransitionCoordinator } from '../navigation/GalleryDetailTransitionCoordinator'

// Shared adapter extracted from the gallery list body so Home/Toplist/Favorites/Search use one host
// implementation (controller + sink + viewport + reveal + binding lifecycle) instead of copying it.
// The motion math stays in GalleryLayoutMotion (ported from Koma's LibraryGridMotion); each page owns
// one controller, mirroring Koma pages owning one LibraryGridMotion instance.

/** Maps the controller's Koma pose plan onto the shared list reorder pose states. */
export class GalleryLayoutMotionSink implements GalleryMotionSink {
  private readonly state: GalleryListReorderState

  constructor(state: GalleryListReorderState) {
    this.state = state
  }

  begin(plan: GalleryMotionPlan): void {
    this.state.beginMotionPlan(plan)
  }

  applyItem(_index: number, id: string, pose: GalleryPose): void {
    this.state.applyMotionItem(id, pose)
  }

  applyPart(id: string, part: string, pose: GalleryPose): void {
    this.state.applyMotionPart(id, part, pose)
  }

  finish(): void {
    this.state.finishMotionPlan()
  }

  hold(items: number): void {
    this.state.hold(items)
  }

  releaseHold(): void {
    this.state.releaseHold()
  }

  syncCoverHeights(items: GalleryLayoutItem[]): void {
    for (let i = 0; i < items.length; i++) {
      const cover: GalleryBox | undefined = items[i].parts.get('cover')
      if (cover !== undefined && cover.height > 0) {
        this.state.setCoverHeight(items[i].id, cover.height)
      }
    }
  }
}

/**
 * Part node ids for the Koma measuredBox path, shared by every gallery list surface.
 * Grid: the cover box is the card cover Stack that also carries the detail-transition source id;
 * waterfall/compact/cover-wall/list/simple rows tag their cover wrapper with `${workId}:cover`.
 * The image part is the bitmap surface (`-cover` id) in both.
 */
export function galleryLayoutPartNodeId(scope: string, mode: string, workId: string,
  part: string): string | undefined {
  const sep: number = workId.lastIndexOf(':')
  if (sep < 0 || sep + 1 >= workId.length) {
    return undefined
  }
  const gid: string = workId.substring(sep + 1)
  if (part === 'title') {
    return `${workId}:title`
  }
  if (part === 'image') {
    return GalleryDetailTransitionCoordinator.sourceCoverId(scope, mode, gid)
  }
  if (part === 'cover') {
    if (mode === ListMode.GRID) {
      return GalleryDetailTransitionCoordinator.sourceId(scope, mode, gid)
    }
    return `${workId}:cover`
  }
  return undefined
}

/**
 * Koma replaceList measurement for lazily built lists: LazyForEach only builds the visible rows on
 * the swap frame, so the old layout's works that land below the List viewport have no nodes yet.
 * Scroll them into view synchronously, read their target boxes, then restore the original offset.
 */
export function revealGalleryLayoutItems(ui: UIContext, mode: string, scroller: Scroller,
  safeYOffset: () => number, anchorIndexOfItemId: (id: string) => number,
  partNodeId: (workId: string, part: string) => string | undefined,
  missingIds: string[]): GalleryLayoutItem[] {
  if (mode !== ListMode.LIST && mode !== ListMode.SIMPLE_LIST) {
    return []
  }
  const startOffset: number = Math.max(0, safeYOffset())
  const ordered: string[] = missingIds.slice()
  ordered.sort((a: string, b: string): number => anchorIndexOfItemId(a) - anchorIndexOfItemId(b))
  const readCover = (id: string): GalleryBox | undefined => {
    const nid: string | undefined = partNodeId(id, 'cover')
    return nid === undefined ? undefined : galleryMeasuredBox(ui, nid)
  }
  // Pass 1: scroll lazily built rows into view so their nodes exist (cached hold keeps them mounted).
  for (let k: number = 0; k < ordered.length; k++) {
    const id: string = ordered[k]
    if (readCover(id) !== undefined) continue
    const index: number = anchorIndexOfItemId(id)
    if (index < 0) continue
    const raw: number = index + 1
    ui.animateTo({ duration: 0 }, (): void => {
      try {
        scroller.scrollToIndex(raw, false, ScrollAlign.START)
      } catch (_error) {
      }
    })
  }
  // Pass 2: restore the scroll offset before reading the target geometry, so every box is in the
  // settled viewport coordinates.
  for (let attempt: number = 0; attempt < 3; attempt++) {
    const cur: number = Math.max(0, safeYOffset())
    if (Math.abs(cur - startOffset) <= 0.25) break
    const attemptIndex: number = attempt
    ui.animateTo({ duration: 0 }, (): void => {
      try {
        if (attemptIndex === 0) {
          scroller.scrollTo({ xOffset: 0, yOffset: startOffset, animation: false })
        } else if (startOffset <= 0.25) {
          scroller.scrollToIndex(0, false, ScrollAlign.START)
        } else {
          scroller.scrollBy(0, startOffset - cur)
        }
      } catch (_error) {
      }
    })
  }
  const out: GalleryLayoutItem[] = []
  for (let k: number = 0; k < ordered.length; k++) {
    const id: string = ordered[k]
    const index: number = anchorIndexOfItemId(id)
    if (index < 0) continue
    const raw: number = index + 1
    const cover: GalleryBox | undefined = readCover(id)
    if (cover === undefined) continue
    const parts: Map<string, GalleryBox> = new Map<string, GalleryBox>()
    const partNames: string[] = ['cover', 'image', 'title']
    for (let p: number = 0; p < partNames.length; p++) {
      const nid: string | undefined = partNodeId(id, partNames[p])
      if (nid === undefined) continue
      const b: GalleryBox | undefined = galleryMeasuredBox(ui, nid)
      if (b !== undefined) parts.set(partNames[p], b)
    }
    if (!parts.has('cover')) continue
    let rect: GalleryBox = parts.get('cover') as GalleryBox
    try {
      const r = scroller.getItemRect(raw)
      if (r !== undefined && r !== null) {
        const w: number = Number.parseFloat(`${r.width}`)
        const h: number = Number.parseFloat(`${r.height}`)
        if (w > 0 && h > 0) {
          rect = {
            x: Number.parseFloat(`${r.x}`),
            y: Number.parseFloat(`${r.y}`),
            width: w,
            height: h,
          }
        }
      }
    } catch (_error) {
    }
    out.push({ index: index, id: id, rect: rect, parts: parts })
  }
  return out
}

/**
 * One reusable foreground gallery layout host (controller + sink + viewport + reveal + binding).
 * Each page activates its own adapter with a unique owner key only while that surface is visible
 * (root tab + destination depth / nav destination shown). Koma keeps one LibraryGridMotion per page;
 * this adapter is the NextE equivalent so Home/Toplist/Favorites/Search never duplicate host code.
 */
export class GalleryLayoutHostAdapter implements GalleryLayoutHost {
  ownerKey: string = ''
  scrollerKey: string = ''
  private readonly layoutMotionController: GalleryLayoutMotionController = new GalleryLayoutMotionController()
  private readonly motionSink: GalleryMotionSink
  private readonly uiFn: () => UIContext
  private readonly scopeFn: () => string
  private readonly modeFn: () => string
  private readonly itemCountFn: () => number
  private readonly windowHeightFn: () => number
  private readonly scrollerFn: () => Scroller
  private readonly anchorItemIdAtFn: (index: number) => string
  private readonly anchorIndexOfItemIdFn: (id: string) => number
  private readonly visibleStartFn: () => number
  private readonly visibleEndFn: () => number
  private readonly rootNodeIdFn?: () => string
  private readonly permanentFeed: boolean
  private boundOwnerKey: string = ''

  constructor(state: GalleryListReorderState, uiFn: () => UIContext, scopeFn: () => string,
    modeFn: () => string, itemCountFn: () => number, windowHeightFn: () => number,
    scrollerFn: () => Scroller, anchorItemIdAtFn: (index: number) => string,
    anchorIndexOfItemIdFn: (id: string) => number, visibleStartFn: () => number,
    visibleEndFn: () => number, rootNodeIdFn?: () => string, permanentFeed: boolean = false) {
    this.permanentFeed = permanentFeed
    this.motionSink = new GalleryLayoutMotionSink(state)
    this.uiFn = uiFn
    this.scopeFn = scopeFn
    this.modeFn = modeFn
    this.itemCountFn = itemCountFn
    this.windowHeightFn = windowHeightFn
    this.scrollerFn = scrollerFn
    this.anchorItemIdAtFn = anchorItemIdAtFn
    this.anchorIndexOfItemIdFn = anchorIndexOfItemIdFn
    this.visibleStartFn = visibleStartFn
    this.visibleEndFn = visibleEndFn
    this.rootNodeIdFn = rootNodeIdFn
  }

  ui(): UIContext {
    return this.uiFn()
  }

  ownsFeedPlane(): boolean {
    const mode = this.modeFn()
    return this.permanentFeed && isGalleryFeedMode(mode)
  }

  viewport(): GalleryLayoutViewport {
    const scope: string = this.scopeFn()
    const initialMode: string = this.modeFn()
    const retained = this.permanentFeed && isGalleryFeedMode(initialMode)
    const scroller: Scroller = this.scrollerFn()
    return new GalleryViewportAdapter(
      `${scope}:${initialMode}`,
      this.itemCountFn(),
      this.windowHeightFn(),
      connectMotionSettings().layoutMotion,
      (index: number): GalleryBox | undefined => {
        try {
          const raw: number = index + 1
          const rect = scroller.getItemRect(raw)
          if (rect === undefined || rect === null) {
            return undefined
          }
          const w: number = Number.parseFloat(`${rect.width}`)
          const h: number = Number.parseFloat(`${rect.height}`)
          if (!(w > 0 && h > 0)) {
            return undefined
          }
          return {
            x: Number.parseFloat(`${rect.x}`),
            y: Number.parseFloat(`${rect.y}`),
            width: w,
            height: h,
          }
        } catch (_error) {
          return undefined
        }
      },
      (index: number): string | undefined => {
        const id: string = this.anchorItemIdAtFn(index)
        return id.length > 0 ? id : undefined
      },
      (workId: string, part: string): string | undefined =>
        galleryLayoutPartNodeId(scope, this.modeFn(), workId, part),
      (): number => {
        const offset: number = this.safeYOffset()
        return offset > 0 ? offset : 0
      },
      (dy: number): void => {
        try {
          scroller.scrollBy(0, dy)
        } catch (_error) {
        }
      },
      (): number => Math.floor((this.visibleStartFn() + this.visibleEndFn()) / 2),
      (missingIds: string[]): GalleryLayoutItem[] => {
        const currentMode: string = this.modeFn()
        // Same native tree: scrolling through missing list rows would evict
        // the visible works we just retained. Only swapped Lists need reveal.
        if (this.permanentFeed && isGalleryFeedMode(currentMode)) return []
        return revealGalleryLayoutItems(
          this.uiFn(),
          currentMode,
          scroller,
          (): number => this.safeYOffset(),
          this.anchorIndexOfItemIdFn,
          (workId: string, part: string): string | undefined =>
            galleryLayoutPartNodeId(scope, currentMode, workId, part),
          missingIds,
        )
      },
      (): boolean => {
        const currentMode: string = this.modeFn()
        return !this.permanentFeed && isFeedRow(currentMode)
      },
      (): GalleryBox | undefined => {
        if (this.rootNodeIdFn === undefined) return undefined
        const nodeId: string = this.rootNodeIdFn()
        if (nodeId.length === 0) return undefined
        return galleryMeasuredBox(this.uiFn(), nodeId)
      },
      (index: number): void => {
        try {
          scroller.scrollToIndex(index + 1, false, ScrollAlign.CENTER)
        } catch (_error) {
        }
      },
      (): boolean => {
        const mode = this.modeFn()
        return !this.permanentFeed && (mode === ListMode.WATERFALL || isFeedOverlay(mode))
      },
      (): boolean => this.modeFn() === ListMode.WATERFALL_COMPACT,
      (): boolean => {
        const mode = this.modeFn()
        return retained && isGalleryFeedMode(mode)
      },
      (): boolean => retained && initialMode === ListMode.WATERFALL && this.modeFn() === ListMode.WATERFALL,
    )
  }

  controller(): GalleryLayoutMotionController {
    return this.layoutMotionController
  }

  sink(): GalleryMotionSink {
    return this.motionSink
  }

  pivot(): number {
    const mid: number = Math.floor((this.visibleStartFn() + this.visibleEndFn()) / 2)
    const last: number = Math.max(0, this.itemCountFn() - 1)
    return Math.max(0, Math.min(mid, last))
  }

  partNodeId(workId: string, part: string): string | undefined {
    return galleryLayoutPartNodeId(this.scopeFn(), this.modeFn(), workId, part)
  }

  // The bound map is the foreground registry: pages call activate only while visible/active and
  // deactivate when hidden, so a retained background page can never answer a menu/pinch/global change.
  activate(ownerKey: string): void {
    if (ownerKey.length === 0) {
      this.deactivate()
      return
    }
    if (this.boundOwnerKey === ownerKey && activeGalleryLayoutHost(ownerKey) === this) {
      return
    }
    if (this.boundOwnerKey.length > 0) {
      if (activeGalleryLayoutHost(this.boundOwnerKey) === this) {
        unbindGalleryLayoutHost(this.boundOwnerKey)
      }
    }
    this.ownerKey = ownerKey
    this.scrollerKey = this.scopeFn()
    this.boundOwnerKey = ownerKey
    bindGalleryLayoutHost(this)
  }

  deactivate(): void {
    if (this.boundOwnerKey.length > 0) {
      // Only remove our own registration: a replacement host that reused the key must survive an old
      // page instance's teardown.
      if (activeGalleryLayoutHost(this.boundOwnerKey) === this) {
        unbindGalleryLayoutHost(this.boundOwnerKey)
      }
      this.boundOwnerKey = ''
    }
    this.ownerKey = ''
    this.scrollerKey = ''
  }

  isBound(): boolean {
    return this.boundOwnerKey.length > 0
  }

  resetMotion(): void {
    this.layoutMotionController.reset()
  }

  private safeYOffset(): number {
    try {
      return this.scrollerFn().currentOffset().yOffset
    } catch (_error) {
      return -1
    }
  }
}
