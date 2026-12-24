import { TestLayoutIsolation } from '../settings/TestLayoutIsolation'
import { common } from '@kit.AbilityKit'
import { relationalStore } from '@kit.ArkData'
import { EhConstants } from '../constants/EhConstants'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { EhGallery, EhGalleryVersion } from '../model/EhGallery'
import {
  EhGalleryComment,
  EhGalleryCommentLink,
  EhGalleryCommentInlineImage,
  EhGalleryCommentTextSpan,
} from '../model/EhGalleryComment'
import { EhGalleryImage } from '../model/EhGalleryImage'
import { EhGalleryImageParser } from '../parser/EhGalleryImageParser'
import { Favcat } from '../model/Favcat'
import { GalleryList } from '../model/GalleryList'
import { SimpleTag } from '../model/SimpleTag'
import { CacheStat } from './CacheStat'
import { TagGroup } from '../model/TagGroup'
import { GalleryDetailResult } from '../network/EhApiService'
import { EhCookieStore } from '../network/EhCookieStore'
import { LocalDataStore } from '../storage/LocalDataStore'

const CACHE_KIND_GALLERY_LIST: string = 'gallery_list'
const CACHE_KIND_GALLERY_DETAIL: string = 'gallery_detail'
const LIST_TTL_MS: number = 30 * 60 * 1000
const DETAIL_TTL_MS: number = 6 * 60 * 60 * 1000
const MAX_LIST_ROWS_PER_CACHE: number = 50
const MAX_CACHE_ROWS_PER_KIND: number = 128
const MAX_PRELOADED_GALLERY_LISTS: number = 24
const MAX_RECENT_GALLERY_DETAILS: number = 8
// The durable per-kind cap is maintained in batches, so a burst may temporarily hold up to one interval extra rows.
const CACHE_MAINTENANCE_INTERVAL: number = 32

// Persist comments as plain field snapshots. EhGalleryComment/link/span/image are @ObservedV2 and
// direct JSON.stringify turns their backing fields into `__ob_*` keys, which only the read-side
// compatibility decoder understands. Writing plain fields keeps new cache rows readable by both
// plain and legacy decoders.
class CacheCommentLinkSnapshot {
  start: number = 0
  end: number = 0
  url: string = ''
}

class CacheCommentSpanSnapshot {
  start: number = 0
  end: number = 0
  url: string = ''
  bold: boolean = false
  italic: boolean = false
  underline: boolean = false
  strike: boolean = false
  color: string = ''
}

class CacheCommentImageSnapshot {
  position: number = 0
  src: string = ''
  href: string = ''
  alt: string = ''
}

class CacheCommentSnapshot {
  commentId: string = ''
  memberId: string = ''
  author: string = ''
  postedTime: string = ''
  contentText: string = ''
  contentLinks: CacheCommentLinkSnapshot[] = []
  contentSpans: CacheCommentSpanSnapshot[] = []
  contentImages: CacheCommentImageSnapshot[] = []
  score: string = ''
  vote: number = 0
  canEdit: boolean = false
  canVote: boolean = false
  scoreDetails: string[] = []
  isUploader: boolean = false
  translationText: string = ''
  translationSpans: CacheCommentSpanSnapshot[] = []
  translationShown: boolean = false
  translationLoading: boolean = false
  translationAutoStarted: boolean = false
}

class CacheGalleryDetailSnapshot {
  gallery: EhGallery = new EhGallery()
  images: EhGalleryImage[] = []
  comments: CacheCommentSnapshot[] = []
  previewPageCount: number = 1
  tagTranslationVersion: string = ''
}

const SQL_SELECT_CACHE: string =
  'SELECT payload FROM eh_page_cache WHERE kind = ? AND cache_key = ? AND expires_at > ? LIMIT 1'
const SQL_UPSERT_CACHE: string =
  'INSERT OR REPLACE INTO eh_page_cache ' +
  '(kind, cache_key, payload, cached_at, expires_at, accessed_at) VALUES (?, ?, ?, ?, ?, ?)'
const SQL_TOUCH_CACHE: string =
  'UPDATE eh_page_cache SET accessed_at = ? WHERE kind = ? AND cache_key = ?'
const SQL_DELETE_EXPIRED_CACHE: string = 'DELETE FROM eh_page_cache WHERE expires_at <= ?'
const SQL_PRUNE_KIND_CACHE: string =
  'DELETE FROM eh_page_cache WHERE kind = ? AND cache_key NOT IN (' +
  'SELECT cache_key FROM eh_page_cache WHERE kind = ? ORDER BY accessed_at DESC LIMIT ?' +
  ')'

/**
 * A short-lived staging area between deferred startup warming and the first list VM that consumes it.
 * The durable RDB cache remains authoritative, so evicting an unused preload only falls back to the same
 * existing RDB read. Copy at both boundaries to keep a consuming VM from mutating another staged snapshot.
 */
export class PreloadedGalleryListMemoryCache {
  private readonly maxEntries: number
  private entries: Map<string, GalleryList> = new Map()

  constructor(maxEntries: number = MAX_PRELOADED_GALLERY_LISTS) {
    this.maxEntries = maxEntries > 0 ? maxEntries : 1
  }

