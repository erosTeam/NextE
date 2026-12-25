import { common } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { EhConstants } from '../constants/EhConstants'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { CodexOAuthTokenSet } from '../model/ComicTranslationProvider'
import { LlmModelRoutes } from '../model/LlmModelRoutes'
import {
  LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL,
  LLM_SOURCE_TYPE_OPENAI_COMPATIBLE,
  LlmSourceProfile,
  allowsKeylessLlmSource,
} from '../model/LlmSourceProfile'
import { AxiosHttpClient, AxiosTextResponse } from '../network/AxiosHttpClient'
import { applyOpenAiSessionHeader, resolveOpenAiEndpoint } from '../network/OpenAiEndpoint'
import { ComicPageAnalysisParser } from './ComicPageAnalysisParser'
import {
  ComicPageAnalysisRequest,
  ComicPageAnalysisResult,
  ComicPageAnalyzer,
  ComicPageAnalyzerCapabilities,
} from './ComicPageAnalyzer'
import { ComicResponsesProtocol } from './ComicResponsesProtocol'
import { ComicResponsesImagePayload } from './ComicResponsesImagePayload'
import { ExperimentalCodexOAuthService } from './ExperimentalCodexOAuthService'
import { LlmSourceRuntimeConfig, LlmSourceRuntimeResolver } from './LlmSourceRuntimeResolver'

const COMIC_RESPONSES_PROMPT_VERSION: string = 'comic-page-responses-v3'
const COMIC_RESPONSES_MAX_RESPONSE_BYTES: number = 8 * 1024 * 1024
const COMIC_RESPONSES_CONNECT_TIMEOUT_MS: number = 20000
const COMIC_RESPONSES_READ_TIMEOUT_MS: number = 120000
export const CODEX_RESPONSES_BASE_URL: string = 'https://chatgpt.com/backend-api/codex'
const CODEX_RESPONSES_ORIGINATOR: string = 'codex_cli_rs'
const CODEX_RESPONSES_USER_AGENT: string = 'codex_cli_rs/0.0.0 (NextE experimental)'

interface ResponsesInputText {
  type: string
  text: string
}

interface ResponsesInputImage {
  type: string
  image_url: string
  detail: string
}

type ResponsesInputContent = ResponsesInputText | ResponsesInputImage

class ResponsesInputMessage {
  role: string = 'user'
  content: ResponsesInputContent[] = []
}

export class ComicResponsesLabeledImage {
  label: string = ''
  imageDataUrl: string = ''
}

interface ChatImageUrl {
  url: string
  detail: string
}

interface ChatPart {
  type: string
  text?: string
  image_url?: ChatImageUrl
}

interface ChatMessage {
  role: string
  content: string | ChatPart[]
}

interface ChatRequest {
  model: string
  messages: ChatMessage[]
  stream: boolean
  max_tokens: number
  reasoning_effort?: string
}

class PublicResponsesRequestBody {
  model: string = ''
  input: ResponsesInputMessage[] = []
  stream: boolean = false
  store: boolean = false
  max_output_tokens: number = 8192
}

class ResponsesReasoning {
  effort: string = ''
}

class PublicResponsesRequestBodyWithReasoning extends PublicResponsesRequestBody {
  reasoning: ResponsesReasoning = new ResponsesReasoning()
}

class CodexResponsesReasoning {
  effort: string = ''
}

class CodexResponsesRequestBody {
  model: string = ''
  instructions: string = ''
  input: ResponsesInputMessage[] = []
  tool_choice: string = 'auto'
  parallel_tool_calls: boolean = false
  store: boolean = false
  stream: boolean = true
  include: string[] = []
}

class CodexResponsesRequestBodyWithReasoning extends CodexResponsesRequestBody {
  reasoning: CodexResponsesReasoning = new CodexResponsesReasoning()
}

