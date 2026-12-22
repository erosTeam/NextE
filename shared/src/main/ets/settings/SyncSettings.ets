import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { StorageKeys } from '../constants/StorageKeys'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { TestLayoutIsolation } from './TestLayoutIsolation'
import {
  SYNC_STATUS_FAILED,
  SYNC_STATUS_IDLE,
  SYNC_STATUS_OK,
  connectSyncSettings,
} from '../state/SyncSettingsState'
import { SyncDatasetSelection } from '../sync/SyncTypes'

const WEBDAV_CONFIG_PERSIST_DELAY_MS: number = 250

/**
 * Serializes a latest-value settings write. An active write is allowed to finish, then the newest
 * pending snapshot follows it so an older asynchronous Preferences continuation cannot win.
 */
export class WebDavConfigPersistScheduler {
  private readonly delayMs: number
  private timer: number = -1
  private pendingWrite: (() => Promise<void>) | null = null
  private writeTail: Promise<void> = Promise.resolve()

  constructor(delayMs: number = WEBDAV_CONFIG_PERSIST_DELAY_MS) {
    this.delayMs = delayMs >= 0 ? delayMs : 0
  }

  schedule(write: () => Promise<void>): void {
    this.pendingWrite = write
    if (this.timer >= 0) {
      clearTimeout(this.timer)
    }
    this.timer = setTimeout(() => {
      this.timer = -1
      this.flush()
    }, this.delayMs)
  }

  flush(): Promise<void> {
    if (this.timer >= 0) {
      clearTimeout(this.timer)
      this.timer = -1
    }
    const write: (() => Promise<void>) | null = this.pendingWrite
    if (write === null) {
      return this.writeTail
    }
    this.pendingWrite = null
    this.writeTail = this.writeTail.then(write, write)
    return this.writeTail
  }
}

class WebDavConfigSnapshot {
  webdavUrl: string = ''
  webdavUsername: string = ''
  webdavPassword: string = ''
  webdavEnabled: boolean = false
}

export class SyncSettingsSnapshot {
  webdavUrl: string = ''
  webdavUsername: string = ''
  webdavPassword: string = ''
  webdavEnabled: boolean = false
  datasetReadProgress: boolean = true
  datasetViewedHistory: boolean = true
  datasetLocalFavorites: boolean = true
  datasetSearchHistory: boolean = true
  datasetLocalBlock: boolean = true
  datasetCustomProfiles: boolean = true
  lastRunAt: number = 0
  lastStatus: string = SYNC_STATUS_IDLE
  lastDetail: string = ''
  huaweiCloudEnabled: boolean = false
  huaweiCloudLastRunAt: number = 0
  huaweiCloudLastStatus: string = SYNC_STATUS_IDLE
  huaweiCloudLastDetail: string = ''
  huaweiCloudLastCloudDisabled: boolean = false
}

/** Sync provider settings. WebDAV password is intentionally local-only and never exported. */
export class SyncSettings {
  private static readonly webDavConfigPersistScheduler: WebDavConfigPersistScheduler =
    new WebDavConfigPersistScheduler()

  static apply(snapshot: SyncSettingsSnapshot): void {
    const state = connectSyncSettings()
    state.webdavUrl = snapshot.webdavUrl
    state.webdavUsername = snapshot.webdavUsername
    state.webdavPassword = snapshot.webdavPassword
    state.webdavEnabled = snapshot.webdavEnabled
    state.datasetReadProgress = snapshot.datasetReadProgress
    state.datasetViewedHistory = snapshot.datasetViewedHistory
    state.datasetLocalFavorites = snapshot.datasetLocalFavorites
    state.datasetSearchHistory = snapshot.datasetSearchHistory
    state.datasetLocalBlock = snapshot.datasetLocalBlock
    state.datasetCustomProfiles = snapshot.datasetCustomProfiles
    state.lastRunAt = Math.max(0, snapshot.lastRunAt)
    state.lastStatus = SyncSettings.normalizeStatus(snapshot.lastStatus)
    state.lastDetail = SyncSettings.normalizeDetail(snapshot.lastDetail)
    state.huaweiCloudEnabled = snapshot.huaweiCloudEnabled
    state.huaweiCloudLastRunAt = Math.max(0, snapshot.huaweiCloudLastRunAt)
    state.huaweiCloudLastStatus = SyncSettings.normalizeStatus(snapshot.huaweiCloudLastStatus)
    state.huaweiCloudLastDetail = SyncSettings.normalizeDetail(snapshot.huaweiCloudLastDetail)
    state.huaweiCloudLastCloudDisabled = snapshot.huaweiCloudLastCloudDisabled
  }

