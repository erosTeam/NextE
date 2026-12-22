import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import vm from 'node:vm'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'

// Exercises the real shared gallery-layout host adapter / registry / visibility helpers extracted
// for Home, Toplist, Favorites and Search. Only the ArkUI platform boundary is stubbed; the logic
// under test is transpiled directly from the production .ets modules (no source-string assertions).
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

function transpile(relative, requireImpl, globals = {}) {
  const filename = path.resolve(root, relative)
  const source = fs.readFileSync(filename, 'utf8')
  const ctx = { exports: {}, require: requireImpl, ...globals }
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

function loadListModes() {
  return transpile('shared/src/main/ets/state/ListModeState.ets', name => {
    if (name === '@kit.ArkUI') return arkuiStub
    throw new Error(`Unexpected module ${name}`)
  }, {
    ObservedV2: value => value,
    Trace: () => {},
  })
}

function loadLayoutHostModules() {
  const motionSettings = {
    appMotion: () => ({ response: 0.3, damping: 1, duration: ms => ms, delay: ms => ms }),
    MotionPolicy: { duration: () => 900, delayFor: () => 0 },
    connectMotionSettings: () => ({ layoutMotion: 'staggered' }),
  }
  const motion = transpile('shared/src/main/ets/state/GalleryLayoutMotion.ets', name => {
    if (name === '@kit.ArkUI') return arkuiStub
    if (name === './MotionSettings') return motionSettings
    if (name === './PinchColumnAnchor') return {}
    throw new Error(`Unexpected module ${name}`)
  })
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
  })
  return { motion, adapter, ListMode: listModes.ListMode }
}

function loadNavStackHolder() {
  const captured = {}
  const navigation = {
    installGalleryDetailDuplicateInterception: (stack, onSettled) => {
      captured.stack = stack
      captured.onSecondaryStackSettled = onSettled
    },
  }
  const navModule = transpile('shared/src/main/ets/state/NavStackHolder.ets', name => {
    if (name === '@kit.ArkUI') return arkuiStub
    if (name === '../navigation/GalleryDetailNavigation') return navigation
    if (name === '../model/RouteParams') return { GalleryDetailParams: class GalleryDetailParams {} }
    throw new Error(`Unexpected module ${name}`)
  }, {
    ObservedV2: value => value,
    Trace: () => {},
    NavPathStack: class NavPathStack {
      setInterception(interception) {
        this.interception = interception
      }
    },
  })
  return { navModule, captured }
}

const { motion, adapter: adapterModule, ListMode } = loadLayoutHostModules()

function fakeHost(ownerKey, scrollerKey = `${ownerKey}-scroller`) {
  const calls = { capture: 0, change: 0, pivot: 0, ui: 0, viewport: 0 }
  let lastChange
  const view = { containerKey: 'fake', itemCount: 2, windowHeight: 600, motion: 'staggered' }
  const sink = { finish() {} }
  const controller = {
    capture(_ui, _view, _pivot) {
      calls.capture++
      return [{ index: 0, id: 'fake:g1', rect: { x: 0, y: 0, width: 10, height: 10 }, parts: new Map() }]
    },
    change(_ui, _view, _before, _pivot, apply, sinkArg, titleScale, pinch) {
      calls.change++
      lastChange = { sinkArg, titleScale, pinch }
      apply()
    },
  }
  return {
    host: {
      ownerKey,
      scrollerKey,
      ui: () => {
        calls.ui++
        return {}
      },
      viewport: () => {
        calls.viewport++
        return view
      },
      controller: () => controller,
      sink: () => sink,
      pivot: () => {
        calls.pivot++
        return 0
      },
    },
    calls,
    sink,
    view,
    lastChange: () => lastChange,
  }
}

test('root-tab visibility predicate hides covered or off-tab surfaces and keeps split panes', () => {
  assert.equal(motion.galleryLayoutRootTabVisible(0, 0, false, false), true)
  assert.equal(motion.galleryLayoutRootTabVisible(1, 0, false, false), false)
  assert.equal(motion.galleryLayoutRootTabVisible(0, 0, false, true), false)
  assert.equal(motion.galleryLayoutRootTabVisible(0, 0, true, true), true)
  assert.equal(motion.galleryLayoutRootTabVisible(4, 0, true, false), false)
  assert.equal(motion.galleryLayoutRootTabVisible(1, 1, false, false), true)
})

