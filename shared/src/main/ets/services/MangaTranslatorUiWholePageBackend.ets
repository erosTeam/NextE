import { common } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { fileIo } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { http } from '@kit.NetworkKit'
import { ComicRenderedPage } from '../model/ComicVisualTranslation'
import { ComicVisualProviderSettings } from '../settings/ComicVisualProviderSettings'
import { sha256Hex } from '../utils/Sha256'
import {
  ComicVisualPageSource,
  ComicWholePageRenderBackend,
  ComicWholePageRenderRequest,
} from './ComicVisualTranslationBackend'
import {
  COMIC_RENDERED_PAGE_CACHE_DIRECTORY_NAME,
  ComicVisualTranslationContract,
  MAX_COMIC_RENDERED_PAGE_BYTES,
} from './ComicVisualTranslationContract'
import {
  DefaultMangaTranslatorUiSessionProvider,
  MangaTranslatorUiSessionRequest,
} from './MangaTranslatorUiSessionService'

export const MANGA_TRANSLATOR_UI_WHOLE_PAGE_PROFILE: string = 'mtu-official-whole-page-v1'
const CONFIG_PATH: string = '/config?mode=authenticated'
const RENDER_PATH: string = '/translate/with-form/image'
const MAX_CONFIG_BYTES: number = 256 * 1024
const PNG_SIGNATURE: number[] = [137, 80, 78, 71, 13, 10, 26, 10]

interface MtuApi {
  paths?: Record<string, Record<string, Object>>
}

interface MtuConfigError {
  code: string
}

interface MtuPermissions {
  username: string
}

interface MtuConfig {
  error?: MtuConfigError
  user_permissions?: MtuPermissions
}

function digest(value: string): string {
  return sha256Hex(new util.TextEncoder().encodeInto(value))
}

/**
 * Official Manga Translator UI whole-page HTTP backend.
 * Keeps the server's configured default translator/model; sends only the source image and target_lang.
 */
export class MangaTranslatorUiWholePageBackend implements ComicWholePageRenderBackend {
  private readonly context: common.UIAbilityContext
  private readonly revision: number
  private readonly session: MangaTranslatorUiSessionRequest = new MangaTranslatorUiSessionRequest()
  private readonly sessionProvider: DefaultMangaTranslatorUiSessionProvider
  private readonly profileId: string

