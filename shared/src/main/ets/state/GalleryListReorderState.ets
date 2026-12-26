import { curves, UIContext } from '@kit.ArkUI'
import { appMotion, AppMotionProfile, MotionPolicy, MOTION_STAGGER_MAX_RANK, connectMotionSettings } from './MotionSettings'
import { GalleryMotionPlan, GalleryMotionStep, GalleryPose } from './GalleryLayoutMotion'

/**
 * GalleryLayoutMotionController owns the measured layout plan. A scoped work id binds
 * the item, cover, clipped image and text to the same spring. A new plan replaces every
 * provisional pose, including parts no longer present. Ordinary data reorders use apply().
 */

export interface ReorderRect {
  x: number
  y: number
  /** Optional box size. Required for a cover/aspect change to animate part geometry. */
  width?: number
  height?: number
}

/** Per-part transform driven by the reorder coordinator. Identity leaves the part untouched. */
@ObservedV2
export class ReorderPoseState {
  @Trace x: number = 0
  @Trace y: number = 0
  @Trace sx: number = 1
  @Trace sy: number = 1
  @Trace alpha: number = 1
  @Trace radiusScale: number = 1
  @Trace active: boolean = false
  @Trace width: number = 0
  @Trace height: number = 0
}

/**
 * AttributeModifier for one item. `kind` selects the applied transform:
 *  - 'item': translate + opacity (the whole list item container)
 *  - 'cover': translate only. Its 'image' child scales about the top-left corner.
 *  - 'title': translate only — text is never scaled
 */
export class ReorderPoseModifier implements AttributeModifier<CommonAttribute> {
  private readonly state: ReorderPoseState
  private readonly kind: string
  private readonly baseRadius: number

  // One-shot receipt, deliberately unobserved. A state write is not an attribute application.
  onApplied?: () => void
  resetsCanvasHost: boolean = false
  private readonly bottomRadius: number

  constructor(state: ReorderPoseState, kind: string, baseRadius: number, bottomRadius: number = baseRadius) {
    this.state = state
    this.kind = kind
    this.baseRadius = baseRadius
    this.bottomRadius = bottomRadius
  }

  applyNormalAttribute(node: CommonAttribute): void {
    const s: ReorderPoseState = this.state
    if (this.kind === 'feedItem') {
      node.responseRegion({ x: 0, y: 0, width: s.active ? `${s.sx * 100}%` : '100%',
        height: s.active ? `${s.sy * 100}%` : '100%' })
    }
    if (this.kind === 'feed') {
      // Resize the real clip. Scaling a subtree would stretch a landscape
      // bitmap whenever only its letterbox height changes.
      node.position({ x: 0, y: 0 })
      node.width(s.active && s.width > 0 ? s.width : s.active ? `${s.sx * 100}%` : '100%')
      node.height(s.active && s.height > 0 ? s.height : s.active ? `${s.sy * 100}%` : '100%')
      node.opacity(s.active ? s.alpha : 1)
      return
    }
    if (!s.active) {
      if (this.resetsCanvasHost) {
        // Only the Canvas item replaces a rig host on this same node.
        // Other inactive reorder modifiers leave the node's attributes alone.
        node.translate({ x: 0, y: 0 })
        node.opacity(1)
      }
      return
    }
    node.translate({ x: s.x, y: s.y })
    node.opacity(s.alpha)
    if (this.onApplied) {
      const applied = this.onApplied
      this.onApplied = undefined
      applied()
    }
    if (this.kind !== 'image') return
    // Always publish the same pivot at BOTH ends. Omitting scale at rest restores
    // ArkUI's 50% pivot while the spring is still displaying the old dimensions.
    node.scale({ x: s.sx, y: s.sy, centerX: '0%', centerY: '0%' })
    if (this.baseRadius > 0) {
      const top = this.baseRadius * s.radiusScale
      const bottom = this.bottomRadius * s.radiusScale
      node.borderRadius({ topLeft: top, topRight: top, bottomLeft: bottom, bottomRight: bottom })
    }
  }
}

/** What a change should animate: survivors moved (with part geometry) and fresh ids that fade in. */
export class ReorderPlan {
  /** item key -> delta (old - new) in vp. */
  moving: Map<string, ReorderRect> = new Map<string, ReorderRect>()
  entering: string[] = []
  leaving: string[] = []
}

