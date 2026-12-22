import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import vm from 'node:vm'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'

// Frame-by-frame executable regression for the shared pinch column-change handoff.
// It runs the real GalleryLayoutMotionController source and models the ArkUI frame boundary:
// state written by apply() commits on the next frame unless the shared controller synchronizes
// V2 dirty marking (UIUtils.applySync / flushUpdates, API 22) inside the apply/center transaction,
// exactly as Koma's changeColumns expects to read the new layout synchronously before the centered
// frame can appear. The r18 recording showed frame 925 (old 2 columns) -> 926 (uncorrected 3
// columns) -> 934 (old start poses) -> 941 (springs); the invariant below fails on that sequence:
// a frame may never draw the uncorrected target before the start poses are published, and the
// publish must happen in the same turn as apply/center, not after postFrameCallback polls.
const require = createRequire(import.meta.url)
const studio = process.env.DEVECO_STUDIO_APP ?? '/Applications/DevEco-Studio.app'
const ts = require(process.env.TYPESCRIPT_PATH ?? path.join(studio, 'Contents/tools/hvigor/hvigor/node_modules/typescript'))
const root = process.env.NEXTE_ROOT !== undefined
  ? path.resolve(process.env.NEXTE_ROOT)
  : fileURLToPath(new URL('../', import.meta.url))

const DENSITY = 3.25
const FRAME_MS = 1000 / 60
const SCREEN = { x: 0, y: 0, width: 392.6, height: 824 }
const IDS = ['w0', 'w1', 'w2', 'w3', 'w4', 'w5']
const ANCHOR_INDEX = 3
const ANCHOR_ID = 'scope:w3'
const BARE_ANCHOR = 'w3'
const TITLE_GAP = 6
const TITLE_H = 139.2
const OLD = {
  offset: 250,
  x0: 6.5, y0: 140,
  itemW: 186.8, coverH: 140.3,
  colGap: 6.5, rowGap: 10,
  cols: 2,
}
const NEW = {
  x0: 6.5, y0: 260,
  itemW: 122.2, coverH: 92,
  colGap: 6.5, rowGap: 10,
  cols: 3,
}
const MAX_OFFSET = 1400
const OLD_ITEM_H = OLD.coverH + TITLE_GAP + TITLE_H
const NEW_ITEM_H = NEW.coverH + TITLE_GAP + TITLE_H

test('r20 4417886 keeps its old box when a sliding section changes lanes before drawing', () => {
  const motion = loadMotion({ applySync: fn => fn(), flushUIUpdates() {} })
  const controller = new motion.GalleryLayoutMotionController()
  // Device px, before and settled widths from the trial. The transient right lane is a
  // reconstruction: x=649-(858-21) gives the cropped left edge at video frame 979.
  const old = { x: 649, y: 747, width: 607, height: 852 }
  const next = { x: 858, y: 800, width: 397, height: 397 * 852 / 607 }
  const vp = b => ({ x: b.x / DENSITY, y: b.y / DENSITY, width: b.width / DENSITY, height: b.height / DENSITY })
  const id = 'scope:4417886'
  let current = old
  let plan, reported
  const frames = []
  const ui = {
    getFrameNodeById: () => ({
      getMeasuredSize: () => current, getPositionToWindow: () => vp(current),
    }),
    px2vp: px => px / DENSITY,
    animateTo: (_, task) => task(),
    postFrameCallback: cb => frames.push(cb),
  }
  const view = {
    containerKey: 'scope:waterfall', motion: 'staggered', itemCount: 1, windowHeight: 2848 / DENSITY,
    slidingWindow: () => true, itemRect: () => vp(current), workIdAt: () => id,
    partNodeId: (_, part) => part === 'title' ? undefined : part,
    scrollBy: dy => { current.y -= dy * DENSITY },
  }
  const sink = { begin: value => { plan = value }, applyItem() {}, applyPart() {}, finish() {} }
  const request = new motion.GalleryPinchColumnRequest(id, .5, 1173 / DENSITY, false, 0, true,
    () => vp(current), () => {}, (_, y) => { reported = y }, vp(old).height)
  const before = controller.capture(ui, view, 0)
  controller.change(ui, view, before, 0, () => { current = next }, sink, 1, request)
  assert.ok(plan, 'must publish before yielding the layout transaction')
  // Recording shows the new image ending at y=445 on the 862px wide video.
  current = { ...next, x: 21, y: 660 - next.height }
  frames.splice(0).forEach(cb => cb.onFrame(0))
  const step = plan.steps.get(id)
  const image = step.parts.get('image')
  const cover = step.parts.get('cover')
  const box = vp(current)
  nearBox({ x: box.x + step.item.x + cover.x + image.x, y: box.y + step.item.y + cover.y + image.y,
    width: box.width * image.sx, height: box.height * image.sy }, vp(old), .01, 'first drawn image')
  near(box.y + box.height / 2, 1173 / DENSITY, .25, 'final center')
  near(reported, box.y, .01, 'reverse anchor')
})

test('nested image inherits cover displacement once and uses the clipped surface, not its inset bitmap', () => {
  const motion = loadMotion()
  const item = (x, width, inset) => {
    const cover = { x, y: 52, width, height: width * 1.4 }
    const bitmap = { ...cover, x: x + inset, width: width - 2 * inset }
    return { id: 'a', index: 0, rect: { ...cover, x: 0 }, parts: new Map([['cover', cover], ['image', bitmap]]) }
  }
  const step = motion.galleryCardStep(item(200, 187, 12), item(6, 122, 4))
  const image = step.parts.get('image')
  near(6 + step.item.x + step.parts.get('cover').x + image.x, 200, .01, 'image origin')
  near(122 * image.sx, 187, .01, 'clipped surface width')
})

test('a stale unpositioned cached cover inside the viewport is not a visible origin', () => {
  const motion = loadMotion()
  const ui = { px2vp: v => v, getFrameNodeById: () => ({
    getMeasuredSize: () => ({ width: 122, height: 170 }), getPositionToWindow: () => ({ x: 0, y: 0 }),
  }) }
  const view = { itemCount: 2, windowHeight: 824, workIdAt: i => String(i),
    itemRect: i => i === 0 ? { x: 0, y: 20, width: 122, height: 170 } : undefined,
    partNodeId: id => id }
  assert.equal(motion.galleryVisibleItems(ui, view, 0).length, 1)
})