  constructor(
    context: common.UIAbilityContext,
    address: string,
    username: string,
    password: string,
    revision: number = -1,
  ) {
    this.context = context
    this.revision = revision
    const baseUrl: string = address.trim().replace(/\/+$/, '')
    if (!/^https?:\/\/[^\s/@?#\\]+(?:\/[^\s?#\\]*)?$/.test(baseUrl) || baseUrl.length > 2048) {
      throw new Error('Manga Translator UI address is invalid')
    }
    this.session.baseUrl = baseUrl
    this.session.username = username
    this.session.password = password
    this.sessionProvider = new DefaultMangaTranslatorUiSessionProvider(revision)
    this.profileId = 'mtu-official:' + digest(JSON.stringify([baseUrl, username, password]))
  }

  sourceProfileId(): string {
    return this.profileId
  }

  sourceRevision(): number {
    return 1
  }

  modelId(): string {
    return 'server-default'
  }

  promptVersion(): string {
    return MANGA_TRANSLATOR_UI_WHOLE_PAGE_PROFILE
  }

  contextFingerprint(request: ComicWholePageRenderRequest): string {
    return digest(request.context.targetLanguage)
  }

  async checkConnection(): Promise<void> {
    const api: MtuApi = this.json(
      await this.request('/openapi.json', http.RequestMethod.GET, MAX_CONFIG_BYTES),
    ) as MtuApi
    if (!api.paths?.[RENDER_PATH]?.['post']) {
      throw new Error('Manga Translator UI whole-page API is unavailable')
    }
    await this.serverConfig()
  }

  async render(request: ComicWholePageRenderRequest): Promise<ComicRenderedPage> {
    ComicVisualTranslationContract.validateWholePageRenderRequest(request)
    if (request.identity.translationSourceProfileId !== this.profileId ||
      request.identity.renderBackendId !== this.profileId ||
      request.identity.renderProfileId !== MANGA_TRANSLATOR_UI_WHOLE_PAGE_PROFILE ||
      request.identity.translationContextFingerprint !== this.contextFingerprint(request)) {
      throw new Error('Manga Translator UI render identity is invalid')
    }
    const defaults: Record<string, Object> = await this.serverConfig()
    const languages: Record<string, string> = {
      'zh-CN': 'CHS',
      'zh-TW': 'CHT',
      'en': 'ENG',
      'ja': 'JPN',
      'ko': 'KOR',
      'fr': 'FRA',
      'de': 'DEU',
      'es': 'ESP',
      'pt': 'PTB',
      'ru': 'RUS',
    }
    const language: string | undefined = languages[request.context.targetLanguage]
    if (language === undefined) {
      throw new Error('Manga Translator UI target language is unsupported')
    }
    const config: Record<string, Object> = {}
    const keys: string[] = Object.keys(defaults)
    for (let i: number = 0; i < keys.length; i++) {
      const key: string = keys[i]
      if (key !== 'cli' && key !== 'user_permissions') {
        config[key] = defaults[key]
      }
    }
    const existingTranslator: Object | undefined = defaults['translator']
    const translator: Record<string, Object> = existingTranslator !== undefined
      ? (existingTranslator as Record<string, Object>)
      : {}
    translator['target_lang'] = language
    config['translator'] = translator
    const source: Uint8Array = await this.readSource(request.source)
    const boundary: string = 'NextE' + util.generateRandomUUID(true).replace(/-/g, '')
    const encoder: util.TextEncoder = new util.TextEncoder()
    const head: Uint8Array = encoder.encodeInto(
      `--${boundary}\r\nContent-Disposition: form-data; name="config"\r\n\r\n` +
      `${JSON.stringify(config)}\r\n--${boundary}\r\nContent-Disposition: form-data; name="image"; filename="page"` +
      `\r\nContent-Type: ${MangaTranslatorUiWholePageBackend.mime(source)}\r\n\r\n`,
    )
    const tail: Uint8Array = encoder.encodeInto(`\r\n--${boundary}--\r\n`)
    const multipart: Uint8Array = new Uint8Array(head.length + source.length + tail.length)
    multipart.set(head)
    multipart.set(source, head.length)
    multipart.set(tail, head.length + source.length)
    const result: http.HttpResponse = await this.authenticated(
      RENDER_PATH,
      http.RequestMethod.POST,
      MAX_COMIC_RENDERED_PAGE_BYTES,
      multipart.buffer as ArrayBuffer,
      'multipart/form-data; boundary=' + boundary,
    )
    if (result.responseCode !== 200 || !(result.result instanceof ArrayBuffer)) {
      throw new Error(`Manga Translator UI HTTP ${result.responseCode}`)
    }
    const bytes: ArrayBuffer = result.result
    await MangaTranslatorUiWholePageBackend.validatePng(bytes, request.source)
    ComicVisualProviderSettings.assertRuntimeRevision(this.revision)
    const page: ComicRenderedPage = new ComicRenderedPage()
    page.identity = request.identity.copy()
    page.artifactHash = sha256Hex(new Uint8Array(bytes))
    page.mimeType = 'image/png'
    page.width = request.source.imageWidth
    page.height = request.source.imageHeight
    page.byteLength = bytes.byteLength
    page.createdAt = Date.now()
    page.lastAccessAt = page.createdAt
    page.localFilePath = await this.persist(page, bytes)
    return page
  }

  private async serverConfig(): Promise<Record<string, Object>> {
    const token: string = await this.sessionProvider.acquire(this.session)
    let result: http.HttpResponse = await this.request(
      CONFIG_PATH,
      http.RequestMethod.GET,
      MAX_CONFIG_BYTES,
      token,
    )
    if (result.responseCode === 401 || (result.responseCode === 200 &&
      (this.json(result) as MtuConfig).error?.code === 'INVALID_TOKEN')) {
      this.sessionProvider.invalidate(this.session, token)
      result = await this.request(
        CONFIG_PATH,
        http.RequestMethod.GET,
        MAX_CONFIG_BYTES,
        await this.sessionProvider.acquire(this.session),
      )
    }
    const config: Object = this.json(result)
    if (typeof (config as MtuConfig).user_permissions?.username !== 'string') {
      throw new Error('Manga Translator UI returned invalid account settings')
    }
    return config as Record<string, Object>
  }

  private async authenticated(
    path: string,
    method: http.RequestMethod,
    limit: number,
    body?: ArrayBuffer,
    contentType: string = '',
  ): Promise<http.HttpResponse> {
    const token: string = await this.sessionProvider.acquire(this.session)
    const result: http.HttpResponse = await this.request(path, method, limit, token, body, contentType)
    if (result.responseCode !== 401) {
      return result
    }
    this.sessionProvider.invalidate(this.session, token)
    return this.request(
      path,
      method,
      limit,
      await this.sessionProvider.acquire(this.session),
      body,
      contentType,
    )
  }

  private async request(
    path: string,
    method: http.RequestMethod,
    limit: number,
    token: string = '',
    body?: ArrayBuffer,
    contentType: string = '',
  ): Promise<http.HttpResponse> {
    ComicVisualProviderSettings.assertRuntimeRevision(this.revision)
    const header: Record<string, string> = {
      'Accept': method === http.RequestMethod.POST ? 'image/png' : 'application/json',
    }
    if (token.length > 0) {
      header['X-Session-Token'] = token
    }
    if (contentType.length > 0) {
      header['Content-Type'] = contentType
    }
    const options: http.HttpRequestOptions = {
      method: method,
      header: header,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      maxLimit: limit,
      usingCache: false,
      maxRedirects: 0,
      connectTimeout: 8000,
      readTimeout: method === http.RequestMethod.POST ? 300000 : 15000,
    }
    if (body !== undefined) {
      options.extraData = body
    }
    const client: http.HttpRequest = http.createHttp()
    try {
      return await client.request(this.session.baseUrl + path, options)
    } finally {
      client.destroy()
    }
  }

  private json(response: http.HttpResponse): Object {
    if (response.responseCode !== 200) {
      throw new Error(`Manga Translator UI HTTP ${response.responseCode}`)
    }
    if (!(response.result instanceof ArrayBuffer) || response.result.byteLength > MAX_CONFIG_BYTES) {
      throw new Error('Manga Translator UI returned invalid settings')
    }
    const text: string = util.TextDecoder.create('utf-8').decodeToString(
      new Uint8Array(response.result),
    )
    const data: Object = JSON.parse(text) as Object
    if (data === null || typeof data !== 'object' || Array.isArray(data)) {
      throw new Error('Manga Translator UI returned invalid settings')
    }
    return data
  }

  private async readSource(source: ComicVisualPageSource): Promise<Uint8Array> {
    const stat: fileIo.Stat = await fileIo.stat(source.imageFilePath)
    if (!stat.isFile() || stat.size <= 0 || stat.size > MAX_COMIC_RENDERED_PAGE_BYTES) {
      throw new Error('Manga Translator UI source image is invalid')
    }
    const file: fileIo.File = await fileIo.open(source.imageFilePath, fileIo.OpenMode.READ_ONLY)
    const data: ArrayBuffer = new ArrayBuffer(stat.size)
    try {
      if (await fileIo.read(file.fd, data) !== data.byteLength) {
        throw new Error('Source image is incomplete')
      }
    } finally {
      await fileIo.close(file)
    }
    const bytes: Uint8Array = new Uint8Array(data)
    if (sha256Hex(bytes) !== source.imageHash) {
      throw new Error('Source image changed')
    }
    return bytes
  }

  private static mime(bytes: Uint8Array): string {
    if (PNG_SIGNATURE.every((value: number, index: number): boolean => bytes[index] === value)) {
      return 'image/png'
    }
    if (bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255) {
      return 'image/jpeg'
    }
    if (bytes[0] === 82 && bytes[1] === 73 && bytes[2] === 70 && bytes[3] === 70 &&
      bytes[8] === 87 && bytes[9] === 69 && bytes[10] === 66 && bytes[11] === 80) {
      return 'image/webp'
    }
    throw new Error('Manga Translator UI accepts PNG, JPEG and WebP pages')
  }

  private static async validatePng(
    bytes: ArrayBuffer,
    source: ComicVisualPageSource,
  ): Promise<void> {
    const signature: Uint8Array = new Uint8Array(bytes)
    if (bytes.byteLength < 24 || bytes.byteLength > MAX_COMIC_RENDERED_PAGE_BYTES ||
      !PNG_SIGNATURE.every((value: number, index: number): boolean => signature[index] === value)) {
      throw new Error('Manga Translator UI returned an invalid PNG')
    }
    const header: DataView = new DataView(bytes)
    if (header.getUint32(12) !== 0x49484452 ||
      header.getUint32(16) !== source.imageWidth ||
      header.getUint32(20) !== source.imageHeight) {
      throw new Error('Manga Translator UI changed the image size')
    }
    const png: image.ImageSource = image.createImageSource(bytes)
    try {
      const thumbnail: image.PixelMap = await png.createPixelMap({
        desiredSize: { width: 1, height: 1 },
      })
      await thumbnail.release()
    } finally {
      await png.release()
    }
  }

  private async persist(page: ComicRenderedPage, bytes: ArrayBuffer): Promise<string> {
    const dir: string = `${this.context.cacheDir}/${COMIC_RENDERED_PAGE_CACHE_DIRECTORY_NAME}`
    try {
      await fileIo.mkdir(dir, true)
    } catch (error) {
      if (!await fileIo.access(dir)) {
        throw error as Error
      }
    }
    const path: string = `${dir}/${digest(page.identity.cacheKey())}-${page.artifactHash}.png`
    const temporary: string = `${path}.part-${util.generateRandomUUID(true)}`
    try {
      const file: fileIo.File = await fileIo.open(
        temporary,
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE,
      )
      try {
        if (await fileIo.write(file.fd, bytes) !== bytes.byteLength) {
          throw new Error('Translated image write is incomplete')
        }
      } finally {
        await fileIo.close(file)
      }
      ComicVisualProviderSettings.assertRuntimeRevision(this.revision)
      await fileIo.rename(temporary, path)
      return path
    } catch (error) {
      await fileIo.unlink(temporary).catch(() => {})
      throw error as Error
    }
  }
}