export class ComicResponsesRequestBuilder {
  static build(
    model: string,
    prompt: string,
    imageDataUrl: string,
    eventStream: boolean,
    codexCompatibility: boolean,
    additionalImages: ComicResponsesLabeledImage[] = [],
    reasoningEffort: string = '',
    chat: boolean = false,
  ): string {
    const message: ResponsesInputMessage = new ResponsesInputMessage()
    const promptItem: ResponsesInputText = {
      type: 'input_text',
      text: prompt,
    }
    message.content = [promptItem]
    if (imageDataUrl.length > 0) {
      if (!imageDataUrl.startsWith('data:image/')) {
        throw new Error('Comic provider image is invalid')
      }
      const imageItem: ResponsesInputImage = {
        type: 'input_image',
        image_url: imageDataUrl,
        detail: 'high',
      }
      message.content.push(imageItem)
    }
    if (imageDataUrl.length === 0 && additionalImages.length > 0) {
      throw new Error('Comic provider additional images require a full-page image')
    }
    for (let index: number = 0; index < additionalImages.length; index++) {
      const additional: ComicResponsesLabeledImage = additionalImages[index]
      if (additional.label.trim().length <= 0 ||
        !additional.imageDataUrl.startsWith('data:image/')) {
        throw new Error('Comic provider labeled image is invalid')
      }
      message.content.push({ type: 'input_text', text: additional.label })
      message.content.push({
        type: 'input_image',
        image_url: additional.imageDataUrl,
        detail: 'high',
      })
    }
    // Keep prompt, crops and their labels in exactly the same order. Only
    // encode the wire format selected for this model. Never replay on failure.
    if (chat && !codexCompatibility) {
      const parts: ChatPart[] = []
      for (let index: number = 0; index < message.content.length; index++) {
        const item: ResponsesInputContent = message.content[index]
        if (item.type === 'input_text') {
          parts.push({ type: 'text', text: (item as ResponsesInputText).text })
        } else {
          const image: ResponsesInputImage = item as ResponsesInputImage
          parts.push({
            type: 'image_url',
            image_url: { url: image.image_url, detail: image.detail },
          })
        }
      }
      const chatMessage: ChatMessage = {
        role: 'user',
        content: imageDataUrl.length > 0 ? parts : prompt,
      }
      const chatBody: ChatRequest = {
        model: model,
        messages: [chatMessage],
        stream: false,
        max_tokens: 8192,
      }
      if (reasoningEffort.length > 0) {
        chatBody.reasoning_effort = reasoningEffort
      }
      return JSON.stringify(chatBody)
    }
    if (codexCompatibility) {
      if (reasoningEffort.length === 0) {
        const body: CodexResponsesRequestBody = new CodexResponsesRequestBody()
        body.model = model
        body.input = [message]
        return JSON.stringify(body)
      }
      const body: CodexResponsesRequestBodyWithReasoning = new CodexResponsesRequestBodyWithReasoning()
      body.model = model
      body.input = [message]
      body.reasoning.effort = reasoningEffort
      return JSON.stringify(body)
    }
    if (reasoningEffort.length === 0) {
      const body: PublicResponsesRequestBody = new PublicResponsesRequestBody()
      body.model = model
      body.stream = eventStream
      body.input = [message]
      return JSON.stringify(body)
    }
    const body: PublicResponsesRequestBodyWithReasoning = new PublicResponsesRequestBodyWithReasoning()
    body.model = model
    body.stream = eventStream
    body.input = [message]
    body.reasoning.effort = reasoningEffort
    return JSON.stringify(body)
  }
}

export interface ComicResponsesHttpTransport {
  requestText(
    url: string,
    method: string,
    headers: Record<string, string>,
    body: string,
    connectTimeoutMs: number,
    readTimeoutMs: number,
  ): Promise<AxiosTextResponse>
}

export class DefaultComicResponsesHttpTransport implements ComicResponsesHttpTransport {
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
      COMIC_RESPONSES_MAX_RESPONSE_BYTES,
    )
  }
}

export class ComicProviderHttpError extends Error {
  readonly statusCode: number
  readonly detailCode: string

