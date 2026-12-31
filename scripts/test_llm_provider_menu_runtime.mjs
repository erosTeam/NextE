import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import vm from 'node:vm'
import { createRequire } from 'node:module'
import { createHash } from 'node:crypto'

const require = createRequire(import.meta.url)
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

function loadEts(relPath, mocks = {}, transform = source => source, globals = {}) {
  const src = transform(fs.readFileSync(new URL(`../${relPath}`, import.meta.url), 'utf8'))
  const transpiled = ts.transpileModule(src, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2020,
    },
  }).outputText
  const ctx = {
    exports: {},
    ...globals,
    Date,
    Set,
    Map,
    Array,
    Object,
    JSON,
    Number,
    String,
    Math,
    RegExp,
    Error,
    Promise,
    require: (name) => {
      if (Object.hasOwn(mocks, name)) {
        return mocks[name]
      }
      return {}
    },
  }
  vm.runInNewContext(transpiled, ctx)
  return ctx.exports
}

const endpoint = loadEts('shared/src/main/ets/network/OpenAiEndpoint.ets')
const presets = loadEts('shared/src/main/ets/model/LlmProviderPresets.ets', {
  '../network/OpenAiEndpoint': endpoint,
})
const routes = loadEts('shared/src/main/ets/model/LlmModelRoutes.ets', {
  '../network/OpenAiEndpoint': endpoint,
  '../constants/StorageKeys': { StorageKeys: { STORE_SETTINGS: 's', LLM_PUBLIC_MODEL_ROUTES_CACHE: 'k' } },
  '@kit.ArkData': { preferences: { getPreferencesSync: () => ({ getSync: () => '', putSync() {}, flush: async () => {} }) } },
})
const profileMod = loadEts('shared/src/main/ets/model/LlmSourceProfile.ets', {
  '@kit.ArkTS': { util: { generateRandomUUID: () => '00000000-0000-4000-8000-000000000001' } },
  './LlmModelRoutes': routes,
})
const profileContract = loadEts('shared/src/main/ets/services/LlmSourceProfileContract.ets', {
  '../model/LlmSourceProfile': profileMod,
  '../model/LlmProviderPresets': presets,
})
const quota = loadEts('shared/src/main/ets/services/LlmQuota.ets', {
  '../constants/EhConstants': { EhConstants: { USER_AGENT: 'NextE-test' } },
  '../model/LlmProviderPresets': presets,
  '../model/LlmSourceProfile': profileMod,
  './LlmProbeTransport': { NetworkProbe: class {}, probeHttpError: (s) => (s === 200 ? '' : 'err') },
})
const koharu = loadEts('shared/src/main/ets/settings/KoharuServerEndpoint.ets')

test('OpenAiEndpoint preserves custom paths and query parameters without appending /v1', () => {
  assert.equal(
    endpoint.resolveOpenAiEndpoint('https://api.openai.com/v1', '/models'),
    'https://api.openai.com/v1/models',
  )
  assert.equal(
    endpoint.resolveOpenAiEndpoint('https://example.com/custom', '/chat/completions'),
    'https://example.com/custom/chat/completions',
  )
  assert.equal(
    endpoint.resolveOpenAiEndpoint('https://example.com/proxy/chat/completions?api-version=2025', '/chat/completions'),
    'https://example.com/proxy/chat/completions?api-version=2025',
  )
  assert.equal(
    endpoint.resolveOpenAiEndpoint('https://example.com/proxy/responses?v=1', '/models'),
    'https://example.com/proxy/models?v=1',
  )
  assert.equal(
    endpoint.resolveOpenAiEndpoint(endpoint.OPENCODE_GO_BASE_URL, '/models'),
    'https://opencode.ai/inference/go/v1/models',
  )
  assert.equal(endpoint.useResponses('https://example.com/chat/completions', true), false)
  assert.equal(endpoint.useResponses('https://example.com/responses', false), false)
  assert.equal(endpoint.useResponses('https://example.com/responses', true), true)
})

test('applyOpenAiSessionHeader sets gateway session headers only for Command Code and OpenCode Go', () => {
  const h1 = {}
  endpoint.applyOpenAiSessionHeader('https://api.commandcode.ai/provider/v1/responses', h1, () => 'uuid-1')
  assert.equal(h1['CommandCode-Session-Id'], 'uuid-1')
  const h2 = {}
  endpoint.applyOpenAiSessionHeader('https://opencode.ai/inference/go/openai/v1/responses', h2, () => 'uuid-2')
  assert.equal(h2['x-opencode-session'], 'ses_uuid-2')
  const h3 = {}
  endpoint.applyOpenAiSessionHeader('https://api.openai.com/v1/responses', h3, () => 'uuid-3')
  assert.equal(h3['CommandCode-Session-Id'], undefined)
  assert.equal(h3['x-opencode-session'], undefined)
})

test('LlmProviderPresets includes 10 presets and separates GLM CN from Z.ai', () => {
  assert.equal(presets.LLM_PROVIDER_PRESETS.length, 10)
  const glm = presets.findLlmProviderPreset('glm-cn')
  const zai = presets.findLlmProviderPreset('zai')
  assert.ok(glm && zai && glm.baseUrl !== zai.baseUrl)
  assert.equal(presets.findLlmProviderPreset('openrouter').gateway, true)
  assert.equal(presets.findLlmProviderPreset('command-code').gateway, true)
  assert.equal(presets.findLlmProviderPreset('opencode-go').gateway, true)
})

test('LlmModelRoutes, modelDisabled and capability guards work together', () => {
  const p = new profileMod.LlmSourceProfile()
  p.sourceType = profileMod.LLM_SOURCE_TYPE_OPENAI_COMPATIBLE
  p.providerPresetId = 'openrouter'
  p.baseUrl = presets.findLlmProviderPreset('openrouter').baseUrl
  p.capabilities.chatCompletions = true
  p.capabilities.responses = true
  p.capabilities.imageInput = true

  routes.LlmModelRoutes.observe('openrouter', [
    { id: 'chat-only', supported_endpoints: ['/chat/completions'], architecture: { input_modalities: ['text'], output_modalities: ['text'] } },
    { id: 'resp-vision', supported_endpoints: ['/responses'], architecture: { input_modalities: ['text', 'image'], output_modalities: ['text'] } },
    { id: 'embed-only', supported_endpoints: ['/embeddings'] },
  ])

  assert.equal(routes.LlmModelRoutes.api(p, 'unlisted-manual-model'), 'responses')
  assert.equal(routes.LlmModelRoutes.api(p, 'chat-only'), 'chat')
  assert.equal(routes.LlmModelRoutes.acceptsImage(p, 'chat-only'), false)
  assert.equal(profileMod.supportsCommentTranslation(p, 'chat-only'), true)
  assert.equal(profileMod.supportsCommentTranslation(p, 'resp-vision'), true)
  assert.equal(profileMod.supportsMangaTranslation(p, true, 'chat-only'), false)
  assert.equal(profileMod.supportsMangaTranslation(p, false, 'chat-only'), true)
  assert.equal(profileMod.supportsMangaTranslation(p, true, 'resp-vision'), true)
  assert.equal(routes.LlmModelRoutes.api(p, 'embed-only'), '')

  p.disabledModelIds = ['resp-vision']
  assert.equal(p.modelDisabled('resp-vision'), true)
  assert.equal(profileMod.supportsCommentTranslation(p, 'resp-vision'), false)
  assert.equal(profileMod.supportsMangaTranslation(p, true, 'resp-vision'), false)

  p.baseUrl = 'https://example.com/v1/chat/completions?ver=1'
  assert.equal(routes.LlmModelRoutes.api(p, 'unlisted-manual-model'), 'chat')
  assert.equal(routes.LlmModelRoutes.api(p, 'resp-vision'), '')
  p.baseUrl = 'https://example.com/v1/responses?ver=1'
  assert.equal(routes.LlmModelRoutes.api(p, 'chat-only'), '')
  p.baseUrl = 'https://example.com/v1/models'
  assert.equal(profileMod.supportsCommentTranslation(p), false)
  p.baseUrl = 'https://example.com/v1'
  p.capabilities.chatCompletions = false
  p.capabilities.responses = false
  assert.equal(profileMod.supportsCommentTranslation(p), false)

  const ds = new profileMod.LlmSourceProfile()
  ds.providerPresetId = 'deepseek'
  ds.capabilities.imageInput = true
  assert.equal(routes.LlmModelRoutes.acceptsImage(ds, 'deepseek-v4-pro'), false)
})

