import { TestLayoutIsolation } from '../settings/TestLayoutIsolation'
import axios, {
  AxiosAdapter,
  AxiosPromise,
  AxiosRequestConfig,
  AxiosResponse,
  InternalAxiosRequestConfig,
} from '@ohos/axios'
import { http } from '@kit.NetworkKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { EhConstants } from '../constants/EhConstants'
import { EhCookieStore } from './EhCookieStore'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'

/** One gallery run owns its active transfers until their files are closed. */
export class EhDownloadCancellation {
  private stopped: boolean = false
  private listeners: Set<() => void> = new Set<() => void>()

  cancelled(): boolean { return this.stopped }

  check(): void {
    if (this.stopped) throw new Error('binary download cancelled')
  }

  subscribe(listener: () => void): () => void {
    if (this.stopped) listener()
    else this.listeners.add(listener)
    return (): void => { this.listeners.delete(listener) }
  }

  cancel(): void {
    this.stopped = true
    this.listeners.forEach((listener: () => void): void => { listener() })
    this.listeners.clear()
  }
}

export interface EhTextResponse {
  statusCode: number
  body: string
  // Server Set-Cookie response (HttpResponse.cookies). Used to capture igneous/identity cookies that EH
  // sets on a response (igneous from exhentai.org/uconfig.php, ipb_* from a forums password login).
  cookies?: string
  // Full response headers as a JSON string. HttpResponse.cookies is LOSSY (it drops the igneous
  // Set-Cookie from exhentai.org/uconfig.php), so Set-Cookie capture reads auth cookies from here.
  rawHeader?: string
}

const MAX_RETRIES: number = 3
const CONNECT_TIMEOUT_MS: number = 10000
const READ_TIMEOUT_MS: number = 20000
const BINARY_STREAM_READ_TIMEOUT_MS: number = 120000
const BACKOFF_BASE_MS: number = 800
const MAX_BINARY_BYTES: number = 100 * 1024 * 1024
const IMAGE_ACCEPT: string = 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8'
const STREAM_PROGRESS_INTERVAL_MS: number = 250

/**
 * EH HTTP transport. Text/form requests go through @ohos/axios. Binary downloads use axios
 * adapters backed by @ohos.net.http streaming so app/public download paths and resumable Range
 * writes keep their existing file semantics. Sets the desktop Chrome UA + Accept headers EH
 * expects, injects the cookie jar (forced nw=1), and auto-gzip. Read-only requests use
 * exponential-backoff retry on transport errors / 5xx. Remote writes are always single-attempt:
 * a timeout after EH applied a comment, vote, tag, favorite, or archive request is ambiguous and
 * must not be turned into a duplicate write by the transport layer.
 *
 * Anti-block (per the dropped-domain-fronting decision): standard requests + DoH/fallback-IP
 * resolution + user proxy/VPN are layered in later via a pluggable resolver; M1 connects
 * directly (the table site is reachable on the test network).
 */
export class EhHttpClient {
  private static instance: EhHttpClient

  static getInstance(): EhHttpClient {
    if (!EhHttpClient.instance) {
      EhHttpClient.instance = new EhHttpClient()
    }
    return EhHttpClient.instance
  }

  async getText(url: string): Promise<EhTextResponse> {
    return await EhHttpClient.requestTextWithAxios(
      url,
      'GET',
      '',
      '',
      '',
      'http_get_retry',
      true,
    )
  }

  /**
   * Send a GET exactly once when the server exposes a remote write as an action URL. Callers must
   * classify that endpoint before using this escape hatch; ordinary reads should keep getText().
   */
  async getTextOnce(url: string): Promise<EhTextResponse> {
    return await EhHttpClient.requestTextOnceWithAxios(
      url,
      'GET',
      '',
      '',
      '',
      false,
      '',
    )
  }

  async getTextWithReferer(url: string, referer: string): Promise<EhTextResponse> {
    return await EhHttpClient.requestTextWithAxios(
      url,
      'GET',
      '',
      referer,
      '',
      'http_get_referer_retry',
      true,
    )
  }

