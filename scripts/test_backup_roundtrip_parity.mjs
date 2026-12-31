import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { device } from './backup_runtime_fixture.mjs'

const read = path => readFileSync(new URL(path, import.meta.url), 'utf8')
const inventory = new Map(read('../docs/plans/active/persistence-dataset-inventory.md').split('\n')
  .filter(line => line.startsWith('| ')).map(line => {
    const [, name, , scope] = line.split('|').map(s => s.trim())
    return [name, scope]
  }))
const columns = JSON.parse(read('backup_table_columns.json'))
const tables = Object.keys(columns)
const portable = tables.filter(t => inventory.get(t) === 'localData')
const source = await device()
const { StorageKeys: keys, BackupService: service } = source
const localOAuth = [keys.COMIC_TRANSLATION_CODEX_OAUTH_TOKEN, keys.LLM_SOURCE_CODEX_OAUTH_TOKENS]
const password = randomUUID()

// Independent of the inventory: rotating logins must never travel, even in encrypted files.
function checkNoOAuth(raw) {
  for (const key of localOAuth) {
    assert.ok(!raw.includes(key), 'Exported device-local key ' + key)
    assert.ok(!raw.includes(source.prefs.get(key)), 'Exported device-local value for ' + key)
  }
}

function checkOAuth(d, before) {
  for (const key of localOAuth) {
    assert.ok(d.prefs.has(key) === before.has(key) && d.prefs.get(key) === before.get(key),
      'Changed device-local login ' + key)
  }
}

const meta = { appVersion: 'fixture', appVersionCode: 1 }

function checkNames(label, actual, expected) {
  for (const name of actual) assert.ok(expected.includes(name), 'Unregistered ' + label + '.' + name)
  for (const name of expected) assert.ok(actual.includes(name), 'Missing ' + label + '.' + name)
}
checkNames('StorageKeys', Object.keys(keys), [...inventory.keys()]
  .filter(k => k.startsWith('StorageKeys.')).map(k => k.slice(12)))
checkNames('LocalDataStore', source.db.prepare("SELECT name FROM sqlite_schema WHERE type='table'").all()
  .map(row => row.name), tables)
for (const table of tables) {
  assert.ok(['localData', 'excluded'].includes(inventory.get(table)), 'Classify ' + table)
  checkNames(table, source.db.prepare('PRAGMA table_info(' + table + ')').all().map(c => c.name), columns[table].split(' '))
}

function seed(d, id) {
  const parts = { plaintext: {}, 'encrypted-only': {}, excluded: {} }
  for (const [name, key] of Object.entries(keys)) {
    if (name === 'STORE_SETTINGS') continue
    const path = name === 'USER_PROFILE_PREFIX' ? key + id : key
    const scope = inventory.get('StorageKeys.' + name)
    const value = name === 'SYNC_WEBDAV_ENABLED' || name === 'READING_IMAGE_LONG_PRESS_ENABLED' ? id === 1 :
      name === 'READING_PAGE_GAP_PAGED' ? (id === 1 ? 'wide' : 'compact') :
      name === 'READING_PAGE_GAP_CONTINUOUS' ? (id === 1 ? 'normal' : 'none') :
      name === 'SYNC_WEBDAV_URL' ? 'https://example.invalid/' + id :
      (scope === 'encrypted-only' || localOAuth.includes(key)) ? randomUUID() : id + '-' + name
    parts[scope][path] = value
    d.prefs.set(path, value)
  }
  // Include explicit per-gallery overrides in the same B0–B3 comparisons as the global settings.
  for (const key of [keys.READING_PAGE_GAP_PAGED, keys.READING_PAGE_GAP_CONTINUOUS]) {
    const scoped = 'reader.gallery.v1.42.' + key
    d.prefs.set(scoped, parts.plaintext[scoped] = id === 1 ? 'compact' : 'wide')
  }
  const imageHold = 'reader.gallery.v1.42.' + keys.READING_IMAGE_LONG_PRESS_ENABLED
  d.prefs.set(imageHold, parts.plaintext[imageHold] = id !== 1)
  const preset = { id: 'preset-' + id, name: '布局 ' + id, sortOrder: 0, createdAt: id, updatedAt: id,
    layout: { mode: 'vertical', doublePageEnabled: false, spreadLayoutMode: 'joined',
      pageGapPaged: 'none', pageGapContinuous: 'wide', webtoonWidth: 80,
      cropBordersPaged: true, cropBordersContinuous: false, cropStrengthPaged: 'strong', cropStrengthContinuous: 'standard' } }
  const presetKey = 'reader.layoutPresets.v1'
  d.prefs.set(presetKey, parts.plaintext[presetKey] = 1)
  const presetRow = presetKey + '.' + preset.id
  d.prefs.set(presetRow, parts.plaintext[presetRow] = JSON.stringify(preset))
  const cache = keys.FAVORITES_FAVCATS + '.' + id
  d.prefs.set(cache, parts.excluded[cache] = String(id))
  // Populate every persistent column independently of the backup reader and writer.
  for (const table of tables) {
    if (table === 'schema_meta') continue
    const fixed = {
      scope_key: 'global', position_index: 0, deleted_at: 0, rule_id: 'rule-' + id,
      profile_uuid: 'profile-' + id, selected_uuid: 'profile-' + id,
      block_type: 'uploader', comment_display_mode: 'collapse', list_type: 'gallery',
      source_type: 'local', scope: 'whole', hash: String(id).repeat(16), threshold: 4 + id,
      name: '書架 ' + id, preview_path: '/local/' + id, builtin: 0, gid: String(500 + id),
      rating: 4.5, rating_fallback: 3.5, column_mode: 'double', min_rating: 3,
      pages_from: 10, pages_to: 25, score_filtering_threshold: -7,
    }
    const row = {}
    for (const { name, type, cid } of d.db.prepare('PRAGMA table_info(' + table + ')').all()) {
      row[name] = fixed[name] ?? (type === 'TEXT' ? id + '-' + name :
        /enabled|filter|hidden|expunged|regex|require_torrent/.test(name) ? id % 2 : 1000 * id + cid)
    }
    if (table === 'reader_page_bookmarks') {
      row.page_key = row.gid + ':' + (row.page_index + 1)
      row.thumb_path = d.bookmarkImageName(row.gid, row.page_index)
    }
    d.store.batchInsert(table, [row])
    if (table === 'search_history') {
      d.store.batchInsert(table, [{ ...row, query_text: id + '-second', position_index: 1 }])
    }
  }
  return parts
}