function loadMotion(uiUtils) {
  const arkuiStub = {
    curves: { springMotion: (response, damping) => ({ response, damping }) },
    FrameCallback: class FrameCallback {
      onFrame() {}
      onIdle() {}
    },
    AppStorageV2: { connect: () => undefined },
  }
  if (uiUtils !== undefined) arkuiStub.UIUtils = uiUtils
  const motionSettings = {
    MOTION_STAGGER_STEP_MS: 22, MOTION_STAGGER_MAX_RANK: 10,
    appMotion: () => ({ response: 0.3, damping: 1, duration: ms => ms, delay: ms => ms }),
    MotionPolicy: { duration: () => 900, delayFor: rank => rank * 22 },
    connectMotionSettings: () => ({ layoutMotion: 'staggered' }),
  }
  const filename = path.resolve(root, 'shared/src/main/ets/state/GalleryLayoutMotion.ets')
  const source = fs.readFileSync(filename, 'utf8')
  const ctx = {
    exports: {},
    require: name => {
      if (name === '@kit.ArkUI') return arkuiStub
      if (name === './MotionSettings') return motionSettings
      if (name === './PinchColumnAnchor') return {}
      throw new Error(`Unexpected module ${name}`)
    },
  }
  vm.runInNewContext(
    ts.transpileModule(source, { compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2020,
      experimentalDecorators: true,
    } }).outputText,
    ctx,
    { filename },
  )
  return ctx.exports
}

function layoutBoxes(mode) {
  const cfg = mode === 'old' ? OLD : NEW
  const itemH = mode === 'old' ? OLD_ITEM_H : NEW_ITEM_H
  return IDS.map((id, index) => {
    const col = index % cfg.cols
    const row = Math.floor(index / cfg.cols)
    const x = cfg.x0 + col * (cfg.itemW + cfg.colGap)
    const y = cfg.y0 + row * (itemH + cfg.rowGap)
    const item = { x, y, width: cfg.itemW, height: itemH }
    const cover = { x, y, width: cfg.itemW, height: cfg.coverH }
    const image = { ...cover }
    const title = { x, y: y + cfg.coverH + TITLE_GAP, width: cfg.itemW, height: TITLE_H }
    return { id, index, item, cover, image, title }
  })
}