  /**
   * POST a JSON body exactly once. This is the safe default for EH /api.php because several methods
   * mutate remote state. Call postJsonReadOnly only after the endpoint has been classified as safe
   * to repeat.
   */
  async postJson(url: string, body: string): Promise<EhTextResponse> {
    return await EhHttpClient.requestTextOnceWithAxios(
      url,
      'POST',
      body,
      '',
      'application/json',
      false,
      '',
    )
  }

  /** POST an explicitly read-only EH JSON method with retry for transient transport/5xx failures. */
  async postJsonReadOnly(url: string, body: string): Promise<EhTextResponse> {
    return await EhHttpClient.requestTextWithAxios(
      url,
      'POST',
      body,
      '',
      'application/json',
      'http_json_read_retry',
      false,
    )
  }

  /**
   * POST a classic PHP form body exactly once; these are protected EH write endpoints. A caller may
   * provide a one-request Cookie header without mutating the shared jar before the server accepts it.
   */
  async postFormUrlEncoded(url: string, body: string, cookieHeader: string = ''): Promise<EhTextResponse> {
    return await EhHttpClient.requestTextOnceWithAxios(
      url,
      'POST',
      body,
      '',
      'application/x-www-form-urlencoded',
      false,
      cookieHeader,
    )
  }

  /**
   * POST the forums password-login form (single attempt). Sends a Referer + urlencoded body and returns
   * the FULL response header (rawHeader) so the caller can capture the Set-Cookie identity cookies — the
   * login succeeds iff that header carries ipb_member_id + ipb_pass_hash.
   */
  async postLogin(url: string, body: string, referer: string): Promise<EhTextResponse> {
    return await EhHttpClient.requestTextOnceWithAxios(
      url,
      'POST',
      body,
      referer,
      'application/x-www-form-urlencoded',
      true,
      '',
    )
  }

  private static async requestTextWithAxios(
    url: string,
    method: string,
    body: string,
    referer: string,
    contentType: string,
    retryEvent: string,
    captureResponseCookies: boolean,
  ): Promise<EhTextResponse> {
    if (TestLayoutIsolation.catalogEnabled()) throw new Error('catalog trial blocks EH transport')
    let attempt: number = 0
    let lastError: Error | null = null
    while (attempt < MAX_RETRIES) {
      try {
        const resp: EhTextResponse = await EhHttpClient.requestTextOnceWithAxios(
          url,
          method,
          body,
          referer,
          contentType,
          captureResponseCookies,
          '',
        )
        if (resp.statusCode >= 500 && attempt < MAX_RETRIES - 1) {
          lastError = new Error(`HTTP ${resp.statusCode}`)
        } else {
          return resp
        }
      } catch (error) {
        const e = error as Error
        lastError = e
        DiagnosticLogger.warn('network', retryEvent, `attempt ${attempt}: ${e.message}`)
      }
      attempt++
      await EhHttpClient.delay(BACKOFF_BASE_MS * attempt)
    }
    throw lastError !== null ? lastError : new Error('request failed')
  }

  private static async requestTextOnceWithAxios(
    url: string,
    method: string,
    body: string,
    referer: string,
    contentType: string,
    captureResponseCookies: boolean,
    cookieHeader: string,
  ): Promise<EhTextResponse> {
    if (TestLayoutIsolation.catalogEnabled()) throw new Error('catalog trial blocks EH transport')
    const header: Record<string, string> = EhHttpClient.textHeader(referer, contentType, cookieHeader)
    const config: AxiosRequestConfig<string> = {
      url: url,
      method: method,
      headers: header,
      responseType: 'string',
      connectTimeout: CONNECT_TIMEOUT_MS,
      readTimeout: READ_TIMEOUT_MS,
      timeout: READ_TIMEOUT_MS,
      validateStatus: EhHttpClient.acceptStatus,
    }
    if (method === 'POST') {
      config.data = body
    }
    const resp: AxiosResponse<string, string> =
      await axios.request<string, AxiosResponse<string, string>, string>(config)
    const rawHeader: string = JSON.stringify(resp.headers)
    const respBody: string = typeof resp.data === 'string' ? resp.data : ''
    if (captureResponseCookies) {
      return { statusCode: resp.status, body: respBody, cookies: rawHeader, rawHeader: rawHeader }
    }
    return { statusCode: resp.status, body: respBody, rawHeader: rawHeader }
  }

