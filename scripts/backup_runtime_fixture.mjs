import { DatabaseSync } from 'node:sqlite'
import { createCipheriv, createDecipheriv, createHash, pbkdf2Sync, randomBytes } from 'node:crypto'
import { loadShared } from './load_shared_ets.mjs'

const util = {
  TextEncoder: class { encodeInto(text) { return Buffer.from(text) } },
  TextDecoder: { create: () => ({ decodeToString: bytes => Buffer.from(bytes).toString() }) },
  Base64Helper: class {
    encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64') }
    decodeSync(text) { return Buffer.from(text, 'base64') }
  },
}
const cryptoFramework = {
  CryptoMode: { ENCRYPT_MODE: 1, DECRYPT_MODE: 2 },
  createRandom: () => ({ generateRandomSync: n => ({ data: randomBytes(n) }) }),
  createSymKeyGenerator: () => ({ convertKeySync: blob => blob.data }),
  createKdf: () => ({
    generateSecretSync: s => ({ data: pbkdf2Sync(s.password, s.salt, s.iterations, s.keySize, 'sha256') }),
  }),
  createMd() {
    const hash = createHash('sha256')
    return { updateSync: blob => hash.update(blob.data), digestSync: () => ({ data: hash.digest() }) }
  },
  createCipher() {
    let engine, encrypt
    return {
      initSync(mode, key, params) {
        encrypt = mode === cryptoFramework.CryptoMode.ENCRYPT_MODE
        engine = (encrypt ? createCipheriv : createDecipheriv)('aes-256-gcm', key, params.iv.data)
        engine.setAAD(params.aad.data)
        if (!encrypt) engine.setAuthTag(params.authTag.data)
      },
      updateSync: blob => ({ data: engine.update(blob.data) }),
      doFinalSync() {
        const tail = engine.final()
        return { data: encrypt ? Buffer.concat([tail, engine.getAuthTag()]) : tail }
      },
    }
  },
}

function rdb(db) {
  return {
    version: 0,
    beginTransaction: () => db.exec('BEGIN'),
    commit: () => db.exec('COMMIT'),
    rollBack: () => db.exec('ROLLBACK'),
    executeSql(sql, args = []) { db.prepare(sql).run(...args) },
    batchInsert(table, rows) {
      const keys = Object.keys(rows[0])
      const insert = db.prepare('INSERT INTO ' + table + '(' + keys + ') VALUES (' + keys.map(() => '?') + ')')
      for (const row of rows) insert.run(...keys.map(k => row[k]))
      return rows.length
    },
    querySql(sql, args = []) {
      const stmt = db.prepare(sql)
      const columns = stmt.columns().map(c => c.name)
      const rows = stmt.all(...args)
      let index = -1
      const value = i => rows[index][columns[i]]
      return {
        rowCount: rows.length,
        getColumnIndex: name => columns.indexOf(name),
        goToNextRow: () => ++index < rows.length,
        isColumnNull: i => value(i) == null,
        getString: i => String(value(i)),
        getDouble: i => Number(value(i)),
        getRow: () => rows[index],
        close() {},
      }
    },
  }
}