  constructor(statusCode: number, responseBody: string = '') {
    super('Comic provider request failed (HTTP ' + statusCode + ')')
    this.statusCode = statusCode
    this.detailCode = ComicProviderHttpError.classifyResponse(responseBody)
  }

  static classifyResponse(responseBody: string): string {
    const normalized: string = responseBody.toLowerCase()
    const fields: string[] = [
      'max_output_tokens',
      'instructions',
      'tools',
      'tool_choice',
      'parallel_tool_calls',
      'reasoning',
      'include',
      'store',
      'stream',
      'input',
      'image_url',
      'model',
      'text',
      'prompt_cache_key',
    ]
    let category: string = ''
    if (normalized.includes('unsupported') || normalized.includes('unrecognized') ||
      normalized.includes('unknown field') || normalized.includes('not permitted') ||
      normalized.includes('extra_forbidden')) {
      category = 'unsupported'
    } else if (normalized.includes('missing') || normalized.includes('required')) {
      category = 'missing'
    } else if (normalized.includes('invalid') || normalized.includes('expected')) {
      category = 'invalid'
    }
    if (category.length === 0) {
      return ''
    }
    for (let index: number = 0; index < fields.length; index++) {
      if (normalized.includes(fields[index])) {
        return category + '_' + fields[index]
      }
    }
    return category + '_request'
  }
}

/** A fixed, non-sensitive stage/detail pair for failures that happen around provider I/O. */
export class ComicProviderStageError extends Error {
  readonly stageCode: string
  readonly detailCode: string

  constructor(stageCode: string, detailCode: string) {
    super('Comic provider ' + stageCode + ' failed (' + detailCode + ')')
    this.stageCode = stageCode
    this.detailCode = detailCode
  }
}

export class ComicResponsesCallConfig {
  chat: boolean = false
  providerId: string = ''
  baseUrl: string = ''
  model: string = ''
  accessToken: string = ''
  accountId: string = ''
  eventStream: boolean = false
  codexCompatibility: boolean = false
  allowAnonymous: boolean = false
  reasoningEffort: string = ''
}

export class ComicResponsesProviderCore {
  private readonly transport: ComicResponsesHttpTransport

  constructor(transport: ComicResponsesHttpTransport) {
    this.transport = transport
  }

  async analyze(
    request: ComicPageAnalysisRequest,
    config: ComicResponsesCallConfig,
  ): Promise<ComicPageAnalysisResult> {
    ComicPageAnalysisParser.validateRequest(request)
    ComicPageAnalysisParser.validateAnalyzerIdentity(
      config.providerId,
      config.model,
      COMIC_RESPONSES_PROMPT_VERSION,
    )
    ComicResponsesProviderCore.requireCredential(config)
    if (config.model.length === 0) {
      throw new Error('Comic translation provider model is missing')
    }
    const prompt: string = ComicResponsesProtocol.buildPrompt(request)
    const imageDataUrl: string = ComicResponsesImagePayload.dataUrl(
      request.imageFilePath,
      request.imageHash,
      request.imagePreparationProfile.mimeType,
    )
    const providerJson: string = await this.requestJson(prompt, imageDataUrl, config)
    try {
      return ComicPageAnalysisParser.parse(
        request,
        providerJson,
        config.providerId,
        config.model,
        COMIC_RESPONSES_PROMPT_VERSION,
      )
    } catch (error) {
      throw ComicResponsesProviderCore.stageError('output', error as Error)
    }
  }

