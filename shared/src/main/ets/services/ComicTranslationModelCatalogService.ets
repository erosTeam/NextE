import { common } from '@kit.AbilityKit'
import { EhConstants } from '../constants/EhConstants'
import { CodexOAuthTokenSet } from '../model/ComicTranslationProvider'
import { LlmModelRoutes, LlmRouteEntry } from '../model/LlmModelRoutes'
import {
  LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL,
  LlmSourceConnection,
  LlmSourceProfile,
} from '../model/LlmSourceProfile'
import { AxiosHttpClient, AxiosTextResponse } from '../network/AxiosHttpClient'
import { resolveOpenAiEndpoint } from '../network/OpenAiEndpoint'
import { ExperimentalCodexOAuthService } from './ExperimentalCodexOAuthService'
import { LlmSourceRuntimeConfig, LlmSourceRuntimeResolver } from './LlmSourceRuntimeResolver'

const CODEX_MODELS_URL: string =
  'https://chatgpt.com/backend-api/codex/models?client_version=1.0.0'
const MODEL_CATALOG_CONNECT_TIMEOUT_MS: number = 15000
const MODEL_CATALOG_READ_TIMEOUT_MS: number = 20000
const MODEL_CATALOG_MAX_BODY_CHARS: number = 2 * 1024 * 1024
// Some gateways already return nearly 500 entries. Keep the payload cap as well.
const MODEL_CATALOG_MAX_ENTRIES: number = 2048
const MODEL_IDENTIFIER_MAX_CHARS: number = 160

class ApiModelsEnvelope {
  data: LlmRouteEntry[] = []
}

class CodexModelEntry {
  slug: string = ''
  supported_in_api: boolean | null = null
  visibility: string = ''
  priority: number | string | null = null
}

class CodexModelsEnvelope {
  models: CodexModelEntry[] = []
}

class RankedModel {
  id: string = ''
  priority: number = 10000
}

export interface ComicModelCatalogHttpTransport {
  requestText(
    url: string,
    method: string,
    headers: Record<string, string>,
    body: string,
    connectTimeoutMs: number,
    readTimeoutMs: number,
  ): Promise<AxiosTextResponse>
}

export class DefaultComicModelCatalogHttpTransport implements ComicModelCatalogHttpTransport {
  requestText(
    url: string,
    method: string,
    headers: Record<string, string>,
    body: string,
    connectTimeoutMs: number,
    readTimeoutMs: number,
  ): Promise<AxiosTextResponse> {
    return AxiosHttpClient.requestText(
      url,
      method,
      headers,
      body,
      connectTimeoutMs,
      readTimeoutMs,
      MODEL_CATALOG_MAX_BODY_CHARS,
    )
  }
}

/** Queries each provider's account-scoped model catalog without inventing a shared static allowlist. */
export class ComicTranslationModelCatalogService {
  static async fetchConfigured(
    context: common.UIAbilityContext,
    transport: ComicModelCatalogHttpTransport = new DefaultComicModelCatalogHttpTransport(),
  ): Promise<string[]> {
    const runtime: LlmSourceRuntimeConfig = await LlmSourceRuntimeResolver.resolveManga(context)
    return ComicTranslationModelCatalogService.fetchRuntime(context, runtime, transport)
  }

  static async fetchSource(
    context: common.UIAbilityContext,
    sourceProfileId: string,
    transport: ComicModelCatalogHttpTransport = new DefaultComicModelCatalogHttpTransport(),
  ): Promise<string[]> {
    const runtime: LlmSourceRuntimeConfig = await LlmSourceRuntimeResolver.resolveCatalogSource(
      context,
      sourceProfileId,
    )
    return ComicTranslationModelCatalogService.fetchRuntime(context, runtime, transport)
  }

