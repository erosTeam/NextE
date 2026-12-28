import { common } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { preferences } from '@kit.ArkData'
import type { LlmSourceProfile } from './LlmSourceProfile'
import {
  GLM_CHAT_BASE_URL, GLM_RESPONSES_BASE_URL, configuredOpenAiOperation, useResponses,
} from '../network/OpenAiEndpoint'
import { StorageKeys } from '../constants/StorageKeys'
import { sha256Hex } from '../utils/Sha256'

interface Modalities { input?: string[]; input_modalities?: string[]; output_modalities?: string[] }
export interface LlmRouteEntry {
  id: string
  supported_endpoints?: string[]
  endpoints?: string[]
  api?: Record<string, Object>
  modalities?: Modalities
  architecture?: Modalities
}
export type RouteEntry = LlmRouteEntry
export interface RouteHint { id: string; api: string; textOnly: boolean }
export interface LlmGenerationRoute { api: string; baseUrl: string }
interface SavedHints { updated: number; hints: RouteHint[] }
type SavedRoutes = Record<string, SavedHints>
type SelectedRoutes = Record<string, RouteHint[]>

// Exact model IDs from Koma 15a276c6b. Catalog and credential checks still use the saved endpoint.
const GLM_GENERAL_MODELS: string[] = [
  'glm-4.5', 'glm-4.5-air', 'glm-4.5-flash', 'glm-4.5v', 'glm-4.6', 'glm-4.6v',
  'glm-4.6v-flash', 'glm-4.6v-flashx', 'glm-4.7', 'glm-4.7-flash', 'glm-4.7-flashx',
  'glm-5', 'glm-5-turbo', 'glm-5.1', 'glm-5.2', 'glm-5.3', 'glm-5.3-flash',
  'glm-5.3-flashx', 'glm-5.3-flashx-legal', 'glm-5.4', 'glm-5v-turbo',
]

// A gateway may advertise Responses for one model and only Chat for another.
// Only consume the protocol names, never a base URL supplied by a catalog.
// These are public preset catalogs. Keys, custom endpoints and user switches
// are not part of this cache, and no discovery request is made at startup.
export class LlmModelRoutes {
  private static readonly presets: string[] = ['command-code', 'opencode-go', 'openrouter']
  private static readonly tables: Map<string, Map<string, RouteHint>> = new Map()
  private static initialized: boolean = false
  // A custom gateway may advertise per-model capabilities. Scope those to
  // this exact connection in memory only. Never adopt a preset by hostname.
  private static readonly custom: WeakMap<LlmSourceProfile, string> = new WeakMap()

  static bind(profile: LlmSourceProfile, identity: string): void {
    if (!profile.providerPresetId && identity) LlmModelRoutes.custom.set(profile, 'custom:' + identity)
    else LlmModelRoutes.custom.delete(profile)
    LlmModelRoutes.restored.delete(profile)
  }

  static bindConnection(profile: LlmSourceProfile, apiKey: string): void {
    if (profile.providerPresetId || !profile.baseUrl || !profile.capabilities.modelCatalog) {
      LlmModelRoutes.bind(profile, '')
      return
    }
    // Match the editor's saved endpoint form. Different URLs or credentials must never share hints.
    const identity: string = sha256Hex(new util.TextEncoder().encodeInto(JSON.stringify([
      profile.sourceProfileId, profile.baseUrl.trim().replace(/\/+$/, ''), apiKey.trim(),
    ])))
    LlmModelRoutes.bind(profile, identity)
  }

  static copyBinding(profile: LlmSourceProfile, copy: LlmSourceProfile): void {
    const key = LlmModelRoutes.custom.get(profile)
    if (key) LlmModelRoutes.custom.set(copy, key)
    const hint: RouteHint | undefined = LlmModelRoutes.restored.get(profile)
    if (hint) LlmModelRoutes.restored.set(copy, hint)
  }

  static scope(profile: LlmSourceProfile): string {
    return profile.providerPresetId || LlmModelRoutes.custom.get(profile) || ''
  }