function makeModel(options = {}) {
  const motionMode = options.motion ?? 'staggered'
  const scrollMode = options.scrollMode ?? 'apply'
  const maxOffset = options.maxOffset ?? MAX_OFFSET
  const state = {
    committed: 'old',
    pending: false,
    offset: OLD.offset,
    pendingScroll: 0,
    maxOffset,
    frameIndex: 0,
    callbacks: [],
    scrollCalls: [],
    events: [],
    springAnimations: [],
    activeAnimation: null,
    snapshots: [],
    beginFrame: -1,
    beginFrames: [],
    beginCount: 0,
    finishedFrame: -1,
  }
  let sink = undefined
  const poses = new Map()

  function poseFor(key) {
    let pose = poses.get(key)
    if (pose === undefined) {
      pose = { x: 0, y: 0, sx: 1, sy: 1, alpha: 1, active: false }
      poses.set(key, pose)
    }
    return pose
  }
  function clonePose(pose) {
    return { x: pose.x, y: pose.y, sx: pose.sx, sy: pose.sy, alpha: pose.alpha, active: pose.active }
  }
  function setPose(key, pose) {
    const target = poseFor(key)
    target.x = pose.x
    target.y = pose.y
    target.sx = pose.sx ?? 1
    target.sy = pose.sy ?? 1
    target.alpha = pose.alpha ?? 1
    target.active = true
  }
  function resetPoses() {
    poses.forEach((pose, key) => {
      pose.x = 0
      pose.y = 0
      pose.sx = 1
      pose.sy = 1
      pose.alpha = 1
      pose.active = false
    })
  }

  const listeners = new Set()
  function commitLayout() {
    if (state.pending) {
      state.committed = 'new'
      state.pending = false
      for (const callback of [...listeners]) callback()
    }
  }

  function boxesNow() {
    return layoutBoxes(state.committed)
  }
  function bareId(id) {
    const sep = id.lastIndexOf(':')
    return sep >= 0 ? id.substring(sep + 1) : id
  }
  function findBox(id) {
    const key = bareId(id)
    return boxesNow().find(box => box.id === key)
  }
  function boxWindow(localBox) {
    return { x: SCREEN.x + localBox.x, y: SCREEN.y + localBox.y - state.offset, width: localBox.width, height: localBox.height }
  }
  function nodeId(id, part) {
    return `${id}:${part}`
  }
  function parseNode(node) {
    const sep = node.lastIndexOf(':')
    if (sep < 0) return undefined
    return { id: node.substring(0, sep), part: node.substring(sep + 1) }
  }

  function scrollToIndex(raw, _smooth, _align) {
    const index = raw - 1
    const boxes = boxesNow()
    const box = boxes[index]
    if (box === undefined) return
    const centerLocal = box.item.y + box.item.height / 2
    state.offset = Math.min(state.maxOffset, Math.max(0, centerLocal - SCREEN.height / 2))
  }
  function scrollBy(dy) {
    state.scrollCalls.push(dy)
    if (scrollMode === 'apply') {
      state.offset = Math.min(state.maxOffset, Math.max(0, state.offset + dy))
    } else if (scrollMode === 'deferred') {
      // Simulate a scroller that consumes the scroll during the next frame instead of in this turn.
      state.pendingScroll += dy
    }
  }
  const optionsAfterCommit = options.onCommit
  function rectOfId(id) {
    const box = findBox(id)
    if (box === undefined) return undefined
    return { y: box.cover.y - state.offset, height: box.cover.height }
  }
  function centerId(id) {
    const index = IDS.indexOf(bareId(id))
    if (index >= 0) scrollToIndex(index + 1, false, 'CENTER')
  }

  const view = {
    containerKey: options.containerKey ?? 'waterfall-timing',
    permanentFeed: () => options.feed === true,
    itemCount: IDS.length,
    windowHeight: SCREEN.height,
    motion: motionMode,
    itemRect(index) {
      const box = boxesNow()[index]
      if (box === undefined) return undefined
      return { x: box.item.x, y: box.item.y - state.offset, width: box.item.width, height: box.item.height }
    },
    workIdAt(index) {
      return IDS[index] === undefined ? undefined : `scope:${IDS[index]}`
    },
    partNodeId(workId, part) {
      return nodeId(workId, part)
    },
    offset() {
      return state.offset
    },
    scrollBy,
    visiblePivot() {
      return ANCHOR_INDEX
    },
    viewportFrame() {
      return SCREEN
    },
  }
  const ui = {
    px2vp: px => px / DENSITY,
    getFrameNodeById(id) {
      const parsed = parseNode(id)
      if (parsed === undefined) return undefined
      if (options.lateCover === parsed.id && state.committed === 'new' && state.frameIndex < 2) return undefined
      const box = findBox(parsed.id)
      const part = parsed.part === 'cover' || parsed.part === 'image' || parsed.part === 'title'
        ? parsed.part : undefined
      if (box === undefined || part === undefined) return undefined
      const local = box[part]
      const win = boxWindow(local)
      return {
        getMeasuredSize: () => ({ width: win.width * DENSITY, height: win.height * DENSITY }),
        getPositionToWindow: () => ({ x: win.x, y: win.y }),
      }
    },
    animateTo(options, action) {
      const duration = options?.duration ?? 0
      const delay = options?.delay ?? 0
      if (duration > 0 || delay > 0) {
        const animation = {
          options,
          dispatchFrame: state.frameIndex,
          targets: [],
          finished: false,
          onFinish: options?.onFinish,
        }
        state.springAnimations.push(animation)
        state.activeAnimation = animation
        try {
          action()
        } finally {
          state.activeAnimation = null
        }
        return
      }
      action()
      optionsAfterCommit?.(renderSnapshot())
    },
    postFrameCallback(callback) {
      state.callbacks.push(callback)
    },
  }
  if (options.nativeObserver) ui.getUIObserver=()=>({
    on(type,cb){if(type==='didLayout') listeners.add(cb)},
    off(type,cb){if(type==='didLayout') listeners.delete(cb)},
  })
  const sinkImpl = {
    hold(count) {
      state.held = count
    },
    releaseHold() {
      state.held = 0
    },
    begin(plan) {
      state.beginCount++
      state.beginFrames.push(state.frameIndex)
      if (state.beginFrame < 0) state.beginFrame = state.frameIndex
      plan.steps.forEach(step => {
        setPose(step.id, step.item)
        step.parts.forEach((pose, part) => {
          setPose(step.id + ':' + part, pose)
        })
      })
    },
    applyItem(_index, id, pose) {
      const animation = state.activeAnimation
      if (animation != null) {
        animation.targets.push({ key: id, pose, from: clonePose(poseFor(id)) })
      } else {
        setPose(id, pose)
      }
    },
    applyPart(id, part, pose) {
      const key = id + ':' + part
      const animation = state.activeAnimation
      if (animation != null) {
        animation.targets.push({ key, pose, from: clonePose(poseFor(key)) })
      } else {
        setPose(key, pose)
      }
    },
    finish() {
      state.finishedFrame = state.frameIndex
      resetPoses()
    },
    syncCoverHeights() {},
  }
  sink = sinkImpl

  function apply() {
    state.pending = true
  }

  function updateAnimations() {
    state.springAnimations.forEach(animation => {
      if (animation.finished) return
      const elapsed = Math.max(0, (state.frameIndex - animation.dispatchFrame - 1) * FRAME_MS -
        (animation.options?.delay ?? 0))
      const duration = animation.options?.duration ?? 0
      const progress = duration > 0 ? Math.min(1, elapsed / duration) : 1
      animation.targets.forEach(target => {
        const from = target.from
        const to = target.pose
        const targetPose = poseFor(target.key)
        targetPose.active = true
        targetPose.x = from.x + ((to.x ?? 0) - from.x) * progress
        targetPose.y = from.y + ((to.y ?? 0) - from.y) * progress
        targetPose.sx = from.sx + ((to.sx ?? 1) - from.sx) * progress
        targetPose.sy = from.sy + ((to.sy ?? 1) - from.sy) * progress
        targetPose.alpha = from.alpha + ((to.alpha ?? 1) - from.alpha) * progress
      })
      if (progress >= 1) {
        animation.finished = true
      }
    })
  }

  function callFinishedAnimations() {
    state.springAnimations.forEach(animation => {
      if (animation.finished && !animation.notified) {
        animation.notified = true
        if (typeof animation.onFinish === 'function') animation.onFinish()
      }
    })
  }

  function renderSnapshot() {
    const boxes = boxesNow()
    const works = new Map()
    boxes.forEach(box => {
      const wid = 'scope:' + box.id
      const itemBox = boxWindow(box.item)
      const coverBox = boxWindow(box.cover)
      const titleBox = boxWindow(box.title)
      const itemPose = poseFor(wid)
      const coverPose = poseFor(wid + ':cover')
      const imagePose = poseFor(wid + ':image')
      const titlePose = poseFor(wid + ':title')
      const dxItem = itemPose.active ? itemPose.x : 0
      const dyItem = itemPose.active ? itemPose.y : 0
      const dxCover = coverPose.active ? coverPose.x : 0
      const dyCover = coverPose.active ? coverPose.y : 0
      const dxImage = imagePose.active ? imagePose.x : 0
      const dyImage = imagePose.active ? imagePose.y : 0
      const sxImage = imagePose.active ? imagePose.sx : 1
      const syImage = imagePose.active ? imagePose.sy : 1
      const dxTitle = titlePose.active ? titlePose.x : 0
      const dyTitle = titlePose.active ? titlePose.y : 0
      const coverRendered = {
        x: coverBox.x + dxItem + dxCover,
        y: coverBox.y + dyItem + dyCover,
        width: coverBox.width,
        height: coverBox.height,
      }
      const imageRendered = {
        x: coverRendered.x + dxImage,
        y: coverRendered.y + dyImage,
        width: coverBox.width * sxImage,
        height: coverBox.height * syImage,
      }
      works.set(box.id, {
        item: { x: itemBox.x + dxItem, y: itemBox.y + dyItem, width: itemBox.width, height: itemBox.height },
        cover: coverRendered,
        image: imageRendered,
        title: { x: titleBox.x + dxItem + dxTitle, y: titleBox.y + dyItem + dyTitle, width: titleBox.width, height: titleBox.height },
        poseActive: itemPose.active,
      })
    })
    return { frame: state.frameIndex, mode: state.committed, offset: state.offset, works }
  }

  function advanceFrame() {
    state.frameIndex++
    commitLayout()
    if (state.pendingScroll !== 0) {
      state.offset = Math.min(state.maxOffset, Math.max(0, state.offset + state.pendingScroll))
      state.pendingScroll = 0
    }
    const due = state.callbacks.splice(0, state.callbacks.length)
    due.forEach(callback => callback.onFrame(state.frameIndex * FRAME_MS * 1e6))
    updateAnimations()
    const snapshot = renderSnapshot()
    state.snapshots.push(snapshot)
    callFinishedAnimations()
    return snapshot
  }

  return {
    state,
    ui,
    view,
    poses,
    sink,
    apply,
    centerId,
    scrollBy,
    rectOfId,
    commitLayout,
    observerCount: () => listeners.size,
    advanceFrame,
    renderSnapshot,
  }
}