  private static textHeader(referer: string, contentType: string, cookieHeader: string): Record<string, string> {
    const header: Record<string, string> = {
      'User-Agent': EhConstants.USER_AGENT,
      'Accept': EhConstants.ACCEPT,
      'Accept-Language': EhConstants.ACCEPT_LANGUAGE,
      'Accept-Encoding': 'gzip',
      'Cookie': cookieHeader.length > 0 ? cookieHeader : EhCookieStore.getInstance().header(),
    }
    if (referer.length > 0) {
      header['Referer'] = referer
    }
    if (contentType.length > 0) {
      header['Content-Type'] = contentType
    }
    return header
  }

  private static acceptStatus(status: number): boolean {
    return status >= 100 && status <= 599
  }

  async downloadBinaryToFile(url: string, filePath: string): Promise<number> {
    let attempt: number = 0
    let lastError: Error | null = null
    while (attempt < MAX_RETRIES) {
      try {
        const config: AxiosRequestConfig<string> = {
          url: url,
          method: 'GET',
          headers: EhHttpClient.binaryHeader(IMAGE_ACCEPT),
          responseType: 'array_buffer',
          maxContentLength: MAX_BINARY_BYTES,
          connectTimeout: CONNECT_TIMEOUT_MS,
          readTimeout: READ_TIMEOUT_MS,
          timeout: READ_TIMEOUT_MS,
          validateStatus: EhHttpClient.acceptStatus,
        }
        const resp: AxiosResponse<ArrayBuffer, string> =
          await axios.request<ArrayBuffer, AxiosResponse<ArrayBuffer, string>, string>(config)
        const code: number = resp.status
        if (code >= 500 && attempt < MAX_RETRIES - 1) {
          lastError = new Error(`HTTP ${code}`)
        } else if (code !== 200) {
          throw new Error(`image HTTP ${code}`)
        } else if (!(resp.data instanceof ArrayBuffer)) {
          throw new Error('image response is not binary')
        } else {
          const written: number = await EhHttpClient.writeArrayBuffer(filePath, resp.data)
          if (written <= 0) {
            EhHttpClient.deleteFileQuietly(filePath)
            throw new Error('binary response is empty')
          }
          return written
        }
      } catch (error) {
        const e = error as Error
        lastError = e
        DiagnosticLogger.warn('network', 'http_binary_retry', `attempt ${attempt}: ${e.message}`)
      }
      attempt++
      await EhHttpClient.delay(BACKOFF_BASE_MS * attempt)
    }
    throw lastError !== null ? lastError : new Error('binary request failed')
  }

  /** Public release assets opt out of EH cookies for both the axios envelope and native retries. */
  async downloadBinaryToFileInStream(
    url: string,
    filePath: string,
    progress: (loaded: number, total: number) => void,
    connectTimeoutMs: number = CONNECT_TIMEOUT_MS,
    noProgressTimeoutMs: number = 0,
    accept: string = IMAGE_ACCEPT,
    maxAttempts: number = MAX_RETRIES,
    readTimeoutMs: number = BINARY_STREAM_READ_TIMEOUT_MS,
    includeEhCookies: boolean = true,
    cancellation: EhDownloadCancellation | null = null,
  ): Promise<number> {
    const config: AxiosRequestConfig<string> = {
      url: url,
      method: 'GET',
      headers: EhHttpClient.binaryHeader(accept, includeEhCookies),
      connectTimeout: connectTimeoutMs,
      readTimeout: readTimeoutMs,
      timeout: readTimeoutMs,
      maxContentLength: MAX_BINARY_BYTES,
      validateStatus: EhHttpClient.acceptStatus,
      adapter: EhHttpClient.createStreamDownloadAdapter(
        filePath,
        progress,
        noProgressTimeoutMs,
        accept,
        maxAttempts,
        includeEhCookies,
        cancellation,
      ),
    }
    const resp: AxiosResponse<number, string> =
      await axios.request<number, AxiosResponse<number, string>, string>(config)
    return resp.data
  }

