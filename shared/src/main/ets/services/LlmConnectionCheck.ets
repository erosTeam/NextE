import { util } from '@kit.ArkTS'
import { EhConstants } from '../constants/EhConstants'
import { LlmGenerationRoute, LlmModelRoutes } from '../model/LlmModelRoutes'
import { findLlmProviderPreset, LlmProviderPreset } from '../model/LlmProviderPresets'
import { LLM_SOURCE_TYPE_OPENAI_COMPATIBLE, LlmSourceConnection } from '../model/LlmSourceProfile'
import { applyOpenAiSessionHeader, resolveOpenAiEndpoint } from '../network/OpenAiEndpoint'
import { NetworkProbe, ProbeResponse, ProbeTransport, probeHttpError } from './LlmProbeTransport'
import { AccountStatus, accountError, credentialPath, parseQuota } from './LlmQuota'
import { LlmSourceProfileContract, MAX_LLM_MODEL_ID_CHARS } from './LlmSourceProfileContract'
import { ChatCompletionsTextProtocol, OpenAiTextOutputError, ResponsesTextProtocol } from './ResponsesTextProtocol'

interface Message {
  role: string
  content: string
}

interface GeminiModel {
  name?: string
}

interface Envelope extends AccountStatus {
  is_available?: boolean
  data?: Object
  models?: GeminiModel[]
}

interface KeyInfo {
  label?: string
  usage?: number
  disabled?: boolean
  limit_remaining?: number | null
}

interface Model {
  id?: string
}

interface GoogleErrorDetail {
  reason?: string
}

interface GoogleError {
  details?: GoogleErrorDetail[]
}

interface ChatProbe {
  model: string
  messages: Message[]
  max_tokens: number
}

interface ResponsesProbe {
  model: string
  input: string
  store: boolean
  max_output_tokens: number
}

// Only explicit, one-shot model tests send a POST. A public catalog proves
// reachability, never key validity. No provider response or credential is logged.
export class LlmConnectionCheck {
  private network: NetworkProbe = new NetworkProbe()
  private cancelled: boolean = false

  cancel(): void {
    this.cancelled = true
    this.network.cancel()
  }

  async run(
    source: LlmSourceConnection,
    model: string = '',
    transport: ProbeTransport = this.network,
  ): Promise<string> {
    const p = source.profile
    const preset: LlmProviderPreset | undefined = findLlmProviderPreset(p.providerPresetId)
    if (p.sourceType !== LLM_SOURCE_TYPE_OPENAI_COMPATIBLE ||
      (p.providerPresetId.length > 0 && preset?.baseUrl !== p.baseUrl) ||
      /[\r\n\u0000]/.test(source.apiKey)) {
      return 'invalid'
    }
    try {
      resolveOpenAiEndpoint(p.baseUrl, '/models')
    } catch (_) {
      return 'invalid'
    }
    if (preset !== undefined && source.apiKey.trim().length === 0) {
      return 'missing'
    }
    const headers: Record<string, string> = {
      'Accept': 'application/json',
      'User-Agent': EhConstants.USER_AGENT,
    }
    if (source.apiKey.trim().length > 0) {
      headers['Authorization'] = 'Bearer ' + source.apiKey.trim()
    }
    if (model.length === 0) {
      return this.checkKey(source, headers, transport)
    }
    let url: string = ''
    let body: string = ''
    const route: LlmGenerationRoute = LlmModelRoutes.generation(p, model)
    const responses: boolean = route.api === 'responses'
    try {
      if (LlmSourceProfileContract.canonicalText(model, MAX_LLM_MODEL_ID_CHARS) !== model ||
        p.modelDisabled(model) || route.api.length === 0) {
        return 'invalid'
      }
      url = resolveOpenAiEndpoint(route.baseUrl, responses ? '/responses' : '/chat/completions')
      const prompt: string = 'Reply only with OK.'
      const chat: ChatProbe = {
        model: model,
        messages: [{ role: 'user', content: prompt }],
        max_tokens: 32,
      }
      const input: ResponsesProbe = {
        model: model,
        input: prompt,
        store: false,
        max_output_tokens: 32,
      }
      body = JSON.stringify(responses ? input : chat)
      headers['Content-Type'] = 'application/json'
      applyOpenAiSessionHeader(url, headers, (): string => util.generateRandomUUID(true))
    } catch (_) {
      return 'invalid'
    }
    let reply: ProbeResponse
    try {
      reply = await transport.send({ url: url, headers: headers, body: body })
    } catch (_) {
      return 'network'
    }
    const failure: string = probeHttpError(reply.statusCode)
    if (failure.length > 0) {
      return failure
    }
    try {
      const result: Envelope = JSON.parse(reply.body) as Envelope
      if (result.error !== undefined || result.success === false) {
        return 'rejected'
      }
      if (responses) {
        ResponsesTextProtocol.extract(reply.body, false)
      } else {
        ChatCompletionsTextProtocol.extract(reply.body)
      }
      return 'model'
    } catch (error) {
      // A short probe that spends its budget reasoning cannot tell us whether this model translates.
      return error instanceof OpenAiTextOutputError && error.kind === 'output_budget' ? 'budget' : 'empty'
    }
  }

