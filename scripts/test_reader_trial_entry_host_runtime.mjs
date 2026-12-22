import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { test } from 'node:test'
import vm from 'node:vm'
const drainClose = () => new Promise(resolve => setImmediate(resolve))
// 9838b0c1 moved show readiness out of Index. Run the pinned controller's
// real setter, live area, rejection and cancellation cases instead of mocking
// the removed prepareReaderTrialChrome() and inventing a second layout gate.
import '../third_party/reader-kit/tests/reader-system-bar-controller.test.cjs'

test('close retires the window synchronously before Surface Param propagation', async () => {
  const v = setup()
  v.launch()
  const lease = v.host.readerTrialWindow
  assert.equal(v.host.readerTrialCloseRequested, false)
  const close = v.host.closeReaderTrial()
  assert.equal(v.host.readerTrialCloseRequested, true)
  assert.equal(v.host.readerTrialWindow, null)
  assert.equal(lease.closes, 1)
  v.host.syncReaderTrialWindow()
  assert.equal(lease.opens, 1)
  lease.restore(); await close
  v.launch()
  assert.equal(v.host.readerTrialCloseRequested, false)
})

test('ready close waits for actual host layout promise and duplicate close shares it', async () => {
  const v = setup({ readiness: 'ready', deferRestore: true })
  v.launch()
  const request = v.host.readerTrialRequest, clears = v.host.readerTrialStack.clears
  const lease = v.host.readerTrialWindow
  const close = v.host.closeReaderTrial()
  assert.equal(v.host.closeReaderTrial(), close)
  await drainClose()
  assert.notEqual(lease.colorsStarted, true)
  assert.equal(v.layouts.length, 1)
  assert.equal(v.layouts[0].current(), true)
  assert.equal(v.host.readerTrialRequest, request)
  assert.equal(v.host.readerTrialStack.clears, clears)
  assert.equal(v.host.closeReaderTrial(), close)
  v.layouts[0].resolve(true); await drainClose()
  assert.equal(lease.callbackResult, true)
  assert.equal(lease.colorsStarted, true); assert.notEqual(lease.colorsCompleted, true)
  assert.equal(v.host.readerTrialRequest, request)
  assert.equal(v.host.readerTrialStack.clears, clears)
  v.windows[0].restore(); await close
  assert.equal(lease.colorsCompleted, true)
  assert.equal(v.host.readerTrialRequest, null)
  assert.equal(v.host.readerTrialStack.clears, clears + 1)
  assert.ok(v.logs.includes('[ReaderTrialHost] close_layout_ready=true'))
})

test('destroy or replace while layout is pending rejects late clear', async () => {
  for (const action of ['destroy', 'replace', 'epoch']) {
    const v = setup({ readiness: 'ready', deferRestore: true })
    v.launch()
    const lease = v.host.readerTrialWindow
    const close = v.host.closeReaderTrial()
    await drainClose()
    const clears = v.host.readerTrialStack.clears
    if (action === 'destroy') v.host.aboutToDisappear()
    else if (action === 'epoch') v.host.readerTrialEpoch++
    else v.host.readerTrialRequest = { work: 'replacement' }
    const retained = v.host.readerTrialRequest
    assert.equal(v.layouts[0].current(), false)
    v.layouts[0].resolve(false); await drainClose()
    assert.equal(lease.callbackResult, false)
    assert.equal(lease.colorsStarted, true); assert.notEqual(lease.colorsCompleted, true)
    assert.equal(v.host.readerTrialRequest, retained)
    v.windows[0].restore(); await close
    assert.equal(lease.colorsCompleted, true)
    assert.equal(v.host.readerTrialRequest, retained)
    assert.equal(v.host.readerTrialStack.clears, clears)
    assert.equal(v.logs.includes('[ReaderTrialHost] close_layout_ready=true'), false)
  }
})

test('failed and not-required restoration never report layout readiness', async () => {
  for (const readiness of ['failed', 'not-required', 'already-visible']) {
    const v = setup({ readiness, deferRestore: true })
    v.launch()
    const close = v.host.closeReaderTrial()
    v.windows[0].restore(); await close
    assert.equal(v.layouts.length, 0)
    assert.equal(v.logs.some(message => message.includes('close_layout_ready=')), false)
    assert.equal(v.host.readerTrialRequest, null)
  }
})

