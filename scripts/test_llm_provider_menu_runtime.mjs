import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import vm from 'node:vm'
import { createRequire } from 'node:module'

const require = createRequire(import.meta.url)
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')

function loadEts(relPath, mocks = {}) {
  const src = fs.readFileSync(new URL(`../${relPath}`, import.meta.url), 'utf8')
  const transpiled = ts.transpileModule(src, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2020,
    },
  }).outputText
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

  assert.equal(routes.LlmModelRoutes.api(p, 'chat-only'), 'chat')
  assert.equal(routes.LlmModelRoutes.acceptsImage(p, 'chat-only'), false)
  assert.equal(profileMod.supportsCommentTranslation(p, 'chat-only'), true)
  assert.equal(profileMod.supportsCommentTranslation(p, 'resp-vision'), false)
  assert.equal(profileMod.supportsMangaTranslation(p, true, 'chat-only'), false)
  assert.equal(profileMod.supportsMangaTranslation(p, false, 'chat-only'), true)
  assert.equal(profileMod.supportsMangaTranslation(p, true, 'resp-vision'), true)
  assert.equal(routes.LlmModelRoutes.api(p, 'embed-only'), '')

  p.disabledModelIds = ['resp-vision']
  assert.equal(p.modelDisabled('resp-vision'), true)
  assert.equal(profileMod.supportsMangaTranslation(p, true, 'resp-vision'), false)

  const ds = new profileMod.LlmSourceProfile()
  ds.providerPresetId = 'deepseek'
  ds.capabilities.imageInput = true
  assert.equal(routes.LlmModelRoutes.acceptsImage(ds, 'deepseek-v4-pro'), false)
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
