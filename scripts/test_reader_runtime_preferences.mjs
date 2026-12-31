import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import vm from 'node:vm'
import { loadShared } from './load_shared_ets.mjs'
import { createRequire } from 'node:module'
import { fileURLToPath } from 'node:url'

const require = createRequire(import.meta.url)
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const core = require(path.join(root, 'third_party/reader-kit/tests/load-core.cjs'))('ReaderDisplayMap')
function compile(source, deps) {
  const out = {}
  vm.runInNewContext(ts.transpileModule(source, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020, experimentalDecorators: true,
  } }).outputText, { exports: out, ObservedV2: value => value, Trace() {}, require: name => {
    assert.ok(name in deps, name)
    return deps[name]
  } })
  return out
}

const modes = compile(fs.readFileSync(path.join(root, 'shared/src/main/ets/state/ReadModeState.ets'), 'utf8'), {
  '@kit.ArkUI': {},
  '../utils/ReaderTapZoneResolver': { ReaderTapZoneInvert: { NONE: 'none' }, ReaderTapZoneLayout: { RIGHT_LEFT: 'rightLeft' } },
  '../model/ReaderPageCropBounds': { ReaderPageCropStrength: { STANDARD: 'standard' } },
})
const initial = compile(fs.readFileSync(path.join(root,
  'feature/reader/src/main/ets/lab/NextEReaderInitialPolicy.ets'), 'utf8'), {
  '@reader-kit/core': core, shared: modes,
})

let state, events
const settings = {
  setMode: async (_context, value) => { state.mode = value; events.push(`mode:${value}`) },
  setDoublePageEnabled: async (_context, value) => { state.doublePageEnabled = value; events.push(`double:${value}`) },
  setSpreadLayoutMode: async (_context, value) => { state.spreadLayoutMode = value; events.push(`spread:${value}`) },
  setCropBordersPaged: async (_context, value) => { state.cropBordersPaged = value; events.push(`crop-paged:${value}`) },
  setCropBordersContinuous: async (_context, value) => { state.cropBordersContinuous = value; events.push(`crop-continuous:${value}`) },
}
const progress = {
  setColumnMode: (_context, gid, value) => { assert.equal(gid, '123'); events.push(`column:${value}`) },
}
const source = fs.readFileSync(path.join(root,
  'feature/reader/src/main/ets/lab/NextEReaderRuntimePreferences.ets'), 'utf8')
const Runtime = compile(source, {
  '@kit.AbilityKit': {}, '@reader-kit/core': core,
  shared: { ...modes, connectReadMode: () => state, ReadModeSettings: settings,
    GalleryReadProgressSettings: progress },
  './NextEReaderInitialPolicy': initial,
}).NextEReaderRuntimePreferences

function reset(extra = {}) {
  state = { mode: 'rtl', doublePageEnabled: true, spreadLayoutMode: 'joined',
    cropBordersPaged: false, cropBordersContinuous: true, ...extra }
  events = []
}
function policy(extra = {}) { return Object.assign(new core.ReaderDisplayPolicy(), extra) }

reset()
await Runtime.applyLayout({}, policy({ layout: 'single', pagingAxis: 'vertical', direction: 'ltr' }))
assert.equal(state.mode, 'topToBottom')
assert.equal(state.doublePageEnabled, true)
assert.deepEqual(events, ['mode:topToBottom'])

reset()
await Runtime.applyLayout({}, policy({ layout: 'continuous', direction: 'ltr' }))
assert.equal(state.mode, 'vertical')
assert.equal(state.doublePageEnabled, true)
assert.deepEqual(events, ['mode:vertical'])

reset()
await Runtime.applyLayout({}, policy({ layout: 'single', pagingAxis: 'horizontal', direction: 'ltr' }))
assert.deepEqual([state.mode, state.doublePageEnabled], ['ltr', false])
assert.deepEqual(events, ['mode:ltr', 'double:false'])

reset({ mode: 'ltr', doublePageEnabled: false })
await Runtime.applyLayout({}, policy({ layout: 'spread', direction: 'rtl' }))
assert.deepEqual([state.mode, state.doublePageEnabled], ['rtl', true])
assert.deepEqual(events, ['mode:rtl', 'double:true'])