export async function device(withLegacyFavorites = false) {
  const db = new DatabaseSync(':memory:')
  const store = rdb(db)
  const prefs = new Map()
  const settings = {
    getSync: (key, fallback) => prefs.get(key) ?? fallback,
    getAllSync: () => Object.fromEntries(prefs),
    putSync: (key, value) => prefs.set(key, value),
    deleteSync: key => prefs.delete(key),
    flushSync() {},
  }
  const modules = {
    util, cryptoFramework, fs: {},
    preferences: { getPreferences: () => settings },
    relationalStore: { getRdbStore: () => store, SecurityLevel: { S3: 3 }, RebuildType: { NONE: 0 } },
    DiagnosticLogger: { error() {}, warn() {}, info() {} },
    TestLayoutIsolation: { catalogEnabled: () => false, isEnabled: () => false },
    SyncScheduler: { suspendAutomaticSync() {}, resumeAutomaticSync() {}, requestAfterLocalWrite() {} },
    HuaweiCloudSyncService: { suspendAutomaticSync: () => true, resumeAutomaticSync: () => true },
    publishImageBlockRulesChanged() {},
  }
  function load(path) { Object.assign(modules, loadShared(path, modules)) }
  for (const path of ['constants/StorageKeys', 'storage/LocalDataStore',
    'settings/ReaderLayoutPresets', 'storage/PageBookmarkFiles', 'storage/PageBookmarkRepository', 'state/GalleryReadProgressState',
    'state/LocalBlockState', 'model/EhGallery', 'model/ViewedGallery', 'model/CustomProfile',
    'model/ImageBlockRule', 'settings/CustomProfileNames', 'services/PHashService']) load(path)
  await modules.LocalDataStore.open({})
  // Replace the UI state holders and queues. All column mapping and SQL remain in the repositories.
  for (const [name, type] of Object.entries({ GalleryReadProgress: 'ReadProgress', ViewedHistory: 'ViewedHistory',
    LocalFav: 'LocalFavorite', SearchHistory: 'SearchHistory', LocalBlock: 'LocalBlock' })) {
    load('storage/' + type + 'Repository')
    const repo = modules[type + 'Repository']
    modules[name + 'Settings'] = {
      flushForSync() {},
      exportForBackup: ctx => (repo.loadAll ?? repo.load)(ctx),
      restoreBackup: repo.replaceAll,
    }
  }
  if (withLegacyFavorites) {
    delete modules.LocalFavSettings
    modules.connectLocalFav = () => ({ items: [] })
    load('settings/LocalFavSettings')
  }
  load('storage/ImageBlockRepository')
  load('storage/CustomProfilesRepository')
  const profiles = modules.CustomProfilesRepository
  modules.CustomProfilesSettings = {
    flushForSync() {},
    exportForBackupSnapshot: async ctx => ({
      profiles: await profiles.loadProfiles(ctx), selectedUuid: await profiles.loadSelected(ctx),
    }),
    restoreBackup: profiles.replaceAll,
  }
  // Run the real two-phase bootstrap and fail inside a phase, not at the loadAll boundary.
  // Only failed restores need the device's real legacy cleanup and profile rollback path.
  if (withLegacyFavorites) {
    delete modules.CustomProfilesSettings
    const state = {}
    modules.connectCustomProfiles = () => state
    load('state/ListModeState')
    load('settings/CustomProfilesSettings')
  }
  for (const name of `
    ThemeSettings ThemeColorSettings ImmersiveMaterialSettings SubTabStyleSettings EhAppProfileSettings
    LanguageSettings ScreenOrientationSettings TabletLayoutSettings SafeModeSettings CookieJarSettings
    SiteModeSettings ListModeSettings MotionSettings GalleryDetailTransitionSettings GalleryTitleSettings
    ReadModeSettings ReaderContinuationSettings ReaderImageCacheSettings ThumbnailModeSettings
    CoverBackgroundSettings ActionAlignmentSettings ReadButtonStyleSettings FabLayoutStyleSettings
    SearchFilterSettings FavcatListSettings SubtabSelectionSettings AppColorFavoritesSettings HomeTabSettings
    ToplistFilterSettings ClipboardLinkSettings WebLoginStyleSettings ImageBlockSettings TagTranslationSettings
    CommentTranslationSettings TextTranslationPromptProfileRepository ComicTranslationProviderSettings
    DownloadSettings SecuritySettings BackGuardSettings SearchHistorySettings LocalFavSettings
    ViewedHistorySettings GalleryReadProgressSettings CustomProfilesSettings LocalBlockSettings
    LlmSourceProfileRepository SyncSettings DiagnosticsSettings DownloadQueueSettings
  `.trim().split(/\s+/)) {
    modules[name] ??= {}
    modules[name].restore ??= async () => {}
  }
  modules.TagTranslationSettings.scheduleStatusRefresh = () => {}
  modules.UserTagLoader = { reconcileActiveContext() {} }
  modules.EhAppProfileService = { initialize() {} }
  modules.LlmSourceMigrationService = { migrateIfNeeded() {} }
  modules.ImagePipelineService = {
    async pruneReaderFileCache() {}, async pruneImageBlockThumbnailFallbackCache() {},
    async pruneImageBlockPreviewCache() {},
  }
  modules.setTimeout = () => 0
  load('settings/SettingsBootstrap')
  for (const name of ['Types', 'SecretDenylist', 'PreferencesAdapter', 'LocalDataAdapter', 'Checksum',
    'Crypto', 'Service']) load('backup/Backup' + name)
  return { db, store, prefs, settings, ...modules }
}
