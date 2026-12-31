import { fileIo } from '@kit.CoreFileKit'
import { connectSecuritySettings, SecuritySettingsState, connectSafeMode, SafeModeState } from 'shared'
import { image } from '@kit.ImageKit'
import { applyReaderMaterial, applyReaderInformationMaterial, readerMenuOptions } from '../components/ReaderMenuOptions'
import { ReaderSmartKeyNavigation } from 'shared'
import { ReaderPreloadNetworkMonitor, readerRemotePreloadAllowed } from '../model/ReaderPreloadNetwork'
import { ReaderTurnAssist, ReaderTurnAssistControl } from '../components/ReaderTurnAssistControl'
import { GazePageTurnController, GazeTurnUiState } from '../readerGaze/GazePageTurnController'
import { GazePageTurnIndicator } from '../readerGaze/GazePageTurnIndicator'
import { GazePhase } from '../readerGaze/GazePageTurnEngine'
import { ReaderAutoReadControlParams } from '@reader-kit/ui'
import { ReaderImageSaveTarget, ReaderImageSaveChoice } from '@reader-kit/core'
import { BusinessError, pasteboard } from '@kit.BasicServicesKit'
import { PageBookmark, PageBookmarkChanges, pageBookmarkChanges, PageBookmarkRepository, PageBookmarkThumbnail,
  PageBookmarkGallery } from 'shared'
import { ReaderChromeAppearance, DEFAULT_READER_CHROME_APPEARANCE } from '@reader-kit/ui'
import { ReaderImageMenuTarget, ReaderPagedSnapshot } from '@reader-kit/core'
import { NextEReaderStatusBarContrast, sampleReaderStatusBarLightIcons } from './NextEReaderStatusBarContrast'
import { NextEReaderStatusFontSize, NextEReaderStatusHeightVp, ReaderCornerIndicators } from './ReaderCornerIndicators'
import { NextEReaderSuperResolutionViewport } from './NextEReaderSuperResolutionViewport'
import { ReadModeSettings, ReaderSuperResolutionModelRegistry, ReaderSuperResolutionModelService } from 'shared'
import { connectReaderDisplay, ReaderDisplayState, readerImageEffects, ReaderBrightnessController } from 'shared'
import { ReaderModeControl } from '../components/ReaderModeControl'
import { readerSourceStatusBarVisible, ReaderTrialLayoutCommit, ReaderSystemImageSaveHost, ReaderKeepScreenOn, ReaderTapAction, ReaderTapPolicy, ReaderTapZonePreviewRegion,
  ReaderRuntimePolicyIntent, ReaderHostAction, ReaderCloseContext, ReaderMediaActions, ReaderHostStatus,
  ReaderObservationSink, ReaderPreferenceSink, ReaderActivitySink, ReaderHostSettings,
  ReaderHostActions, ReaderVariantPolicy, ReaderCropPolicy, ReaderAutoReadPolicy,
  ReaderTemporaryVariantControl, ReaderModeControlParams } from '@reader-kit/ui'
import { common } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { HdsNavDestination } from '@kit.UIDesignKit'
import { connectSiteMode, connectReadMode, ReadModeState, connectLayoutSafeArea, LayoutSafeAreaState,
  connectThemeDisplay, connectReaderOverlayNavigation, ReaderBackgroundMode, ThemeDisplayState, ThemeConstants, immersiveTitleBar,
  ReadMode, isHorizontalContinuousReadMode, continuousPageGapVp, pagedPageGapVp,
  GalleryReadProgressSettings, isContinuousReadMode, ReadSpreadLayout, readerSuperResolutionSetInteractionPaused, AppStrings,
  CommentTranslationService, ComicVisualProviderSettings, ImageBlockSettingsState,
  ReaderThumbnailTransitionCoordinator, connectReaderThumbnailTransition, ReaderThumbnailTransitionState,
  connectImageBlockSettings, DiagnosticLogger, EhGalleryImage, ReaderParams, ReaderSuperResolutionModel } from 'shared'
import { appSheetOptions, showReaderEntryDirection } from 'shared'
import { NextEReaderCropEditor } from './NextEReaderCropEditor'
import { NextEReaderCropPolicy } from './NextEReaderCropSource'
import { NextEReaderCropEdits, NextEReaderCropPreview, NextEReaderManualCrop } from '../model/ReaderManualCrop'
import { ReaderProcessingCancellation, ReaderUnit, readerPolicyRotatesPage, ReaderPagedSession, ReaderUnitKey, ReaderInputPort,
  ReaderMoveIntent, ReaderLayout, ReaderObservedPosition, ReaderDisplayPolicy, ReaderVariantPreference, ReaderPagedFrame,
  ReaderAssetProvider, ReaderImageInformation,
  ReaderPage, ReaderAsset, ReaderCancellation } from '@reader-kit/core'
import { ReaderEntryTransition, ReaderEntryTarget, ReaderEntryPhase, ReaderEntryRect, ReaderOpeningPreview,
  ReaderRootEntryHandoff, ReaderRootEntryHandoffHost } from '@reader-kit/ui'
import { ReaderLabSurface, ReaderSurface, ReaderTrialWindow, ReaderSystemBarController, readerEntryWindowReady, ReaderLabVisibilityState, connectReaderLabVisibility,
  ReaderLabAssetProbe, ReaderLabRequest, ReaderVolumeKeys } from '@reader-kit/ui'
import { NextEReaderLabAdapter } from './NextEReaderLabAdapter'
import { ReaderLabShareProbe } from '@reader-kit/ui'
import { NextEReaderAutoReadSourceProbe } from './NextEReaderAutoReadSourceProbe'
import { connectGalleryReadProgress, ReaderTapZoneResolver } from 'shared'
import { NextEReaderInitialPolicy } from './NextEReaderInitialPolicy'
import { connectNextEReaderLabContextProbe } from './NextEReaderLabContextProbe'
import { connectNextEReaderTranslationProbe } from './NextEReaderTranslationProbe'
import { NextEReaderRuntimePreferences } from './NextEReaderRuntimePreferences'
import {
  NextEReaderSuperResolutionConfiguration,
  NextEReaderSuperResolutionInformation,
  NextEReaderSuperResolutionProvider,
} from './NextEReaderSuperResolutionProvider'
import {
  NextEReaderTranslationConfiguration,
  NextEReaderTranslationProvider,
} from './NextEReaderTranslationProvider'
import {
  NextEReaderImageBlockMarkResult,
  NextEReaderImageBlockProvider,
} from './NextEReaderImageBlockProvider'
import { NextEReaderHostRequest } from './NextEReaderHostRequest'
import { NextEReaderSourcePreloadHost } from './NextEReaderSourcePreloadHost'

// Match NextN's source-window protection for a system entry.
// A custom thumbnail entry still uses its root proxy's actual handoff.
const READER_ENTRY_STATUS_BAR_HIDE_DELAY_MS: number = 500
const READER_FILTER_PREVIEW_MAX_HEIGHT_RATIO: number = 0.55

class CropTarget {
  readonly page: ReaderPage
  readonly unit: ReaderUnit
  readonly session: ReaderPagedSession
  constructor(page: ReaderPage, unit: ReaderUnit, session: ReaderPagedSession) {
    this.page = page
    this.unit = unit
    this.session = session
  }
}

// A continuous long press can address a visible neighbour without moving the reading anchor.
// Keep validation side-effect free for ArkUI. Only menu opening publishes its label target.
class NextEBookmarkSession extends ReaderPagedSession {
  pressedPage: number = -1
  private openOptions: MenuOptions | ContextMenuOptions | null = null
  private menuLabel: string = ''
  private menuItem: ReaderHostAction | undefined = undefined

  // ReaderChrome opens the native menu synchronously. A parent @Local update reaches
  // it too late. Bind both the current action copy and any refresh while it is open.
  bindItem(item: ReaderHostAction | undefined): void {
    this.menuItem = item
    if (item && this.openOptions) item.label = this.menuLabel
  }

  bindMenu(options: MenuOptions | ContextMenuOptions, label: string): void {
    this.openOptions = options
    this.menuLabel = label
    if (this.menuItem) this.menuItem.label = label
    const dismiss = options.onDisappear
    options.onDisappear = (): void => {
      // A previous menu may finish dismissing after another press on the same page.
      if (this.openOptions === options) {
        this.openOptions = null
        this.pressedPage = -1
      }
      dismiss?.()
    }
  }

  imageMenuSnapshot(target: ReaderImageMenuTarget): ReaderPagedSnapshot | null {
    const state = super.imageMenuSnapshot(target)
    this.pressedPage = state?.anchor?.sourceIndexHint ?? -1
    return state
  }
}

// ReaderHostActions.items() returns copies. Only the bookmark label in NextE's
// own menu needs the pressed target, which can differ from the progress anchor.
class NextEHostActions extends ReaderHostActions {
  private readonly session: ReaderPagedSession | null

  constructor(session: ReaderPagedSession | null, actions: ReaderHostAction[],
    request: (id: string, source: ReaderUnitKey, navigation: number, sourceIndex: number,
      target?: ReaderImageMenuTarget) => void) {
    super(actions, request)
    this.session = session
  }

  items(): ReaderHostAction[] {
    const items = super.items()
    if (this.session instanceof NextEBookmarkSession) {
      this.session.bindItem(items.find((item: ReaderHostAction): boolean => item.id === 'bookmark-page'))
    }
    return items
  }
}

class NextERootEntryHandoffHost implements ReaderRootEntryHandoffHost {
  private authorize: (entry: ReaderEntryTransition) => boolean
  private setTarget: (target: ReaderEntryTarget) => boolean
  private start: (arrived: (() => void) | null) => void
  private reveal: (commitReveal: () => void, finished: () => void) => void
  private notify: (page: number) => void

  constructor(authorize: (entry: ReaderEntryTransition) => boolean,
    setTarget: (target: ReaderEntryTarget) => boolean,
    start: (arrived: (() => void) | null) => void,
    reveal: (commitReveal: () => void, finished: () => void) => void,
    notify: (page: number) => void) {
    this.authorize = authorize
    this.setTarget = setTarget
    this.start = start
    this.reveal = reveal
    this.notify = notify
  }

  authorizeDeparture(entry: ReaderEntryTransition): boolean { return this.authorize(entry) }
  setOpeningTarget(target: ReaderEntryTarget): boolean { return this.setTarget(target) }
  startOpening(arrived: (() => void) | null): void { this.start(arrived) }
  revealOriginal(commitReveal: () => void, finished: () => void): void { this.reveal(commitReveal, finished) }
  notifyReaderImageReady(page: number): void { this.notify(page) }
}

@ComponentV2
export struct NextEReaderLabPage {
  @Local private readerDisplay: ReaderDisplayState = connectReaderDisplay()
  private readerBrightness: ReaderBrightnessController = new ReaderBrightnessController()
  @Require @Param request: NextEReaderHostRequest
  /** Present only for an explicit Debug Lab route; production requests never carry probe fields. */
  @Param labRequest: ReaderLabRequest | null = null
  @BuilderParam settingsSheetContent: (openCrop: () => void) => void
  @Param entryTransition: ReaderEntryTransition | null = null
  @Param entryPhase: string = 'finished'
  /** The root proxy re-checks the exact live source before departure. */
  @Param entryDepartureGuard: ((entryId: number) => boolean) | null = null
  /** Root forward flight lands on reader-kit's selected image part. */
  @Param rootOwnedEntryTarget: boolean = false
  @Param entrySite: string = ''
  @Param entryParams: ReaderParams | null = null
  @Param managesTrialWindow: boolean = true
  /** A delegated destination consumes its sole Window owner's style. */
  @Param delegatedSystemBarStyle: window.SystemBarStyle | undefined = undefined
  @Param hostClosing: boolean = false
  @Param windowPresentation: ReaderSystemBarController | null = null
  /** A production Back can synchronously return the opening proxy to its source. */
  @Event onTryReverseOpening: (context: ReaderCloseContext | null, image: EhGalleryImage | null) => boolean =
    (): boolean => false
  @Event onClose: (context: ReaderCloseContext | null, image: EhGalleryImage | null) => void = () => {}
  @Event onShown: () => void = () => {}
  @Event onDisappeared: () => void = () => {}
  @Event onEntrySettled: () => void = () => {}
  @Local private session: ReaderPagedSession | null = null
  private adapter: NextEReaderLabAdapter | null = null
  private translationProviderRef: NextEReaderTranslationProvider | null = null
  private superResolutionProvider: NextEReaderSuperResolutionProvider | null = null
  private imageBlockProvider: NextEReaderImageBlockProvider | null = null
  private mediaActions: ReaderMediaActions = new ReaderMediaActions()
  @Local private labVisibility: ReaderLabVisibilityState = connectReaderLabVisibility()
  @Local private securitySettings: SecuritySettingsState = connectSecuritySettings()
  @Local private safeMode: SafeModeState = connectSafeMode()
  @Local private readerThumbnailTransition: ReaderThumbnailTransitionState = connectReaderThumbnailTransition()
  @Local private chromeRepublishToken: number = 0
  @Local private tapZonePreviewRevision: number = 0
  @Local private readMode: ReadModeState = connectReadMode()
  @Local private themeDisplay: ThemeDisplayState = connectThemeDisplay()
  @Local private sessionSuperResolution: boolean | null = null
  @Local private installedSessionModel: string = ''
  private sessionModelCheck: number = 0
  private statusBarContrast: NextEReaderStatusBarContrast = new NextEReaderStatusBarContrast()
  @Local private statusBarLightIcons: boolean | null = null
  private statusBarChromeVisible: boolean = false
  private statusBarInteractionBusy: boolean = false
  private sampleStatusBar = async (current: () => boolean): Promise<void> => {
    if (!current() || !this.canSampleStatusBar()) return
    const light = await sampleReaderStatusBarLightIcons(this.getUIContext(), 'rkit-reading-surface',
      this.safeArea.topAvoidHeight, this.statusBarLightIcons ?? this.readerCanvasDark())
    if (current() && this.canSampleStatusBar() && this.statusBarLightIcons !== light) {
      this.statusBarLightIcons = light
    }
  }
  @Local private routeActive: boolean = false
  @Local private systemEntryWindowReady: boolean = false
  private systemEntryWindowTimer: number = -1
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  private unitKey: ReaderUnitKey = new ReaderUnitKey('', '', '')
  private trialWindow: ReaderTrialWindow = new ReaderTrialWindow(null, (): boolean => this.labRequest !== null || readerSourceStatusBarVisible(),
    (): ReaderEntryTransition | null => this.entryTransition,
    (): boolean => this.rootWindowPresentationSettled())
  private keepScreenOn: ReaderKeepScreenOn | null = null
  @Local private closeRequested: boolean = false
  @Local private bookmarkSheetShown: boolean = false
  @Local private bookmarkChanges: PageBookmarkChanges = pageBookmarkChanges
  @Local private pageBookmarks: PageBookmark[] = []
  @Local private bookmarkBusy: boolean = false
  @Local private bookmarksLoaded: boolean = false
  @Local private readerSettingsSheetShown: boolean = false
  private volumeDisposed: boolean = false
  private entrySettledNotified: boolean = false
  private entryDirectionShown: boolean = false
  private rootEntryHandoff: ReaderRootEntryHandoff = new ReaderRootEntryHandoff()
  private rootEntryGateLoggedKey: string = ''
  private rootEntryPartLoggedKey: string = ''
  @Local private manualCropTarget: CropTarget | null = null
  @Local private manualCropSaving: boolean = false
  @Local private manualCropRevision: number = 0
  private manualCropDirty: boolean = false
  private manualCropPaused: boolean = false
  private manualCrop: NextEReaderManualCrop = new NextEReaderManualCrop()
  private manualCropData: string = ''
  @Local private localSource: boolean = false
  @Local private preloadWifi: boolean = false
  private networkMonitor: ReaderPreloadNetworkMonitor | null = null
  private smartKey: ReaderSmartKeyNavigation = new ReaderSmartKeyNavigation((next: boolean): void => {
    if (this.smartKeyAdmitted()) this.input.move(next ? 'next' : 'previous')
  })
  private gazePageTurn: GazePageTurnController = new GazePageTurnController(
    (): boolean => this.turnInputActive() && this.input.move('next'), (): boolean => this.gazeAdmitted())
  // Toolbar choices are for this reading session; the stored gaze setting
  // remains the default. The Kit owns the actual auto-read timer.
  @Local private gazeTurnOverride: boolean | null = null
  @Local private autoReadStopRevision: number = 0
  @Local private autoScrollEnabled: boolean = false
  @Local private autoScrollSpeed: number = 66
  @Local private pageImageActionBusy: boolean = false
  @Local private turnAssistMenuShown: boolean = false
  @Local private confirmationShown: boolean = false
  @Local private gazeUiState: GazeTurnUiState = {
    tracking: false, phase: GazePhase.CALIBRATING, errorMessage: null
  }