reset({ mode: 'ltr', doublePageEnabled: true })
await Runtime.applyDirection({}, policy({ layout: 'spread', direction: 'rtl' }))
assert.equal(state.mode, 'rtl')
assert.equal(state.doublePageEnabled, true)
assert.deepEqual(events, ['mode:rtl'])

reset({ mode: 'vertical' })
await Runtime.applyDirection({}, policy({ layout: 'continuous', direction: 'rtl' }))
assert.deepEqual(events, [])
assert.equal(state.mode, 'vertical')

reset({ mode: 'topToBottom' })
await Runtime.applyDirection({}, policy({ layout: 'single', pagingAxis: 'vertical', direction: 'rtl' }))
assert.deepEqual(events, [])
assert.equal(state.mode, 'topToBottom')

reset()
await Runtime.applySpreadLayout({}, policy({ spreadLayout: 'split' }))
assert.equal(state.spreadLayoutMode, 'split')
assert.deepEqual(events, ['spread:split'])

for (const doublePageEnabled of [true, false]) {
  reset({ mode: 'ltr', doublePageEnabled, spreadLayoutMode: 'split' })
  const retained = { ...state }
  for (const [choice, expectedMode] of [
    [{ layout: 'single', direction: 'rtl' }, 'rtl'],
    [{ layout: 'single', pagingAxis: 'vertical' }, 'topToBottom'],
    [{ layout: 'continuous' }, 'vertical'],
    [{ layout: 'continuous', continuousAxis: 'horizontal', direction: 'ltr' }, 'horizontalContinuousLtr'],
    [{ layout: 'continuous', continuousAxis: 'horizontal', direction: 'rtl' }, 'horizontalContinuousRtl'],
    [{ layout: 'single', direction: 'ltr' }, 'ltr'],
  ]) {
    events = []
    await Runtime.applyReadingMode({}, policy(choice))
    assert.deepEqual(state, { ...retained, mode: expectedMode })
    assert.deepEqual(events, [`mode:${expectedMode}`])
    events = []
    await Runtime.applyReadingMode({}, policy(choice))
    assert.deepEqual(events, [])
  }
}

for (const [mode, direction] of [
  [modes.ReadMode.HORIZONTAL_CONTINUOUS_LTR, 'ltr'],
  [modes.ReadMode.HORIZONTAL_CONTINUOUS_RTL, 'rtl'],
]) {
  const stored = new modes.ReadModeState()
  stored.mode = mode
  stored.doublePageEnabled = true
  const opened = initial.NextEReaderInitialPolicy.resolve(stored, modes.ReadColumnMode.EVEN_LEFT)
  assert.deepEqual([opened.layout, opened.continuousAxis, opened.direction], ['continuous', 'horizontal', direction])
  assert.equal(initial.NextEReaderInitialPolicy.modeForPolicy(opened), mode)
  assert.equal(stored.mode, mode)
  initial.NextEReaderInitialPolicy.applyMode(opened, modes.ReadMode.VERTICAL, true)
  assert.deepEqual([opened.layout, opened.continuousAxis, opened.direction], ['continuous', 'vertical', 'ltr'])
}

reset()
Runtime.applyFirstPageAlone({}, '123', policy({ firstPageAlone: true }))
assert.deepEqual(events, ['column:evenLeft'])

reset()
await Runtime.applyCrop({}, policy({ layout: 'single' }), true)
assert.equal(state.cropBordersPaged, true)
assert.deepEqual(events, ['crop-paged:true'])

reset()
await Runtime.applyCrop({}, policy({ layout: 'continuous' }), false)
assert.equal(state.cropBordersContinuous, false)
assert.deepEqual(events, ['crop-continuous:false'])

const page = fs.readFileSync(path.join(root,
  'feature/reader/src/main/ets/lab/NextEReaderLabPage.ets'), 'utf8')