  static current(): SyncSettingsSnapshot {
    const state = connectSyncSettings()
    const snapshot = new SyncSettingsSnapshot()
    snapshot.webdavUrl = state.webdavUrl
    snapshot.webdavUsername = state.webdavUsername
    snapshot.webdavPassword = state.webdavPassword
    snapshot.webdavEnabled = state.webdavEnabled
    snapshot.datasetReadProgress = state.datasetReadProgress
    snapshot.datasetViewedHistory = state.datasetViewedHistory
    snapshot.datasetLocalFavorites = state.datasetLocalFavorites
    snapshot.datasetSearchHistory = state.datasetSearchHistory
    snapshot.datasetLocalBlock = state.datasetLocalBlock
    snapshot.datasetCustomProfiles = state.datasetCustomProfiles
    snapshot.lastRunAt = state.lastRunAt
    snapshot.lastStatus = SyncSettings.normalizeStatus(state.lastStatus)
    snapshot.lastDetail = SyncSettings.normalizeDetail(state.lastDetail)
    snapshot.huaweiCloudEnabled = state.huaweiCloudEnabled
    snapshot.huaweiCloudLastRunAt = state.huaweiCloudLastRunAt
    snapshot.huaweiCloudLastStatus = SyncSettings.normalizeStatus(state.huaweiCloudLastStatus)
    snapshot.huaweiCloudLastDetail = SyncSettings.normalizeDetail(state.huaweiCloudLastDetail)
    snapshot.huaweiCloudLastCloudDisabled = state.huaweiCloudLastCloudDisabled
    return snapshot
  }

  static selection(snapshot: SyncSettingsSnapshot): SyncDatasetSelection {
    const selection = new SyncDatasetSelection()
    selection.readProgress = snapshot.datasetReadProgress
    selection.viewedHistory = snapshot.datasetViewedHistory
    selection.localFavorites = snapshot.datasetLocalFavorites
    selection.searchHistory = snapshot.datasetSearchHistory
    selection.localBlock = snapshot.datasetLocalBlock
    selection.imageBlock = snapshot.datasetLocalBlock
    selection.customProfiles = snapshot.datasetCustomProfiles
    return selection
  }