  private input: ReaderInputPort = new ReaderInputPort()
  private volumeInput: ReaderInputPort = new ReaderInputPort()
  private volumeKeys: ReaderVolumeKeys = new ReaderVolumeKeys(this.volumeInput)
  private enhancementInteractionTimer: number = -1
  @Local private enhancementWidthPx: number = 0
  @Local private enhancementHeightPx: number = 0
  private normalEntryGeometryLogged: boolean = false
  private persistedObservedUnit: ReaderUnitKey | null = null
  private persistedObservedSourceIndex: number = -1

  private resetObservedSessionTracking(): void {
    this.normalEntryGeometryLogged = false
    this.persistedObservedUnit = null
    this.persistedObservedSourceIndex = -1
  }

  @Local private currentSourceIndex: number = -1
  @Local private translationRequestedPages: number[] = []
  @Local private translationReadyPages: number[] = []
  @Local private translationHiddenPages: number[] = []
  @Local private translationAutoFailedPages: number[] = []
  @Local private translationAutoEnabled: boolean = false
  @Local private translationBusyPage: number = -1
  @Local private translationErrorPage: number = -1
  @Local private translationPreferenceRevision: number = 0
  @Local private imageBlockSettings: ImageBlockSettingsState = connectImageBlockSettings()
  @Local private imageBlockRuleSaving: boolean = false

  aboutToAppear(): void {
    // A queued key may arrive before @Monitor releases the native subscription.
    this.volumeInput.connect((intent: ReaderMoveIntent): boolean => this.volumeAdmitted() && this.input.move(intent))
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    const scope = this.entryParams?.readerSettings ?? null
    if (scope !== null) {
      this.readMode = scope.mode
      this.readerDisplay = scope.display
    } else {
      void this.readerDisplay.load(context)
    }
    const production = this.request.productionSources === true
    const lab = this.labRequest
    if ((!context.applicationInfo.debug && !production) || (!production && lab === null)) return
    const forcedImageBlockSourceIndex = lab === null
      ? -1 : connectNextEReaderLabContextProbe().deliver(this.request.work, context)
    this.resetObservedSessionTracking()
    this.volumeDisposed = false
    this.rootEntryHandoff.reset()
    this.keepScreenOn = new ReaderKeepScreenOn(context)
    if (this.request.readingChrome && this.managesTrialWindow) this.trialWindow.open(context)
    const isEx = this.entrySite.length > 0 ? this.entrySite === 'ex' : connectSiteMode().isEx
    this.unitKey = new ReaderUnitKey(isEx ? 'ex' : 'eh', this.request.work, this.request.work)
    const cropConfig = new NextEReaderCropPolicy()
    cropConfig.strength = (): string => this.cropStrength()
    cropConfig.manual = (page: ReaderPage) => this.manualCropMode() && !this.manualCropPaused ?
      this.manualCrop.rule(page.unit.unit, page.key) : undefined
    cropConfig.automatic = (): boolean => this.initialCropBorders()
    const adapter = new NextEReaderLabAdapter(context, this.request.unit, isEx, this.entryParams,
      lab === null ? null :
        (kind: string, index: number, fileCount: number, seedCount: number, exactImagePage: boolean): void => {
          connectNextEReaderLabContextProbe().reportSource(this.request.work, kind, index, fileCount, seedCount,
            exactImagePage)
        }, cropConfig)
    adapter.onLocalSource = (): void => { if (this.adapter === adapter && !this.volumeDisposed) this.localSource = true }
    this.gazePageTurn.onStateChange((state: GazeTurnUiState): void => { this.gazeUiState = state })
    this.syncPreloadNetwork()
    this.adapter = adapter
    const imageShare = lab === null ? adapter : new ReaderLabShareProbe(adapter, lab.shareProbe)
    const imageSave = new ReaderSystemImageSaveHost(context, async (uri: string, path: string): Promise<void> => {
      await adapter.saveImageFile(this.request.work, uri, path)
    })
    this.mediaActions = new ReaderMediaActions(imageShare, imageSave,
      (frame: ReaderPagedFrame, value: ReaderImageInformation): string[] =>
        this.imageInformationSupplement(frame, value))
    const imageBlockProvider = new NextEReaderImageBlockProvider(context, adapter, (message: string): void => {
      this.getUIContext().getPromptAction().showToast({ message })
    }, forcedImageBlockSourceIndex)
    this.imageBlockProvider = imageBlockProvider
    const preloadSource = (page: ReaderPage, cancellation: ReaderCancellation): Promise<ReaderAsset> =>
      this.preloadProcessingSource(adapter, imageBlockProvider, page, cancellation)
    const variantProvider = new NextEReaderSuperResolutionProvider(context, imageBlockProvider,
      (): NextEReaderSuperResolutionConfiguration => this.superResolutionConfiguration(),
      cropConfig,
      (page: ReaderPage): string => adapter.saveUri(page), preloadSource,
      (page: ReaderPage): number => this.enhancementTargetWidth(page))
    this.superResolutionProvider = variantProvider
    const translationProvider = new NextEReaderTranslationProvider(context, variantProvider,
      (page: ReaderPage): NextEReaderTranslationConfiguration => this.translationConfiguration(page),
      cropConfig,
      (page: ReaderPage): string => adapter.saveUri(page), preloadSource)
    this.translationProviderRef = translationProvider
    connectNextEReaderTranslationProbe().bindAction(context, this.request.work, (id: string): boolean => {
      const state = this.session?.snapshot()
      const source = state?.unit?.key
      const sourceIndex = state?.anchor?.sourceIndexHint ?? -1
      if (source === null || source === undefined || sourceIndex < 0) return false
      const revision = this.translationPreferenceRevision
      this.handleTranslationAction(id, source, state?.navigationRevision ?? -1, sourceIndex)
      return this.translationPreferenceRevision !== revision
    })
    const assetProvider: ReaderAssetProvider = lab === null
      ? translationProvider
      : new ReaderLabAssetProbe(translationProvider, lab.thumbnailFailurePage,
        lab.informationProbe, this.request.readingChrome ? lab.failurePage : -1,
        lab.originalVariantProbe, lab.assetFailureMessage)
    const autoReadSourceHost = lab?.autoReadSourceProbe === 'delay-once'
      ? new NextEReaderAutoReadSourceProbe(adapter, lab.autoReadSourceProbe) : adapter
    const sourcePreloadHost = new NextEReaderSourcePreloadHost(preloadSource)
    const session = new NextEBookmarkSession(adapter, assetProvider,
      this.request.readingChrome ? sourcePreloadHost : adapter, adapter, autoReadSourceHost)
    if (this.request.readingChrome) {
      if (scope === null) {
        this.initializeSession(session)
      } else {
        void ReadModeSettings.prepareGallery(context, scope).then((): void => { this.initializeSession(session) })
      }
      return
    }
    this.session = session
  }

  private initializeSession(session: ReaderPagedSession): void {
    if (this.volumeDisposed || this.closeRequested || this.hostClosing) return
    const progress = connectGalleryReadProgress()
    // EntryAbility mounts content after canonical bootstrap. Never repeat its best-effort restores here.
    if (this.readMode.restoreResult !== 'applied' || progress.restoreResult !== 'applied') {
      console.warn(`[NextEReaderLab] initial_policy_unavailable mode=${this.readMode.restoreResult} gallery=${progress.restoreResult}`)
      this.closeTrial(true)
      return
    }
    const column = progress.getColumnMode(this.request.work)
    const policy = NextEReaderInitialPolicy.resolve(this.readMode, column,
      this.labRequest?.entryLayoutOverride ?? null, this.labRequest?.entryDirectionOverride ?? null)
    this.refreshManualCrop()
    session.setPolicy(policy)
    if (this.request.progressReadWrite && !this.request.pageIndexProvided) {
      this.request.pageIndex = progress.getIndex(this.request.work)
    }
    console.info(`[NextEReaderLab] initial_policy column=${column} cover=${policy.firstPageAlone} layout=${policy.layout} axis=${policy.pagingAxis} direction=${policy.direction} spread=${policy.spreadLayout}`)
    this.session = session
    void this.loadPageBookmarks()
  }

  private readerCanvasDark(): boolean {
    if (this.readMode.backgroundMode === ReaderBackgroundMode.WHITE) return false
    if (this.readMode.backgroundMode === ReaderBackgroundMode.AUTO) return this.themeDisplay.effectiveDark
    return true
  }

  @Monitor('readMode.preloadWifiOnly', 'localSource')
  private syncPreloadNetwork(): void {
    if (!this.readMode.preloadWifiOnly || this.localSource || this.volumeDisposed) {
      this.networkMonitor?.dispose()
      this.networkMonitor = null
      this.preloadWifi = false
    } else if (!this.networkMonitor) {
      this.networkMonitor = new ReaderPreloadNetworkMonitor((wifi: boolean): void => { this.preloadWifi = wifi })
    }
  }

  private preloadAllowed(): boolean {
    return this.localSource || !this.readMode.preloadWifiOnly || this.preloadWifi
  }

  private readerPreloadDepth(): number {
    return this.preloadAllowed() ? this.readMode.preloadPages : 0
  }

  @Monitor('readMode.preloadPages', 'readMode.preloadWifiOnly', 'preloadWifi', 'localSource')
  private syncPreloadDepth(): void {
    if (!this.session || this.volumeDisposed || !this.request.readingChrome) return
    const depth = this.readerPreloadDepth()
    // Native depth is capped separately. Its reconcile must see the new file budget,
    // and even a change above the cap needs a fresh processing window.
    this.session.setPreloadDepth(depth)
    this.session.setPagedPreloadDepth(depth)
    this.translationPreferenceRevision += 1
  }

  private preprocessingActive(): boolean {
    return this.request.readingChrome && this.manualCropTarget === null && !this.volumeDisposed && !this.closeRequested && !this.hostClosing &&
      this.routeActive && this.labVisibility.foreground && !this.readerSettingsSheetShown && !this.bookmarkSheetShown
  }

  private async preloadProcessingSource(adapter: NextEReaderLabAdapter, imageBlock: NextEReaderImageBlockProvider,
    page: ReaderPage, cancellation: ReaderCancellation): Promise<ReaderAsset> {
    cancellation.check()
    if (!this.preprocessingActive()) throw new Error('reader_preprocessing_inactive')
    // Shared processing promotes a retained task when its page becomes visible.
    // A current translation or enhancement must still be able to read its source on cellular.
    const current = cancellation instanceof ReaderProcessingCancellation && cancellation.priority === 'current'
    if (!current && !this.localSource && !readerRemotePreloadAllowed(this.readMode.preloadWifiOnly)) {
      throw new Error('reader_remote_preload_paused')
    }
    const asset = await adapter.preloadAsset(page, cancellation)
    try {
      cancellation.check()
      if (!this.preprocessingActive()) throw new Error('reader_preprocessing_inactive')
      const checked = await imageBlock.applyDecision(page, asset, cancellation)
      cancellation.check()
      if (checked.notice === null && this.initialCropBorders() && checked.crop !== null) {
        await checked.crop.read()
        cancellation.check()
      }
      return checked
    } catch (error) {
      asset.release()
      throw error as Error
    }
  }

  @Monitor('routeActive', 'labVisibility.foreground', 'closeRequested', 'hostClosing', 'readerSettingsSheetShown', 'bookmarkSheetShown', 'session', 'manualCropTarget')
  private syncPreprocessingActivity(): void {
    this.session?.setProcessingActive(this.preprocessingActive())
  }