  put(cacheKey: string, list: GalleryList): void {
    if (cacheKey.length === 0) {
      return
    }
    this.entries.delete(cacheKey)
    this.entries.set(cacheKey, list.copy())
    this.trim()
  }

  take(cacheKey: string): GalleryList | null {
    const cached: GalleryList | undefined = this.entries.get(cacheKey)
    if (cached === undefined) {
      return null
    }
    this.entries.delete(cacheKey)
    return cached.copy()
  }

  clear(): void {
    this.entries.clear()
  }

  size(): number {
    return this.entries.size
  }

  private trim(): void {
    while (this.entries.size > this.maxEntries) {
      let found: boolean = false
      let oldest: string = ''
      this.entries.forEach((_list: GalleryList, cacheKey: string): void => {
        if (!found) {
          found = true
          oldest = cacheKey
        }
      })
      if (!found) {
        return
      }
      this.entries.delete(oldest)
    }
  }
}

/**
 * Recently rendered detail snapshots for same-process back-and-reopen navigation. Unlike startup list
 * preloads this is non-consuming: a second detail page must still get the same fast snapshot. Both
 * boundaries copy so page-local comment/tag/rating mutations cannot contaminate another detail route.
 */
export class RecentGalleryDetailMemoryCache {
  private readonly maxEntries: number
  private entries: Map<string, GalleryDetailResult> = new Map()

  constructor(maxEntries: number = MAX_RECENT_GALLERY_DETAILS) {
    this.maxEntries = maxEntries > 0 ? maxEntries : 1
  }

  put(cacheKey: string, detail: GalleryDetailResult): void {
    if (cacheKey.length === 0) {
      return
    }
    this.entries.delete(cacheKey)
    this.entries.set(cacheKey, EhPageCacheService.copyGalleryDetail(detail))
    this.trim()
  }

  get(cacheKey: string): GalleryDetailResult | null {
    const cached: GalleryDetailResult | undefined = this.entries.get(cacheKey)
    if (cached === undefined) {
      return null
    }
    this.entries.delete(cacheKey)
    this.entries.set(cacheKey, cached)
    return EhPageCacheService.copyGalleryDetail(cached)
  }

  clear(): void {
    this.entries.clear()
  }

  size(): number {
    return this.entries.size
  }

  private trim(): void {
    while (this.entries.size > this.maxEntries) {
      let found: boolean = false
      let oldest: string = ''
      this.entries.forEach((_detail: GalleryDetailResult, cacheKey: string): void => {
        if (!found) {
          found = true
          oldest = cacheKey
        }
      })
      if (!found) {
        return
      }
      this.entries.delete(oldest)
    }
  }
}

export class EhPageCacheService {
  private static preloadedGalleryLists: PreloadedGalleryListMemoryCache = new PreloadedGalleryListMemoryCache()
  private static recentGalleryDetails: RecentGalleryDetailMemoryCache = new RecentGalleryDetailMemoryCache()
  /** Per-kind maintenance is intentionally amortized; a fresh process always cleans on its first save. */
  private static cacheMaintenanceWriteCounts: Map<string, number> = new Map<string, number>()
  /** Prevent concurrent saves from duplicating a due prune while retaining an immediate retry on failure. */
  private static cacheMaintenanceInFlightKinds: Set<string> = new Set<string>()
  /** Writes arriving during a prune make the next save due again, so their cadence is not lost. */
  private static cacheMaintenanceFollowUpKinds: Set<string> = new Set<string>()

  // Count + total payload bytes of the unexpired page cache (gallery list + detail), for the cache page.
  static async stat(context: common.UIAbilityContext): Promise<CacheStat> {
    const out: CacheStat = new CacheStat()
    try {
      const store: relationalStore.RdbStore = await LocalDataStore.open(context)
      const rs: relationalStore.ResultSet = await store.querySql(
        'SELECT COUNT(*) AS c, COALESCE(SUM(LENGTH(payload)), 0) AS b FROM eh_page_cache WHERE expires_at > ?',
        [Date.now()],
      )
      try {
        if (rs.goToFirstRow()) {
          out.count = rs.getDouble(rs.getColumnIndex('c'))
          out.bytes = rs.getDouble(rs.getColumnIndex('b'))
        }
      } finally {
        rs.close()
      }
    } catch (error) {
      DiagnosticLogger.warn('page-cache', 'stat_failed', (error as Error).message)
    }
    return out
  }

  static async clearAll(context: common.UIAbilityContext): Promise<void> {
    try {
      const store: relationalStore.RdbStore = await LocalDataStore.open(context)
      await store.executeSql('DELETE FROM eh_page_cache')
      EhPageCacheService.preloadedGalleryLists.clear()
      EhPageCacheService.recentGalleryDetails.clear()
      EhPageCacheService.cacheMaintenanceWriteCounts.clear()
      EhPageCacheService.cacheMaintenanceFollowUpKinds.clear()
    } catch (error) {
      DiagnosticLogger.warn('page-cache', 'clear_failed', (error as Error).message)
    }
  }

  static homeListKey(isEx: boolean, source: string, toplistTl: number): string {
    const sourceKey: string = source.length > 0 ? source : 'front'
    return EhPageCacheService.scopedKey(
      isEx,
      `home:${EhPageCacheService.encode(sourceKey)}:tl:${toplistTl}`,
    )
  }