test('selected custom route survives restart only for the original endpoint and credential', () => {
  const stored = new Map()
  const store = {
    getSync: (key, fallback) => stored.get(key) ?? fallback,
    putSync: (key, value) => stored.set(key, value),
  }
  const loadRoutes = () => loadEts('shared/src/main/ets/model/LlmModelRoutes.ets', {
    '../network/OpenAiEndpoint': endpoint,
    '../constants/StorageKeys': { StorageKeys: { STORE_SETTINGS: 'settings', LLM_SELECTED_MODEL_ROUTES_CACHE: 'selected' } },
    '@kit.ArkData': { preferences: { getPreferencesSync: () => store } },
    '@kit.ArkTS': { util: { TextEncoder: class { encodeInto(value) { return Buffer.from(value) } } } },
    '../utils/Sha256': { sha256Hex: bytes => createHash('sha256').update(bytes).digest('hex') },
  }).LlmModelRoutes
  const profile = new profileMod.LlmSourceProfile()
  profile.sourceProfileId = 'isolated-fixture'
  profile.baseUrl = 'http://127.0.0.1:18091/v1/'
  profile.capabilities.chatCompletions = true
  profile.capabilities.responses = true
  profile.capabilities.imageInput = true
  profile.capabilities.modelCatalog = true

  const liveRoutes = loadRoutes()
  liveRoutes.bindConnection(profile, 'fixture-account-one')
  liveRoutes.observe(liveRoutes.scope(profile), [
    { id: 'fixture-chat', supported_endpoints: ['/chat/completions'], modalities: { input: ['text'] } },
    { id: 'fixture-private', supported_endpoints: ['/embeddings'] },
  ])
  liveRoutes.rememberSelected(store, profile, 'fixture-chat')
  assert.equal(stored.get('selected').includes('fixture-private'), false)
  assert.equal(stored.get('selected').includes('fixture-account-one'), false)
  assert.equal(stored.get('selected').includes('127.0.0.1'), false)

  const restoredRoutes = loadRoutes()
  profile.baseUrl = 'http://127.0.0.1:18091/v1'
  restoredRoutes.bindConnection(profile, 'fixture-account-one')
  restoredRoutes.restoreSelected({}, profile, 'fixture-chat')
  assert.equal(restoredRoutes.api(profile, 'fixture-chat'), 'chat')
  assert.equal(restoredRoutes.acceptsImage(profile, 'fixture-chat'), false)
  restoredRoutes.bindConnection(profile, 'fixture-account-two')
  restoredRoutes.restoreSelected({}, profile, 'fixture-chat')
  assert.equal(restoredRoutes.api(profile, 'fixture-chat'), 'responses')
  assert.equal(restoredRoutes.acceptsImage(profile, 'fixture-chat'), true)
  profile.baseUrl = 'http://127.0.0.1:18091/short'
  restoredRoutes.bindConnection(profile, 'fixture-account-one')
  restoredRoutes.restoreSelected({}, profile, 'fixture-chat')
  assert.equal(restoredRoutes.api(profile, 'fixture-chat'), 'responses')
})

function loadModelPage(name, bindings) {
  const module = loadEts(`feature/settings/src/main/ets/pages/${name}.ets`, {
    shared: {
      ...profileMod,
      ...routes,
      ...profileContract,
      AppSearchTitleState: class {
        keyword = ''
        constructor(_placeholder, onChange) { this.onChange = onChange }
        change(keyword) {
          this.keyword = keyword
          this.onChange()
        }
      },
      DefaultComicModelCatalogHttpTransport: class {},
      ...bindings,
    },
  }, src => src.slice(0, src.indexOf('  @Builder'))
    .replace(`export struct ${name}`, `export class ${name}`)
    .replace(/@(ComponentV2|Local|Computed)/g, '') + '}', {
    $r: value => value,
    Scroller: class { scrollEdge() {} },
    Edge: { Top: 0 },
    clearTimeout,
    setTimeout,
  })
  return new module[name]()
}

test('selecting a catalog row keeps results open on write failure and pops once on success', async () => {
  let pops = 0
  const page = loadModelPage('LlmModelPickerPage', {
    connectLlmSourceProfiles: () => ({}),
    connectNavStack: () => ({ stack: { pop: () => { pops++ } } }),
  })
  page.active = true
  page.connection.profile.baseUrl = 'http://127.0.0.1:18091/v1'
  page.connection.profile.capabilities.chatCompletions = true
  page.connection.profile.disabledModelIds = ['fixture-disabled']
  page.catalogModels = ['fixture-disabled', 'fixture-chat', 'different']
  page.search.keyword = 'fixture'
  assert.deepEqual(Array.from(page.visibleModels), ['fixture-chat'])

  let calls = 0
  let resolve
  page.onSelect = () => {
    calls++
    return new Promise(done => { resolve = done })
  }
  const pending = page.pickModel('fixture-chat')
  await page.pickModel('fixture-chat')
  await page.pickModel('fixture-disabled')
  assert.equal(calls, 1)
  assert.equal(pops, 0)
  resolve(false)
  await pending
  assert.equal(pops, 0)
  page.onSelect = async () => true
  await page.pickModel('fixture-chat')
  assert.equal(pops, 1)
})