  private readerCanvasBackground(): ResourceColor {
    if (this.readMode.backgroundMode === ReaderBackgroundMode.GRAY) return ThemeConstants.READER_BACKGROUND_GRAY
    if (this.readMode.backgroundMode === ReaderBackgroundMode.WHITE ||
      (this.readMode.backgroundMode === ReaderBackgroundMode.AUTO && !this.themeDisplay.effectiveDark)) {
      return ThemeConstants.READER_BACKGROUND_WHITE
    }
    return ThemeConstants.READER_BACKGROUND_BLACK
  }

  private readerCanvasForeground(): ResourceColor {
    return this.readerCanvasDark() ? ThemeConstants.READER_FOREGROUND_LIGHT : ThemeConstants.READER_FOREGROUND_DARK
  }

  private enhancementViewport(): NextEReaderSuperResolutionViewport | null {
    const policy = this.session?.snapshot().policy
    if (policy === undefined) return null
    const surfaceWidth = this.enhancementWidthPx || this.safeArea.mainWindowWidthPx
    const width = policy.layout === 'continuous' && policy.continuousAxis === 'vertical' ?
      Math.round(surfaceWidth * this.readMode.webtoonWidth / 100) : surfaceWidth
    const height = this.enhancementHeightPx || this.safeArea.mainWindowHeightPx
    return new NextEReaderSuperResolutionViewport(width, height, policy)
  }

  private enhancementViewportIdentity(): string {
    const viewport = this.enhancementViewport()
    return viewport === null ? '' :
      `${viewport.identity()}:${this.readMode.mode}:${this.readMode.doublePageEnabled}:${this.readMode.spreadLayoutMode}`
  }

  private enhancementTargetWidth(page: ReaderPage): number {
    const snapshot = this.session?.snapshot()
    if (snapshot === undefined) return 0
    const viewport = this.enhancementViewport()
    const item = snapshot.window.find((candidate): boolean => candidate.frames.some((frame: ReaderPagedFrame): boolean =>
      frame.part.sourceIndex === page.sourceIndex && frame.part.unit.equals(page.unit)))
    return viewport?.targetWidth(page, item?.frames ?? snapshot.frames) ?? 0
  }

  private superResolutionConfiguration(): NextEReaderSuperResolutionConfiguration {
    return new NextEReaderSuperResolutionConfiguration(
      this.sessionSuperResolution ?? this.readMode.superResolutionEnabled,
      this.readMode.superResolutionModel,
      this.readMode.superResolutionBackend,
      this.readMode.superResolutionMaxHeight,
      this.readMode.superResolutionInputPercent,
      this.readMode.superResolutionInputPercent < 0 ? this.enhancementViewportIdentity() : '',
    )
  }

  private superResolutionIdentity(): string {
    return this.superResolutionAvailable() ? this.superResolutionConfiguration().identity() : ''
  }

  private superResolutionAvailable(): boolean {
    return (this.sessionSuperResolution ?? this.readMode.superResolutionEnabled) &&
      this.readMode.superResolutionModel !== ReaderSuperResolutionModel.NONE
  }

  private canToggleSessionSuperResolution(): boolean {
    // A saved off setting hides the HD indicator entirely. A saved on setting keeps it visible while
    // a session long-press turns it off, so the user can toggle the same session back on.
    return this.readMode.superResolutionEnabled && this.request.preferencesReadWrite &&
      this.installedSessionModel.length > 0 && this.readMode.superResolutionModel === this.installedSessionModel
  }

  private toggleSessionSuperResolution(): void {
    if (this.preprocessingActive() && this.canToggleSessionSuperResolution()) {
      const enabled = !this.superResolutionAvailable()
      this.sessionSuperResolution = enabled
      try {
        this.getUIContext().getPromptAction().showToast({
          message: AppStrings.get(enabled ? 'reader_super_resolution_session_enabled' :
            'reader_super_resolution_session_disabled'),
        })
      } catch (_) {}
    }
  }

  @Monitor('readMode.superResolutionModel', 'readMode.superResolutionEnabled')
  private resetSessionSuperResolution(): void {
    this.sessionSuperResolution = null
    this.refreshSessionSuperResolutionModel()
  }

  @Monitor('session', 'readerSettingsSheetShown')
  private refreshSessionSuperResolutionModel(): void {
    if (this.session === null || this.readerSettingsSheetShown || !this.request.preferencesReadWrite) return
    const model = this.readMode.superResolutionModel
    const check = ++this.sessionModelCheck
    if (model === ReaderSuperResolutionModel.NONE) {
      this.installedSessionModel = ''
      return
    }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    void ReaderSuperResolutionModelService.installedModels(context).then((models: string[]): void => {
      if (check === this.sessionModelCheck) this.installedSessionModel = models.includes(model) ? model : ''
    }).catch((): void => {
      if (check === this.sessionModelCheck) this.installedSessionModel = ''
    })
  }

  private showTemporarySuperResolutionToast(enabled: boolean): void {
    try {
      this.getUIContext().getPromptAction().showToast({
        message: AppStrings.get(enabled ? 'reader_super_resolution_page_enabled' :
          'reader_super_resolution_page_disabled'),
      })
    } catch (_) {}
  }

  private superResolutionModelLabel(model: string): string {
    const definition = ReaderSuperResolutionModelRegistry.find(model)
    if (definition === null) return AppStrings.get('settings_reader_super_resolution_model_not_selected')
    return definition.titleStringKey.length > 0 ? AppStrings.get(definition.titleStringKey) : definition.title
  }

  private superResolutionBackendLabel(reason: string): string {
    if (reason.endsWith(':system')) return AppStrings.get('settings_reader_super_resolution_backend_system')
    if (reason.endsWith(':nnrt')) return AppStrings.get('settings_reader_super_resolution_backend_npu')
    if (reason.endsWith(':vulkan')) return AppStrings.get('settings_reader_super_resolution_backend_vulkan')
    if (reason.endsWith(':cpu')) return AppStrings.get('settings_reader_super_resolution_backend_cpu')
    return ''
  }

  private imageEnhancementInformation(frame: ReaderPagedFrame, value: ReaderImageInformation): string {
    const configuration = this.superResolutionConfiguration()
    if (!configuration.enabled) {
      return AppStrings.get('reader_image_info_enhancement').replace(
        '%s', AppStrings.get('settings_reader_super_resolution_off'))
    }
    const modelLabel = this.superResolutionModelLabel(configuration.model)
    if (configuration.model === ReaderSuperResolutionModel.NONE || frame.asset.page === null) {
      return AppStrings.get('reader_image_info_enhancement').replace('%s', modelLabel)
    }
    const information: NextEReaderSuperResolutionInformation | null =
      this.superResolutionProvider?.information(frame.asset.page, configuration.identity()) ?? null
    const applied = value.variant === 'enhanced' || information?.applied === true
    const reason = information?.reason ?? 'queued'
    let detail = ''
    if (applied) {
      const backend = this.superResolutionBackendLabel(reason)
      const label = backend.length > 0 ? `${modelLabel} · ${backend}` : modelLabel
      detail = AppStrings.get('reader_image_info_enhancement_applied').replace('%s', label)
    } else if (reason === 'processing') {
      detail = AppStrings.get('reader_image_info_enhancement_processing').replace('%s', modelLabel)
    } else if (reason === 'queued') {
      detail = AppStrings.get('reader_image_info_enhancement_queued').replace('%s', modelLabel)
    } else {
      detail = AppStrings.get('reader_image_info_enhancement_not_applied').replace('%s', modelLabel)
    }
    return AppStrings.get('reader_image_info_enhancement').replace('%s', detail)
  }

  private imageInformationSupplement(frame: ReaderPagedFrame, value: ReaderImageInformation): string[] {
    if (frame.asset.page === null) return []
    return [
      this.imageEnhancementInformation(frame, value),
      this.adapter?.imageInformationSource(frame.asset.page) ?? '',
    ]
  }

  private translationConfiguration(_page: ReaderPage): NextEReaderTranslationConfiguration {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    const languages = ComicVisualProviderSettings.loadLanguagesSync(context)
    const targetLanguage = languages.targetLanguage
    const sourceLanguage = languages.sourceLanguage
    const site = this.entrySite.length > 0 ? this.entrySite : (connectSiteMode().isEx ? 'ex' : 'eh')
    return new NextEReaderTranslationConfiguration(
      this.request.preferencesReadWrite,
      `nexte-gallery:${site}:${this.request.work}:${targetLanguage}`,
      targetLanguage,
      sourceLanguage,
      ComicVisualProviderSettings.runtimeRevision(),
    )
  }

  private translationFrame(sourceIndex: number): ReaderPagedFrame | null {
    return this.session?.snapshot().frames.find(
      (frame: ReaderPagedFrame): boolean => frame.part.sourceIndex === sourceIndex,
    ) ?? null
  }

  private translationWindowFrame(sourceIndex: number): ReaderPagedFrame | null {
    const state = this.session?.snapshot()
    if (state === null || state === undefined) return null
    for (const item of state.window) {
      const frame = item.frames.find(
        (candidate: ReaderPagedFrame): boolean => candidate.part.sourceIndex === sourceIndex,
      )
      if (frame !== undefined) return frame
    }
    return null
  }

  private translationPage(sourceIndex: number): ReaderPage | null {
    const framePage = this.translationWindowFrame(sourceIndex)?.asset.page
    if (framePage !== null && framePage !== undefined) return framePage
    return this.session?.snapshot().pageMetadata.find(
      (page: ReaderPage): boolean => page.sourceIndex === sourceIndex,
    ) ?? null
  }

  private translationIdentity(sourceIndex: number): string {
    const page = this.translationPage(sourceIndex)
    return page === null ? '' : this.translationConfiguration(page).identity()
  }

  private pageIncluded(values: number[], sourceIndex: number): boolean {
    return values.includes(sourceIndex)
  }

  private includePage(values: number[], sourceIndex: number): number[] {
    return values.includes(sourceIndex) ? values : values.concat([sourceIndex])
  }

  private excludePage(values: number[], sourceIndex: number): number[] {
    return values.filter((value: number): boolean => value !== sourceIndex)
  }

  private processingPreference(page: ReaderPage, automatic: boolean): ReaderVariantPreference {
    const index = page.sourceIndex
    const requested = this.pageIncluded(this.translationRequestedPages, index) ||
      (this.translationAutoEnabled && automatic && !this.pageIncluded(this.translationAutoFailedPages, index))
    const identity = this.translationConfiguration(page).identity()
    if (requested && !this.pageIncluded(this.translationHiddenPages, index) && identity.length > 0) {
      return new ReaderVariantPreference('translated', identity)
    }
    const enhancement = this.superResolutionConfiguration()
    return enhancement.enabled ? new ReaderVariantPreference('enhanced', enhancement.identity()) : new ReaderVariantPreference()
  }

  private variantPreference(sourceIndex: number): ReaderVariantPreference {
    const translationRequested = this.pageIncluded(this.translationRequestedPages, sourceIndex) ||
      (this.translationAutoEnabled && sourceIndex === this.currentSourceIndex &&
        !this.pageIncluded(this.translationAutoFailedPages, sourceIndex))
    const identity = this.translationIdentity(sourceIndex)
    if (translationRequested && !this.pageIncluded(this.translationHiddenPages, sourceIndex) && identity.length > 0) {
      return new ReaderVariantPreference('translated', identity)
    }
    const enhancement = this.superResolutionConfiguration()
    return enhancement.enabled
      ? new ReaderVariantPreference('enhanced', enhancement.identity())
      : new ReaderVariantPreference()
  }

  /** Mirrors the legacy reader's comic-translation failure copy for the same classified codes. */
  private translationFailureText(): string {
    const code = this.translationProviderRef?.lastFailureCode(this.currentSourceIndex) ?? ''
    if (code === 'rendering_service_configuration') {
      return AppStrings.get('reader_comic_translation_rendering_service_unavailable')
    }
    if (code === 'provider_configuration') {
      return AppStrings.get('reader_comic_translation_provider_unavailable')
    }
    if (code === 'local_visual_unavailable') {
      return AppStrings.get('reader_comic_translation_local_visual_unavailable')
    }
    if (code === 'no_translatable_text') {
      return AppStrings.get('reader_comic_translation_no_translatable_text')
    }
    // Mirror the legacy coded generic; a code that never reached classification keeps the plain label.
    return code.length === 0 ? AppStrings.get('reader_comic_translation_failed')
      .replace(' \u00b7 %s', '').replace('%s', '').trim()
      : AppStrings.get('reader_comic_translation_failed').replace('%s', code)
  }

  private translationActions(): ReaderHostAction[] {
    if (!this.request.preferencesReadWrite || this.currentSourceIndex < 0) return []
    const hidden = this.pageIncluded(this.translationHiddenPages, this.currentSourceIndex)
    // A hidden page keeps its translated plan, so the frame variant alone would
    // keep reading as "translated shown" and the action could never re-show it.
    // Hidden therefore takes priority, matching the legacy Reader label.
    const translated = !hidden &&
      (this.translationFrame(this.currentSourceIndex)?.asset.phase === 'displayed' &&
        this.translationFrame(this.currentSourceIndex)?.asset.variant === 'translated')
    const label = translated ? AppStrings.get('reader_comic_translation_show_original') :
      hidden ? AppStrings.get('reader_comic_translation_show_result') :
        AppStrings.get('reader_comic_translation_action')
    const configured = this.translationIdentity(this.currentSourceIndex).length > 0
    return [
      new ReaderHostAction('translate-page', label, configured || translated || hidden,
        translated, this.translationBusyPage === this.currentSourceIndex),
      new ReaderHostAction('translate-auto', AppStrings.get('reader_comic_translation_auto'), configured,
        this.translationAutoEnabled, !this.translationAutoEnabled && this.translationBusyPage === this.currentSourceIndex),
    ]
  }

