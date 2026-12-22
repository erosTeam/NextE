import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import vm from 'node:vm'
import { createRequire } from 'node:module'
const require = createRequire(import.meta.url)
const ts = require(process.env.TYPESCRIPT_PATH ?? `${process.env.DEVECO_STUDIO_APP ?? '/Applications/DevEco-Studio.app'}/Contents/tools/hvigor/hvigor/node_modules/typescript`)
const read = file => fs.readFileSync(new URL(`../shared/src/main/ets/${file}.ets`, import.meta.url), 'utf8')
const strip = source => source.replace(/@ObservedV2\s*/g, '').replace(/@Trace\s*/g, '')
const compile = (source, imports = {}) => {
  const context = { exports: {}, require: name => imports[name] ?? {} }
  vm.runInNewContext(ts.transpileModule(strip(source), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
  }).outputText, context)
  return context.exports
}

// The real enum + default-holding state (AppStorageV2 is stubbed out for the VM).
const stateModule = compile(read('state/GalleryDetailTransitionSettingsState'), {
  '@kit.ArkUI': { AppStorageV2: { connect: (_type, _key, create) => create() } },
})
const modeEnum = stateModule.GalleryDetailTransitionMode
const snapshot = stateModule.GalleryDetailTransitionSettingsState

const SETTINGS_KEY = 'fixture.settings'
const KEYS = {
  STORE_SETTINGS: SETTINGS_KEY,
  GALLERY_DETAIL_TRANSITION_MODE: 'layout.galleryDetailTransitionMode',
  GALLERY_DETAIL_TRANSITION_ENABLED: 'layout.galleryDetailTransitionEnabled',
  READER_THUMBNAIL_TRANSITION_ENABLED: 'layout.readerThumbnailTransitionEnabled',
}

function loadSettings(values) {
  const store = {
    hasSync: key => values.has(key),
    getSync: (key, fallback) => values.has(key) ? values.get(key) : fallback,
    putSync: (key, value) => values.set(key, value),
    flushSync() {},
  }
  const state = new snapshot()
  const isolation = compile(read('settings/TestLayoutIsolation'))
  const { GalleryDetailTransitionSettings } = compile(read('settings/GalleryDetailTransitionSettings'), {
    './TestLayoutIsolation': isolation,
    '@kit.ArkData': { preferences: { getPreferences: async () => store } },
    '../constants/StorageKeys': { StorageKeys: KEYS },
    '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn() {} } },
    '../state/GalleryDetailTransitionSettingsState': {
      GalleryDetailTransitionMode: modeEnum,
      GalleryDetailTransitionSettingsState: snapshot,
      connectGalleryDetailTransitionSettings: () => state,
    },
  })
  return { settings: GalleryDetailTransitionSettings, state, values, isolation: isolation.TestLayoutIsolation }
}

test('new default syncs Koma cover expansion and an explicit saved mode wins', async () => {
  const fresh = loadSettings(new Map())
  await fresh.settings.restore({})
  assert.equal(fresh.settings.DEFAULT_MODE, modeEnum.COVER_EXPAND, 'default is Koma cover expand')
  assert.equal(fresh.state.mode, modeEnum.COVER_EXPAND, 'no saved choice adopts the new default')

  const explicit = loadSettings(new Map([[KEYS.GALLERY_DETAIL_TRANSITION_MODE, modeEnum.SEAMLESS]]))
  await explicit.settings.restore({})
  assert.equal(explicit.state.mode, modeEnum.SEAMLESS, 'saved explicit mode is preserved, not migrated')

  const explicitSystem = loadSettings(new Map([[KEYS.GALLERY_DETAIL_TRANSITION_MODE, modeEnum.SYSTEM]]))
  await explicitSystem.settings.restore({})
  assert.equal(explicitSystem.state.mode, modeEnum.SYSTEM)
})

test('legacy explicit on/off switch still wins over the new default', async () => {
  const legacyOff = loadSettings(new Map([[KEYS.GALLERY_DETAIL_TRANSITION_ENABLED, false]]))
  await legacyOff.settings.restore({})
  assert.equal(legacyOff.state.mode, modeEnum.SYSTEM, 'explicit legacy off stays system')

  const legacyOn = loadSettings(new Map([[KEYS.GALLERY_DETAIL_TRANSITION_ENABLED, true]]))
  await legacyOn.settings.restore({})
  assert.equal(legacyOn.state.mode, modeEnum.SEAMLESS, 'explicit legacy on stays seamless')
})

test('unknown persisted mode falls back to the new default and saving persists it', async () => {
  assert.equal(loadSettings(new Map()).settings.normalize('bogus'), modeEnum.COVER_EXPAND)
  const saved = loadSettings(new Map())
  await saved.settings.setMode({}, modeEnum.SYSTEM)
  assert.equal(saved.values.get(KEYS.GALLERY_DETAIL_TRANSITION_MODE), modeEnum.SYSTEM)
  assert.equal(saved.values.get(KEYS.GALLERY_DETAIL_TRANSITION_ENABLED), false)
})

test('isolated UI changes survive restore only in the trial process', async () => {
  const trial = loadSettings(new Map())
  trial.isolation.enable()
  await trial.settings.setMode({}, modeEnum.SEAMLESS)
  await trial.settings.setReaderThumbnailEnabled({}, false)
  assert.equal(trial.values.size, 0)
  await trial.settings.restore({})
  assert.equal(trial.state.mode, modeEnum.SEAMLESS)
  assert.equal(trial.state.readerThumbnailEnabled, false)
})