  private static createStreamDownloadAdapter(
    filePath: string,
    progress: (loaded: number, total: number) => void,
    noProgressTimeoutMs: number,
    accept: string,
    maxAttempts: number,
    includeEhCookies: boolean,
    cancellation: EhDownloadCancellation | null,
  ): AxiosAdapter {
    const adapter: AxiosAdapter = async (
      config: InternalAxiosRequestConfig,
    ): AxiosPromise<number> => {
      const written: number = await EhHttpClient.downloadBinaryToFileInStreamWithConfig(
        config,
        filePath,
        progress,
        noProgressTimeoutMs,
        accept,
        maxAttempts,
        includeEhCookies,
        cancellation,
      )
      return {
        data: written,
        status: 200,
        statusText: 'OK',
        headers: {},
        config: config,
      }
    }
    return adapter
  }

  private static async downloadBinaryToFileInStreamWithConfig(
    config: InternalAxiosRequestConfig,
    filePath: string,
    progress: (loaded: number, total: number) => void,
    noProgressTimeoutMs: number,
    accept: string,
    maxAttempts: number,
    includeEhCookies: boolean,
    cancellation: EhDownloadCancellation | null,
  ): Promise<number> {
    const url: string = EhHttpClient.requiredUrl(config)
    const connectTimeoutMs: number = EhHttpClient.timeoutValue(config.connectTimeout, CONNECT_TIMEOUT_MS)
    const readTimeoutMs: number = EhHttpClient.timeoutValue(config.readTimeout, BINARY_STREAM_READ_TIMEOUT_MS)
    let attempt: number = 0
    let lastError: Error | null = null
    const attempts: number = Math.max(1, Math.round(maxAttempts))
    while (attempt < attempts) {
      cancellation?.check()
      const req: http.HttpRequest = http.createHttp()
      let noProgressTimer: number = -1
      let noProgressTimedOut: boolean = false
      let rejectInterrupted: (error: Error) => void = (_error: Error): void => {}
      const interrupted: Promise<number> = new Promise<number>((_resolve, reject) => {
        rejectInterrupted = (error: Error): void => { reject(error) }
      })
      const clearNoProgressTimer = (): void => {
        if (noProgressTimer >= 0) {
          clearTimeout(noProgressTimer)
          noProgressTimer = -1
        }
      }
      const armNoProgressTimer = (): void => {
        clearNoProgressTimer()
        if (noProgressTimeoutMs <= 0) {
          return
        }
        noProgressTimer = setTimeout((): void => {
          noProgressTimedOut = true
          // Native destroy() may defer settlement until the peer closes; end our wait immediately.
          rejectInterrupted(new Error('binary no progress timeout'))
          req.destroy()
        }, noProgressTimeoutMs)
      }
      const unsubscribe = cancellation?.subscribe((): void => {
        rejectInterrupted(new Error('binary download cancelled'))
        req.destroy()
      })
      let file: fs.File | null = null
      let openedTarget: boolean = false
      let shouldDeleteFile: boolean = false
      try {
        const header: Record<string, string> = EhHttpClient.binaryHeader(accept, includeEhCookies)
        file = fs.openSync(
          filePath,
          fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC,
        )
        openedTarget = true
        let written: number = 0
        let progressTotal: number = 0
        let progressLoaded: number = 0
        let lastProgressAt: number = 0
        let lastProgressLoaded: number = -1
        let lastProgressTotal: number = -1
        let lastReceivedBytes: number = 0
        const emitProgress = (loaded: number, total: number, force: boolean = false): void => {
          if (loaded <= 0) {
            return
          }
          // Only new bytes extend the stall deadline; repeated progress notifications do not.
          if (loaded > lastReceivedBytes) {
            lastReceivedBytes = loaded
            armNoProgressTimer()
          }
          const now: number = force ? 0 : Date.now()
          if (!force && now - lastProgressAt < STREAM_PROGRESS_INTERVAL_MS) {
            return
          }
          if (!force && loaded === lastProgressLoaded && total === lastProgressTotal) {
            return
          }
          lastProgressAt = force ? Date.now() : now
          lastProgressLoaded = loaded
          lastProgressTotal = total
          progress(loaded, total)
        }
        armNoProgressTimer()
        req.on('dataReceiveProgress', (info: http.DataReceiveProgressInfo) => {
          if (noProgressTimedOut || cancellation?.cancelled() === true || file === null) {
            return
          }
          if (info.totalSize > progressTotal) {
            progressTotal = info.totalSize
          }
          if (info.receiveSize > progressLoaded) {
            progressLoaded = info.receiveSize
          }
          emitProgress(progressLoaded, progressTotal)
        })
        req.on('dataReceive', (data: ArrayBuffer) => {
          if (noProgressTimedOut || cancellation?.cancelled() === true || file === null) {
            return
          }
          const offset: number = written
          const len: number = fs.writeSync((file as fs.File).fd, data, { offset: offset })
          written += len
          if (written > progressLoaded) {
            progressLoaded = written
          }
          emitProgress(progressLoaded, progressTotal)
        })
        const request: Promise<number> = req.requestInStream(url, {
          method: http.RequestMethod.GET,
          header: header,
          connectTimeout: connectTimeoutMs,
          readTimeout: readTimeoutMs,
          usingCache: false,
        })
        const code: number = noProgressTimeoutMs > 0 || cancellation !== null
          ? await Promise.race([request, interrupted])
          : await request
        cancellation?.check()
        if (noProgressTimedOut) {
          throw new Error('binary no progress timeout')
        }
        fs.closeSync(file)
        file = null
        clearNoProgressTimer()
        if (code >= 500 && attempt < attempts - 1) {
          shouldDeleteFile = true
          lastError = new Error(`HTTP ${code}`)
        } else if (code !== 200) {
          throw new Error(`binary HTTP ${code}`)
        } else if (written <= 0) {
          shouldDeleteFile = true
          throw new Error('binary response is empty')
        } else {
          emitProgress(written, progressTotal > 0 ? progressTotal : written, true)
          return written
        }
      } catch (error) {
        const e = error as Error
        shouldDeleteFile = openedTarget
        cancellation?.check()
        lastError = noProgressTimedOut ? new Error('binary no progress timeout') : e
        DiagnosticLogger.warn(
          'network',
          'http_binary_stream_retry',
          `attempt ${attempt}: ${lastError.message}`,
        )
      } finally {
        unsubscribe?.()
        if (!noProgressTimedOut && cancellation?.cancelled() !== true) req.destroy()
        clearNoProgressTimer()
        if (file !== null) {
          fs.closeSync(file)
        }
        if (shouldDeleteFile) {
          EhHttpClient.deleteFileQuietly(filePath)
        }
      }
      attempt++
      await EhHttpClient.delay(BACKOFF_BASE_MS * attempt)
    }
    throw lastError !== null ? lastError : new Error('binary stream request failed')
  }