  private static fetchRuntime(
    context: common.UIAbilityContext,
    runtime: LlmSourceRuntimeConfig,
    transport: ComicModelCatalogHttpTransport,
  ): Promise<string[]> {
    if (runtime.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL) {
      return ComicTranslationModelCatalogService.fetchCodex(
        context,
        runtime.sourceProfileId,
        transport,
      )
    }
    return ComicTranslationModelCatalogService.fetchApi(
      runtime.baseUrl,
      runtime.apiKey,
      LlmModelRoutes.scope(LlmSourceRuntimeResolver.profile(runtime.sourceProfileId)),
      transport,
      context,
    )
  }

  static fetchDraftApi(
    connection: LlmSourceConnection,
    transport: ComicModelCatalogHttpTransport = new DefaultComicModelCatalogHttpTransport(),
    context?: common.Context,
  ): Promise<string[]> {
    const profile: LlmSourceProfile = connection.profile
    return ComicTranslationModelCatalogService.fetchApi(
      profile.baseUrl,
      connection.apiKey,
      LlmModelRoutes.scope(profile),
      transport,
      context,
    )
  }

  static parseApiModels(
    rawText: string,
    preset: string = '',
    context?: common.Context,
  ): string[] {
    ComicTranslationModelCatalogService.requireBoundedBody(rawText)
    const envelope: ApiModelsEnvelope = JSON.parse(rawText) as ApiModelsEnvelope
    if (!Array.isArray(envelope.data)) {
      throw new Error('Model catalog returned no data array')
    }
    ComicTranslationModelCatalogService.requireBoundedEntries(envelope.data.length)
    const models: string[] = []
    const seen: Set<string> = new Set<string>()
    for (let index: number = 0; index < envelope.data.length; index++) {
      const item: LlmRouteEntry | null = envelope.data[index]
      const id: string = item === null
        ? ''
        : ComicTranslationModelCatalogService.normalizeModelId(item.id)
      if (id.length > 0 && !seen.has(id)) {
        seen.add(id)
        models.push(id)
      }
    }
    if (preset.length > 0) {
      LlmModelRoutes.observe(preset, envelope.data, context)
    }
    models.sort()
    return models
  }

  static parseCodexModels(rawText: string): string[] {
    ComicTranslationModelCatalogService.requireBoundedBody(rawText)
    const envelope: CodexModelsEnvelope = JSON.parse(rawText) as CodexModelsEnvelope
    if (!Array.isArray(envelope.models)) {
      throw new Error('Codex model catalog returned no models array')
    }
    ComicTranslationModelCatalogService.requireBoundedEntries(envelope.models.length)
    const ranked: RankedModel[] = []
    for (let index: number = 0; index < envelope.models.length; index++) {
      const item: CodexModelEntry | null = envelope.models[index]
      if (item === null) {
        continue
      }
      const slug: string = ComicTranslationModelCatalogService.normalizeModelId(item.slug)
      const visibility: string = typeof item.visibility === 'string'
        ? item.visibility.trim().toLowerCase()
        : ''
      if (slug.length === 0 || item.supported_in_api === false ||
        visibility === 'hide' || visibility === 'hidden') {
        continue
      }
      if (ComicTranslationModelCatalogService.containsRanked(ranked, slug)) {
        continue
      }
      const model: RankedModel = new RankedModel()
      model.id = slug
      model.priority = ComicTranslationModelCatalogService.safePriority(item.priority)
      ranked.push(model)
    }
    ranked.sort((left: RankedModel, right: RankedModel): number => {
      if (left.priority !== right.priority) {
        return left.priority - right.priority
      }
      return left.id.localeCompare(right.id)
    })
    const models: string[] = []
    for (let index: number = 0; index < ranked.length; index++) {
      models.push(ranked[index].id)
    }
    return models
  }