test('directory failure keeps previous rows and disabled IDs and can recover on refresh', async () => {
  let offline = false
  let models = ['fixture-first', ...Array.from({ length: 180 }, (_, index) => `fixture-${index}`), 'fixture-last']
  let fetches = 0
  const page = loadModelPage('LlmSourceModelsPage', {
    ComicTranslationModelCatalogService: {
      fetchDraftApi: async () => {
        fetches++
        if (offline) throw new Error('fixture unavailable')
        return models.slice()
      },
    },
  })
  page.active = true
  page.ctx = () => ({})
  page.toast = () => {}
  page.editing.profile.providerPresetId = 'openai'
  page.editing.profile.baseUrl = 'http://127.0.0.1:18091/v1'
  page.editing.profile.capabilities.chatCompletions = true
  page.editing.profile.capabilities.modelCatalog = true
  page.editing.profile.disabledModelIds = ['delisted']
  await Promise.all([page.fetchCatalog(true), page.fetchCatalog(true)])
  assert.equal(fetches, 1)
  assert.equal(page.visibleModels.length, 183)
  assert.equal(page.visibleCatalogModels.length, 182)
  assert.deepEqual(Array.from(page.manualModelIds), ['delisted'])
  page.search.keyword = 'LAST'
  assert.deepEqual(Array.from(page.visibleModels), ['fixture-last'])
  offline = true
  await page.fetchCatalog(true)
  assert.equal(page.catalogStatus, 'reader_translation_model_catalog_failed')
  assert.deepEqual(Array.from(page.visibleModels), ['fixture-last'])
  page.search.keyword = 'delisted'
  assert.deepEqual(Array.from(page.visibleModels), ['delisted'])
  assert.deepEqual(Array.from(page.visibleCatalogModels), [])
  assert.equal(page.catalogStatusVisible, false)
  let savedDisabledIds
  page.params = { onUpdateDisabled: ids => { savedDisabledIds = ids } }
  page.setModelEnabled('delisted', true)
  assert.deepEqual(Array.from(savedDisabledIds), [])
  assert.equal(page.visibleModels.length, 0)
  assert.equal(page.catalogStatusVisible, true)
  page.params = null
  offline = false
  models = ['fixture-short']
  page.search.keyword = ''
  await page.fetchCatalog(true)
  assert.deepEqual(Array.from(page.visibleModels), ['fixture-short'])
  models = []
  page.editing.profile.disabledModelIds = ['delisted-from-empty-catalog']
  await page.fetchCatalog(true)
  assert.equal(page.catalogStatus, 'comment_translation_models_empty')
  assert.deepEqual(Array.from(page.visibleModels), ['delisted-from-empty-catalog'])
  assert.equal(page.catalogStatusVisible, false)
})

test('directory search waits for explicit manual action and selection still enforces model constraints', async () => {
  const profiles = new profileMod.LlmSourceProfile()
  profiles.sourceProfileId = 'manual-fixture'
  profiles.baseUrl = 'http://127.0.0.1:18091/v1'
  profiles.capabilities.chatCompletions = true
  profiles.capabilities.imageInput = true
  profiles.disabledModelIds = ['fixture-disabled']
  routes.LlmModelRoutes.bind(profiles, 'manual-model-regression')
  routes.LlmModelRoutes.observe(routes.LlmModelRoutes.scope(profiles), [
    { id: 'fixture-embedding', supported_endpoints: ['/embeddings'] },
    { id: 'fixture-text', supported_endpoints: ['/chat/completions'], architecture: { input_modalities: ['text'] } },
  ])
  const picker = loadModelPage('LlmModelPickerPage', {
    connectLlmSourceProfiles: () => ({}),
    connectNavStack: () => ({ stack: { pop() {} } }),
  })
  const manager = loadModelPage('LlmSourceModelsPage', {})
  picker.connection.profile = profiles
  manager.editing.profile = profiles
  for (const page of [manager, picker]) {
    page.catalogModels = ['fixture-alpha-v2', 'fixture-image']
    page.search.change('fixture-alpha')
    assert.deepEqual(Array.from(page.visibleModels), ['fixture-alpha-v2'])
    assert.deepEqual(Array.from(page.manualModelIds), [])
    assert.equal(page.proposedManualId, 'fixture-alpha')
    page.manualRequested = true
    assert.deepEqual(Array.from(page.manualModelIds), ['fixture-alpha'])
    const catalog = page.visibleCatalogModels ?? page.visibleModels
    assert.deepEqual(Array.from(catalog), ['fixture-alpha-v2'])
    page.search.change('fixture-alpha-v2')
    assert.deepEqual(Array.from(page.manualModelIds), [])
    assert.equal(page.proposedManualId, '')
  }

  const persisted = []
  picker.onSelect = async id => { persisted.push(id); return true }
  picker.requireImage = true
  for (const [id, reason] of [
    ['fixture-disabled', 'llm_model_blocked'],
    ['fixture-embedding', 'llm_no_model_api'],
    ['fixture-text', 'llm_no_vision_models'],
  ]) {
    picker.search.change(id)
    picker.manualRequested = true
    assert.deepEqual(Array.from(picker.manualModelIds), [id])
    assert.equal(picker.choiceProblem(id), reason)
    await picker.pickModel(id)
  }
  assert.deepEqual(persisted, [])
  picker.search.change('fixture-alpha')
  picker.manualRequested = true
  await picker.pickModel(picker.manualModelIds[0])
  assert.deepEqual(persisted, ['fixture-alpha'])
})

test('LlmQuota detects GLM/Z.ai HTTP 200 auth errors and parses provider balances', () => {
  assert.equal(quota.accountError('glm-cn', { code: 1001 }), 'auth')
  assert.equal(quota.accountError('zai', { error: { code: '429' } }), 'rate')
  assert.equal(quota.accountError('glm-cn', { code: 200, success: true }), '')

  const dsLines = quota.parseQuota('deepseek', JSON.stringify({
    is_available: true,
    balance_infos: [{ currency: 'CNY', total_balance: '12.50', topped_up_balance: '10', granted_balance: '2.5' }],
  }))
  assert.equal(dsLines[0].label, 'balance')
  assert.equal(dsLines[0].value, '12.5 CNY')

  const orLines = quota.parseQuota('openrouter', JSON.stringify({
    data: { total_credits: 20, total_usage: 5, limit_remaining: 15, usage: 2 },
  }))
  assert.equal(orLines[0].value, '15 USD')

  assert.equal(quota.quotaUsedPercent({ label: '5h', value: '80%', reset: 0 }), 20)
})

test('KoharuServerEndpoint validates URLs and enforces HTTPS for bearer tokens', () => {
  assert.equal(koharu.KoharuServerEndpoint.baseUrl('http://192.168.1.10:8000/'), 'http://192.168.1.10:8000')
  assert.throws(() => koharu.KoharuServerEndpoint.baseUrl('http://example.com/../secret'))
  assert.throws(() => koharu.KoharuServerEndpoint.validateToken('http://example.com', 'tok'))
  assert.doesNotThrow(() => koharu.KoharuServerEndpoint.validateToken('https://example.com', 'tok_123'))
})