  async requestJson(
    prompt: string,
    imageDataUrl: string,
    config: ComicResponsesCallConfig,
    additionalImages: ComicResponsesLabeledImage[] = [],
  ): Promise<string> {
    ComicResponsesProviderCore.requireCredential(config)
    if (config.model.length === 0) {
      throw new Error('Comic translation provider model is missing')
    }
    const requestBody: string = ComicResponsesRequestBuilder.build(
      config.model,
      prompt,
      imageDataUrl,
      config.eventStream,
      config.codexCompatibility,
      additionalImages,
      config.reasoningEffort,
      config.chat,
    )
    let response: AxiosTextResponse
    try {
      const endpoint: string = config.codexCompatibility
        ? resolveOpenAiEndpoint(config.baseUrl, '/responses')
        : resolveOpenAiEndpoint(config.baseUrl, config.chat ? '/chat/completions' : '/responses')
      const headers: Record<string, string> = ComicResponsesProviderCore.headers(config)
      applyOpenAiSessionHeader(endpoint, headers, (): string => util.generateRandomUUID(true))
      response = await this.transport.requestText(
        endpoint,
        'POST',
        headers,
        requestBody,
        COMIC_RESPONSES_CONNECT_TIMEOUT_MS,
        COMIC_RESPONSES_READ_TIMEOUT_MS,
      )
    } catch (error) {
      const failure: Error = error as Error
      DiagnosticLogger.warn(
        'comic-translation',
        'provider_transport_exception',
        `name=${failure.name} message=${failure.message}`,
      )
      throw ComicResponsesProviderCore.stageError('transport', failure)
    }
    if (response.statusCode !== 200) {
      throw new ComicProviderHttpError(response.statusCode, response.body)
    }
    try {
      if (config.chat && !config.codexCompatibility) {
        return ComicResponsesProtocol.extractChatJson(response.body)
      }
      return ComicResponsesProtocol.extractAssistantJson(
        response.body,
        config.eventStream,
      )
    } catch (error) {
      throw ComicResponsesProviderCore.stageError('protocol', error as Error)
    }
  }

  static capabilities(): ComicPageAnalyzerCapabilities {
    const capabilities: ComicPageAnalyzerCapabilities = new ComicPageAnalyzerCapabilities()
    capabilities.transcript = true
    capabilities.readingOrder = true
    capabilities.geometry = false
    capabilities.speakerAssociation = false
    capabilities.mask = false
    capabilities.contextAwareTranslation = true
    return capabilities
  }

  private static requireCredential(config: ComicResponsesCallConfig): void {
    if ((config.codexCompatibility || !config.allowAnonymous) &&
      config.accessToken.trim().length === 0) {
      throw new Error('Comic translation provider credential is missing')
    }
  }

  private static headers(config: ComicResponsesCallConfig): Record<string, string> {
    const token: string = config.accessToken.trim()
    if (config.codexCompatibility) {
      const headers: Record<string, string> = {
        'User-Agent': CODEX_RESPONSES_USER_AGENT,
        'Accept': 'text/event-stream',
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ' + token,
        'originator': CODEX_RESPONSES_ORIGINATOR,
      }
      if (config.accountId.length > 0) {
        headers['ChatGPT-Account-ID'] = config.accountId
      }
      return headers
    }
    const headers: Record<string, string> = {
      'User-Agent': EhConstants.USER_AGENT,
      'Accept': 'application/json',
      'Content-Type': 'application/json',
    }
    if (token.length > 0) {
      headers['Authorization'] = 'Bearer ' + token
    }
    return headers
  }

