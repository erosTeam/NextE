#!/usr/bin/env node
// Contract for the custom home sub-tab profile model + persistence (Phase 1).
// Check the storage shape and execute the ArkTS restore path for old profile rows.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { runInNewContext } from 'node:vm'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const repo = join(dirname(fileURLToPath(import.meta.url)), '..')
const read = (p) => readFileSync(join(repo, p), 'utf8')

const problems = []
const must = (cond, msg) => {
  if (!cond) problems.push(msg)
}

const model = read('shared/src/main/ets/model/CustomProfile.ets')
const settings = read('shared/src/main/ets/settings/CustomProfilesSettings.ets')
const keys = read('shared/src/main/ets/constants/StorageKeys.ets')

// --- 1. extract the declared fields from the CustomProfile class body ---
const classMatch = model.match(/export class CustomProfile \{([\s\S]*?)\n\}/)
must(!!classMatch, 'CustomProfile class block not found')
const fields = []
if (classMatch) {
  const re = /^ {2}([a-zA-Z][a-zA-Z0-9]*): /gm
  let m
  while ((m = re.exec(classMatch[1])) !== null) {
    fields.push(m[1])
  }
}
const EXPECTED = [
  'uuid', 'name', 'listType', 'searchText', 'selectedCats', 'advancedEnabled', 'minRating',
  'pagesFrom', 'pagesTo', 'requireTorrent', 'showExpunged', 'disableLanguageFilter',
  'disableUploaderFilter', 'disableTagFilter', 'favcat', 'toplistTl', 'displayMode', 'hidden',
  'builtin', 'lastEditTime',
]
EXPECTED.forEach((f) => must(fields.includes(f), `CustomProfile missing field: ${f}`))
must(
  fields.length === EXPECTED.length,
  `CustomProfile field count ${fields.length} != expected ${EXPECTED.length} (update this contract if intentional)`,
)

// --- 2. copy() must assign every field ---
fields.forEach((f) => must(model.includes(`c.${f} = this.${f}`), `copy() does not carry field: ${f}`))

// --- 3. methods + exported consts ---
must(/fCats\(\): number/.test(model), 'CustomProfile.fCats() missing')
must(/requiresLogin\(\): boolean/.test(model), 'CustomProfile.requiresLogin() missing')
must(/contentRevision\(\): string/.test(model), 'CustomProfile.contentRevision() missing')
must(
  model.includes('PROFILE_TYPE_POPULAR') &&
    model.includes('PROFILE_TYPE_TOPLIST') &&
    model.includes('PROFILE_TYPE_FAVORITE') &&
    model.includes('this.searchText') &&
    model.includes('this.disableTagFilter'),
  'contentRevision() must separate real request fields by profile type',
)
;[
  'PROFILE_TYPE_GALLERY', 'PROFILE_TYPE_POPULAR', 'PROFILE_TYPE_WATCHED', 'PROFILE_TYPE_TOPLIST',
  'PROFILE_TYPE_FAVORITE', 'PROFILE_DISPLAY_GLOBAL', 'BUILTIN_DEFAULT_UUID', 'BUILTIN_POPULAR_UUID',
  'BUILTIN_WATCHED_UUID', 'STARTER_CHINESE_UUID', 'STARTER_ANTHOLOGY_UUID',
].forEach((c) => must(model.includes(`export const ${c}`), `CustomProfile export const missing: ${c}`))

// --- 4. settings serialize()/parse() must carry every field (drift guard) ---
fields.forEach((f) => must(settings.includes(`s.${f} = p.${f}`), `serialize() does not carry field: ${f}`))
fields.forEach((f) => must(settings.includes(`p.${f} =`), `parse() does not restore field: ${f}`))

// --- 5. clamps, migration, seeds ---
must(settings.includes('isValidProfileType'), 'parse() must clamp listType via isValidProfileType')
must(/TOPLIST_PERIODS: number\[\] = \[11, 12, 13, 15\]/.test(settings), 'toplist period clamp domain [11,12,13,15] missing')
must(settings.includes('clampDisplayMode'), 'displayMode clamp missing')
must(settings.includes('clampFavcat'), 'favcat clamp missing')
must(settings.includes('StorageKeys.HOME_SOURCE'), 'migration must read legacy StorageKeys.HOME_SOURCE')
must(settings.includes('CustomProfilesRepository.loadProfiles(context)'), 'restore must read custom profiles from RDB')
must(settings.includes('CustomProfilesRepository.replaceAll('), 'persistAll must write custom profiles to RDB')
must(settings.includes('CustomProfilesRepository.saveSelected('), 'selected profile must persist through RDB')
must(!settings.includes('store.putSync(StorageKeys.HOME_CUSTOM_PROFILES,'), 'custom profiles must not write the big JSON list to Preferences')
must(settings.includes('migrateLegacyPreferences') &&
  settings.includes("store.getSync(StorageKeys.HOME_CUSTOM_PROFILES, '')") &&
  settings.includes('store.deleteSync(StorageKeys.HOME_CUSTOM_PROFILES)'),
  'legacy custom profile Preferences rows must migrate once')