function snapshot(d) {
  // A physical rollback can allocate different implicit SQLite rowids. Search order is persisted
  // in position_index, which must still match along with every tombstone and clock.
  return Object.fromEntries(tables.map(t => {
    // A restored tombstone and an active row can exchange implicit rowids. Compare by the declared PK.
    const order = t === 'reader_page_bookmarks' ? 'scope_key, gid, page_index' :
      t === 'search_history' ? 'position_index, query_text' : 'rowid'
    return [t, d.db.prepare('SELECT * FROM ' + t + ' ORDER BY ' + order).all()]
  }))
}
function equalMap(actual, expected, label) {
  checkNames(label, Object.keys(actual), Object.keys(expected))
  for (const key in expected) assert.ok(actual[key] === expected[key], label + '.' + key)
}
const expected = seed(source, 1)
assert.equal(expected.plaintext['reading.pageGapPaged'], 'wide')
assert.equal(expected.plaintext['reading.pageGapContinuous'], 'normal')
const original = snapshot(source)
const encrypted = await service.serializeBackup({}, meta, { includeSecrets: true, password })
assert.equal((await service.parseAndPreview(encrypted)).code, 'password_required')
assert.equal((await service.decryptAndPreview(encrypted, randomUUID())).code, 'bad_password')
const parsed = await service.decryptAndPreview(encrypted, password)
assert.ok(parsed.ok, parsed.code)
const envelope = parsed.envelope
checkNoOAuth(encrypted)
checkNoOAuth(JSON.stringify(envelope))
const portableMark = original.reader_page_bookmarks[0]
assert.deepEqual(envelope.data.localData.pageBookmarks, [{ gid: portableMark.gid,
  pageIndex: portableMark.page_index, pageKey: portableMark.page_key, updatedAt: portableMark.updated_at }])
assert.ok(!JSON.stringify(envelope).includes(portableMark.thumb_path))
equalMap(envelope.data.preferences, expected.plaintext, 'preferences')
equalMap(envelope.data.secrets, expected['encrypted-only'], 'secrets')

async function restore(d, file = envelope) {
  const before = new Map(d.prefs)
  const result = await d.BackupService.restoreBackup({}, file)
  checkOAuth(d, before)
  assert.ok(result.ok, result.message + ' ' + result.failedSections.join(','))
}