const require = createRequire(import.meta.url)
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js')
// Use the same admission predicate as Index and the window lease. Capturing
// the source colors before onShown does not grant reader presentation.
const windowSource = readFileSync(new URL('../third_party/reader-kit/reader-ui/src/main/ets/ReaderTrialWindow.ets', import.meta.url), 'utf8')
const windowExports = {}
vm.runInNewContext(ts.transpile(windowSource, {
  target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS,
}), { exports: windowExports, require: () => ({}) })
const { readerEntryWindowReady } = windowExports
// The source snapshot now belongs to the root transition (f593e88e).
const rootExports = {}
const rootSource = readFileSync(new URL('../shared/src/main/ets/state/ReaderThumbnailTransitionState.ets', import.meta.url), 'utf8')
vm.runInNewContext(ts.transpile(rootSource.replace(/@ObservedV2|@Trace/g, ''), {
  target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS,
}), { exports: rootExports, Color: { Transparent: 0 }, require: () => ({ EhGalleryImage: class {} }) })
const source = readFileSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8')
function section(start, end) {
  const first = source.indexOf(start)
  const last = source.indexOf(end, first + start.length)
  assert.ok(first >= 0 && last > first)
  return source.slice(first, last)
}
function method(name) {
  const start = source.indexOf(`  ${name}(): void {`)
  let depth = 0
  const body = source.indexOf('{', start)
  for (let i = body; i < source.length; i++) {
    if (source[i] === '{') depth++
    if (source[i] === '}' && --depth === 0) return source.slice(start, i + 1)
  }
  throw new Error(name)
}
const realHost = section('struct Index {', '\n  @Builder')
  .replace('struct Index {', 'export class Index {') +
  section("  @Monitor('readerLabLaunch.version')", '\n  @Local navStackHolder:') +
  method('aboutToDisappear') + '\n}'
const compiled = ts.transpileModule(realHost.replace(/@Local\s+/g, '').replace(/@Computed\s+/g, '')
  .replace(/@Monitor\([\s\S]*?\)\s*/g, ''), {
    reportDiagnostics: true,
    compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS },
  })
assert.equal(compiled.diagnostics.filter(d => d.category === ts.DiagnosticCategory.Error).length, 0)

function setup({ readiness = 'not-required' } = {}) {
  const layouts = [], logs = [], sharedReturnArms = [], sharedCloses = []
  const visibility = { foreground: true }
  const site = { isEx: false }
  let restricted = false
  let next = null
  const windows = []
  const installs = []
  const releases = []
  const holds = []
  const productionInstalls = []
  const productionClears = []
  const transition = Object.assign(new rootExports.ReaderThumbnailTransitionState(), {
    sourceScope: 'detail-scope', overlayOpacity: 1,
    updateCurrent(galleryId, sourceIndex, image) { this.current = { galleryId, sourceIndex, image } },
    closingProxyVisible() { return false },
  })
  class NavPathStack {
    clears = 0
    routes = []
    clear() { this.clears++ }
    pushPathByName(name, params) { this.routes.push({ name, params }) }
  }
  class ReaderTrialWindow {
    getCloseSystemAvoidAreaResult() { return readiness }
    constructor(observer, restore, entry, settled) {
      windows.push(this); this.opens = 0; this.closes = 0
      this.canPresent = () => !this.closes && readerEntryWindowReady(entry(), settled())
    }
    open() {
      if (!this.opens && this.canPresent()) this.opens++
    }
    close(beforeRestoreColors = null) {
      this.closes++
      if (!this.closing) {
        const colors = new Promise(resolve => { this.restore = resolve })
        // Schedule the host callback after area readiness, before deferred colors.
        this.closing = Promise.resolve().then(async () => {
          if ((readiness === 'ready' || readiness === 'already-visible') && beforeRestoreColors !== null) {
            this.callbackResult = await beforeRestoreColors()
          }
          this.colorsStarted = true
          await colors
          this.colorsCompleted = true
        })
      }
      return this.closing
    }
  }
  const relay = {
    clear() {}, releasePending(token) { releases.push(token) },
    install(site, work, callback) { installs.push({ site, work, callback }); return installs.length },
    // The real relay gained a production handoff pair and a pending hold for the
    // shared-entry rehearsal. The host stubs must mirror them or aboutToDisappear
    // throws before the assertion under test is reached.
    holdPending(site, galleryId, cancel) {
      holds.push({ site, galleryId, cancel }); return holds.length
    },
    installProduction(handler) {
      productionInstalls.push(handler); return productionInstalls.length
    },
    clearProduction(token) { productionClears.push(token) },
  }
  const exports = {}
  vm.runInNewContext(compiled.outputText, {
    exports, NavPathStack, ReaderTrialWindow, readerEntryWindowReady,
    console: { info: message => logs.push(message) },
    ReaderTrialLayoutCommit: { wait(context, measure, current) {
      return new Promise(resolve => layouts.push({ measure, current, resolve }))
    } },
    ReaderTrialEntryRelay: relay,
    ReaderTrialEntryProbe: { close() {}, phase() {}, hostRemoved() {}, windowEvent() {} },
    ReaderThumbnailTransitionCoordinator: class {
      static sourceId(scope, index) { return `${scope}-page-${index}` }
      static armSharedReturn(_uiContext, source) { sharedReturnArms.push(source); return true }
      static close(_uiContext, galleryId, sourceIndex, image, ready, captureComponentId,
        ratio, height, callback) {
        sharedCloses.push({ galleryId, sourceIndex, image, ready, captureComponentId, ratio, height, callback })
        return true
      }
    },
    connectReaderLabLaunch: () => ({ consume() { const value = next; next = null; return value } }),
    connectReaderLabVisibility: () => visibility,
    connectSiteMode: () => site,
    GalleryDetailParams: class { constructor(work, unit) { this.work = work; this.unit = unit } },
    setDownloadQueuePageActive() {},
  })
  const host = new exports.Index()
  host.layoutSafeArea = { topAvoidHeight: 0, bottomAvoidHeight: 0 }
  host.safeMode = { restricted: () => restricted }
  host.readerOverlay = { visible: false }
  host.securitySettings = { locked: false }
  host.navStackHolder = { navigationRevision: 0, setRootTab(tab) { this.rootTab = tab } }
  host.readerThumbnailTransition = transition
  host.stack = new NavPathStack()
  host.ctx = () => ({ applicationInfo: { debug: true } })
  host.getUIContext = () => ({ getHostContext: host.ctx })
  host.clearHomeTabAnimationGuardTimer = () => {}
  function launch(overrides = {}) {
    const request = { readingChrome: true, thumbnailEntry: false, work: 'work', unit: 'unit', ...overrides }
    next = request
    host.handleReaderLabLaunch()
    // The real NavDestination reports onShown after the launch request has mounted. Mirror that
    // lifecycle edge so window-open and close/restore assertions exercise a visible trial.
    if (request.readingChrome && !request.thumbnailEntry && host.readerTrialRequest === request) {
      host.readerTrialDestinationShown = true
      host.syncReaderTrialWindow()
    }
    return request
  }
  return { host, visibility, site, windows, installs, releases, launch, layouts, logs,
    transition, sharedReturnArms, sharedCloses,
    restrict: () => { restricted = true } }
}