  static stageError(stageCode: string, error: Error): ComicProviderStageError {
    const message: string = error.message.toLowerCase()
    if (stageCode === 'transport') {
      if (message.includes('timeout')) {
        return new ComicProviderStageError(stageCode, 'timeout')
      }
      if (message.includes('certificate') || message.includes('tls')) {
        return new ComicProviderStageError(stageCode, 'tls')
      }
      if (message.includes('dns')) {
        return new ComicProviderStageError(stageCode, 'dns')
      }
      if (message.includes('socket') || message.includes('connection') ||
        message.includes('network')) {
        return new ComicProviderStageError(stageCode, 'connection')
      }
      return new ComicProviderStageError(stageCode, 'request_exception')
    }
    if (stageCode === 'protocol') {
      if (message.includes('response size')) {
        return new ComicProviderStageError(stageCode, 'response_size')
      }
      if (message.includes('stream failed')) {
        return new ComicProviderStageError(stageCode, 'stream_failed')
      }
      if (message.includes('empty output') || message.includes('no output') ||
        message.includes('no json')) {
        return new ComicProviderStageError(stageCode, 'output_missing')
      }
      if (message.includes('json')) {
        return new ComicProviderStageError(stageCode, 'invalid_json')
      }
      return new ComicProviderStageError(stageCode, 'invalid_response')
    }
    if (message.includes('project identity')) {
      return new ComicProviderStageError(stageCode, 'identity_project')
    }
    if (message.includes('page identity')) {
      return new ComicProviderStageError(stageCode, 'identity_page')
    }
    if (message.includes('image identity')) {
      return new ComicProviderStageError(stageCode, 'identity_image')
    }
    if (message.includes('image width') || message.includes('image height')) {
      return new ComicProviderStageError(stageCode, 'identity_dimensions')
    }
    if (message.includes('schema')) {
      return new ComicProviderStageError(stageCode, 'schema')
    }
    if (message.includes('hastext')) {
      return new ComicProviderStageError(stageCode, 'has_text')
    }
    if (message.includes('reading order')) {
      return new ComicProviderStageError(stageCode, 'reading_order')
    }
    if (message.includes('quality signal')) {
      return new ComicProviderStageError(stageCode, 'quality_signal')
    }
    if (message.includes('polygon')) {
      return new ComicProviderStageError(stageCode, 'geometry')
    }
    if (message.includes('text kind')) {
      return new ComicProviderStageError(stageCode, 'text_kind')
    }
    if (message.includes('source origin')) {
      return new ComicProviderStageError(stageCode, 'source_origin')
    }
    if (message.includes('translation origin')) {
      return new ComicProviderStageError(stageCode, 'translation_origin')
    }
    if (message.includes('confidence')) {
      return new ComicProviderStageError(stageCode, 'confidence')
    }
    if (message.includes('block')) {
      return new ComicProviderStageError(stageCode, 'block')
    }
    if (message.includes('payload size')) {
      return new ComicProviderStageError(stageCode, 'payload_size')
    }
    return new ComicProviderStageError(stageCode, 'invalid_document')
  }
}

export class OpenAiApiComicPageAnalyzer implements ComicPageAnalyzer {
  private readonly config: ComicResponsesCallConfig
  private readonly core: ComicResponsesProviderCore

  constructor(
    baseUrl: string,
    apiKey: string,
    model: string,
    transport: ComicResponsesHttpTransport = new DefaultComicResponsesHttpTransport(),
    providerId: string = 'openai-responses-api',
    reasoningEffort: string = '',
    chat: boolean = false,
    allowAnonymous: boolean = false,
  ) {
    this.config = new ComicResponsesCallConfig()
    this.config.chat = chat
    this.config.allowAnonymous = allowAnonymous
    this.config.providerId = providerId
    this.config.baseUrl = baseUrl
    this.config.accessToken = apiKey
    this.config.model = model
    this.config.reasoningEffort = reasoningEffort
    this.core = new ComicResponsesProviderCore(transport)
  }

  providerId(): string {
    return this.config.providerId
  }

  modelId(): string {
    return this.config.model
  }

  analysisPromptVersion(): string {
    return COMIC_RESPONSES_PROMPT_VERSION
  }

  contextFingerprint(request: ComicPageAnalysisRequest): string {
    return ComicResponsesProtocol.contextFingerprint(request)
  }

  capabilities(): ComicPageAnalyzerCapabilities {
    return ComicResponsesProviderCore.capabilities()
  }

  analyze(request: ComicPageAnalysisRequest): Promise<ComicPageAnalysisResult> {
    return this.core.analyze(request, this.config)
  }
}

export class ExperimentalCodexComicPageAnalyzer implements ComicPageAnalyzer {
  private readonly context: common.UIAbilityContext
  private readonly model: string
  private readonly sourceProfileId: string
  private readonly sourceRevision: number
  private readonly reasoningEffort: string
  private readonly core: ComicResponsesProviderCore