assert.match(page, /request\.progressReadWrite && !this\.request\.pageIndexProvided/)
assert.match(page, /observation: new ReaderObservationSink\(null,[\s\S]*position: ReaderObservedPosition/)
assert.match(page, /request\.preferencesReadWrite/)
assert.match(page, /preferenceSink: new ReaderPreferenceSink\([\s\S]*policy: ReaderDisplayPolicy,[\s\S]*intent: ReaderRuntimePolicyIntent/)
assert.match(page, /enabled: boolean, policy: ReaderDisplayPolicy[\s\S]*this\.persistCrop\(enabled, policy\)/)
assert.match(page, /pageTurnAnimation: this\.labRequest\?\.pageTurnAnimationOverride \?\? this\.readMode\.pageTurnAnimation/)
assert.match(page, /hostSettings: this\.request\.preferencesReadWrite[\s\S]*new ReaderHostSettings/)
assert.match(page, /this\.openHostSettings\(\)/)
assert.match(page, /active: this\.routeActive && this\.labVisibility\.foreground && !this\.readerSettingsSheetShown/)
assert.match(page, /\.bindSheet\([\s\S]*\$\$this\.readerSettingsSheetShown[\s\S]*this\.settingsSheetContent/)

console.log('PASS NextE shared reader progress, preference, animation, and settings host bridges')

// Run the real host observation and lifecycle methods; no scroll or UI-shape assertion stands in for a trace.
const hostAst = ts.createSourceFile('host.ts', page.replace(/\bstruct /g, 'class '), ts.ScriptTarget.Latest, true)
const hostOwner = hostAst.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'NextEReaderLabPage')
const hostMethod = name => hostOwner.members.find(node => node.name?.text === name).getText(hostAst)
// Exercise the real preference store boundary and host mode selection, including a reopened gallery.
{
  const globalMode = new modes.ReadModeState()
  const gaps = state => [state.pageGapPaged, state.pageGapContinuous]
  assert.deepEqual(gaps(globalMode), ['none', 'none'])
  const values = new Map()
  const store = {
    getSync: (key, fallback) => values.get(key) ?? fallback,
    putSync: (key, value) => values.set(key, value),
    deleteSync: key => values.delete(key),
    getAllSync: () => Object.fromEntries(values),
    flushSync() {},
  }
  const dependencies = {
    ...modes, ...loadShared('constants/StorageKeys'), ...loadShared('utils/ReaderTapZoneResolver'),
    connectReadMode: () => globalMode, preferences: { getPreferences: async () => store },
    ReaderDisplayState: class { async load() {} async finishWrites() {} },
    ReaderPageCropDetector: { normalizeStrength: value => value },
    ReaderPageCropStrength: { STANDARD: 'standard' },
    ReaderSuperResolutionModelRegistry: { find: () => null },
    DiagnosticLogger: { warn: (...args) => assert.fail(args.join(' ')) },
  }
  let nextId = 0
  Object.assign(dependencies, loadShared('settings/ReaderLayoutPresets', {
    ...dependencies, util: { generateRandomUUID: () => 'layout-' + ++nextId },
  }))
  const { ReaderGallerySettings } = loadShared('settings/ReaderGallerySettings', dependencies)
  const { ReadModeSettings } = loadShared('settings/ReadModeSettings', dependencies)
  const { GapHost } = compile(`import { ReadMode, isHorizontalContinuousReadMode, continuousPageGapVp,
    pagedPageGapVp } from 'shared'
    export class GapHost { ${hostMethod('pageGapVp')} }`, { shared: modes })
  const host = new GapHost()
  host.readMode = globalMode
  values.set('reading.pageGapPaged', 'bogus')
  values.set('reading.pageGapContinuous', 18)
  await ReadModeSettings.restore({})
  assert.equal(globalMode.restoreResult, 'applied')
  assert.deepEqual(gaps(globalMode), ['none', 'none'])
  for (const [choice, paged, continuous] of [
    ['none', 0, 0], ['compact', 2, 4], ['normal', 8, 10], ['wide', 18, 18], ['bad', 0, 0],
  ]) {
    await ReadModeSettings.setPageGap({}, false, choice)
    await ReadModeSettings.setPageGap({}, true, choice)
    const stored = choice === 'bad' ? 'none' : choice
    assert.deepEqual([values.get('reading.pageGapPaged'), values.get('reading.pageGapContinuous')], [stored, stored])
    for (const mode of Object.values(modes.ReadMode)) {
      globalMode.mode = mode
      assert.equal(host.pageGapVp(), mode === 'vertical' ? continuous :
        ['ltr', 'rtl', 'topToBottom'].includes(mode) ? paged : 0, mode + ' ' + choice)
    }
  }
  await ReadModeSettings.setPageGap({}, false, 'compact')
  await ReadModeSettings.setPageGap({}, true, 'normal')
  const book = new ReaderGallerySettings('42')
  await ReadModeSettings.restore({}, book)
  assert.deepEqual(gaps(book.mode), ['compact', 'normal'])
  assert.equal(book.hasOverrides, false)
  await ReadModeSettings.setPageGap({}, false, 'wide', book)
  assert.deepEqual(gaps(book.mode), ['wide', 'normal'])
  await ReadModeSettings.setPageGap({}, true, 'none', book)
  const reopened = new ReaderGallerySettings('42')
  await ReadModeSettings.restore({}, reopened)
  assert.equal(reopened.hasOverrides, true)
  assert.deepEqual(gaps(reopened.mode), ['wide', 'none'])
  await ReadModeSettings.restore({})
  assert.deepEqual(gaps(globalMode), ['compact', 'normal'])
  await reopened.reset({})
  await ReadModeSettings.restore({}, reopened)
  assert.equal(reopened.hasOverrides, false)
  assert.deepEqual(gaps(reopened.mode), ['compact', 'normal'])

  const { ReaderLayoutPresets: presets, ReaderLayout } = dependencies
  const initial = new Map(values)
  const saved = new ReaderLayout(reopened.mode)
  // The v1 snapshots shipped before scale and start had exactly ten overrides.
  // Exercise that format separately so an old backup cannot reset either new preference.
  const { imageScaleType, zoomStart, ...legacy } = saved
  const [a] = await presets.create({}, '  单页  ', legacy)
  const [, b] = await presets.create({}, '双页', { ...legacy, doublePageEnabled: true, pageGapPaged: 'none' })
  await assert.rejects(presets.rename({}, a.id, ' '.repeat(4)))
  await assert.rejects(presets.rename({}, a.id, 'x'.repeat(33)))
  await presets.rename({}, a.id, 'x'.repeat(32))
  await presets.move({}, b.id, 0)
  assert.deepEqual((await presets.list({})).map(row => row.name), ['双页', 'x'.repeat(32)])
  const flush = store.flushSync
  const fail = () => { store.flushSync = flush; throw new Error('disk full') }
  store.flushSync = fail
  await assert.rejects(ReadModeSettings.applyPreset({}, reopened, b.id), /disk full/)
  assert.equal(reopened.hasOverrides, false)
  assert.deepEqual(new ReaderLayout(reopened.mode), saved)
  assert.deepEqual(new Map([...values].filter(([key]) => !key.startsWith('reader.layoutPresets.'))), initial)
  await ReadModeSettings.applyPreset({}, reopened, b.id)
  assert.deepEqual(gaps(reopened.mode), ['none', 'normal'])
  assert.equal(reopened.mode.doublePageEnabled, true)
  await ReadModeSettings.applyPreset({}, reopened, a.id)
  const scoped = [...values].filter(([key]) => key.startsWith(reopened.prefix))
  assert.equal(scoped.length, 10)
  assert.deepEqual(new ReaderLayout(reopened.mode), saved)
  assert.ok(reopened.hasOverrides)
  store.flushSync = fail
  await assert.rejects(presets.remove({}, a.id), /disk full/)
  assert.equal((await presets.list({})).length, 2)
  await presets.remove({}, a.id)
  await ReadModeSettings.setPageGap({}, false, 'wide')
  const same = new ReaderGallerySettings('42')
  const other = new ReaderGallerySettings('43')
  await ReadModeSettings.restore({}, same)
  await ReadModeSettings.restore({}, other)
  assert.deepEqual(new ReaderLayout(same.mode), saved)
  assert.equal(other.mode.pageGapPaged, 'wide')
  assert.equal(other.hasOverrides, false)
  store.flushSync = fail
  await assert.rejects(same.reset({}), /disk full/)
  assert.deepEqual([...values].filter(([key]) => key.startsWith(same.prefix)), scoped)
  await same.reset({})
  await ReadModeSettings.restore({}, same)
  assert.equal(same.hasOverrides, false)
  assert.deepEqual(gaps(same.mode), gaps(globalMode))
  assert.equal(same.mode.imageLongPressEnabled, true)
  await ReadModeSettings.setImageLongPressEnabled({}, false)
  await ReadModeSettings.restore({}, same)
  assert.equal(same.mode.imageLongPressEnabled, false)
  // Koma ReaderPreferenceColumns.PRESET_LAYOUT_KEYS adds both fields to new snapshots.
  // A preset explicitly pins even equal values. Later global changes must not leak through.
  const layout = new ReaderLayout(same.mode)
  layout.imageScaleType = 3
  layout.zoomStart = 2
  const named = (await presets.create({}, '放大', layout)).find(item => item.name === '放大')
  await ReadModeSettings.setImageScaleType({}, 3)
  await ReadModeSettings.setZoomStart({}, 2)
  await ReadModeSettings.applyPreset({}, same, named.id)
  const pinned = new Map([...values].filter(([key]) => key.startsWith(same.prefix)))
  assert.equal(pinned.size, 12)
  assert.equal(pinned.get(same.prefix + 'reading.imageScaleType'), 3)
  assert.equal(pinned.get(same.prefix + 'reading.zoomStart'), 2)
  await ReadModeSettings.setImageScaleType({}, 6)
  await ReadModeSettings.setZoomStart({}, 4)
  const pinnedBook = new ReaderGallerySettings('42')
  await ReadModeSettings.restore({}, pinnedBook)
  assert.deepEqual(new ReaderLayout(pinnedBook.mode), layout)
  await ReadModeSettings.setImageLongPressEnabled({}, true, pinnedBook)
  await ReadModeSettings.applyPreset({}, pinnedBook, b.id)
  assert.deepEqual([pinnedBook.mode.imageScaleType, pinnedBook.mode.zoomStart], [3, 2])
  await ReadModeSettings.setPreloadPages({}, 13, pinnedBook)
  await ReadModeSettings.setPreloadWifiOnly({}, true, pinnedBook)
  await ReadModeSettings.setDoubleTapIntervalMs({}, 150, pinnedBook)
  await ReadModeSettings.setControlBlur({}, false, pinnedBook)
  await ReadModeSettings.setDoubleTapZoomEnabled({}, false, pinnedBook)
  await ReadModeSettings.setVolumeKeyReverse({}, true, pinnedBook)
  await ReadModeSettings.setSmartKeyPageTurnEnabled({}, false, pinnedBook)
  await ReadModeSettings.setEyeGazePageTurnEnabled({}, true, pinnedBook)
  const inputOptions = mode => [mode.doubleTapZoomEnabled, mode.volumeKeyReverse,
    mode.smartKeyPageTurnEnabled, mode.eyeGazePageTurnEnabled]
  assert.deepEqual(inputOptions(pinnedBook.mode), [false, true, false, true])
  const cropData = JSON.stringify(Array.from({ length: 120 }, (_, i) => ({ id: i, left: 0.1 })))
  await pinnedBook.saveManualCrop({}, cropData)
  const changed = new ReaderGallerySettings('42')
  await ReadModeSettings.restore({}, changed)
  assert.deepEqual(inputOptions(changed.mode), [false, true, false, true])
  assert.equal(changed.mode.imageLongPressEnabled, true)
  assert.deepEqual([changed.mode.preloadPages, changed.mode.preloadWifiOnly, changed.mode.doubleTapIntervalMs,
    changed.mode.controlBlur, changed.manualCropData], [10, true, 150, false, cropData])
  store.flushSync = fail
  await assert.rejects(changed.saveManualCrop({}, ''), /disk full/)
  await ReadModeSettings.restore({}, changed)
  assert.equal(changed.manualCropData, cropData)
  await changed.reset({})
  assert.equal(changed.manualCropData, '')
  await ReadModeSettings.restore({}, changed)
  assert.equal(changed.manualCropData, '')
  assert.deepEqual(new ReaderLayout(changed.mode), new ReaderLayout(globalMode))
  assert.deepEqual(inputOptions(changed.mode), [true, false, true, false])
  assert.equal(changed.mode.imageLongPressEnabled, false)
  assert.deepEqual([changed.mode.preloadPages, changed.mode.preloadWifiOnly, changed.mode.doubleTapIntervalMs,
    changed.mode.controlBlur], [2, false, 300, true])
  console.log('PASS named presets: save, order, rename, explicit overrides, isolated reopen, reset and failure rollback')
}

const { ReaderUnitKey } = require(path.join(root, 'third_party/reader-kit/tests/load-core.cjs'))('ReaderSession')
const { ReaderInputPort } = require(path.join(root, 'third_party/reader-kit/tests/load-core.cjs'))('ReaderInputPort')
function observationHost(bindings = {}) {
  const writes = [], ready = [], geometry = [], flushed = []
  class Empty { close() {} }
  const exported = {}
  vm.runInNewContext(ts.transpileModule(`export class Host { ${[
    'resetObservedSessionTracking', 'observeReaderPosition', 'persistObserved', 'aboutToAppear', 'aboutToDisappear',
    'volumeAdmitted', 'smartKeyAdmitted', 'turnInputActive', 'readerInputActive', 'readerUnlocked', 'gazeAdmitted', 'gazeRequested',
    'currentCropPolicy', 'manualCropMode', 'initialCropBorders', 'cropStrength', 'writableBookmarks',
  ].map(hostMethod).join('\n')} }`, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020,
  } }).outputText, {
    exports: exported, ReaderUnitKey,
    NextEReaderCropPolicy: Empty, ReaderKeepScreenOn: Empty, NextEReaderLabAdapter: Empty, ReaderSystemImageSaveHost: Empty,
    ReaderMediaActions: Empty, NextEReaderImageBlockProvider: Empty, NextEReaderSuperResolutionProvider: Empty,
    NextEReaderTranslationProvider: Empty, NextEReaderSourcePreloadHost: Empty, NextEBookmarkSession: Empty,
    connectNextEReaderTranslationProbe: () => ({ bindAction() {} }),
    readerSuperResolutionSetInteractionPaused() {}, clearTimeout() {},
    connectReaderOverlayNavigation: () => ({ publishReading() {} }),
    ReaderThumbnailTransitionCoordinator: { notifyReaderImageReady: (_context, work, page) => ready.push([work, page]) },
    GalleryReadProgressSettings: {
      setIndex: (_context, work, index) => writes.push([work, index]),
      flush: () => flushed.push(true),
    },
    console, ...bindings,
  })
  const host = new exported.Host()
  Object.assign(host, {
    request: { work: '123', unit: '123', productionSources: true, readingChrome: true, progressReadWrite: true },
    labRequest: null, entrySite: 'eh', unitKey: new ReaderUnitKey('eh', '123', '123'),
    readerThumbnailTransition: { directSurfaceKind: '' },
    rootOwnedEntryTarget: false, entryTransition: null, rootEntryHandoff: { reset() {} },
    routeActive: true, labVisibility: { foreground: true }, closeRequested: false, hostClosing: false,
    readerDisplay: { async load() {} }, statusBarContrast: { cancel() {} },
    currentSourceIndex: -1, translationAutoEnabled: false, translationPreferenceRevision: 0,
    normalEntryGeometryLogged: false, persistedObservedUnit: null, persistedObservedSourceIndex: -1,
    gazePageTurn: { onStateChange() {}, dispose() {} }, smartKey: new Empty(), syncPreloadNetwork() {},
    managesTrialWindow: false, enhancementInteractionTimer: -1, volumeKeys: { close() {} },
    volumeInput: new ReaderInputPort(), input: new ReaderInputPort(),
    getUIContext: () => ({ getHostContext: () => ({ applicationInfo: { debug: false } }) }),
    logNormalEntryGeometry: stage => geometry.push(stage), initializeSession() {}, clearSystemEntryWindowPresentation() {},
    updateStatusBarContrast() {}, restoreReaderBrightness() {},
  })
  const position = (index, work = '123', y = 0) => ({ anchor: {
    unit: new ReaderUnitKey('eh', work, work), sourceIndexHint: index, y,
  } })
  return { host, writes, ready, geometry, flushed, position }
}
{
  // Use the host's live crop callbacks for all three assets. File headers
  // and model outputs are supplied locally without a camera or service.
  const load = require(path.join(root, 'third_party/reader-kit/tests/load-core.cjs'))
  const kit = { ...load('ReaderContent'), ...load('ReaderSession'), ...load('ReaderImageCrop'),
    ...load('ReaderImageInformation'), ...load('ReaderProcessingCoordinator') }
  const detections = []
  const deps = {
    '@reader-kit/core': kit, '@reader-kit/ui': { ReaderFileInformation: class {} },
    '@kit.CoreFileKit': {}, '@kit.ArkData': {}, '@kit.ShareKit': {}, '../viewmodel/ReaderViewModel': {},
    './NextEReaderFailure': {}, '@kit.ImageKit': { image: { createImageSource: () => ({
      async getImageInfo() { return { size: { width: 900, height: 1200 } } }, async release() {},
    }) } },
    './NextEReaderTranslationProbe': { connectNextEReaderTranslationProbe: () => ({
      deliver() {}, result: () => '/cache/translated.png', async pauseBeforeResult() {}, unavailable: () => false,
    }) },
    shared: {
      DiagnosticLogger: { info() {} },
      ReaderPageCropService: { async detectFile(file, strength) {
        detections.push([file, strength])
        return new kit.ReaderImageCropBounds(.05)
      } },
      ReaderSuperResolutionTaskPriority: { CURRENT: 0 },
      async readerSuperResolutionProcess() { return { applied: true, filePath: '/cache/enhanced.jpg' } },
      readerSuperResolutionReleaseOwner() {},
    },
  }
  const read = file => compile(fs.readFileSync(path.join(root, file + '.ets'), 'utf8'), deps)
  const lab = name => read('feature/reader/src/main/ets/lab/' + name)
  const manual = lab('../model/ReaderManualCrop')
  deps['../model/ReaderManualCrop'] = manual
  const crop = lab('NextEReaderCropSource')
  deps['./NextEReaderCropSource'] = crop
  const sr = lab('NextEReaderSuperResolutionProvider'), translation = lab('NextEReaderTranslationProvider')
  const { host } = observationHost({ ...modes, ...read('third_party/reader-kit/reader-ui/src/main/ets/ReaderCropPolicy'),
    ...crop, ...lab('NextEReaderLabAdapter'), ...sr, ...translation })
  host.aboutToAppear()
  host.request.preferencesReadWrite = true
  host.entryParams = { readerSettings: {} }
  host.manualCrop = new manual.NextEReaderManualCrop()
  host.manualCropRevision = 0
  host.readMode = { mode: modes.ReadMode.RTL, cropBordersPaged: true, cropBordersContinuous: true,
    cropStrengthPaged: 'conservative', cropStrengthContinuous: 'strong' }
  const page = new kit.ReaderPage(host.unitKey, 'page', 0)
  const token = new kit.ReaderCancellation()
  host.adapter.pages.set(page.key, { imageUrl: 'file:///cache/page.jpg', copy() { return this } })
  host.adapter.localUnits.set('123', { archiveSource: null, source: { variant: 'original' } })
  host.preloadProcessingSource = async () => new kit.ReaderAsset('file:///cache/page.jpg')
  host.enhancementTargetWidth = () => 900
  host.superResolutionConfiguration = () => new sr.NextEReaderSuperResolutionConfiguration(true, 'model', 'cpu', 1200)
  host.translationConfiguration = () => new translation.NextEReaderTranslationConfiguration(true, 'local', 'zh-CN', 'auto', 1)
  const assets = [await host.adapter.load(page, 'original', token, false)]
  for (const [variant, config] of [['enhanced', host.superResolutionConfiguration()], ['translated', host.translationConfiguration()]]) {
    const plan = await host.translationProviderRef.prepareVariant(page, variant, config.identity(), token)
    assets.push(await plan.load(token, false))
  }
  const before = host.currentCropPolicy()
  assert.ok(before.enabled && before.available)
  for (const asset of assets) await asset.crop.read()
  host.readMode.mode = modes.ReadMode.HORIZONTAL_CONTINUOUS_RTL
  assert.notEqual(host.currentCropPolicy().sourceRevision, before.sourceRevision)
  for (const asset of assets) await asset.crop.read()
  assert.deepEqual(detections, ['conservative', 'strong'].flatMap(strength =>
    ['/cache/page.jpg', '/cache/enhanced.jpg', '/cache/translated.png'].map(file => [file, strength])))
  host.readMode.mode = modes.ReadMode.RTL
  host.readMode.cropBordersPaged = false
  assert.equal(host.currentCropPolicy().enabled, false)
  for (const asset of assets) assert.equal((await asset.crop.read()).applied(), false)
  const edits = new manual.NextEReaderCropEdits()
  edits.pages.set(page.key, new manual.NextEReaderCropRule(new kit.ReaderImageCropBounds(.1), .75))
  host.manualCrop.apply('123', edits)
  host.manualCropRevision++
  assert.equal(host.currentCropPolicy().enabled, true)
  host.readMode.cropBordersPaged = true
  assert.notEqual(host.currentCropPolicy().sourceRevision, before.sourceRevision)
  for (const asset of assets) {
    assert.equal((await asset.crop.read()).left, .1)
    asset.release()
  }
  assert.equal(detections.length, 6)
  console.log('PASS currentCropPolicy and local, enhanced, translated assets share live strength and manual override')
}
{
  const { host } = observationHost()
  host.aboutToAppear()
  Object.assign(host, { session: {}, entryPhase: 'ready', manualCropTarget: null,
    bookmarkChanges: { restoring: false },
    securitySettings: { locked: false, authenticating: false }, safeMode: { restricted: () => false },
    readMode: { volumeKeyTurnReady: true, volumeKeyTurn: true, smartKeyPageTurnEnabled: true,
      restoreResult: 'applied', eyeGazePageTurnEnabled: true } })
  const moves = []
  host.input.connect(intent => moves.push(intent) > 0)
  assert.equal(host.volumeInput.move('next'), true)
  assert.equal(host.smartKeyAdmitted(), true)
  assert.equal(host.gazeAdmitted(), true)
  assert.equal(host.writableBookmarks(), true)
  host.bookmarkChanges.restoring = true
  assert.equal(host.writableBookmarks(), false)
  host.bookmarkChanges.restoring = false
  for (const state of [{ readerSettingsSheetShown: true }, { bookmarkSheetShown: true }, { manualCropTarget: {} },
    { securitySettings: { authenticating: true } }, { securitySettings: { locked: true } },
    { safeMode: { restricted: () => true } }]) {
    const key = Object.keys(state)[0], previous = host[key]
    Object.assign(host, state)
    assert.equal(host.volumeInput.move('next'), false)
    assert.equal(host.smartKeyAdmitted(), false)
    assert.equal(host.gazeAdmitted(), false)
    if (state.securitySettings || state.safeMode) assert.equal(host.writableBookmarks(), false)
    host[key] = previous
  }
  host.turnAssistMenuShown = true
  assert.equal(host.volumeInput.move('previous'), false)
  assert.equal(host.smartKeyAdmitted(), false)
  assert.deepEqual(moves, ['next'])
}
{
  const f = observationHost()
  f.host.aboutToAppear()
  for (const y of [0, 0.1, 0.2, 0.8]) f.host.observeReaderPosition(f.position(2, '123', y))
  assert.deepEqual(f.geometry, ['content-ready'])
  assert.deepEqual(f.writes, [['123', 2]], 'first accepted page persists; fractional movement does not rewrite it')
  assert.equal(f.ready.length, 4, 'the real image-ready handoff still receives every observation')
  f.host.observeReaderPosition(f.position(3))
  f.host.observeReaderPosition(f.position(2))
  assert.deepEqual(f.writes, [['123', 2], ['123', 3], ['123', 2]], 'a real return to a prior page persists immediately')
  f.host.aboutToDisappear()
  assert.equal(f.flushed.length, 1, 'exit still drains the durable writer')
  f.host.aboutToAppear()
  f.host.observeReaderPosition(f.position(2))
  assert.equal(f.geometry.length, 2, 'a later entry captures its own first geometry')
  assert.equal(f.writes.length, 4, 're-entry persists its first observation even at the same page')
}
{
  const f = observationHost()
  f.host.labVisibility.foreground = false
  f.host.persistObserved(f.position(0))
  f.host.labVisibility.foreground = true
  f.host.persistObserved(f.position(0))
  assert.deepEqual(f.writes, [['123', 0]], 'a rejected publication does not consume first-observation persistence')
  f.host.persistObserved(f.position(0, 'other'))
  assert.equal(f.writes.length, 1, 'a foreign work cannot persist into the current work')
  f.host.request.work = 'other'; f.host.unitKey = new ReaderUnitKey('eh', 'other', 'other')
  f.host.persistObserved(f.position(0, 'other'))
  assert.deepEqual(f.writes, [['123', 0], ['other', 0]], 'session unit identity participates in deduplication')
}
console.log('PASS NextE real observation cadence, entry geometry, page persistence, exit flush and re-entry reset')