  /** Per-custom-profile home list cache key. The content revision keeps an old profile query from
   * being replayed after a search/category/favcat edit while display-only changes retain the cache. */
  static homeProfileKey(isEx: boolean, uuid: string, revision: string): string {
    return EhPageCacheService.scopedKey(
      isEx,
      `home:profile:${EhPageCacheService.encode(uuid)}:rev:${EhPageCacheService.encode(revision)}`,
    )
  }

  static favoritesListKey(isEx: boolean, favcat: string, order: string): string {
    const favcatKey: string = favcat.length > 0 ? favcat : 'a'
    const orderKey: string = order.length > 0 ? order : 'default'
    return EhPageCacheService.scopedKey(
      isEx,
      `favorites:${EhPageCacheService.encode(favcatKey)}:order:${EhPageCacheService.encode(orderKey)}`,
    )
  }

  static galleryDetailKey(isEx: boolean, gid: string, token: string): string {
    return EhPageCacheService.scopedKey(
      isEx,
      `detail:${EhPageCacheService.encode(gid)}:${EhPageCacheService.encode(token)}`,
    )
  }

  static async loadGalleryList(
    context: common.UIAbilityContext,
    cacheKey: string,
  ): Promise<GalleryList | null> {
    if (TestLayoutIsolation.catalogEnabled()) return null
    const payload: string = await EhPageCacheService.loadPayload(
      context,
      CACHE_KIND_GALLERY_LIST,
      cacheKey,
    )
    if (payload.length === 0) {
      return null
    }
    try {
      const raw: GalleryList = JSON.parse(payload) as GalleryList
      return EhPageCacheService.reviveGalleryList(raw)
    } catch (error) {
      DiagnosticLogger.warn('page-cache', 'gallery_list_decode_failed', (error as Error).message)
      return null
    }
  }

  static async preloadGalleryList(
    context: common.UIAbilityContext,
    cacheKey: string,
  ): Promise<void> {
    const cached: GalleryList | null = await EhPageCacheService.loadGalleryList(context, cacheKey)
    if (cached !== null) {
      EhPageCacheService.preloadedGalleryLists.put(cacheKey, cached)
      DiagnosticLogger.info('page-cache', 'preload_list_hit', `rows=${cached.gallerys.length}`)
    }
  }

  static takePreloadedGalleryList(cacheKey: string): GalleryList | null {
    const cached: GalleryList | null = EhPageCacheService.preloadedGalleryLists.take(cacheKey)
    if (cached === null) {
      return null
    }
    DiagnosticLogger.info('page-cache', 'preload_list_take', `rows=${cached.gallerys.length}`)
    return cached
  }

  /** Return a copy of a same-process detail snapshot without consuming it. */
  static getRecentGalleryDetail(cacheKey: string): GalleryDetailResult | null {
    const cached: GalleryDetailResult | null = EhPageCacheService.recentGalleryDetails.get(cacheKey)
    DiagnosticLogger.info(
      'page-cache',
      cached === null ? 'detail_memory_miss' : 'detail_memory_hit',
      `entries=${EhPageCacheService.recentGalleryDetails.size()}`,
    )
    return cached
  }

  static async saveGalleryList(
    context: common.UIAbilityContext,
    cacheKey: string,
    list: GalleryList,
  ): Promise<void> {
    if (TestLayoutIsolation.catalogEnabled()) return
    const snapshot: GalleryList = list.copy()
    if (snapshot.gallerys.length > MAX_LIST_ROWS_PER_CACHE) {
      snapshot.gallerys = snapshot.gallerys.slice(0, MAX_LIST_ROWS_PER_CACHE)
    }
    await EhPageCacheService.savePayload(
      context,
      CACHE_KIND_GALLERY_LIST,
      cacheKey,
      JSON.stringify(snapshot),
      LIST_TTL_MS,
    )
  }

  static async loadGalleryDetail(
    context: common.UIAbilityContext,
    cacheKey: string,
  ): Promise<GalleryDetailResult | null> {
    const payload: string = await EhPageCacheService.loadPayload(
      context,
      CACHE_KIND_GALLERY_DETAIL,
      cacheKey,
    )
    if (payload.length === 0) {
      return null
    }
    try {
      const detail: GalleryDetailResult = EhPageCacheService.decodeGalleryDetailPayload(payload)
      EhPageCacheService.recentGalleryDetails.put(cacheKey, detail)
      return detail
    } catch (error) {
      DiagnosticLogger.warn('page-cache', 'gallery_detail_decode_failed', (error as Error).message)
      return null
    }
  }

  /** Decodes one persisted gallery-detail payload so codec migration remains directly testable. */
  static decodeGalleryDetailPayload(payload: string): GalleryDetailResult {
    const raw: GalleryDetailResult = JSON.parse(payload) as GalleryDetailResult
    return EhPageCacheService.reviveGalleryDetail(raw)
  }

  static async saveGalleryDetail(
    context: common.UIAbilityContext,
    cacheKey: string,
    detail: GalleryDetailResult,
  ): Promise<void> {
    const snapshot: GalleryDetailResult = EhPageCacheService.copyGalleryDetail(detail)
    EhPageCacheService.recentGalleryDetails.put(cacheKey, snapshot)
    await EhPageCacheService.savePayload(
      context,
      CACHE_KIND_GALLERY_DETAIL,
      cacheKey,
      EhPageCacheService.serializeGalleryDetail(snapshot),
      DETAIL_TTL_MS,
    )
  }