  // Only the selected model's observed restriction may be stored locally with its connection scope.
  // A catalog obtained with a different endpoint or key must neither provide nor overwrite it.
  static rememberSelected(store: preferences.Preferences, profile: LlmSourceProfile, id: string): void {
    const scope: string | undefined = LlmModelRoutes.custom.get(profile)
    if (!scope) return
    const table: Map<string, RouteHint> | undefined = LlmModelRoutes.tables.get(scope)
    if (table === undefined) return
    const hint: RouteHint | undefined = table.get(id)
    const saved: SelectedRoutes = LlmModelRoutes.readSelected(store)
    const hints: RouteHint[] = (saved[scope] ?? []).filter((item: RouteHint): boolean => item.id !== id)
    const recent: SelectedRoutes = {}
    const keys: string[] = Object.keys(saved).filter((key: string): boolean => key !== scope)
    for (const key of keys.slice(-31)) {
      recent[key] = saved[key]
    }
    if (hint) hints.push(hint)
    if (hints.length > 0) recent[scope] = hints.slice(-32)
    store.putSync(StorageKeys.LLM_SELECTED_MODEL_ROUTES_CACHE, JSON.stringify(recent))
  }

  static restoreSelected(context: common.Context, profile: LlmSourceProfile, id: string): void {
    const scope: string | undefined = LlmModelRoutes.custom.get(profile)
    if (!scope || !id || LlmModelRoutes.tables.has(scope)) return
    try {
      const store: preferences.Preferences = preferences.getPreferencesSync(
        context, { name: StorageKeys.STORE_SETTINGS },
      )
      const hints: RouteHint[] = LlmModelRoutes.readSelected(store)[scope] ?? []
      const hint: RouteHint | undefined = hints.find((item: RouteHint): boolean => item.id === id)
      if (hint) LlmModelRoutes.restored.set(profile, hint)
    } catch (_) { /* A future discovery can restore the hint. */ }
  }

  private static readonly restored: WeakMap<LlmSourceProfile, RouteHint> = new WeakMap()

  private static readSelected(store: preferences.Preferences): SelectedRoutes {
    try {
      const raw: string = store.getSync(StorageKeys.LLM_SELECTED_MODEL_ROUTES_CACHE, '') as string
      if (!raw || raw.length > 524288) return {}
      const data: SelectedRoutes = JSON.parse(raw) as SelectedRoutes
      const valid: SelectedRoutes = {}
      for (const scope of Object.keys(data).slice(-32)) {
        const hints: RouteHint[] = data[scope]
        if (!/^custom:[0-9a-f]{64}$/.test(scope) || !Array.isArray(hints) || hints.length > 32) continue
        valid[scope] = hints.filter((hint: RouteHint): boolean => !!hint && typeof hint.id === 'string' &&
          hint.id.length <= 160 && ['', 'chat', 'responses', 'unsupported'].includes(hint.api) &&
          typeof hint.textOnly === 'boolean')
      }
      return valid
    } catch (_) {
      return {}
    }
  }

  private static hint(profile: LlmSourceProfile, model: string): RouteHint | undefined {
    const table: Map<string, RouteHint> | undefined = LlmModelRoutes.tables.get(LlmModelRoutes.scope(profile))
    if (table !== undefined) return table.get(model)
    const restored: RouteHint | undefined = LlmModelRoutes.restored.get(profile)
    return restored?.id === model ? restored : undefined
  }

  private static install(preset: string, hints: RouteHint[]): void {
    const map = new Map<string, RouteHint>()
    for (const hint of hints) map.set(hint.id, hint)
    if (preset.startsWith('custom:') && LlmModelRoutes.tables.size >= 32) {
      let oldest: string = ''
      LlmModelRoutes.tables.forEach((_value: Map<string, RouteHint>, key: string) => {
        if (!oldest && key.startsWith('custom:')) oldest = key
      })
      if (oldest) LlmModelRoutes.tables.delete(oldest)
    }
    LlmModelRoutes.tables.set(preset, map)
  }

  static restore(context: common.Context): void {
    if (LlmModelRoutes.initialized) return
    LlmModelRoutes.initialized = true
    try {
      const store = preferences.getPreferencesSync(context, { name: StorageKeys.STORE_SETTINGS })
      const raw = store.getSync(StorageKeys.LLM_PUBLIC_MODEL_ROUTES_CACHE, '') as string
      if (!raw || raw.length > 131072) return
      const data = JSON.parse(raw) as SavedRoutes
      const now = Date.now()
      for (const preset of LlmModelRoutes.presets) {
        if (LlmModelRoutes.tables.has(preset)) continue
        const saved: SavedHints | undefined = data[preset]
        if (saved && Number.isFinite(saved.updated) && now - saved.updated < 7 * 86400000 &&
          Array.isArray(saved.hints) && saved.hints.length <= 2048) {
          LlmModelRoutes.install(preset, saved.hints)
        }
      }
    } catch (_) { /* Discovery can rebuild this cache. */ }
  }

