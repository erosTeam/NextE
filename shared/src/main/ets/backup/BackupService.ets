import { ReaderLayoutPresets } from '../settings/ReaderLayoutPresets'
import { common } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { BackupChecksum } from './BackupChecksum'
import { BackupCrypto, BackupSealResult } from './BackupCrypto'
import { PageBookmarkRepository } from '../storage/PageBookmarkRepository'
import { BackupLocalDataAdapter, BackupLocalRollback } from './BackupLocalDataAdapter'
import { BackupPreferencesAdapter } from './BackupPreferencesAdapter'
import { HuaweiCloudSyncService } from '../sync/HuaweiCloudSyncService'
import { SyncScheduler } from '../sync/SyncScheduler'
import {
  BackupAppMetadata,
  BackupCipherMeta,
  BackupData,
  BackupEncryptedEnvelope,
  BackupEnvelopeV1,
  BackupExportOptions,
  BackupLocalDataSection,
  BackupParseResult,
  BackupPreview,
  BackupRestoreResult,
  BackupSectionName,
  BackupSettingsValue,
} from './BackupTypes'
import {
  BACKUP_APP_ID,
  BACKUP_MAGIC,
  BACKUP_MIN_SUPPORTED_SCHEMA_VERSION,
  BACKUP_SCHEMA_VERSION,
  MAX_BACKUP_BYTES,
} from './BackupTypes'

type SettingsMap = Record<string, BackupSettingsValue>

/**
 * Orchestrates settings backup/restore (ported from V2Next, simplified for NextE's single store).
 * Plaintext export = the non-secret store keys. Encrypted export = plaintext + the secret keys, sealed
 * under a password (AES-256-GCM). Import recognizes an encrypted file without the password and asks for
 * one; a wrong password fails GCM auth and surfaces as 'bad_password'.
 */
export class BackupService {
  static async serializeBackup(
    context: common.UIAbilityContext,
    metadata: BackupAppMetadata,
    options: BackupExportOptions,
  ): Promise<string> {
    const envelope: BackupEnvelopeV1 = await BackupService.buildEnvelope(context, metadata, options)
    if (options.includeSecrets) {
      const sealed: BackupSealResult = BackupCrypto.seal(JSON.stringify(envelope), options.password)
      const container: BackupEncryptedEnvelope = {
        magic: BACKUP_MAGIC,
        appId: BACKUP_APP_ID,
        schemaVersion: envelope.schemaVersion,
        minSupportedSchemaVersion: envelope.minSupportedSchemaVersion,
        encrypted: true,
        createdAt: envelope.createdAt,
        appVersion: envelope.appVersion,
        appVersionCode: envelope.appVersionCode,
        cipherMeta: sealed.cipherMeta,
        ciphertext: sealed.ciphertext,
      }
      return JSON.stringify(container, null, 2)
    }
    return JSON.stringify(envelope, null, 2)
  }

  private static async buildEnvelope(
    context: common.UIAbilityContext,
    metadata: BackupAppMetadata,
    options: BackupExportOptions,
  ): Promise<BackupEnvelopeV1> {
    const prefs: SettingsMap = await BackupPreferencesAdapter.exportPreferences(context)
    const localData: BackupLocalDataSection = await BackupLocalDataAdapter.exportSection(context)
    const sections: BackupSectionName[] = ['preferences', 'localData']
    const data: BackupData = { preferences: prefs, localData: localData }
    const envelope: BackupEnvelopeV1 = {
      magic: BACKUP_MAGIC,
      appId: BACKUP_APP_ID,
      schemaVersion: BACKUP_SCHEMA_VERSION,
      minSupportedSchemaVersion: BACKUP_MIN_SUPPORTED_SCHEMA_VERSION,
      createdAt: new Date().toISOString(),
      appVersion: metadata.appVersion,
      appVersionCode: metadata.appVersionCode,
      sections: sections,
      counts: {
        preferences: BackupPreferencesAdapter.count(prefs),
        localData: {
          pageBookmarks: localData.pageBookmarks?.length ?? 0,
          readProgress: localData.readProgress.length,
          viewedHistory: localData.viewedHistory.length,
          localFavorites: localData.localFavorites.length,
          searchHistory: localData.searchHistory.length,
          localBlockRules: localData.localBlock.rules.length,
          imageBlockRules: localData.imageBlock.rules.length,
          customProfiles: localData.customProfiles.profiles.length,
        },
      },
      data: data,
    }
    if (options.includeSecrets) {
      const secrets: SettingsMap = await BackupPreferencesAdapter.exportSecrets(context)
      data.secrets = secrets
      envelope.sections = ['preferences', 'localData', 'secrets']
      envelope.counts.secrets = BackupPreferencesAdapter.count(secrets)
    }
    return await BackupChecksum.signEnvelope(envelope)
  }