function near(actual, expected, tolerance, message) {
  assert.ok(Math.abs(actual - expected) <= tolerance,
    `${message}: got ${actual}, expected ${expected} (tolerance ${tolerance})`)
}

function nearBox(actual, expected, tolerance, message) {
  near(actual.x, expected.x, tolerance, `${message} x`)
  near(actual.y, expected.y, tolerance, `${message} y`)
  near(actual.width, expected.width, tolerance, `${message} width`)
  near(actual.height, expected.height, tolerance, `${message} height`)
}

function runScenario(options = {}) {
  const uiUtilsNeeded = options.sync !== false
  let modelBox = undefined
  const syncUtils = options.deferLayout === true
    ? {
        applySync(task) {
          return task()
        },
        flushUpdates() {},
        flushUIUpdates() {},
      }
    : options.deferApplySyncOnly === true
      ? {
          applySync(task) {
            return task()
          },
          flushUpdates() {
            modelBox.model.commitLayout()
          },
          flushUIUpdates() {
            modelBox.model.commitLayout()
          },
        }
      : {
          applySync(task) {
            const result = task()
            modelBox.model.commitLayout()
            return result
          },
          flushUpdates() {
            modelBox.model.commitLayout()
          },
          flushUIUpdates() {
            modelBox.model.commitLayout()
          },
        }
  const motion = loadMotion(uiUtilsNeeded ? syncUtils : undefined)
  modelBox = { motion }
  const model = makeModel(options)
  modelBox.model = model
  model.motion = motion
  const controller = new motion.GalleryLayoutMotionController()
  const oldSnapshot = model.renderSnapshot()
  const before = controller.capture(model.ui, model.view, ANCHOR_INDEX)
  const anchorY = 255.65 // old anchor cover center in scroller-local vp (w3: y 185.5 + 140.3/2)
  const fraction = 0.5
  const sink = model.sink
  const realRequest = new motion.GalleryPinchColumnRequest(
    ANCHOR_ID,
    fraction,
    anchorY,
    false,
    ANCHOR_INDEX,
    true,
    () => model.rectOfId(ANCHOR_ID),
    () => model.centerId(ANCHOR_ID),
    (id, targetTop, appliedDy) => {
      model.state.events.push({ id, targetTop, appliedDy, measuredNow: model.rectOfId(ANCHOR_ID)?.y })
    },
    140.3,
  )
  model.showAnchorY = anchorY
  controller.change(model.ui, model.view, before, ANCHOR_INDEX, model.apply, sink, 1, options.menu ? undefined : realRequest)
  return { model, controller, before, oldSnapshot, anchorY, fraction, motion }
}

test('pinch apply/center handoff publishes start poses before the first frame; never paints uncorrected target', () => {
  const { model, oldSnapshot, anchorY, fraction } = runScenario({ motion: 'staggered' })
  assert.ok(oldSnapshot.works.size === IDS.length, 'fixture has all works before apply')
  const oldVisible = new Set(IDS.filter(id => {
    const img = oldSnapshot.works.get(id).image
    return img.y < SCREEN.height && img.y + img.height > 0
  }))
  assert.equal(oldVisible.size, IDS.length, 'fixture keeps every work visible before apply')

  const maxFrames = 120
  for (let i = 0; i < maxFrames; i++) {
    model.advanceFrame()
    if (model.state.finishedFrame >= 0) break
  }
  assert.ok(model.state.finishedFrame >= 0, 'spring motion finished within the frame budget')
  const frames = model.state.snapshots
  assert.ok(frames.length > 2, 'need multiple rendered frames to inspect timing')

  // First frame after apply: old pictures must still be present at their old boxes (image/cover
  // start pose), never the uncorrected target layout.
  const first = frames[0]
  for (const id of oldVisible) {
    nearBox(first.works.get(id).image, oldSnapshot.works.get(id).image, 0.05,
      `frame 1 old picture continuity for ${id}`)
  }
  // Start poses must be published in the apply/center turn itself (frameIndex 0), not after
  // one or more postFrameCallback polls.
  assert.equal(model.state.beginFrame, 0,
    'start poses must be published synchronously with apply/center before the first new-layout frame')

  // No frame before the spring starts may show the target layout unposed. With start poses in
  // frame 1, every frame from 1 onward must be either a posed start/interpolated frame or the
  // final rest frame after finish.
  const anchorStart = oldSnapshot.works.get(BARE_ANCHOR).image
  const finalSnapshot = frames[frames.length - 1]
  const anchorTarget = finalSnapshot.works.get(BARE_ANCHOR).image
  let sawMiddle = false
  for (let i = 0; i < frames.length; i++) {
    const img = frames[i].works.get(BARE_ANCHOR).image
    const inTransition = i === 0 || i < frames.length - 1
    if (inTransition && frames[i].frame > 1) {
      // Intermediate spring frames must stay between the start and target x/y trajectory;
      // a jump back to the target layout before the old pose is forbidden.
      const minX = Math.min(anchorStart.x, anchorTarget.x) - 0.5
      const maxX = Math.max(anchorStart.x, anchorTarget.x) + 0.5
      const minY = Math.min(anchorStart.y, anchorTarget.y) - 0.5
      const maxY = Math.max(anchorStart.y, anchorTarget.y) + 0.5
      assert.ok(img.x >= minX && img.x <= maxX && img.y >= minY && img.y <= maxY,
        `frame ${frames[i].frame} anchor image outside old->target trajectory: ${JSON.stringify(img)}`)
      if (Math.abs(img.x - anchorStart.x) > 1 || Math.abs(img.y - anchorStart.y) > 1) sawMiddle = true
    }
  }
  nearBox(frames[0].works.get(BARE_ANCHOR).image, anchorStart, 0.05, 'frame 1 anchor keeps old box')
  nearBox(anchorTarget, finalSnapshot.works.get(BARE_ANCHOR).image, 0.05, 'final anchor at measured target')
  assert.ok(sawMiddle, 'spring produces intermediate frames between old and target boxes')

  // No frame before start pose publish: emulate the old failure case explicitly.
  for (let f = 1; f < model.state.beginFrame; f++) {
    const snap = frames[f - 1]
    for (const id of oldVisible) {
      nearBox(snap.works.get(id).image, oldSnapshot.works.get(id).image, 0.05,
        `frame ${f} must keep old picture before pose publish`)
    }
  }

  // Landing measured and reverse metadata: onCorrected gets the measured top, not a prediction.
  assert.equal(model.state.events.length, 1, 'onCorrected called exactly once')
  const event = model.state.events[0]
  const finalRect = model.rectOfId(ANCHOR_ID)
  near(event.targetTop, finalRect.y, 0.001, 'onCorrected top must be measured after scroll')
  near(finalRect.y + fraction * finalRect.height, anchorY, 0.25, 'measured anchor center lands at anchorY')
  assert.equal(model.state.scrollCalls.length, 1, 'one synchronous anchor correction scroll')

  // Stagger semantics: springs use rank-based delays and are dispatched in the apply turn.
  const springs = model.state.springAnimations
  assert.ok(springs.length >= 2, 'multi-step plan plays multiple staggered spring ranks')
  assert.equal(springs[0].options.delay ?? 0, 0, 'first rank starts immediately')
  assert.ok(springs.some(animation => (animation.options.delay ?? 0) > 0), 'stagger delays remain > 0')
  springs.forEach((animation, rank) => {
    assert.equal(animation.dispatchFrame, 0, `rank ${rank} spring dispatched in apply turn`)
    assert.equal(animation.options.delay ?? 0, rank * 22, `rank ${rank} delay remains rank*22ms`)
  })
})