/**
 * Pure comparison of two measured layouts (old window boxes vs new window boxes, keyed by stable id).
 * Item keys are the plain keys; part keys are `key:cover` / `key:image` / `key:title` and are folded into the item's
 * plan entry (as width/height + local offsets are read from the same maps in `apply`). A survivor
 * with a non-zero delta moves; an id present only after the change is listed to fade in (only when
 * there was a layout before). Unchanged items are omitted.
 */
export function planReorder(before: Map<string, ReorderRect>, after: Map<string, ReorderRect>): ReorderPlan {
  const plan: ReorderPlan = new ReorderPlan()
  before.forEach((_box: ReorderRect, key: string): void => {
    if (!after.has(key) && !key.endsWith(':cover') && !key.endsWith(':image') && !key.endsWith(':title')) {
      plan.leaving.push(key)
    }
  })
  after.forEach((next: ReorderRect, key: string) => {
    if (key.endsWith(':cover') || key.endsWith(':image') || key.endsWith(':title')) {
      return
    }
    const prev: ReorderRect | undefined = before.get(key)
    if (prev === undefined) {
      if (before.size > 0) {
        plan.entering.push(key)
      }
      return
    }
    const dx: number = prev.x - next.x
    const dy: number = prev.y - next.y
    if (Math.abs(dx) < 0.25 && Math.abs(dy) < 0.25) {
      return
    }
    plan.moving.set(key, { x: dx, y: dy })
  })
  return plan
}

interface PartStart {
  dx: number
  dy: number
  sx: number
  sy: number
  radiusScale: number
}

/**
 * The single coordinator for gallery list reorder motion. One instance per process; a list body
 * measures item/cover/title boxes before and after a change and hands both maps to `apply`.
 */
@ObservedV2
export class GalleryListReorderState {
  private readonly poses: Map<string, ReorderPoseState> = new Map<string, ReorderPoseState>()
  private readonly modifiers: Map<string, ReorderPoseModifier> = new Map<string, ReorderPoseModifier>()
  private readonly coverModifiers: Map<string, ReorderPoseModifier> = new Map<string, ReorderPoseModifier>()
  private readonly titleModifiers: Map<string, ReorderPoseModifier> = new Map<string, ReorderPoseModifier>()
  private readonly imageModifiers: Map<string, ReorderPoseModifier> = new Map<string, ReorderPoseModifier>()
  private revision: number = 0
  private releaseOwner: Map<string, number> = new Map<string, number>()
  // Koma extension (SourceMangaGrid.motionRows): while a container-swap motion runs, the incoming
  // Grid/WaterFlow/List keeps enough preloaded cells mounted to hold every previously visible work.
  // Optional in-memory diagnostics. No frame observers or logging on the normal path.
  feedTick?: (scope: string, at: number, revision: number, elapsed: number, interval: number,
    retargets: number, measures: number, extra: number, poses: string) => void
  feedMeasures: number = 0
  feedExtraMeasures: number = 0
  feedSample?: (scope: string, id: string, revision: number, elapsed: number, delay: number,
    retargets: number, x: number, width: number, phase: number) => void
  feedCommit?: (scope: string, from: number, to: number, moving: boolean, revision: number) => void
  @Trace heldItems: number = 0
  @Trace posesPublished: boolean = false
  // Measured adaptive cover-slot height per work key (window row height), published by the
  // container-swap motion before the first frame so the incoming cards lay out their cover at the
  // final height immediately instead of waiting one frame for onAreaChange.
  private coverHeights: Map<string, number> = new Map<string, number>()
  @Trace private coverHeightsVersion: number = 0

  setCoverHeight(key: string, height: number): void {
    if (key.length === 0 || !(height > 0)) return
    const prev: number | undefined = this.coverHeights.get(key)
    if (prev !== undefined && Math.abs(prev - height) <= 0.5) return
    this.coverHeights.set(key, height)
    this.coverHeightsVersion++
  }

  coverHeightFor(key: string): number {
    if (this.coverHeightsVersion < 0) return 0
    const h: number | undefined = this.coverHeights.get(key)
    return h === undefined ? 0 : h
  }