  // Parse a raw file. A recognized encrypted container returns ok=false + encrypted=true +
  // 'password_required' so the caller prompts for a password.
  static async parseAndPreview(raw: string): Promise<BackupParseResult> {
    return BackupService.parseEnvelope(raw, false)
  }

  static async decryptAndPreview(raw: string, password: string): Promise<BackupParseResult> {
    if (BackupService.isTooLarge(raw)) {
      return { ok: false, code: 'too_large', message: 'backup file is too large' }
    }
    let container: BackupEncryptedEnvelope
    try {
      container = JSON.parse(raw) as BackupEncryptedEnvelope
    } catch (_error) {
      return { ok: false, code: 'not_json', message: 'not a valid JSON file' }
    }
    if (
      !container ||
      container.magic !== BACKUP_MAGIC ||
      container.appId !== BACKUP_APP_ID ||
      container.encrypted !== true
    ) {
      return { ok: false, code: 'foreign_backup', message: 'not a NextE backup' }
    }
    const meta: BackupCipherMeta | undefined = container.cipherMeta
    if (
      meta === undefined ||
      meta === null ||
      typeof meta !== 'object' ||
      Array.isArray(meta) ||
      typeof container.ciphertext !== 'string' ||
      container.ciphertext.length === 0 ||
      !BackupCrypto.isSupportedMeta(meta)
    ) {
      return { ok: false, code: 'malformed', message: 'backup is malformed' }
    }
    let plaintext: string
    try {
      plaintext = BackupCrypto.open(container.ciphertext, password, meta)
    } catch (_error) {
      return { ok: false, code: 'bad_password', message: 'wrong password or damaged backup' }
    }
    return BackupService.parseEnvelope(plaintext, true)
  }

  private static async parseEnvelope(
    raw: string,
    fromEncrypted: boolean,
  ): Promise<BackupParseResult> {
    if (BackupService.isTooLarge(raw)) {
      return { ok: false, code: 'too_large', message: 'backup file is too large' }
    }
    let parsed: Object
    try {
      parsed = JSON.parse(raw) as Object
    } catch (_error) {
      return { ok: false, code: 'not_json', message: 'not a valid JSON file' }
    }
    if (Array.isArray(parsed) || parsed === null || typeof parsed !== 'object') {
      return { ok: false, code: 'not_json', message: 'backup root must be an object' }
    }
    if (!fromEncrypted && BackupService.isEncryptedContainer(parsed)) {
      return {
        ok: false,
        encrypted: true,
        code: 'password_required',
        message: 'backup is encrypted',
      }
    }
    const envelope = parsed as BackupEnvelopeV1
    if (envelope.magic !== BACKUP_MAGIC || envelope.appId !== BACKUP_APP_ID) {
      return { ok: false, code: 'foreign_backup', message: 'not a NextE backup' }
    }
    if (
      envelope.schemaVersion > BACKUP_SCHEMA_VERSION ||
      envelope.minSupportedSchemaVersion > BACKUP_SCHEMA_VERSION
    ) {
      return { ok: false, code: 'unsupported_version', message: 'unsupported backup version' }
    }
    if (
      !Array.isArray(envelope.sections) ||
      !BackupService.hasCompleteLocalDataTopology(envelope)
    ) {
      return { ok: false, code: 'malformed', message: 'backup sections are malformed' }
    }
    // The 'secrets' section is valid ONLY inside a decrypted container; reject it in plaintext so
    // credentials can never ride in cleartext.
    if (!fromEncrypted && envelope.sections.indexOf('secrets') >= 0) {
      return { ok: false, code: 'plaintext_secret', message: 'plaintext_secret' }
    }
    if (!fromEncrypted && (envelope.data.secrets !== undefined ||
      (envelope.data.preferences !== undefined &&
        BackupPreferencesAdapter.containsSecret(envelope.data.preferences)))) {
      return { ok: false, code: 'plaintext_secret', message: 'plaintext_secret' }
    }
    const checksumOk: boolean = await BackupChecksum.verifyEnvelope(envelope)
    if (!checksumOk) {
      return { ok: false, code: 'bad_checksum', message: 'backup failed integrity check' }
    }
    return { ok: true, envelope: envelope, code: '', message: '' }
  }