  @Monitor('bookmarkChanges.revision')
  private async loadPageBookmarks(): Promise<void> {
    const session = this.session
    if (!session || !this.request.productionSources || !this.request.progressReadWrite ||
      this.bookmarkChanges.restoring) return
    const gid = this.request.work
    const restore = PageBookmarkRepository.restoreRevision
    const current = (): boolean => session === this.session && this.request.work === gid &&
      !this.volumeDisposed && !this.hostClosing && !this.closeRequested &&
      !this.bookmarkChanges.restoring && restore === PageBookmarkRepository.restoreRevision
    try {
      const rows = await PageBookmarkRepository.list(this.getUIContext().getHostContext() as common.UIAbilityContext, gid)
      if (!current()) return
      this.pageBookmarks = rows
      this.bookmarksLoaded = true
      const position = session.snapshot().observedPosition()
      if (position) this.fillBookmarkImages(position)
    } catch (_) {
      if (current()) this.bookmarkError()
    }
  }

  private bookmarkError(): void {
    this.getUIContext().getPromptAction().showToast({ message: AppStrings.get('page_bookmark_failed') })
  }

  private writableBookmarks(): boolean {
    return this.readerUnlocked() && this.request.productionSources === true && this.request.progressReadWrite &&
      !this.bookmarkChanges.restoring &&
      this.routeActive && this.labVisibility.foreground && !this.closeRequested && !this.hostClosing && !this.volumeDisposed
  }

  private fillBookmarkImages(position: ReaderObservedPosition): void {
    if (!this.pageBookmarks.length || !this.writableBookmarks() || !position.anchor.unit.equals(this.unitKey)) return
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    for (const index of position.displayedSourceIndexes) {
      const mark = this.pageBookmarks.find((row: PageBookmark): boolean => row.pageIndex === index)
      if (!mark) continue
      const frame = this.translationWindowFrame(index) ?? this.translationFrame(index)
      if (!frame || frame.asset.phase !== 'displayed' || frame.asset.kind !== 'original' ||
        !frame.part.unit.equals(this.unitKey) || mark.pageKey !== frame.part.pageKey) continue
      void PageBookmarkThumbnail.fill(context, mark, this.bookmarkSource(frame))
    }
  }

  private bookmarkSource(frame: ReaderPagedFrame): string {
    const source = frame.asset.saveUri
    if (source.startsWith('file://') || source.startsWith('/')) return source
    if (frame.asset.variant === 'default' || frame.asset.variant === 'original') return frame.asset.uri
    return ''
  }

  private bookmarkLabel(index: number): string {
    return AppStrings.get(this.pageBookmarks.some((mark: PageBookmark): boolean => mark.pageIndex === index) ?
      'page_bookmark_remove' : 'page_bookmark_add')
  }

  // Keep the existing toolbar layout. Only compactMoreActions exposes reader-kit's image submenu.
  private bookmarkAppearance(): ReaderChromeAppearance {
    if (!this.request.productionSources) return DEFAULT_READER_CHROME_APPEARANCE
    return {
      bottomHeight: DEFAULT_READER_CHROME_APPEARANCE.bottomHeight, sliderHeight: DEFAULT_READER_CHROME_APPEARANCE.sliderHeight,
      controlsHeight: DEFAULT_READER_CHROME_APPEARANCE.controlsHeight,
      controlsPadding: DEFAULT_READER_CHROME_APPEARANCE.controlsPadding,
      columnSpacing: DEFAULT_READER_CHROME_APPEARANCE.columnSpacing,
      topActionSpacing: DEFAULT_READER_CHROME_APPEARANCE.topActionSpacing,
      fixedCounterSides: DEFAULT_READER_CHROME_APPEARANCE.fixedCounterSides,
      mediaActionsInMenu: DEFAULT_READER_CHROME_APPEARANCE.mediaActionsInMenu,
      spreadControlsLeading: DEFAULT_READER_CHROME_APPEARANCE.spreadControlsLeading, compactMoreActions: true,
      disableControlBlur: !this.readMode.controlBlur,
      resolveImageContextMenuOptions: (options: ContextMenuOptions): ContextMenuOptions => {
        // Keep ReaderChrome's mask, haptics and dismissal callbacks. The kit owns the pressed image.
        const session = this.session
        if (session instanceof NextEBookmarkSession) {
          const state = session.snapshot()
          const index = session.pressedPage >= 0 ? session.pressedPage : state.anchor?.sourceIndexHint ?? this.currentSourceIndex
          session.bindMenu(options, state.policy.layout === 'spread' ?
            AppStrings.get('page_bookmark_action') : this.bookmarkLabel(index))
        }
        applyReaderMaterial(options, this.readMode.controlBlur)
        return options
      },
      applyInformationDialogSurface: (options: AlertDialogParam): void => {
        applyReaderInformationMaterial(options, this.readMode.controlBlur)
      },
      resolveMenuOptions: (options: MenuOptions): MenuOptions => {
        const session = this.session
        if (session instanceof NextEBookmarkSession &&
          (options.placement === Placement.BottomLeft || options.placement === Placement.BottomRight)) {
          const state = session.snapshot()
          const index = options.placement === Placement.BottomLeft && session.pressedPage >= 0 ?
            session.pressedPage : state.anchor?.sourceIndexHint ?? this.currentSourceIndex
          session.bindMenu(options, state.policy.layout === 'spread' ?
            AppStrings.get('page_bookmark_action') : this.bookmarkLabel(index))
        }
        return readerMenuOptions(options, this.readMode.controlBlur)
      },
    }
  }

  private async copyPage(source: ReaderUnitKey, navigation: number, index: number,
    target?: ReaderImageMenuTarget): Promise<void> {
    const session = this.session
    const adapter = this.adapter
    if (!session || !adapter || this.pageImageActionBusy || !this.request.productionSources || !this.readerInputActive()) return
    const snapshot = (): ReaderPagedSnapshot | null => target ? session.imageMenuSnapshot(target) : session.snapshot()
    const state = snapshot()
    if (!state || !state.unit?.key.equals(source) || state.navigationRevision !== navigation ||
      state.anchor?.sourceIndexHint !== index || !source.equals(this.unitKey)) return
    this.pageImageActionBusy = true
    try {
      let choice: ReaderImageSaveChoice = 'current'
      if (state.policy.layout === 'spread' && state.frames.length === 2) {
        try {
          const result = await this.getUIContext().getPromptAction().showActionMenu({
            title: AppStrings.get('reader_copy_page_image'),
            buttons: [
              { text: AppStrings.get('page_bookmark_left'), color: $r('sys.color.font_primary') },
              { text: AppStrings.get('page_bookmark_right'), color: $r('sys.color.font_primary') },
            ],
          })
          if (result.index !== 0 && result.index !== 1) return
          choice = result.index === 0 ? 'left' : 'right'
        } catch (_) { return }
      }
      const selected = ReaderImageSaveTarget.from(state, choice)
      if (!selected) return
      const valid = (): boolean => {
        if (this.session !== session || !this.readerInputActive()) return false
        const live = snapshot()
        return live !== null && live.topologyRevision === state.topologyRevision &&
          ReaderImageSaveTarget.from(live, choice)?.equals(selected) === true
      }
      if (!valid()) return
      const item = selected.items[0]
      const file = await adapter.openCopySource(source.work, item.uri)
      try {
        if (!valid()) return
        const decoder = image.createImageSource(file.fd)
        try {
          const pixels = await decoder.createPixelMap()
          try {
            if (!valid()) return
            const data = pasteboard.createData(pasteboard.MIMETYPE_PIXELMAP, pixels)
            const property = data.getProperty()
            property.shareOption = pasteboard.ShareOption.LOCALDEVICE
            data.setProperty(property)
            await pasteboard.getSystemPasteboard().setData(data)
          } finally { await pixels.release() }
        } finally { await decoder.release() }
      } finally { await fileIo.close(file) }
      if (valid()) this.getUIContext().getPromptAction().showToast({ message: AppStrings.get('reader_page_image_copied') })
    } catch (_) {
      if (this.readerInputActive()) this.getUIContext().getPromptAction().showToast({
        message: AppStrings.get('reader_page_image_action_failed') })
    } finally {
      this.pageImageActionBusy = false
    }
  }

  private async togglePageBookmark(source: ReaderUnitKey, navigation: number, index: number,
    target?: ReaderImageMenuTarget): Promise<void> {
    const session = this.session
    if (!session || !this.writableBookmarks() || this.bookmarkBusy || !this.bookmarksLoaded) return
    const snapshot = (): ReaderPagedSnapshot | null => target ? session.imageMenuSnapshot(target) : session.snapshot()
    const state = snapshot()
    if (!state || !state.unit?.key.equals(source) || state.navigationRevision !== navigation ||
      state.anchor?.sourceIndexHint !== index || !source.equals(this.unitKey)) return
    const revision = PageBookmarkRepository.restoreRevision
    this.bookmarkBusy = true
    try {
      let pageIndex = index
      if (state.policy.layout === 'spread' && state.frames.length === 2) {
        const left = state.frames[0].part.sourceIndex
        const right = state.frames[1].part.sourceIndex
        try {
          // An empty color is rejected as an invalid parameter on device before either side appears.
          const result = await this.getUIContext().getPromptAction().showActionMenu({
            title: AppStrings.get('page_bookmarks'),
            buttons: [
              { text: AppStrings.get('page_bookmark_left') + ' P' + (left + 1) + ' · ' + this.bookmarkLabel(left), color: $r('sys.color.font_primary') },
              { text: AppStrings.get('page_bookmark_right') + ' P' + (right + 1) + ' · ' + this.bookmarkLabel(right), color: $r('sys.color.font_primary') },
            ],
          })
          if (result.index !== 0 && result.index !== 1) return
          pageIndex = result.index === 0 ? left : right
        } catch (error) {
          const code = (error as BusinessError).code
          if (code === 401 || code === 100001) this.bookmarkError()
          return
        }
      }
      const current = snapshot()
      if (!current || current.navigationRevision !== navigation || !current.unit?.key.equals(source) ||
        current.topologyRevision !== state.topologyRevision || !this.writableBookmarks() ||
        revision !== PageBookmarkRepository.restoreRevision) return
      const frame = current.frames.find((f: ReaderPagedFrame): boolean => f.part.sourceIndex === pageIndex &&
        f.part.unit.equals(source) && f.asset.kind === 'original' && f.asset.phase === 'displayed')
      if (!frame || !frame.part.pageKey) return
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const old = this.pageBookmarks.find((mark: PageBookmark): boolean => mark.pageIndex === pageIndex)
      if (old) await PageBookmarkRepository.remove(context, [old])
      else {
        // This validated frame can leave the viewport before the async list read completes.
        const uri = this.bookmarkSource(frame)
        await PageBookmarkRepository.add(context, source.work, pageIndex, frame.part.pageKey,
          (mark: PageBookmark): void => { void PageBookmarkThumbnail.fill(context, mark, uri) })
      }
      // The observer may have delivered an earlier snapshot. Read once behind
      // the committed edit, including removal. Unrelated revisions cannot delay exit.
      if (session === this.session && revision === PageBookmarkRepository.restoreRevision) {
        await this.loadPageBookmarks()
      }
    } catch (_) {
      this.bookmarkError()
    } finally { this.bookmarkBusy = false }
  }

  @Builder
  private BookmarkSheet() {
    PageBookmarkGallery({
      active: this.bookmarkSheetShown && this.writableBookmarks(),
      blurEnabled: this.readMode.controlBlur,
      marks: this.pageBookmarks,
      missingImage: (mark: PageBookmark, visible: () => boolean): void => {
        const session = this.session
        const unit = this.unitKey
        const active = (): boolean => visible() && this.bookmarkSheetShown && this.writableBookmarks() &&
          session === this.session && mark.gid === this.request.work && session?.snapshot().unit?.key.equals(unit) === true
        if (!active()) return
        const uri = this.adapter?.bookmarkFile(unit, mark.pageIndex, mark.pageKey)
        if (uri) void PageBookmarkThumbnail.fill(this.getUIContext().getHostContext() as common.UIAbilityContext,
          mark, uri, active)
      },
      close: (): void => { this.bookmarkSheetShown = false },
      openPage: (mark: PageBookmark): void => {
        const state = this.session?.snapshot()
        if (state && this.bookmarkSheetShown && mark.gid === this.request.work && this.writableBookmarks() &&
          this.session?.seekSource(mark.pageIndex, this.unitKey, state.navigationRevision)) {
          this.bookmarkSheetShown = false
        } else {
          this.bookmarkError()
        }
      },
    })
  }

  private hostActions(): ReaderHostAction[] {
    const actions = this.translationActions()
    if (this.request.productionSources) {
      actions.push(new ReaderHostAction('copy-page', AppStrings.get('reader_copy_page_image'),
        !this.pageImageActionBusy, false, false, 'page'))
    }
    if (this.request.productionSources && this.request.progressReadWrite) {
      const enabled = this.bookmarksLoaded && !this.bookmarkBusy && !this.bookmarkChanges.restoring
      actions.push(new ReaderHostAction('bookmark-page', this.bookmarkLabel(this.currentSourceIndex), enabled, false, false, 'page'))
      const count = this.pageBookmarks.length
      actions.push(new ReaderHostAction('page-bookmarks', AppStrings.get('page_bookmarks') +
        ' (' + count + ')', enabled))
    }
    const page = this.translationFrame(this.currentSourceIndex)?.asset.page ?? null
    if (this.imageBlockProvider?.canMark(page, this.imageBlockSettings.enabled) === true) {
      actions.push(new ReaderHostAction('mark-image-blocked', AppStrings.get('reader_image_block_mark'),
        !this.imageBlockRuleSaving, false, this.imageBlockRuleSaving))
    }
    return actions
  }

  private currentTranslationTarget(source: ReaderUnitKey, navigation: number, sourceIndex: number): boolean {
    const state = this.session?.snapshot()
    return state?.phase === 'ready' && state.unit?.key.equals(source) === true &&
      state.navigationRevision === navigation && state.anchor?.sourceIndexHint === sourceIndex
  }