  hold(items: number): void {
    this.posesPublished = false
    this.heldItems = Math.max(0, Math.floor(items))
  }

  releaseHold(): void {
    this.posesPublished = false
    this.heldItems = 0
  }

  private poseFor(key: string): ReorderPoseState {
    let pose: ReorderPoseState | undefined = this.poses.get(key)
    if (pose === undefined) {
      pose = new ReorderPoseState()
      this.poses.set(key, pose)
    }
    return pose
  }

  /** Item-level modifier: translate + opacity. Key is the item's stable id. */
  modifierFor(id: string, feed: boolean = false): ReorderPoseModifier {
    const key = feed ? id + ':feedItem' : id
    let modifier: ReorderPoseModifier | undefined = this.modifiers.get(key)
    if (modifier === undefined) {
      modifier = new ReorderPoseModifier(this.poseFor(id), feed ? 'feedItem' : 'item', 0)
      this.modifiers.set(key, modifier)
    }
    return modifier
  }

  /** Keep the item modifier and its onApplied receipt shared with prepare(). */
  canvasItemModifierFor(id: string): ReorderPoseModifier {
    const modifier = this.modifierFor(id)
    modifier.resetsCanvasHost = true
    return modifier
  }

  /** Cover-box modifier: translation only (Koma: the box never scales, the crop stays the old one). */
  coverModifierFor(id: string, baseRadius: number): ReorderPoseModifier {
    let modifier: ReorderPoseModifier | undefined = this.coverModifiers.get(id)
    if (modifier === undefined) {
      modifier = new ReorderPoseModifier(this.poseFor(id + ':cover'), 'cover', baseRadius)
      this.coverModifiers.set(id, modifier)
    }
    return modifier
  }

  /** Image-part modifier (inner cover bitmap): translate + old/new size ratio + radius compensation. */
  imageModifierFor(id: string, baseRadius: number, bottomRadius: number = baseRadius): ReorderPoseModifier {
    // A work can change card type while retaining its identity and pose.
    const key = `${id}:${baseRadius}:${bottomRadius}`
    let modifier: ReorderPoseModifier | undefined = this.imageModifiers.get(key)
    if (modifier === undefined) {
      modifier = new ReorderPoseModifier(this.poseFor(id + ':image'), 'image', baseRadius, bottomRadius)
      this.imageModifiers.set(key, modifier)
    }
    return modifier
  }

  feedImageModifierFor(id: string): ReorderPoseModifier {
    const key = id + ':feed'
    let modifier = this.imageModifiers.get(key)
    if (modifier === undefined) {
      modifier = new ReorderPoseModifier(this.poseFor(id + ':image'), 'feed', 0)
      this.imageModifiers.set(key, modifier)
    }
    return modifier
  }

  feedRatio(id: string, target: number): number {
    const pose = this.poseFor(id + ':image')
    if (pose.active && pose.width > 0 && pose.height > 0) return pose.width / pose.height
    return pose.active && pose.sy > 0 ? target * pose.sx / pose.sy : target
  }

  movingCover(id: string): boolean {
    return id.length > 0 && this.poseFor(id + ':image').active
  }

  edgeOffset(id: string, bottom: boolean): number {
    if (id.length === 0) return 0
    const state = this.poseFor(id + ':edge')
    return bottom ? state.y : state.x
  }

  /** Title-part modifier: translate only (never scaled). */
  titleModifierFor(id: string): ReorderPoseModifier {
    let modifier: ReorderPoseModifier | undefined = this.titleModifiers.get(id)
    if (modifier === undefined) {
      modifier = new ReorderPoseModifier(this.poseFor(id + ':title'), 'title', 0)
      this.titleModifiers.set(id, modifier)
    }
    return modifier
  }

  /**
   * Animate survivors from their previous measured geometry to the new one, and fade in fresh items.
   * `before` / `after` are keyed by item id (plus optional cover, image and title boxes);
   * Feed callers pass the viewport in the same window vp as the boxes. Absolute row
   * indices order the batch but must not push every scrolled work to the last delay.
   * A later publication replaces release ownership only for works it animates.
   */
  apply(ui: UIContext, before: Map<string, ReorderRect>, after: Map<string, ReorderRect>,
    rankOf: (key: string) => number, viewport?: ReorderRect): void {
    this.prepare(ui, before, after, rankOf, viewport)()
  }