  constructor(
    context: common.UIAbilityContext,
    model: string,
    transport: ComicResponsesHttpTransport = new DefaultComicResponsesHttpTransport(),
    sourceProfileId: string = '',
    sourceRevision: number = 0,
    reasoningEffort: string = '',
  ) {
    this.context = context
    this.model = model
    this.sourceProfileId = sourceProfileId
    this.sourceRevision = sourceRevision
    this.reasoningEffort = reasoningEffort
    this.core = new ComicResponsesProviderCore(transport)
  }

  providerId(): string {
    return this.sourceProfileId.length === 0
      ? 'codex-oauth-experimental'
      : 'llm-source:' + this.sourceProfileId + ':r' + this.sourceRevision
  }

  modelId(): string {
    return this.model
  }

  analysisPromptVersion(): string {
    return COMIC_RESPONSES_PROMPT_VERSION
  }

  contextFingerprint(request: ComicPageAnalysisRequest): string {
    return ComicResponsesProtocol.contextFingerprint(request)
  }

  capabilities(): ComicPageAnalyzerCapabilities {
    return ComicResponsesProviderCore.capabilities()
  }

  async analyze(request: ComicPageAnalysisRequest): Promise<ComicPageAnalysisResult> {
    let tokens: CodexOAuthTokenSet = this.sourceProfileId.length === 0
      ? await ExperimentalCodexOAuthService.usableTokens(this.context)
      : await ExperimentalCodexOAuthService.usableSourceTokens(
        this.context,
        this.sourceProfileId,
      )
    try {
      return await this.core.analyze(request, this.callConfig(tokens))
    } catch (error) {
      if (!(error instanceof ComicProviderHttpError) || error.statusCode !== 401) {
        throw error as Error
      }
      tokens = this.sourceProfileId.length === 0
        ? await ExperimentalCodexOAuthService.usableTokens(this.context, true)
        : await ExperimentalCodexOAuthService.usableSourceTokens(
          this.context,
          this.sourceProfileId,
          true,
        )
      return this.core.analyze(request, this.callConfig(tokens))
    }
  }

  private callConfig(tokens: CodexOAuthTokenSet): ComicResponsesCallConfig {
    const config: ComicResponsesCallConfig = new ComicResponsesCallConfig()
    config.providerId = this.providerId()
    config.baseUrl = CODEX_RESPONSES_BASE_URL
    config.model = this.model
    config.accessToken = tokens.accessToken
    config.accountId = tokens.accountId
    config.eventStream = true
    config.codexCompatibility = true
    config.reasoningEffort = this.reasoningEffort
    return config
  }
}

export class ComicPageAnalyzerFactory {
  static async create(
    context: common.UIAbilityContext,
    transport: ComicResponsesHttpTransport = new DefaultComicResponsesHttpTransport(),
  ): Promise<ComicPageAnalyzer> {
    const runtime: LlmSourceRuntimeConfig = await LlmSourceRuntimeResolver.resolveManga(context)
    if (runtime.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL) {
      return new ExperimentalCodexComicPageAnalyzer(
        context,
        runtime.modelId,
        transport,
        runtime.sourceProfileId,
        runtime.sourceRevision,
        runtime.reasoningEffort,
      )
    }
    if (runtime.sourceType === LLM_SOURCE_TYPE_OPENAI_COMPATIBLE) {
      const profile: LlmSourceProfile = LlmSourceRuntimeResolver.profile(runtime.sourceProfileId)
      if (!LlmModelRoutes.acceptsImage(profile, runtime.modelId)) {
        throw new Error('Comic page evaluation requires image input')
      }
      return new OpenAiApiComicPageAnalyzer(
        runtime.baseUrl,
        runtime.apiKey,
        runtime.modelId,
        transport,
        runtime.providerId(),
        runtime.reasoningEffort,
        LlmModelRoutes.api(profile, runtime.modelId) === 'chat',
        allowsKeylessLlmSource(profile),
      )
    }
    throw new Error('Selected LLM source type is unsupported')
  }
}
