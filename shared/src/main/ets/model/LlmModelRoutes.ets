import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import type { LlmSourceProfile } from './LlmSourceProfile'
import { useResponses } from '../network/OpenAiEndpoint'
import { StorageKeys } from '../constants/StorageKeys'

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
interface SavedHints { updated: number; hints: RouteHint[] }
type SavedRoutes = Record<string, SavedHints>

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
  }

  static copyBinding(profile: LlmSourceProfile, copy: LlmSourceProfile): void {
    const key = LlmModelRoutes.custom.get(profile)
    if (key) LlmModelRoutes.custom.set(copy, key)
  }

  static scope(profile: LlmSourceProfile): string {
    return profile.providerPresetId || LlmModelRoutes.custom.get(profile) || ''
  }

  // Only retain restrictions for models the user saved in a configuration.
  // Restored hints cannot grant capabilities or replace a fresh catalog.
  static selected(profile: LlmSourceProfile, models: string[]): RouteHint[] {
    const scope = LlmModelRoutes.custom.get(profile)
    if (!scope) return []
    const table = LlmModelRoutes.tables.get(scope)
    if (!table) return []
    const result: RouteHint[] = []
    table.forEach((hint: RouteHint) => {
      if (models.includes(hint.id)) result.push(hint)
    })
    return result
  }

  static restoreSelected(profile: LlmSourceProfile, models: string[], hints?: RouteHint[]): void {
    const scope = LlmModelRoutes.custom.get(profile)
    if (!scope || LlmModelRoutes.tables.has(scope) || !Array.isArray(hints) || hints.length > models.length) return
    const saved = hints.filter((hint: RouteHint): boolean => !!hint && models.includes(hint.id) &&
      ['', 'chat', 'responses', 'unsupported'].includes(hint.api) && typeof hint.textOnly === 'boolean')
    if (saved.length) LlmModelRoutes.install(scope, saved)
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
    const hint = LlmModelRoutes.tables.get(LlmModelRoutes.scope(p))?.get(model)
    if (hint?.api === 'unsupported') return ''
    if (hint?.api !== 'chat' && useResponses(p.baseUrl, p.capabilities.responses)) return 'responses'
    if (hint?.api === 'responses' || /\/responses\/*$/.test(p.baseUrl.split('?')[0])) return ''
    return p.capabilities.chatCompletions ? 'chat' : ''
  }

  static acceptsImage(p: LlmSourceProfile, model: string): boolean {
    if (!p.capabilities.imageInput) return false
    if (p.providerPresetId === 'deepseek' && model === 'deepseek-v4-pro') return false
    return !LlmModelRoutes.tables.get(LlmModelRoutes.scope(p))?.get(model)?.textOnly
  }
}