  async downloadBinaryToFileInStreamResumable(
    url: string,
    partialPath: string,
    progress: (loaded: number, total: number) => void,
    shouldCancel: () => boolean,
    knownTotal: number = 0,
    accept: string = IMAGE_ACCEPT,
    maxAttempts: number = MAX_RETRIES,
    readTimeoutMs: number = READ_TIMEOUT_MS,
  ): Promise<number> {
    const config: AxiosRequestConfig<string> = {
      url: url,
      method: 'GET',
      headers: EhHttpClient.binaryHeader(accept),
      connectTimeout: CONNECT_TIMEOUT_MS,
      readTimeout: readTimeoutMs,
      timeout: readTimeoutMs,
      maxContentLength: MAX_BINARY_BYTES,
      validateStatus: EhHttpClient.acceptStatus,
      adapter: EhHttpClient.createResumableDownloadAdapter(
        partialPath,
        progress,
        shouldCancel,
        knownTotal,
        accept,
        maxAttempts,
      ),
    }
    const resp: AxiosResponse<number, string> =
      await axios.request<number, AxiosResponse<number, string>, string>(config)
    return resp.data
  }

  private static createResumableDownloadAdapter(
    partialPath: string,
    progress: (loaded: number, total: number) => void,
    shouldCancel: () => boolean,
    knownTotal: number,
    accept: string,
    maxAttempts: number,
  ): AxiosAdapter {
    const adapter: AxiosAdapter = async (
      config: InternalAxiosRequestConfig,
    ): AxiosPromise<number> => {
      const written: number = await EhHttpClient.downloadBinaryToFileInStreamResumableWithConfig(
        config,
        partialPath,
        progress,
        shouldCancel,
        knownTotal,
        accept,
        maxAttempts,
      )
      return {
        data: written,
        status: 200,
        statusText: 'OK',
        headers: {},
        config: config,
      }
    }
    return adapter
  }