  static async fetchApi(
    baseUrl: string,
    apiKey: string,
    scope: string,
    transport: ComicModelCatalogHttpTransport,
    context?: common.Context,
  ): Promise<string[]> {
    // Public catalogs can reject an empty Bearer header as invalid credentials.
    const headers: Record<string, string> = {
      'User-Agent': EhConstants.USER_AGENT,
      'Accept': 'application/json',
    }
    if (apiKey.trim().length > 0) {
      headers['Authorization'] = 'Bearer ' + apiKey.trim()
    }
    const response: AxiosTextResponse = await transport.requestText(
      resolveOpenAiEndpoint(baseUrl, '/models'),
      'GET',
      headers,
      '',
      MODEL_CATALOG_CONNECT_TIMEOUT_MS,
      MODEL_CATALOG_READ_TIMEOUT_MS,
    )
    if (response.statusCode !== 200) {
      throw new Error('OpenAI model catalog failed (HTTP ' + response.statusCode + ')')
    }
    return ComicTranslationModelCatalogService.parseApiModels(response.body, scope, context)
  }

  private static async fetchCodex(
    context: common.UIAbilityContext,
    sourceProfileId: string,
    transport: ComicModelCatalogHttpTransport,
  ): Promise<string[]> {
    let tokens: CodexOAuthTokenSet = await ExperimentalCodexOAuthService.usableSourceTokens(
      context,
      sourceProfileId,
    )
    let response: AxiosTextResponse = await ComicTranslationModelCatalogService.requestCodex(
      tokens,
      transport,
    )
    if (response.statusCode === 401) {
      tokens = await ExperimentalCodexOAuthService.usableSourceTokens(
        context,
        sourceProfileId,
        true,
      )
      response = await ComicTranslationModelCatalogService.requestCodex(tokens, transport)
    }
    if (response.statusCode !== 200) {
      throw new Error('Codex model catalog failed (HTTP ' + response.statusCode + ')')
    }
    return ComicTranslationModelCatalogService.parseCodexModels(response.body)
  }

  private static requestCodex(
    tokens: CodexOAuthTokenSet,
    transport: ComicModelCatalogHttpTransport,
  ): Promise<AxiosTextResponse> {
    const headers: Record<string, string> = {
      'User-Agent': 'codex_cli_rs/0.0.0 (NextE experimental)',
      'Accept': 'application/json',
      'Authorization': 'Bearer ' + tokens.accessToken,
      'originator': 'codex_cli_rs',
    }
    if (tokens.accountId.length > 0) {
      headers['ChatGPT-Account-ID'] = tokens.accountId
    }
    return transport.requestText(
      CODEX_MODELS_URL,
      'GET',
      headers,
      '',
      MODEL_CATALOG_CONNECT_TIMEOUT_MS,
      MODEL_CATALOG_READ_TIMEOUT_MS,
    )
  }

  private static requireBoundedBody(rawText: string): void {
    if (rawText.length === 0 || rawText.length > MODEL_CATALOG_MAX_BODY_CHARS) {
      throw new Error('Model catalog response size is invalid')
    }
  }

  private static requireBoundedEntries(entryCount: number): void {
    if (entryCount > MODEL_CATALOG_MAX_ENTRIES) {
      throw new Error('Model catalog entry count is invalid')
    }
  }

  private static normalizeModelId(value: string | null | undefined): string {
    if (typeof value !== 'string') {
      return ''
    }
    const normalized: string = value.trim()
    if (normalized.length === 0 || normalized.length > MODEL_IDENTIFIER_MAX_CHARS) {
      return ''
    }
    for (let index: number = 0; index < normalized.length; index++) {
      const code: number = normalized.charCodeAt(index)
      if (code <= 31 || code === 127) {
        return ''
      }
    }
    return normalized
  }

  private static containsRanked(models: RankedModel[], id: string): boolean {
    for (let index: number = 0; index < models.length; index++) {
      if (models[index].id === id) {
        return true
      }
    }
    return false
  }

  private static safePriority(value: number | string | null): number {
    const parsed: number = typeof value === 'number' ? value : Number(value)
    return Number.isFinite(parsed) ? Math.floor(parsed) : 10000
  }
}
