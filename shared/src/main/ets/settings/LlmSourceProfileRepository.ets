import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { StorageKeys } from '../constants/StorageKeys'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { CodexOAuthTokenSet } from '../model/ComicTranslationProvider'
import {
  LLM_CONSUMER_COMMENT_TRANSLATION,
  LLM_CONSUMER_MANGA_TRANSLATION,
  LLM_SOURCE_PROFILE_SCHEMA_VERSION,
  LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL,
  LLM_SOURCE_TYPE_OPENAI_COMPATIBLE,
  LlmConsumerBinding,
  LlmSourceProfile,
  LlmSourceResolution,
} from '../model/LlmSourceProfile'
import { LlmModelRoutes } from '../model/LlmModelRoutes'
import { LlmSourceProfileCodec } from '../services/LlmSourceProfileCodec'
import {
  LlmSourceProfileContract,
  MAX_LLM_MODEL_ID_CHARS,
  MAX_LLM_SOURCE_ID_CHARS,
  MAX_LLM_SOURCE_NAME_CHARS,
  MAX_LLM_SOURCE_URL_CHARS,
} from '../services/LlmSourceProfileContract'
import { LlmSourceSecretStore } from '../services/LlmSourceSecretStore'
import { connectLlmSourceProfiles, LlmSourceProfilesState } from '../state/LlmSourceProfilesState'

class LlmSourcePersistScheduler {
  private writeTail: Promise<void> = Promise.resolve()

  enqueue<T>(write: () => Promise<T>): Promise<T> {
    const next: Promise<T> = this.writeTail.then(write, write)
    this.writeTail = next.then((): void => {}, (): void => {})
    return next
  }
}

/** Single durable writer for reusable source metadata and consumer-owned bindings. */
export class LlmSourceProfileRepository {
  private static readonly scheduler: LlmSourcePersistScheduler = new LlmSourcePersistScheduler()

  static restore(context: common.UIAbilityContext): Promise<void> {
    const state: LlmSourceProfilesState = connectLlmSourceProfiles()
    state.loading = true
    state.loadFailed = false
    return LlmSourceProfileRepository.scheduler.enqueue(async (): Promise<void> => {
      try {
        const store: preferences.Preferences = await preferences.getPreferences(
          context,
          StorageKeys.STORE_SETTINGS,
        )
        LlmSourceProfileRepository.applyState(
          LlmSourceProfileRepository.readProfiles(store),
          LlmSourceProfileRepository.readBinding(store, LLM_CONSUMER_COMMENT_TRANSLATION),
          LlmSourceProfileRepository.readBinding(store, LLM_CONSUMER_MANGA_TRANSLATION),
        )
        state.loadFailed = false
      } catch (error) {
        DiagnosticLogger.warn('settings', 'llm_source_restore_failed', (error as Error).message)
        // Preserve the last restored profiles and bindings when Preferences is temporarily unavailable.
        state.loadFailed = true
      } finally {
        state.loading = false
      }
    })
  }

  static currentProfiles(): LlmSourceProfile[] {
    return LlmSourceProfileCodec.copyProfiles(connectLlmSourceProfiles().profiles)
  }

  static currentBinding(consumerId: string): LlmConsumerBinding {
    const state: LlmSourceProfilesState = connectLlmSourceProfiles()
    if (consumerId === LLM_CONSUMER_COMMENT_TRANSLATION) {
      return state.commentBinding.copy()
    }
    if (consumerId === LLM_CONSUMER_MANGA_TRANSLATION) {
      return state.mangaBinding.copy()
    }
    throw new Error('Unknown LLM consumer')
  }