  private async checkKey(
    source: LlmSourceConnection,
    headers: Record<string, string>,
    transport: ProbeTransport,
  ): Promise<string> {
    const p = source.profile
    const id: string = p.providerPresetId
    const path: string = credentialPath(id)
    if (path.length === 0 && id !== 'gemini') {
      return this.checkCatalog(source, headers, transport)
    }
    // run() checked the preset and its exact base URL. Never infer an account
    // endpoint from a custom hostname or place a key in the URL.
    const origin: string = p.baseUrl.split('/').slice(0, 3).join('/')
    let url: string = origin + path
    let requestHeaders: Record<string, string> = headers
    if (id === 'gemini') {
      url = origin + '/v1beta/models'
      requestHeaders = {
        'Accept': 'application/json',
        'User-Agent': EhConstants.USER_AGENT,
        'x-goog-api-key': source.apiKey.trim(),
      }
    }
    let reply: ProbeResponse
    try {
      reply = await transport.send({
        url: url,
        headers: requestHeaders,
        body: '',
        accountId: p.sourceProfileId,
      })
    } catch (_) {
      return 'network'
    }
    const failure: string = probeHttpError(reply.statusCode)
    if (id === 'gemini' && (reply.statusCode === 400 || reply.statusCode === 403)) {
      try {
        const error: GoogleError | undefined = (JSON.parse(reply.body) as Envelope).error as GoogleError | undefined
        if (error?.details?.some((d: GoogleErrorDetail): boolean => d?.reason === 'API_KEY_INVALID')) {
          return 'auth'
        }
      } catch (_) {
        return failure
      }
    }
    // A wallet or coding plan can be unavailable to an otherwise valid GLM
    // account. Never turn a rejected credential into a pass via another URL.
    if (failure.length > 0) {
      if ((id === 'zai' || id === 'glm-cn') && (failure === 'route' || failure === 'denied')) {
        try {
          const category: string = accountError(id, JSON.parse(reply.body) as AccountStatus)
          if (category === 'auth' || category === 'rate') {
            return category
          }
        } catch (_) {
          /* An unavailable account endpoint may return no JSON. */
        }
        return this.checkCatalog(source, headers, transport)
      }
      return failure
    }
    try {
      const result: Envelope = JSON.parse(reply.body) as Envelope
      const error: string = accountError(id, result)
      if (error.length > 0) {
        return error
      }
      if (id === 'gemini') {
        if (!Array.isArray(result.models)) {
          return 'unexpected'
        }
        if (result.models.length === 0) {
          return 'emptylist'
        }
        return result.models.every((m: GeminiModel): boolean =>
          typeof m?.name === 'string' && m.name.startsWith('models/') && m.name.length > 7)
          ? 'verified'
          : 'unexpected'
      }
      if (id === 'deepseek') {
        if (typeof result.is_available !== 'boolean') {
          return 'unexpected'
        }
        return result.is_available ? 'verified' : 'low'
      }
      if (id === 'openrouter') {
        const info: KeyInfo | undefined = result.data as KeyInfo | undefined
        if (info?.disabled === true) {
          return 'denied'
        }
        if (typeof info?.label !== 'string' || info.label.trim().length === 0 ||
          typeof info.usage !== 'number' || !Number.isFinite(info.usage)) {
          return 'unexpected'
        }
        if (typeof info.limit_remaining === 'number' && info.limit_remaining <= 0) {
          return 'balance'
        }
        return 'verified'
      }
      return parseQuota(id, reply.body).length > 0 ? 'verified' : 'unexpected'
    } catch (_) {
      return 'unexpected'
    }
  }

  private async checkCatalog(
    source: LlmSourceConnection,
    headers: Record<string, string>,
    transport: ProbeTransport,
  ): Promise<string> {
    if (this.cancelled) {
      return 'network'
    }
    if (!source.profile.capabilities.modelCatalog) {
      return 'manual'
    }
    const url: string = resolveOpenAiEndpoint(source.profile.baseUrl, '/models')
    let reply: ProbeResponse
    try {
      reply = await transport.send({ url: url, headers: headers, body: '' })
    } catch (_) {
      return 'network'
    }
    const failure: string = probeHttpError(reply.statusCode)
    if (failure.length > 0) {
      return failure
    }
    try {
      const result: Envelope = JSON.parse(reply.body) as Envelope
      if (result.error !== undefined || result.success === false) {
        return 'rejected'
      }
      if (!Array.isArray(result.data) ||
        !(result.data as Model[]).every((item: Model): boolean =>
          typeof item?.id === 'string' && item.id.trim().length > 0)) {
        return 'unexpected'
      }
      if ((result.data as Model[]).length === 0) {
        return 'emptylist'
      }
    } catch (_) {
      return 'unexpected'
    }

    // A successful list alone proves nothing about the supplied key. Require
    // an explicit auth challenge for the same URL without its bearer token.
    if (source.apiKey.trim().length === 0 || this.cancelled) {
      return 'public'
    }
    const control: Record<string, string> = {
      'Accept': 'application/json',
      'User-Agent': EhConstants.USER_AGENT,
    }
    try {
      const anonymous: ProbeResponse = await transport.send({ url: url, headers: control, body: '' })
      return anonymous.statusCode === 401 ? 'verified' : 'public'
    } catch (_) {
      return 'public'
    }
  }
}