test('motion off lands directly on corrected target in the apply turn without springs or start poses', () => {
  const { model, oldSnapshot, anchorY, fraction } = runScenario({ motion: 'off' })
  assert.equal(model.state.events.length, 1, 'off mode still reports measured landing synchronously')
  assert.equal(model.state.beginCount, 0, 'off mode must not publish motion start poses')
  assert.equal(model.state.springAnimations.length, 0, 'off mode must not schedule springs')
  model.advanceFrame()
  const first = model.state.snapshots[0]
  const rect = model.rectOfId(ANCHOR_ID)
  near(rect.y + fraction * rect.height, anchorY, 0.25, 'off mode final anchor center')
  const event = model.state.events[0]
  near(event.targetTop, rect.y, 0.001, 'off mode reported measured top')
  // Direct final layout: anchor is at its corrected new target, not old start pose.
  const finalBox = layoutBoxes('new').find(box => box.id === 'w3').cover
  const target = { x: finalBox.x, y: finalBox.y - model.state.offset, width: finalBox.width, height: finalBox.height }
  nearBox(first.works.get(BARE_ANCHOR).image, target, 0.05, 'off mode first frame shows final target')
})

function assertFirstFrameOld(model, oldSnapshot, visibleIds) {
  const frames = model.state.snapshots
  assert.ok(frames.length > 0, 'expected at least one rendered frame')
  const first = frames[0]
  for (const id of visibleIds) {
    nearBox(first.works.get(id).image, oldSnapshot.works.get(id).image, 0.05,
      `frame 1 old picture continuity for ${id}`)
  }
}

function runUntilFinished(model, maxFrames = 120) {
  for (let i = 0; i < maxFrames; i++) {
    model.advanceFrame()
    if (model.state.finishedFrame >= 0) return
  }
  assert.fail('motion/verification did not finish within the frame budget')
}

function visibleIdsOf(snapshot) {
  return IDS.filter(id => {
    const img = snapshot.works.get(id).image
    return img.y < SCREEN.height && img.y + img.height > 0
  })
}

test('deferred applySync that still commits through flushUIUpdates publishes in the apply turn', () => {
  const { model, oldSnapshot, anchorY, fraction } = runScenario({
    motion: 'staggered',
    deferApplySyncOnly: true,
  })
  assert.equal(model.state.events.length, 1, 'measured correction finishes in the apply turn')
  assert.equal(model.state.beginFrame, 0, 'start poses published before the first frame')
  const visible = visibleIdsOf(oldSnapshot)
  runUntilFinished(model)
  const frames = model.state.snapshots
  assertFirstFrameOld(model, oldSnapshot, visible)
  nearBox(frames[0].works.get(BARE_ANCHOR).image, oldSnapshot.works.get(BARE_ANCHOR).image, 0.05,
    'deferred-applySync frame 1 keeps old picture')
  assert.equal(model.state.springAnimations[0].dispatchFrame, 0, 'springs dispatched at apply turn')
  const finalRect = model.rectOfId(ANCHOR_ID)
  near(finalRect.y + fraction * finalRect.height, anchorY, 0.25, 'anchor lands centered')
  near(model.state.events[0].targetTop, finalRect.y, 0.001, 'measured landing reported')
})

test('layout landing deferred to the next frame still draws old pictures on frame 1 (no uncorrected target)', () => {
  const { model, oldSnapshot, anchorY, fraction } = runScenario({
    motion: 'staggered',
    deferLayout: true,
  })
  assert.equal(model.state.events.length, 0, 'no correction is reported against old geometry')
  assert.equal(model.state.beginCount, 0, 'no start poses are published against old geometry')
  assert.equal(model.state.springAnimations.length, 0, 'no spring starts before the new layout lands')
  const visible = visibleIdsOf(oldSnapshot)
  runUntilFinished(model)
  const frames = model.state.snapshots
  const first = frames[0]
  assert.equal(first.mode, 'new', 'frame 1 is the first frame with the committed new layout')
  for (const id of visible) {
    nearBox(first.works.get(id).image, oldSnapshot.works.get(id).image, 0.05,
      `deferred layout frame 1 old picture continuity for ${id}`)
  }
  assert.equal(model.state.beginFrame, 1,
    'start poses publish in the first new-layout frame callback before that frame renders')
  assert.equal(model.state.springAnimations[0].dispatchFrame, 1, 'springs start in the same frame')
  assert.ok(model.state.springAnimations.some(animation => (animation.options.delay ?? 0) > 0),
    'stagger delays remain')
  const finalRect = model.rectOfId(ANCHOR_ID)
  near(finalRect.y + fraction * finalRect.height, anchorY, 0.25, 'deferred handoff lands measured centered')
  assert.equal(model.state.events.length, 1, 'measured correction reported once')
  near(model.state.events[0].targetTop, finalRect.y, 0.001, 'reported top is measured after landing')
  assert.equal(model.state.scrollCalls.length, 1, 'one correction scroll')
})

test('scroll consumed on the next frame is not reported as corrected in the apply turn', () => {
  const { model, oldSnapshot, anchorY, fraction } = runScenario({
    motion: 'staggered',
    scrollMode: 'deferred',
  })
  const visible = visibleIdsOf(oldSnapshot)
  // Sync attempt cannot observe the scroll yet: must not claim success, report or start springs.
  assert.equal(model.state.events.length, 0, 'onCorrected must wait until the scroll is verified')
  assert.equal(model.state.springAnimations.length, 0, 'springs must not start on an unverified scroll')
  assert.equal(model.state.scrollCalls.length, 1, 'sync turn requests the scroll once')
  assert.equal(model.state.beginFrames[0], 0, 'provisional start poses keep old pictures on frame 1')
  model.advanceFrame()
  assertFirstFrameOld(model, oldSnapshot, visible)
  assert.equal(model.state.events.length, 1, 'verified scroll completes on the frame it is consumed')
  near(model.state.events[0].targetTop, model.rectOfId(ANCHOR_ID).y, 0.001,
    'reported top is the measured post-scroll rect')
  assert.equal(model.state.springAnimations[0].dispatchFrame, 1, 'springs start after verified landing')
  runUntilFinished(model)
  const finalRect = model.rectOfId(ANCHOR_ID)
  near(finalRect.y + fraction * finalRect.height, anchorY, 0.25, 'verified scroll anchors correctly')
  assert.equal(model.state.scrollCalls.length, 1, 'no duplicate scroll request')
})