// Restores advance synchronization clocks to supersede tombstones. A device-local preview path
// must not travel. Every other column, including ordering and selection, must match exactly.
function checkRows(d, before) {
  const after = snapshot(d)
  for (const table of tables) {
    if (!portable.includes(table)) {
      assert.deepEqual(after[table], before[table], table)
      continue
    }
    const active = after[table].filter(row => !row.deleted_at)
    if (table === 'search_history') {
      for (const old of before[table]) {
        if (!original[table].some(row => row.query_text === old.query_text)) {
          const removed = after[table].find(row => row.query_text === old.query_text)
          assert.ok(removed?.deleted_at > old.updated_at, 'missing search tombstone')
          if (old.deleted_at) assert.equal(removed.deleted_at, old.deleted_at)
        }
      }
    }
    assert.equal(active.length, original[table].length, table)
    for (const [index, row] of active.entries()) {
      for (const [col, value] of Object.entries(original[table][index])) {
        const where = table + '.' + col
        // Selecting the already active profile is deliberately a no-op (no LWW ownership change).
        if (table === 'custom_profile_selection' && col === 'updated_at' &&
          before[table][0]?.selected_uuid === row.selected_uuid) {
          assert.equal(row[col], before[table][0].updated_at, where)
        } else if (['updated_at', 'last_edit_time', 'viewed_at', 'last_view_time'].includes(col)) {
          assert.ok(row[col] >= value && row[col] > (before[table][0]?.[col] ?? 0), where)
        } else if (col === 'preview_path' || col === 'thumb_path') {
          assert.ok(!row[col], where)
        } else {
          assert.equal(row[col], value, where)
        }
      }
    }
  }
}

for (const targetId of [0, 2]) {
  const d = await device()
  const old = targetId ? seed(d, targetId).excluded : {}
  if (targetId) d.prefs.set('obsolete.setting', 'previous')
  for (let pass = 0; pass <= (targetId ? 1 : 0); pass++) {
    const before = snapshot(d)
    await restore(d)
    equalMap(Object.fromEntries(d.prefs), { ...old, ...expected.plaintext, ...expected['encrypted-only'] }, 'B' + targetId / 2)
    checkRows(d, before)
  }
  console.log(targetId ? 'B1 repeated encrypted restore passed' : 'B0 empty encrypted restore passed')
}

const plain = await service.serializeBackup({}, meta, { includeSecrets: false, password: '' })
checkNoOAuth(plain)
assert.ok(!plain.includes(portableMark.thumb_path) && !plain.includes('thumb_path') && !plain.includes('thumbPath'))
const preview = await service.parseAndPreview(plain)
assert.ok(preview.ok)
assert.ok(!('secrets' in preview.envelope.data))
equalMap(preview.envelope.data.preferences, expected.plaintext, 'B2 plaintext')
const partial = await device()
const holdKey = keys.READING_IMAGE_LONG_PRESS_ENABLED
partial.prefs.set(holdKey, false)
await partial.BackupPreferencesAdapter.restore({}, { [keys.THEME_MODE]: 'dark' }, false)
assert.equal(partial.prefs.get(holdKey), false)
await partial.BackupPreferencesAdapter.restore({}, { [keys.READING_DIRECTION]: 'vertical' }, false)
assert.equal(partial.prefs.get(holdKey), true)
await partial.BackupPreferencesAdapter.restore({}, { [keys.READING_DIRECTION]: 'vertical', [holdKey]: false }, false)
assert.equal(partial.prefs.get(holdKey), false)
const local = await device()
const keep = seed(local, 3)
const before = snapshot(local)
await restore(local, preview.envelope)
checkRows(local, before)
equalMap(Object.fromEntries(local.prefs), { ...keep.excluded, ...keep['encrypted-only'], ...expected.plaintext }, 'B2')
const localLogins = Object.fromEntries(localOAuth.map(key => [key, source.prefs.get(key)]))
for (const [key, value] of Object.entries({ ...expected['encrypted-only'], ...localLogins })) {
  assert.ok(!plain.includes(key), 'Leaked key ' + key)
  if (typeof value === 'string') assert.ok(!plain.includes(value), 'Leaked value for ' + key)
  const attack = structuredClone(preview.envelope)
  attack.data.preferences[key] = value
  const signed = await source.BackupChecksum.signEnvelope(attack)
  assert.equal((await service.parseAndPreview(JSON.stringify(signed))).code, 'plaintext_secret', key)
}
const undeclared = structuredClone(preview.envelope)
undeclared.data.secrets = expected['encrypted-only']
assert.equal((await service.parseAndPreview(JSON.stringify(await source.BackupChecksum.signEnvelope(undeclared)))).code,
  'plaintext_secret')
// A foreign encrypted snapshot with these fields cannot replace an existing login either.
const foreign = structuredClone(envelope)
Object.assign(foreign.data.secrets, localLogins)
await restore(local, await source.BackupChecksum.signEnvelope(foreign))
console.log('B2 plaintext isolation passed')