  private static isTooLarge(raw: string): boolean {
    return new util.TextEncoder().encodeInto(raw).length > MAX_BACKUP_BYTES
  }

  private static isEncryptedContainer(value: Object): boolean {
    const container = value as BackupEncryptedEnvelope
    return (
      container.magic === BACKUP_MAGIC &&
      container.appId === BACKUP_APP_ID &&
      container.encrypted === true
    )
  }

  /**
   * `localData` replaces durable RDB datasets rather than merging them. Keep old preference-only
   * backups valid, but reject a declared partial snapshot before preview or restore can turn absent
   * arrays into destructive empty replacements.
   */
  private static hasCompleteLocalDataTopology(envelope: BackupEnvelopeV1): boolean {
    const data: BackupData | undefined = envelope.data
    if (data === undefined || data === null || typeof data !== 'object' || Array.isArray(data)) {
      return false
    }
    const prefs = data.preferences
    if (prefs !== undefined && (prefs === null || typeof prefs !== 'object' || Array.isArray(prefs))) {
      return false
    }
    const secrets = data.secrets
    if (secrets !== undefined && (secrets === null || typeof secrets !== 'object' || Array.isArray(secrets))) {
      return false
    }
    if (envelope.sections.indexOf('secrets') >= 0 && secrets === undefined) {
      return false
    }
    const declaresLocalData: boolean = envelope.sections.indexOf('localData') >= 0
    const localData: BackupLocalDataSection | undefined = data.localData
    if (declaresLocalData !== (localData !== undefined)) {
      return false
    }
    return localData === undefined || BackupLocalDataAdapter.hasCompleteRestoreShape(localData)
  }

  static preview(envelope: BackupEnvelopeV1): BackupPreview {
    return {
      createdAt: envelope.createdAt,
      appVersion: envelope.appVersion,
      appVersionCode: envelope.appVersionCode,
      sections: envelope.sections,
      counts: envelope.counts,
      hasSecrets: envelope.sections.indexOf('secrets') >= 0,
    }
  }