  private static scopedKey(isEx: boolean, body: string): string {
    const site: string = isEx ? 'exhentai' : 'e-hentai'
    return `${site}:member:${EhPageCacheService.accountKey()}:${body}`
  }

  private static accountKey(): string {
    const memberId: string = EhCookieStore.getInstance().get(EhConstants.COOKIE_MEMBER_ID)
    return memberId.length > 0 ? EhPageCacheService.encode(memberId) : 'anon'
  }

  private static encode(value: string): string {
    return encodeURIComponent(value)
  }

  private static async loadPayload(
    context: common.UIAbilityContext,
    kind: string,
    cacheKey: string,
  ): Promise<string> {
    try {
      const now: number = Date.now()
      const store: relationalStore.RdbStore = await LocalDataStore.open(context)
      const args: relationalStore.ValueType[] = [kind, cacheKey, now]
      const resultSet: relationalStore.ResultSet = await store.querySql(SQL_SELECT_CACHE, args)
      try {
        if (!resultSet.goToFirstRow()) {
          DiagnosticLogger.info('page-cache', 'load_miss', kind)
          return ''
        }
        const payloadIndex: number = resultSet.getColumnIndex('payload')
        const payload: string = resultSet.isColumnNull(payloadIndex)
          ? ''
          : resultSet.getString(payloadIndex)
        await store.executeSql(SQL_TOUCH_CACHE, [now, kind, cacheKey])
        DiagnosticLogger.info('page-cache', 'load_hit', `${kind} bytes=${payload.length}`)
        return payload
      } finally {
        resultSet.close()
      }
    } catch (error) {
      DiagnosticLogger.warn('page-cache', 'load_failed', (error as Error).message)
      return ''
    }
  }

  private static async savePayload(
    context: common.UIAbilityContext,
    kind: string,
    cacheKey: string,
    payload: string,
    ttlMs: number,
  ): Promise<void> {
    try {
      const now: number = Date.now()
      const store: relationalStore.RdbStore = await LocalDataStore.open(context)
      const args: relationalStore.ValueType[] = [kind, cacheKey, payload, now, now + ttlMs, now]
      await store.executeSql(SQL_UPSERT_CACHE, args)
      const runMaintenance: boolean = EhPageCacheService.shouldRunMaintenance(kind)
      let maintenanceStatus: string = 'skipped'
      if (runMaintenance) {
        try {
          await store.executeSql(SQL_DELETE_EXPIRED_CACHE, [now])
          await store.executeSql(SQL_PRUNE_KIND_CACHE, [kind, kind, MAX_CACHE_ROWS_PER_KIND])
          EhPageCacheService.finishMaintenance(kind, true)
          maintenanceStatus = 'done'
        } catch (error) {
          EhPageCacheService.finishMaintenance(kind, false)
          maintenanceStatus = 'failed'
          DiagnosticLogger.warn('page-cache', 'maintenance_failed', `${kind}: ${(error as Error).message}`)
        }
      }
      DiagnosticLogger.info('page-cache', 'save_ok', `${kind} bytes=${payload.length} maintenance=${maintenanceStatus}`)
    } catch (error) {
      DiagnosticLogger.warn('page-cache', 'save_failed', (error as Error).message)
    }
  }

  /** First save and every later interval clean expiry + restore the per-kind retention cap. */
  private static shouldRunMaintenance(kind: string): boolean {
    if (EhPageCacheService.cacheMaintenanceInFlightKinds.has(kind)) {
      EhPageCacheService.cacheMaintenanceFollowUpKinds.add(kind)
      return false
    }
    const writes: number | undefined = EhPageCacheService.cacheMaintenanceWriteCounts.get(kind)
    if (writes === undefined || writes >= CACHE_MAINTENANCE_INTERVAL - 1) {
      EhPageCacheService.cacheMaintenanceInFlightKinds.add(kind)
      return true
    }
    EhPageCacheService.cacheMaintenanceWriteCounts.set(kind, writes + 1)
    return false
  }

  /** Keep failed or overlapped maintenance due so the next cache save does not skip a needed prune. */
  private static finishMaintenance(kind: string, succeeded: boolean): void {
    EhPageCacheService.cacheMaintenanceInFlightKinds.delete(kind)
    const hasFollowUp: boolean = EhPageCacheService.cacheMaintenanceFollowUpKinds.delete(kind)
    EhPageCacheService.cacheMaintenanceWriteCounts.set(
      kind,
      succeeded && !hasFollowUp ? 0 : CACHE_MAINTENANCE_INTERVAL - 1,
    )
  }

  private static reviveGalleryList(raw: GalleryList): GalleryList {
    const out: GalleryList = new GalleryList()
    out.nextGid = EhPageCacheService.safeString(raw.nextGid)
    out.prevGid = EhPageCacheService.safeString(raw.prevGid)
    out.maxPage = EhPageCacheService.safeNumber(raw.maxPage)
    out.nextPage = EhPageCacheService.safeNumber(raw.nextPage, -1)
    out.prevPage = EhPageCacheService.safeNumber(raw.prevPage, -1)
    out.favOrder = EhPageCacheService.safeString(raw.favOrder)
    out.gallerys = EhPageCacheService.reviveGalleries(raw.gallerys)
    out.favList = EhPageCacheService.reviveFavcats(raw.favList)
    return out
  }