  static observe(preset: string, entries: LlmRouteEntry[], context?: common.Context): void {
    const custom = preset.startsWith('custom:')
    if (!custom && !LlmModelRoutes.presets.includes(preset)) return
    const hints: RouteHint[] = []
    for (const item of entries) {
      if (!item || typeof item.id !== 'string' || !item.id || item.id.length > 160) continue
      let api = ''
      const endpoints = item.supported_endpoints ?? item.endpoints
      if ((custom || preset === 'command-code' || preset === 'openrouter') && Array.isArray(endpoints)) {
        // Read only declared operation names, never use returned URLs for requests.
        const responses = endpoints.some((v: string) => typeof v === 'string' && v.endsWith('/responses'))
        const chat = endpoints.some((v: string) => typeof v === 'string' && v.endsWith('/chat/completions'))
        if (responses || chat) api = responses && chat ? '' : (responses ? 'responses' : 'chat')
        else if (!custom || endpoints.some((v: string) => typeof v === 'string' &&
          /\/(batches|messages|embeddings|images|videos)$/.test(v))) api = 'unsupported'
      } else if (preset === 'opencode-go' && item.api) {
        api = item.api['responses'] ? 'responses' : (item.api['chat-completions'] ? 'chat' : 'unsupported')
      }
      const inputs = item.modalities?.input ?? item.architecture?.input_modalities
      const outputs = item.architecture?.output_modalities
      if (Array.isArray(outputs) && !outputs.includes('text')) api = 'unsupported'
      const textOnly = Array.isArray(inputs) && !inputs.some((x: string): boolean =>
        typeof x === 'string' && (x === 'image' || x.startsWith('image/')))
      if (api || textOnly) hints.push({ id: item.id.trim(), api: api, textOnly: textOnly })
    }
    LlmModelRoutes.install(preset, hints)
    if (custom || !context) return
    try {
      const store = preferences.getPreferencesSync(context, { name: StorageKeys.STORE_SETTINGS })
      let data: SavedRoutes = {}
      try {
        const raw = store.getSync(StorageKeys.LLM_PUBLIC_MODEL_ROUTES_CACHE, '') as string
        if (raw) data = JSON.parse(raw) as SavedRoutes
      } catch (_) { data = {} }
      data[preset] = { updated: Date.now(), hints: hints }
      store.putSync(StorageKeys.LLM_PUBLIC_MODEL_ROUTES_CACHE, JSON.stringify(data))
      void store.flush().catch(() => {})
    } catch (_) { /* The current session still has the validated catalog. */ }
  }

  static api(p: LlmSourceProfile, model: string): string {
    return LlmModelRoutes.generation(p, model).api
  }

  static generation(p: LlmSourceProfile, model: string): LlmGenerationRoute {
    if (p.glmGeneral === true && p.providerPresetId === 'glm-cn' &&
      p.baseUrl === GLM_CHAT_BASE_URL && GLM_GENERAL_MODELS.includes(model)) {
      return { api: 'responses', baseUrl: GLM_RESPONSES_BASE_URL }
    }
    return { api: LlmModelRoutes.configuredApi(p, model), baseUrl: p.baseUrl }
  }

  private static configuredApi(p: LlmSourceProfile, model: string): string {
    const hint = LlmModelRoutes.hint(p, model)
    if (hint?.api === 'unsupported') return ''
    const endpoint = configuredOpenAiOperation(p.baseUrl)
    if (endpoint === '/models') return ''
    if (hint?.api !== 'chat' && useResponses(p.baseUrl, p.capabilities.responses)) {
      return 'responses'
    }
    if (hint?.api === 'responses' || endpoint === '/responses') return ''
    return p.capabilities.chatCompletions ? 'chat' : ''
  }

  static acceptsImage(p: LlmSourceProfile, model: string): boolean {
    if (!p.capabilities.imageInput) return false
    if (p.providerPresetId === 'deepseek' && model === 'deepseek-v4-pro') return false
    return !LlmModelRoutes.hint(p, model)?.textOnly
  }
}