function loadComicSettingsPage(configure) {
  const calls = []
  const toasts = []
  let src = fs.readFileSync(
    new URL('../feature/settings/src/main/ets/pages/ComicTranslationSettingsPage.ets', import.meta.url),
    'utf8',
  )
  src = src
    .replace('export struct ComicTranslationSettingsPage', 'export class ComicTranslationSettingsPage')
    .replace(/@(ComponentV2|Computed|Local|Require|Param|Event|Trace|ObservedV2|Builder|Monitor\([^)]*\))/g, '')
  const transpiled = ts.transpileModule(src, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2020,
    },
  }).outputText

  class ConfigSnapshot {
    constructor(activeId = 'cfg-a', items = []) {
      this.activeId = activeId
      this.items = items
    }
    active() {
      return this.items[0]
    }
  }
  class VisualSnapshot {
    constructor() {
      this.route = 'local'
      this.sourceLanguage = 'auto'
      this.targetLanguage = 'zh-CN'
      this.multimodalTranslationEnabled = true
      this.toriiModelId = 'gemini-3.1-flash-lite'
      this.toriiFontId = 'noto'
      this.koharuUrl = ''
    }
  }
  class Credential {
    constructor() {
      this.toriiApiKey = ''
    }
  }
  class RenderSnapshot {
    constructor() {
      this.baseUrl = ''
    }
  }
  class Account {
    static account(username, password) {
      const account = new Account()
      account.username = username
      account.password = password
      return account
    }
  }
  let activeId = 'cfg-a'
  const shared = {
    AppStrings: { get: (key) => key, format: (key) => key },
    COMIC_TRANSLATION_DEFAULT_SOURCE_LANGUAGE: 'auto',
    COMIC_TRANSLATION_DEFAULT_TARGET_LANGUAGE: 'zh-CN',
    COMIC_VISUAL_ROUTE_KOHARU: 'koharu',
    COMIC_VISUAL_ROUTE_LOCAL: 'local',
    COMIC_VISUAL_ROUTE_SELF_HOSTED: 'self_hosted',
    COMIC_VISUAL_ROUTE_TORII: 'torii_whole_page',
    TORII_DEFAULT_MODEL_ID: 'gemini-3.1-flash-lite',
    TORII_FONT_NOTO: 'noto',
    DiagnosticLogger: { warn() {} },
    ComicTranslationConfigurationsSnapshot: ConfigSnapshot,
    ComicTranslationConfigurations: {
      normalizeName: (name) => String(name || '').trim(),
      load: async () => {
        calls.push('config.load')
        return new ConfigSnapshot(activeId)
      },
      syncActive: async () => {
        calls.push('config.syncActive')
      },
      switchTo: async (_ctx, id) => {
        calls.push(`config.switchTo:${id}`)
        activeId = id
        return new ConfigSnapshot(id)
      },
      create: async (_ctx, name) => {
        calls.push(`config.create:${name}`)
        activeId = 'cfg-created'
        return new ConfigSnapshot(activeId)
      },
      rename: async () => new ConfigSnapshot('cfg-renamed'),
    },
    ComicVisualProviderSettingsSnapshot: VisualSnapshot,
    ComicVisualProviderSettings: {
      save: async () => {
        calls.push('visual.save')
      },
      saveKoharuToken: async () => {
        calls.push('visual.saveKoharuToken')
      },
      load: async () => new VisualSnapshot(),
      readKoharuToken: async () => '',
    },
    ToriiWholePageCredential: Credential,
    ToriiWholePageSecretStore: {
      save: async () => {
        calls.push('torii.save')
      },
      read: async () => new Credential(),
    },
    MangaRenderingServiceSettingsSnapshot: RenderSnapshot,
    MangaRenderingServiceSettings: {
      save: async () => {
        calls.push('mtu.save')
      },
      load: async () => {
        calls.push('mtu.load')
        return new RenderSnapshot()
      },
    },
    MangaTranslatorUiAccount: Account,
    MangaTranslatorUiAccountStore: {
      save: async () => {
        calls.push('account.save')
      },
      read: async () => new Account(),
    },
    MangaTranslatorUiSessionService: { clearCachedSessions() { calls.push('session.clear') } },
    ToriiFontCatalog: { effectiveFontId: (id) => id || 'noto' },
    ToriiCreditsService: { cached: async () => null },
    connectLlmSourceProfiles: () => ({}),
    connectNavStack: () => ({ stack: {} }),
  }
  if (configure) {
    configure(shared, calls, toasts)
  }

  const ctx = {
    exports: {},
    Date,
    Set,
    Map,
    Array,
    Object,
    JSON,
    Number,
    String,
    Math,
    RegExp,
    Error,
    Promise,
    Scroller: class {},
    $r: (key, ...args) => `${key}:${args.join('')}`,
    require: (name) => {
      if (name === 'shared') return shared
      if (name === '@kit.ArkUI') return { KeyboardAvoidMode: { RESIZE: 'resize', OFFSET: 'offset' } }
      if (name === '@kit.UIDesignKit') return { HdsNavDestination: class {} }
      return {}
    },
  }
  vm.runInNewContext(transpiled, ctx)
  const page = new ctx.exports.ComicTranslationSettingsPage()
  page.getUIContext = () => ({
    setKeyboardAvoidMode() {},
    getHostContext: () => ({}),
    getPromptAction: () => ({
      showToast: (options) => toasts.push(options.message),
    }),
  })
  page.visualSettingsLoaded = true
  page.configSnapshot = new ConfigSnapshot('cfg-a', [{ configurationName: 'A' }])
  page.visualRoute = 'torii_whole_page'
  page.sourceLanguageDraft = 'ja'
  page.targetLanguageDraft = 'zh-CN'
  page.toriiApiKeyDraft = 'key-a'
  page.selfHostedUrlDraft = 'https://mtu.example'
  page.selfHostedUsernameDraft = 'user-a'
  page.selfHostedPasswordDraft = 'pass-a'
  return { page, shared, calls, toasts, ConfigSnapshot }
}

for (const scenario of ['draft', 'reopen', 'switch']) {
  test(`delayed Torii save preserves the second edit across ${scenario}`, async () => {
    const { page, shared } = loadComicSettingsPage()
    const pending = Promise.withResolvers()
    const started = Promise.withResolvers()
    let active = 'cfg-a'
    const keys = new Map([['cfg-a', 'initial'], ['cfg-b', 'other']])
    const switchTo = shared.ComicTranslationConfigurations.switchTo
    shared.ComicTranslationConfigurations.switchTo = async (context, id) => {
      active = id
      return switchTo(context, id)
    }
    shared.ToriiWholePageSecretStore = {
      read: async () => ({ toriiApiKey: keys.get(active) }),
      save: async (_, credential) => {
        if (credential.toriiApiKey === 'first') {
          started.resolve()
          await pending.promise
        }
        keys.set(active, credential.toriiApiKey)
      },
    }
    page.toriiApiKeyDraft = 'first'
    const old = page.persistVisualSettings()
    await started.promise
    page.toriiApiKeyDraft = 'second'
    let next = page
    let transition
    if (scenario === 'reopen') {
      page.aboutToDisappear()
      next = new page.constructor()
      next.getUIContext = page.getUIContext
      transition = next.loadVisualSettings()
    } else if (scenario === 'switch') {
      transition = page.switchConfiguration('cfg-b')
    }
    await new Promise(resolve => setImmediate(resolve))
    pending.resolve()
    await Promise.all([old, transition])
    assert.equal(next.toriiApiKeyDraft, scenario === 'switch' ? 'other' : 'second')
    if (scenario !== 'draft') assert.equal(keys.get('cfg-a'), 'second')
    assert.equal(keys.get('cfg-b'), 'other')
    if (scenario === 'switch') {
      await page.switchConfiguration('cfg-a')
      assert.equal(page.toriiApiKeyDraft, 'second')
    }
  })
}