test('shared close restores chrome, targets the observed page and waits for the root flight handoff', async () => {
  const v = setup({ readiness: 'not-required' })
  const request = v.launch({ work: '42' })
  const image = { page: 3 }
  const context = {
    unit: { scope: 'eh', work: '42' }, part: { sourceIndex: 2 },
    captureComponentId: 'rkit-part-2-whole', contentAspectRatio: 0.7,
  }
  v.host.readerTrialSite = 'eh'
  const close = v.host.closeReaderTrial(context, image)
  v.windows[0].restore(); await drainClose()
  assert.deepEqual(v.transition.current, { galleryId: '42', sourceIndex: 2, image })
  assert.equal(v.sharedCloses.length, 1)
  assert.equal(v.host.readerTrialRequest, request)
  v.sharedCloses[0].callback(false)
  await close
  assert.equal(v.host.readerTrialRequest, null)
})

test('visible close retains the exact reader until restore, duplicates reuse and cannot reopen', async () => {
  const v = setup(); const request = v.launch()
  let cancelled = 0; let released = 0
  const entry = { phase: 'moving', cancel() { cancelled++ } }
  const preview = { async release() { released++ } }
  v.host.readerEntryTransition = entry; v.transition.sourceSnapshot = preview
  const entryEpoch = v.host.readerEntryEpoch
  const claim = { epoch: entryEpoch, source: { snapshotComponentId: 'source' } }
  v.host.readerEntryClaim = claim; v.host.readerTrialEntryGuardToken = 17
  const clears = v.host.readerTrialStack.clears
  const close = v.host.closeReaderTrial()
  assert.equal(v.host.closeReaderTrial(), close)
  assert.equal(v.host.readerTrialRequest, request)
  assert.equal(v.host.readerEntryTransition, entry)
  assert.equal(v.transition.sourceSnapshot, preview)
  assert.equal(v.host.readerTrialStack.clears, clears)
  assert.equal(cancelled, 0); assert.equal(released, 0)
  assert.equal(v.host.readerTrialWindow, null)
  assert.equal(v.host.readerEntryEpoch, entryEpoch + 1)
  assert.equal(v.host.readerEntryClaim, null)
  assert.equal(v.host.readerTrialEntryGuardToken, 0)
  assert.ok(v.releases.includes(17))
  assert.equal(v.host.authorizeReaderEntryDeparture(claim, entryEpoch), false)
  v.host.syncReaderTrialWindow()
  assert.equal(v.windows[0].opens, 1); assert.equal(v.windows[0].closes, 1)
  v.windows[0].restore(); await close
  assert.equal(v.host.readerTrialRequest, null)
  assert.equal(cancelled, 1); assert.equal(released, 1)
  assert.equal(v.host.readerTrialClosing, null)
})

