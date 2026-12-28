import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { StorageKeys } from '../constants/StorageKeys'
import { LlmGenerationRoute, LlmModelRoutes } from '../model/LlmModelRoutes'
import { LlmSourceConnection } from '../model/LlmSourceProfile'
import { LlmQuotaCache } from './LlmQuotaCache'

export interface CheckReceipt {
  model: string
  result: string
  at: number
  elapsed: number
}

interface CheckStore {
  version?: number
  identity: string
  results: CheckReceipt[]
}

type CheckStoreMap = Record<string, CheckStore>

const CHECK_LIMIT: number = 64
const CREDENTIAL_CHECK_VERSION: number = 2
const GLM_GENERAL_SUFFIX: string = ':glm-general'

// Only local summary codes, model IDs and timings. Never save headers, bodies,
// errors from the provider, tokens or the endpoint. A rename keeps the receipts.
export class LlmCheckHistory {
  static identity(source: LlmSourceConnection): string {
    const principal: string = LlmQuotaCache.identity(source)
    if (principal.length === 0) {
      return ''
    }
    const profile = source.profile
    return JSON.stringify([principal, profile.sourceType, profile.accountIdentityHash, profile.capabilities])
  }

  static record(previous: CheckReceipt[], receipt: CheckReceipt): CheckReceipt[] {
    const next: CheckReceipt[] = previous.filter(
      (item: CheckReceipt): boolean => item.model !== receipt.model,
    )
    next.unshift(receipt)
    if (next.length > CHECK_LIMIT) {
      next.splice(next[next.length - 1].model.length > 0 ? next.length - 1 : next.length - 2, 1)
    }
    return next
  }

  private static readAll(context: common.UIAbilityContext): CheckStoreMap {
    try {
      const store: preferences.Preferences = preferences.getPreferencesSync(
        context,
        { name: StorageKeys.STORE_SETTINGS },
      )
      const raw: string = store.getSync(StorageKeys.LLM_SOURCE_CHECK_HISTORY, '') as string
      if (raw.length === 0 || raw.length > 524288) {
        return {}
      }
      const parsed: CheckStoreMap = JSON.parse(raw) as CheckStoreMap
      if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
        return {}
      }
      return parsed
    } catch (_) {
      return {}
    }
  }

  private static writeAll(context: common.UIAbilityContext, map: CheckStoreMap): void {
    try {
      const store: preferences.Preferences = preferences.getPreferencesSync(
        context,
        { name: StorageKeys.STORE_SETTINGS },
      )
      if (Object.keys(map).length === 0) {
        store.deleteSync(StorageKeys.LLM_SOURCE_CHECK_HISTORY)
      } else {
        store.putSync(StorageKeys.LLM_SOURCE_CHECK_HISTORY, JSON.stringify(map))
      }
      void store.flush().catch(() => {})
    } catch (_) {
      /* A diagnostic receipt must not prevent saving a connection. */
    }
  }

  static read(context: common.UIAbilityContext, source: LlmSourceConnection): CheckReceipt[] {
    try {
      const all: CheckStoreMap = LlmCheckHistory.readAll(context)
      const data: CheckStore | undefined = all[source.profile.sourceProfileId]
      const identity: string = LlmCheckHistory.identity(source)
      const testedGeneral: boolean = data?.identity === identity + GLM_GENERAL_SUFFIX
      if (data === undefined || identity.length === 0 ||
        (data.identity !== identity && !testedGeneral) ||
        !Array.isArray(data.results) || data.results.length > CHECK_LIMIT) {
        return []
      }
      const profile = source.profile
      const testedProfile = testedGeneral === (profile.glmGeneral === true) ? profile : profile.copy()
      if (testedProfile !== profile) testedProfile.glmGeneral = testedGeneral
      const valid: CheckReceipt[] = data.results.filter((item: CheckReceipt): boolean =>
        // Pre-v2 connection receipts could describe only a catalog. Model tests are unchanged.
        !!item && typeof item.model === 'string' &&
        (item.model.length > 0 || data.version === CREDENTIAL_CHECK_VERSION) &&
        typeof item.result === 'string' && /^[a-z]+$/.test(item.result) &&
        Number.isFinite(item.at) && item.at > 0 &&
        Number.isFinite(item.elapsed) && item.elapsed >= 0)
      // A route change only invalidates trials that used a different generation API or URL.
      if (testedProfile === profile) return valid
      return valid.filter((item: CheckReceipt): boolean => {
        if (item.model.length === 0) return true
        const before: LlmGenerationRoute = LlmModelRoutes.generation(testedProfile, item.model)
        const after: LlmGenerationRoute = LlmModelRoutes.generation(profile, item.model)
        return before.api === after.api && before.baseUrl === after.baseUrl
      })
    } catch (_) {
      return []
    }
  }

  static clear(context: common.UIAbilityContext, id: string): void {
    const all: CheckStoreMap = LlmCheckHistory.readAll(context)
    const next: CheckStoreMap = {}
    const keys: string[] = Object.keys(all)
    for (let i: number = 0; i < keys.length; i++) {
      if (keys[i] !== id) {
        next[keys[i]] = all[keys[i]]
      }
    }
    LlmCheckHistory.writeAll(context, next)
  }

  static save(
    context: common.UIAbilityContext,
    source: LlmSourceConnection,
    results: CheckReceipt[],
  ): void {
    const id: string = source.profile.sourceProfileId
    const identity: string = LlmCheckHistory.identity(source)
    const all: CheckStoreMap = LlmCheckHistory.readAll(context)
    const next: CheckStoreMap = {}
    const keys: string[] = Object.keys(all)
    for (let i: number = 0; i < keys.length; i++) {
      if (keys[i] !== id) {
        next[keys[i]] = all[keys[i]]
      }
    }
    if (identity.length > 0 && results.length > 0) {
      const data: CheckStore = {
        identity: source.profile.glmGeneral === true ? identity + GLM_GENERAL_SUFFIX : identity,
        results: results,
        version: CREDENTIAL_CHECK_VERSION,
      }
      next[id] = data
    }
    LlmCheckHistory.writeAll(context, next)
  }
}