  // The canvas publishes the target boxes and inverse poses together. Start
  // the springs only after leaving its zero-duration scroll transaction.
  prepare(ui: UIContext, before: Map<string, ReorderRect>, after: Map<string, ReorderRect>,
    rankOf: (key: string) => number, viewport?: ReorderRect,
    staged?: (cancel: () => void) => () => void,
    handoff?: () => void): () => void {
    if (connectMotionSettings().layoutMotion === 'off') {
      return (): void => {}
    }
    const revision: number = this.revision = this.revision + 1
    const plan: ReorderPlan = planReorder(before, after)
    const moving: Map<string, ReorderRect> = plan.moving
    const entering: string[] = plan.entering
    // Only a host retaining the old identity can draw its exit.
    const leaving: string[] = handoff ? plan.leaving : []
    if (moving.size === 0 && entering.length === 0 && leaving.length === 0) {
      return (): void => {}
    }
    const movers: string[] = Array.from(moving.keys())
    const partStarts: Map<string, Map<string, PartStart>> = new Map<string, Map<string, PartStart>>()
    for (const key of movers) {
      const delta: ReorderRect = moving.get(key) as ReorderRect
      const itemPose: ReorderPoseState = this.poseFor(key)
      // Interruption: if this item is still mid-flight, start from where it currently is on screen
      // rather than snapping to the freshly computed offset.
      let startX: number = delta.x
      let startY: number = delta.y
      if (itemPose.active) {
        startX = itemPose.x + delta.x
        startY = itemPose.y + delta.y
      }
      itemPose.active = true
      itemPose.x = startX
      itemPose.y = startY
      itemPose.alpha = 1
      // Part geometry: cover gets its own old/new box (translate relative to the item + scale),
      // title only translates. Only present when the caller measured the part boxes.
      const coverBefore: ReorderRect | undefined = before.get(key + ':cover')
      const coverAfter: ReorderRect | undefined = after.get(key + ':cover')
      if (coverBefore !== undefined && coverAfter !== undefined &&
        (coverBefore.width ?? 0) > 0 && (coverAfter.width ?? 0) > 0) {
        const localDx: number = (coverBefore.x - coverAfter.x) - delta.x
        const localDy: number = (coverBefore.y - coverAfter.y) - delta.y
        // Koma cardStep (LibraryGridMotion.ets:366-367): the cover BOX only translates; the IMAGE
        // inside scales by old/new width+height with the radius compensated by 1/sqrt(sx*sy).
        const coverPose: ReorderPoseState = this.poseFor(key + ':cover')
        const wasActive: boolean = coverPose.active
        coverPose.active = true
        coverPose.x = (wasActive ? coverPose.x : 0) + localDx
        coverPose.y = (wasActive ? coverPose.y : 0) + localDy
        // Prefer the measured image box (the actual bitmap node); fall back to the cover box.
        const imageBefore: ReorderRect | undefined = before.get(key + ':image')
        const imageAfter: ReorderRect | undefined = after.get(key + ':image')
        const ib: ReorderRect = imageBefore !== undefined && (imageBefore.width ?? 0) > 0 ? imageBefore : coverBefore
        const ia: ReorderRect = imageAfter !== undefined && (imageAfter.width ?? 0) > 0 ? imageAfter : coverAfter
        const bw: number = ib.width ?? 1
        const bh: number = ib.height ?? 1
        const aw: number = ia.width ?? 1
        const ah: number = ia.height ?? 1
        const sx: number = aw > 0 ? bw / aw : 1
        const sy: number = ah > 0 ? bh / ah : 1
        const imagePose: ReorderPoseState = this.poseFor(key + ':image')
        imagePose.active = true
        imagePose.x = 0
        imagePose.y = 0
        imagePose.sx = sx
        imagePose.sy = sy
        imagePose.radiusScale = 1 / Math.sqrt(Math.max(0.0001, sx * sy))
      }
      const titleBefore: ReorderRect | undefined = before.get(key + ':title')
      const titleAfter: ReorderRect | undefined = after.get(key + ':title')
      if (titleBefore !== undefined && titleAfter !== undefined) {
        const titlePose: ReorderPoseState = this.poseFor(key + ':title')
        const wasActive: boolean = titlePose.active
        const fromX: number = wasActive ? titlePose.x : 0
        const fromY: number = wasActive ? titlePose.y : 0
        titlePose.active = true
        titlePose.x = fromX + ((titleBefore.x - titleAfter.x) - delta.x)
        titlePose.y = fromY + ((titleBefore.y - titleAfter.y) - delta.y)
      }
    }
    for (const key of entering) {
      const pose: ReorderPoseState = this.poseFor(key)
      pose.active = true
      pose.x = 0
      pose.y = 0
      pose.alpha = 0
    }
    for (const key of leaving) {
      const old = this.poseFor(key)
      old.active = true
      old.alpha = 1
    }
    const batch = movers.concat(entering, leaving)
    const applied = new Set<string>()
    if (staged) {
      // Only the resident canvas supplies whole-item keys. Supersede old
      // cleanup before the first attribute update, including on reversal.
      for (const key of batch) this.releaseOwner.set(key, revision)
      const notify = staged((): void => {
        for (const key of batch) this.dropPending(key, revision)
      })
      // Last-item removal has no new cell to acknowledge the old visible rect.
      for (const key of leaving) applied.add(key)
      if (leaving.length === batch.length) notify()
      for (const key of movers.concat(entering)) {
        this.modifierFor(key).onApplied = (): void => {
          applied.add(key)
          notify()
        }
      }
    }
    return (): void => {
      const keys = staged ? batch.filter((key: string): boolean => {
        if (this.releaseOwner.get(key) !== revision) return false
        if (applied.has(key)) return true
        // A virtualized cell may have left before its modifier ran.
        this.dropPending(key, revision)
        return false
      }) : batch
      if (!keys.length) {
        handoff?.()
        return
      }
      // Absolute row numbers order the batch. Only visible moving works consume
      // stagger slots. Keep legacy callers without a measured viewport unchanged.
      if (viewport && viewport.height) {
        const top = viewport.y
        const bottom = top + viewport.height
        const visible = (box?: ReorderRect): boolean =>
          box !== undefined && box.y < bottom && box.y + (box.height ?? 0) > top
        keys.sort((a: string, b: string): number => rankOf(a) - rankOf(b))
        const ranks = new Map<string, number>()
        for (const key of keys) {
          if (!leaving.includes(key) && (visible(before.get(key)) || visible(after.get(key)))) ranks.set(key, ranks.size)
        }
        const rank = (key: string): number => ranks.get(key) ?? 0
        const exits = keys.filter((key: string): boolean => leaving.includes(key))
        const shifts = keys.filter((key: string): boolean => !leaving.includes(key))
        if (!exits.length) {
          this.playByRank(ui, keys, rank, handoff)
        } else {
          const finishExit = (): void => {
            for (const key of exits) this.dropPending(key, revision)
            handoff?.()
          }
          // R79: a whole batch faded out in 90 ms while its replacements were
          // still starting. Give departures their own old visible order on the
          // same spring clock. No matching by slot, no wait before publication.
          const arrivals = entering.filter((key: string): boolean => ranks.has(key))
          if (arrivals.length > 1 && exits.length > 1) {
            const departures = leaving.filter((key: string): boolean => exits.includes(key))
            departures.forEach((key: string, index: number): void => { ranks.set(key, index) })
            this.playByRank(ui, shifts.concat(departures), rank, finishExit, new Set<string>(departures))
          } else {
            // Preserve Koma's ordinary isolated removal, including the last row.
            this.playByRank(ui, shifts, rank)
            ui.animateTo({ duration: appMotion().duration(90), delay: 0, curve: Curve.EaseOut,
              onFinish: finishExit }, (): void => {
              for (const key of exits) this.poseFor(key).alpha = 0
            })
          }
          this.releaseLater(shifts, revision)
          return
        }
      } else {
        this.playByRank(ui, staged ? keys : movers, rankOf)
        if (!staged) this.playByRank(ui, entering, rankOf)
      }
      this.releaseLater(keys, revision)
    }
  }