  static upsert(
    context: common.UIAbilityContext,
    candidate: LlmSourceProfile,
    apiKey?: string,
    expectedUpdatedAt?: number | null,
    codexTokens?: CodexOAuthTokenSet | null,
  ): Promise<LlmSourceProfile> {
    const isolated: LlmSourceProfile = candidate.copy()
    const tokens: CodexOAuthTokenSet | null | undefined = codexTokens?.copy() ?? codexTokens
    return LlmSourceProfileRepository.scheduler.enqueue(async (): Promise<LlmSourceProfile> => {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      const profiles: LlmSourceProfile[] = LlmSourceProfileRepository.readProfiles(store)
      const index: number = LlmSourceProfileRepository.indexOfProfile(
        profiles,
        isolated.sourceProfileId,
      )
      const existing: LlmSourceProfile | null = index < 0 ? null : profiles[index]
      // Verify the editor's own saved version inside the write queue before touching credentials.
      LlmSourceProfileRepository.requireEditVersion(existing, expectedUpdatedAt)
      const next: LlmSourceProfile = LlmSourceProfileRepository.prepareForUpsert(
        existing,
        isolated,
        Date.now(),
        tokens !== undefined && isolated.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL,
      )
      if (index < 0) {
        profiles.push(next)
      } else {
        profiles[index] = next
      }
      const encoded: string = LlmSourceProfileCodec.encode(profiles)
      if (apiKey !== undefined && next.sourceType === LLM_SOURCE_TYPE_OPENAI_COMPATIBLE) {
        LlmSourceSecretStore.updateApiKeyInStore(store, next.sourceProfileId, apiKey)
      }
      if (tokens !== undefined && next.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL) {
        LlmSourceSecretStore.updateCodexTokensInStore(store, next.sourceProfileId, tokens)
      }
      LlmSourceSecretStore.clearIncompatibleFromStore(
        store,
        next.sourceProfileId,
        next.sourceType,
      )
      store.putSync(StorageKeys.LLM_SOURCE_PROFILES, encoded)
      store.flushSync()
      LlmSourceProfileRepository.applyProfiles(profiles)
      return next.copy()
    })
  }

  /** Bindings intentionally survive deletion and then resolve to null; no first-source fallback exists. */
  static remove(
    context: common.UIAbilityContext,
    sourceProfileId: string,
    expectedUpdatedAt?: number,
  ): Promise<void> {
    const canonicalId: string = LlmSourceProfileContract.canonicalText(
      sourceProfileId,
      MAX_LLM_SOURCE_ID_CHARS,
    )
    if (canonicalId.length === 0 || canonicalId !== sourceProfileId) {
      return Promise.reject(new Error('LLM source profile ID is invalid'))
    }
    return LlmSourceProfileRepository.scheduler.enqueue(async (): Promise<void> => {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      const profiles: LlmSourceProfile[] = LlmSourceProfileRepository.readProfiles(store)
      const index: number = LlmSourceProfileRepository.indexOfProfile(profiles, canonicalId)
      LlmSourceProfileRepository.requireEditVersion(index < 0 ? null : profiles[index], expectedUpdatedAt)
      const remaining: LlmSourceProfile[] = []
      for (let index: number = 0; index < profiles.length; index++) {
        if (profiles[index].sourceProfileId !== canonicalId) {
          remaining.push(profiles[index])
        }
      }
      if (remaining.length === profiles.length) {
        return
      }
      if (remaining.length === 0) {
        store.deleteSync(StorageKeys.LLM_SOURCE_PROFILES)
      } else {
        store.putSync(StorageKeys.LLM_SOURCE_PROFILES, LlmSourceProfileCodec.encode(remaining))
      }
      LlmSourceSecretStore.removeAllFromStore(store, canonicalId)
      store.flushSync()
      LlmSourceProfileRepository.applyProfiles(remaining)
    })
  }

  private static requireEditVersion(existing: LlmSourceProfile | null, expected?: number | null): void {
    if (expected !== undefined && (existing?.updatedAt ?? null) !== expected) {
      throw new Error('llm_source_edit_conflict')
    }
  }