  static async restore(context: common.UIAbilityContext): Promise<void> {
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
      const snapshot = new SyncSettingsSnapshot()
      snapshot.webdavUrl = store.getSync(StorageKeys.SYNC_WEBDAV_URL, '') as string
      snapshot.webdavUsername = store.getSync(StorageKeys.SYNC_WEBDAV_USERNAME, '') as string
      snapshot.webdavPassword = store.getSync(StorageKeys.SYNC_WEBDAV_PASSWORD, '') as string
      snapshot.webdavEnabled =
        store.getSync(StorageKeys.SYNC_WEBDAV_ENABLED, snapshot.webdavUrl.trim().length > 0) as boolean
      snapshot.datasetReadProgress =
        store.getSync(StorageKeys.SYNC_DATASET_READ_PROGRESS, true) as boolean
      snapshot.datasetViewedHistory =
        store.getSync(StorageKeys.SYNC_DATASET_VIEWED_HISTORY, true) as boolean
      snapshot.datasetLocalFavorites =
        store.getSync(StorageKeys.SYNC_DATASET_LOCAL_FAVORITES, true) as boolean
      snapshot.datasetSearchHistory =
        store.getSync(StorageKeys.SYNC_DATASET_SEARCH_HISTORY, true) as boolean
      snapshot.datasetLocalBlock =
        store.getSync(StorageKeys.SYNC_DATASET_LOCAL_BLOCK, true) as boolean
      snapshot.datasetCustomProfiles =
        store.getSync(StorageKeys.SYNC_DATASET_CUSTOM_PROFILES, true) as boolean
      snapshot.lastRunAt = store.getSync(StorageKeys.SYNC_LAST_RUN_AT, 0) as number
      snapshot.lastStatus = store.getSync(StorageKeys.SYNC_LAST_STATUS, SYNC_STATUS_IDLE) as string
      snapshot.lastDetail = store.getSync(StorageKeys.SYNC_LAST_DETAIL, '') as string
      snapshot.huaweiCloudEnabled =
        store.getSync(StorageKeys.SYNC_HUAWEI_CLOUD_ENABLED, false) as boolean
      snapshot.huaweiCloudLastRunAt =
        store.getSync(StorageKeys.SYNC_HUAWEI_CLOUD_LAST_RUN_AT, 0) as number
      snapshot.huaweiCloudLastStatus =
        store.getSync(StorageKeys.SYNC_HUAWEI_CLOUD_LAST_STATUS, SYNC_STATUS_IDLE) as string
      snapshot.huaweiCloudLastDetail =
        store.getSync(StorageKeys.SYNC_HUAWEI_CLOUD_LAST_DETAIL, '') as string
      snapshot.huaweiCloudLastCloudDisabled =
        store.getSync(StorageKeys.SYNC_HUAWEI_CLOUD_LAST_CLOUD_DISABLED, false) as boolean
      SyncSettings.apply(snapshot)
      DiagnosticLogger.info(
        'sync',
        'sync_settings_restore',
        `huaweiCloud=${snapshot.huaweiCloudEnabled},localBlock=${snapshot.datasetLocalBlock}`,
      )
    } catch (error) {
      DiagnosticLogger.warn('settings', 'sync_restore_failed', (error as Error).message)
      SyncSettings.apply(new SyncSettingsSnapshot())
    }
  }

  static async save(context: common.UIAbilityContext, snapshot: SyncSettingsSnapshot): Promise<void> {
    snapshot.webdavUrl = snapshot.webdavUrl.trim()
    snapshot.webdavUsername = snapshot.webdavUsername.trim()
    snapshot.lastRunAt = Math.max(0, snapshot.lastRunAt)
    snapshot.lastStatus = SyncSettings.normalizeStatus(snapshot.lastStatus)
    snapshot.lastDetail = SyncSettings.normalizeDetail(snapshot.lastDetail)
    snapshot.huaweiCloudLastRunAt = Math.max(0, snapshot.huaweiCloudLastRunAt)
    snapshot.huaweiCloudLastStatus = SyncSettings.normalizeStatus(snapshot.huaweiCloudLastStatus)
    snapshot.huaweiCloudLastDetail = SyncSettings.normalizeDetail(snapshot.huaweiCloudLastDetail)
    SyncSettings.apply(snapshot)
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
      store.putSync(StorageKeys.SYNC_WEBDAV_URL, snapshot.webdavUrl)
      store.putSync(StorageKeys.SYNC_WEBDAV_USERNAME, snapshot.webdavUsername)
      store.putSync(StorageKeys.SYNC_WEBDAV_ENABLED, snapshot.webdavEnabled)
      store.putSync(StorageKeys.SYNC_WEBDAV_PASSWORD, snapshot.webdavPassword)
      store.putSync(StorageKeys.SYNC_DATASET_READ_PROGRESS, snapshot.datasetReadProgress)
      store.putSync(StorageKeys.SYNC_DATASET_VIEWED_HISTORY, snapshot.datasetViewedHistory)
      store.putSync(StorageKeys.SYNC_DATASET_LOCAL_FAVORITES, snapshot.datasetLocalFavorites)
      store.putSync(StorageKeys.SYNC_DATASET_SEARCH_HISTORY, snapshot.datasetSearchHistory)
      store.putSync(StorageKeys.SYNC_DATASET_LOCAL_BLOCK, snapshot.datasetLocalBlock)
      store.putSync(StorageKeys.SYNC_DATASET_CUSTOM_PROFILES, snapshot.datasetCustomProfiles)
      store.putSync(StorageKeys.SYNC_LAST_RUN_AT, snapshot.lastRunAt)
      store.putSync(StorageKeys.SYNC_LAST_STATUS, snapshot.lastStatus)
      store.putSync(StorageKeys.SYNC_LAST_DETAIL, snapshot.lastDetail)
      store.putSync(StorageKeys.SYNC_HUAWEI_CLOUD_ENABLED, snapshot.huaweiCloudEnabled)
      store.putSync(StorageKeys.SYNC_HUAWEI_CLOUD_LAST_RUN_AT, snapshot.huaweiCloudLastRunAt)
      store.putSync(StorageKeys.SYNC_HUAWEI_CLOUD_LAST_STATUS, snapshot.huaweiCloudLastStatus)
      store.putSync(StorageKeys.SYNC_HUAWEI_CLOUD_LAST_DETAIL, snapshot.huaweiCloudLastDetail)
      store.putSync(
        StorageKeys.SYNC_HUAWEI_CLOUD_LAST_CLOUD_DISABLED,
        snapshot.huaweiCloudLastCloudDisabled,
      )
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'sync_save_failed', (error as Error).message)
    }
  }

  /**
   * Applies WebDAV edits immediately, but coalesces their local durable write. This intentionally
   * excludes dataset and run-status keys so typing configuration cannot replay a stale full snapshot.
   */
  static saveWebDavConfig(context: common.UIAbilityContext, snapshot: SyncSettingsSnapshot): void {
    const config: WebDavConfigSnapshot = SyncSettings.webDavConfig(snapshot)
    SyncSettings.applyWebDavConfig(config)
    SyncSettings.webDavConfigPersistScheduler.schedule(
      (): Promise<void> => SyncSettings.writeWebDavConfig(context, config),
    )
  }

  /** Force the newest WebDAV configuration through the same serialized write path. */
  static async flushWebDavConfig(
    context: common.UIAbilityContext,
    snapshot: SyncSettingsSnapshot,
  ): Promise<void> {
    SyncSettings.saveWebDavConfig(context, snapshot)
    await SyncSettings.webDavConfigPersistScheduler.flush()
  }

  static async markRun(
    context: common.UIAbilityContext,
    status: string,
    detail: string = '',
    timeMs: number = Date.now(),
  ): Promise<void> {
    const state = connectSyncSettings()
    state.lastRunAt = Math.max(0, timeMs)
    state.lastStatus = SyncSettings.normalizeStatus(status)
    state.lastDetail =
      state.lastStatus === SYNC_STATUS_FAILED ? SyncSettings.normalizeDetail(detail) : ''
    await SyncSettings.saveRunStatus(context, state.lastRunAt, state.lastStatus, state.lastDetail)
  }

  static async markHuaweiCloudRun(
    context: common.UIAbilityContext,
    status: string,
    cloudDisabled: boolean = false,
    detail: string = '',
    timeMs: number = Date.now(),
  ): Promise<void> {
    const state = connectSyncSettings()
    state.huaweiCloudLastRunAt = Math.max(0, timeMs)
    state.huaweiCloudLastStatus = SyncSettings.normalizeStatus(status)
    state.huaweiCloudLastDetail =
      state.huaweiCloudLastStatus === SYNC_STATUS_FAILED ? SyncSettings.normalizeDetail(detail) : ''
    state.huaweiCloudLastCloudDisabled = cloudDisabled
    await SyncSettings.saveHuaweiCloudRunStatus(
      context,
      state.huaweiCloudLastRunAt,
      state.huaweiCloudLastStatus,
      state.huaweiCloudLastCloudDisabled,
      state.huaweiCloudLastDetail,
    )
  }

  static configured(snapshot: SyncSettingsSnapshot): boolean {
    return snapshot.webdavEnabled && snapshot.webdavUrl.trim().length > 0
  }

  static normalizeStatus(status: string): string {
    if (status === SYNC_STATUS_OK || status === SYNC_STATUS_FAILED) {
      return status
    }
    return SYNC_STATUS_IDLE
  }

  private static normalizeDetail(detail: string): string {
    const trimmed: string = detail.trim()
    if (trimmed.length > 240) {
      return trimmed.substring(0, 240)
    }
    return trimmed
  }

  private static webDavConfig(snapshot: SyncSettingsSnapshot): WebDavConfigSnapshot {
    const config = new WebDavConfigSnapshot()
    config.webdavUrl = snapshot.webdavUrl.trim()
    config.webdavUsername = snapshot.webdavUsername.trim()
    config.webdavPassword = snapshot.webdavPassword
    config.webdavEnabled = snapshot.webdavEnabled
    return config
  }

  private static applyWebDavConfig(config: WebDavConfigSnapshot): void {
    const state = connectSyncSettings()
    state.webdavUrl = config.webdavUrl
    state.webdavUsername = config.webdavUsername
    state.webdavPassword = config.webdavPassword
    state.webdavEnabled = config.webdavEnabled
  }

  private static async writeWebDavConfig(
    context: common.UIAbilityContext,
    config: WebDavConfigSnapshot,
  ): Promise<void> {
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
      let changed: boolean = false
      if ((store.getSync(StorageKeys.SYNC_WEBDAV_URL, '') as string) !== config.webdavUrl) {
        store.putSync(StorageKeys.SYNC_WEBDAV_URL, config.webdavUrl)
        changed = true
      }
      if ((store.getSync(StorageKeys.SYNC_WEBDAV_USERNAME, '') as string) !== config.webdavUsername) {
        store.putSync(StorageKeys.SYNC_WEBDAV_USERNAME, config.webdavUsername)
        changed = true
      }
      if ((store.getSync(StorageKeys.SYNC_WEBDAV_PASSWORD, '') as string) !== config.webdavPassword) {
        store.putSync(StorageKeys.SYNC_WEBDAV_PASSWORD, config.webdavPassword)
        changed = true
      }
      if ((store.getSync(StorageKeys.SYNC_WEBDAV_ENABLED, false) as boolean) !== config.webdavEnabled) {
        store.putSync(StorageKeys.SYNC_WEBDAV_ENABLED, config.webdavEnabled)
        changed = true
      }
      if (changed) {
        await store.flush()
      }
    } catch (error) {
      DiagnosticLogger.warn('settings', 'sync_webdav_config_save_failed', (error as Error).message)
    }
  }

  private static async saveRunStatus(
    context: common.UIAbilityContext,
    lastRunAt: number,
    lastStatus: string,
    lastDetail: string,
  ): Promise<void> {
    if (TestLayoutIsolation.isEnabled()) {
      // ohosTest isolation: the product's own startup sync scheduler still updates its in-memory
      // state, but its run-status writes stay in the process-local overlay so the real product
      // entry preferences file stays byte-identical across the test run.
      TestLayoutIsolation.putNumber(StorageKeys.SYNC_LAST_RUN_AT, lastRunAt)
      TestLayoutIsolation.putString(StorageKeys.SYNC_LAST_STATUS, lastStatus)
      TestLayoutIsolation.putString(StorageKeys.SYNC_LAST_DETAIL, lastDetail)
      return
    }
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
      store.putSync(StorageKeys.SYNC_LAST_RUN_AT, lastRunAt)
      store.putSync(StorageKeys.SYNC_LAST_STATUS, lastStatus)
      store.putSync(StorageKeys.SYNC_LAST_DETAIL, lastDetail)
      await store.flush()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'sync_run_status_save_failed', (error as Error).message)
    }
  }

  private static async saveHuaweiCloudRunStatus(
    context: common.UIAbilityContext,
    lastRunAt: number,
    lastStatus: string,
    cloudDisabled: boolean,
    lastDetail: string,
  ): Promise<void> {
    if (TestLayoutIsolation.isEnabled()) {
      TestLayoutIsolation.putNumber(StorageKeys.SYNC_HUAWEI_CLOUD_LAST_RUN_AT, lastRunAt)
      TestLayoutIsolation.putString(StorageKeys.SYNC_HUAWEI_CLOUD_LAST_STATUS, lastStatus)
      TestLayoutIsolation.putString(StorageKeys.SYNC_HUAWEI_CLOUD_LAST_DETAIL, lastDetail)
      TestLayoutIsolation.putBoolean(StorageKeys.SYNC_HUAWEI_CLOUD_LAST_CLOUD_DISABLED, cloudDisabled)
      return
    }
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
      store.putSync(StorageKeys.SYNC_HUAWEI_CLOUD_LAST_RUN_AT, lastRunAt)
      store.putSync(StorageKeys.SYNC_HUAWEI_CLOUD_LAST_STATUS, lastStatus)
      store.putSync(StorageKeys.SYNC_HUAWEI_CLOUD_LAST_DETAIL, lastDetail)
      store.putSync(StorageKeys.SYNC_HUAWEI_CLOUD_LAST_CLOUD_DISABLED, cloudDisabled)
      await store.flush()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'sync_huawei_cloud_run_status_save_failed', (error as Error).message)
    }
  }
}