  private static reviveGalleryDetail(raw: GalleryDetailResult): GalleryDetailResult {
    return new GalleryDetailResult(
      EhPageCacheService.reviveGallery(raw.gallery),
      EhPageCacheService.reviveImages(raw.images),
      EhPageCacheService.reviveComments(raw.comments),
      EhPageCacheService.safeNumber(raw.previewPageCount, 1),
      EhPageCacheService.safeString(raw.tagTranslationVersion),
    )
  }

  static copyGalleryDetail(detail: GalleryDetailResult): GalleryDetailResult {
    return new GalleryDetailResult(
      detail.gallery.copy(),
      detail.images.map((image: EhGalleryImage) => image.copy()),
      EhPageCacheService.copyComments(detail.comments),
      detail.previewPageCount,
      detail.tagTranslationVersion,
    )
  }

  /** Plain-field JSON snapshot for durable detail cache rows (no @ObservedV2 backing keys). */
  static serializeGalleryDetail(detail: GalleryDetailResult): string {
    const out: CacheGalleryDetailSnapshot = new CacheGalleryDetailSnapshot()
    out.gallery = detail.gallery
    out.images = detail.images
    out.comments = detail.comments.map((comment: EhGalleryComment): CacheCommentSnapshot => {
      return EhPageCacheService.plainComment(comment)
    })
    out.previewPageCount = detail.previewPageCount
    out.tagTranslationVersion = detail.tagTranslationVersion
    return JSON.stringify(out)
  }

  private static plainComment(comment: EhGalleryComment): CacheCommentSnapshot {
    const out: CacheCommentSnapshot = new CacheCommentSnapshot()
    out.commentId = EhPageCacheService.observedString(comment, 'commentId')
    out.memberId = EhPageCacheService.observedString(comment, 'memberId')
    out.author = EhPageCacheService.observedString(comment, 'author')
    out.postedTime = EhPageCacheService.observedString(comment, 'postedTime')
    out.contentText = EhPageCacheService.observedString(comment, 'contentText')
    out.contentLinks = EhPageCacheService.copyCommentLinks(
      EhPageCacheService.observedList(comment, 'contentLinks'),
    ).map((link: EhGalleryCommentLink): CacheCommentLinkSnapshot => {
      const plain: CacheCommentLinkSnapshot = new CacheCommentLinkSnapshot()
      plain.start = link.start
      plain.end = link.end
      plain.url = link.url
      return plain
    })
    out.contentSpans = EhPageCacheService.plainSpans(
      EhPageCacheService.observedList(comment, 'contentSpans'),
    )
    out.contentImages = EhPageCacheService.copyCommentImages(
      EhPageCacheService.observedList(comment, 'contentImages'),
    ).map((image: EhGalleryCommentInlineImage): CacheCommentImageSnapshot => {
      const plain: CacheCommentImageSnapshot = new CacheCommentImageSnapshot()
      plain.position = image.position
      plain.src = image.src
      plain.href = image.href
      plain.alt = image.alt
      return plain
    })
    out.score = EhPageCacheService.observedString(comment, 'score')
    out.vote = EhPageCacheService.observedNumber(comment, 'vote')
    out.canEdit = EhPageCacheService.observedBoolean(comment, 'canEdit')
    out.canVote = EhPageCacheService.observedBoolean(comment, 'canVote')
    out.scoreDetails = EhPageCacheService.copyStringArray(
      EhPageCacheService.observedList(comment, 'scoreDetails'),
    )
    out.isUploader = EhPageCacheService.observedBoolean(comment, 'isUploader')
    out.translationText = EhPageCacheService.observedString(comment, 'translationText')
    out.translationSpans = EhPageCacheService.plainSpans(
      EhPageCacheService.observedList(comment, 'translationSpans'),
    )
    out.translationShown = EhPageCacheService.observedBoolean(comment, 'translationShown')
    out.translationLoading = EhPageCacheService.observedBoolean(comment, 'translationLoading')
    out.translationAutoStarted = EhPageCacheService.observedBoolean(comment, 'translationAutoStarted')
    return out
  }

  private static plainSpans(raw: Object[]): CacheCommentSpanSnapshot[] {
    return EhPageCacheService.copyCommentSpans(raw).map(
      (span: EhGalleryCommentTextSpan): CacheCommentSpanSnapshot => {
        const plain: CacheCommentSpanSnapshot = new CacheCommentSpanSnapshot()
        plain.start = span.start
        plain.end = span.end
        plain.url = span.url
        plain.bold = span.bold
        plain.italic = span.italic
        plain.underline = span.underline
        plain.strike = span.strike
        plain.color = span.color
        return plain
      },
    )
  }

  private static reviveGalleries(raw: EhGallery[]): EhGallery[] {
    const rows: EhGallery[] = []
    if (raw === undefined || raw === null) {
      return rows
    }
    raw.forEach((g: EhGallery) => rows.push(EhPageCacheService.reviveGallery(g)))
    return rows
  }

