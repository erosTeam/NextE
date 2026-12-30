import assert from 'node:assert/strict'
import { device } from './backup_runtime_fixture.mjs'
import { loadShared } from './load_shared_ets.mjs'

const d = await device()
const ctx = { filesDir: '/private' }
const repo = d.PageBookmarkRepository
const rows = () => repo.list(ctx, '42')
const db = d.db
const files = new Set()
d.fs.statSync = path => ({ isFile: () => files.has(path), size: 42 })
d.fs.unlinkSync = path => assert.ok(files.delete(path))

// Reopen the existing database at v25, including an already populated unrelated table.
db.exec("DROP TABLE reader_page_bookmarks; UPDATE schema_meta SET value='25' WHERE key='schema_version';" +
  "INSERT INTO gallery_read_progress(scope_key,gid,page_index,updated_at,deleted_at) VALUES ('global','42',3,4,0)")
d.store.version = 25
for (let pass = 0; pass < 2; pass++) {
  const { LocalDataStore } = loadShared('storage/LocalDataStore', { relationalStore: d.relationalStore, DiagnosticLogger: d.DiagnosticLogger })
  d.store.version = 25
  await LocalDataStore.open(ctx)
  assert.equal(d.store.version, 26)
  assert.equal(db.prepare("SELECT value FROM schema_meta WHERE key='schema_version'").get().value, '26')
  assert.equal(db.prepare('SELECT page_index FROM gallery_read_progress').get().page_index, 3)
  assert.deepEqual(db.prepare('PRAGMA index_info(idx_page_bookmarks_gallery)').all().map(c => c.name),
    ['scope_key', 'gid', 'deleted_at', 'page_index'])
}
await Promise.all([repo.add(ctx, '42', 7, '42:8'), repo.add(ctx, '42', 0, '42:1')])
assert.deepEqual((await rows()).map(r => r.pageIndex), [0, 7])
assert.equal(d.bookmarkImageName('../42', 0), '')
assert.equal(d.bookmarkImageName('42', -1), '')
assert.equal(d.bookmarkImage(ctx.filesDir, { ...(await rows())[0], thumbPath: '../private' }), '')
const name = d.bookmarkImageName('42', 7)
const path = ctx.filesDir + '/' + name
files.add(path)
db.prepare('UPDATE reader_page_bookmarks SET thumb_path=? WHERE page_index=7').run(name)
const saved = await repo.exportActive(ctx)
await repo.beginRestore()
await assert.rejects(repo.add(ctx, '42', 10, '42:11'))
await repo.restore(ctx, saved)
repo.endRestore(ctx, true)
assert.equal((await rows())[1].thumbPath, name)
assert.ok(files.has(path))
db.exec("CREATE TRIGGER abort_delete BEFORE UPDATE ON reader_page_bookmarks WHEN NEW.page_index=7 " +
  "BEGIN SELECT RAISE(ABORT, 'interrupted'); END")
await assert.rejects(repo.remove(ctx, await rows()), /interrupted/)
assert.equal((await rows()).length, 2)
assert.ok(files.has(path))
db.exec('DROP TRIGGER abort_delete')
const first = (await rows())[0]
await repo.remove(ctx, await rows())
assert.equal(files.size, 0)
assert.equal((await rows()).length, 0)
assert.equal(db.prepare('SELECT count(*) AS n FROM reader_page_bookmarks WHERE deleted_at>0').get().n, 2)
await repo.add(ctx, '42', 0, '42:1')
await assert.rejects(repo.remove(ctx, [first]), /Stale/)
assert.equal((await rows()).length, 1)

// Restore must drain an accepted edit before snapshotting, while refusing later writes.
const accepted = repo.add(ctx, '42', 4, '42:5')
const restoring = repo.beginRestore()
await assert.rejects(repo.add(ctx, '42', 5, '42:6'))
await accepted
assert.ok(await restoring)
assert.deepEqual((await rows()).map(r => r.pageIndex), [0, 4])
repo.endRestore(ctx, false)
assert.equal(repo.validBackup([{ ...saved[0], pageKey: '' }]), false)
assert.equal(repo.validBackup([{ ...saved[0], pageKey: '99:1' }]), false)

const { bookmarkRegion } = loadShared('storage/PageBookmarkThumbnail', d)
for (const [w, h, y, kept] of [[1200, 600, 0, 600], [500, 500, 0, 500], [480, 640, 0, 640],
  [480, 800, 80, 640], [480, 960, 160, 640], [480, 961, 0, 640], [270, 3000, 0, 360]]) {
  assert.deepEqual(bookmarkRegion(w, h), { x: 0, y, size: { width: w, height: kept } })
}
console.log('Page bookmark v25 migration, transactions, local files and full-width geometry passed')

// Delay the real publication path across a page change and a deletion. Only ImageKit and file IO are mocked.
d.store.querySqlSync = d.store.querySql
d.store.executeSync = d.store.executeSql
const size = { width: 200, height: 200 }
const release = () => {}
let finishEncoding
const image = {
  CropAndScaleStrategy: { CROP_FIRST: 1 },
  createImageSource: () => ({ getImageInfo: () => ({ size }), release,
    createPixelMap: () => ({ getImageInfoSync: () => ({ size }), release }) }),
  createImagePacker: () => ({ release, packToData: () => new Promise(resolve => { finishEncoding = resolve }) }),
}
Object.assign(d.fs, {
  OpenMode: {}, open: uri => ({ fd: uri }), close() {}, accessSync: p => files.has(p), mkdirSync() {},
  write: (p, data) => { files.add(p); return data.byteLength },
  renameSync: (from, to) => { assert.ok(files.delete(from)); files.add(to) },
})
const { PageBookmarkThumbnail } = loadShared('storage/PageBookmarkThumbnail', { ...d, image,
  util: { generateRandomUUID: () => 'temp' } })
for (const index of [1, 3]) {
  let work
  finishEncoding = null
  await repo.add(ctx, '42', index, '42:' + (index + 1), mark => {
    work = PageBookmarkThumbnail.fill(ctx, mark, 'file:///original.jpg')
  })
  await new Promise(resolve => setImmediate(resolve))
  const original = (await rows()).find(row => row.pageIndex === index)
  if (index === 3) {
    await repo.remove(ctx, [original])
    await repo.add(ctx, '42', index, original.pageKey)
  }
  finishEncoding(new ArrayBuffer(42))
  await work
  const row = (await rows()).find(row => row.pageIndex === index)
  assert.equal(row.thumbPath, index === 1 ? d.bookmarkImageName('42', index) : '')
  assert.equal(Boolean(d.bookmarkImage(ctx.filesDir, row)), index === 1)
}
assert.equal(files.size, 1)