  static async restoreBackup(
    context: common.UIAbilityContext,
    envelope: BackupEnvelopeV1,
  ): Promise<BackupRestoreResult> {
    if (
      !Array.isArray(envelope.sections) ||
      !BackupService.hasCompleteLocalDataTopology(envelope)
    ) {
      return {
        ok: false,
        restoredSections: [],
        failedSections: ['localData'],
        message: 'malformed',
      }
    }
    const fromEncrypted: boolean = envelope.sections.indexOf('secrets') >= 0
    if (!fromEncrypted && (envelope.data.secrets !== undefined ||
      (envelope.data.preferences !== undefined && BackupPreferencesAdapter.containsSecret(envelope.data.preferences)))) {
      return { ok: false, restoredSections: [], failedSections: ['secrets'], message: 'plaintext_secret' }
    }
    const fullSnapshot: boolean = fromEncrypted && envelope.data.localData !== undefined &&
      envelope.data.preferences !== undefined && envelope.sections.indexOf('preferences') >= 0
    // Local-data restore methods request provider-neutral sync after durable writes. Suppress and
    // cancel automatic provider work before even taking rollback snapshots, so a pre-existing timer
    // cannot start while the backup transaction is preparing or replacing credential state.
    if (!await PageBookmarkRepository.beginRestore()) {
      return { ok: false, restoredSections: [], failedSections: ['localData'], message: 'snapshot' }
    }
    await ReaderLayoutPresets.beginRestore()
    let committed: boolean = false
    SyncScheduler.suspendAutomaticSync()
    let suspended: boolean = false
    let failedSection: BackupSectionName = 'localData'
    let phase: string = 'sync'
    try {
      suspended = await HuaweiCloudSyncService.suspendAutomaticSync(context)
      if (!suspended) {
        return { ok: false, restoredSections: [], failedSections: [failedSection], message: phase }
      }
      phase = 'snapshot'
      failedSection = 'preferences'
      const legacy = await BackupPreferencesAdapter.snapshotLegacy(context)
      const rollbackPreferences: SettingsMap = await BackupPreferencesAdapter.exportPreferences(context)
      failedSection = 'localData'
      const rollbackLocalData = new BackupLocalRollback()
      await rollbackLocalData.capture(context)
      let localTouched: boolean = false
      failedSection = 'secrets'
      const rollbackSecrets: SettingsMap = await BackupPreferencesAdapter.exportSecrets(context)
      phase = 'write'
      try {
        if (envelope.data.preferences !== undefined) {
          failedSection = 'preferences'
          await BackupPreferencesAdapter.restore(context, envelope.data.preferences, false, fullSnapshot)
        }
        localTouched = true
        if (envelope.data.localData !== undefined) {
          failedSection = 'localData'
          await BackupLocalDataAdapter.restoreSection(context, envelope.data.localData)
        } else {
          // Old backups only carry reading.progress in Preferences; migrate that freshly restored key.
          failedSection = 'localData'
          await BackupLocalDataAdapter.restoreLegacyPreferences(context)
        }
        if (fromEncrypted && envelope.data.secrets !== undefined) {
          failedSection = 'secrets'
          await BackupPreferencesAdapter.restore(context, envelope.data.secrets, true, fullSnapshot)
        }
        phase = 'webdav'
        failedSection = 'secrets'
        await BackupPreferencesAdapter.restoreWebDavCredentialGroup(
          context,
          envelope.data.preferences === undefined ? {} : envelope.data.preferences,
          envelope.data.secrets === undefined ? {} : envelope.data.secrets,
          fromEncrypted,
        )
        phase = 'reapply'
        // Re-hydrate live state from the freshly written store.
        await BackupPreferencesAdapter.reapply(context)
      } catch (_error) {
        // Never propagate exception text, paths, provider URLs or credential values.
        let message: string = phase
        // A rollback failure in one store must not strand credentials in the others.
        const undo: Array<() => Promise<void>> = [
          () => BackupPreferencesAdapter.replace(context, rollbackPreferences, false),
          () => localTouched ? rollbackLocalData.restore(context) : Promise.resolve(),
          () => BackupPreferencesAdapter.replace(context, rollbackSecrets, true),
          () => BackupPreferencesAdapter.reapply(context, true),
          // Reapply can itself run migrations. Put pending legacy values back last.
          () => BackupPreferencesAdapter.restoreLegacy(context, legacy),
        ]
        for (const step of undo) {
          try {
            await step()
          } catch (_rollbackError) {
            message = phase + '_rollback_failed'
          }
        }
        const failed: BackupSectionName[] = []
        if (phase === 'reapply') {
          if (envelope.data.preferences !== undefined) failed.push('preferences')
          if (envelope.data.localData !== undefined) failed.push('localData')
          if (fromEncrypted) failed.push('secrets')
        } else {
          failed.push(failedSection)
        }
        return {
          ok: false,
          restoredSections: [],
          failedSections: failed,
          message: message,
        }
      }
      committed = true
      return {
        ok: true,
        restoredSections: envelope.sections,
        failedSections: [],
        message: '',
      }
    } catch (_error) {
      return { ok: false, restoredSections: [], failedSections: [failedSection], message: phase }
    } finally {
      try {
        if (suspended) {
          await HuaweiCloudSyncService.resumeAutomaticSync(context)
        }
      } finally {
        ReaderLayoutPresets.endRestore()
        PageBookmarkRepository.endRestore(context, committed)
        SyncScheduler.resumeAutomaticSync()
      }
    }
  }
}