test('NavStackHolder publishes root tab and destination visibility for foreground host binding', () => {
  const { navModule, captured } = loadNavStackHolder()
  const holder = new navModule.NavStackHolder()
  assert.equal(holder.rootTab, 0)
  assert.equal(holder.destinationShowing, false)
  holder.setRootTab(1)
  assert.equal(holder.rootTab, 1)
  holder.setRootTab(1)
  assert.equal(holder.rootTab, 1)
  holder.setSplitMode(true)
  assert.equal(holder.isSplitMode, true)

  const fakeStack = { getAllPathName: () => ['Search'], getParamByIndex: () => null }
  captured.onSecondaryStackSettled(fakeStack)
  assert.equal(holder.destinationShowing, true)
  captured.onSecondaryStackSettled(null)
  assert.equal(holder.destinationShowing, false)
  captured.onSecondaryStackSettled(fakeStack)
  holder.clearSecondaryEntry()
  assert.equal(holder.destinationShowing, false)
  assert.equal(holder.secondaryEntryGalleryGid, '')
})

test('shared part-node mapping covers grid/waterfall/list and malformed work ids', () => {
  const scope = 'gallery-list-search-7'
  const rowWorkId = `${scope}:row:g42`
  assert.equal(adapterModule.galleryLayoutPartNodeId(scope, ListMode.GRID, rowWorkId, 'cover'),
    `${scope}-grid-g42`)
  assert.equal(adapterModule.galleryLayoutPartNodeId(scope, ListMode.GRID, rowWorkId, 'image'),
    `${scope}-grid-g42-cover`)
  assert.equal(adapterModule.galleryLayoutPartNodeId(scope, ListMode.WATERFALL, rowWorkId, 'cover'),
    `${rowWorkId}:cover`)
  assert.equal(adapterModule.galleryLayoutPartNodeId(scope, ListMode.LIST, rowWorkId, 'cover'),
    `${rowWorkId}:cover`)
  assert.equal(adapterModule.galleryLayoutPartNodeId(scope, ListMode.WATERFALL, rowWorkId, 'image'),
    `${scope}-waterfall-g42-cover`)
  assert.equal(adapterModule.galleryLayoutPartNodeId(scope, ListMode.WATERFALL, rowWorkId, 'title'),
    `${rowWorkId}:title`)
  assert.equal(adapterModule.galleryLayoutPartNodeId(scope, ListMode.GRID, 'bad:', 'cover'), undefined)
  assert.equal(adapterModule.galleryLayoutPartNodeId(scope, ListMode.GRID, rowWorkId, 'unknown'), undefined)
})

test('ownerless layout change targets one foreground host, never an ambiguous split pair or stale owner', () => {
  const a = fakeHost('test-owner-a')
  const b = fakeHost('test-owner-b')
  let applied = 0
  try {
    motion.runGalleryLayoutChange(() => {
      applied++
    })
    assert.equal(applied, 1)
    assert.equal(a.calls.capture, 0)

    motion.bindGalleryLayoutHost(a.host)
    motion.runGalleryLayoutChange(() => {
      applied++
    })
    assert.equal(applied, 2)
    assert.equal(a.calls.capture, 1)
    assert.equal(a.calls.change, 1)
    assert.equal(a.calls.pivot, 1)
    assert.equal(a.lastChange().sinkArg, a.sink)
    assert.equal(a.lastChange().titleScale, 1)
    assert.equal(a.lastChange().pinch, undefined)

    // A stale/missing explicit owner key must not fall back to any host.
    const beforeStale = { ...a.calls }
    motion.runGalleryLayoutChange(() => {
      applied++
    }, 'test-owner-missing')
    assert.equal(applied, 3)
    assert.deepEqual(a.calls, beforeStale)

    // Split mode can have two visible gallery hosts; an ownerless global change must not guess.
    motion.bindGalleryLayoutHost(b.host)
    const beforeSplit = { a: { ...a.calls }, b: { ...b.calls } }
    motion.runGalleryLayoutChange(() => {
      applied++
    })
    assert.equal(applied, 4)
    assert.deepEqual(a.calls, beforeSplit.a)
    assert.deepEqual(b.calls, beforeSplit.b)

    // Explicit owner targeting still drives the exact visible host in split mode.
    motion.runGalleryLayoutChange(() => {
      applied++
    }, 'test-owner-b')
    assert.equal(applied, 5)
    assert.equal(b.calls.capture, 1)
    assert.equal(b.calls.change, 1)
    assert.equal(a.calls.capture, 1)

    // After one host unbinds the remaining single foreground host is ownerless-resolvable again.
    motion.unbindGalleryLayoutHost('test-owner-b')
    motion.runGalleryLayoutChange(() => {
      applied++
    })
    assert.equal(applied, 6)
    assert.equal(a.calls.capture, 2)
  } finally {
    motion.unbindGalleryLayoutHost('test-owner-a')
    motion.unbindGalleryLayoutHost('test-owner-b')
  }
})