  private handleTranslationAction(id: string, source: ReaderUnitKey, navigation: number, sourceIndex: number): void {
    if (!this.currentTranslationTarget(source, navigation, sourceIndex)) return
    if (id === 'translate-auto') {
      this.toggleTranslationAuto(sourceIndex)
      return
    }
    if (id !== 'translate-page' || this.translationBusyPage === sourceIndex) return
    const hidden = this.pageIncluded(this.translationHiddenPages, sourceIndex)
    const translated = !hidden &&
      (this.translationFrame(sourceIndex)?.asset.phase === 'displayed' &&
        this.translationFrame(sourceIndex)?.asset.variant === 'translated')
    if (translated) {
      this.translationHiddenPages = this.includePage(this.translationHiddenPages, sourceIndex)
      this.translationRequestedPages = this.excludePage(this.translationRequestedPages, sourceIndex)
    } else {
      this.currentSourceIndex = sourceIndex
      this.translationHiddenPages = this.excludePage(this.translationHiddenPages, sourceIndex)
      this.translationAutoFailedPages = this.excludePage(this.translationAutoFailedPages, sourceIndex)
      this.translationRequestedPages = this.includePage(this.translationRequestedPages, sourceIndex)
      this.translationBusyPage = sourceIndex
      this.translationErrorPage = -1
    }
    if (hidden) this.translationRequestedPages = this.includePage(this.translationRequestedPages, sourceIndex)
    this.translationPreferenceRevision += 1
  }

  private handleHostAction(id: string, source: ReaderUnitKey, navigation: number, sourceIndex: number,
    target?: ReaderImageMenuTarget): void {
    if (!this.readerInputActive()) return
    if (id === 'copy-page') {
      void this.copyPage(source, navigation, sourceIndex, target)
      return
    }
    if (id === 'bookmark-page') {
      void this.togglePageBookmark(source, navigation, sourceIndex, target)
      return
    }
    if (id === 'page-bookmarks') {
      if (!this.bookmarkBusy && this.writableBookmarks() && this.currentTranslationTarget(source, navigation, sourceIndex)) {
        this.bookmarkSheetShown = true
        void this.loadPageBookmarks()
      }
      return
    }
    if (id === 'mark-image-blocked') {
      this.confirmMarkCurrentImageAsBlocked(source, navigation, sourceIndex)
      return
    }
    this.handleTranslationAction(id, source, navigation, sourceIndex)
  }

  private confirmMarkCurrentImageAsBlocked(source: ReaderUnitKey, navigation: number, sourceIndex: number): void {
    const page = this.translationFrame(sourceIndex)?.asset.page ?? null
    if (!this.currentTranslationTarget(source, navigation, sourceIndex) || this.imageBlockRuleSaving ||
      this.imageBlockProvider?.canMark(page, this.imageBlockSettings.enabled) !== true) return
    this.confirmationShown = true
    this.getUIContext().showAlertDialog({
      onDidDisappear: (): void => { this.confirmationShown = false },
      title: AppStrings.get('reader_image_block_mark'),
      message: AppStrings.get('reader_image_block_mark_confirm'),
      primaryButton: { value: AppStrings.get('common_cancel'), action: (): void => {} },
      secondaryButton: {
        value: AppStrings.get('reader_image_block_mark'),
        action: (): void => { void this.markCurrentImageAsBlocked(source, navigation, sourceIndex) },
      },
    })
  }

  private async markCurrentImageAsBlocked(source: ReaderUnitKey, navigation: number, sourceIndex: number): Promise<void> {
    if (!this.currentTranslationTarget(source, navigation, sourceIndex) || this.imageBlockRuleSaving) return
    const page = this.translationFrame(sourceIndex)?.asset.page ?? null
    if (this.imageBlockProvider?.canMark(page, this.imageBlockSettings.enabled) !== true) {
      this.getUIContext().getPromptAction().showToast({ message: AppStrings.get('reader_image_block_mark_waiting') })
      return
    }
    this.imageBlockRuleSaving = true
    try {
      const result: NextEReaderImageBlockMarkResult = await this.imageBlockProvider.mark(
        page, this.imageBlockSettings.enabled, this.gallerySourceUrl())
      if (result === 'failed') {
        this.getUIContext().getPromptAction().showToast({ message: AppStrings.get('reader_image_block_mark_failed') })
        return
      }
      if (result === 'waiting') {
        this.getUIContext().getPromptAction().showToast({ message: AppStrings.get('reader_image_block_mark_waiting') })
        return
      }
      if (result === 'added') {
        this.getUIContext().getPromptAction().showToast({ message: AppStrings.get('reader_image_block_mark_added') })
        await this.reloadCurrentSource(source, navigation, sourceIndex)
      }
    } finally {
      this.imageBlockRuleSaving = false
    }
  }

  private gallerySourceUrl(): string {
    return this.request.work.length > 0 && this.request.unit.length > 0
      ? `https://e-hentai.org/g/${this.request.work}/${this.request.unit}/`
      : ''
  }

  private async reloadCurrentSource(source: ReaderUnitKey, navigation: number, sourceIndex: number): Promise<void> {
    const state = this.session?.snapshot()
    if (state === null || state === undefined || state.phase !== 'ready' ||
      state.unit?.key.equals(source) !== true || state.navigationRevision !== navigation) return
    const item = state.window.find((candidate): boolean => candidate.frames.some(
      (frame: ReaderPagedFrame): boolean => frame.part.sourceIndex === sourceIndex))
    const frame = item?.frames.find((candidate: ReaderPagedFrame): boolean => candidate.part.sourceIndex === sourceIndex)
    if (item === undefined || frame === undefined) return
    await this.session?.reloadItem(state.topologyRevision, navigation, item.key,
      frame.slotId, frame.asset.requestId)
  }

  private toggleTranslationAuto(sourceIndex: number): void {
    if (this.translationAutoEnabled) {
      this.translationAutoEnabled = false
      this.translationPreferenceRevision += 1
      return
    }
    if (this.translationBusyPage === sourceIndex) return
    if (this.translationIdentity(sourceIndex).length === 0) return
    this.confirmationShown = true
    this.getUIContext().showAlertDialog({
      onDidDisappear: (): void => { this.confirmationShown = false },
      title: AppStrings.get('reader_comic_translation_auto'),
      message: AppStrings.get('reader_comic_translation_auto_confirm'),
      primaryButton: { value: AppStrings.get('common_cancel'), action: (): void => {} },
      secondaryButton: {
        value: AppStrings.get('common_on'),
        action: (): void => {
          this.translationAutoFailedPages = []
          this.translationHiddenPages = this.excludePage(this.translationHiddenPages, sourceIndex)
          this.translationAutoEnabled = true
          if (this.translationFrame(sourceIndex)?.asset.variant !== 'translated') this.translationBusyPage = sourceIndex
          this.translationPreferenceRevision += 1
        },
      },
    })
  }

  private handleVariantSelection(sourceIndex: number, preference: ReaderVariantPreference,
    result: 'changed' | 'unchanged' | 'unavailable' | 'stale'): void {
    if (preference.variant !== 'translated') return
    if (this.translationBusyPage === sourceIndex) this.translationBusyPage = -1
    if (result === 'changed' || result === 'unchanged') {
      this.translationRequestedPages = this.includePage(this.translationRequestedPages, sourceIndex)
      this.translationReadyPages = this.includePage(this.translationReadyPages, sourceIndex)
      this.translationAutoFailedPages = this.excludePage(this.translationAutoFailedPages, sourceIndex)
      if (this.translationErrorPage === sourceIndex) this.translationErrorPage = -1
      return
    }
    if (result === 'unavailable') {
      this.translationRequestedPages = this.excludePage(this.translationRequestedPages, sourceIndex)
      if (this.translationAutoEnabled) {
        this.translationAutoFailedPages = this.includePage(this.translationAutoFailedPages, sourceIndex)
      }
      if (sourceIndex === this.currentSourceIndex) {
        this.translationErrorPage = sourceIndex
      }
      this.translationPreferenceRevision += 1
    }
  }

  private logNormalEntryGeometry(stage: string): void {
    const context = this.getUIContext()
    const describe = (id: string): string => {
      try {
        const rect = context.getComponentUtils().getRectangleById(id)
        return `${context.px2vp(rect.windowOffset.x).toFixed(1)},${context.px2vp(rect.windowOffset.y).toFixed(1)},` +
          `${context.px2vp(rect.size.width).toFixed(1)},${context.px2vp(rect.size.height).toFixed(1)}`
      } catch (_) {
        return 'missing'
      }
    }
    DiagnosticLogger.info('reader-transition', 'normal_entry_geometry',
      `stage=${stage} phase=${this.readerThumbnailTransition.phase} root=${describe('nexte-root-navigation')} ` +
      `surface=${describe('rkit-reading-surface')} viewport=${describe('rkit-image-viewport')} ` +
      `content=${describe('rkit-paged-content')} proxy=${describe('nexte-reader-opening-root-proxy')} ` +
      `placeholder=${describe('nexte-reader-opening-placeholder')}`)
  }

  private recordProductionEntryPartPresentation(slotId: number, requestId: number,
    success: boolean, width: number, height: number): void {
    const entry = this.entryTransition
    const frame = this.session?.snapshot().frames.find((candidate: ReaderPagedFrame): boolean =>
      candidate.slotId === slotId && candidate.asset.assetRequestId === requestId)
    if (!this.rootOwnedEntryTarget || entry === null || !entry.pending() || frame === undefined ||
      frame.asset.kind !== 'original') return
    const key = `${entry.entryId}:${slotId}:${requestId}:${success}:${width}:${height}`
    if (this.rootEntryPartLoggedKey === key) return
    this.rootEntryPartLoggedKey = key
    DiagnosticLogger.info('reader-entry', 'production_part_presented',
      `id=${entry.entryId} gid=${this.request.work} page=${this.request.pageIndex} ` +
      `part=${frame.part.sourceIndex} slot=${slotId} request=${requestId} success=${success} width=${width} height=${height}`)
  }

  private observeReaderPosition(position: ReaderObservedPosition): void {
    this.updateStatusBarContrast()
    if (!this.normalEntryGeometryLogged) {
      this.logNormalEntryGeometry('content-ready')
      this.normalEntryGeometryLogged = true
    }
    const sourceIndex = position.anchor.sourceIndexHint
    const flight = this.readerThumbnailTransition
    if (flight.directSurfaceKind === 'card' && flight.galleryId === this.request.work &&
      flight.image.page === sourceIndex + 1 && (flight.waitingReader() || flight.opening())) {
      const frame = this.session?.snapshot().frames.find((part: ReaderPagedFrame): boolean =>
        part.part.sourceIndex === sourceIndex && part.asset.kind === 'original')
      if (frame !== undefined) {
        const context = this.getUIContext()
        try {
          const id = `rkit-entry-content-${this.entryTransition?.entryId ?? 0}-${frame.slotId}-${frame.asset.assetRequestId}`
          const rect = context.getComponentUtils().getRectangleById(id)
          const root = context.getComponentUtils().getRectangleById('reader-overlay-navigation')
          flight.fitCardPage(context.px2vp(rect.windowOffset.x - root.windowOffset.x),
            context.px2vp(rect.windowOffset.y - root.windowOffset.y),
            context.px2vp(rect.size.width), context.px2vp(rect.size.height))
        } catch (_) {
          // An unmounted leaf keeps the ordinary composed handoff.
        }
      }
    }
    if (!this.rootOwnedEntryTarget || this.entryTransition === null || !this.entryTransition.pending()) {
      ReaderThumbnailTransitionCoordinator.notifyReaderImageReady(
        this.getUIContext(), this.request.work, sourceIndex + 1)
    }
    if (this.currentSourceIndex !== sourceIndex) {
      this.currentSourceIndex = sourceIndex
      if (this.translationAutoEnabled && !this.pageIncluded(this.translationAutoFailedPages, sourceIndex) &&
        !this.pageIncluded(this.translationHiddenPages, sourceIndex) &&
        this.translationFrame(sourceIndex)?.asset.variant !== 'translated') this.translationBusyPage = sourceIndex
      this.translationPreferenceRevision += 1
    }
    this.persistObserved(position)
  }

  // Mirror the legacy ReaderPage presentation monitors: a fullscreen/background
  // flip must reach the window through the surface's authoritative chrome event,
  // not wait for the next chrome toggle.
  @Monitor('readMode.fullscreen', 'readMode.backgroundMode', 'themeDisplay.effectiveDark')
  syncReaderPresentationWindow(): void {
    this.chromeRepublishToken += 1
    this.statusBarLightIcons = null
    this.updateStatusBarContrast()
  }

  private openingPreview(): ReaderOpeningPreview | null {
    const pixels = this.readerThumbnailTransition.sourceSnapshot
    if ((this.readerThumbnailTransition.readerOpeningProxyVisible() ||
      (this.rootOwnedEntryTarget && this.readerThumbnailTransition.opening())) && pixels !== undefined) {
      return new ReaderOpeningPreview(pixels,
        new ReaderEntryRect(this.readerThumbnailTransition.proxyX, this.readerThumbnailTransition.proxyY,
          this.readerThumbnailTransition.proxyWidth, this.readerThumbnailTransition.proxyHeight),
        this.readerThumbnailTransition.openingProxyOpacity)
    }
    return null
  }

  private canSampleStatusBar(): boolean {
    return this.request.productionSources === true && this.preprocessingActive() && this.session !== null &&
      this.entryWindowReady() && !this.readerThumbnailTransition.opening() &&
      !this.readMode.fullscreen && !this.statusBarChromeVisible && !this.statusBarInteractionBusy &&
      this.safeArea.topAvoidHeight > 0
  }

  @Monitor('routeActive', 'labVisibility.foreground', 'hostClosing', 'closeRequested', 'entryPhase',
    'readerThumbnailTransition.phase', 'readerSettingsSheetShown', 'bookmarkSheetShown', 'safeArea.topAvoidHeight', 'session')
  private updateStatusBarContrast(): void {
    if (this.canSampleStatusBar()) this.statusBarContrast.request(this.sampleStatusBar)
    else this.statusBarContrast.cancel()
  }

  /** Corner labels appear only in the fully immersive production reading state. */
  private showsCornerIndicators(): boolean {
    return this.request.productionSources === true && this.request.readingChrome &&
      !this.closeRequested && !this.hostClosing &&
      this.routeActive && this.labVisibility.foreground && this.session !== null &&
      this.entryPhase === 'finished' &&
      !this.trialWindow.statusBarVisible() && this.safeArea.systemTopAvoidHeight === 0 &&
      !this.statusBarChromeVisible && !this.readerSettingsSheetShown && !this.bookmarkSheetShown &&
      (this.readMode.showReaderClock || this.readMode.showReaderBattery)
  }

