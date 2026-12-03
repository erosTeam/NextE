import { AbilityConstant, common, Want, wantConstant } from '@kit.AbilityKit'
import { AppStorageV2 } from '@kit.ArkUI'
import {
  DiagnosticLogger, EhApiService, EhConstants, EhCookieStore, ReaderLocalSourceService, ReaderParams, SiteModeSettings,
  connectReaderContinuationSettings, connectReaderOverlayNavigation, connectSafeMode, connectSecuritySettings,
} from 'shared'

const READER_CONTINUATION_KEY: string = 'nexte.reader.continuation.v1'
const MAX_CONTINUATION_LENGTH: number = 512

export class ReaderContinuationPayload {
  readonly gid: string
  readonly token: string
  readonly site: string
  readonly index: number

  constructor(gid: string, token: string, site: string, index: number) {
    this.gid = gid
    this.token = token
    this.site = site
    this.index = index
  }
}

@ObservedV2
export class ReaderContinuationRuntime {
  @Trace pending: ReaderContinuationPayload | null = null
  @Trace revision: number = 0
  @Trace ready: boolean = false
}

export function connectReaderContinuationRuntime(): ReaderContinuationRuntime {
  return AppStorageV2.connect(ReaderContinuationRuntime, 'v2_readerContinuationRuntime',
    () => new ReaderContinuationRuntime())!
}

/** Only the gallery locator and current page travel in the system continuation Want. */
export class ReaderContinuation {
  private static missionEnabled: boolean | null = null
  private static missionRequest: number = 0

  static syncMission(context: common.UIAbilityContext, foreground: boolean): void {
    const active = foreground && ReaderContinuation.source() !== null
    if (active === ReaderContinuation.missionEnabled) return
    ReaderContinuation.missionEnabled = active
    const request = ++ReaderContinuation.missionRequest
    const state = active ? AbilityConstant.ContinueState.ACTIVE : AbilityConstant.ContinueState.INACTIVE
    void context.setMissionContinueState(state).catch((error: Error): void => {
      if (request === ReaderContinuation.missionRequest) ReaderContinuation.missionEnabled = null
      DiagnosticLogger.warn('continuation', 'mission_state_failed', error.message)
    })
  }

  static onContinue(wantParam: Record<string, Object>): AbilityConstant.OnContinueResult {
    const payload = ReaderContinuation.source()
    if (payload === null) return AbilityConstant.OnContinueResult.REJECT
    wantParam[READER_CONTINUATION_KEY] = JSON.stringify(payload)
    wantParam[wantConstant.Params.SUPPORT_CONTINUE_PAGE_STACK_KEY] = false
    wantParam[wantConstant.Params.SUPPORT_CONTINUE_SOURCE_EXIT_KEY] = false
    DiagnosticLogger.info('continuation', 'source_agreed', `site=${payload.site} page=${payload.index + 1}`)
    return AbilityConstant.OnContinueResult.AGREE
  }

  static receive(want: Want): void {
    const runtime = connectReaderContinuationRuntime()
    runtime.ready = false
    runtime.pending = ReaderContinuation.decode(want.parameters?.[READER_CONTINUATION_KEY])
    runtime.revision++
    DiagnosticLogger.info('continuation', 'target_received', `valid=${runtime.pending !== null}`)
  }

  static async prepare(context: common.UIAbilityContext, payload: ReaderContinuationPayload): Promise<ReaderParams> {
    const requested = new ReaderParams(payload.gid, payload.token, payload.index)
    requested.continuationSite = payload.site
    const local = await ReaderLocalSourceService.preferLocal(context, requested)
    if (local.source.isLocal()) return local
    const isEx = payload.site === 'ex'
    const jar = EhCookieStore.getInstance()
    if (isEx && !SiteModeSettings.shouldUseEx(true, jar.isLogin(), jar.get(EhConstants.COOKIE_IGNEOUS))) {
      throw new Error('continuation_requires_ex_account')
    }
    const detail = await EhApiService.getInstance().getGalleryDetail(payload.gid, payload.token, isEx)
    const pages = detail.gallery.fileCountNumber()
    if (pages <= 0) throw new Error('continuation_gallery_unavailable')
    requested.title = detail.gallery.title()
    requested.fileCount = pages
    requested.index = Math.min(payload.index, pages - 1)
    requested.seedImages = detail.images
    return requested
  }

  static dispose(): void {
    ReaderContinuation.missionRequest++
    ReaderContinuation.missionEnabled = null
    const runtime = connectReaderContinuationRuntime()
    runtime.pending = null
    runtime.ready = false
  }

  private static source(): ReaderContinuationPayload | null {
    const overlay = connectReaderOverlayNavigation()
    const position = overlay.activeReading
    if (!connectReaderContinuationSettings().enabled || connectSecuritySettings().locked ||
      connectSafeMode().restricted() || !overlay.visible || overlay.closing || position === null) return null
    return ReaderContinuation.valid(position.gid, position.token, position.site, position.index) ?
      new ReaderContinuationPayload(position.gid, position.token, position.site, position.index) : null
  }

  private static decode(raw: Object | undefined): ReaderContinuationPayload | null {
    if (typeof raw !== 'string' || raw.length === 0 || raw.length > MAX_CONTINUATION_LENGTH) return null
    try {
      const data = JSON.parse(raw) as ReaderContinuationPayload
      if (data !== null && ReaderContinuation.valid(data.gid, data.token, data.site, data.index)) {
        return new ReaderContinuationPayload(data.gid, data.token, data.site, data.index)
      }
    } catch (_) {}
    return null
  }

  private static valid(gid: string, token: string, site: string, index: number): boolean {
    return typeof gid === 'string' && /^\d{1,16}$/.test(gid) &&
      typeof token === 'string' && /^[a-f\d]{10}$/i.test(token) &&
      (site === 'ex' || site === 'eh') && Number.isInteger(index) && index >= 0 && index < 100000
  }
}