test('ignored scroll stops at the bounded retry limit and reports the actual measured landing', () => {
  const { model, oldSnapshot, anchorY, fraction } = runScenario({
    motion: 'staggered',
    scrollMode: 'ignored',
  })
  const visible = visibleIdsOf(oldSnapshot)
  assert.equal(model.state.events.length, 0, 'ignored scroll is not reported as corrected in apply turn')
  assert.equal(model.state.springAnimations.length, 0, 'springs wait for bounded verification')
  assert.equal(model.state.beginFrames[0], 0, 'provisional poses keep old picture while verifying')
  runUntilFinished(model)
  const frames = model.state.snapshots
  nearBox(frames[0].works.get(BARE_ANCHOR).image, oldSnapshot.works.get(BARE_ANCHOR).image, 0.05,
    'frame 1 keeps old picture while scroll is unconsumed')
  assert.equal(model.state.events.length, 1, 'bounded stop reports measured landing once')
  assert.equal(model.state.scrollCalls.length, 2, 'bounded retry: one request plus one retry')
  const finalRect = model.rectOfId(ANCHOR_ID)
  near(model.state.events[0].targetTop, finalRect.y, 0.001, 'reported top is measured, not predicted')
  assert.ok(Math.abs(model.state.events[0].targetTop - (finalRect.y - 83.75)) > 1,
    'must not report a predicted centered top')
  assert.ok(Math.abs(finalRect.y + fraction * finalRect.height - anchorY) > 10,
    'ignored scroll leaves residual; landing is reported honestly')
  assert.equal(model.state.springAnimations[0].dispatchFrame, 2,
    'springs start only after the bounded verification frames, against the measured boxes')
})

test('real boundary clamp keeps measured landing semantics and does not misreport residual as corrected in apply turn', () => {
  const { model, oldSnapshot, anchorY, fraction } = runScenario({
    motion: 'staggered',
    scrollMode: 'apply',
    maxOffset: 250,
  })
  const visible = visibleIdsOf(oldSnapshot)
  // First scroll moves partially to the boundary; second clamps. Residual remains after max scrolls.
  assert.equal(model.state.events.length, 0, 'residual at cap is not reported as sync success')
  assert.equal(model.state.springAnimations.length, 0, 'springs wait for measured verification')
  assert.equal(model.state.beginFrames[0], 0, 'provisional poses keep old pictures on frame 1')
  runUntilFinished(model)
  const first = model.state.snapshots[0]
  nearBox(first.works.get(BARE_ANCHOR).image, oldSnapshot.works.get(BARE_ANCHOR).image, 0.05,
    'frame 1 keeps old picture at clamped start')
  assert.equal(model.state.events.length, 1, 'clamped landing reported once after verification')
  assert.equal(model.state.scrollCalls.length, 2, 'bounded scroll attempts')
  const finalRect = model.rectOfId(ANCHOR_ID)
  near(model.state.events[0].targetTop, finalRect.y, 0.001, 'clamped measured top reported')
  near(finalRect.y, 257.2, 0.01, 'clamped layout top measured')
  assert.ok(Math.abs(finalRect.y + fraction * finalRect.height - anchorY) > 10,
    'boundary keeps its real residual instead of inventing centering')
  assert.equal(model.state.springAnimations[0].dispatchFrame, 1,
    'motion starts after one verification frame against actual clamped boxes')
  nearBox(model.state.snapshots[model.state.snapshots.length - 1].works.get(BARE_ANCHOR).image,
    { x: 6.5, y: 257.2, width: 122.2, height: 92 }, 0.05,
    'final measured landing matches clamped boxes')
})


test('retained feed follows the current box on reversal and releases after cancellation', () => {
  const motion = loadMotion({ applySync: f => f(), flushUIUpdates() {} })
  const controller = new motion.GalleryLayoutMotionController()
  const id = 'scope:4417231'
  const old = {x:296,y:890,width:268,height:384}
  const target = {x:13,y:789,width:409,height:586}
  let box = old
  const frames = []
  const ui = {
    animateTo: (_, update) => update(),
    postFrameCallback: f => frames.push(f),
    getFrameNodeById: () => box && ({getMeasuredSize:()=>box,getPositionToWindow:()=>box}),
    px2vp: n => n,
  }
  const view = {itemCount:1, windowHeight:1920, motion:'synchronized', containerKey:'scope:grid',
    itemRect:()=>box, workIdAt:()=>id, partNodeId:()=> 'cover', permanentFeed:()=>true}
  let held = 0, pose, image
  const sink = {
    begin(plan){pose=plan.steps.get(id).item;image=plan.steps.get(id).parts.get('image')},
    hold(n){held=n},releaseHold(){held=0}, finish(){pose=undefined},
    applyItem(_,key,p){ assert.equal(key,id); pose=p },
    applyPart(_,part,p){ if(part==='image') image=p },
  }
  const drawn = ()=>({ x:box.x+pose.x, y:box.y+pose.y, width:box.width*image.sx, height:box.height*image.sy })
  const frame = ms => frames.splice(0).forEach(callback=>callback.onFrame(ms*1e6))
  const change = to => controller.change(ui,view,controller.capture(ui,view,0),0,()=>{
    assert.equal(held,1,'visible native work retained before mutation')
    box=to
  },sink)
  change(target)
  nearBox(drawn(),old,.001,'initial')
  frame(16)
  frame(90)
  const current = drawn()
  assert.ok(current.x>target.x && current.x<old.x)
  change(old)
  nearBox(drawn(),current,.001,'interrupt')
  frame(110)
  nearBox(drawn(),current,.001,'first reversed')
  frame(1200)
  assert.equal(held,0)
  assert.equal(frames.length,0)
  change(target)
  controller.reset()
  sink.finish()
  sink.releaseHold()
  frame(1300)
  assert.equal(pose,undefined)
  assert.equal(frames.length,0)
})

// e210–212 / Koma f0ab91851: crossing is allowed. The former disjointness
// assertion required moving a neighbour off its own measured path.
function onMeasuredPath(actual, start, end, t, label) {
  for (const part of ['x','y','width','height']) {
    near(actual[part],start[part]+(end[part]-start[part])*t,.001,label+' '+part)
  }
}

