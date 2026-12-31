import { common } from '@kit.AbilityKit'
import { relationalStore } from '@kit.ArkData'
import { BackupPageBookmark } from '../backup/BackupTypes'
import { LocalDataStore } from './LocalDataStore'
import { bookmarkImage, PageBookmark, removeBookmarkImage, validBookmarkPage } from './PageBookmarkFiles'

const ACTIVE: string = "SELECT gid,page_index,page_key,updated_at,thumb_path FROM reader_page_bookmarks " +
  "WHERE scope_key='global' AND deleted_at=0"
const SAVE: string = "INSERT OR REPLACE INTO reader_page_bookmarks " +
  "(scope_key,gid,page_index,page_key,updated_at,thumb_path,deleted_at) VALUES ('global',?,?,?,?,?,0)"

@ObservedV2
export class PageBookmarkChanges {
  @Trace revision: number = 0
  @Trace restoring: boolean = false
}

export const pageBookmarkChanges: PageBookmarkChanges = new PageBookmarkChanges()

// Both archive and online ReaderPage keys are built from the gallery and source page number.
function validPageKey(gid: string, key: string): boolean {
  return typeof key === 'string' && key.startsWith(gid + ':') && /^[0-9]+$/.test(key.slice(gid.length + 1))
}

export class PageBookmarkRepository {
  private static operations: Promise<void> = Promise.resolve()
  private static obsolete: PageBookmark[] = []
  private static beforeReplace: PageBookmark[] | null = null
  static restoreRevision: number = 0

  // Block new edits before draining the queue. Even a failed restore invalidates in-flight encodes.
  static async beginRestore(): Promise<boolean> {
    if (pageBookmarkChanges.restoring) return false
    pageBookmarkChanges.restoring = true
    PageBookmarkRepository.restoreRevision++
    await PageBookmarkRepository.operations
    return true
  }

  static endRestore(context: common.UIAbilityContext, success: boolean): void {
    if (success) {
      for (const mark of PageBookmarkRepository.obsolete) removeBookmarkImage(context.filesDir, mark)
    }
    PageBookmarkRepository.obsolete = []
    PageBookmarkRepository.beforeReplace = null
    pageBookmarkChanges.restoring = false
    pageBookmarkChanges.revision++
  }

  static async list(context: common.UIAbilityContext, gid: string): Promise<PageBookmark[]> {
    if (!validBookmarkPage(gid, 0)) return []
    return PageBookmarkRepository.snapshot(context, gid)
  }

  private static snapshot(context: common.UIAbilityContext, gid: string = ''): Promise<PageBookmark[]> {
    return PageBookmarkRepository.ordered(async (): Promise<PageBookmark[]> => {
      // The RDB commit is provisional until secrets and live settings also succeed.
      // Never publish those rows to a concurrent reader or portable export.
      const previous = PageBookmarkRepository.beforeReplace
      if (previous !== null) {
        return previous.filter((row: PageBookmark): boolean => !gid || row.gid === gid)
          .map((row: PageBookmark): PageBookmark => {
            return { gid: row.gid, pageIndex: row.pageIndex, pageKey: row.pageKey,
              updatedAt: row.updatedAt, thumbPath: row.thumbPath }
          })
      }
      return PageBookmarkRepository.read(await LocalDataStore.open(context), gid)
    })
  }

  private static async read(store: relationalStore.RdbStore, gid: string = ''): Promise<PageBookmark[]> {
    return LocalDataStore.readQuery<PageBookmark[]>(store, ACTIVE +
      (gid ? ' AND gid=? ORDER BY page_index' : ' ORDER BY gid,page_index'), gid ? [gid] : [],
      (cursor: relationalStore.ResultSet): PageBookmark[] => {
        const rows: PageBookmark[] = []
        while (cursor.goToNextRow()) {
          rows.push({ gid: cursor.getString(0), pageIndex: cursor.getDouble(1), pageKey: cursor.getString(2),
            updatedAt: cursor.getDouble(3), thumbPath: cursor.getString(4) })
        }
        if (rows.length !== cursor.rowCount) throw new Error('Incomplete bookmark read')
        return rows
      })
  }

  static async exportActive(context: common.UIAbilityContext): Promise<BackupPageBookmark[]> {
    const rows = await PageBookmarkRepository.snapshot(context)
    return rows.map((row: PageBookmark): BackupPageBookmark => {
      return { gid: row.gid, pageIndex: row.pageIndex, pageKey: row.pageKey, updatedAt: row.updatedAt }
    })
  }

  static validBackup(rows: BackupPageBookmark[]): boolean {
    if (!Array.isArray(rows)) return false
    const seen = new Set<string>()
    for (const row of rows) {
      if (!row || !validBookmarkPage(row.gid, row.pageIndex) || !validPageKey(row.gid, row.pageKey) ||
        !Number.isSafeInteger(row.updatedAt) || row.updatedAt < 0 || row.updatedAt > 8640000000000000) return false
      const key = row.gid + ':' + row.pageIndex
      if (seen.has(key)) return false
      seen.add(key)
    }
    return true
  }

  private static async clock(store: relationalStore.RdbStore): Promise<number> {
    return LocalDataStore.readQuery<number>(store,
      "SELECT COALESCE(MAX(MAX(updated_at,deleted_at)),0) FROM reader_page_bookmarks WHERE scope_key='global'", [],
      (row: relationalStore.ResultSet): number => {
        if (!row.goToNextRow()) throw new Error('Missing bookmark clock')
        return Math.max(Date.now(), row.getDouble(0) + 1)
      })
  }

