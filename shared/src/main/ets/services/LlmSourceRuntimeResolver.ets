import { common } from '@kit.AbilityKit'
import {
  LLM_CONSUMER_COMMENT_TRANSLATION,
  LLM_CONSUMER_MANGA_TRANSLATION,
  LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL,
  LLM_SOURCE_TYPE_OPENAI_COMPATIBLE,
  LlmConsumerBinding,
  LlmSourceProfile,
  LlmSourceResolution,
  allowsKeylessLlmSource,
  supportsCommentTranslation,
  supportsMangaTranslation,
} from '../model/LlmSourceProfile'
import { LlmGenerationRoute, LlmModelRoutes } from '../model/LlmModelRoutes'
import { LlmSourceProfileRepository } from '../settings/LlmSourceProfileRepository'
import { LlmSourceSecretStore } from './LlmSourceSecretStore'

export class LlmSourceRuntimeConfig {
  sourceProfileId: string = ''
  sourceRevision: number = 0
  sourceType: string = ''
  baseUrl: string = ''
  modelId: string = ''
  generationApi: string = ''
  reasoningEffort: string = ''
  apiKey: string = ''
  profile: LlmSourceProfile = new LlmSourceProfile()

  requestIdentity(): string {
    return JSON.stringify([
      this.sourceProfileId,
      this.sourceRevision,
      this.sourceType,
      this.modelId,
      this.reasoningEffort,
      this.generationApi,
    ])
  }

  providerId(): string {
    return 'llm-source:' + this.sourceProfileId + ':r' + this.sourceRevision +
      ':' + this.generationApi + ':' + (this.reasoningEffort || 'default')
  }
}

/** Resolves one consumer binding to a capability-checked, request-scoped runtime configuration. */
export class LlmSourceRuntimeResolver {
  static async resolveComment(
    context: common.UIAbilityContext,
  ): Promise<LlmSourceRuntimeConfig> {
    const config: LlmSourceRuntimeConfig = await LlmSourceRuntimeResolver.resolveConsumer(
      context,
      LLM_CONSUMER_COMMENT_TRANSLATION,
    )
    const profile: LlmSourceProfile = config.profile
    if (profile.modelDisabled(config.modelId)) {
      throw new Error('Selected LLM model is disabled')
    }
    if (!supportsCommentTranslation(profile, config.modelId)) {
      throw new Error('Selected LLM source does not support comment translation')
    }
    LlmSourceRuntimeResolver.applyGenerationRoute(config)
    return config
  }

  static async resolveManga(
    context: common.UIAbilityContext,
    requireImageInput: boolean = true,
  ): Promise<LlmSourceRuntimeConfig> {
    const config: LlmSourceRuntimeConfig = await LlmSourceRuntimeResolver.resolveConsumer(
      context,
      LLM_CONSUMER_MANGA_TRANSLATION,
    )
    const profile: LlmSourceProfile = config.profile
    if (profile.modelDisabled(config.modelId)) {
      throw new Error('Selected LLM model is disabled')
    }
    if (!supportsMangaTranslation(profile, requireImageInput, config.modelId)) {
      throw new Error('Selected LLM source does not support manga translation')
    }
    LlmSourceRuntimeResolver.applyGenerationRoute(config)
    return config
  }

  private static applyGenerationRoute(config: LlmSourceRuntimeConfig): void {
    if (config.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL) {
      config.generationApi = 'codex'
      return
    }
    const route: LlmGenerationRoute = LlmModelRoutes.generation(config.profile, config.modelId)
    config.generationApi = route.api
    config.baseUrl = route.baseUrl
  }

  static async resolveCatalogSource(
    context: common.UIAbilityContext,
    sourceProfileId: string,
  ): Promise<LlmSourceRuntimeConfig> {
    const profile: LlmSourceProfile = LlmSourceRuntimeResolver.profile(sourceProfileId)
    if (!profile.capabilities.modelCatalog) {
      throw new Error('Selected LLM source does not provide a model catalog')
    }
    return LlmSourceRuntimeResolver.runtimeConfig(context, profile, '', '')
  }

  static profile(sourceProfileId: string): LlmSourceProfile {
    const profiles: LlmSourceProfile[] = LlmSourceProfileRepository.currentProfiles()
    for (let index: number = 0; index < profiles.length; index++) {
      if (profiles[index].sourceProfileId === sourceProfileId) {
        return profiles[index].copy()
      }
    }
    throw new Error('Selected LLM source is missing')
  }

  private static async resolveConsumer(
    context: common.UIAbilityContext,
    consumerId: string,
  ): Promise<LlmSourceRuntimeConfig> {
    const profiles: LlmSourceProfile[] = LlmSourceProfileRepository.currentProfiles()
    const binding: LlmConsumerBinding = LlmSourceProfileRepository.currentBinding(consumerId)
    const resolution: LlmSourceResolution | null = LlmSourceProfileRepository.resolve(
      profiles,
      binding,
    )
    if (resolution === null) {
      throw new Error('LLM source is not configured')
    }
    return LlmSourceRuntimeResolver.runtimeConfig(
      context,
      resolution.profile,
      resolution.modelId,
      resolution.reasoningEffort,
    )
  }

  private static async runtimeConfig(
    context: common.UIAbilityContext,
    profile: LlmSourceProfile,
    modelId: string,
    reasoningEffort: string,
  ): Promise<LlmSourceRuntimeConfig> {
    const config: LlmSourceRuntimeConfig = new LlmSourceRuntimeConfig()
    config.profile = profile
    config.sourceProfileId = profile.sourceProfileId
    config.sourceRevision = profile.sourceRevision
    config.sourceType = profile.sourceType
    config.baseUrl = profile.baseUrl
    config.modelId = modelId
    config.reasoningEffort = reasoningEffort
    if (profile.sourceType === LLM_SOURCE_TYPE_OPENAI_COMPATIBLE) {
      config.apiKey = await LlmSourceSecretStore.readApiKey(context, profile.sourceProfileId)
      LlmModelRoutes.bindConnection(profile, config.apiKey)
      LlmModelRoutes.restoreSelected(context, profile, modelId)
      if (config.apiKey.length === 0 && !allowsKeylessLlmSource(profile)) {
        throw new Error('Selected LLM source API key is missing')
      }
    } else if (profile.sourceType !== LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL) {
      throw new Error('Selected LLM source type is unsupported')
    }
    return config
  }
}