  private static async downloadBinaryToFileInStreamResumableWithConfig(
    config: InternalAxiosRequestConfig,
    partialPath: string,
    progress: (loaded: number, total: number) => void,
    shouldCancel: () => boolean,
    knownTotal: number,
    accept: string,
    maxAttempts: number,
  ): Promise<number> {
    const url: string = EhHttpClient.requiredUrl(config)
    const connectTimeoutMs: number = EhHttpClient.timeoutValue(config.connectTimeout, CONNECT_TIMEOUT_MS)
    const readTimeoutMs: number = EhHttpClient.timeoutValue(config.readTimeout, READ_TIMEOUT_MS)
    let attempt: number = 0
    let lastError: Error | null = null
    const attempts: number = Math.max(1, Math.round(maxAttempts))
    while (attempt < attempts) {
      const req: http.HttpRequest = http.createHttp()
      let file: fs.File | null = null
      let openedTarget: boolean = false
      let attemptStart: number = EhHttpClient.fileSizeQuietly(partialPath)
      let written: number = attemptStart
      let responseTotal: number = knownTotal
      let lastProgressAt: number = 0
      let lastProgressLoaded: number = -1
      let lastProgressTotal: number = -1
      let headersSeen: boolean = attemptStart <= 0
      let resumeAccepted: boolean = attemptStart <= 0
      let resumeDecisionLogged: boolean = attemptStart <= 0
      let prepared: boolean = false
      let cancelled: boolean = false
      let streamError: string = ''
      const emitProgress = (loaded: number, total: number, force: boolean = false): void => {
        if (loaded <= 0) {
          return
        }
        const now: number = force ? 0 : Date.now()
        if (!force && now - lastProgressAt < STREAM_PROGRESS_INTERVAL_MS) {
          return
        }
        if (!force && loaded === lastProgressLoaded && total === lastProgressTotal) {
          return
        }
        lastProgressAt = force ? Date.now() : now
        lastProgressLoaded = loaded
        lastProgressTotal = total
        progress(loaded, total)
      }
      try {
        if (attemptStart > 0) {
          emitProgress(attemptStart, knownTotal, true)
        }
        const header: Record<string, string> = EhHttpClient.binaryHeader(accept)
        if (attemptStart > 0) {
          header['Range'] = `bytes=${attemptStart}-`
        }
        req.on('headersReceive', (respHeader: Object) => {
          headersSeen = true
          const contentRange: string = EhHttpClient.headerValue(respHeader, 'content-range')
          const rangeStart: number = EhHttpClient.contentRangeStart(contentRange)
          const rangeTotal: number = EhHttpClient.contentRangeTotal(contentRange)
          resumeAccepted = attemptStart <= 0 || rangeStart === attemptStart
          if (attemptStart > 0 && !resumeDecisionLogged) {
            DiagnosticLogger.info(
              'network',
              resumeAccepted ? 'http_binary_resume_accepted' : 'http_binary_resume_ignored',
              `start=${attemptStart}`,
            )
            resumeDecisionLogged = true
          }
          if (rangeTotal > 0) {
            responseTotal = rangeTotal
            return
          }
          const contentLength: number = EhHttpClient.positiveIntHeader(respHeader, 'content-length')
          if (contentLength > 0) {
            responseTotal = resumeAccepted ? attemptStart + contentLength : contentLength
          }
        })
        req.on('dataReceive', (data: ArrayBuffer) => {
          if (cancelled || streamError.length > 0) {
            return
          }
          if (shouldCancel()) {
            cancelled = true
            req.destroy()
            return
          }
          if (!headersSeen && attemptStart > 0) {
            streamError = 'resume response headers missing'
            req.destroy()
            return
          }
          if (attemptStart > 0 && !resumeAccepted) {
            if (responseTotal > 0 && attemptStart >= responseTotal) {
              return
            }
            streamError = 'binary resume unsupported'
            req.destroy()
            return
          }
          try {
            if (!prepared) {
              const mode: number = fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE
              file = fs.openSync(partialPath, mode)
              openedTarget = true
              prepared = true
            }
            const len: number = fs.writeSync((file as fs.File).fd, data, { offset: written })
            written += len
            emitProgress(written, responseTotal)
          } catch (error) {
            const message: string = (error as Error).message
            streamError = message.length > 0 ? message : 'binary file write failed'
            req.destroy()
          }
        })
        const code: number = await req.requestInStream(url, {
          method: http.RequestMethod.GET,
          header: header,
          connectTimeout: CONNECT_TIMEOUT_MS,
          readTimeout: readTimeoutMs,
          usingCache: false,
        })
        req.destroy()
        if (file !== null) {
          fs.closeSync(file)
          file = null
        }
        if (cancelled || shouldCancel()) {
          throw new Error('binary download cancelled')
        }
        if (streamError.length > 0) {
          throw new Error(streamError)
        }
        if (code === 416 && knownTotal > 0 && attemptStart >= knownTotal) {
          emitProgress(attemptStart, knownTotal, true)
          return attemptStart
        }
        if (code !== 200 && code !== 206) {
          EhHttpClient.truncateQuietly(partialPath, attemptStart)
          throw new Error(`binary HTTP ${code}`)
        }
        if (attemptStart > 0 && !resumeAccepted && responseTotal > 0 && attemptStart >= responseTotal) {
          emitProgress(attemptStart, responseTotal, true)
          return attemptStart
        }
        if (attemptStart > 0 && !resumeAccepted) {
          throw new Error(code === 206 ? 'invalid content range' : 'binary resume unsupported')
        }
        if (written <= 0) {
          throw new Error('binary response is empty')
        }
        emitProgress(written, responseTotal > 0 ? responseTotal : written, true)
        return written
      } catch (error) {
        const e = error as Error
        lastError = streamError.length > 0 ? new Error(streamError) : e
        if (!cancelled && streamError.length === 0 && e.message !== 'binary download cancelled') {
          DiagnosticLogger.warn(
            'network',
            'http_binary_resumable_retry',
            `attempt ${attempt}: start=${attemptStart} written=${written} error=${e.message}`,
          )
        }
        req.destroy()
      } finally {
        if (file !== null) {
          fs.closeSync(file)
        }
        if (openedTarget && !cancelled && lastError !== null && written < attemptStart) {
          EhHttpClient.truncateQuietly(partialPath, attemptStart)
        }
      }
      if (streamError.length > 0) {
        throw lastError !== null ? lastError : new Error(streamError)
      }
      if (cancelled || lastError?.message === 'binary download cancelled') {
        throw lastError !== null ? lastError : new Error('binary download cancelled')
      }
      attempt++
      await EhHttpClient.delay(BACKOFF_BASE_MS * attempt)
    }
    throw lastError !== null ? lastError : new Error('binary stream request failed')
  }