test('crossing waterfall cards keep their own progress on both axes', () => {
  const { galleryFeedFrame } = loadMotion()
  const card = (id,x,y,width,height) => ({id,index:Number(id),rect:{x,y,width,height},
    parts:new Map([['cover',{x,y,width,height:height-100}]])})
  const start = [card('1',14,574,410,674),card('2',438,1070,410,330)]
  const end = [card('1',296,674,267,474),card('2',14,1190,267,250)]
  for (const [from,to] of [[start,end],[end,start]]) {
    let prior = from[1].rect.y
    for (let n=0;n<=40;n++) {
      const [a,b] = galleryFeedFrame(from,to,()=>n/40).map(c=>c.rect)
      if (n===0 || n===40) nearBox(b,(n===0 ? from : to)[1].rect,.001,'crossing endpoint')
      assert.ok(Math.abs(b.y-prior)<40, `lane transition jumped ${b.y-prior} in sample ${n}`)
      prior = b.y
      for (const [i,box] of [a,b].entries()) onMeasuredPath(box,from[i].rect,to[i].rect,n/40,'crossing '+n)
    }
  }
})

test('4417807 menu changes resize the crop, not the aspect ratio of the fitted bitmap', () => {
  const { galleryFeedFrame } = loadMotion()
  const source = fs.readFileSync(path.resolve(root, 'shared/src/main/ets/components/EhThumbnail.ets'), 'utf8')
  const methods = source.slice(source.indexOf('  private hasSourceSize()'), source.indexOf('  private transitionForegroundOpacity()'))
  const constants = source.split('\n').filter(line => line.startsWith('const GRID_COVER_')).join('\n')
  const code = ts.transpileModule(constants+'\nclass Thumb {\n'+methods+'\n}\nnew Thumb()', {
    compilerOptions: {target:ts.ScriptTarget.ES2020}
  }).outputText
  const thumb = vm.runInNewContext(code,{ImageFit:{Contain:1,Cover:2,Fill:3}})
  thumb.sourceWidth=16
  thumb.sourceHeight=9
  const card = height => ({id:'4417807',index:0,rect:{x:438,y:240,width:410,height:height+100},
    parts:new Map([['cover',{x:438,y:240,width:410,height}]])})
  for (const [from,to] of [[303,586],[586,303]]) {
    thumb.feedSlot=true
    for (let i=0;i<=20;i++) {
      const [sample] = galleryFeedFrame([card(from)],[card(to)],()=>i/20)
      const rect = sample.rect
      const coverHeight = sample.parts.get('cover').height
      thumb.coverRatio=rect.width/coverHeight
      thumb.forceCoverFit=to===303
      if (thumb.forceCoverFit) {
        assert.equal(thumb.coverRatioSurfaceObjectFit(),2)
      } else {
        const width=rect.width*parseFloat(thumb.coverRatioSurfaceWidth())/100
        const height=coverHeight*parseFloat(thumb.coverRatioSurfaceHeight())/100
        near(width/height,16/9,1e-6,'fitted pool cover')
        near(height,230.625,0.001,'pool height')
      }
    }
  }
})


test('permanent feed holds the old four edges through deferred pinch and first painted frame', () => {
  for (const deferLayout of [false,true]) {
    const { model,oldSnapshot } = runScenario({ feed:true, deferLayout,containerKey:'scope:grid' })
    runUntilFinished(model)
    const frames = model.state.snapshots
    for (const id of visibleIdsOf(oldSnapshot)) {
      const from = oldSnapshot.works.get(id).image
      const to = frames.at(-1).works.get(id).image
      nearBox(frames[0].works.get(id).image,from,0.05,'feed first '+id)
      for (const frame of frames) {
        const { x } = frame.works.get(id).image
        assert.ok(x >= Math.min(from.x,to.x)-.05 && x <= Math.max(from.x,to.x)+.05,
          'grid '+id+' left interval at '+x+' (old '+from.x+', new '+to.x+')')
      }
    }
    assert.equal(model.state.held,0)
  }
})

test('late retained cover joins at its old edges without replaying mounted neighbours', () => {
  const { model, oldSnapshot } = runScenario({feed:true,lateCover:'scope:w2',containerKey:'scope:grid'})
  runUntilFinished(model)
  const frames = model.state.snapshots
  assert.ok(model.state.beginFrames.includes(2),'late child is first measurable in frame 2')
  nearBox(frames[0].works.get('w3').image,oldSnapshot.works.get('w3').image,.05,'mounted neighbour')
  for (const id of ['w2','w3']) {
    nearBox(frames[1].works.get(id).image,oldSnapshot.works.get(id).image,.05,'first mounted frame '+id)
  }
  assert.equal(model.state.held,0)
})

test('same measured work across waterfall, grid, list and return keeps the first clip and the final box', () => {
  const motion = loadMotion({applySync:f=>f(), flushUIUpdates(){}})
  const controller = new motion.GalleryLayoutMotionController()
  const id='scope:4417807'
  const boxes = {
    waterfall:{x:438,y:240,width:410,height:303},
    grid:{x:438,y:240,width:410,height:586},
    list:{x:24,y:100,width:245,height:360}
  }
  let mode='waterfall', held=0, plan
  const frames=[]
  const item = () => ({...boxes[mode], width: mode==='list'?814:410, height:boxes[mode].height+(mode==='list'?0:100)})
  const node = { getMeasuredSize:()=>boxes[mode], getPositionToWindow:()=>boxes[mode] }
  const ui = {getFrameNodeById:()=>node,px2vp:n=>n,animateTo:(_,f)=>f(),postFrameCallback:f=>frames.push(f)}
  const view = {itemCount:1, windowHeight:1920, motion:'synchronized', containerKey:'scope',
    itemRect:item, workIdAt:()=>id, partNodeId:()=> 'cover', permanentFeed:()=>true}
  const sink = {hold:n=>{held=n},releaseHold:()=>{held=0}, begin:p=>{plan=p},finish(){},applyItem(){},applyPart(){}}
  for (const target of ['grid','waterfall','list','waterfall']) {
    const old = boxes[mode]
    controller.change(ui,view,controller.capture(ui,view,0),0,()=>{assert.equal(held,1);mode=target},sink)
    const step = plan.steps.get(id)
    const part=step.parts.get('cover'), image=step.parts.get('image'), box=boxes[mode]
    nearBox({x:box.x+step.item.x+part.x,y:box.y+step.item.y+part.y,
      width:box.width*image.sx,height:box.height*image.sy},old,.001,'menu first '+mode)
    for (let n=0;n<=60 && frames.length;n++) frames.splice(0).forEach(f=>f.onFrame(n*16e6))
    assert.equal(held,0)
    nearBox(controller.capture(ui,view,0)[0].parts.get('cover'),box,.001,'menu settled '+mode)
  }
})