test('switchConfiguration aborts when visual settings save fails and retries after recovery', async () => {
  let fail = true
  const { page, calls, toasts } = loadComicSettingsPage((shared, logCalls) => {
    shared.ComicVisualProviderSettings = {
      ...shared.ComicVisualProviderSettings,
      save: async () => {
        logCalls.push('visual.save')
        if (fail) throw new Error('visual save failed')
      },
    }
  })
  await page.switchConfiguration('cfg-b')
  assert.equal(calls.includes('config.switchTo:cfg-b'), false)
  assert.equal(calls.includes('config.syncActive'), false)
  assert.equal(page.configSnapshot.activeId, 'cfg-a')
  assert.equal(page.visualRoute, 'torii_whole_page')
  assert.equal(page.sourceLanguageDraft, 'ja')
  assert.equal(page.configBusy, false)
  assert.equal(toasts.length, 1)
  assert.match(toasts[0], /comic_torii_save_failed.*visual save failed/)

  fail = false
  await page.switchConfiguration('cfg-b')
  assert.equal(calls.includes('config.switchTo:cfg-b'), true)
  assert.equal(page.configSnapshot.activeId, 'cfg-b')
  assert.equal(page.configBusy, false)
})

test('switchConfiguration aborts when self-hosted draft save fails and keeps input for retry', async () => {
  let fail = true
  const { page, calls, toasts } = loadComicSettingsPage((shared, logCalls) => {
    shared.MangaRenderingServiceSettings = {
      ...shared.MangaRenderingServiceSettings,
      save: async () => {
        logCalls.push('mtu.save')
        if (fail) throw new Error('mtu save failed')
      },
    }
  })
  page.selfHostedUrlDirty = true
  page.selfHostedCredentialDirty = true

  await page.switchConfiguration('cfg-b')
  assert.equal(calls.includes('config.switchTo:cfg-b'), false)
  assert.equal(calls.includes('config.syncActive'), false)
  assert.equal(page.configSnapshot.activeId, 'cfg-a')
  assert.equal(page.selfHostedUrlDraft, 'https://mtu.example')
  assert.equal(page.selfHostedUsernameDraft, 'user-a')
  assert.equal(page.selfHostedPasswordDraft, 'pass-a')
  assert.equal(page.selfHostedUrlDirty, true)
  assert.equal(page.selfHostedCredentialDirty, true)
  assert.equal(page.configBusy, false)
  assert.equal(toasts.length, 1)
  assert.match(toasts[0], /comic_render_service_save_failed.*mtu save failed/)

  fail = false
  await page.switchConfiguration('cfg-b')
  assert.equal(calls.includes('config.switchTo:cfg-b'), true)
  assert.equal(page.configSnapshot.activeId, 'cfg-b')
  assert.equal(page.selfHostedUrlDirty, false)
  assert.equal(page.selfHostedCredentialDirty, false)
})

test('switchConfiguration aborts when active configuration sync fails', async () => {
  let fail = true
  const { page, calls, toasts } = loadComicSettingsPage((shared, logCalls) => {
    shared.ComicTranslationConfigurations = {
      ...shared.ComicTranslationConfigurations,
      syncActive: async () => {
        logCalls.push('config.syncActive')
        if (fail) throw new Error('sync failed')
      },
    }
  })
  page.visualRoute = 'local'
  page.selfHostedUrlDirty = false
  page.selfHostedCredentialDirty = false

  await page.switchConfiguration('cfg-b')
  assert.equal(calls.includes('config.switchTo:cfg-b'), false)
  assert.equal(page.configSnapshot.activeId, 'cfg-a')
  assert.equal(page.visualRoute, 'local')
  assert.equal(page.configBusy, false)
  assert.equal(toasts.length, 1)
  assert.match(toasts[0], /comic_torii_save_failed.*sync failed/)

  fail = false
  await page.switchConfiguration('cfg-b')
  assert.equal(calls.includes('config.switchTo:cfg-b'), true)
  assert.equal(page.configSnapshot.activeId, 'cfg-b')
})

test('switchConfiguration treats MTU with no pending drafts as successful without writing', async () => {
  const { page, calls, toasts } = loadComicSettingsPage((shared, logCalls) => {
    shared.MangaRenderingServiceSettings = {
      ...shared.MangaRenderingServiceSettings,
      save: async () => {
        logCalls.push('mtu.save')
        throw new Error('unexpected mtu save')
      },
    }
  })
  page.selfHostedUrlDirty = false
  page.selfHostedCredentialDirty = false

  await page.switchConfiguration('cfg-b')
  assert.equal(calls.includes('mtu.save'), false)
  assert.equal(calls.includes('config.syncActive'), true)
  assert.equal(calls.includes('config.switchTo:cfg-b'), true)
  assert.equal(page.configSnapshot.activeId, 'cfg-b')
  assert.equal(toasts.length, 0)
})

test('creating a configuration aborts on old-config save failure and keeps name sheet open', async () => {
  let fail = true
  const { page, calls, toasts } = loadComicSettingsPage((shared, logCalls) => {
    shared.MangaRenderingServiceSettings = {
      ...shared.MangaRenderingServiceSettings,
      save: async () => {
        logCalls.push('mtu.save')
        if (fail) throw new Error('create mtu save failed')
      },
    }
  })
  page.configNameCreating = true
  page.configNameDraft = '  新配置  '
  page.configNameSheetShown = true
  page.selfHostedUrlDirty = true

  await page.submitConfigurationName()
  assert.equal(calls.some((call) => call.startsWith('config.create:')), false)
  assert.equal(page.configSnapshot.activeId, 'cfg-a')
  assert.equal(page.configNameSheetShown, true)
  assert.equal(page.configNameDraft, '  新配置  ')
  assert.equal(page.selfHostedUrlDraft, 'https://mtu.example')
  assert.equal(page.configBusy, false)
  assert.equal(toasts.length, 1)
  assert.match(toasts[0], /comic_render_service_save_failed.*create mtu save failed/)

  fail = false
  await page.submitConfigurationName()
  assert.equal(calls.includes('config.create:新配置'), true)
  assert.equal(page.configSnapshot.activeId, 'cfg-created')
  assert.equal(page.configNameSheetShown, false)
  assert.equal(page.configBusy, false)
})

const responsesProtocol = loadEts('shared/src/main/ets/services/ResponsesTextProtocol.ets')
const responsesRequest = loadEts('shared/src/main/ets/network/OpenAiResponsesRequest.ets')
const responsesBody = (text, status = 'completed') => JSON.stringify({
  status,
  output: [{ type: 'message', role: 'assistant', content: [{ type: 'output_text', text }] }],
})
const streamPayload = (...events) => events.map(event => 'data: ' + JSON.stringify(event) + '\n\n').join('')

test('public translation parses completed output and rejects partial, failed or unterminated replies', () => {
  const { ResponsesTextProtocol, ChatCompletionsTextProtocol } = responsesProtocol
  const complete = { type: 'response.completed', response: JSON.parse(responsesBody('译文')) }
  const delta = { type: 'response.output_text.delta', delta: '前半段', output_index: 0 }
  const completedItem = { type: 'response.output_item.done', item: complete.response.output[0] }
  assert.equal(ResponsesTextProtocol.extract(responsesBody('译文'), false), '译文')
  assert.equal(ResponsesTextProtocol.extract(streamPayload(delta, complete), false), '译文')
  assert.throws(() => ResponsesTextProtocol.extract(streamPayload(delta, completedItem), true), /incomplete/)
  assert.throws(() => ResponsesTextProtocol.extract(streamPayload(delta, { type: 'response.failed' }), true), /failed/)
  assert.throws(() => ResponsesTextProtocol.extract(streamPayload(delta, {
    type: 'response.incomplete', response: { status: 'incomplete', incomplete_details: { reason: 'max_output_tokens' } },
  }), true), /output_budget/)
  assert.throws(() => ResponsesTextProtocol.extract(responsesBody('片段', 'incomplete'), false), /incomplete/)
  assert.throws(() => ChatCompletionsTextProtocol.extract(JSON.stringify({
    choices: [{ finish_reason: 'length', message: { content: '片段' } }],
  })), /output_budget/)
})