  private static reviveGallery(raw: EhGallery): EhGallery {
    if (raw === undefined || raw === null) {
      return new EhGallery()
    }
    const g: EhGallery = new EhGallery(
      EhPageCacheService.safeString(raw.gid),
      EhPageCacheService.safeString(raw.token),
    )
    g.url = EhPageCacheService.safeString(raw.url)
    g.thumbUrl = EhPageCacheService.safeString(raw.thumbUrl)
    g.thumbUrlL = EhPageCacheService.safeString(raw.thumbUrlL)
    g.imgWidth = EhPageCacheService.safeNumber(raw.imgWidth)
    g.imgHeight = EhPageCacheService.safeNumber(raw.imgHeight)
    g.englishTitle = EhPageCacheService.safeString(raw.englishTitle)
    g.japaneseTitle = EhPageCacheService.safeString(raw.japaneseTitle)
    g.category = EhPageCacheService.safeString(raw.category)
    g.uploader = EhPageCacheService.safeString(raw.uploader)
    g.posted = EhPageCacheService.safeString(raw.posted)
    g.postTime = EhPageCacheService.safeString(raw.postTime)
    g.language = EhPageCacheService.safeString(raw.language)
    g.fileCount = EhPageCacheService.safeString(raw.fileCount)
    g.fileSize = EhPageCacheService.safeNumber(raw.fileSize)
    g.fileSizeText = EhPageCacheService.safeString(raw.fileSizeText)
    g.expunged = EhPageCacheService.safeBoolean(raw.expunged)
    g.rating = EhPageCacheService.safeNumber(raw.rating)
    g.ratingFallBack = EhPageCacheService.safeNumber(raw.ratingFallBack)
    g.ratingCount = EhPageCacheService.safeString(raw.ratingCount)
    g.numberOfReviews = EhPageCacheService.safeString(raw.numberOfReviews)
    g.colorRating = EhPageCacheService.safeString(raw.colorRating)
    g.isRated = EhPageCacheService.safeBoolean(raw.isRated)
    g.favcat = EhPageCacheService.safeString(raw.favcat)
    g.favTitle = EhPageCacheService.safeString(raw.favTitle)
    g.favNote = EhPageCacheService.safeString(raw.favNote)
    g.favoritedCount = EhPageCacheService.safeString(raw.favoritedCount)
    g.simpleTags = EhPageCacheService.reviveSimpleTags(raw.simpleTags)
    g.tagGroups = EhPageCacheService.reviveTagGroups(raw.tagGroups)
    g.translated = EhPageCacheService.safeString(raw.translated)
    g.torrentCount = EhPageCacheService.safeString(raw.torrentCount)
    g.archiverLink = EhPageCacheService.safeString(raw.archiverLink)
    g.visible = EhPageCacheService.safeString(raw.visible)
    g.parentTitle = EhPageCacheService.safeString(raw.parentTitle)
    g.parentUrl = EhPageCacheService.safeString(raw.parentUrl)
    g.parentGid = EhPageCacheService.safeString(raw.parentGid)
    g.parentToken = EhPageCacheService.safeString(raw.parentToken)
    g.newerVersions = EhPageCacheService.reviveGalleryVersions(raw.newerVersions)
    g.apiuid = EhPageCacheService.safeString(raw.apiuid)
    g.apikey = EhPageCacheService.safeString(raw.apikey)
    g.showKey = EhPageCacheService.safeString(raw.showKey)
    g.pageOfList = EhPageCacheService.safeNumber(raw.pageOfList)
    g.lastViewTime = EhPageCacheService.safeNumber(raw.lastViewTime)
    return g
  }

  private static reviveSimpleTags(raw: SimpleTag[]): SimpleTag[] {
    const tags: SimpleTag[] = []
    if (raw === undefined || raw === null) {
      return tags
    }
    raw.forEach((t: SimpleTag) => {
      const siteLabel: string = EhPageCacheService.safeString(t.siteLabel)
      const namespace: string = EhPageCacheService.safeString(t.namespace)
      const tag: SimpleTag = new SimpleTag(
        EhPageCacheService.safeString(t.text),
        siteLabel.length > 0
          ? EhPageCacheService.safeString(t.translat)
          : EhPageCacheService.stripLegacyGeneratedPrefix(
              namespace,
              EhPageCacheService.safeString(t.translat),
            ),
        namespace,
      )
      tag.siteLabel = siteLabel
      tag.color = EhPageCacheService.safeString(t.color)
      tag.backgroundColor = EhPageCacheService.safeString(t.backgroundColor)
      tag.vote = EhPageCacheService.safeNumber(t.vote)
      tags.push(tag)
    })
    return tags
  }

  private static stripLegacyGeneratedPrefix(namespace: string, translated: string): string {
    const prefix: string = `${EhConstants.compactNamespace(namespace)}:`
    if (prefix.length > 1 && translated.startsWith(prefix)) {
      return translated.substring(prefix.length)
    }
    return translated
  }

  private static reviveTagGroups(raw: TagGroup[]): TagGroup[] {
    const groups: TagGroup[] = []
    if (raw === undefined || raw === null) {
      return groups
    }
    raw.forEach((g: TagGroup) => {
      groups.push(
        new TagGroup(
          EhPageCacheService.safeString(g.namespace),
          EhPageCacheService.reviveSimpleTags(g.tags),
        ),
      )
    })
    return groups
  }

