import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import vm from 'node:vm'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'

// Runs the real shared GalleryLayoutMotionController pinch correction against frame-based
// geometry. Models the r17 waterfall 2->3 evidence: apply() changes list state, but getItemRect
// still reports the old 2-column centered rect until the new layout has actually landed.
const require = createRequire(import.meta.url)
const studio = process.env.DEVECO_STUDIO_APP ?? '/Applications/DevEco-Studio.app'
const ts = require(process.env.TYPESCRIPT_PATH ?? path.join(studio, 'Contents/tools/hvigor/hvigor/node_modules/typescript'))
const root = fileURLToPath(new URL('../', import.meta.url))

const arkuiStub = {
  curves: { springMotion: (response, damping) => ({ response, damping }) },
  FrameCallback: class FrameCallback {
    onFrame() {}
    onIdle() {}
  },
  AppStorageV2: { connect: () => undefined },
}

function loadMotion() {
  const filename = path.resolve(root, 'shared/src/main/ets/state/GalleryLayoutMotion.ets')
  const source = fs.readFileSync(filename, 'utf8')
  const motionSettings = {
    appMotion: () => ({ response: 0.3, damping: 1, duration: ms => ms, delay: ms => ms }),
    MotionPolicy: { duration: () => 900, delayFor: () => 0 },
    connectMotionSettings: () => ({ layoutMotion: 'staggered' }),
  }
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

const motion = loadMotion()

const ANCHOR_Y = 546.8571428571429
const FRACTION = 0.5006673902226656
const OLD_HEIGHT = 140.30769230769232 // 456px at density 3.25
const NEW_HEIGHT = 92 // 299px at density 3.25

function evidenceViewport(options = {}) {
  const layoutFrames = options.layoutFrames ?? 2
  const scrollMode = options.scrollMode ?? 'apply'
  const oldBase = 476.62
  const newBase = 382.26
  const oldCenterTop = 269.23
  const newCenterTop = 293.42
  const state = {
    layout: 'old',
    pendingLayout: false,
    framesAfterApply: 0,
    offset: 0,
    scrollCalls: [],
    corrected: [],
  }
  function rect() {
    if (state.layout === 'old') return { y: oldBase - state.offset, height: OLD_HEIGHT }
    return { y: newBase - state.offset, height: NEW_HEIGHT }
  }
  function advanceFrame() {
    if (!state.pendingLayout) return
    state.framesAfterApply++
    if (state.framesAfterApply >= layoutFrames) {
      state.pendingLayout = false
      state.layout = 'new'
    }
  }
  function apply() {
    state.pendingLayout = true
    state.framesAfterApply = 0
  }
  function center() {
    state.offset = state.layout === 'old' ? oldBase - oldCenterTop : newBase - newCenterTop
  }
  function scrollBy(dy) {
    state.scrollCalls.push(dy)
    if (scrollMode === 'apply') state.offset += dy
  }
  function currentCenter() {
    const r = rect()
    return r.y + FRACTION * r.height
  }
  return {
    state,
    view: {
      containerKey: 'waterfall-test',
      itemCount: 1,
      windowHeight: 824,
      motion: 'staggered',
      itemRect: () => {
        const r = rect()
        return { x: 0, y: r.y, width: 100, height: r.height + 145 }
      },
      workIdAt: () => '4417407',
      partNodeId: () => undefined,
      scrollBy: dy => scrollBy(dy),
    },
    apply,
    center,
    scrollBy,
    rect,
    currentCenter,
    advanceFrame,
  }
}

function frameUi(model) {
  const frames = []
  const ui = {
    animateTo: (_options, action) => {
      action()
    },
    postFrameCallback: callback => {
      frames.push(callback)
    },
  }
  function runFrame() {
    model.advanceFrame()
    const callback = frames.shift()
    if (callback === undefined) return false
    callback.onFrame(0)
    return true
  }
  function drain(maxFrames = 40) {
    let count = 0
    while (count < maxFrames && frames.length > 0) {
      runFrame()
      count++
    }
    return count
  }
  return { ui, frames, runFrame, drain }
}

function makeSink(log) {
  return {
    hold: () => {},
    releaseHold: () => {},
    begin: plan => log.push(['begin', plan.steps.size]),
    applyItem: () => {},
    applyPart: () => {},
    finish: () => {},
    syncCoverHeights: () => {},
  }
}

function beforeItem() {
  return {
    index: 0,
    id: '4417407',
    rect: { x: 0, y: 476.62, width: 100, height: OLD_HEIGHT + 145 },
    parts: new Map([['cover', { x: 0, y: 476.62, width: 100, height: OLD_HEIGHT }]]),
  }
}

function makeRequest(model, events) {
  return new motion.GalleryPinchColumnRequest(
    '4417407',
    FRACTION,
    ANCHOR_Y,
    false,
    0,
    true,
    () => model.rect(),
    () => model.center(),
    (id, targetTop, appliedDy) => events.push({ id, targetTop, appliedDy, actual: model.rect().y }),
    OLD_HEIGHT,
  )
}

test('waterfall 2to3 waits for new layout frames and corrects against measured new geometry', () => {
  const model = evidenceViewport({ layoutFrames: 2 })
  const frames = frameUi(model)
  const events = []
  const sinkLog = []
  const controller = new motion.GalleryLayoutMotionController()
  controller.change(
    frames.ui,
    model.view,
    [beforeItem()],
    0,
    model.apply,
    makeSink(sinkLog),
    1,
    makeRequest(model, events),
  )

  // The width state mutation happens synchronously, but the old 2-column rect must not be
  // trusted as the new layout: no scroll/correction/spring may commit before frames land.
  assert.equal(model.state.scrollCalls.length, 0, 'scrollBy must wait for the new layout')
  assert.equal(events.length, 0, 'onCorrected must not report the old-layout rect as ready')
  assert.equal(sinkLog.length, 0, 'spring motion must wait for verified correction')

  frames.drain()
  assert.equal(model.state.layout, 'new')
  assert.equal(model.state.scrollCalls.length, 1)
  assert.ok(Math.abs(model.currentCenter() - ANCHOR_Y) <= 0.25, `anchor center ${model.currentCenter()} vs ${ANCHOR_Y}`)
  assert.equal(events.length, 1)
  assert.ok(Math.abs(events[0].targetTop - model.rect().y) <= 0.001, 'reported top must be measured, not predicted')
  assert.ok(Math.abs(events[0].targetTop - 500.8) <= 0.25)
  assert.equal(sinkLog.filter(entry => entry[0] === 'begin').length, 1)
})

test('ignored scrollBy is verified and reports actual measured top instead of the predicted target', () => {
  const model = evidenceViewport({ layoutFrames: 1, scrollMode: 'ignored' })
  const frames = frameUi(model)
  const events = []
  const sinkLog = []
  const controller = new motion.GalleryLayoutMotionController()
  controller.change(
    frames.ui,
    model.view,
    [beforeItem()],
    0,
    model.apply,
    makeSink(sinkLog),
    1,
    makeRequest(model, events),
  )
  frames.drain()
  assert.equal(model.state.layout, 'new')
  assert.equal(model.state.scrollCalls.length, 2, 'one retry then bounded stop')
  assert.equal(events.length, 1)
  assert.ok(Math.abs(events[0].targetTop - model.rect().y) <= 0.001,
    `actual measured top ${model.rect().y}, reported ${events[0].targetTop}`)
  assert.ok(events[0].targetTop < 350, 'must not store the predicted 500.8 top when scroll was ignored')
  assert.equal(sinkLog.filter(entry => entry[0] === 'begin').length, 1)
})

test('newer layout change cancels stale pinch frame callbacks', () => {
  const model = evidenceViewport({ layoutFrames: 5 })
  const frames = frameUi(model)
  const events = []
  const controller = new motion.GalleryLayoutMotionController()
  controller.change(
    frames.ui,
    model.view,
    [beforeItem()],
    0,
    model.apply,
    makeSink([]),
    1,
    makeRequest(model, events),
  )
  let menuApplied = 0
  controller.change(frames.ui, model.view, [beforeItem()], 0, () => {
    menuApplied++
  }, makeSink([]), 1)
  assert.equal(menuApplied, 1)
  frames.drain()
  assert.equal(model.state.scrollCalls.length, 0)
  assert.equal(events.length, 0)
})
