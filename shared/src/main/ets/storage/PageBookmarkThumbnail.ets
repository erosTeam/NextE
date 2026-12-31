import { fileIo as fs } from '@kit.CoreFileKit'
import { common } from '@kit.AbilityKit'
import { image } from '@kit.ImageKit'
import { util } from '@kit.ArkTS'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { LocalDataStore } from './LocalDataStore'
import { PageBookmark, bookmarkImageName, bookmarkImage } from './PageBookmarkFiles'
import { PageBookmarkRepository, pageBookmarkChanges } from './PageBookmarkRepository'

const pending = new Map<string, () => boolean>()

// Preserve dialogue at both edges. A long strip opens at the top, so preview that landing.
export function bookmarkRegion(width: number, height: number): image.Region {
  const h = width * 4 >= height * 3 ? height : Math.floor(width * 4 / 3)
  const y = height > h * 1.5 ? 0 : Math.floor((height - h) / 2)
  return { x: 0, y: y, size: { width: width, height: h } }
}

async function encodeBookmarkImage(uri: string): Promise<ArrayBuffer> {
  const file = await fs.open(uri, fs.OpenMode.READ_ONLY)
  try {
    const source = image.createImageSource(file.fd)
    try {
      const size = (await source.getImageInfo()).size
      // Never trim the sides. Long strips start at the bookmark landing point.
      const w = size.width
      const region = bookmarkRegion(w, size.height)
      const h = region.size.height
      const ratio = Math.min(1, 1440 / Math.max(w, h))
      const pixels = await source.createPixelMap({
        desiredRegion: region,
        desiredSize: { width: Math.max(1, Math.round(w * ratio)), height: Math.max(1, Math.round(h * ratio)) },
        cropAndScaleStrategy: image.CropAndScaleStrategy.CROP_FIRST,
      })
      let scaled: image.PixelMap | undefined
      try {
        // Low-pass before JPEG encoding. Interpolation
        // at display time cannot recover screentones lost by a direct decode.
        const decoded = pixels.getImageInfoSync().size
        const scale = Math.min(1, Math.min(w, 480) / decoded.width, Math.min(h, 640) / decoded.height)
        if (scale < 1) {
          try {
            scaled = await pixels.createScaledPixelMap(scale, scale, image.AntiAliasingLevel.HIGH)
          } catch (_) {
            scaled = await pixels.createScaledPixelMap(scale, scale, image.AntiAliasingLevel.MEDIUM)
          }
        }
        const packer = image.createImagePacker()
        try {
          return await packer.packToData(scaled ?? pixels, { format: 'image/jpeg', quality: 85 })
        } finally { await packer.release() }
      } finally {
        try {
          if (scaled && scaled !== pixels) await scaled.release()
        } finally { await pixels.release() }
      }
    } finally { await source.release() }
  } finally { await fs.close(file) }
}

export class PageBookmarkThumbnail {
  static async fill(context: common.UIAbilityContext, mark: PageBookmark, uri: string,
    stillRequested: () => boolean = (): boolean => true): Promise<void> {
    const name = bookmarkImageName(mark.gid, mark.pageIndex)
    const revision = PageBookmarkRepository.restoreRevision
    if (!name || pageBookmarkChanges.restoring || !stillRequested() || bookmarkImage(context.filesDir, mark) ||
      (!uri.startsWith('/') && !uri.startsWith('file://'))) return
    const job = name + ':' + mark.pageKey + ':' + mark.updatedAt + ':' + mark.thumbPath + ':' + revision
    // One encode per exact row. A reopened sheet can take over a departed tile's
    // request. A displayed original remains valid independently of the sheet.
    const owner = pending.get(job)
    if (owner) {
      if (!owner()) pending.set(job, stillRequested)
      return
    }
    const current = (): boolean => !pageBookmarkChanges.restoring &&
      revision === PageBookmarkRepository.restoreRevision && pending.get(job)?.() === true
    const path = context.filesDir + '/' + name
    const temp = path + '.' + util.generateRandomUUID(true) + '.tmp'
    pending.set(job, stillRequested)
    let stage = 'encode'
    try {
      // NextE display URIs prepend file:// to the raw sandbox path, including literal % and #.
      const data = await encodeBookmarkImage(uri.startsWith('file:///') ? uri.substring(7) : uri)
      stage = 'write'
      if (!current()) return
      const dir = context.filesDir + '/page-bookmarks'
      if (!fs.accessSync(dir)) fs.mkdirSync(dir, true)
      const file = await fs.open(temp, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY)
      try {
        if (await fs.write(file.fd, data) !== data.byteLength) return
      } finally { await fs.close(file) }
      stage = 'link'
      await PageBookmarkRepository.enqueue(async (): Promise<void> => {
        const store = await LocalDataStore.open(context)
        if (!current()) return
        // No await between revalidating this exact observation, atomic publication and the RDB link.
        const where = " WHERE scope_key='global' AND gid=? AND page_index=? AND page_key=? " +
          "AND updated_at=? AND thumb_path=? AND deleted_at=0"
        const row = store.querySqlSync('SELECT 1 FROM reader_page_bookmarks' + where,
          [mark.gid, mark.pageIndex, mark.pageKey, mark.updatedAt, mark.thumbPath])
        try {
          if (!row.goToNextRow()) return
        } finally { row.close() }
        if (bookmarkImage(context.filesDir, mark)) return
        fs.renameSync(temp, path)
        try {
          store.executeSync('UPDATE reader_page_bookmarks SET thumb_path=?' + where,
            [name, mark.gid, mark.pageIndex, mark.pageKey, mark.updatedAt, mark.thumbPath])
        } catch (error) {
          fs.unlinkSync(path)
          throw error as Error
        }
        pageBookmarkChanges.revision++
      })
    } catch (error) {
      DiagnosticLogger.warn('reader', 'bookmark_thumbnail_failed', stage + ' ' + (error as Error).name)
      // The bookmark is durable even when its source disappears. Retry on the next visible observation.
    } finally {
      pending.delete(job)
      try { if (fs.accessSync(temp)) fs.unlinkSync(temp) } catch (_) {}
    }
  }
}