// A complete encrypted legacy import must not erase locally created templates.
const legacy = structuredClone(envelope)
const presetKey = 'reader.layoutPresets.v1'
delete legacy.data.preferences[presetKey]
delete legacy.data.preferences[presetKey + '.preset-1']
legacy.counts.preferences -= 2
await local.ReaderLayoutPresets.rename({}, 'preset-1', '本机')
await restore(local, await source.BackupChecksum.signEnvelope(legacy))
assert.equal((await local.ReaderLayoutPresets.list({}))[0].name, '本机')
const corrupt = structuredClone(envelope)
corrupt.data.preferences[presetKey + '.preset-1'] = '{}'
assert.equal((await local.BackupService.restoreBackup({}, await source.BackupChecksum.signEnvelope(corrupt))).ok, false)
assert.equal((await local.ReaderLayoutPresets.list({}))[0].name, '本机')
const empty = structuredClone(legacy)
empty.data.preferences[presetKey] = 0
empty.counts.preferences++
await restore(local, await source.BackupChecksum.signEnvelope(empty))
assert.deepEqual(await local.ReaderLayoutPresets.list({}), [])
const older = structuredClone(preview.envelope)
delete older.data.localData.pageBookmarks
delete older.counts.localData.pageBookmarks
const retained = snapshot(local).reader_page_bookmarks
await restore(local, await source.BackupChecksum.signEnvelope(older))
assert.deepEqual(snapshot(local).reader_page_bookmarks, retained, 'Pre-v26 restore must preserve bookmarks')

for (const [fault, section, phase] of [
  ['preferences', 'preferences', 'write'], ['localData', 'localData', 'write'],
  ['secrets', 'secrets', 'write'], ['webdav', 'secrets', 'webdav'], ['reapply', 'secrets', 'reapply'],
]) {
  const d = await device(true)
  seed(d, 4)
  d.store.batchInsert('reader_page_bookmarks', [{ ...portableMark, deleted_at: 987654321, thumb_path: '' }])
  d.store.batchInsert('search_history', Array.from({ length: 129 }, (_, i) => ({
    scope_key: 'global', query_text: 'obsolete-' + i, position_index: i + 2, updated_at: i, deleted_at: 9999 + i,
  })))
  d.prefs.delete(keys.THEME_MODE)
  d.prefs.delete(keys.LLM_SOURCE_API_KEYS)
  const prefs = Object.fromEntries(d.prefs)
  const rows = snapshot(d)
  const marker = randomUUID()
  let fired = false
  function failOnce() {
    if (fired) return
    fired = true
    throw new Error('https://user:' + marker + '@example.invalid/?token=' + marker)
  }
  const put = d.settings.putSync
  d.settings.putSync = (key, value) => {
    put(key, value)
    if ((fault === 'preferences' && key === keys.THEME_MODE) ||
        (fault === 'secrets' && key === keys.LLM_SOURCE_API_KEYS) ||
        (fault === 'webdav' && key === keys.SYNC_WEBDAV_USERNAME)) failOnce()
  }
  if (fault === 'localData') {
    const execute = d.store.executeSql
    d.store.executeSql = (sql, args) => {
      execute(sql, args)
      if (/INSERT INTO local_favorites/i.test(sql)) failOnce()
    }
  }
  const bookmarks = d.PageBookmarkRepository
  const originalMarks = await bookmarks.exportActive({})
  let duringRestore, duringRollback
  if (fault === 'reapply') {
    d.ThemeSettings.restore = async () => {
      if (fired) return
      duringRestore = await bookmarks.exportActive({})
      await assert.rejects(bookmarks.add({}, '42', 0, '42:1'))
      failOnce()
    }
    const execute = d.store.executeSql
    d.store.executeSql = (sql, args) => {
      execute(sql, args)
      if (fired && /DELETE FROM reader_page_bookmarks/i.test(sql)) {
        // A reader can request a list while physical rollback is between delete and insert.
        duringRollback = bookmarks.list({}, originalMarks[0].gid)
      }
    }
  }
  const result = await d.BackupService.restoreBackup({}, envelope)
  if (fault === 'reapply') {
    assert.deepEqual(duringRestore, originalMarks)
    assert.deepEqual(await duringRollback, await bookmarks.list({}, originalMarks[0].gid))
    assert.deepEqual(await bookmarks.exportActive({}), originalMarks)
  }
  checkOAuth(d, new Map(Object.entries(prefs)))
  assert.ok(fired, 'Injection missed ' + fault)
  assert.ok(!result.ok && !JSON.stringify(result).includes(marker), fault)
  assert.deepEqual(result.failedSections, phase === 'reapply' ? envelope.sections : [section])
  assert.equal(result.message, phase)
  equalMap(Object.fromEntries(d.prefs), prefs, fault)
  const after = snapshot(d)
  for (const table of tables) assert.deepEqual(after[table], rows[table], fault + '.' + table)
}
console.log('B3 rollback and safe diagnostics passed')