  static async restore(context: common.UIAbilityContext, entries: BackupPageBookmark[]): Promise<void> {
    if (!pageBookmarkChanges.restoring || !PageBookmarkRepository.validBackup(entries)) {
      throw new Error('Invalid bookmark restore')
    }
    await PageBookmarkRepository.ordered((): Promise<void> => PageBookmarkRepository.replaceRows(context, entries))
  }

  private static async replaceRows(context: common.UIAbilityContext, entries: BackupPageBookmark[]): Promise<void> {
    const store = await LocalDataStore.open(context)
    store.beginTransaction()
    try {
      const old = new Map<string, PageBookmark>()
      const previous = await PageBookmarkRepository.read(store)
      for (const mark of previous) old.set(mark.gid + ':' + mark.pageIndex, mark)
      const now = await PageBookmarkRepository.clock(store)
      await store.executeSql("UPDATE reader_page_bookmarks SET deleted_at=?,updated_at=?,thumb_path='' " +
        "WHERE scope_key='global' AND deleted_at=0", [now, now])
      for (const entry of entries) {
        const key = entry.gid + ':' + entry.pageIndex
        const mark = old.get(key)
        let thumb = ''
        if (mark && mark.pageKey === entry.pageKey && bookmarkImage(context.filesDir, mark)) {
          thumb = mark.thumbPath
          old.delete(key)
        }
        await store.executeSql(SAVE, [entry.gid, entry.pageIndex, entry.pageKey, Math.max(now, entry.updatedAt), thumb])
      }
      store.commit()
      PageBookmarkRepository.beforeReplace = previous
      // Secrets and live settings can still fail. Only BackupService knows when rollback is impossible.
      PageBookmarkRepository.obsolete = Array.from(old.values())
    } catch (error) {
      store.rollBack()
      throw error as Error
    }
  }

  // A late encode must not join an in-flight edit transaction on the same RDB handle.
  static enqueue(work: () => Promise<void>): Promise<void> {
    if (pageBookmarkChanges.restoring) return Promise.reject(new Error('Restore in progress'))
    return PageBookmarkRepository.ordered(work)
  }

  // Physical rollback also replaces this table, including for pre-bookmark
  // backups. Keep reads off the shared handle until the entire transaction ends.
  static rollbackLocalData(work: () => Promise<void>): Promise<void> {
    if (!pageBookmarkChanges.restoring) return Promise.reject(new Error('No active restore'))
    return PageBookmarkRepository.ordered(work)
  }

  // Restore rejects new edits, not snapshots. Keep all reads outside a
  // transaction on the same handle and let a failed operation release the queue.
  private static ordered<T>(work: () => Promise<T>): Promise<T> {
    const next = PageBookmarkRepository.operations.then(work)
    PageBookmarkRepository.operations = next.then((): void => {}, (): void => {})
    return next
  }

  static add(context: common.UIAbilityContext, gid: string, index: number, key: string,
    added?: (mark: PageBookmark) => void): Promise<void> {
    return PageBookmarkRepository.edit(context, gid, [], index, key, added)
  }

  static remove(context: common.UIAbilityContext, marks: PageBookmark[]): Promise<void> {
    if (marks.length === 0) return Promise.resolve()
    return PageBookmarkRepository.edit(context, marks[0].gid, marks, -1, '')
  }

  private static edit(context: common.UIAbilityContext, gid: string, marks: PageBookmark[],
    index: number, key: string,
    added?: (mark: PageBookmark) => void): Promise<void> {
    const work = async (): Promise<void> => {
      // enqueue already accepted this edit. beginRestore waits for it before taking the snapshot.
      if (!validBookmarkPage(gid, 0)) throw new Error('Bookmark write denied')
      const store = await LocalDataStore.open(context)
      store.beginTransaction()
      const removed: PageBookmark[] = []
      let inserted: PageBookmark | null = null
      try {
        const now = await PageBookmarkRepository.clock(store)
        const current = await PageBookmarkRepository.read(store, gid)
        if (marks.length === 0) {
          if (!validBookmarkPage(gid, index) || !validPageKey(gid, key)) throw new Error('Invalid page')
          if (!current.some((row: PageBookmark): boolean => row.pageIndex === index)) {
            await store.executeSql(SAVE, [gid, index, key, now, ''])
            inserted = { gid, pageIndex: index, pageKey: key, updatedAt: now, thumbPath: '' }
          }
        } else {
          const byPage = new Map<number, PageBookmark>()
          for (const row of current) byPage.set(row.pageIndex, row)
          for (const mark of marks) {
            const row = byPage.get(mark.pageIndex)
            if (!row || mark.gid !== gid || row.updatedAt !== mark.updatedAt || row.pageKey !== mark.pageKey) {
              throw new Error('Stale bookmark selection')
            }
            await store.executeSql("UPDATE reader_page_bookmarks SET updated_at=?,deleted_at=?,thumb_path='' " +
              "WHERE scope_key='global' AND gid=? AND page_index=? AND updated_at=? AND deleted_at=0",
              [now, now, gid, row.pageIndex, row.updatedAt])
            removed.push(row)
          }
        }
        store.commit()
      } catch (error) {
        store.rollBack()
        throw error as Error
      }
      for (const row of removed) removeBookmarkImage(context.filesDir, row)
      pageBookmarkChanges.revision++
      if (inserted && added) added(inserted)
    }
    return PageBookmarkRepository.enqueue(work)
  }
}
