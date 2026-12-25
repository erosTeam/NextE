import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { util } from '@kit.ArkTS'
import { StorageKeys } from '../constants/StorageKeys'
import { LlmSourceConnection } from '../model/LlmSourceProfile'
import { sha256Hex } from '../utils/Sha256'
import type { LlmQuota, QuotaLine } from './LlmQuota'

export interface QuotaSnapshot {
  identity: string
  lines: QuotaLine[]
  at: number
}

interface PendingQuota {
  query: LlmQuota
  result: Promise<QuotaSnapshot>
  persist: boolean
  id: string
}

type QuotaSnapshotMap = Record<string, QuotaSnapshot>

// Device-local only (excluded from backup/sync).
// The same preset may have several keys; a rename must not invalidate the balance.
export class LlmQuotaCache {
  private static pending: Map<string, PendingQuota> = new Map<string, PendingQuota>()
  private static memory: Map<string, QuotaSnapshot> = new Map<string, QuotaSnapshot>()

  static identity(source: LlmSourceConnection): string {
    const p = source.profile
    try {
      return sha256Hex(new util.TextEncoder().encodeInto(JSON.stringify([
        p.sourceProfileId,
        p.providerPresetId,
        p.baseUrl,
        source.apiKey,
      ])))
    } catch (_) {
      return ''
    }
  }

  private static readAll(ctx: common.UIAbilityContext): QuotaSnapshotMap {
    try {
      const store: preferences.Preferences = preferences.getPreferencesSync(
        ctx,
        { name: StorageKeys.STORE_SETTINGS },
      )
      const raw: string = store.getSync(StorageKeys.LLM_SOURCE_QUOTA_CACHE, '') as string
      if (raw.length === 0 || raw.length > 524288) {
        return {}
      }
      const parsed: QuotaSnapshotMap = JSON.parse(raw) as QuotaSnapshotMap
      if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
        return {}
      }
      return parsed
    } catch (_) {
      return {}
    }
  }

  private static writeAll(ctx: common.UIAbilityContext, map: QuotaSnapshotMap): Promise<void> {
    try {
      const store: preferences.Preferences = preferences.getPreferencesSync(
        ctx,
        { name: StorageKeys.STORE_SETTINGS },
      )
      if (Object.keys(map).length === 0) {
        store.deleteSync(StorageKeys.LLM_SOURCE_QUOTA_CACHE)
      } else {
        store.putSync(StorageKeys.LLM_SOURCE_QUOTA_CACHE, JSON.stringify(map))
      }
      return store.flush().catch(() => {})
    } catch (_) {
      return Promise.resolve()
    }
  }

  static read(ctx: common.UIAbilityContext, id: string, identity: string): QuotaSnapshot | undefined {
    if (identity.length === 0) {
      return undefined
    }
    const current: QuotaSnapshot | undefined = LlmQuotaCache.memory.get(id)
    if (current !== undefined && current.identity === identity) {
      return current
    }
    try {
      const all: QuotaSnapshotMap = LlmQuotaCache.readAll(ctx)
      const snapshot: QuotaSnapshot | undefined = all[id]
      if (snapshot === undefined || snapshot.identity !== identity ||
        !Number.isFinite(snapshot.at) || snapshot.at <= 0 ||
        !Array.isArray(snapshot.lines) || snapshot.lines.length === 0 ||
        snapshot.lines.length > 64 ||
        !snapshot.lines.every((line: QuotaLine): boolean => !!line &&
          typeof line.label === 'string' && typeof line.value === 'string' &&
          Number.isFinite(line.reset))) {
        return undefined
      }
      LlmQuotaCache.memory.set(id, snapshot)
      return snapshot
    } catch (_) {
      return undefined
    }
  }

  // A committed request outlives the editor. Reopening joins it instead of
  // sending the same key twice. An abandoned draft can never populate storage.
  static refresh(
    ctx: common.UIAbilityContext,
    source: LlmSourceConnection,
    query: LlmQuota,
    persist: boolean,
  ): Promise<QuotaSnapshot> {
    const id: string = source.profile.sourceProfileId
    const identity: string = LlmQuotaCache.identity(source)
    if (identity.length === 0) {
      return Promise.reject(new Error('invalid'))
    }
    const existing: PendingQuota | undefined = LlmQuotaCache.pending.get(identity)
    if (existing !== undefined) {
      if (persist) {
        existing.persist = true
      }
      return existing.result
    }
    const previous: QuotaSnapshot | undefined = LlmQuotaCache.read(ctx, id, identity)
    const result: Promise<QuotaSnapshot> = query.query(source).then((lines: QuotaLine[]): QuotaSnapshot => {
      const request: PendingQuota | undefined = LlmQuotaCache.pending.get(identity)
      if (request?.query !== query) {
        throw new Error('cancelled')
      }
      const snapshot: QuotaSnapshot = {
        identity: identity,
        at: Date.now(),
        lines: previous !== undefined
          ? query.combine(source.profile.providerPresetId, lines, previous.lines, previous.at)
          : lines,
      }
      if (request.persist) {
        void LlmQuotaCache.write(ctx, id, snapshot)
      }
      return snapshot
    }).finally((): void => {
      if (LlmQuotaCache.pending.get(identity)?.query === query) {
        LlmQuotaCache.pending.delete(identity)
      }
    })
    LlmQuotaCache.pending.set(identity, { id: id, persist: persist, query: query, result: result })
    return result
  }

  static discardDraft(identity: string): void {
    const request: PendingQuota | undefined = LlmQuotaCache.pending.get(identity)
    if (request !== undefined && !request.persist) {
      LlmQuotaCache.pending.delete(identity)
      request.query.cancel()
    }
  }

  static saveConnection(
    ctx: common.UIAbilityContext,
    source: LlmSourceConnection,
    identity: string,
    snapshot?: QuotaSnapshot,
  ): void {
    const id: string = source.profile.sourceProfileId
    const request: PendingQuota | undefined = LlmQuotaCache.pending.get(identity)
    if (request !== undefined) {
      request.persist = true
    }
    const value: QuotaSnapshot | undefined = snapshot?.identity === identity
      ? snapshot
      : LlmQuotaCache.read(ctx, id, identity)
    void LlmQuotaCache.write(ctx, id, value, identity)
  }

  static async write(
    ctx: common.UIAbilityContext,
    id: string,
    value?: QuotaSnapshot,
    keepIdentity: string = '',
  ): Promise<void> {
    const cancelledKeys: string[] = []
    LlmQuotaCache.pending.forEach((pending: PendingQuota, key: string): void => {
      if (pending.id === id && key !== (value?.identity ?? keepIdentity) &&
        (pending.persist || (value === undefined && keepIdentity.length === 0))) {
        cancelledKeys.push(key)
      }
    })
    for (let i: number = 0; i < cancelledKeys.length; i++) {
      const key: string = cancelledKeys[i]
      const pending: PendingQuota | undefined = LlmQuotaCache.pending.get(key)
      LlmQuotaCache.pending.delete(key)
      pending?.query.cancel()
    }
    if (value !== undefined) {
      LlmQuotaCache.memory.set(id, value)
    } else {
      LlmQuotaCache.memory.delete(id)
    }
    const all: QuotaSnapshotMap = LlmQuotaCache.readAll(ctx)
    const next: QuotaSnapshotMap = {}
    const keys: string[] = Object.keys(all)
    for (let i: number = 0; i < keys.length; i++) {
      if (keys[i] !== id) {
        next[keys[i]] = all[keys[i]]
      }
    }
    if (value !== undefined) {
      next[id] = value
    }
    await LlmQuotaCache.writeAll(ctx, next)
  }
}
