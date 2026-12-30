import { fileIo as fs } from '@kit.CoreFileKit'

export interface PageBookmark {
  gid: string
  pageIndex: number
  pageKey: string
  updatedAt: number
  thumbPath: string
}

export function validBookmarkPage(gid: string, index: number): boolean {
  return typeof gid === 'string' && /^[1-9][0-9]{0,19}$/.test(gid) &&
    Number.isSafeInteger(index) && index >= 0 && index < 2147483647
}

// Even a physical row is not authority to open or unlink an arbitrary path.
export function bookmarkImageName(gid: string, index: number): string {
  return validBookmarkPage(gid, index) ? 'page-bookmarks/' + gid + '-' + index + '.jpg' : ''
}

export function bookmarkImage(filesDir: string, mark: PageBookmark): string {
  const name = bookmarkImageName(mark.gid, mark.pageIndex)
  if (!filesDir || !name || mark.thumbPath !== name) return ''
  const path = filesDir + '/' + name
  try {
    const stat = fs.statSync(path)
    if (stat.isFile() && stat.size > 0) return path
  } catch (_) {}
  return ''
}

export function removeBookmarkImage(filesDir: string, mark: PageBookmark): void {
  const path = bookmarkImage(filesDir, mark)
  if (path) {
    try { fs.unlinkSync(path) } catch (_) {} // A committed deletion stays committed.
  }
}