test('resolved comments and titles use the selected protocol, preserve legacy fallback, and cache completed output', async () => {
  const source = new profileMod.LlmSourceProfile()
  source.sourceType = profileMod.LLM_SOURCE_TYPE_OPENAI_COMPATIBLE
  source.sourceProfileId = 'fixture-text-source'
  source.baseUrl = 'http://127.0.0.1:18593/v1/responses?test=full'
  source.capabilities.responses = true
  const writes = []
  const requests = []
  const logs = { DiagnosticLogger: { info() {}, warn() {}, ownerHash: () => 'fixture-hash' } }
  const binding = new profileMod.LlmConsumerBinding()
  binding.sourceProfileId = source.sourceProfileId
  binding.modelId = 'manual-fixture-model'
  binding.reasoningEffort = 'high'
  const prefs = { LlmSourceProfileRepository: {
    currentProfiles: () => [source],
    currentBinding: () => binding,
    resolve: () => ({ profile: source.copy(), modelId: binding.modelId, reasoningEffort: binding.reasoningEffort }),
  } }
  const runtime = loadEts('shared/src/main/ets/services/LlmSourceRuntimeResolver.ets', {
    '../model/LlmSourceProfile': profileMod,
    '../model/LlmModelRoutes': routes,
    '../settings/LlmSourceProfileRepository': prefs,
    './LlmSourceSecretStore': { LlmSourceSecretStore: { readApiKey: async () => '' } },
  })
  let reply
  const service = loadEts('shared/src/main/ets/services/CommentTranslationService.ets', {
    '../model/LlmSourceProfile': profileMod,
    '../network/OpenAiEndpoint': endpoint,
    '../network/OpenAiResponsesRequest': responsesRequest,
    '../network/AxiosHttpClient': { AxiosHttpClient: { async requestText(url, method, headers, payload, connect, read, size) {
      requests.push({ url, method, headers, payload, connect, read, size })
      return reply
    } } },
    '../settings/LlmSourceProfileRepository': prefs,
    '../settings/CommentTranslationSettings': { CommentTranslationSettings: { current: () => ({ useGoogleOnly: false }) } },
    '../settings/TextTranslationPromptProfileRepository': { TextTranslationPromptProfileRepository: {
      currentSelection: () => ({ promptProfileId: 'fixture', promptRevision: 1, styleInstructions: '' }),
    } },
    '../constants/EhConstants': { EhConstants: { USER_AGENT: 'fixture-agent' } },
    '../diagnostics/DiagnosticLogger': logs,
    '../storage/LocalDataStore': { LocalDataStore: { open: async () => ({
      executeSql: async (sql, args) => { if (sql.startsWith('INSERT')) writes.push(args) },
      querySql: async () => ({ goToFirstRow: () => false, close() {} }),
    }) } },
    '../model/TextTranslationPromptProfile': {
      TEXT_TRANSLATION_CONTENT_COMMENT: 'comment', TEXT_TRANSLATION_CONTENT_GALLERY_TITLE: 'gallery_title',
    },
    './LlmSourceRuntimeResolver': runtime,
    './ResponsesTextProtocol': responsesProtocol,
    './TextTranslationPromptComposer': { TextTranslationPromptComposer: {
      composeInstructions: (_target, kind) => 'fixture ' + kind,
    } },
  }, undefined, { clearTimeout, setTimeout })
  const title = loadEts('shared/src/main/ets/services/GalleryTitleTranslationService.ets', {
    './CommentTranslationService': service,
    '../model/TextTranslationPromptProfile': { TEXT_TRANSLATION_CONTENT_GALLERY_TITLE: 'gallery_title' },
  })
  const textService = service.CommentTranslationService
  textService.targetLanguage = () => 'zh-CN'
  textService.textHash = value => value
  textService.callBing = async () => '内置回退'
  reply = { statusCode: 200, body: responsesBody('正文译文') }
  assert.equal(await textService.translate({}, 'same input'), '正文译文')
  const first = requests[0]
  assert.equal(first.url, source.baseUrl)
  assert.equal(first.headers.Authorization, undefined)
  assert.equal(first.read, 120000)
  assert.equal(first.size, 8 * 1024 * 1024)
  const body = JSON.parse(first.payload)
  assert.deepEqual(body.reasoning, { effort: 'high' })
  assert.equal(body.instructions, 'fixture comment')
  assert.equal(body.max_output_tokens, undefined)
  assert.equal(body.store, false)
  assert.equal(body.stream, false)
  assert.equal(await title.GalleryTitleTranslationService.translate({}, 'same input'), '正文译文')
  assert.equal(JSON.parse(requests[1].payload).instructions, 'fixture gallery_title')
  assert.notEqual(writes[0][1], writes[1][1])
  assert.equal(await textService.translate({}, 'same input'), '正文译文')
  assert.equal(requests.length, 2)

  reply = { statusCode: 200, body: responsesBody('片段', 'incomplete') }
  await assert.rejects(textService.translate({}, 'reject partial'), /incomplete/)
  assert.equal(writes.length, 2)
  binding.reasoningEffort = ''
  assert.equal(await textService.translate({}, 'fallback partial'), '内置回退')
  assert.equal(writes.at(-1)[2], '内置回退')
  assert.match(writes.at(-1)[1], /llm-v2:responses$/)
  assert.equal(requests.length, 4)
  assert.ok(requests.every(request => request.url === source.baseUrl))

  source.baseUrl = 'http://127.0.0.1:18593/v1/chat/completions'
  source.capabilities.chatCompletions = true
  source.capabilities.responses = false
  reply = { statusCode: 200, body: JSON.stringify({ choices: [{ finish_reason: 'stop', message: { content: 'Chat 译文' } }] }) }
  assert.equal(await textService.translate({}, 'same input'), 'Chat 译文')
  const chat = JSON.parse(requests.at(-1).payload)
  assert.equal(chat.max_tokens, undefined)
  assert.equal(chat.temperature, 0.3)
  assert.equal(chat.reasoning_effort, undefined)
  binding.reasoningEffort = 'low'
  await textService.translate({}, 'explicit Chat reasoning')
  const chatReasoning = JSON.parse(requests.at(-1).payload)
  assert.equal(chatReasoning.reasoning_effort, 'low')
  assert.equal(chatReasoning.temperature, undefined)

  source.disabledModelIds = [binding.modelId]
  assert.equal(await textService.translate({}, 'disabled binding'), '内置回退')
  assert.match(writes.at(-1)[1], /bing-fallback-v1$/)
  assert.equal(requests.length, 6)
})