  restoreDeparture(key: string): void {
    const revision = this.releaseOwner.get(key)
    if (revision !== undefined) this.dropPending(key, revision)
  }

  private dropPending(key: string, revision: number): void {
    if (this.releaseOwner.get(key) !== revision) return
    this.releaseOwner.delete(key)
    this.modifierFor(key).onApplied = undefined
    const pose = this.poseFor(key)
    pose.active = false
    pose.x = 0
    pose.y = 0
    pose.alpha = 1
  }

  // One spring per stagger start: rank items and issue one animateTo per rank carrying that rank's
  // delay (rank * 22 ms, scaled by speed, capped at rank 10) — Koma's LibraryGridMotion.play shape.
  // Every moving item returns to identity for its item, cover (sx/sy/radius) and title poses.
  private playByRank(ui: UIContext, keys: string[], rankOf: (key: string) => number,
    handoff?: () => void, departures?: Set<string>): void {
    if (keys.length === 0) {
      return
    }
    const profile: AppMotionProfile = appMotion()
    const groups: Map<number, string[]> = new Map<number, string[]>()
    for (const key of keys) {
      const rank: number = Math.min(Math.max(Math.floor(rankOf(key)), 0), 10)
      let group: string[] | undefined = groups.get(rank)
      if (group === undefined) {
        group = []
        groups.set(rank, group)
      }
      group.push(key)
    }
    const last = Math.max(...Array.from(groups.keys()))
    groups.forEach((group: string[], rank: number) => {
      ui.animateTo({
        curve: curves.springMotion(profile.response, profile.damping),
        delay: MotionPolicy.delayFor(rank),
        onFinish: rank === last ? handoff : undefined,
      }, () => {
        for (const key of group) {
          const pose: ReorderPoseState = this.poseFor(key)
          if (departures?.has(key)) {
            pose.alpha = 0
            continue
          }
          pose.x = 0
          pose.y = 0
          pose.alpha = 1
          const coverPose: ReorderPoseState | undefined = this.poses.get(key + ':cover')
          if (coverPose !== undefined && coverPose.active) {
            coverPose.x = 0
            coverPose.y = 0
            coverPose.sx = 1
            coverPose.sy = 1
            coverPose.radiusScale = 1
          }
          const imagePose: ReorderPoseState | undefined = this.poses.get(key + ':image')
          if (imagePose !== undefined && imagePose.active) {
            imagePose.sx = 1
            imagePose.sy = 1
            imagePose.radiusScale = 1
          }
          const titlePose: ReorderPoseState | undefined = this.poses.get(key + ':title')
          if (titlePose !== undefined && titlePose.active) {
            titlePose.x = 0
            titlePose.y = 0
          }
        }
      })
    })
  }

