import { image } from '@kit.ImageKit'
import { CacheStrategy, ImageKnife, ImageKnifeOptionV2 } from '@ohos/imageknifepro'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'

const COVER_BITMAP_MAX_ENTRIES: number = 64
const COVER_BITMAP_MAX_BYTES: number = 24 * 1024 * 1024

class CoverBitmapEntry {
  readonly key: string
  readonly token: number
  readonly pixelMap: image.PixelMap
  readonly byteSize: number
  lastAccessAt: number
  leaseCount: number = 0
  indexed: boolean = true

  constructor(key: string, token: number, pixelMap: image.PixelMap, byteSize: number) {
    this.key = key
    this.token = token
    this.pixelMap = pixelMap
    this.byteSize = byteSize
    this.lastAccessAt = Date.now()
  }
}

/**
 * A component may render a PixelMap only while it owns a lease. The cache is the sole owner that
 * eventually calls PixelMap.release(), so a recycled card can never release a bitmap still shown by
 * another card or another layout (mirrors Koma CoverPixelMapLease).
 */
export class GalleryCoverLease {
  readonly pixelMap: image.PixelMap
  readonly key: string
  readonly token: number
  released: boolean = false

  constructor(pixelMap: image.PixelMap, key: string, token: number) {
    this.pixelMap = pixelMap
    this.key = key
    this.token = token
  }
}

function pixelMapByteSize(pixelMap: image.PixelMap): number {
  try {
    return Math.max(1, pixelMap.getPixelBytesNumber())
  } catch (_error) {
    return 1
  }
}

/**
 * Bounded process-local thumbnail bitmap cache, keyed by the thumbnail source URL.
 *
 * The decoded bitmap is remembered after the ImageKnifePro thumbnail has actually displayed it, so the
 * same visible work can paint immediately in the destination layout of a style switch instead of
 * waiting for a fresh decode (Koma's CachedCoverImage memory-hit first frame). Entries live only while
 * the app process runs; ImageKnife's own memory/file cache remains the loader and failure fallback.
 * A reused card whose bound work changes acquires the new work's lease synchronously and releases the
 * previous lease after the new bitmap is installed, so the previous work's picture is never shown
 * under the new card.
 */
export class GalleryCoverBitmapCache {
  private readonly entriesByKey: Map<string, CoverBitmapEntry> = new Map<string, CoverBitmapEntry>()
  private readonly entriesByToken: Map<number, CoverBitmapEntry> = new Map<number, CoverBitmapEntry>()
  private readonly pending: Set<string> = new Set<string>()
  private indexedBytes: number = 0
  private nextToken: number = 1

  acquire(key: string): GalleryCoverLease | undefined {
    if (key.length === 0) {
      return undefined
    }
    const entry: CoverBitmapEntry | undefined = this.entriesByKey.get(key)
    if (entry === undefined || !entry.indexed) {
      return undefined
    }
    entry.lastAccessAt = Date.now()
    entry.leaseCount += 1
    return new GalleryCoverLease(entry.pixelMap, entry.key, entry.token)
  }

  release(lease: GalleryCoverLease | undefined): void {
    if (lease === undefined || lease.released) {
      return
    }
    lease.released = true
    const entry: CoverBitmapEntry | undefined = this.entriesByToken.get(lease.token)
    if (entry === undefined || entry.pixelMap !== lease.pixelMap) {
      return
    }
    entry.leaseCount = Math.max(0, entry.leaseCount - 1)
    entry.lastAccessAt = Date.now()
    if (!entry.indexed && entry.leaseCount === 0) {
      this.destroyEntry(entry)
      return
    }
    this.evictIfNeeded()
  }

  /**
   * Fetch the already-decoded bitmap for `src` from ImageKnifePro's memory cache using the adapter's
   * exact option (the native cache key includes objectFit/border/downSampling/desiredSize/signature).
   * The adapter must call this only after this exact option's content was loaded, so the lookup is a
   * pure memory-cache read and never starts a network request.
   */
  remember(src: string, option: ImageKnifeOptionV2, signature: string): void {
    if (src.length === 0 || this.entriesByKey.has(src) || this.pending.has(src)) {
      return
    }
    this.pending.add(src)
    const lookup: ImageKnifeOptionV2 = new ImageKnifeOptionV2()
    lookup.loadSrc = option.loadSrc
    lookup.objectFit = option.objectFit
    lookup.objectRepeat = option.objectRepeat
    lookup.border = option.border
    lookup.signature = option.signature
    lookup.downSampling = option.downSampling
    lookup.desiredSize = option.desiredSize
    lookup.forceWatch = option.forceWatch
    ImageKnife.getInstance().getCacheImage(lookup, CacheStrategy.MEMORY, signature, false)
      .then((data): void => {
        this.pending.delete(src)
        if (data === undefined || data.pixelmapList === undefined || data.pixelmapList.length === 0) {
          return
        }
        const frames: Array<PixelMap> = data.pixelmapList
        const first: image.PixelMap = frames[0]
        for (let i = 1; i < frames.length; i++) {
          void frames[i].release().catch((): void => {})
        }
        this.put(src, first)
      })
      .catch((_error: Error): void => {
        this.pending.delete(src)
      })
  }

  private put(key: string, pixelMap: image.PixelMap): void {
    const existing: CoverBitmapEntry | undefined = this.entriesByKey.get(key)
    if (existing !== undefined && existing.indexed) {
      void pixelMap.release().catch((): void => {})
      return
    }
    const entry: CoverBitmapEntry = new CoverBitmapEntry(key, this.nextToken, pixelMap, pixelMapByteSize(pixelMap))
    this.nextToken += 1
    this.entriesByKey.set(key, entry)
    this.entriesByToken.set(entry.token, entry)
    this.indexedBytes += entry.byteSize
    this.evictIfNeeded()
  }

  private evictIfNeeded(): void {
    while (this.entriesByKey.size > COVER_BITMAP_MAX_ENTRIES || this.indexedBytes > COVER_BITMAP_MAX_BYTES) {
      let candidate: CoverBitmapEntry | undefined = undefined
      this.entriesByKey.forEach((entry: CoverBitmapEntry): void => {
        if (entry.leaseCount > 0) {
          return
        }
        if (candidate === undefined || entry.lastAccessAt < candidate.lastAccessAt) {
          candidate = entry
        }
      })
      if (candidate === undefined) {
        return
      }
      this.destroyEntry(candidate)
    }
  }

  private destroyEntry(entry: CoverBitmapEntry): void {
    if (this.entriesByToken.get(entry.token) !== entry) {
      return
    }
    if (this.entriesByKey.get(entry.key) === entry) {
      this.entriesByKey.delete(entry.key)
      this.indexedBytes -= entry.byteSize
    }
    this.entriesByToken.delete(entry.token)
    entry.indexed = false
    try {
      void entry.pixelMap.release().catch((_error: Error): void => {
        DiagnosticLogger.warn('cover_bitmap_cache', 'release_failed', '')
      })
    } catch (_error) {
      DiagnosticLogger.warn('cover_bitmap_cache', 'release_failed', '')
    }
  }

}

export const galleryCoverBitmapCache: GalleryCoverBitmapCache = new GalleryCoverBitmapCache()