test('comic text and image share untruncated generation and reject incomplete output on the same request', async () => {
  const comicProtocol = loadEts('shared/src/main/ets/services/ComicResponsesProtocol.ets', {
    './ResponsesTextProtocol': responsesProtocol,
  })
  const { ComicResponsesCallConfig, ComicResponsesProviderCore } = loadEts(
    'shared/src/main/ets/services/ComicResponsesPageAnalyzer.ets', {
      '../network/OpenAiEndpoint': endpoint,
      '../network/OpenAiResponsesRequest': responsesRequest,
      '../constants/EhConstants': { EhConstants: { USER_AGENT: 'fixture-agent' } },
      '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn() {} } },
      './ResponsesTextProtocol': responsesProtocol,
      './ComicResponsesProtocol': comicProtocol,
      '@kit.ArkTS': { util: { generateRandomUUID: () => 'fixture-session' } },
    })
  const requests = []
  let reply = { statusCode: 200, body: responsesBody('{"result":"sample"}') }
  const core = new ComicResponsesProviderCore({ async requestText(url, method, headers, body) {
    requests.push({ url, method, headers, body: JSON.parse(body) })
    return reply
  } })
  const config = new ComicResponsesCallConfig()
  config.baseUrl = 'http://127.0.0.1:18593/fixture/v1'
  config.model = 'fixture'
  config.reasoningEffort = 'medium'
  config.allowAnonymous = true
  assert.equal(await core.requestJson('text-only request', '', config), '{"result":"sample"}')
  assert.equal(await core.requestJson('image-assisted request', 'data:image/jpeg;base64,QUJD', config), '{"result":"sample"}')
  assert.equal(requests[0].url, config.baseUrl + '/responses')
  assert.equal(requests[0].body.max_output_tokens, undefined)
  assert.deepEqual(requests[0].body.reasoning, { effort: 'medium' })
  assert.equal(requests[0].body.input[0].content.length, 1)
  assert.equal(requests[1].body.input[0].content[1].type, 'input_image')
  config.chat = true
  reply = { statusCode: 200, body: JSON.stringify({
    choices: [{ finish_reason: 'length', message: { content: '{"result":"misleading-valid-json"}' } }],
  }) }
  await assert.rejects(core.requestJson('full-page request', 'data:image/jpeg;base64,QUJD', config), {
    stageCode: 'protocol', detailCode: 'output_budget',
  })
  assert.equal(requests.length, 3)
  assert.equal(requests[2].body.max_tokens, undefined)
  assert.equal(requests[2].body.reasoning_effort, 'medium')
  assert.equal(requests[2].url, config.baseUrl + '/chat/completions')
})

test('model trials keep one bounded request and classify an exhausted budget as inconclusive', async () => {
  const { LlmConnectionCheck } = loadEts('shared/src/main/ets/services/LlmConnectionCheck.ets', {
    '../constants/EhConstants': { EhConstants: { USER_AGENT: 'fixture-agent' } },
    '../model/LlmModelRoutes': routes,
    '../model/LlmProviderPresets': presets,
    '../model/LlmSourceProfile': profileMod,
    '../network/OpenAiEndpoint': endpoint,
    './LlmProbeTransport': { NetworkProbe: class {}, probeHttpError: () => '' },
    './LlmSourceProfileContract': { LlmSourceProfileContract: { canonicalText: value => value } },
    './ResponsesTextProtocol': responsesProtocol,
    '@kit.ArkTS': { util: { generateRandomUUID: () => 'fixture-session' } },
  })
  const source = new profileMod.LlmSourceConnection()
  source.profile.baseUrl = 'http://127.0.0.1:18593/fixture'
  source.profile.sourceType = profileMod.LLM_SOURCE_TYPE_OPENAI_COMPATIBLE
  source.profile.capabilities.responses = true
  const calls = []
  const transport = { async send(request) {
    calls.push(request)
    return { statusCode: 200, body: JSON.stringify({
      status: 'incomplete', incomplete_details: { reason: 'max_output_tokens' },
    }) }
  } }
  assert.equal(await new LlmConnectionCheck().run(source, 'fixture', transport), 'budget')
  assert.equal(calls.length, 1)
  assert.equal(JSON.parse(calls[0].body).max_output_tokens, 32)
  assert.match(calls[0].url, /\/responses$/)

  source.apiKey = 'fixture-key'
  source.profile.providerPresetId = 'glm-cn'
  source.profile.baseUrl = endpoint.GLM_CHAT_BASE_URL
  source.profile.capabilities.chatCompletions = true
  source.profile.capabilities.responses = false
  for (const [general, model, expected] of [
    [undefined, 'glm-5.4', 'https://open.bigmodel.cn/api/paas/v4/chat/completions'],
    [true, 'glm-5.4', 'https://open.bigmodel.cn/api/v1/responses'],
    [true, 'glm-unlisted', 'https://open.bigmodel.cn/api/paas/v4/chat/completions'],
  ]) {
    source.profile.glmGeneral = general
    const before = calls.length
    await new LlmConnectionCheck().run(source.copy(), model, transport)
    assert.equal(calls.length, before + 1)
    assert.equal(calls.at(-1).url, expected)
  }
  source.profile.providerPresetId = ''
  await new LlmConnectionCheck().run(source, 'glm-5.4', transport)
  assert.equal(calls.at(-1).url, 'https://open.bigmodel.cn/api/paas/v4/chat/completions')
})

function llmPersistenceFixture() {
  const values = new Map()
  const store = {
    getSync: (key, fallback) => values.get(key) ?? fallback,
    putSync: (key, value) => values.set(key, value),
    deleteSync: key => values.delete(key),
    flushSync() {},
    async flush() {},
  }
  const storage = {
    '@kit.ArkData': { preferences: { getPreferences: async () => store, getPreferencesSync: () => store } },
    '../constants/StorageKeys': {
      StorageKeys: {
        STORE_SETTINGS: 'settings', LLM_SOURCE_PROFILES: 'profiles', LLM_SOURCE_CHECK_HISTORY: 'checks',
        LLM_SOURCE_API_KEYS: 'api-keys', LLM_SOURCE_CODEX_OAUTH_TOKENS: 'codex-tokens',
      },
    },
  }
  const codec = loadEts('shared/src/main/ets/services/LlmSourceProfileCodec.ets', {
    '../model/LlmSourceProfile': profileMod,
    '../model/LlmProviderPresets': presets,
    './LlmSourceProfileContract': profileContract,
  })
  const providerModel = loadEts('shared/src/main/ets/model/ComicTranslationProvider.ets')
  const tokenCodec = loadEts('shared/src/main/ets/services/CodexOAuthTokenCodec.ets', {
    '../model/ComicTranslationProvider': providerModel,
  })
  const secrets = loadEts('shared/src/main/ets/services/LlmSourceSecretStore.ets', {
    ...storage,
    '../model/LlmSourceProfile': profileMod,
    './CodexOAuthTokenCodec': tokenCodec,
    './LlmSourceProfileContract': profileContract,
  })
  const state = {}
  const repository = loadEts('shared/src/main/ets/settings/LlmSourceProfileRepository.ets', {
    ...storage,
    '../model/LlmSourceProfile': profileMod,
    '../services/LlmSourceProfileCodec': codec,
    '../services/LlmSourceProfileContract': profileContract,
    '../services/LlmSourceSecretStore': secrets,
    '../state/LlmSourceProfilesState': { connectLlmSourceProfiles: () => state },
  }).LlmSourceProfileRepository
  return { storage, values, state, codec, repository, secrets: secrets.LlmSourceSecretStore, providerModel }
}