  // After the spring should have settled, return the poses to identity so a later scroll/reuse is
  // never held by a stale transform. Only overlapping work supersedes a pending reset.
  private releaseLater(keys: string[], revision: number): void {
    // The protection window keeps every pose alive until the slowest spring + last stagger finish:
    // totalWindowMs(11) is duration(900) + delay(10 * 22) — the same shape Koma gives beginAppMotion.
    const settleMs: number = MotionPolicy.totalWindowMs(MOTION_STAGGER_MAX_RANK + 1)
    for (const key of keys) this.releaseOwner.set(key, revision)
    setTimeout(() => {
      for (const key of keys) {
        if (this.releaseOwner.get(key) !== revision) continue
        this.releaseOwner.delete(key)
        const pose: ReorderPoseState | undefined = this.poses.get(key)
        if (pose === undefined) {
          continue
        }
        pose.x = 0
        pose.y = 0
        pose.alpha = 1
        pose.sx = 1
        pose.sy = 1
        pose.radiusScale = 1
        pose.active = false
        const coverPose: ReorderPoseState | undefined = this.poses.get(key + ':cover')
        if (coverPose !== undefined) {
          coverPose.x = 0
          coverPose.y = 0
          coverPose.sx = 1
          coverPose.sy = 1
          coverPose.radiusScale = 1
          coverPose.active = false
        }
        const imagePose: ReorderPoseState | undefined = this.poses.get(key + ':image')
        if (imagePose !== undefined) {
          imagePose.sx = 1
          imagePose.sy = 1
          imagePose.radiusScale = 1
          imagePose.active = false
        }
        const titlePose: ReorderPoseState | undefined = this.poses.get(key + ':title')
        if (titlePose !== undefined) {
          titlePose.x = 0
          titlePose.y = 0
          titlePose.active = false
        }
      }
    }, settleMs)
  }