  private static reviveGalleryVersions(raw: EhGalleryVersion[]): EhGalleryVersion[] {
    const versions: EhGalleryVersion[] = []
    if (raw === undefined || raw === null) {
      return versions
    }
    raw.forEach((item: EhGalleryVersion) => {
      const gid: string = EhPageCacheService.safeString(item.gid)
      const token: string = EhPageCacheService.safeString(item.token)
      if (gid.length === 0 || token.length === 0) {
        return
      }
      const version: EhGalleryVersion = new EhGalleryVersion()
      version.gid = gid
      version.token = token
      version.title = EhPageCacheService.safeString(item.title)
      version.posted = EhPageCacheService.safeString(item.posted)
      versions.push(version)
    })
    return versions
  }

  private static reviveFavcats(raw: Favcat[]): Favcat[] {
    const favcats: Favcat[] = []
    if (raw === undefined || raw === null) {
      return favcats
    }
    raw.forEach((f: Favcat) => {
      favcats.push(
        new Favcat(
          EhPageCacheService.safeString(f.favId),
          EhPageCacheService.safeString(f.favTitle),
          EhPageCacheService.safeNumber(f.totNum),
          EhPageCacheService.safeBoolean(f.isPlaceholder),
        ),
      )
    })
    return favcats
  }

  private static reviveImages(raw: EhGalleryImage[]): EhGalleryImage[] {
    const images: EhGalleryImage[] = []
    let restoredLegacyPreviewGeometry: number = 0
    if (raw === undefined || raw === null) {
      return images
    }
    raw.forEach((image: EhGalleryImage) => {
      const next: EhGalleryImage = new EhGalleryImage(EhPageCacheService.safeNumber(image.page))
      next.imgkey = EhPageCacheService.safeString(image.imgkey)
      next.sUrl = EhPageCacheService.safeString(image.sUrl)
      next.thumbUrl = EhPageCacheService.safeString(image.thumbUrl)
      next.thumbWidth = EhPageCacheService.safeNumber(image.thumbWidth)
      next.thumbHeight = EhPageCacheService.safeNumber(image.thumbHeight)
      next.thumbOffsetX = EhPageCacheService.safeNumber(image.thumbOffsetX)
      next.spriteWidth = EhPageCacheService.safeNumber(image.spriteWidth)
      next.spriteHeight = EhPageCacheService.safeNumber(image.spriteHeight)
      // This is deliberately a cache-schema migration, not a URL/dimension heuristic. Before
      // `previewGeometryWholePage` existed, gallery_detail payloads could only be written through
      // GalleryDetailViewModel from EhApiService.getGalleryDetail(), whose images come from
      // EhGalleryImageParser. Reapply the exact parser predicate only when that serialized
      // attestation is absent. Explicit false remains authoritative, and local/download/image-page
      // seeds never pass through this gallery-detail cache decoder.
      const legacyParserAttestationMissing: boolean = image.previewGeometryWholePage === undefined
      next.previewGeometryWholePage = legacyParserAttestationMissing
        ? EhGalleryImageParser.previewGeometryCoversWholePage(next)
        : EhPageCacheService.safeBoolean(image.previewGeometryWholePage)
      if (legacyParserAttestationMissing && next.previewGeometryWholePage) {
        restoredLegacyPreviewGeometry = restoredLegacyPreviewGeometry + 1
      }
      next.imageUrl = EhPageCacheService.safeString(image.imageUrl)
      next.originImageUrl = EhPageCacheService.safeString(image.originImageUrl)
      next.showKey = EhPageCacheService.safeString(image.showKey)
      next.reloadKey = EhPageCacheService.safeString(image.reloadKey)
      images.push(next)
    })
    if (restoredLegacyPreviewGeometry > 0) {
      DiagnosticLogger.info(
        'page-cache',
        'legacy_detail_preview_geometry_restored',
        `origin=gallery_detail_parser_cache images=${restoredLegacyPreviewGeometry}`,
      )
    }
    return images
  }

  private static reviveComments(raw: EhGalleryComment[]): EhGalleryComment[] {
    const comments: EhGalleryComment[] = []
    if (raw === undefined || raw === null) {
      return comments
    }
    raw.forEach((c: EhGalleryComment) => {
      const comment: EhGalleryComment = new EhGalleryComment()
      // EhGalleryComment is @ObservedV2: JSON.stringify persists its backing fields as `__ob_*`.
      // Read both spellings so a cached detail keeps its comments instead of dropping them and
      // re-inserting them above the already-visible preview when the network result lands.
      comment.commentId = EhPageCacheService.observedString(c, 'commentId')
      comment.memberId = EhPageCacheService.observedString(c, 'memberId')
      comment.author = EhPageCacheService.observedString(c, 'author')
      comment.postedTime = EhPageCacheService.observedString(c, 'postedTime')
      comment.contentText = EhPageCacheService.observedString(c, 'contentText')
      comment.contentLinks = EhPageCacheService.copyCommentLinks(
        EhPageCacheService.observedList(c, 'contentLinks'),
      )
      comment.contentSpans = EhPageCacheService.copyCommentSpans(
        EhPageCacheService.observedList(c, 'contentSpans'),
      )
      comment.contentImages = EhPageCacheService.copyCommentImages(
        EhPageCacheService.observedList(c, 'contentImages'),
      )
      comment.score = EhPageCacheService.observedString(c, 'score')
      comment.vote = EhPageCacheService.observedNumber(c, 'vote')
      comment.canEdit = EhPageCacheService.observedBoolean(c, 'canEdit')
      comment.canVote = EhPageCacheService.observedBoolean(c, 'canVote')
      comment.scoreDetails = EhPageCacheService.copyStringArray(
        EhPageCacheService.observedList(c, 'scoreDetails'),
      )
      comment.isUploader = EhPageCacheService.observedBoolean(c, 'isUploader')
      comment.translationText = EhPageCacheService.observedString(c, 'translationText')
      comment.translationSpans = EhPageCacheService.copyCommentSpans(
        EhPageCacheService.observedList(c, 'translationSpans'),
      )
      comment.translationShown = EhPageCacheService.observedBoolean(c, 'translationShown')
      comment.translationLoading = EhPageCacheService.observedBoolean(c, 'translationLoading')
      comment.translationAutoStarted = EhPageCacheService.observedBoolean(c, 'translationAutoStarted')
      comments.push(comment)
    })
    return comments
  }