  private setEnhancementInteractionBusy(busy: boolean): void {
    if (this.enhancementInteractionTimer >= 0) {
      clearTimeout(this.enhancementInteractionTimer)
      this.enhancementInteractionTimer = -1
    }
    if (busy) {
      readerSuperResolutionSetInteractionPaused(true, this.superResolutionAvailable())
      return
    }
    this.enhancementInteractionTimer = setTimeout((): void => {
      this.enhancementInteractionTimer = -1
      readerSuperResolutionSetInteractionPaused(false)
    }, 420)
  }

  private persistObserved(position: ReaderObservedPosition): void {
    if (!this.request.progressReadWrite || !this.routeActive || !this.labVisibility.foreground ||
      this.closeRequested || this.hostClosing || position.anchor.unit.scope !== this.unitKey.scope ||
      position.anchor.unit.work !== this.unitKey.work || position.anchor.unit.unit !== this.unitKey.unit) return
    if (this.persistedObservedUnit?.equals(position.anchor.unit) === true &&
      this.persistedObservedSourceIndex === position.anchor.sourceIndexHint) return
    GalleryReadProgressSettings.setIndex(
      this.getUIContext().getHostContext() as common.UIAbilityContext,
      this.request.work,
      position.anchor.sourceIndexHint,
    )
    connectReaderOverlayNavigation().publishReading(
      this.entryParams?.readerSettings ?? null, this.unitKey.scope === 'ex', position.anchor.sourceIndexHint)
    this.persistedObservedUnit = position.anchor.unit.copy()
    this.persistedObservedSourceIndex = position.anchor.sourceIndexHint
  }

  private persistRuntimePolicy(policy: ReaderDisplayPolicy, intent: ReaderRuntimePolicyIntent): void {
    if (!this.request.preferencesReadWrite || !this.routeActive || !this.labVisibility.foreground ||
      this.closeRequested || this.hostClosing) return
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    if (intent === 'layout') void NextEReaderRuntimePreferences.applyLayout(context, policy, this.entryParams?.readerSettings ?? null)
    else if (intent === 'reading_mode') void NextEReaderRuntimePreferences.applyReadingMode(context, policy, this.entryParams?.readerSettings ?? null)
    else if (intent === 'direction') void NextEReaderRuntimePreferences.applyDirection(context, policy, this.entryParams?.readerSettings ?? null)
    else if (intent === 'spread_layout') void NextEReaderRuntimePreferences.applySpreadLayout(context, policy, this.entryParams?.readerSettings ?? null)
    else if (intent === 'first_page_alone') {
      NextEReaderRuntimePreferences.applyFirstPageAlone(context, this.request.work, policy)
    }
  }

  /** Publish canonical settings into the existing session without replacing its surface. */
  @Monitor('readMode.mode', 'readMode.doublePageEnabled', 'readMode.spreadLayoutMode')
  private syncHostModePreferences(): void {
    if (!this.request.productionSources || this.session === null || this.closeRequested || this.hostClosing ||
      this.labRequest?.entryLayoutOverride || this.labRequest?.entryDirectionOverride) return
    const current = this.session.snapshot().policy
    const next = current.copy()
    NextEReaderInitialPolicy.applyMode(next, this.readMode.mode, this.readMode.doublePageEnabled)
    next.spreadLayout = this.readMode.spreadLayoutMode === ReadSpreadLayout.SPLIT ? 'split' : 'joined'
    if (!current.equals(next)) this.session.setPolicy(next)
  }

  @Builder
  private HostModeControl(params: ReaderModeControlParams) {
    ReaderModeControl({
      blurEnabled: this.readMode.controlBlur,
      readerMode: NextEReaderInitialPolicy.modeForPolicy(params.policy),
      controlEnabled: params.enabled,
      supportsHorizontalContinuous: true,
      onModeChange: (mode: string): void => {
        const policy = params.policy.copy()
        NextEReaderInitialPolicy.applyMode(policy, mode, this.readMode.doublePageEnabled)
        params.onChange(policy)
      },
      onMenuVisible: (visible: boolean): void => { params.onMenuVisible(visible) },
    })
  }

  private persistCrop(enabled: boolean, policy: ReaderDisplayPolicy): void {
    if (!this.request.preferencesReadWrite || !this.routeActive || !this.labVisibility.foreground ||
      this.closeRequested || this.hostClosing) return
    if (this.manualCropMode() && this.manualCrop.hasRules(this.unitKey.unit)) {
      this.manualCropPaused = !enabled
      this.manualCropRevision += 1
      if (enabled || !this.initialCropBorders()) return
    }
    void NextEReaderRuntimePreferences.applyCrop(
      this.getUIContext().getHostContext() as common.UIAbilityContext,
      policy,
      enabled,
      this.entryParams?.readerSettings ?? null,
    )
  }

  private pageGapVp(): number {
    if (this.readMode.mode === ReadMode.VERTICAL) return continuousPageGapVp(this.readMode.pageGapContinuous)
    if (isHorizontalContinuousReadMode(this.readMode.mode)) return 0
    // ReaderSurface keeps joined spreads seamless even when turns and split columns have a gap.
    return pagedPageGapVp(this.readMode.pageGapPaged)
  }

  private initialCropBorders(): boolean {
    if (this.labRequest?.cropBorders === true) return true
    if (!this.request.preferencesReadWrite) return false
    return isContinuousReadMode(this.readMode.mode)
      ? this.readMode.cropBordersContinuous
      : this.readMode.cropBordersPaged
  }

  private cropStrength(): string {
    return isContinuousReadMode(this.readMode.mode)
      ? this.readMode.cropStrengthContinuous
      : this.readMode.cropStrengthPaged
  }

  private manualCropMode(): boolean {
    return this.request.productionSources === true && this.request.preferencesReadWrite &&
      this.entryParams?.readerSettings !== null && this.entryParams !== null &&
      !isContinuousReadMode(this.readMode.mode) &&
      (!this.readMode.doublePageEnabled || this.readMode.mode === ReadMode.TOP_TO_BOTTOM)
  }

  private refreshManualCrop(): void {
    const data = this.entryParams?.readerSettings?.manualCropData ?? ''
    if (data === this.manualCropData) return
    this.manualCropData = data
    this.manualCrop = NextEReaderManualCrop.parse(data)
    this.manualCropPaused = false
    this.manualCropRevision += 1
  }

  private currentCropPolicy(): ReaderCropPolicy {
    const automatic = this.initialCropBorders()
    const manual = this.manualCropMode() && !this.manualCropPaused && this.manualCrop.hasRules(this.unitKey.unit)
    return new ReaderCropPolicy(automatic || manual,
      this.request.preferencesReadWrite || this.labRequest?.cropBorders === true,
      this.cropStrength() + ':' + automatic + ':' + manual + ':' + this.manualCropRevision)
  }

  private openManualCrop(): void {
    const session = this.session
    if (!session || !this.readerSettingsSheetShown || !this.manualCropMode() || !this.routeActive ||
      !this.labVisibility.foreground || !this.readerUnlocked() || this.closeRequested || this.hostClosing) return
    const snapshot = session.snapshot()
    // A layout change under the sheet invalidates the old visibility receipt. The
    // selected page can still have its displayed lease before the viewport resumes.
    const frame = snapshot.frames.find((item: ReaderPagedFrame): boolean =>
      item.part.fragment === 'whole' && item.part.sourceIndex === snapshot.anchor?.sourceIndexHint &&
      item.asset.page?.key === item.part.pageKey && item.asset.page?.sourceIndex === item.part.sourceIndex &&
      item.asset.phase === 'displayed' && item.asset.kind === 'original')
    const page = frame?.asset.page
    if (!page || !snapshot.unit || !snapshot.unit.key.equals(page.unit) || snapshot.policy.layout !== 'single' ||
      snapshot.policy.automaticPaging || readerPolicyRotatesPage(snapshot.policy, page)) {
      this.getUIContext().getPromptAction().showToast({ message: AppStrings.get('reader_manual_crop_unavailable') })
      return
    }
    this.refreshManualCrop()
    this.manualCropDirty = false
    this.manualCropTarget = new CropTarget(page.copy(), snapshot.unit.copy(), session)
    this.autoReadStopRevision += 1
    this.readerSettingsSheetShown = false
  }

  private async cropPreview(target: CropTarget, index: number, cancellation: ReaderCancellation): Promise<NextEReaderCropPreview> {
    const adapter = this.adapter
    const provider = this.imageBlockProvider
    if (!adapter || !provider || this.manualCropTarget !== target) throw new Error('crop_closed')
    const page = await adapter.page(target.unit, index, cancellation)
    const asset = await provider.load(page, 'original', cancellation, false)
    try {
      cancellation.check()
      if (asset.notice !== null) throw new Error('crop_unavailable')
      const file = await fileIo.open(asset.uri, fileIo.OpenMode.READ_ONLY)
      try {
        const source = image.createImageSource(file.fd)
        try {
          const size = (await source.getImageInfo()).size
          cancellation.check()
          if (!(size.width > 0 && size.height > 0)) throw new Error('crop_size')
          return new NextEReaderCropPreview(asset.uri, page.key, size.width, size.height, (): void => { asset.release() })
        } finally { await source.release() }
      } finally { await fileIo.close(file) }
    } catch (error) {
      asset.release()
      throw error as Error
    }
  }

  private async saveManualCrop(target: CropTarget, edits: NextEReaderCropEdits): Promise<void> {
    const scope = this.entryParams?.readerSettings
    if (!scope || this.manualCropTarget !== target || this.manualCropSaving || !edits.changed() ||
      !this.manualCropMode() || this.session !== target.session || !this.routeActive || !this.labVisibility.foreground ||
      !this.readerUnlocked() || !this.unitKey.equals(target.page.unit)) return
    this.manualCropSaving = true
    try {
      const next = NextEReaderManualCrop.parse(scope.manualCropData)
      next.apply(target.page.unit.unit, edits)
      await scope.saveManualCrop(this.getUIContext().getHostContext() as common.UIAbilityContext,
        next.serializePreference() ?? '')
      if (this.manualCropTarget !== target || this.session !== target.session) return
      this.refreshManualCrop()
      this.manualCropDirty = false
      this.manualCropTarget = null
    } catch (_) {
      if (this.manualCropTarget === target) this.getUIContext().getPromptAction().showToast({
        message: AppStrings.get('reader_manual_crop_save_failed') })
    } finally {
      this.manualCropSaving = false
    }
  }

  private closeManualCrop(): void {
    const target = this.manualCropTarget
    if (target === null || this.manualCropSaving) return
    if (!this.manualCropDirty) {
      this.manualCropTarget = null
      return
    }
    this.getUIContext().showAlertDialog({
      message: AppStrings.get('reader_manual_crop_discard_title'),
      primaryButton: { value: AppStrings.get('common_cancel'), action: (): void => {} },
      secondaryButton: { value: AppStrings.get('reader_manual_crop_discard'), action: (): void => {
        if (this.manualCropTarget !== target || this.manualCropSaving) return
        this.manualCropDirty = false
        this.manualCropTarget = null
      } } })
  }

  @Builder
  private ManualCropOverlay(target: CropTarget) {
    NextEReaderCropEditor({
      blurEnabled: this.readMode.controlBlur,
      pageIndex: target.page.sourceIndex, pageCount: target.unit.pageCount, galleryId: target.page.unit.unit,
      saved: this.manualCrop, saving: this.manualCropSaving,
      canvasColor: this.readerCanvasBackground(), canvasInk: this.readerCanvasForeground(),
      topInset: this.safeArea.topAvoidHeight, bottomInset: this.safeArea.bottomAvoidHeight,
      loadPage: (index: number, cancellation: ReaderCancellation): Promise<NextEReaderCropPreview> =>
        this.cropPreview(target, index, cancellation),
      onSave: (edits: NextEReaderCropEdits): void => { void this.saveManualCrop(target, edits) },
      onDraftChange: (dirty: boolean): void => { if (this.manualCropTarget === target) this.manualCropDirty = dirty },
      onCancel: (): void => { this.closeManualCrop() },
    })
  }

  private resolveTapZone(x: number, y: number, layout: ReaderLayout): ReaderTapAction {
    if (this.readMode.restoreResult !== 'applied' || this.volumeDisposed || this.closeRequested || this.hostClosing ||
      !this.routeActive || !this.labVisibility.foreground || this.session === null) return 'none'
    const continuous = layout === 'continuous'
    const action = ReaderTapZoneResolver.resolve(
      continuous ? this.readMode.tapZoneLayoutContinuous : this.readMode.tapZoneLayoutPaged,
      continuous ? this.readMode.tapZoneInvertContinuous : this.readMode.tapZoneInvertPaged,
      x, y, 1, 1)
    if (action === 'previous' || action === 'next' || action === 'left' || action === 'right') return action
    return action === 'none' ? 'none' : 'menu'
  }

  private tapZonePreviewRegions(): ReaderTapZonePreviewRegion[] {
    const continuous = this.session?.snapshot().policy.layout === 'continuous'
    return ReaderTapZoneResolver.regions(
      continuous ? this.readMode.tapZoneLayoutContinuous : this.readMode.tapZoneLayoutPaged,
      continuous ? this.readMode.tapZoneInvertContinuous : this.readMode.tapZoneInvertPaged,
    ).map((region): ReaderTapZonePreviewRegion => new ReaderTapZonePreviewRegion(
      region.action as ReaderTapAction, region.left, region.top, region.right, region.bottom))
  }

  @Monitor('readMode.tapZoneLayoutPaged', 'readMode.tapZoneInvertPaged',
    'readMode.tapZoneLayoutContinuous', 'readMode.tapZoneInvertContinuous')
  private onTapZoneSettingsChanged(): void {
    if (this.volumeDisposed || this.closeRequested || this.hostClosing ||
      this.session?.snapshot().phase !== 'ready') return
    this.tapZonePreviewRevision += 1
  }