test('hidden layout clears request synchronously before cancel and never opens colors', () => {
  const v = setup(); v.visibility.foreground = false
  v.launch()
  let cancelled = 0
  v.host.readerEntryTransition = { phase: 'layout', cancel() {
    assert.equal(v.host.readerTrialRequest, null); cancelled++
  } }
  assert.equal(v.host.closeReaderTrial(), null)
  assert.equal(cancelled, 1); assert.equal(v.windows[0].opens, 0)
  assert.equal(v.host.readerEntryTransition, null)
  v.windows[0].restore()
})

test('new Wants wait for restore and only the newest request is presented', async () => {
  const v = setup(); const original = v.launch()
  v.launch({ work: 'superseded' })
  const close = v.host.readerTrialClosing
  const latest = v.launch({ work: 'latest' })
  assert.equal(v.host.readerTrialRequest, original); assert.equal(v.windows.length, 1)
  v.windows[0].restore(); await close
  assert.equal(v.host.readerTrialRequest, latest); assert.equal(v.windows.length, 2)
  v.host.readerTrialDestinationShown = true; v.host.syncReaderTrialWindow()
  assert.equal(v.windows[1].opens, 1)
})

test('queued launches reject changed foreground, site, safe mode, lock or production overlay', async () => {
  for (const invalid of ['background', 'site', 'safe', 'locked', 'overlay']) {
    const v = setup(); v.launch(); v.launch({ work: 'next' })
    const close = v.host.readerTrialClosing
    if (invalid === 'background') v.visibility.foreground = false
    if (invalid === 'site') v.site.isEx = true
    if (invalid === 'safe') v.restrict()
    if (invalid === 'locked') v.host.securitySettings.locked = true
    if (invalid === 'overlay') v.host.readerOverlay.visible = true
    v.windows[0].restore(); await close
    assert.equal(v.host.readerTrialRequest, null, invalid)
    assert.equal(v.windows.length, 1, invalid)
  }
})

test('initial foreground=false Want is retained and opens only after foreground arrives', () => {
  const v = setup(); v.visibility.foreground = false
  const request = v.launch()
  assert.equal(v.host.readerTrialRequest, request)
  assert.equal(v.windows[0].opens, 0)
  v.visibility.foreground = true; v.host.syncReaderTrialWindow()
  assert.equal(v.windows[0].opens, 1)
  const thumb = setup(); thumb.visibility.foreground = false
  thumb.launch({ thumbnailEntry: true })
  assert.equal(thumb.installs.length, 1)
  assert.equal(thumb.host.stack.routes[0].name, 'GalleryDetail')
})

test('destruction invalidates late clear and queued launch without mutating the retired tree', async () => {
  const v = setup(); const original = v.launch(); v.launch({ work: 'next' })
  const close = v.host.readerTrialClosing
  const clears = v.host.readerTrialStack.clears
  v.host.aboutToDisappear()
  assert.equal(v.host.readerTrialHostAlive, false)
  v.windows[0].restore(); await close
  assert.equal(v.host.readerTrialRequest, original)
  assert.equal(v.host.readerTrialStack.clears, clears)
  assert.equal(v.windows.length, 1)
})

test('settled old request cannot clear replacement identity', async () => {
  const v = setup(); v.launch(); const close = v.host.closeReaderTrial()
  const replacement = { work: 'replacement' }
  v.host.readerTrialRequest = replacement; v.host.readerTrialEpoch++
  v.windows[0].restore(); await close
  assert.equal(v.host.readerTrialRequest, replacement)
})

test('thumbnail relay is armed only after restore and its captured launch/site fences stay live', async () => {
  const v = setup(); v.launch(); v.launch({ thumbnailEntry: true })
  const close = v.host.readerTrialClosing
  assert.equal(v.installs.length, 0)
  v.windows[0].restore(); await close
  assert.equal(v.installs.length, 1)
  const callback = v.installs[0].callback
  v.site.isEx = true
  assert.equal(callback({}), false)
  v.site.isEx = false; v.visibility.foreground = false
  assert.equal(callback({}), false)
  v.visibility.foreground = true; v.host.readerTrialLaunchEpoch++
  assert.equal(callback({}), false)
})

test('E still closes a visible trial on background through the existing environment method', async () => {
  const v = setup(); const request = v.launch()
  v.visibility.foreground = false; v.host.onReaderEntryEnvironment()
  const close = v.host.readerTrialClosing
  assert.ok(close); assert.equal(v.host.readerTrialRequest, request)
  v.windows[0].restore(); await close
  assert.equal(v.host.readerTrialRequest, null)
})