test('pinch column change requires a bound explicit owner and passes the request to the controller', () => {
  const a = fakeHost('test-pinch-a')
  const request = {
    anchorActive: () => true,
    anchorIndex: 2,
    anchorId: 'test-pinch-a:g3',
    centerId: () => {},
  }
  let applied = 0
  try {
    assert.equal(motion.runGalleryPinchColumnChange(() => {
      applied++
    }, request), false)
    assert.equal(applied, 0)
    assert.equal(motion.runGalleryPinchColumnChange(() => {
      applied++
    }, request, 'test-pinch-missing'), false)
    assert.equal(applied, 0)

    motion.bindGalleryLayoutHost(a.host)
    assert.equal(motion.runGalleryPinchColumnChange(() => {
      applied++
    }, request, 'test-pinch-a'), true)
    assert.equal(applied, 1)
    assert.equal(a.calls.capture, 1)
    assert.equal(a.calls.change, 1)
    assert.equal(a.lastChange().pinch, request)
    assert.equal(motion.galleryLayoutOwnsMotion('test-pinch-a', 'test-pinch-a-scroller'), true)
    assert.equal(motion.galleryLayoutOwnsMotion('test-pinch-a', 'other-scroller'), false)
  } finally {
    motion.unbindGalleryLayoutHost('test-pinch-a')
  }
})