  @Monitor('entryPhase', 'labVisibility.foreground')
  private notifyEntrySettled(): void {
    if (!this.labVisibility.foreground || this.entrySettledNotified ||
      (this.entryPhase !== 'finished' && this.entryPhase !== 'cancelled')) return
    if (this.entryPhase === 'cancelled' && this.rootOwnedEntryTarget && this.routeActive &&
      !this.closeRequested && !this.hostClosing) {
      // reader-kit can cancel after a deferred layout/asset check. Keep the
      // existing root flight alive, but never turn that cancellation into an
      // image-ready signal: only Reader's real visible-content observation may
      // release the opening placeholder.
      this.rootEntryHandoff.startCancelledFlight(this.entryTransition, this.routeActive && !this.closeRequested &&
        !this.hostClosing, this.rootEntryHandoffHost())
    }
    this.entrySettledNotified = true
    this.onEntrySettled()
  }

  @Computed
  private get rootEntryTarget(): ReaderEntryTarget | null { return this.entryTransition?.target ?? null }

  @Computed
  private get rootEntryPhase(): ReaderEntryPhase { return this.entryTransition?.phase ?? 'finished' }

  private rootEntryHandoffHost(): ReaderRootEntryHandoffHost {
    return new NextERootEntryHandoffHost((entry: ReaderEntryTransition): boolean => this.entryDepartureGuard !== null &&
        this.entryDepartureGuard(entry.entryId),
      (target: ReaderEntryTarget): boolean => ReaderThumbnailTransitionCoordinator.setOpeningTarget(
        this.getUIContext(), this.request.work, target.contentRect.x, target.contentRect.y,
        target.contentRect.width, target.contentRect.height,
      ),
      (arrived: (() => void) | null): void => {
        ReaderThumbnailTransitionCoordinator.startOpening(this.getUIContext(), this.request.work,
          arrived ?? undefined, `id=${this.entryTransition?.entryId ?? 0} gid=${this.request.work} page=${this.request.pageIndex}`)
      },
      (commitReveal: () => void, finished: () => void): void => {
        if (this.rootOwnedEntryTarget) {
          ReaderThumbnailTransitionCoordinator.revealRootOwnedOriginal(this.getUIContext(), commitReveal, finished)
        } else {
          this.getUIContext().animateTo({ duration: 140, curve: Curve.Linear, onFinish: finished }, commitReveal)
        }
      },
      (page: number): void => {
        ReaderThumbnailTransitionCoordinator.notifyReaderImageReady(this.getUIContext(), this.request.work, page)
      },
    )
  }

  @Monitor('rootEntryTarget', 'rootEntryPhase', 'readerThumbnailTransition.phase', 'routeActive',
    'labVisibility.foreground')
  private syncRootOwnedEntryTarget(): void {
    const entry = this.entryTransition
    if (this.rootOwnedEntryTarget && entry !== null) {
      const state = this.session?.snapshot()
      const frame = state?.frames.find((value): boolean => entry.matches(value.part))
      console.info(`[NextEReaderEntry] handoff id=${entry.entryId} phase=${entry.phase} ` +
        `root=${this.readerThumbnailTransition.phase} foreground=${this.labVisibility.foreground} ` +
        `active=${this.routeActive} selected=${state?.selectionId ?? -1} ` +
        `slot=${frame?.slotId ?? -1} request=${frame?.asset.requestId ?? -1} ` +
        `asset=${frame?.asset.assetRequestId ?? -1} assetPhase=${frame?.asset.phase ?? 'none'} ` +
        `observed=${state?.observedSelectionId ?? -1}`)
    }
    if (!this.labVisibility.foreground || !this.rootOwnedEntryTarget || entry === null || !this.routeActive ||
      this.closeRequested || this.hostClosing) {
      return
    }
    const target = this.rootEntryTarget
    if (this.rootEntryPhase === 'layout') {
      const geometryReady = target?.geometryReady === true
      const contentRectValid = target?.contentRect.valid() === true
      const gateKey = `${entry.entryId}:${geometryReady}:${contentRectValid}`
      if (this.rootEntryGateLoggedKey !== gateKey) {
        this.rootEntryGateLoggedKey = gateKey
        DiagnosticLogger.info('reader-entry',
          geometryReady && contentRectValid ? 'production_layout_gate_pass' : 'production_layout_gate_block',
          `id=${entry.entryId} gid=${this.request.work} page=${this.request.pageIndex} ` +
          `geometryReady=${geometryReady} contentRectValid=${contentRectValid}`)
      }
    }
    this.rootEntryHandoff.sync(entry, this.routeActive && !this.closeRequested && !this.hostClosing,
      this.readerThumbnailTransition.waitingReaderContent(), this.rootEntryHandoffHost(), this.session?.snapshot() ?? null)
  }


  private filterPreviewActive(): boolean {
    return this.readerSettingsSheetShown && this.readerDisplay.filterTabActive
  }

  private filterSheetDetent(): number | SheetSize {
    if (!this.filterPreviewActive() || this.readerDisplay.filterSheetHeight <= 0) return SheetSize.MEDIUM
    const windowHeight = this.getUIContext().px2vp(this.safeArea.mainWindowHeightPx)
    const maxHeight = Math.floor(windowHeight * READER_FILTER_PREVIEW_MAX_HEIGHT_RATIO)
    if (maxHeight <= 0) return SheetSize.MEDIUM
    // Keep the page visible while previewing swatches. The sheet can still scroll or expand.
    return Math.min(this.readerDisplay.filterSheetHeight, maxHeight)
  }

  @Monitor('readerDisplay.settings', 'readerDisplay.preview', 'routeActive', 'labVisibility.foreground', 'closeRequested', 'hostClosing')
  private syncReaderBrightness(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    this.readerBrightness.update(context, this.routeActive && this.labVisibility.foreground && this.request.readingChrome && !this.closeRequested && !this.hostClosing, this.readerDisplay.effective())
  }

  private restoreReaderBrightness(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    this.readerBrightness.update(context, false, this.readerDisplay.settings)
  }
  aboutToDisappear(): void {
    this.statusBarContrast.cancel()
    this.sessionModelCheck++
    if (this.readerSettingsSheetShown) this.readerDisplay.closePreview()
    this.restoreReaderBrightness()
    this.volumeDisposed = true
    this.clearSystemEntryWindowPresentation()
    this.translationAutoEnabled = false
    this.translationBusyPage = -1
    if (this.enhancementInteractionTimer >= 0) clearTimeout(this.enhancementInteractionTimer)
    this.enhancementInteractionTimer = -1
    readerSuperResolutionSetInteractionPaused(false)
    this.keepScreenOn?.close()
    this.entryTransition?.cancel()
    this.networkMonitor?.dispose()
    this.networkMonitor = null
    this.smartKey.close()
    this.gazePageTurn.dispose()
    this.autoScrollEnabled = false
    this.volumeKeys.close()
    if (this.request.progressReadWrite) {
      GalleryReadProgressSettings.flush(this.getUIContext().getHostContext() as common.UIAbilityContext)
    }
    if (this.managesTrialWindow) this.trialWindow.close()
  }

  private scheduleSystemEntryWindowPresentation(): void {
    this.clearSystemEntryWindowPresentation()
    this.systemEntryWindowReady = !this.readMode.fullscreen
    if (this.systemEntryWindowReady) return
    this.systemEntryWindowTimer = setTimeout((): void => {
      this.systemEntryWindowTimer = -1
      if (!this.routeActive || this.volumeDisposed || this.closeRequested || this.hostClosing ||
        !this.labVisibility.foreground) return
      this.systemEntryWindowReady = true
    }, READER_ENTRY_STATUS_BAR_HIDE_DELAY_MS)
  }

  private clearSystemEntryWindowPresentation(): void {
    if (this.systemEntryWindowTimer >= 0) clearTimeout(this.systemEntryWindowTimer)
    this.systemEntryWindowTimer = -1
    this.systemEntryWindowReady = false
  }

  private rootWindowPresentationSettled(): boolean {
    if (this.volumeDisposed || this.closeRequested || this.hostClosing ||
      !this.routeActive || !this.labVisibility.foreground) return false
    const root = this.readerThumbnailTransition
    if (root.galleryId === this.request.work && root.active()) {
      return root.presentationSettledFor(this.request.work)
    }
    return this.systemEntryWindowReady
  }

  private entryWindowReady(): boolean {
    return readerEntryWindowReady(this.entryTransition, this.rootWindowPresentationSettled())
  }

  @Monitor('entryPhase', 'readerThumbnailTransition.presentationEpoch', 'routeActive', 'labVisibility.foreground',
    'systemEntryWindowReady')
  private replayEntryWindowPresentation(): void {
    if (!this.routeActive || !this.entryWindowReady() || !this.request.readingChrome) return
    if (this.managesTrialWindow) {
      this.trialWindow.open(this.getUIContext().getHostContext() as common.UIAbilityContext)
    }
    // ReaderSurface retains the authoritative chrome state while entry owns
    // the source window; reuse its existing event instead of copying state.
    this.chromeRepublishToken += 1
    if (this.request.productionSources && !this.entryDirectionShown && this.session !== null) {
      this.entryDirectionShown = true
      showReaderEntryDirection(this.getUIContext(), NextEReaderInitialPolicy.modeForPolicy(this.session.snapshot().policy))
    }
  }



  private closeTrial(initializationFailed: boolean = false, suppliedContext: ReaderCloseContext | null = null): void {
    if (this.closeRequested) return
    this.closeRequested = true
    this.clearSystemEntryWindowPresentation()
    const context: ReaderCloseContext | null = suppliedContext ?? (initializationFailed || this.session === null
      ? null : ReaderCloseContext.from(this.session.snapshot()))
    const image: EhGalleryImage | null = context === null ? null : this.adapter?.transitionImage(context.part.pageKey) ?? null
    if (this.rootEntryHandoff.requestReverse(this.entryTransition,
      this.rootOwnedEntryTarget && this.routeActive && !this.hostClosing,
      (): boolean => this.onTryReverseOpening(context, image))) {
      // Match legacy: begin the reverse before waiting for system-bar repair.
      // The root callback removes this route only after the proxy lands.
      if (this.managesTrialWindow) void this.trialWindow.close()
      return
    }
    if (this.managesTrialWindow) this.trialWindow.close(async (): Promise<boolean> => {
      if (this.trialWindow.getCloseSystemAvoidAreaResult() === 'ready') {
        const ready = await ReaderTrialLayoutCommit.wait(this.getUIContext(), (): string =>
          ((this.safeArea.topAvoidHeight > 0) === (this.labRequest !== null || readerSourceStatusBarVisible()))
            ? `${this.safeArea.topAvoidHeight}:${this.safeArea.bottomAvoidHeight}` : '',
          (): boolean => this.routeActive && this.labVisibility.foreground)
        console.info(`[ReaderTrialHost] standalone_close_layout_ready=${ready}`)
        return ready
      }
      return true
    }).then((): void => {
      if (this.routeActive || (initializationFailed && !this.volumeDisposed)) this.onClose(context, image)
    })
    else this.onClose(context, image)
  }

  syncKeepScreenOn(): void {
    console.info(`[ReaderKeepScreenOn] host route=${this.routeActive} foreground=${this.labVisibility.foreground} phase=${this.entryPhase} closing=${this.closeRequested || this.hostClosing} setting=${this.readMode.keepScreenOn}`)
    this.keepScreenOn?.setActive(this.request.readingChrome && this.routeActive && this.labVisibility.foreground &&
      !this.readerSettingsSheetShown && !this.bookmarkSheetShown &&
      this.entryPhase !== 'layout' && !this.closeRequested && !this.hostClosing && this.readMode.keepScreenOn)
  }

  @Monitor('readMode.keepScreenOn', 'closeRequested', 'hostClosing', 'readerSettingsSheetShown', 'bookmarkSheetShown')
  syncKeepScreenOnPolicy(): void { this.syncKeepScreenOn() }

  private readerUnlocked(): boolean {
    return !this.securitySettings.locked && !this.securitySettings.authenticating && !this.safeMode.restricted()
  }

  private readerInputActive(): boolean {
    return !this.volumeDisposed && !this.closeRequested && !this.hostClosing && this.session !== null &&
      this.request.readingChrome && this.routeActive && this.labVisibility.foreground && this.readerUnlocked() &&
      !this.readerSettingsSheetShown && !this.bookmarkSheetShown && this.manualCropTarget === null &&
      this.entryPhase !== 'layout'
  }

  private turnInputActive(): boolean {
    // ReaderSurface handles its own menus and gestures. These actions belong to the host.
    return this.readerInputActive() && !this.turnAssistMenuShown && !this.confirmationShown &&
      !this.pageImageActionBusy && !this.bookmarkBusy
  }

  private volumeAdmitted(): boolean {
    return this.turnInputActive() && (this.labRequest?.volumeKeysOverride ??
      (this.readMode.volumeKeyTurnReady && this.readMode.volumeKeyTurn))
  }

  private smartKeyAdmitted(): boolean {
    return this.turnInputActive() && this.readMode.restoreResult === 'applied' && this.readMode.smartKeyPageTurnEnabled
  }

  private syncSmartKey(): void {
    this.smartKey.setActive(this.smartKeyAdmitted())
  }

  private gazeRequested(): boolean {
    return this.gazeTurnOverride ?? this.readMode.eyeGazePageTurnEnabled
  }

  private gazeAdmitted(): boolean {
    return this.readerInputActive() && this.readMode.restoreResult === 'applied' && this.gazeRequested()
  }

  private syncGaze(): void {
    if (this.gazeAdmitted()) {
      void this.gazePageTurn.setActive(true, this.getUIContext().getHostContext() as common.UIAbilityContext)
    } else {
      this.gazePageTurn.stopTracking()
    }
  }

  @Monitor('readMode.eyeGazePageTurnEnabled')
  private gazePreferenceChanged(): void {
    this.gazeTurnOverride = null
    if (this.readMode.eyeGazePageTurnEnabled) {
      this.autoScrollEnabled = false
      this.autoReadStopRevision += 1
    }
    this.syncGaze()
  }