test('GLM route persists per connection, keeps account checks, and rejects stale saves', async () => {
  const { storage, values, state, codec, repository, secrets } = llmPersistenceFixture()
  const history = loadEts('shared/src/main/ets/services/LlmCheckHistory.ets', {
    ...storage,
    '../model/LlmModelRoutes': routes,
    './LlmQuotaCache': { LlmQuotaCache: { identity: connection => connection.apiKey } },
  }).LlmCheckHistory
  const connection = new profileMod.LlmSourceConnection()
  connection.profile.sourceProfileId = 'glm-fixture'
  connection.profile.displayName = 'GLM fixture'
  connection.profile.baseUrl = endpoint.GLM_CHAT_BASE_URL
  connection.profile.providerPresetId = 'glm-cn'
  connection.profile.capabilities.chatCompletions = true
  connection.profile.capabilities.imageInput = true
  connection.profile.capabilities.modelCatalog = true
  connection.apiKey = 'fixture-account'
  const legacy = await repository.upsert({}, connection.profile, connection.apiKey, null)
  assert.equal(codec.LlmSourceProfileCodec.decode(values.get('profiles'))[0].glmGeneral, undefined)
  connection.profile = legacy.copy()
  history.save({}, connection, ['', 'glm-5.4', 'glm-unlisted'].map(model => ({
    model, result: 'verified', at: 12345, elapsed: 21,
  })))
  connection.profile.glmGeneral = true
  const saved = await repository.upsert({}, connection.profile, connection.apiKey, legacy.updatedAt)
  legacy.displayName = 'Stale name'
  await assert.rejects(repository.upsert({}, legacy, 'stale-key', legacy.updatedAt), /llm_source_edit_conflict/)
  await assert.rejects(repository.remove({}, legacy.sourceProfileId, legacy.updatedAt), /llm_source_edit_conflict/)
  assert.equal(await secrets.readApiKey({}, saved.sourceProfileId), connection.apiKey)
  connection.profile = codec.LlmSourceProfileCodec.decode(values.get('profiles'))[0]
  assert.equal(connection.profile.glmGeneral, true)
  assert.deepEqual(Array.from(history.read({}, connection), receipt => receipt.model), ['', 'glm-unlisted'])

  const binding = new profileMod.LlmConsumerBinding()
  binding.sourceProfileId = saved.sourceProfileId
  binding.modelId = 'glm-5.4'
  const { LlmSourceRuntimeResolver } = loadEts('shared/src/main/ets/services/LlmSourceRuntimeResolver.ets', {
    '../model/LlmSourceProfile': profileMod,
    '../model/LlmModelRoutes': routes,
    '../settings/LlmSourceProfileRepository': { LlmSourceProfileRepository: {
      currentProfiles: () => state.profiles,
      currentBinding: consumerId => {
        const selected = binding.copy()
        selected.consumerId = consumerId
        return selected
      },
      resolve: repository.resolve,
    } },
    './LlmSourceSecretStore': { LlmSourceSecretStore: { readApiKey: async () => connection.apiKey } },
  })
  const comment = await LlmSourceRuntimeResolver.resolveComment({})
  const manga = await LlmSourceRuntimeResolver.resolveManga({}, false)
  assert.equal(comment.generationApi, 'responses')
  assert.equal(comment.baseUrl, 'https://open.bigmodel.cn/api/v1')
  assert.equal(manga.baseUrl, comment.baseUrl)
  const catalog = await LlmSourceRuntimeResolver.resolveCatalogSource({}, saved.sourceProfileId)
  assert.equal(catalog.baseUrl, 'https://open.bigmodel.cn/api/paas/v4')
})

test('renaming a Codex source keeps refreshed credentials and logout rejects a late refresh', async () => {
  const { repository, secrets, providerModel } = llmPersistenceFixture()
  const draft = new profileMod.LlmSourceProfile()
  draft.sourceProfileId = 'codex-fixture'
  draft.sourceType = profileMod.LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL
  draft.displayName = 'Codex fixture'
  draft.capabilities.responses = true
  const original = new providerModel.CodexOAuthTokenSet()
  original.accessToken = 'fixture-access'
  original.refreshToken = 'fixture-refresh'
  draft.accountIdentityHash = 'a'.repeat(64)
  const loggedIn = await repository.upsert({}, draft, undefined, null, original)
  const rotated = original.copy()
  rotated.refreshToken = 'fixture-rotated'
  await secrets.saveCodexTokens({}, draft.sourceProfileId, rotated, original.refreshToken)

  loggedIn.displayName = 'Renamed Codex'
  const renamed = await repository.upsert({}, loggedIn, undefined, loggedIn.updatedAt)
  assert.equal(renamed.sourceRevision, loggedIn.sourceRevision)
  assert.equal((await secrets.readCodexTokens({}, draft.sourceProfileId)).refreshToken, rotated.refreshToken)
  const loggedInAgain = await repository.upsert({}, renamed, undefined, renamed.updatedAt, rotated)
  assert.equal(loggedInAgain.sourceRevision, renamed.sourceRevision + 1)
  loggedInAgain.accountIdentityHash = ''
  await repository.upsert({}, loggedInAgain, undefined, loggedInAgain.updatedAt, null)
  await assert.rejects(
    secrets.saveCodexTokens({}, draft.sourceProfileId, original, rotated.refreshToken),
    /LLM source credentials changed/,
  )
  assert.equal(await secrets.readCodexTokens({}, draft.sourceProfileId), null)
})

test('experimental Codex text keeps its OAuth refresh and stream envelope without switching APIs', async () => {
  const requests = []
  const refreshed = []
  const { ExperimentalCodexResponsesTextService } = loadEts(
    'shared/src/main/ets/services/ExperimentalCodexResponsesTextService.ets', {
      './ResponsesTextProtocol': responsesProtocol,
      './ExperimentalCodexOAuthService': { ExperimentalCodexOAuthService: {
        async usableSourceTokens(_context, _source, refresh = false) {
          refreshed.push(refresh)
          return { accountId: 'fixture-account', accessToken: refresh ? 'fixture-new' : 'fixture-old' }
        },
      } },
    })
  const transport = { async requestText(url, method, headers, body) {
    requests.push({ url, method, headers, body: JSON.parse(body) })
    if (requests.length === 1) return { statusCode: 401, body: '' }
    return { statusCode: 200, body: streamPayload({
      type: 'response.completed', response: JSON.parse(responsesBody('Codex 测试译文')),
    }) }
  } }
  assert.equal(await ExperimentalCodexResponsesTextService.generate(
    {}, 'fixture-codex', 'fixture-model', 'fixture prompt', 'fixture text', 'low', transport,
  ), 'Codex 测试译文')
  assert.deepEqual(refreshed, [false, true])
  assert.ok(requests.every(request => request.url.endsWith('/backend-api/codex/responses')))
  assert.equal(requests[1].headers['ChatGPT-Account-ID'], 'fixture-account')
  assert.equal(requests[1].body.stream, true)
  assert.equal(requests[1].body.max_output_tokens, undefined)
  assert.deepEqual(requests[1].body.reasoning, { effort: 'low' })
})