  private static copyComments(comments: EhGalleryComment[]): EhGalleryComment[] {
    return EhPageCacheService.reviveComments(comments)
  }

  private static copyCommentLinks(raw: Object[]): EhGalleryCommentLink[] {
    const out: EhGalleryCommentLink[] = []
    if (raw === undefined || raw === null) {
      return out
    }
    raw.forEach((value: Object) => {
      const link: EhGalleryCommentLink = new EhGalleryCommentLink()
      link.start = EhPageCacheService.observedNumber(value, 'start')
      link.end = EhPageCacheService.observedNumber(value, 'end')
      link.url = EhPageCacheService.observedString(value, 'url')
      out.push(link)
    })
    return out
  }

  private static copyCommentSpans(raw: Object[]): EhGalleryCommentTextSpan[] {
    const out: EhGalleryCommentTextSpan[] = []
    if (raw === undefined || raw === null) {
      return out
    }
    raw.forEach((value: Object) => {
      const span: EhGalleryCommentTextSpan = new EhGalleryCommentTextSpan()
      span.start = EhPageCacheService.observedNumber(value, 'start')
      span.end = EhPageCacheService.observedNumber(value, 'end')
      span.url = EhPageCacheService.observedString(value, 'url')
      span.bold = EhPageCacheService.observedBoolean(value, 'bold')
      span.italic = EhPageCacheService.observedBoolean(value, 'italic')
      span.underline = EhPageCacheService.observedBoolean(value, 'underline')
      span.strike = EhPageCacheService.observedBoolean(value, 'strike')
      span.color = EhPageCacheService.observedString(value, 'color')
      out.push(span)
    })
    return out
  }

  private static copyCommentImages(raw: Object[]): EhGalleryCommentInlineImage[] {
    const out: EhGalleryCommentInlineImage[] = []
    if (raw === undefined || raw === null) {
      return out
    }
    raw.forEach((value: Object) => {
      const image: EhGalleryCommentInlineImage = new EhGalleryCommentInlineImage()
      image.position = EhPageCacheService.observedNumber(value, 'position')
      image.src = EhPageCacheService.observedString(value, 'src')
      image.href = EhPageCacheService.observedString(value, 'href')
      image.alt = EhPageCacheService.observedString(value, 'alt')
      out.push(image)
    })
    return out
  }

  private static observedValue(raw: Object | null | undefined, name: string): Object | null | undefined {
    if (raw === undefined || raw === null) {
      return undefined
    }
    const record: Record<string, Object> = raw as Record<string, Object>
    const value: Object | undefined = record[name]
    if (value !== undefined && value !== null) {
      return value
    }
    return record[`__ob_${name}`]
  }

  private static observedString(raw: Object | null | undefined, name: string): string {
    const value: Object | null | undefined = EhPageCacheService.observedValue(raw, name)
    return typeof value === 'string' ? value : ''
  }

  private static observedNumber(raw: Object | null | undefined, name: string): number {
    const value: Object | null | undefined = EhPageCacheService.observedValue(raw, name)
    return typeof value === 'number' ? value : 0
  }

  private static observedBoolean(raw: Object | null | undefined, name: string): boolean {
    const value: Object | null | undefined = EhPageCacheService.observedValue(raw, name)
    return typeof value === 'boolean' ? value : false
  }

  private static observedList(raw: Object | null | undefined, name: string): Object[] {
    const value: Object | null | undefined = EhPageCacheService.observedValue(raw, name)
    return Array.isArray(value) ? value as Object[] : []
  }

  private static copyStringArray(raw: Object[]): string[] {
    const out: string[] = []
    if (raw === undefined || raw === null) {
      return out
    }
    raw.forEach((value: Object) => out.push(typeof value === 'string' ? value : ''))
    return out
  }

  private static safeString(value: string | null | undefined): string {
    return typeof value === 'string' ? value : ''
  }

  private static safeNumber(value: number | null | undefined, fallback: number = 0): number {
    return typeof value === 'number' ? value : fallback
  }

  private static safeBoolean(value: boolean | null | undefined): boolean {
    return typeof value === 'boolean' ? value : false
  }
}