  @Monitor('routeActive', 'labVisibility.foreground', 'entryPhase', 'readMode.volumeKeyTurn',
    'readMode.volumeKeyTurnReady', 'readMode.volumeKeyReverse', 'readMode.smartKeyPageTurnEnabled',
    'readMode.restoreResult', 'closeRequested', 'hostClosing', 'readerSettingsSheetShown', 'bookmarkSheetShown',
    'session', 'manualCropTarget', 'turnAssistMenuShown', 'readMode.mode', 'confirmationShown',
    'pageImageActionBusy', 'bookmarkBusy', 'securitySettings.locked', 'securitySettings.authenticating',
    'safeMode.buildEnabled', 'safeMode.unlocked')
  syncReaderActivity(): void {
    this.syncKeepScreenOn()
    this.volumeKeys.setActive(this.volumeAdmitted(), this.readMode.volumeKeyReverse)
    this.syncSmartKey()
    this.syncGaze()
    if (!this.routeActive || !this.labVisibility.foreground || this.readMode.mode !== ReadMode.VERTICAL) {
      this.autoScrollEnabled = false
    }
  }

  @Builder
  private GazeStatus() {
    GazePageTurnIndicator({ state: this.gazeUiState })
  }

  private selectTurnAssist(mode: ReaderTurnAssist, params: ReaderAutoReadControlParams): void {
    if (!this.readerInputActive()) return
    if (mode !== 'auto') params.onSetEnabled(false)
    this.autoScrollEnabled = mode === 'scroll' && this.verticalContinuous()
    this.gazeTurnOverride = mode === 'gaze'
    if (mode === 'gaze' && this.gazeUiState.errorMessage !== null) this.gazePageTurn.stopTracking()
    this.syncGaze()
    if (mode === 'auto') params.onSetEnabled(true)
  }

  private verticalContinuous(): boolean {
    const policy = this.session?.displayPolicyForUnit(this.unitKey)
    return policy?.layout === 'continuous' && policy.continuousAxis === 'vertical'
  }

  @Builder
  private HostAutoReadControl(params: ReaderAutoReadControlParams) {
    ReaderTurnAssistControl({
      blurEnabled: this.readMode.controlBlur,
      mode: params.enabled ? 'auto' : this.autoScrollEnabled ? 'scroll' : this.gazeRequested() ? 'gaze' : 'off',
      gazeTracking: this.gazeUiState.tracking,
      controlEnabled: params.active && (params.ready || params.enabled || this.gazeRequested()),
      autoAvailable: params.available,
      scrollAvailable: params.ready && this.verticalContinuous(),
      scrollSpeed: this.autoScrollSpeed,
      onScrollSpeed: (speed: number): void => { this.autoScrollSpeed = speed },
      gazeAvailable: params.ready,
      onSelect: (mode: ReaderTurnAssist): void => { this.selectTurnAssist(mode, params) },
      onMenuVisible: (shown: boolean): void => {
        this.turnAssistMenuShown = shown
        this.syncSmartKey()
        params.onMenuVisible(shown)
      },
    })
  }

  private openHostSettings(): void {
    if (!this.request.preferencesReadWrite || this.closeRequested || this.hostClosing) return
    this.readerDisplay.closePreview()
    this.readerSettingsSheetShown = true
  }

  private closeHostSettings(): void {
    this.refreshManualCrop()
    this.readerSettingsSheetShown = false
    this.readerDisplay.closePreview()
  }

  build() {
    HdsNavDestination() {
      Stack() {
        Column() {
          if (this.session !== null) {
            if (this.request.readingChrome) {
              ReaderSurface({ session: this.session, initialUnit: this.unitKey, initialIndex: this.request.pageIndex,
                imageScaleType: this.readMode.imageScaleType, zoomStart: this.readMode.zoomStart,
                doubleTapEnabled: this.readMode.doubleTapZoomEnabled, doubleTapIntervalMs: this.readMode.doubleTapIntervalMs,
                // Only the surface owns image holds and press feedback. More and HD stay available.
                imageLongPressEnabled: this.readMode.imageLongPressEnabled,
                imageEffects: readerImageEffects(this.readerDisplay.effective()),
                chromeSuppressed: this.filterPreviewActive(),
                modeControl: (params: ReaderModeControlParams): void => { this.HostModeControl(params) },
                imageInterpolation: this.readMode.imageScalingQuality === 'low' ? ImageInterpolation.Low :
                  this.readMode.imageScalingQuality === 'high' ? ImageInterpolation.High : ImageInterpolation.Medium,
                canvasBackground: this.readerCanvasBackground(), canvasForeground: this.readerCanvasForeground(),
                input: this.input, mediaActions: this.mediaActions,
                tapPolicy: new ReaderTapPolicy(
                  (x: number, y: number, layout: ReaderLayout): ReaderTapAction => this.resolveTapZone(x, y, layout),
                  this.tapZonePreviewRegions(), this.tapZonePreviewRevision),
                // Legacy advances only once the next page has preview/source readiness; Reader-kit owns timing.
                autoReadControl: (params: ReaderAutoReadControlParams): void => { this.HostAutoReadControl(params) },
                autoReadStopRevision: this.autoReadStopRevision,
                autoScrollSpeed: this.autoScrollEnabled && this.readerInputActive() && !this.pageImageActionBusy ?
                  this.autoScrollSpeed : 0,
                onAutoScrollStop: (): void => { this.autoScrollEnabled = false },
                bottomStatusVisible: this.gazeUiState.tracking || this.gazeUiState.errorMessage !== null,
                bottomStatus: (): void => { this.GazeStatus() },
                autoReadPolicy: new ReaderAutoReadPolicy(true, this.readMode.autoPageSeconds, 'source'),
                // Production entries open chrome-hidden exactly like the legacy
                // ReaderPage. Every reader experience entry shares this default;
                // tests that need the menus reveal them with a real tap.
                initialChromeVisible: false,
                pageTurnAnimation: this.labRequest?.pageTurnAnimationOverride ?? this.readMode.pageTurnAnimation,
                preloadDepth: this.readerPreloadDepth(),
                variantPolicy: new ReaderVariantPolicy(new ReaderVariantPreference(
                  this.superResolutionAvailable() ? 'enhanced' : 'default', this.superResolutionIdentity()),
                  this.translationPreferenceRevision,
                  (sourceIndex: number): ReaderVariantPreference => this.variantPreference(sourceIndex),
                  (sourceIndex: number, preference: ReaderVariantPreference,
                    result: 'changed' | 'unchanged' | 'unavailable' | 'stale'): void => {
                    this.handleVariantSelection(sourceIndex, preference, result)
                  }, (page: ReaderPage, automatic: boolean): ReaderVariantPreference =>
                    this.processingPreference(page, automatic), this.translationAutoEnabled && this.preloadAllowed()),
                temporaryVariantControl: new ReaderTemporaryVariantControl(this.superResolutionAvailable(),
                  (enabled: boolean): void => { this.showTemporarySuperResolutionToast(enabled) },
                  this.canToggleSessionSuperResolution() ? this.superResolutionAvailable() : null,
                  this.canToggleSessionSuperResolution() ? (): void => { this.toggleSessionSuperResolution() } : null),
                pageGap: this.pageGapVp(),
                webtoonWidthRatio: this.readMode.webtoonWidth / 100,
                webtoonTurnDistanceRatio: this.readMode.webtoonTurnDistance / 100,
                showPageNumber: this.readMode.showPageNumber,
                pageNumberFontSize: NextEReaderStatusFontSize,
                pageStatusAlignmentHeight: NextEReaderStatusHeightVp,
                showPersistentEnhancement: this.readMode.showEnhancementIndicator,
                // The entry transition already cancels when cropped geometry cannot be mapped.
                // Keep the reader feature available and sacrifice only the optional flight.
                cropPolicy: this.currentCropPolicy(),
                hostSettings: this.request.preferencesReadWrite
                  ? new ReaderHostSettings((): void => { this.openHostSettings() }) : null,
                chromeAppearance: this.bookmarkAppearance(),
                hostActions: new NextEHostActions(this.session, this.hostActions(),
                  (id: string, source: ReaderUnitKey, navigation: number, sourceIndex: number,
                    target?: ReaderImageMenuTarget): void => {
                    this.handleHostAction(id, source, navigation, sourceIndex, target)
                  }),
               hostStatus: this.currentSourceIndex >= 0 &&
                 (this.translationBusyPage === this.currentSourceIndex || this.translationErrorPage === this.currentSourceIndex)
                 ? new ReaderHostStatus(this.translationBusyPage === this.currentSourceIndex
                   ? AppStrings.get('reader_comic_translation_running')
                    : this.translationFailureText(),
                 this.translationBusyPage === this.currentSourceIndex) : null,
                observation: new ReaderObservationSink(null,
                  (position: ReaderObservedPosition): void => {
                    this.observeReaderPosition(position)
                    this.fillBookmarkImages(position)
                  }),
                preferenceSink: new ReaderPreferenceSink(
                  (policy: ReaderDisplayPolicy, intent: ReaderRuntimePolicyIntent): void => {
                    this.persistRuntimePolicy(policy, intent)
                  },
                  (enabled: boolean, policy: ReaderDisplayPolicy): void => { this.persistCrop(enabled, policy) }),
                entryTransition: this.entryTransition,
                onAssetPresented: (slotId: number, requestId: number, success: boolean, width: number, height: number): void => {
                  this.recordProductionEntryPartPresentation(slotId, requestId, success, width, height)
                  if (success) this.updateStatusBarContrast()
                },
                // Match the legacy split: the canvas fades during close while the
                // root proxy owns the moving image; only live Reader content is
                // removed before that proxy begins to shrink.
                canvasBackdropOpacity: this.readerThumbnailTransition.backdropOpacity,
                bodyOpacity: this.readerThumbnailTransition.readerBodyOpacity(),
                // The root proxy and the Reader-owned opening placeholder keep the selected image
                // visible until the state machine starts its image handoff.  Do not expose the
                // live pager (or its decode feedback) merely because the root route mounted.
                contentOpacity: this.readerThumbnailTransition.readerImageOpacity(this.request.pageIndex + 1),
                openingPreview: this.openingPreview(),
                chromeRepublishToken: this.chromeRepublishToken,
                active: this.routeActive && this.labVisibility.foreground && !this.readerSettingsSheetShown &&
                  !this.bookmarkSheetShown && this.manualCropTarget === null && this.readerUnlocked(),
                temporaryVariantActive: this.routeActive && this.labVisibility.foreground &&
                  !this.closeRequested && !this.hostClosing,
                closing: this.closeRequested || this.hostClosing,
                windowPresentation: this.managesTrialWindow ? this.trialWindow.presentation : this.windowPresentation,
                windowFullscreen: this.readMode.fullscreen,
                windowCanvasDark: this.readMode.fullscreen ? true : (this.statusBarLightIcons ?? this.readerCanvasDark()),
                topInset: this.safeArea.topAvoidHeight, bottomInset: this.safeArea.bottomAvoidHeight,
                accent: ThemeConstants.BRAND_PRIMARY,
                onClose: (context: ReaderCloseContext | null): void => this.closeTrial(false, context),
                activitySink: new ReaderActivitySink(
                  (visible: boolean): void => {
                    if (visible === this.statusBarChromeVisible) return
                    this.statusBarChromeVisible = visible
                    this.updateStatusBarContrast()
                  },
                  (busy: boolean): void => {
                    this.statusBarInteractionBusy = busy
                    this.updateStatusBarContrast()
                    this.setEnhancementInteractionBusy(busy)
                  }) })
                .bindSheet($$this.bookmarkSheetShown, this.BookmarkSheet(), appSheetOptions({
                  detents: [SheetSize.LARGE], showClose: false,
                }))
            } else {
            ReaderLabSurface({ session: this.session, initialUnit: this.unitKey, initialIndex: this.request.pageIndex,
              preloadDepth: this.readerPreloadDepth(),
              failurePage: this.labRequest?.failurePage ?? -1,
              failureLayout: this.labRequest?.failureLayout ?? 'continuous',
              delayedMetricsPage: this.labRequest?.delayedMetricsPage ?? -1,
              active: this.routeActive && this.labVisibility.foreground })
            }
          }
        }
        .width('100%').height('100%')
        .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
          this.enhancementWidthPx = Math.round(this.getUIContext().vp2px(Number(size.width)))
          this.enhancementHeightPx = Math.round(this.getUIContext().vp2px(Number(size.height)))
          this.updateStatusBarContrast()
        })
        .padding({ top: this.request.readingChrome ? 0 : this.safeArea.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT,
          bottom: this.request.readingChrome ? 0 : this.safeArea.bottomAvoidHeight })
        .bindSheet(
          $$this.readerSettingsSheetShown,
          this.settingsSheetContent((): void => { this.openManualCrop() }),
          appSheetOptions({
            detents: [this.filterSheetDetent(), SheetSize.LARGE],
            detentSelection: this.filterSheetDetent(),
            maskColor: this.filterPreviewActive() ? Color.Transparent : $r('sys.color.ohos_id_color_mask_thin'),
            showClose: false,
            onDisappear: (): void => { this.closeHostSettings() },
          }),
        )
        if (this.manualCropTarget !== null && !this.readerSettingsSheetShown) {
          this.ManualCropOverlay(this.manualCropTarget)
        } else if (this.showsCornerIndicators()) {
          ReaderCornerIndicators({ showClock: this.readMode.showReaderClock,
            showBattery: this.readMode.showReaderBattery })
        }
      }
      .width('100%').height('100%')
    }.titleBar(immersiveTitleBar($r('app.string.rkit_lab_title')))
    // Managed Window owns colors and visibility together. A navigation color
    // writer can discard its explicit native enable flag in landscape.
    .systemBarStyle(this.managesTrialWindow ? undefined : this.delegatedSystemBarStyle,
      this.managesTrialWindow ? undefined : this.delegatedSystemBarStyle)
    .hideTitleBar(this.request.readingChrome)
    .onBackPressed((): boolean => {
      if (this.manualCropTarget !== null) { this.closeManualCrop(); return true }
      if (!this.request.readingChrome) return false
      this.closeTrial()
      return true
    })
    .onShown((): void => {
      this.scheduleSystemEntryWindowPresentation()
      this.routeActive = true
      this.onShown()
    })
    .onHidden((): void => { this.routeActive = false; this.clearSystemEntryWindowPresentation() })
    .onDisAppear((): void => {
      this.routeActive = false
      this.clearSystemEntryWindowPresentation()
      this.onDisappeared()
    })
  }
}