  static saveBinding(
    context: common.UIAbilityContext,
    binding: LlmConsumerBinding,
    selectedProfile?: LlmSourceProfile,
  ): Promise<void> {
    let isolated: LlmConsumerBinding
    try {
      isolated = binding.copy()
      LlmSourceProfileContract.validateBinding(isolated)
    } catch (error) {
      return Promise.reject(error as Error)
    }
    const selected: LlmSourceProfile | undefined = selectedProfile?.copy()
    return LlmSourceProfileRepository.scheduler.enqueue(async (): Promise<void> => {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      const profiles: LlmSourceProfile[] = LlmSourceProfileRepository.readProfiles(store)
      const index: number = LlmSourceProfileRepository.indexOfProfile(profiles, isolated.sourceProfileId)
      if (isolated.sourceProfileId.length > 0 && index < 0) {
        throw new Error('LLM source binding references a missing profile')
      }
      if (selected !== undefined && selected.sourceProfileId === isolated.sourceProfileId &&
        isolated.modelId.length > 0) {
        if (index < 0 || profiles[index].sourceRevision !== selected.sourceRevision ||
          profiles[index].modelDisabled(isolated.modelId)) {
          throw new Error('LLM model selection changed')
        }
        const current: LlmSourceProfile = profiles[index]
        if (!current.providerPresetId && current.sourceType === LLM_SOURCE_TYPE_OPENAI_COMPATIBLE) {
          LlmModelRoutes.bindConnection(current, LlmSourceSecretStore.readApiKeyFromStore(store, current.sourceProfileId))
          if (LlmModelRoutes.scope(current) !== LlmModelRoutes.scope(selected)) {
            throw new Error('LLM model selection changed')
          }
        }
        LlmModelRoutes.rememberSelected(store, selected, isolated.modelId)
      }
      const keys: string[] = LlmSourceProfileRepository.bindingKeys(isolated.consumerId)
      if (isolated.sourceProfileId.length > 0) {
        store.putSync(keys[0], isolated.sourceProfileId)
        if (isolated.modelId.length === 0) {
          store.deleteSync(keys[1])
        } else {
          store.putSync(keys[1], isolated.modelId)
        }
        if (isolated.reasoningEffort.length === 0) {
          store.deleteSync(keys[2])
        } else {
          store.putSync(keys[2], isolated.reasoningEffort)
        }
      } else {
        store.deleteSync(keys[0])
        store.deleteSync(keys[1])
        store.deleteSync(keys[2])
      }
      store.flushSync()
      LlmSourceProfileRepository.applyBinding(isolated)
    })
  }

  static resolve(
    profiles: LlmSourceProfile[],
    binding: LlmConsumerBinding,
  ): LlmSourceResolution | null {
    try {
      LlmSourceProfileContract.validateProfiles(profiles)
      LlmSourceProfileContract.validateBinding(binding)
    } catch (_error) {
      return null
    }
    if (!binding.configured()) {
      return null
    }
    const index: number = LlmSourceProfileRepository.indexOfProfile(
      profiles,
      binding.sourceProfileId,
    )
    if (index < 0) {
      return null
    }
    const value: LlmSourceResolution = new LlmSourceResolution()
    value.profile = profiles[index].copy()
    value.modelId = binding.modelId
    value.reasoningEffort = binding.reasoningEffort
    return value
  }

  static referencedConsumers(
    sourceProfileId: string,
    bindings: LlmConsumerBinding[],
  ): string[] {
    const consumers: string[] = []
    for (let index: number = 0; index < bindings.length; index++) {
      try {
        LlmSourceProfileContract.validateBinding(bindings[index])
        if (bindings[index].sourceProfileId === sourceProfileId &&
          consumers.indexOf(bindings[index].consumerId) < 0) {
          consumers.push(bindings[index].consumerId)
        }
      } catch (_error) {
        continue
      }
    }
    return consumers
  }

  static prepareForUpsert(
    existing: LlmSourceProfile | null,
    candidate: LlmSourceProfile,
    now: number,
    codexCredentialsChanged: boolean = false,
  ): LlmSourceProfile {
    if (!LlmSourceProfileContract.nonNegativeInteger(now)) {
      throw new Error('LLM source update time is invalid')
    }
    const next: LlmSourceProfile = candidate.copy()
    next.schemaVersion = LLM_SOURCE_PROFILE_SCHEMA_VERSION
    next.sourceProfileId = LlmSourceProfileContract.canonicalText(
      next.sourceProfileId,
      MAX_LLM_SOURCE_ID_CHARS,
    )
    next.displayName = LlmSourceProfileContract.canonicalText(
      next.displayName,
      MAX_LLM_SOURCE_NAME_CHARS,
    )
    next.baseUrl = LlmSourceProfileContract.canonicalText(next.baseUrl, MAX_LLM_SOURCE_URL_CHARS)
    next.accountIdentityHash = next.accountIdentityHash.trim().toLowerCase()
    if (existing === null) {
      next.sourceRevision = 1
      next.createdAt = now
      next.updatedAt = now
    } else {
      LlmSourceProfileContract.validateProfile(existing)
      next.sourceRevision = !codexCredentialsChanged && existing.requestIdentity() === next.requestIdentity()
        ? existing.sourceRevision
        : existing.sourceRevision + 1
      next.createdAt = existing.createdAt
      next.updatedAt = Math.max(now, existing.updatedAt + 1)
    }
    LlmSourceProfileContract.validateProfile(next)
    return next
  }