test('r23 waterfall keeps the pressed cover fraction while adjacent works exchange sides', () => {
  const { galleryFeedFrame } = loadMotion()
  const card = (id,x,y,width,height,cover) => ({id,index:["1","2","4419393","4419176"].indexOf(id),rect:{x,y,width,height},
    parts:new Map([['cover',{x,y,width,height:cover}],['title',{x,y:y+cover,width,height:height-cover}]])})
  // Video pixels. Measured anchor, neighbouring bounds reconstructed from f682/f711.
  const old = [card('1',14,-405,410,855,580),card('2',14,466,410,674,410),
    card('4419393',438.43,452.36,409.72,860,580.6),card('4419176',14,1154,410,604,308)]
  const end = [card('1',296,552,268,700,380),card('2',578,552,268,630,268),
    card('4419393',14.19,552.13,268.41,699,380.37),card('4419176',578,1196,268,450,202)]
  for (const [from,to] of [[old,end],[end,old]]) {
    for (const fraction of [0.501,0.23,0.81]) {
      const point = box => box.y + fraction * box.height
      const pin = point(from[2].parts.get('cover'))
      const dy = pin - point(to[2].parts.get('cover'))
      const shifted = to.map(v=>({...v,rect:{...v.rect,y:v.rect.y+dy},
        parts:new Map([...v.parts].map(([k,b])=>[k,{...b,y:b.y+dy}]))}))
      for (let n=0;n<=120;n++) {
        const progress = id => Math.min(1,Math.max(0,(n-from.findIndex(v=>v.id===id)*6)/100))
        const frame = galleryFeedFrame(from,shifted,progress)
        near(point(frame[2].parts.get('cover')),pin,0.001,'finger point at '+n)
        for (const [i,v] of frame.entries()) {
          if (!n || n===120) nearBox(v.rect,(!n?from:shifted)[i].rect,.001,'endpoint')
          const t=progress(v.id)
          onMeasuredPath(v.rect,from[i].rect,shifted[i].rect,t,'card '+v.id)
          for (const [key,rect] of v.parts) {
            onMeasuredPath(rect,from[i].parts.get(key),shifted[i].parts.get(key),t,key+' '+v.id)
          }
        }
      }
    }
  }
})

test('collapsed HDS toolbar returns null, then stale candidates before the real More click', async () => {
  const file = path.resolve(root,'entry/src/ohosTest/ets/test/GalleryPinchColumnMotion.test.ets')
  const trial = fs.readFileSync(file,'utf8')
  const code = [trial.slice(trial.indexOf('async function waitUntil('),trial.indexOf('async function dumpUntilStable(')),
    trial.slice(trial.indexOf('async function findAndClickText('),trial.indexOf('function cardByGid('))].join('\n')
  const calls=[]
  const stale={getBounds:async()=>{throw Object.assign(Error('stale'),{code:17000004})}}
  let clicks=0
  const more={getBounds:async()=>({left:1100,right:1200,top:120,bottom:220}),click:async()=>{
    if (!clicks++) throw Object.assign(Error('destroyed'),{code:17000004})
    calls.push('更多')
  }}
  const driver={delayMs:async()=>{},getDisplaySize:async()=>({x:1276,y:2848}),swipe:async(x,y,x2,y2)=>calls.push(y2>y?'reverse':'forward'),
    findComponents:async()=>calls.length?[stale,more]:null,findComponent:async key=>
      key==='hdsNavigationMoreButton'?null:{click:async()=>calls.push(key)}}
  const ui=vm.runInNewContext(ts.transpile(code,{target:ts.ScriptTarget.ES2020})+';({revealTitleBar,openLayoutMenuAndPick})',
    {ON:{description:x=>x,id:x=>x,text:x=>x},TestLayoutIsolation:{isEnabled:()=>true}})
  await ui.revealTitleBar(driver)
  await ui.openLayoutMenuAndPick(driver,'网格',()=>{})
  assert.equal(clicks,2)
  assert.deepEqual(calls,['reverse','更多','列表视图','网格'])
})


test('r23 native feed commits never expose a bare destination before inverse poses', () => {
  const commits=[]
  const { oldSnapshot } = runScenario({feed:true,containerKey:'scope:grid',onCommit:s=>commits.push(s)})
  assert.ok(commits.length)
  for (const commit of commits) {
    for (const id of visibleIdsOf(oldSnapshot)) {
      nearBox(commit.works.get(id).image,oldSnapshot.works.get(id).image,.05,'commit '+id)
    }
  }
})

test('r24 offscreen grid row retains its full measured height when native itemRect is unavailable', () => {
  const {galleryVisibleItems} = loadMotion()
  const cover = {x:6,y:-300,width:606.5/3.5,height:866.43/3.5}
  const row = {...cover,height:cover.height+66+4}
  const id = 'scope:4419176'
  const view = {itemCount:2,windowHeight:814,permanentFeed:()=>true,workIdAt:i=>i?'scope:4417407':id,
    itemRect:i=>i?{...row,y:26}:undefined,partNodeId:(work,part)=>work+':'+part}
  const node = (box)=>({getMeasuredSize:()=>box,getPositionToWindow:()=>box})
  const ui = {px2vp:n=>n,getFrameNodeById:key=>key===id+':item'?node(row):key===id+':cover'?node(cover):undefined}
  const measured = galleryVisibleItems(ui,view,1,new Set([id]))
  assert.equal(measured[0].id,id)
  near((row.height-measured[0].rect.height)*3.5,0,.01,'release drift in device px')
  const withoutItem = galleryVisibleItems({...ui,getFrameNodeById:key=>key===id+':cover'?node(cover):undefined},
    view,1,new Set([id]))
  assert.ok(!withoutItem.some(item=>item.id===id),'never write cover-only metrics to the whole row')
})

test('r24 native layout between apply and frame callback cannot expose the bare feed', () => {
  for (const menu of [false, true]) {
    const {model, oldSnapshot} = runScenario({feed:true,deferLayout:true,nativeObserver:true,menu})
    model.commitLayout()
    const painted = model.renderSnapshot()
    for (const id of visibleIdsOf(oldSnapshot)) {
      nearBox(painted.works.get(id).image,oldSnapshot.works.get(id).image,.05,'native first paint '+id)
    }
    runUntilFinished(model)
    assert.equal(model.state.held,0)
    assert.equal(model.observerCount(),0)
  }
})