  private static requiredUrl(config: InternalAxiosRequestConfig): string {
    if (config.url === undefined || config.url.length === 0) {
      throw new Error('resumable download url missing')
    }
    return config.url
  }

  private static timeoutValue(value: number | undefined, fallback: number): number {
    return value !== undefined && Number.isFinite(value) && value > 0 ? value : fallback
  }

  private static async writeArrayBuffer(filePath: string, bytes: ArrayBuffer): Promise<number> {
    let file: fs.File | null = null
    try {
      file = fs.openSync(filePath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
      const written: number = await fs.write(file.fd, bytes)
      return written
    } finally {
      if (file !== null) {
        fs.closeSync(file)
      }
    }
  }

  private static deleteFileQuietly(filePath: string): void {
    try {
      if (filePath.length > 0 && fs.accessSync(filePath)) {
        fs.unlinkSync(filePath)
      }
    } catch (error) {
      DiagnosticLogger.warn('network', 'http_empty_file_delete_failed', (error as Error).message)
    }
  }

  private static fileSizeQuietly(filePath: string): number {
    try {
      if (!fs.accessSync(filePath)) {
        return 0
      }
      const stat: fs.Stat = fs.statSync(filePath)
      return stat.isFile() && stat.size > 0 ? stat.size : 0
    } catch (_error) {
      return 0
    }
  }

  private static binaryHeader(accept: string, includeEhCookies: boolean = true): Record<string, string> {
    const header: Record<string, string> = {
      'User-Agent': EhConstants.USER_AGENT,
      'Accept': accept,
      'Accept-Language': EhConstants.ACCEPT_LANGUAGE,
    }
    if (includeEhCookies) {
      header['Cookie'] = EhCookieStore.getInstance().header()
    }
    return header
  }

  private static truncateQuietly(filePath: string, len: number): void {
    try {
      if (fs.accessSync(filePath)) {
        fs.truncateSync(filePath, Math.max(0, len))
      }
    } catch (error) {
      DiagnosticLogger.warn('network', 'http_partial_truncate_failed', (error as Error).message)
    }
  }

  private static headerValue(header: Object, name: string): string {
    const record: Record<string, Object> = header as Record<string, Object>
    const keys: string[] = Object.keys(record)
    const expected: string = name.toLowerCase()
    for (let i: number = 0; i < keys.length; i++) {
      if (keys[i].toLowerCase() === expected) {
        const value: Object = record[keys[i]]
        return typeof value === 'string' ? value as string : JSON.stringify(value)
      }
    }
    return ''
  }

  private static positiveIntHeader(header: Object, name: string): number {
    const value: string = EhHttpClient.headerValue(header, name)
    if (value.length === 0) {
      return 0
    }
    const n: number = Number.parseInt(value, 10)
    return Number.isFinite(n) && n > 0 ? n : 0
  }

  private static contentRangeStart(value: string): number {
    const match: RegExpMatchArray | null = value.match(/^bytes\s+(\d+)-\d+\/(\d+|\*)$/i)
    return match === null ? -1 : Number.parseInt(match[1], 10)
  }

  private static contentRangeTotal(value: string): number {
    const match: RegExpMatchArray | null = value.match(/^bytes\s+\d+-\d+\/(\d+)$/i)
    return match === null ? 0 : Number.parseInt(match[1], 10)
  }

  private static delay(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve()
      }, ms)
    })
  }
}
