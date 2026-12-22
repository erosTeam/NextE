import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import vm from 'node:vm'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'

// Executable behavior tests for the Koma-style replaceList/menu anchor path in the real
// GalleryLayoutMotion / GalleryLayoutHostAdapter sources of this repository.
// Only the ArkUI platform boundary is stubbed; no source-string assertions.
const require = createRequire(import.meta.url)
const studio = process.env.DEVECO_STUDIO_APP ?? '/Applications/DevEco-Studio.app'
const ts = require(process.env.TYPESCRIPT_PATH ?? path.join(studio, 'Contents/tools/hvigor/hvigor/node_modules/typescript'))
const root = path.resolve(process.env.NEXTE_ROOT ?? path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..'))
assert.ok(fs.existsSync(path.join(root, 'shared/src/main/ets/state/GalleryLayoutMotion.ets')), 'NEXTE_ROOT must point at the repository root')

const DENSITY = 3.25
const arkuiStub = {
  curves: { springMotion: (response, damping) => ({ response, damping }) },
  FrameCallback: class FrameCallback {
    onFrame() {}
    onIdle() {}
  },
  AppStorageV2: { connect: () => undefined },
}
const motionSettings = {
  appMotion: () => ({ response: 0.3, damping: 1, duration: ms => ms, delay: ms => ms }),
  MotionPolicy: { duration: () => 900, delayFor: () => 0 },
  connectMotionSettings: () => ({ layoutMotion: 'staggered' }),
}

function transpile(relative, requireImpl, globals = {}) {
  const filename = path.resolve(root, relative)
  const source = fs.readFileSync(filename, 'utf8')
  const ctx = { exports: {}, require: requireImpl, ...globals }
  vm.runInNewContext(
    ts.transpileModule(source, {
      compilerOptions: {
        module: ts.ModuleKind.CommonJS,
        target: ts.ScriptTarget.ES2020,
        experimentalDecorators: true,
      },
    }).outputText,
    ctx,
    { filename },
  )
  return ctx.exports
}

function loadListModes() {
  return transpile('shared/src/main/ets/state/ListModeState.ets', name => {
    if (name === '@kit.ArkUI') return arkuiStub
    throw new Error(`Unexpected module ${name}`)
  }, { ObservedV2: value => value, Trace: () => {} })
}

function loadModules() {
  const motion = transpile('shared/src/main/ets/state/GalleryLayoutMotion.ets', name => {
    if (name === '@kit.ArkUI') return arkuiStub
    if (name === './MotionSettings') return motionSettings
    if (name === './PinchColumnAnchor') return {}
    throw new Error(`Unexpected module ${name}`)
  }, { ScrollAlign: { CENTER: 'CENTER', START: 'START', END: 'END' } })
  const listModes = loadListModes()
  const coordinator = {
    GalleryDetailTransitionCoordinator: {
      sourceId: (scope, mode, galleryId) => `${scope}-${mode}-${galleryId}`,
      sourceCoverId: (scope, mode, galleryId) => `${scope}-${mode}-${galleryId}-cover`,
    },
  }
  const adapter = transpile('shared/src/main/ets/state/GalleryLayoutHostAdapter.ets', name => {
    if (name === '@kit.ArkUI') return arkuiStub
    if (name === './GalleryLayoutMotion') return motion
    if (name === './GalleryListReorderState') return { GalleryListReorderState: class GalleryListReorderState {} }
    if (name === './MotionSettings') return motionSettings
    if (name === './ListModeState') return listModes
    if (name === '../navigation/GalleryDetailTransitionCoordinator') return coordinator
    throw new Error(`Unexpected module ${name}`)
  }, { ScrollAlign: { CENTER: 'CENTER', START: 'START', END: 'END' } })
  return { motion, adapter, ListMode: listModes.ListMode }
}

const { motion, adapter, ListMode } = loadModules()

function makeState() {
  const calls = []
  let plan = undefined
  return {
    calls,
    getPlan: () => plan,
    beginMotionPlan: p => {
      plan = p
      calls.push(['begin', p])
    },
    applyMotionItem: (id, pose) => calls.push(['item', id, pose]),
    applyMotionPart: (id, part, pose) => calls.push(['part', id, part, pose]),
    finishMotionPlan: () => calls.push(['finish']),
    hold: count => calls.push(['hold', count]),
    releaseHold: () => calls.push(['releaseHold']),
    setCoverHeight: (id, height) => calls.push(['coverHeight', id, height]),
  }
}

function makeSink() {
  const calls = []
  let plan = undefined
  return {
    calls,
    getPlan: () => plan,
    begin: p => {
      plan = p
      calls.push(['begin', p])
    },
    applyItem: (index, id, pose) => calls.push(['item', index, id, pose]),
    applyPart: (id, part, pose) => calls.push(['part', id, part, pose]),
    finish: () => calls.push(['finish']),
    hold: count => calls.push(['hold', count]),
    releaseHold: () => calls.push(['releaseHold']),
    syncCoverHeights: items => calls.push(['syncCoverHeights', items]),
  }
}

// fake ArkUI boundary: getPositionToWindow() is vp (SDK contract), getMeasuredSize() is px.
function makeUi(getNodes) {
  const frames = []
  let nodes = getNodes()
  const refresh = () => {
    nodes = getNodes()
  }
  return {
    ui: {
      px2vp: px => px / DENSITY,
      getFrameNodeById: id => {
        refresh()
        const box = nodes.get(id)
        if (box === undefined) return undefined
        return {
          getMeasuredSize: () => ({ width: box.width * DENSITY, height: box.height * DENSITY }),
          getPositionToWindow: () => ({ x: box.x, y: box.y }),
        }
      },
      animateTo: (_options, callback) => callback(),
      postFrameCallback: callback => frames.push(callback),
    },
    frames,
    flushFrame: () => {
      assert.ok(frames.length > 0, 'expected a pending postFrameCallback')
      const next = frames.shift()
      next.onFrame(0)
    },
    pendingFrames: () => frames.length,
  }
}

function makeViewport(frame) {
  return {
    containerKey: 'test-container',
    itemCount: 0,
    windowHeight: frame.height,
    motion: 'staggered',
    itemRect: () => undefined,
    workIdAt: () => undefined,
    partNodeId: () => undefined,
    offset: () => 0,
    scrollBy: () => {},
    visiblePivot: () => 0,
    viewportFrame: () => frame,
  }
}

function coverBoxes(items) {
  const map = new Map()
  for (const it of items) {
    if (it.parts && it.parts.cover) map.set(it.id + '|cover', it.parts.cover)
  }
  return map
}

function item(index, id, rect, cover) {
  const parts = new Map()
  if (cover) parts.set('cover', cover)
  return { index, id, rect, parts }
}

// ---------------------------------------------------------------------------
// 1. Real adapter end-to-end: viewportFrame from root node + centerWork + fraction preservation
//    across waterfall(cover != item) -> grid, window origin non-zero (48vp).
// ---------------------------------------------------------------------------
test('replaceList keeps center-hit work and cover fraction across waterfall -> grid (window origin 48vp)', () => {
  const frame = { x: 0, y: 48, width: 392, height: 820 }
  const maxOffset = 2000
  let mode = ListMode.WATERFALL
  let offset = 200
  const scrollerCalls = []
  const models = {
    [ListMode.WATERFALL]: [
      // g0 is first in index order and intersects the top of the viewport while offset=200:
      // old topmost visible-segment-midpoint code would pick this work.
      { gid: 'g0', item: { x: 21, y: 100, w: 180, h: 300 }, cover: { x: 21, y: 100, w: 180, h: 250 } },
      // g1 is the work under the viewport center (196, 458): cover y=500-200+48=348..648, x=150..330.
      { gid: 'g1', item: { x: 150, y: 500, w: 180, h: 420 }, cover: { x: 150, y: 500, w: 180, h: 300 } },
      { gid: 'g2', item: { x: 21, y: 900, w: 180, h: 420 }, cover: { x: 21, y: 900, w: 180, h: 300 } },
    ],
    [ListMode.GRID]: [
      { gid: 'g0', item: { x: 21, y: 100, w: 180, h: 180 }, cover: { x: 21, y: 100, w: 180, h: 180 } },
      { gid: 'g1', item: { x: 21, y: 400, w: 180, h: 180 }, cover: { x: 21, y: 400, w: 180, h: 180 } },
      { gid: 'g2', item: { x: 21, y: 700, w: 180, h: 180 }, cover: { x: 21, y: 700, w: 180, h: 180 } },
    ],
  }
  const rootId = 'menu-root'
  const scope = 'scope'
  const workId = gid => `${scope}:${gid}`
  const nodeIdFor = (gid, part) => adapter.galleryLayoutPartNodeId(scope, mode, workId(gid), part)

  const buildNodes = () => {
    const nodes = new Map([[rootId, frame]])
    for (const it of models[mode]) {
      const coverId = nodeIdFor(it.gid, 'cover')
      const imageId = nodeIdFor(it.gid, 'image')
      const titleId = nodeIdFor(it.gid, 'title')
      const coverWindow = { x: frame.x + it.cover.x, y: frame.y + it.cover.y - offset, width: it.cover.w, height: it.cover.h }
      if (coverId) nodes.set(coverId, coverWindow)
      if (imageId) nodes.set(imageId, coverWindow)
      if (titleId) nodes.set(titleId, { x: coverWindow.x, y: coverWindow.y + coverWindow.height, width: coverWindow.width, height: 24 })
    }
    return nodes
  }
  const fake = makeUi(buildNodes)
  const scroller = {
    getItemRect(raw) {
      const it = models[mode][raw - 1]
      if (!it) return undefined
      return { x: it.item.x, y: it.item.y - offset, width: it.item.w, height: it.item.h }
    },
    currentOffset: () => ({ yOffset: offset }),
    scrollBy: (x, dy) => {
      scrollerCalls.push(['scrollBy', x, dy])
      offset = Math.min(maxOffset, Math.max(0, offset + dy))
    },
    scrollToIndex: (raw, smooth, align) => {
      scrollerCalls.push(['scrollToIndex', raw, smooth, align])
      const it = models[mode][raw - 1]
      if (!it) return
      const centerLocal = it.item.y + it.item.h / 2
      offset = Math.min(maxOffset, Math.max(0, centerLocal - frame.height / 2))
    },
    scrollTo: () => {},
  }
  const items = () => models[mode]
  const indexOfId = id => items().findIndex(it => workId(it.gid) === id)
  const state = makeState()
  const host = new adapter.GalleryLayoutHostAdapter(
    state,
    () => fake.ui,
    () => scope,
    () => mode,
    () => items().length,
    () => frame.height,
    () => scroller,
    index => (items()[index] ? workId(items()[index].gid) : ''),
    id => indexOfId(id),
    () => 0,
    () => items().length - 1,
    () => rootId,
  )
  const owner = 'menu:scope'
  host.activate(owner)
  try {
    motion.runGalleryLayoutChange(() => {
      mode = ListMode.GRID
    }, owner)
    assert.equal(mode, ListMode.GRID, 'layout apply ran')
    const centerCall = scrollerCalls.find(c => c[0] === 'scrollToIndex')
    assert.ok(centerCall, 'Koma centerWork must be called after container swap')
    assert.deepEqual(centerCall, ['scrollToIndex', 2, false, 'CENTER'], 'anchor g1 is index 1 -> raw index 2')
    const scrollCalls = scrollerCalls.filter(c => c[0] === 'scrollBy')
    assert.equal(scrollCalls.length, 1, 'one synchronous correction scroll')
    assert.ok(Math.abs(scrollCalls[0][2] - (-24)) < 0.05, `expected dy=-24, got ${scrollCalls[0][2]}`)
    // g1 cover after correction: window y = 48 + 400 - (80 - 24) = 392, h=180.
    // original fraction was (458 - 348) / 300 = 0.366666...
    const finalOffset = offset
    assert.ok(Math.abs(finalOffset - 56) < 0.05, `final offset expected 56, got ${finalOffset}`)
    const finalCoverTop = frame.y + models[ListMode.GRID][1].cover.y - finalOffset
    const finalPoint = finalCoverTop + (458 - (frame.y + 500 - 200)) / 300 * 180
    assert.ok(Math.abs(finalPoint - (frame.y + frame.height / 2)) < 0.1,
      `anchor cover fraction must stay at viewport center; got ${finalPoint} vs ${frame.y + frame.height / 2}`)
    assert.ok(state.calls.some(c => c[0] === 'begin'), 'motion plan began after correction')
    assert.ok(state.getPlan().steps.has(workId('g1')), 'plan includes anchored work')
  } finally {
    host.deactivate()
  }
})

// ---------------------------------------------------------------------------
// 2. Top guard: list at the very top keeps the existing no-anchor behavior.
// ---------------------------------------------------------------------------
test('top guard skips replaceList anchor correction when scroll offset is 0', () => {
  const frame = { x: 0, y: 0, width: 392, height: 820 }
  const calls = { scrollBy: 0, centerWork: 0, begin: 0 }
  const ui = makeUi(() => new Map()).ui
  const view = {
    ...makeViewport(frame),
    itemCount: 2,
    motion: 'off',
    offset: () => 0,
    scrollBy: () => {
      calls.scrollBy++
    },
    centerWork: () => {
      calls.centerWork++
    },
  }
  const before = [item(0, 'a', { x: 0, y: 100, width: 180, height: 300 }, { x: 0, y: 100, width: 180, height: 300 })]
  const sink = makeSink()
  const controller = new motion.GalleryLayoutMotionController()
  controller.change(ui, view, before, 0, () => {}, sink)
  assert.equal(calls.scrollBy, 0)
  assert.equal(calls.centerWork, 0)
})

test('top guard skips anchor at offset 0 even with motion enabled', () => {
  const frame = { x: 0, y: 0, width: 392, height: 820 }
  const calls = { scrollBy: [], centerWork: [], apply: 0 }
  const ui = makeUi(() => new Map()).ui
  const view = {
    ...makeViewport(frame),
    itemCount: 1,
    offset: () => 0,
    scrollBy: dy => calls.scrollBy.push(dy),
    centerWork: index => calls.centerWork.push(index),
  }
  const before = [item(0, 'a', { x: 0, y: 100, width: 180, height: 300 }, { x: 0, y: 100, width: 180, height: 300 })]
  const sink = makeSink()
  const controller = new motion.GalleryLayoutMotionController()
  controller.change(ui, view, before, 0, () => {
    calls.apply++
  }, sink)
  assert.equal(calls.apply, 1)
  assert.deepEqual(calls.centerWork, [])
  assert.deepEqual(calls.scrollBy, [])
})

// ---------------------------------------------------------------------------
// 3. Gaps: horizontal gap tie-break + vertical gap snaps to nearest cover edge and clamps fraction.
// ---------------------------------------------------------------------------
test('viewport center in a gap picks nearest cover edge and clamps fraction', () => {
  const frame = { x: 0, y: 0, width: 400, height: 800 }
  const calls = { center: [], scroll: [] }
  const ui = makeUi(() => new Map()).ui
  const view = {
    ...makeViewport(frame),
    itemCount: 2,
    offset: () => 300,
    centerWork: index => calls.center.push(index),
    scrollBy: dy => calls.scroll.push(dy),
  }
  // A: cover y 100..300; B: cover y 500..700; center y=400 sits in the vertical gap, tie -> A (index 0),
  // fraction clamps to A's bottom edge (1).
  const before = [
    item(0, 'a', { x: 20, y: 100, width: 180, height: 200 }, { x: 20, y: 100, width: 180, height: 200 }),
    item(1, 'b', { x: 220, y: 500, width: 180, height: 200 }, { x: 220, y: 500, width: 180, height: 200 }),
  ]
  const controller = new motion.GalleryLayoutMotionController()
  // After apply, centerWork/scrollBy keep the same geometry; anchor is measured via a node id.
  let coverNode = { x: 20, y: 100, width: 180, height: 200 }
  const nodeUi = makeUi(() => new Map([['a:cover', coverNode]])).ui
  const anchorView = {
    ...view,
    partNodeId: (workId, part) => (workId === 'a' && part === 'cover' ? 'a:cover' : undefined),
  }
  controller.change(nodeUi, anchorView, before, 1, () => {}, makeSink())
  assert.deepEqual(calls.center, [0], 'tie picks lower index work a')
  // Anchor fraction is 1 (bottom edge y=300); centerY=400 => dy=-100; offsetNow=300 => roomUp=300.
  assert.equal(calls.scroll.length, 1)
  assert.ok(Math.abs(calls.scroll[0] - (-100)) < 0.05, `expected -100, got ${calls.scroll[0]}`)
})

// ---------------------------------------------------------------------------
// 4. Target virtualization: frame-conditioned retry until the anchor cover is measurable.
// ---------------------------------------------------------------------------
test('virtualized target waits for cover measurements on frames, then corrects once', () => {
  const frame = { x: 0, y: 0, width: 400, height: 800 }
  let offset = 100
  let visible = false
  const calls = { center: [], scroll: [] }
  let uiRef
  uiRef = makeUi(() => {
    if (!visible) return new Map()
    return new Map([['g1:cover', { x: 50, y: 450 - offset, width: 180, height: 300 }]])
  })
  const view = {
    containerKey: 'v-list2',
    itemCount: 2,
    windowHeight: frame.height,
    motion: 'staggered',
    itemRect: index => (index === 1 ? { x: 50, y: 450 - offset, width: 180, height: 420 } : undefined),
    workIdAt: index => ['g0', 'g1'][index],
    partNodeId: (workId, part) => (workId === 'g1' && part === 'cover' ? 'g1:cover' : undefined),
    offset: () => offset,
    scrollBy: dy => {
      calls.scroll.push(dy)
      offset = Math.max(0, offset + dy)
    },
    centerWork: index => {
      calls.center.push(index)
    },
    visiblePivot: () => 1,
    viewportFrame: () => frame,
  }
  // Before anchor cover window y=250..550, centerY=400 => fraction=0.5.
  const before = [item(1, 'g1', { x: 50, y: 350, width: 180, height: 420 }, { x: 50, y: 250, width: 180, height: 300 })]
  const sink = makeSink()
  const controller = new motion.GalleryLayoutMotionController()
  controller.change(uiRef.ui, view, before, 1, () => {}, sink)
  assert.equal(calls.scroll.length, 0)
  assert.equal(sink.calls.filter(c => c[0] === 'begin').length, 0)
  assert.equal(uiRef.pendingFrames(), 1)
  visible = true
  // frame flush: cover at offset=100 => y=350..650, fraction 0.5 => point=500, center=400 => dy=+100
  uiRef.flushFrame()
  assert.deepEqual(calls.scroll, [100])
  assert.equal(sink.calls.filter(c => c[0] === 'begin').length, 1)
})

// ---------------------------------------------------------------------------
// 5. List-style lazy revealMeasure supplies target box synchronously without frame waits.
// ---------------------------------------------------------------------------
test('List revealMeasure supplies virtualized target cover box', () => {
  const frame = { x: 0, y: 20, width: 400, height: 800 }
  let offset = 120
  const calls = { reveal: [], scroll: [] }
  const fake = makeUi(() => new Map())
  const ui = fake.ui
  const view = {
    ...makeViewport(frame),
    itemCount: 3,
    offset: () => offset,
    visiblePivot: () => 1,
    partNodeId: () => undefined, // virtualized: target cell not mounted
    scrollBy: dy => {
      calls.scroll.push(dy)
      offset = Math.max(0, offset + dy)
    },
    centerWork: () => {},
    revealMeasure: missing => {
      calls.reveal.push(missing)
      // cover expressed at current offset: local y=200 => window y = 20 + 200 - 120 = 100..300
      return [{
        index: 1,
        id: 'g1',
        rect: { x: 20, y: 80, width: 180, height: 200 },
        parts: new Map([['cover', { x: 20, y: 100, width: 180, height: 200 }]]),
      }]
    },
  }
  // before anchor cover window y=100..300 (same as reveal measurement), centerY=420 => fraction=1
  const before = [item(1, 'g1', { x: 20, y: 100, width: 180, height: 200 }, { x: 20, y: 100, width: 180, height: 200 })]
  const sink = makeSink()
  const controller = new motion.GalleryLayoutMotionController()
  controller.change(ui, view, before, 1, () => {}, sink)
  assert.ok(calls.reveal.length >= 1 && calls.reveal.every(m => m.length === 1 && m[0] === 'g1'))
  // fraction 1 => bottom edge 300; center 420 => dy=-120; offsetNow 120 => room 120 => scroll -120
  assert.equal(calls.scroll.length, 1)
  assert.ok(Math.abs(calls.scroll[0] - (-120)) < 0.05)
  assert.equal(fake.pendingFrames(), 0, 'synchronous revealMeasure needs no frame wait')
})

// ---------------------------------------------------------------------------
// 6. Top boundary clamp: never request more upward movement than the current offset.
// ---------------------------------------------------------------------------
test('top boundary clamp limits negative scroll correction to available offset', () => {
  const frame = { x: 0, y: 0, width: 400, height: 800 }
  let offset = 40
  const scrolls = []
  let uiRef
  uiRef = makeUi(() => new Map([['a:cover', { x: 20, y: 100 - (offset - 40), width: 180, height: 200 }]])).ui
  const view = {
    ...makeViewport(frame),
    itemCount: 1,
    offset: () => offset,
    scrollBy: dy => {
      scrolls.push(dy)
      offset = Math.max(0, offset + dy)
    },
    partNodeId: (workId, part) => (workId === 'a' && part === 'cover' ? 'a:cover' : undefined),
  }
  // before cover y=300..500, fraction=(400-300)/200=0.5; after target cover window y=100..300,
  // point=200, center=400 => raw dy=-200; offsetNow=40 => clamp to -40.
  const before = [item(0, 'a', { x: 20, y: 300, width: 180, height: 200 }, { x: 20, y: 300, width: 180, height: 200 })]
  const controller = new motion.GalleryLayoutMotionController()
  controller.change(uiRef, view, before, 0, () => {}, makeSink())
  assert.deepEqual(scrolls, [-40])
  assert.equal(offset, 0)
})

test('bottom boundary native clamp is respected with a single correction scroll (single anchor)', () => {
  const frame = { x: 0, y: 0, width: 400, height: 800 }
  let offset = 300
  const maxOffset = 360
  const scrolls = []
  let uiRef
  uiRef = makeUi(() => new Map([['a:cover', { x: 20, y: 800 - offset, width: 180, height: 200 }]])).ui
  const view = {
    ...makeViewport(frame),
    itemCount: 1,
    offset: () => offset,
    scrollBy: dy => {
      scrolls.push(dy)
      offset = Math.min(maxOffset, Math.max(0, offset + dy))
    },
    partNodeId: (workId, part) => (workId === 'a' && part === 'cover' ? 'a:cover' : undefined),
  }
  const before = [item(0, 'a', { x: 20, y: 50, width: 180, height: 200 }, { x: 20, y: 50, width: 180, height: 200 })]
  const controller = new motion.GalleryLayoutMotionController()
  controller.change(uiRef, view, before, 0, () => {}, makeSink())
  // anchor fraction = 1 (center 400 is below cover bottom 250 -> clamp 1)
  // at offset 300 after cover window y=500..700, point=700 -> dy=+300; native scroller clamps
  // offset at maxOffset=360 (only 60vp room); one scrollBy request, no retry/oscillation loop.
  assert.equal(scrolls.length, 1)
  assert.ok(Math.abs(scrolls[0] - 300) < 0.05)
  assert.equal(offset, maxOffset)
})

// ---------------------------------------------------------------------------
// 7. Gap below cover: fraction clamps to nearest edge of the selected work.
// ---------------------------------------------------------------------------
test('gap snapping uses nearest edge fraction and preserves it at viewport center', () => {
  const frame = { x: 0, y: 0, width: 400, height: 800 }
  let offset = 250
  let targetTop = 350
  const calls = { center: [], scroll: [] }
  const uiRef = makeUi(() => new Map([['b:cover', { x: 210, y: targetTop - offset, width: 180, height: 200 }]]))
  const view = {
    ...makeViewport(frame),
    itemCount: 2,
    offset: () => offset,
    centerWork: index => calls.center.push(index),
    scrollBy: dy => {
      calls.scroll.push(dy)
      offset = Math.max(0, offset + dy)
    },
    partNodeId: (workId, part) => (workId === 'b' && part === 'cover' ? 'b:cover' : undefined),
  }
  // A (20..180, 100..300) vs B (220..360, 500..700), center (200,400) in horizontal+vertical gap;
  // distances: A dx=20,dy=100 -> 10400; B dx=20,dy=100 -> 10400 tie -> lower index A. To select B with
  // a clamped edge, move A far away.
  const before = [
    item(0, 'a', { x: 20, y: -500, width: 180, height: 200 }, { x: 20, y: -500, width: 180, height: 200 }),
    item(1, 'b', { x: 220, y: 500, width: 160, height: 200 }, { x: 220, y: 500, width: 160, height: 200 }),
  ]
  const controller = new motion.GalleryLayoutMotionController()
  controller.change(uiRef.ui, view, before, 1, () => {}, makeSink())
  assert.deepEqual(calls.center, [1], 'nearest work b selected')
  // Original fraction for b: centerY 400 < cover.y 500 => clamp 0 (top edge).
  // After layout: cover window y = 350 - 250 = 100, h=200; fraction 0 => point 100; center 400 => dy=-300.
  // Only 250vp of upward scroll room exists (offsetNow=250), so the top boundary clamps dy to -250.
  assert.equal(calls.scroll.length, 1)
  assert.ok(Math.abs(calls.scroll[0] - (-250)) < 0.05, `expected -250, got ${calls.scroll[0]}`)
})

// ---------------------------------------------------------------------------
// 8. r17 record replay: 392.62x876.3vp viewport, offset 677.4vp, center point (196.31,438.15)vp.
//    4417485 cover = 1378..2521px / 3.25 = 424.0..775.69vp; old topmost intersecting item 4419204
//    is partially clipped above the viewport and must not be the anchor once the center work is hit.
// ---------------------------------------------------------------------------
test('r17 recorded viewport/offset replay anchors center-hit 4417485 by its cover fraction', () => {
  const frame = { x: 0, y: 0, width: 392.62, height: 876.3 }
  const centerY = frame.y + frame.height / 2
  let offset = 677.4
  let targetBaseTop = 500
  const calls = { center: [], scroll: [] }
  const uiRef = makeUi(() => new Map([
    ['4417485:cover', { x: 199.69, y: targetBaseTop - offset, width: 186.77, height: 200 }],
  ]))
  const view = {
    ...makeViewport(frame),
    itemCount: 3,
    offset: () => offset,
    centerWork: index => {
      calls.center.push(index)
      offset = 200 // centered offset in the new grid container (simulated)
    },
    scrollBy: dy => {
      calls.scroll.push(dy)
      offset = Math.max(0, offset + dy)
    },
    partNodeId: (workId, part) => (workId === '4417485' && part === 'cover' ? '4417485:cover' : undefined),
  }
  const before = [
    item(0, '4419204', { x: 199.7, y: -100, width: 186.8, height: 320 },
      { x: 199.7, y: -100, width: 186.8, height: 260 }),
    item(1, '4417485', { x: 199.69, y: 424, width: 186.77, height: 430 },
      { x: 199.69, y: 1378 / 3.25, width: 607 / 3.25, height: 1143 / 3.25 }),
    item(2, '4417886', { x: 21, y: 800, width: 186.8, height: 420 },
      { x: 21, y: 800, width: 186.8, height: 320 }),
  ]
  const controller = new motion.GalleryLayoutMotionController()
  controller.change(uiRef.ui, view, before, 1, () => {}, makeSink())
  assert.deepEqual(calls.center, [1], 'center-hit 4417485 selected instead of topmost clipped 4419204')
  const frac = (centerY - 1378 / 3.25) / (1143 / 3.25)
  // After centerWork offset=200: cover y=300..500, h=200; target point = 300 + frac*200; centerY=438.15.
  const expectedDy = (targetBaseTop - 200) + frac * 200 - centerY
  assert.equal(calls.scroll.length, 1)
  assert.ok(Math.abs(calls.scroll[0] - expectedDy) < 0.05, `expected ${expectedDy}, got ${calls.scroll[0]}`)
  const finalCoverTop = targetBaseTop - offset
  assert.ok(Math.abs(finalCoverTop + frac * 200 - centerY) < 0.1, 'cover fraction lands at viewport center')
})