test('shared adapter binds only while activated, builds a dynamic viewport and delegates sink poses', () => {
  const scope = 'gallery-list-favorites-3'
  const ids = ['g1', 'g2', 'g3']
  const workId = index => `${scope}:row:${ids[index]}`
  const stateCalls = []
  const state = {
    beginMotionPlan: plan => stateCalls.push(['begin', plan]),
    applyMotionItem: (id, pose) => stateCalls.push(['item', id, pose]),
    applyMotionPart: (id, part, pose) => stateCalls.push(['part', id, part, pose]),
    finishMotionPlan: () => stateCalls.push(['finish']),
    hold: count => stateCalls.push(['hold', count]),
    releaseHold: () => stateCalls.push(['releaseHold']),
    setCoverHeight: (id, height) => stateCalls.push(['coverHeight', id, height]),
  }
  const scrollerCalls = []
  const fakeScroller = {
    getItemRect(raw) {
      scrollerCalls.push(['rect', raw])
      return raw === 1 ? { x: 2, y: 3, width: 120, height: 180 } : null
    },
    currentOffset: () => ({ yOffset: 44 }),
    scrollBy: (x, y) => scrollerCalls.push(['scrollBy', x, y]),
    scrollTo: () => {},
    scrollToIndex: () => {},
  }
  let mode = ListMode.GRID
  const adapter = new adapterModule.GalleryLayoutHostAdapter(
    state,
    () => ({ animateTo: () => {} }),
    () => scope,
    () => mode,
    () => 3,
    () => 720,
    () => fakeScroller,
    index => workId(index),
    id => {
      for (let i = 0; i < ids.length; i++) {
        if (workId(i) === id) return i
      }
      return -1
    },
    () => 0,
    () => 2,
  )
  const owner = 'favcat:test-adapter'
  try {
    assert.equal(adapter.isBound(), false)
    assert.equal(motion.activeGalleryLayoutHost(owner), undefined)
    adapter.activate(owner)
    assert.equal(adapter.isBound(), true)
    assert.equal(adapter.ownerKey, owner)
    assert.equal(adapter.scrollerKey, scope)
    assert.equal(motion.activeGalleryLayoutHost(owner), adapter)
    adapter.activate(owner)
    assert.equal(motion.activeGalleryLayoutHost(owner), adapter)

    const view = adapter.viewport()
    assert.equal(view.containerKey, `${scope}:grid`)
    assert.equal(view.itemCount, 3)
    assert.equal(view.windowHeight, 720)
    assert.equal(view.motion, 'staggered')
    assert.equal(view.offset(), 44)
    assert.equal(view.visiblePivot(), 1)
    assert.equal(view.settleNextFrame(), false)
    assert.equal(view.workIdAt(0), workId(0))
    const itemRect = view.itemRect(0)
    assert.equal(itemRect.x, 2)
    assert.equal(itemRect.y, 3)
    assert.equal(itemRect.width, 120)
    assert.equal(itemRect.height, 180)
    assert.equal(view.itemRect(1), undefined)
    assert.deepEqual(scrollerCalls.slice(0, 2), [['rect', 1], ['rect', 2]])
    assert.equal(view.partNodeId(workId(0), 'cover'), `${scope}-grid-g1`)
    mode = ListMode.LIST
    // The swap measures the new branch through the same view: part ids and settle policy stay dynamic.
    assert.equal(view.partNodeId(workId(0), 'cover'), `${workId(0)}:cover`)
    assert.equal(view.settleNextFrame(), true)
    assert.equal(adapter.pivot(), 1)
    view.scrollBy(-12)
    assert.deepEqual(scrollerCalls.at(-1), ['scrollBy', 0, -12])
    assert.equal(adapterModule.revealGalleryLayoutItems(
      {}, 'grid', fakeScroller, () => 0, () => 0, () => undefined, ['x'],
    ).length, 0)

    const sink = adapter.sink()
    sink.begin({ steps: [] })
    sink.applyItem(0, 'id', { x: 1, y: 2, sx: 1, sy: 1, alpha: 1, radiusScale: 1 })
    sink.applyPart('id', 'cover', { x: 0, y: 0, sx: 1, sy: 1, alpha: 1, radiusScale: 1 })
    sink.hold(4)
    sink.releaseHold()
    sink.finish()
    sink.syncCoverHeights([
      { index: 0, id: 'id', rect: { x: 0, y: 0, width: 1, height: 1 }, parts: new Map([['cover', { height: 120 }]]) },
      { index: 1, id: 'id2', rect: { x: 0, y: 0, width: 1, height: 1 }, parts: new Map() },
    ])
    assert.deepEqual(stateCalls.map(entry => entry[0]), [
      'begin', 'item', 'part', 'hold', 'releaseHold', 'finish', 'coverHeight',
    ])
    assert.deepEqual(stateCalls.at(-1), ['coverHeight', 'id', 120])

    // Hidden surface: deactivation removes the host so neither menu nor pinch can target it.
    adapter.deactivate()
    assert.equal(adapter.isBound(), false)
    assert.equal(motion.activeGalleryLayoutHost(owner), undefined)
    assert.equal(adapter.ownerKey, '')
    assert.equal(adapter.scrollerKey, '')
  } finally {
    adapter.deactivate()
  }
})

test('real adapter host drives ownerless layout change and explicit pinch through the shared controller', () => {
  const scope = 'gallery-list-real-1'
  let animateCalls = 0
  const fakeUi = {
    animateTo: (_options, action) => {
      animateCalls++
      action()
    },
  }
  const fakeScroller = {
    currentOffset: () => ({ yOffset: 0 }),
    getItemRect: () => null,
    scrollBy: () => {},
    scrollTo: () => {},
    scrollToIndex: () => {},
  }
  const adapter = new adapterModule.GalleryLayoutHostAdapter(
    {},
    () => fakeUi,
    () => scope,
    () => ListMode.GRID,
    () => 0,
    () => 600,
    () => fakeScroller,
    () => '',
    () => -1,
    () => 0,
    () => 0,
  )
  const owner = 'search:real-adapter'
  try {
    adapter.activate(owner)
    let applied = 0
    motion.runGalleryLayoutChange(() => {
      applied++
    })
    assert.equal(applied, 1)
    assert.equal(animateCalls, 0)

    const request = {
      anchorActive: () => false,
      anchorIndex: -1,
      anchorId: '',
      centerId: () => {},
    }
    assert.equal(motion.runGalleryPinchColumnChange(() => {
      applied++
    }, request, owner), true)
    assert.equal(applied, 2)
    assert.equal(animateCalls, 1)
  } finally {
    adapter.deactivate()
  }
})