  /** Forget every active pose (list rebuilt from scratch / body disposed). */
  clear(): void {
    this.revision = this.revision + 1
    this.modifiers.forEach((modifier: ReorderPoseModifier): void => { modifier.onApplied = undefined })
    this.releaseOwner.clear()
    this.poses.forEach((pose: ReorderPoseState) => {
      pose.x = 0
      pose.y = 0
      pose.sx = 1
      pose.sy = 1
      pose.alpha = 1
      pose.radiusScale = 1
      pose.active = false
    })
  }

  // -------------------------------------------------------------------------------------------
  // Koma layout-motion sink (GalleryLayoutMotionController). The controller builds the plan from
  // measured before/after boxes; these methods publish its start poses and return them to rest.
  // -------------------------------------------------------------------------------------------
  private motionPlanIds: string[] = []

  private setMotionPart(id: string, part: string, pose: GalleryPose): void {
    const state: ReorderPoseState = this.poseFor(id + ':' + part)
    state.active = true
    state.width = pose.width ?? 0
    state.height = pose.height ?? 0
    state.x = pose.x
    state.y = pose.y
    state.sx = pose.sx
    state.sy = pose.sy
    state.alpha = pose.alpha
    state.radiusScale = part === 'image' ? 1 / Math.sqrt(Math.max(0.0001, pose.sx * pose.sy)) : 1
  }

  beginMotionPlan(plan: GalleryMotionPlan): void {
    this.revision = this.revision + 1
    this.modifiers.forEach((modifier: ReorderPoseModifier): void => { modifier.onApplied = undefined })
    this.releaseOwner.clear()
    this.resetMotionPoses()
    this.posesPublished = true
    plan.steps.forEach((step: GalleryMotionStep): void => {
      this.motionPlanIds.push(step.id)
      const item: ReorderPoseState = this.poseFor(step.id)
      item.active = true
      item.width = step.item.width ?? 0
      item.height = step.item.height ?? 0
      item.x = step.item.x
      item.y = step.item.y
      item.sx = step.item.sx
      item.sy = step.item.sy
      item.radiusScale = 1
      item.alpha = step.item.alpha
      step.parts.forEach((pose: GalleryPose, part: string): void => {
        this.setMotionPart(step.id, part, pose)
      })
    })
  }

  applyMotionItem(id: string, pose: GalleryPose): void {
    const item: ReorderPoseState = this.poseFor(id)
    item.active = true
    item.width = pose.width ?? 0
    item.height = pose.height ?? 0
    item.x = pose.x
    item.y = pose.y
    item.sx = pose.sx
    item.sy = pose.sy
    item.radiusScale = 1
    item.alpha = pose.alpha
  }

  applyMotionPart(id: string, part: string, pose: GalleryPose): void {
    this.setMotionPart(id, part, pose)
  }

  finishMotionPlan(): void {
    this.posesPublished = false
    this.heldItems = 0
    this.resetMotionPoses()
  }

  private resetMotionPoses(): void {
    for (const id of this.motionPlanIds) {
      const item: ReorderPoseState | undefined = this.poses.get(id)
      if (item !== undefined) {
        item.x = 0
        item.y = 0
        item.alpha = 1
        item.sx = 1
        item.sy = 1
        item.width = 0
        item.height = 0
        item.active = false
      }
      for (const part of ['cover', 'image', 'title', 'edge']) {
        const state: ReorderPoseState | undefined = this.poses.get(id + ':' + part)
        if (state !== undefined) {
          state.x = 0
          state.y = 0
          state.sx = 1
          state.sy = 1
          state.alpha = 1
          state.radiusScale = 1
          state.width = 0
          state.height = 0
          state.active = false
        }
      }
    }
    this.motionPlanIds = []
  }

}

let sharedReorder: GalleryListReorderState | undefined

export function connectGalleryListReorder(): GalleryListReorderState {
  if (sharedReorder === undefined) {
    sharedReorder = new GalleryListReorderState()
  }
  return sharedReorder
}