  private static readProfiles(store: preferences.Preferences): LlmSourceProfile[] {
    return LlmSourceProfileCodec.decode(
      store.getSync(StorageKeys.LLM_SOURCE_PROFILES, '') as string,
    )
  }

  private static readBinding(
    store: preferences.Preferences,
    consumerId: string,
  ): LlmConsumerBinding {
    const keys: string[] = LlmSourceProfileRepository.bindingKeys(consumerId)
    const binding: LlmConsumerBinding = new LlmConsumerBinding()
    binding.consumerId = consumerId
    binding.sourceProfileId = LlmSourceProfileContract.canonicalText(
      store.getSync(keys[0], '') as string,
      MAX_LLM_SOURCE_ID_CHARS,
    )
    binding.modelId = LlmSourceProfileContract.canonicalText(
      store.getSync(keys[1], '') as string,
      MAX_LLM_MODEL_ID_CHARS,
    )
    binding.reasoningEffort = LlmSourceProfileContract.canonicalText(
      store.getSync(keys[2], '') as string,
      16,
    )
    try {
      LlmSourceProfileContract.validateBinding(binding)
      return binding
    } catch (_error) {
      return LlmSourceProfileRepository.emptyBinding(consumerId)
    }
  }

  private static bindingKeys(consumerId: string): string[] {
    if (consumerId === LLM_CONSUMER_COMMENT_TRANSLATION) {
      return [
        StorageKeys.COMMENT_TRANSLATION_LLM_SOURCE_PROFILE,
        StorageKeys.COMMENT_TRANSLATION_LLM_MODEL,
        StorageKeys.COMMENT_TRANSLATION_LLM_REASONING_EFFORT,
      ]
    }
    if (consumerId === LLM_CONSUMER_MANGA_TRANSLATION) {
      return [
        StorageKeys.COMIC_TRANSLATION_LLM_SOURCE_PROFILE,
        StorageKeys.COMIC_TRANSLATION_LLM_MODEL,
        StorageKeys.COMIC_TRANSLATION_LLM_REASONING_EFFORT,
      ]
    }
    throw new Error('Unknown LLM consumer')
  }

  private static indexOfProfile(profiles: LlmSourceProfile[], sourceProfileId: string): number {
    for (let index: number = 0; index < profiles.length; index++) {
      if (profiles[index].sourceProfileId === sourceProfileId) {
        return index
      }
    }
    return -1
  }

  private static applyState(
    profiles: LlmSourceProfile[],
    commentBinding: LlmConsumerBinding,
    mangaBinding: LlmConsumerBinding,
  ): void {
    const state: LlmSourceProfilesState = connectLlmSourceProfiles()
    state.profiles = LlmSourceProfileCodec.copyProfiles(profiles)
    state.commentBinding = commentBinding.copy()
    state.mangaBinding = mangaBinding.copy()
  }

  private static applyProfiles(profiles: LlmSourceProfile[]): void {
    connectLlmSourceProfiles().profiles = LlmSourceProfileCodec.copyProfiles(profiles)
  }

  private static applyBinding(binding: LlmConsumerBinding): void {
    const state: LlmSourceProfilesState = connectLlmSourceProfiles()
    if (binding.consumerId === LLM_CONSUMER_COMMENT_TRANSLATION) {
      state.commentBinding = binding.copy()
      return
    }
    state.mangaBinding = binding.copy()
  }

  private static emptyBinding(consumerId: string): LlmConsumerBinding {
    const value: LlmConsumerBinding = new LlmConsumerBinding()
    value.consumerId = consumerId
    return value
  }
}