const customProfilesRepository = read('shared/src/main/ets/storage/CustomProfilesRepository.ets')
must(
  customProfilesRepository.includes('static async hasPersistedState') &&
    customProfilesRepository.includes('SQL_HAS_PERSISTED_PROFILES') &&
    customProfilesRepository.includes('SQL_HAS_PERSISTED_SELECTION') &&
    settings.includes('const revision: number = CustomProfilesSettings.mutationRevision') &&
    settings.includes('await CustomProfilesRepository.hasPersistedState(context)') &&
    settings.includes('custom_profiles_migrate_failed') &&
    settings.includes('Keep the only legacy copy intact'),
  'legacy custom-profile migration must preserve newer RDB state and retain the only legacy copy on failure',
)
{
  const store = read('shared/src/main/ets/storage/LocalDataStore.ets')
  const repo = read('shared/src/main/ets/storage/CustomProfilesRepository.ets')
  must(store.includes('CREATE TABLE IF NOT EXISTS custom_profiles') &&
    store.includes('CREATE TABLE IF NOT EXISTS custom_profile_selection') &&
    store.includes('profile_uuid TEXT') &&
    store.includes('PRIMARY KEY(scope_key, profile_uuid)') &&
    !/['"]uuid TEXT, /.test(store) &&
    store.includes('position_index INTEGER'),
    'custom profiles RDB tables missing')
  must(repo.includes('profile_uuid AS uuid') &&
    repo.includes('ORDER BY position_index ASC, profile_uuid ASC') &&
    repo.includes('UPDATE custom_profiles SET deleted_at = ?') &&
    repo.includes('ON CONFLICT(scope_key, profile_uuid) DO UPDATE') &&
    repo.includes('static async saveChanges') &&
    repo.includes('SQL_TOMBSTONE_PROFILE') &&
    repo.includes('nextProfileClock'),
    'custom profiles repository must map DB profile_uuid to model uuid, preserve order, target ordinary writes, and tombstone scoped rows')
  const localProfileUpsertStart = repo.indexOf('const SQL_UPSERT_PROFILE')
  const localProfileUpsertEnd = repo.indexOf('const SQL_REPLACE_PROFILE')
  const localProfileUpsert = localProfileUpsertStart >= 0 && localProfileUpsertEnd > localProfileUpsertStart
    ? repo.slice(localProfileUpsertStart, localProfileUpsertEnd)
    : ''
  must(
    localProfileUpsert.includes('last_edit_time = excluded.last_edit_time, deleted_at = 0 WHERE') &&
      localProfileUpsert.includes('COALESCE(excluded.deleted_at, 0) > COALESCE(excluded.last_edit_time, 0)') &&
      localProfileUpsert.includes('COALESCE(custom_profiles.deleted_at, 0) > COALESCE(custom_profiles.last_edit_time, 0)'),
    'custom profile local writes must not overwrite a newer profile row',
  )
  must(
    repo.includes('SET deleted_at = CASE WHEN COALESCE(last_edit_time, 0) >= ?') &&
      repo.includes('THEN COALESCE(last_edit_time, 0) + 1 ELSE ? END') &&
      repo.includes('[tombstoneTime, tombstoneTime, SCOPE_GLOBAL]'),
    'authoritative profile replacement must tombstone every missing row past its own LWW clock',
  )
  must(
    repo.includes('selectionChanged: boolean = false') &&
      repo.includes('if (selectionChanged) {\n        await CustomProfilesRepository.saveSelectedWithStore(store, selectedUuid)') &&
      settings.includes('const selectionChanged: boolean = state.selectedUuid === uuid') &&
      settings.includes("const selectionChanged: boolean = hidden && state.selectedUuid === uuid"),
    'ordinary profile writes must persist selection only when the selected tab actually changes',
  )
  must(repo.includes('SQL_SELECT_SELECTED_STATE') &&
    repo.includes('previous.deletedAt === 0 && previous.selectedUuid === selectedUuid') &&
    repo.includes('Math.max(Date.now(), latest + 1)') &&
    repo.includes('WHERE excluded.updated_at >=') &&
    repo.includes('custom_profile_selection.deleted_at'),
    'custom profile selection must avoid unrelated timestamp churn and advance past observed LWW clocks')
  const backupTypes = read('shared/src/main/ets/backup/BackupTypes.ets')
  const backupAdapter = read('shared/src/main/ets/backup/BackupLocalDataAdapter.ets')
  must(backupTypes.includes('customProfiles: BackupCustomProfilesSection') &&
    backupAdapter.includes('CustomProfilesSettings.exportForBackupSnapshot(context)') &&
    backupAdapter.includes('CustomProfilesSettings.restoreBackup(context, profiles, section.customProfiles.selectedUuid)'),
    'backup localData must include custom profiles')
}
{
  const syncAdapter = read('shared/src/main/ets/sync/SyncLocalDataAdapter.ets')
  must(/SQL_APPLY_CUSTOM_PROFILE[\s\S]*?WHERE CASE WHEN COALESCE\(excluded\.deleted_at, 0\) > COALESCE\(excluded\.last_edit_time, 0\)[\s\S]*?custom_profiles\.deleted_at/.test(syncAdapter),
    'custom profile sync apply must not overwrite a newer local profile')
  must(!/SQL_SELECT_CUSTOM_PROFILE_SELECTION/.test(syncAdapter) &&
    !/SQL_APPLY_CUSTOM_PROFILE_SELECTION/.test(syncAdapter) &&
    !/mergeCustomProfileSelection/.test(syncAdapter) &&
    !/applyCustomProfileSelection/.test(syncAdapter) &&
    !/customProfileSelection =/.test(syncAdapter),
    'custom profile selection must stay device-local: sync adapter must not read, apply, merge, or write it')
}
must(
  !/requestAfterLocalWrite\(context, \'custom_profile_selection\'\)/.test(settings),
  'switching the selected tab must not schedule a sync run (selection is device-local)',
)
must(
  settings.includes('persistChanged') &&
    settings.includes('changedUuids') &&
    settings.includes('nextEditTime') &&
    settings.includes('CustomProfilesRepository.saveChanges'),
  'ordinary profile mutations must advance only their affected LWW rows',
)
;['BUILTIN_DEFAULT_UUID', 'BUILTIN_POPULAR_UUID', 'BUILTIN_WATCHED_UUID'].forEach((u) =>
  must(settings.includes(u), `seedDefaults() missing builtin uuid: ${u}`),
)
must(
  settings.includes('normalizeStarterProfiles(builtinProfiles, selected)') &&
    settings.includes('canonicalStarterUuid(p)') &&
    settings.includes("p.searchText === 'language:chinese'") &&
    settings.includes("p.searchText === 'other:anthology'") &&
    settings.includes('STARTER_CHINESE_UUID') &&
    settings.includes('STARTER_ANTHOLOGY_UUID') &&
    settings.includes('out[selectedIndex].hidden') &&
    settings.includes('firstVisibleUuid(out)'),
  'restore must canonicalize starter tab UUIDs, dedupe synced seed duplicates, and clamp selected tab to a visible profile',
)

// --- 6. storage keys declared ---
must(/HOME_CUSTOM_PROFILES: string = 'subtab\.customProfiles'/.test(keys), 'StorageKeys.HOME_CUSTOM_PROFILES missing')
must(
  /HOME_CUSTOM_PROFILES_SELECTED: string = 'subtab\.customProfilesSelected'/.test(keys),
  'StorageKeys.HOME_CUSTOM_PROFILES_SELECTED missing',
)


async function verifyLegacyRestore() {
  const require = createRequire(import.meta.url)
  const studio = process.env.DEVECO_STUDIO_APP ?? '/Applications/DevEco-Studio.app'
  const ts = require(process.env.TYPESCRIPT_PATH ?? join(studio, 'Contents/tools/hvigor/hvigor/node_modules/typescript'))
  const compile = (path, imports = {}) => {
    const filename = `shared/src/main/ets/${path}.ets`
    const { outputText } = ts.transpileModule(read(filename), {
      compilerOptions: {
        module: ts.ModuleKind.CommonJS,
        target: ts.ScriptTarget.ES2020,
        experimentalDecorators: true,
      },
    })
    const context = {
      exports: {},
      ObservedV2: (value) => value,
      Trace() {},
      require(name) {
        assert.ok(Object.hasOwn(imports, name), `Missing dependency ${name} for ${filename}`)
        return imports[name]
      },
    }
    runInNewContext(outputText, context, { filename })
    return context.exports
  }

  const model = compile('model/CustomProfile', { '@kit.ArkTS': {} })
  const zh = JSON.parse(read('entry/src/main/resources/zh_CN/element/string.json'))
  const labels = new Map(zh.string.map(({ name, value }) => [name, value]))
  const names = compile('settings/CustomProfileNames', {
    '../model/CustomProfile': model,
    '../i18n/AppStrings': { AppStrings: { get: (key) => labels.get(key) ?? key } },
  })
  const dependencies = {
    '../model/CustomProfile': model,
    './CustomProfileNames': names,
    './TestLayoutIsolation': compile('settings/TestLayoutIsolation'),
    '../constants/StorageKeys': compile('constants/StorageKeys'),
    '../state/ListModeState': compile('state/ListModeState', { '@kit.ArkUI': {} }),
    '@kit.ArkData': {
      preferences: { getPreferences: async () => ({ getSync: (_key, fallback) => fallback }) },
    },
  }

  const profile = (uuid, name, listType, extra = {}) =>
    Object.assign(new model.CustomProfile(), { uuid, name, listType }, extra)
  const values = (profiles) => Array.from(profiles, (item) => ({ ...item }))
  for (const caseName of ['legacy Chinese name', 'missing subscription']) {
    const defaultTab = profile('builtin-default', '自定义首页', 'gallery', { builtin: true })
    const popular = profile('builtin-popular', '热门', 'popular', { builtin: true })
    const watched = profile('builtin-watched', '订阅', 'watched', { builtin: true })
    const chinese = profile('starter-language-chinese', '中文', 'gallery', { searchText: 'language:chinese' })
    const custom = profile('custom', '汉化', 'gallery', { searchText: 'artist:example' })
    const expected = [defaultTab, popular, watched, chinese, custom]
    let profiles = expected.map((item) => item.copy())
    if (caseName === 'legacy Chinese name') {
      profiles[3].name = '汉化'
    } else {
      profiles.splice(2, 1)
    }
    let selected = chinese.uuid
    const state = { profiles: [], selectedUuid: '' }
    const writes = []
    const scheduled = []
    const warnings = []
    const { CustomProfilesSettings } = compile('settings/CustomProfilesSettings', {
      ...dependencies,
      '../state/CustomProfilesState': { connectCustomProfiles: () => state },
      '../diagnostics/DiagnosticLogger': { DiagnosticLogger: { warn: (...args) => warnings.push(args) } },
      '../sync/SyncScheduler': { SyncScheduler: { requestAfterLocalWrite: (_ctx, reason) => scheduled.push(reason) } },
      '../storage/CustomProfilesRepository': {
        CustomProfilesRepository: {
          repairResourceNames: async () => false, // Fixture rows have localized names and never contain raw resource keys.
          loadProfiles: async () => profiles.map((item) => item.copy()),
          loadSelected: async () => selected,
          replaceAll: async (_ctx, next, nextSelected) => {
            profiles = Array.from(next, (item) => item.copy())
            selected = nextSelected
            writes.push({ profiles: values(next), selected: nextSelected })
          },
        },
      },
    })

    // Exercise each repair independently, then read back the migrated snapshot through restore again.
    await CustomProfilesSettings.restore({})
    assert.deepEqual(warnings, [], `${caseName}: restore succeeds`)
    assert.deepEqual(values(state.profiles), values(expected), `${caseName}: restored profiles`)
    assert.equal(state.selectedUuid, chinese.uuid, `${caseName}: preserved selection`)
    assert.deepEqual(writes, [{ profiles: values(expected), selected: chinese.uuid }], `${caseName}: persisted repair`)
    assert.equal(state.profiles[2].requiresLogin(), true, `${caseName}: subscription remains login-gated`)

    await CustomProfilesSettings.restore({})
    assert.deepEqual(warnings, [], `${caseName}: restoring persisted result succeeds`)
    assert.deepEqual(values(state.profiles), values(expected), `${caseName}: repaired snapshot reads back`)
    assert.equal(state.selectedUuid, chinese.uuid, `${caseName}: selection reads back`)
    assert.equal(writes.length, 1, `${caseName}: unchanged restore does not rewrite profiles`)
    assert.equal(scheduled.length, 1, `${caseName}: unchanged restore does not schedule sync`)
  }
  console.log('✓ custom-profiles restore: legacy Chinese name, missing subscription, and unchanged readback')
}

if (problems.length > 0) {
  console.error(`✗ custom-profiles contract: ${problems.length} problem(s)`)
  problems.forEach((p) => console.error('  - ' + p))
  process.exit(1)
}
await verifyLegacyRestore()
console.log(
  `✓ custom-profiles contract: copy/serialize/parse all carry ${fields.length} fields; clamps + legacy migration + builtin seeds + storage keys present`,
)
