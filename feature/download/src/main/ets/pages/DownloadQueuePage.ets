import { image } from '@kit.ImageKit'
import {
  appMotion,
  connectMotionSettings,
  appMenuOptions,
  appSheetOptions,
  AppModalScaffold,
  ConciseListRow,
  GroupedListSection,
  ListRowDivider,
  ThemeConstants,
  AppIconButton,
  SecondaryListScaffold,
  CardEmptyState,
  AppStrings,
  ReaderLocalSourceService,
  DownloadArchiverTask,
  DownloadArchiverParseSource,
  DownloadBatchExportResult,
  DownloadExportFile,
  DownloadExportFormat,
  DownloadExportService,
  DownloadGalleryTask,
  DownloadGalleryTaskStatus,
  EhThumbnail,
  EhGalleryImage,
  GalleryDetailParams,
  ReaderParams,
  ShareUtil,
  DownloadQueueSettings,
  DownloadQueueState,
  DownloadQueueSignalState,
  DownloadSettings,
  DownloadSortMode,
  DownloadViewType,
  DownloadViewState,
  DiagnosticLogger,
  GalleryReadProgressState,
  DOWNLOAD_SELECTOR_BAR_HEIGHT,
  connectGalleryReadProgress,
  connectSiteMode,
  connectDownloadQueue,
  connectDownloadQueueSignal,
  connectDownloadView,
  isDownloadQueuePageActive,
  connectNavStack,
  selectGalleryDetailFromPeerList,
  connectReaderOverlayNavigation,
  ReaderThumbnailTransitionCoordinator,
  ReaderThumbnailTransitionState,
  connectReaderThumbnailTransition,
  GalleryDetailBackToTopState,
  connectGalleryDetailBackToTop,
  GalleryListReorderState,
  connectGalleryListReorder,
  ReorderRect,
} from 'shared'
import { common } from '@kit.AbilityKit'
import { FrameCallback, UIUtils, LoadingDialogV2, SymbolGlyphModifier, UIContext } from '@kit.ArkUI'
import { DownloadQueueTaskProjection } from '../model/DownloadQueueTaskProjection'
import { DownloadTaskGroupHeader } from '../components/DownloadTaskGroupHeader'
import { DownloadActionMenu, DownloadMenuAction } from '../components/DownloadActionMenu'

class DownloadReorderFrame extends FrameCallback {
  private run: () => void
  constructor(run: () => void) {
    super()
    this.run = run
  }
  onFrame(_time: number): void { this.run() }
}

interface DepartingTask {
  pixels: image.PixelMap
  x: number
  y: number
  width: number
  height: number
}

interface DownloadExportOption {
  format: string
  label: ResourceStr
}

/**
 * Downloads (下载) bottom tab — plain tab content hosted under Index's shared HDS title bar (no
 * NavDestination wrapper). Mirrors eros_fe's first-level split: Gallery downloads and Archiver
 * downloads are separate retained queues. Gallery tasks show seed preparation and sandbox image
 * download progress here; completed Gallery tasks enter the normal Reader with local file:// images.
 */
@ComponentV2
export struct DownloadQueuePage {
  @Event onScrollerReady?: (scroller: Scroller) => void;
  @Event onDidScroll?: (offset: number, state: ScrollState) => void;
  @Local downloadView: DownloadViewState = connectDownloadView();
  @Local downloadQueue: DownloadQueueState = connectDownloadQueue();
  @Local downloadQueueSignal: DownloadQueueSignalState = connectDownloadQueueSignal();
  @Local readProgress: GalleryReadProgressState = connectGalleryReadProgress();
  @Local private readerTransition: ReaderThumbnailTransitionState = connectReaderThumbnailTransition();
  @Local downloadQueueTick: number = 0;
  @Local galleryTaskGroups: DownloadGalleryTask[][] = [[], [], [], []];
  @Local archiverTaskGroups: DownloadArchiverTask[][] = [[], [], [], []];
  @Local galleryVisibleTaskCount: number = 0;
  @Local archiverVisibleTaskCount: number = 0;
  @Local openingArchiverTag: string = '';
  @Local refreshingGalleryKey: string = '';
  @Local actionMenuKey: string = '';
  @Local exportingKey: string = '';
  @Local private exportLoadingContent: Resource = $r('app.string.download_export_started');
  @Local batchExportSheetShown: boolean = false;
  @Local sortMenuShown: boolean = false;
  @Local selectedKeys: Set<string> = new Set<string>();
  private suppressSelectionClick: string = '';
  private pendingBatchExportFormat: string = '';
  @Local swiperIndex: number = 0;
  @Local galleryDetailBackToTop: GalleryDetailBackToTopState = connectGalleryDetailBackToTop();
  private stack: NavPathStack = connectNavStack().stack;
  private swiperController: SwiperController = new SwiperController();
  private galleryScroller: Scroller = new Scroller();
  private archiverScroller: Scroller = new Scroller();
  private galleryListGlobalY: number = -1
  private archiverListGlobalY: number = -1
  private exportLoadingDialogId: number = -1;
  // Continuous list reorder motion: a survivor of a queue-data change is moved from its old measured
  // window position to the new one; a fresh task fades in at its landing spot. Shared coordinator,
  // so it uses the same stagger/speed profile and settle window as every other gallery list.
  private listReorder: GalleryListReorderState = connectGalleryListReorder();
  // Rolling snapshot of every mounted task row's window position, keyed by the stable action key.
  // Refreshed when scrolling rests and after each reorder, so it is the "before" geometry next time.
  private reorderBaseline: Map<string, ReorderRect> = new Map<string, ReorderRect>();
  // Visible-row order signature of each view, last time the projection was rebuilt. Progress ticks
  // rewrite the projection constantly; only a real order/member change bumps the reorder version.
  private galleryReorderSignature: string = '';
  private archiverReorderSignature: string = '';
  @Local private reorderPopulationVersion: number = 0;
  // Latest scheduled reorder wins: a newer population change supersedes an older pending tick so one
  // data change never plays the same movement twice.
  private reorderSeq: number = 0;
  // True while a group's fold/unfold transaction is animating rows; a queue tick during that window
  // must not start a second (data-change) reorder on top of it.
  private foldTransitioning: boolean = false;

  @Monitor('downloadView.selectionMode')
  private onSelectionModeChanged(): void {
    if (!this.downloadView.selectionMode) {
      this.pendingBatchExportFormat = ''
      this.batchExportSheetShown = false
      this.selectedKeys = new Set<string>()
      this.suppressSelectionClick = ''
      this.publishSelection()
    }
  }

  private visibleSelectionKeys(): string[] {
    const keys: string[] = []
    if (this.downloadView.viewType === DownloadViewType.GALLERY) {
      this.galleryTaskGroups.forEach((group: DownloadGalleryTask[]) => {
        group.forEach((task: DownloadGalleryTask) => { keys.push(this.galleryActionKey(task)) })
      })
    } else {
      this.archiverTaskGroups.forEach((group: DownloadArchiverTask[]) => {
        group.forEach((task: DownloadArchiverTask) => { keys.push(this.archiverActionKey(task)) })
      })
    }
    return keys
  }

  private selectedGalleryTasks(): DownloadGalleryTask[] {
    return this.downloadQueue.galleryTasks.filter((task: DownloadGalleryTask) => this.selectedKeys.has(this.galleryActionKey(task)))
  }

  private selectedArchiverTasks(): DownloadArchiverTask[] {
    return this.downloadQueue.archiverTasks.filter((task: DownloadArchiverTask) => this.selectedKeys.has(this.archiverActionKey(task)))
  }

  private publishSelection(): void {
    const visible: string[] = this.visibleSelectionKeys()
    const kept: string[] = Array.from(this.selectedKeys).filter((key: string) => visible.includes(key))
    if (kept.length !== this.selectedKeys.size) this.selectedKeys = new Set<string>(kept)
    this.downloadView.visibleCount = visible.length
    this.downloadView.selectedCount = this.selectedKeys.size
    this.downloadView.allSelected = visible.length > 0 && kept.length === visible.length
    const galleries: DownloadGalleryTask[] = this.selectedGalleryTasks()
    const archives: DownloadArchiverTask[] = this.selectedArchiverTasks()
    this.downloadView.selectedPausable = galleries.filter((task: DownloadGalleryTask) => this.canPauseTask(task)).length +
      archives.filter((task: DownloadArchiverTask) => this.canPauseArchiverTask(task)).length
    this.downloadView.selectedResumable = galleries.filter((task: DownloadGalleryTask) => this.canResumeTask(task)).length +
      archives.filter((task: DownloadArchiverTask) => this.canResumeArchiverTask(task)).length
    this.downloadView.selectedExportable = galleries.filter((task: DownloadGalleryTask) => this.canReadTask(task)).length +
      archives.filter((task: DownloadArchiverTask) => this.canReadArchiverTask(task)).length
  }

  private beginSelection(key: string = ''): void {
    if (this.downloadView.batchBusy || this.downloadView.selectionMode) return
    this.closeActionMenu()
    this.sortMenuShown = false
    this.selectedKeys = new Set<string>(key.length > 0 ? [key] : [])
    this.downloadView.selectionMode = true
    this.suppressSelectionClick = key
    this.publishSelection()
  }

  private exitSelection(): void {
    this.downloadView.selectionMode = false
    this.selectedKeys = new Set<string>()
    this.suppressSelectionClick = ''
    this.publishSelection()
  }

  private selectAllTasks(): void {
    this.selectedKeys = new Set<string>(this.downloadView.allSelected ? [] : this.visibleSelectionKeys())
    this.publishSelection()
  }

  private setSelected(key: string, selected: boolean): void {
    if (!this.downloadView.selectionMode || this.downloadView.batchBusy || this.selectedKeys.has(key) === selected) return
    const next: Set<string> = new Set<string>(this.selectedKeys)
    if (selected) next.add(key)
    else next.delete(key)
    this.selectedKeys = next
    this.publishSelection()
  }

  private handleSelectionClick(key: string): boolean {
    if (this.suppressSelectionClick === key) {
      this.suppressSelectionClick = ''
      return true
    }
    if (!this.downloadView.selectionMode) return false
    this.setSelected(key, !this.selectedKeys.has(key))
    return true
  }

  private selectionTouch(event: TouchEvent): void {
    if (event.type === TouchType.Down) this.suppressSelectionClick = ''
  }

  private selectionToast(message: string): void {
    this.getUIContext().getPromptAction().showToast({ message: message })
  }

  private batchSummary(key: string, success: number, failed: number): string {
    return AppStrings.get(key).replace('%1$s', `${success}`).replace('%2$s', `${failed}`)
  }

  private resumeSelected(): void {
    const accepted: number = DownloadQueueSettings.resumeGalleryTasks(this.ctx(), this.selectedGalleryTasks()) +
      DownloadQueueSettings.resumeArchiverTasks(this.ctx(), this.selectedArchiverTasks())
    this.publishSelection()
    this.selectionToast(AppStrings.get('download_batch_queued').replace('%s', `${accepted}`))
  }

  private async pauseSelected(): Promise<void> {
    const galleries: DownloadGalleryTask[] = this.selectedGalleryTasks().filter((task: DownloadGalleryTask) => this.canPauseTask(task))
    const archives: DownloadArchiverTask[] = this.selectedArchiverTasks().filter((task: DownloadArchiverTask) => this.canPauseArchiverTask(task))
    this.downloadView.batchBusy = true
    galleries.forEach((task: DownloadGalleryTask) => DownloadQueueSettings.cancelGalleryTaskStart(task.gid, task.token, task.preferOriginal))
    archives.forEach((task: DownloadArchiverTask) => DownloadQueueSettings.cancelArchiverTaskStart(task.tag))
    let success: number = 0
    let failed: number = 0
    try {
      for (const task of galleries) {
        try { if (await DownloadQueueSettings.pauseGalleryDownload(this.ctx(), task.gid, task.token, task.preferOriginal)) success++ }
        catch (error) { failed++; DiagnosticLogger.warn('download', 'batch_pause_failed', (error as Error).message) }
      }
      for (const task of archives) {
        try { if (await DownloadQueueSettings.pauseArchiverDownload(this.ctx(), task.tag)) success++ }
        catch (error) { failed++; DiagnosticLogger.warn('download', 'batch_pause_failed', (error as Error).message) }
      }
    } finally {
      this.downloadView.batchBusy = false
      this.publishSelection()
    }
    this.selectionToast(this.batchSummary('download_batch_paused', success, failed))
  }

  private confirmDeleteSelected(): void {
    const galleries: DownloadGalleryTask[] = this.selectedGalleryTasks().map((task: DownloadGalleryTask) => task.copy())
    const archives: DownloadArchiverTask[] = this.selectedArchiverTasks().map((task: DownloadArchiverTask) => task.copy())
    const total: number = galleries.length + archives.length
    if (total === 0) return
    this.getUIContext().showAlertDialog({
      title: $r('app.string.download_delete_confirm_title'),
      message: AppStrings.get('download_batch_delete_confirm').replace('%s', `${total}`),
      primaryButton: { value: $r('app.string.common_cancel'), action: () => {} },
      secondaryButton: {
        value: $r('app.string.download_delete_confirm_action'), fontColor: Color.Red,
        action: () => { this.deleteSelected(galleries, archives) },
      },
    })
  }

  private async deleteSelected(galleries: DownloadGalleryTask[], archives: DownloadArchiverTask[]): Promise<void> {
    if (this.downloadView.batchBusy) return
    this.downloadView.batchBusy = true
    galleries.forEach((task: DownloadGalleryTask) => DownloadQueueSettings.cancelGalleryTaskStart(task.gid, task.token, task.preferOriginal))
    archives.forEach((task: DownloadArchiverTask) => DownloadQueueSettings.cancelArchiverTaskStart(task.tag))
    const failedKeys: string[] = []
    const total: number = galleries.length + archives.length
    let processed: number = 0
    try {
      for (const task of galleries) {
        this.downloadView.batchProgress = AppStrings.get('download_batch_deleting').replace('%s', `${processed + 1}/${total}`)
        try { await DownloadQueueSettings.removeGallery(this.ctx(), task.gid, task.token, task.preferOriginal) }
        catch (error) { failedKeys.push(this.galleryActionKey(task)); DiagnosticLogger.warn('download', 'batch_delete_failed', (error as Error).message) }
        processed++
      }
      for (const task of archives) {
        this.downloadView.batchProgress = AppStrings.get('download_batch_deleting').replace('%s', `${processed + 1}/${total}`)
        try { await DownloadQueueSettings.removeArchiver(this.ctx(), task.tag) }
        catch (error) { failedKeys.push(this.archiverActionKey(task)); DiagnosticLogger.warn('download', 'batch_delete_failed', (error as Error).message) }
        processed++
      }
    } finally {
      this.downloadView.batchBusy = false
      this.downloadView.batchProgress = ''
      this.selectedKeys = new Set<string>(failedKeys)
      if (failedKeys.length === 0) this.exitSelection()
      else this.publishSelection()
    }
    this.selectionToast(this.batchSummary('download_batch_deleted', total - failedKeys.length, failedKeys.length))
  }

  @Builder
  private TaskSelectionCheckbox(key: string, title: string) {
    Checkbox({ name: key })
      .select(this.selectedKeys.has(key))
      .selectedColor(ThemeConstants.BRAND_PRIMARY)
      .width(24).height(24).margin(0)
      .enabled(!this.downloadView.batchBusy)
      .accessibilityText(title)
      .onChange((selected: boolean) => { this.setSelected(key, selected) })
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  @Builder
  private ExportLoadingDialog() {
    LoadingDialogV2({ content: this.exportLoadingContent })
  }

  private async beginExport(key: string): Promise<boolean> {
    if (this.exportingKey.length > 0) {
      return false
    }
    this.exportingKey = key
    this.exportLoadingContent = $r('app.string.download_export_started')
    const prompt = this.getUIContext().getPromptAction()
    try {
      this.exportLoadingDialogId = await prompt.openCustomDialog({
        builder: () => { this.ExportLoadingDialog() },
        alignment: DialogAlignment.Center,
        autoCancel: false,
        // Only the export operation closes this dialog when its work settles.
        onWillDismiss: (_action: DismissDialogAction) => {},
      })
    } catch (error) {
      DiagnosticLogger.warn('download', 'export_dialog_open_failed', (error as Error).message)
      void prompt.openToast({ message: this.exportLoadingContent }).catch(() => {})
    }
    return true
  }

  private finishExport(): void {
    const id: number = this.exportLoadingDialogId
    this.exportLoadingDialogId = -1
    try {
      if (id >= 0) this.getUIContext().getPromptAction().closeCustomDialog(id)
    } catch (error) {
      DiagnosticLogger.warn('download', 'export_dialog_close_failed', (error as Error).message)
    } finally {
      this.exportingKey = ''
    }
  }

  private async exportSelected(format: string): Promise<void> {
    if (!this.downloadView.selectionMode || this.downloadView.batchBusy || this.exportingKey.length > 0) return
    const galleries: DownloadGalleryTask[] = this.selectedGalleryTasks()
      .filter((task: DownloadGalleryTask) => this.canReadTask(task))
      .map((task: DownloadGalleryTask) => task.copy())
    const archives: DownloadArchiverTask[] = this.selectedArchiverTasks()
      .filter((task: DownloadArchiverTask) => this.canReadArchiverTask(task))
      .map((task: DownloadArchiverTask) => task.copy())
    const count: number = galleries.length + archives.length
    if (count === 0) return
    const skipped: number = this.downloadView.selectedCount - count
    this.downloadView.batchBusy = true
    if (!await this.beginExport(`batch:${format}`)) {
      this.downloadView.batchBusy = false
      return
    }
    let result: DownloadBatchExportResult
    try {
      result = await DownloadExportService.exportBatch(this.ctx(), galleries, archives, format,
        (current: number, total: number) => {
          this.exportLoadingContent = $r('app.string.download_batch_export_progress', `${current}`, `${total}`)
        })
    } catch (error) {
      DiagnosticLogger.warn('download', 'batch_export_failed', (error as Error).message)
      this.selectionToast(this.exportFailureMessage(error as Error))
      return
    } finally {
      this.finishExport()
      this.downloadView.batchBusy = false
      this.publishSelection()
    }
    const summary: string = this.batchSummary('download_batch_export_result', result.files.length, result.failed)
      .replace('%3$s', `${skipped}`)
    try {
      this.selectionToast(summary)
      await ShareUtil.shareFiles(this.ctx(), result.files)
    } catch (error) {
      DiagnosticLogger.warn('download', 'batch_export_share_failed', (error as Error).message)
      this.selectionToast(AppStrings.get('download_batch_export_saved'))
    }
  }

  private exportFailureMessage(error: Error): string {
    const base: string = AppStrings.get('download_export_failed')
    return error.message.length > 0 ? `${base}: ${error.message}` : base
  }

  private projectionTimer: number = -1
  private removalOrigin?: Map<string, ReorderRect>
  private removalKey: string = ''

  private captureRemoval(key: string): void {
    this.removalKey = key
    this.removalOrigin = this.measureVisibleTasks(this.downloadView.viewType)
  }

  // R84: ArkUI rejects flushUIUpdates in @Monitor. Keep the old rows mounted
  // until capture, publish and destination measurement can run together.
  private scheduleProjection(): void {
    if (this.projectionTimer !== -1) return
    this.projectionTimer = setTimeout(() => {
      this.projectionTimer = -1
      this.rebuildTaskProjection()
    }, 0)
  }

  @Monitor('downloadQueueSignal.version')
  private onDownloadQueueChanged(): void {
    this.scheduleProjection()
    this.downloadQueueTick = this.downloadQueueTick + 1
  }

  @Monitor('downloadView.searchText', 'downloadView.sortMode')
  private onDownloadViewFilterChanged(): void {
    this.scheduleProjection()
  }

  aboutToAppear(): void {
    this.swiperIndex = this.selectedIndex()
    this.rebuildTaskProjection()
    this.notifyActiveScroller()
  }

  @Monitor('downloadView.viewType')
  private onDownloadViewTypeChanged(): void {
    this.removalOrigin = undefined
    this.releaseDeparture()
    // Switching between gallery/archiver is a swipe, not a data change: the new view's measured
    // geometry becomes its baseline once the swipe has settled; no reorder is started for the switch.
    this.reorderSeq = this.reorderSeq + 1
    const token: number = this.reorderSeq
    this.reorderBaseline = new Map<string, ReorderRect>()
    setTimeout(() => {
      if (token === this.reorderSeq) {
        this.refreshReorderBaseline()
      }
    }, ThemeConstants.ANIM_DURATION + 80)
    this.exitSelection()
    this.publishSelection()
    const target: number = this.selectedIndex()
    if (target === this.swiperIndex) {
      this.notifyActiveScroller()
      this.syncPinnedTaskGroup(this.downloadView.viewType)
      return
    }
    this.swiperController.changeIndex(target, true)
  }

  private selectedIndex(): number {
    return this.downloadView.viewType === DownloadViewType.ARCHIVER ? 1 : 0
  }

  private viewTypeForIndex(index: number): string {
    return index === 1 ? DownloadViewType.ARCHIVER : DownloadViewType.GALLERY
  }

  private activeScroller(): Scroller {
    return this.downloadView.viewType === DownloadViewType.ARCHIVER
      ? this.archiverScroller
      : this.galleryScroller
  }

  private notifyActiveScroller(): void {
    if (this.onScrollerReady) {
      this.onScrollerReady(this.activeScroller())
    }
  }

  private onSwiperChanged(index: number): void {
    this.swiperIndex = index
    const next: string = this.viewTypeForIndex(index)
    if (this.downloadView.viewType !== next) {
      this.downloadView.viewType = next
      DiagnosticLogger.info('download', 'download_type_swipe', `type=${next}`)
    }
    this.notifyActiveScroller()
    this.syncPinnedTaskGroup(this.downloadView.viewType)
  }

  @Local private departing: DepartingTask[] = []
  @Local private departureOpacity: number = 1
  @Local private emptyOpacity: number = 1
  private departureSerial: number = 0

  private releaseDeparture(): void {
    this.departureSerial++
    const old = this.departing
    this.departing = []
    this.emptyOpacity = 1
    this.departureOpacity = 1
    old.forEach((item: DepartingTask): void => { item.pixels.release().catch(() => {}) })
  }

  aboutToDisappear(): void {
    this.removalOrigin = undefined
    if (this.projectionTimer !== -1) clearTimeout(this.projectionTimer)
    this.projectionTimer = -1
    this.releaseDeparture()
  }

  // The model has already committed the removal. Keep only the old painted
  // rows, under the live list, never a second interactive task or a file URL.
  private retainDepartures(view: string, prior: string[], next: string[]): void {
    if (connectMotionSettings().layoutMotion === 'off') return
    const ui = this.getUIContext()
    const layers: DepartingTask[] = []
    const keep = new Set<string>(next)
    for (const key of prior) {
      if (keep.has(key)) continue
      try {
        const id = this.reorderItemId(view, key)
        const root = ui.getComponentUtils().getRectangleById('nexte-download-queue-root')
        const row = ui.getComponentUtils().getRectangleById(id)
        const y = row.windowOffset.y - root.windowOffset.y
        if (row.size.width <= 0 || row.size.height <= 0 || y + row.size.height <= 0 || y >= root.size.height) continue
        const pixels = ui.getComponentSnapshot().getSync(id, { waitUntilRenderFinished: true })
        layers.push({ pixels, x: ui.px2vp(row.windowOffset.x - root.windowOffset.x),
          y: ui.px2vp(y), width: ui.px2vp(row.size.width), height: ui.px2vp(row.size.height) })
      } catch (_) {
        // Virtualized rows outside the laid-out window have no surface.
      }
    }
    this.releaseDeparture()
    if (!layers.length) return
    const serial = this.departureSerial
    this.departing = layers
    if (!next.length) this.emptyOpacity = 0
    ui.postFrameCallback(new DownloadReorderFrame((): void => {
      if (serial !== this.departureSerial) return
      ui.animateTo({ duration: appMotion().duration(90), curve: Curve.EaseOut,
        onFinish: (): void => {
          if (serial === this.departureSerial) this.releaseDeparture()
        } }, (): void => {
        this.departureOpacity = 0
        this.emptyOpacity = 1
      })
    }))
  }

  private rebuildTaskProjection(): void {
    const projection: DownloadQueueTaskProjection = DownloadQueueTaskProjection.build(
      this.downloadQueue.galleryTasks,
      this.downloadQueue.archiverTasks,
      this.downloadView.searchText,
      this.downloadView.sortMode,
    )
    const view = this.downloadView.viewType
    const prior = !this.foldTransitioning && isDownloadQueuePageActive() &&
      connectMotionSettings().layoutMotion !== 'off' ? this.visibleReorderKeys(view) : []
    const next = this.visibleReorderKeys(view, projection)
    const changed = prior.length > 0 && (next.length !== prior.length ||
      prior.some((key: string, index: number): boolean => key !== next[index]))
    const before = changed ? this.measureVisibleTasks(view) : new Map<string, ReorderRect>()
    // The storage layer may have invalidated a row before notifying us.
    // Keep the pre-delete geometry for that removal only; a later scroll wins.
    if (changed && this.removalOrigin) {
      if (prior.includes(this.removalKey) && !next.includes(this.removalKey)) {
        this.removalOrigin.forEach((rect: ReorderRect, key: string) => {
          if (!before.has(key)) before.set(key, rect)
        })
      }
      this.removalOrigin = undefined
    }
    if (before.size) this.retainDepartures(view, prior, next)
    const publish = (): void => {
      this.galleryTaskGroups = projection.galleryGroups
      this.archiverTaskGroups = projection.archiverGroups
      this.galleryVisibleTaskCount = projection.galleryVisibleCount
      this.archiverVisibleTaskCount = projection.archiverVisibleCount
    }
    // Folded groups and headers invalidate flat slot estimates.
    if (before.size && next.length) {
      // A V2 flush alone may still report the old native ListItemGroup
      // positions (R85). Commit layout before sampling the destination,
      // then commit the inverse offset before the first painted frame.
      this.getUIContext().animateTo({ duration: 0 }, (): void => {
        UIUtils.applySync(publish)
        UIUtils.flushUIUpdates()
      })
    } else {
      publish()
    }
    this.publishSelection()
    this.syncPinnedTaskGroup(view)
    let staged = false
    if (before.size && next.length) {
      this.getUIContext().animateTo({ duration: 0 }, (): void => {
        staged = this.stageProjection(next, before, view)
      })
    }
    if (before.size && (!next.length || staged)) {
      this.syncReorderSignatures()
    } else {
      this.observeReorderPopulation()
    }
  }

  private stageProjection(keys: string[], before: Map<string, ReorderRect>, view: string): boolean {
    const after = this.measureVisibleTasks(view)
    if (!after.size) return false
    const ui = this.getUIContext()
    this.reorderSeq++
    const token = this.reorderSeq
    let start: () => void = (): void => {}
    const ranks = this.taskRanks(keys)
    start = this.listReorder.prepare(ui, before, after, (key: string): number => ranks.get(key) ?? 0,
      undefined, (cancel: () => void): () => void => {
        let queued = false
        return (): void => {
          if (queued) return
          queued = true
          ui.postFrameCallback(new DownloadReorderFrame((): void => {
            if (token === this.reorderSeq && this.downloadView.viewType === view &&
              !this.foldTransitioning && isDownloadQueuePageActive()) start()
            else cancel()
          }))
        }
      })
    this.reorderBaseline = after
    return true
  }

  // Keep the inline header through the last task's exit. Surviving
  // headers move with the first row, without adding a stagger step.
  private headerKey(view: string, group: number): string {
    return `header:${view}:${group}`
  }

  private taskRanks(keys: string[]): Map<string, number> {
    const ranks = new Map<string, number>()
    let rank = 0
    for (const key of keys) {
      ranks.set(key, rank)
      if (!key.startsWith('header:')) rank++
    }
    return ranks
  }

  private visibleReorderKeys(viewType: string, projection?: DownloadQueueTaskProjection): string[] {
    const gallery = projection ? projection.galleryGroups : this.galleryTaskGroups
    const archive = projection ? projection.archiverGroups : this.archiverTaskGroups
    const keys: string[] = []
    if (viewType === DownloadViewType.ARCHIVER) {
      for (let group: number = 0; group < archive.length; group++) {
        if (archive[group].length > 0) keys.push(this.headerKey(viewType, group))
        if (this.downloadView.groupFolded(viewType, group)) {
          continue
        }
        archive[group].forEach((task: DownloadArchiverTask) => {
          keys.push(this.archiverActionKey(task))
        })
      }
      return keys
    }
    for (let group: number = 0; group < gallery.length; group++) {
      if (gallery[group].length > 0) keys.push(this.headerKey(viewType, group))
      if (this.downloadView.groupFolded(viewType, group)) {
        continue
      }
      gallery[group].forEach((task: DownloadGalleryTask) => {
        keys.push(this.galleryActionKey(task))
      })
    }
    return keys
  }

  // A projection rebuild happens on every queue tick (progress included). Only an actual visible
  // order/member change bumps the reorder version; progress, sort-free rebuilds and identical
  // projections leave the rows untouched so they never replay an entrance.
  private observeReorderPopulation(): void {
    const gallerySig: string = this.visibleReorderKeys(DownloadViewType.GALLERY).join('|')
    const archiverSig: string = this.visibleReorderKeys(DownloadViewType.ARCHIVER).join('|')
    const changed: boolean =
      gallerySig !== this.galleryReorderSignature || archiverSig !== this.archiverReorderSignature
    this.galleryReorderSignature = gallerySig
    this.archiverReorderSignature = archiverSig
    // While a fold/unfold animation is moving rows, a tick must not start its own reorder: the
    // signature is simply brought up to date and the settle handler re-baselines.
    if (changed && !this.foldTransitioning) {
      this.reorderPopulationVersion = this.reorderPopulationVersion + 1
    }
  }

  // Re-read the visible-order signatures without animating; used after the fold animation settles so
  // a later queue tick does not treat the fold as a population change.
  private syncReorderSignatures(): void {
    this.galleryReorderSignature = this.visibleReorderKeys(DownloadViewType.GALLERY).join('|')
    this.archiverReorderSignature = this.visibleReorderKeys(DownloadViewType.ARCHIVER).join('|')
  }

  private reorderItemId(viewType: string, key: string): string {
    return `download-${viewType}-reorder-${key}`
  }

  private measureVisibleTasks(viewType: string): Map<string, ReorderRect> {
    const out: Map<string, ReorderRect> = new Map<string, ReorderRect>()
    const keys: string[] = this.visibleReorderKeys(viewType)
    const ui: UIContext = this.getUIContext()
    for (let i: number = 0; i < keys.length; i++) {
      const key: string = keys[i]
      try {
        const info = ui.getComponentUtils().getRectangleById(this.reorderItemId(viewType, key))
        const width: number = ui.px2vp(info.size.width)
        const height: number = ui.px2vp(info.size.height)
        if (width <= 0 || height <= 0) {
          continue
        }
        out.set(key, {
          x: ui.px2vp(info.windowOffset.x),
          y: ui.px2vp(info.windowOffset.y),
        })
      } catch (_error) {
        // Not mounted (virtualized off-screen / folded). Skip; it has no measurable origin.
      }
    }
    return out
  }

  private refreshReorderBaseline(): void {
    if (!isDownloadQueuePageActive()) {
      return
    }
    const viewType: string = this.downloadView.viewType
    this.reorderBaseline = this.measureVisibleTasks(viewType)
  }

  // Compare the geometry stored before the data change with the freshly laid-out geometry: survivors
  // spring from their old spot to the new one, fresh tasks fade in at their landing spot. Deferred
  // one tick so the new layout has been measured. A first population (no baseline) fades nothing in.
  private scheduleReorder(): void {
    const before: Map<string, ReorderRect> = this.reorderBaseline
    this.reorderSeq = this.reorderSeq + 1
    const seq: number = this.reorderSeq
    setTimeout(() => {
      if (seq !== this.reorderSeq) {
        return
      }
      if (this.foldTransitioning) {
        return
      }
      if (!isDownloadQueuePageActive()) {
        return
      }
      const viewType: string = this.downloadView.viewType
      const after: Map<string, ReorderRect> = this.measureVisibleTasks(viewType)
      if (before.size > 0 && after.size > 0) {
        const order = this.taskRanks(this.visibleReorderKeys(viewType))
        const rankOf = (key: string): number => {
          const r: number | undefined = order.get(key)
          return r === undefined ? 0 : r
        }
        this.listReorder.apply(this.getUIContext(), before, after, rankOf)
      }
      this.reorderBaseline = after
    }, 0)
  }

  @Monitor('reorderPopulationVersion')
  private onReorderPopulationChanged(): void {
    this.scheduleReorder()
  }

  private visibleGroupIds(viewType: string): number[] {
    const groups: number[] = []
    for (let group: number = 0; group < 4; group++) {
      if (this.groupVisibleCount(group, viewType) > 0) {
        groups.push(group)
      }
    }
    return groups
  }

  private onQueueDidScroll(viewType: string, _offset: number, state: ScrollState): void {
    this.syncPinnedTaskGroup(viewType)
    // Refresh the "before" geometry once the active queue rests, so the next data change measures
    // from current window positions. Idle only; never per-frame work.
    if (state === ScrollState.Idle && viewType === this.downloadView.viewType) {
      this.refreshReorderBaseline()
    }
  }

  private onQueueListArea(viewType: string, area: Area): void {
    if (viewType === DownloadViewType.ARCHIVER) {
      this.archiverListGlobalY = area.globalPosition.y as number
    } else {
      this.galleryListGlobalY = area.globalPosition.y as number
    }
    this.syncPinnedTaskGroup(viewType)
  }

  @Monitor('downloadView.hdsSelectorBottomY')
  private onPinnedTaskSurfaceChanged(): void {
    this.syncPinnedTaskGroup(this.downloadView.viewType)
  }

  private taskGroupListIndex(group: number, viewType: string): number {
    // SecondaryListScaffold contributes index 0 and QueuePage contributes its selector reserve at
    // index 1. Every visible task status is then one ListItemGroup.
    let listIndex: number = 2
    for (let candidate: number = 0; candidate < 4; candidate++) {
      if (this.groupVisibleCount(candidate, viewType) <= 0) {
        continue
      }
      if (candidate === group) {
        return listIndex
      }
      listIndex++
    }
    return -1
  }

  private syncPinnedTaskGroup(viewType: string): void {
    if (viewType !== this.downloadView.viewType) {
      return
    }
    const groupIds: number[] = this.visibleGroupIds(viewType)
    const listGlobalY: number = viewType === DownloadViewType.ARCHIVER
      ? this.archiverListGlobalY
      : this.galleryListGlobalY
    const pinSurfaceTopY: number = this.downloadView.hdsSelectorBottomY
    if (pinSurfaceTopY < 0 || listGlobalY < 0) {
      this.downloadView.pinnedGroupVisible = false
      this.downloadView.pinnedGroup = -1
      return
    }
    const pinSurfaceYInList: number = pinSurfaceTopY - listGlobalY
    const scroller: Scroller = viewType === DownloadViewType.ARCHIVER
      ? this.archiverScroller
      : this.galleryScroller
    let pinnedGroup: number = -1
    let pinnedHeaderY: number = -Infinity
    for (let index: number = 0; index < groupIds.length; index++) {
      const group: number = groupIds[index]
      const listIndex: number = this.taskGroupListIndex(group, viewType)
      const groupRect = listIndex >= 0 ? scroller.getItemRect(listIndex) : undefined
      if (
        groupRect !== undefined &&
        groupRect.height > 0 &&
        groupRect.y < pinSurfaceYInList &&
        groupRect.y > pinnedHeaderY
      ) {
        pinnedGroup = group
        pinnedHeaderY = groupRect.y
      }
    }
    if (pinnedGroup < 0) {
      this.downloadView.pinnedGroupVisible = false
      this.downloadView.pinnedGroup = -1
      return
    }
    this.downloadView.pinnedGroup = pinnedGroup
    this.downloadView.pinnedGroupVisible = true
  }

  @Monitor('downloadView.cmdSeq')
  private onDownloadViewCommand(): void {
    if (this.downloadView.batchBusy) return
    if (this.downloadView.cmdKind === 'select') this.beginSelection()
    if (this.downloadView.cmdKind === 'cancelSelection') this.exitSelection()
    if (this.downloadView.cmdKind === 'selectAll') this.selectAllTasks()
    if (this.downloadView.cmdKind === 'pauseSelected') this.pauseSelected()
    if (this.downloadView.cmdKind === 'resumeSelected') this.resumeSelected()
    if (this.downloadView.cmdKind === 'deleteSelected') this.confirmDeleteSelected()
    if (this.downloadView.cmdKind === 'exportSelected' &&
      this.downloadView.selectionMode && this.downloadView.selectedExportable > 0 && this.exportingKey.length === 0) {
      this.batchExportSheetShown = true
    }
    if (this.downloadView.cmdKind === 'openSortMenu') {
      this.sortMenuShown = true
    }
  }

  private selectedEmptyText(viewType: string): Resource {
    return viewType === DownloadViewType.ARCHIVER
      ? $r('app.string.download_archiver_empty')
      : $r('app.string.download_gallery_empty')
  }

  private selectedNextStep(viewType: string): Resource {
    return viewType === DownloadViewType.ARCHIVER
      ? $r('app.string.download_archiver_next_step')
      : $r('app.string.download_gallery_next_step')
  }

  private shouldShowEmptyNextStep(viewType: string): boolean {
    return !this.hasActiveSearch() || this.visibleTaskCount(viewType) > 0 || this.taskCount(viewType) === 0
  }

  private hasActiveSearch(): boolean {
    return this.normalizedSearchText().length > 0
  }

  private taskCount(viewType: string): number {
    return viewType === DownloadViewType.ARCHIVER
      ? this.downloadQueue.archiverTasks.length
      : this.downloadQueue.galleryTasks.length
  }

  private visibleTaskCount(viewType: string): number {
    return viewType === DownloadViewType.ARCHIVER
      ? this.archiverVisibleTaskCount
      : this.galleryVisibleTaskCount
  }

  private selectedEmptyMessage(viewType: string): Resource {
    if (this.taskCount(viewType) > 0 && this.hasActiveSearch() && this.visibleTaskCount(viewType) === 0) {
      return $r('app.string.download_search_empty')
    }
    return this.selectedEmptyText(viewType)
  }

  private taskStatusText(status: string, downloadedFiles: number, pageCount: number): string {
    return this.statusText(this.effectiveGalleryStatus(status, downloadedFiles, pageCount))
  }

  private statusText(status: string): string {
    if (status === DownloadGalleryTaskStatus.PREPARING) {
      return AppStrings.get('download_status_preparing')
    }
    if (status === DownloadGalleryTaskStatus.READY) {
      return AppStrings.get('download_status_ready')
    }
    if (status === DownloadGalleryTaskStatus.DOWNLOADING) {
      return AppStrings.get('download_status_downloading')
    }
    if (status === DownloadGalleryTaskStatus.PAUSED) {
      return AppStrings.get('download_status_paused')
    }
    if (status === DownloadGalleryTaskStatus.PARTIAL) {
      return AppStrings.get('download_status_partial')
    }
    if (status === DownloadGalleryTaskStatus.COMPLETE) {
      return AppStrings.get('download_status_complete')
    }
    if (status === DownloadGalleryTaskStatus.ERROR) {
      return AppStrings.get('download_status_error')
    }
    return AppStrings.get('download_status_queued')
  }

  private taskMetaText(task: DownloadGalleryTask): string {
    const parts: string[] = []
    if (task.pageCountText().length > 0) {
      parts.push(task.pageCountText())
    }
    if (task.category.length > 0) {
      parts.push(task.category)
    }
    return parts.join(' · ')
  }

  private archiverMetaText(task: DownloadArchiverTask): string {
    const parts: string[] = []
    const bytes: string = this.byteSizeText(Math.max(task.bytesTotal, task.bytesWritten))
    if (bytes.length > 0) {
      parts.push(bytes)
    }
    return parts.join(' · ')
  }

  private galleryQualityLabel(task: DownloadGalleryTask): string {
    return task.preferOriginal ? AppStrings.get('download_use_original_image') : ''
  }

  private archiverKindText(task: DownloadArchiverTask): string {
    const resolution: string = task.resolution.toLowerCase()
    if (task.dltype === 'org' || resolution.includes('original')) {
      return AppStrings.get('download_use_original_image')
    }
    if (task.dltype === 'res' || resolution.includes('resample')) {
      return AppStrings.get('download_use_regular_short')
    }
    if (task.resolution.length > 0) {
      return task.resolution
    }
    return task.dltype
  }

  private addedTimeText(value: number): string {
    const formatted: string = this.formatTimestamp(value)
    return formatted.length > 0 ? AppStrings.get('download_added_on').replace('%s', formatted) : ''
  }

  private formatTimestamp(value: number): string {
    if (value <= 0) {
      return ''
    }
    const d: Date = new Date(value)
    return `${d.getFullYear()}-${this.pad2(d.getMonth() + 1)}-${this.pad2(d.getDate())} ${this.pad2(d.getHours())}:${this.pad2(d.getMinutes())}`
  }

  private pad2(value: number): string {
    return value.toString().padStart(2, '0')
  }

  private byteSizeText(bytes: number): string {
    if (bytes <= 0) {
      return ''
    }
    if (bytes >= 1073741824) {
      return `${Math.round(bytes / 107374182.4) / 10} GB`
    }
    if (bytes >= 1048576) {
      return `${Math.round(bytes / 104857.6) / 10} MB`
    }
    if (bytes >= 1024) {
      return `${Math.round(bytes / 102.4) / 10} KB`
    }
    return `${Math.floor(bytes)} B`
  }

  private taskProgressLabel(
    status: string,
    downloadedFiles: number,
    seededFiles: number,
    pageCount: number,
    prepareError: string,
  ): string {
    if (this.downloadQueue.revision < 0) {
      return ''
    }
    if (this.downloadQueueTick < 0) {
      return ''
    }
    const parts: string[] = []
    const total: number = Math.max(pageCount, downloadedFiles, seededFiles)
    const effectiveStatus: string = this.effectiveGalleryStatus(status, downloadedFiles, total)
    if (effectiveStatus === DownloadGalleryTaskStatus.COMPLETE) {
      return this.statusText(effectiveStatus)
    }
    const downloadProgress: string = this.progressText(downloadedFiles, total)
    const seedProgress: string = this.progressText(seededFiles, total)
    if (status === DownloadGalleryTaskStatus.ERROR) {
      if (downloadProgress.length > 0) {
        parts.push(this.statusText(effectiveStatus))
        parts.push(AppStrings.get('download_file_progress').replace('%s', downloadProgress))
        if (prepareError.length > 0) {
          parts.push(prepareError)
        }
        return parts.join(' · ')
      }
      if (seedProgress.length > 0) {
        parts.push(this.statusText(effectiveStatus))
        parts.push(AppStrings.get('download_seed_progress').replace('%s', seedProgress))
        if (prepareError.length > 0) {
          parts.push(prepareError)
        }
        return parts.join(' · ')
      }
      if (prepareError.length > 0) {
        return `${this.statusText(effectiveStatus)} · ${prepareError}`
      }
      return this.statusText(effectiveStatus)
    }
    if (downloadProgress.length > 0) {
      parts.push(this.statusText(effectiveStatus))
      parts.push(AppStrings.get('download_file_progress').replace('%s', downloadProgress))
      return parts.join(' · ')
    }
    if (seedProgress.length > 0) {
      if (effectiveStatus === DownloadGalleryTaskStatus.PREPARING || effectiveStatus === DownloadGalleryTaskStatus.READY) {
        parts.push(this.statusText(effectiveStatus))
      }
      parts.push(AppStrings.get('download_seed_progress').replace('%s', seedProgress))
      return parts.join(' · ')
    }
    return this.statusText(effectiveStatus)
  }

  private progressText(count: number, pageCount: number): string {
    if (count <= 0) {
      return ''
    }
    if (pageCount > 0) {
      return `${count}/${pageCount}`
    }
    return `${count}`
  }

  private activeDownloadRatio(activeBytesWritten: number, activeBytesTotal: number): number {
    if (activeBytesWritten <= 0 || activeBytesTotal <= 0) {
      return 0
    }
    return Math.max(0, Math.min(1, activeBytesWritten / activeBytesTotal))
  }

  private progressValue(ratio: number): number {
    return Math.max(0, Math.min(100, ratio * 100))
  }

  private taskProgressRatio(
    status: string,
    downloadedFiles: number,
    seededFiles: number,
    pageCount: number,
    activeBytesWritten: number,
    activeBytesTotal: number,
  ): number {
    if (this.downloadQueue.revision < 0) {
      return 0
    }
    if (this.downloadQueueTick < 0) {
      return 0
    }
    const total: number = Math.max(pageCount, downloadedFiles, seededFiles)
    const effectiveStatus: string = this.effectiveGalleryStatus(status, downloadedFiles, total)
    if (effectiveStatus === DownloadGalleryTaskStatus.COMPLETE) {
      return 1
    }
    if (total <= 0) {
      return 0
    }
    const active: number = this.activeDownloadRatio(activeBytesWritten, activeBytesTotal)
    if (downloadedFiles > 0 || active > 0) {
      return Math.max(0, Math.min(1, (downloadedFiles + active) / total))
    }
    if (seededFiles > 0) {
      return Math.max(0, Math.min(1, seededFiles / total))
    }
    return 0
  }

  private async removeTask(task: DownloadGalleryTask): Promise<void> {
    this.captureRemoval(this.galleryActionKey(task))
    try {
      await DownloadQueueSettings.removeGallery(this.ctx(), task.gid, task.token, task.preferOriginal)
    } catch (error) {
      this.removalOrigin = undefined
      DiagnosticLogger.warn(
        'download',
        'download_gallery_remove_failed',
        `gid=${task.gid} quality=${task.preferOriginal ? 'original' : 'resample'} error=${(error as Error).message}`,
      )
      this.getUIContext().getPromptAction().openToast({ message: $r('app.string.download_delete_failed') })
        .catch((_toastError: Error) => {})
    }
  }

  private async removeArchiverTask(task: DownloadArchiverTask): Promise<void> {
    this.captureRemoval(this.archiverActionKey(task))
    try {
      await DownloadQueueSettings.removeArchiver(this.ctx(), task.tag)
    } catch (error) {
      this.removalOrigin = undefined
      DiagnosticLogger.warn(
        'download',
        'download_archiver_remove_failed',
        `gid=${task.gid} tagHash=${DiagnosticLogger.ownerHash(task.tag)} error=${(error as Error).message}`,
      )
      this.getUIContext().getPromptAction().openToast({ message: $r('app.string.download_delete_failed') })
        .catch((_toastError: Error) => {})
    }
  }

  private async resumeTask(task: DownloadGalleryTask): Promise<void> {
    DownloadQueueSettings.resumeGalleryTasks(this.ctx(), [task])
  }

  private async pauseTask(task: DownloadGalleryTask): Promise<void> {
    await DownloadQueueSettings.pauseGalleryDownload(this.ctx(), task.gid, task.token, task.preferOriginal)
  }

  private taskKey(task: DownloadGalleryTask): string {
    return `${task.gid}:${task.token}:${task.preferOriginal ? 'original' : 'resample'}`
  }

  private safeForEachKeyPart(value: string): string {
    return value.replace(/[^A-Za-z0-9_]/g, '_')
  }

  private galleryRenderKey(task: DownloadGalleryTask): string {
    return `gallery_${this.safeForEachKeyPart(this.taskKey(task))}`
  }

  private archiverRenderKey(task: DownloadArchiverTask): string {
    return `archiver_${this.safeForEachKeyPart(task.tag)}`
  }

  private galleryActionKey(task: DownloadGalleryTask): string {
    return `gallery:${this.taskKey(task)}`
  }

  private archiverActionKey(task: DownloadArchiverTask): string {
    return `archiver:${task.tag}`
  }

  private galleryTasksForGroup(group: number): DownloadGalleryTask[] {
    return group >= 0 && group < this.galleryTaskGroups.length ? this.galleryTaskGroups[group] : []
  }

  private archiverTasksForGroup(group: number): DownloadArchiverTask[] {
    return group >= 0 && group < this.archiverTaskGroups.length ? this.archiverTaskGroups[group] : []
  }

  private normalizedSearchText(): string {
    return this.downloadView.searchText.trim().toLowerCase()
  }

  private closeActionMenu(): void {
    this.actionMenuKey = ''
  }

  private activeGalleryTask(): DownloadGalleryTask | undefined {
    if (!this.actionMenuKey.startsWith('gallery:')) {
      return undefined
    }
    const key: string = this.actionMenuKey.substring('gallery:'.length)
    for (let i: number = 0; i < this.downloadQueue.galleryTasks.length; i++) {
      const task: DownloadGalleryTask = this.downloadQueue.galleryTasks[i]
      if (this.taskKey(task) === key) {
        return task
      }
    }
    return undefined
  }

  private activeArchiverTask(): DownloadArchiverTask | undefined {
    if (!this.actionMenuKey.startsWith('archiver:')) {
      return undefined
    }
    const tag: string = this.actionMenuKey.substring('archiver:'.length)
    for (let i: number = 0; i < this.downloadQueue.archiverTasks.length; i++) {
      const task: DownloadArchiverTask = this.downloadQueue.archiverTasks[i]
      if (task.tag === tag) {
        return task
      }
    }
    return undefined
  }

  private activeGalleryCanRefresh(): boolean {
    const task: DownloadGalleryTask | undefined = this.activeGalleryTask()
    return task !== undefined && this.canRefreshTask(task)
  }

  private refreshActiveGalleryTask(): void {
    const task: DownloadGalleryTask | undefined = this.activeGalleryTask()
    this.closeActionMenu()
    if (task !== undefined) {
      this.refreshTask(task)
    }
  }

  private removeActiveGalleryTask(): void {
    const task: DownloadGalleryTask | undefined = this.activeGalleryTask()
    this.closeActionMenu()
    if (task !== undefined) {
      this.confirmDeleteGalleryTask(task)
    }
  }

  private removeActiveArchiverTask(): void {
    const task: DownloadArchiverTask | undefined = this.activeArchiverTask()
    this.closeActionMenu()
    if (task !== undefined) {
      this.confirmDeleteArchiverTask(task)
    }
  }

  private confirmDeleteGalleryTask(task: DownloadGalleryTask): void {
    this.getUIContext().showAlertDialog({
      title: $r('app.string.download_delete_confirm_title'),
      message: $r('app.string.download_delete_confirm_message'),
      primaryButton: {
        value: $r('app.string.common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: $r('app.string.download_delete_confirm_action'),
        fontColor: Color.Red,
        action: () => {
          this.removeTask(task)
        },
      },
    })
  }

  private confirmDeleteArchiverTask(task: DownloadArchiverTask): void {
    this.getUIContext().showAlertDialog({
      title: $r('app.string.download_delete_confirm_title'),
      message: $r('app.string.download_delete_confirm_message'),
      primaryButton: {
        value: $r('app.string.common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: $r('app.string.download_delete_confirm_action'),
        fontColor: Color.Red,
        action: () => {
          this.removeArchiverTask(task)
        },
      },
    })
  }

  private activeArchiverCanSwitchToBot(): boolean {
    const task: DownloadArchiverTask | undefined = this.activeArchiverTask()
    if (task === undefined || !DownloadSettings.archiveBotReady()) {
      return false
    }
    if (task.parseSource === DownloadArchiverParseSource.BOT ||
      task.status === DownloadGalleryTaskStatus.COMPLETE ||
      task.status === DownloadGalleryTaskStatus.DOWNLOADING) {
      return false
    }
    const resolution: string = task.resolution.toLowerCase()
    return task.dltype === 'org' || resolution.includes('original')
  }

  private activeGalleryCanExport(): boolean {
    const task: DownloadGalleryTask | undefined = this.activeGalleryTask()
    return task !== undefined && this.canReadTask(task)
  }

  private activeArchiverCanExport(): boolean {
    const task: DownloadArchiverTask | undefined = this.activeArchiverTask()
    return task !== undefined && this.canReadArchiverTask(task)
  }

  private async exportActiveGalleryTask(format: string): Promise<void> {
    const task: DownloadGalleryTask | undefined = this.activeGalleryTask()
    this.closeActionMenu()
    if (task === undefined || !this.canReadTask(task)) {
      return
    }
    if (!await this.beginExport(`gallery:${task.gid}:${format}`)) {
      return
    }
    let file: DownloadExportFile | null = null
    try {
      file = await DownloadExportService.exportGallery(this.ctx(), task, format)
      DiagnosticLogger.info(
        'download',
        'download_export_gallery',
        `gid=${task.gid} format=${format} pathHash=${DiagnosticLogger.ownerHash(file.filePath)}`,
      )
    } catch (error) {
      DiagnosticLogger.warn(
        'download',
        'download_export_gallery_failed',
        `gid=${task.gid} format=${format} error=${(error as Error).message}`,
      )
      this.getUIContext().getPromptAction().openToast({ message: this.exportFailureMessage(error as Error) })
        .catch((_toastError: Error) => {})
    } finally {
      this.finishExport()
    }
    if (file !== null) {
      ShareUtil.shareFile(this.ctx(), file.fileName, file.filePath, file.fileName)
        .catch((shareError: Error) => {
          DiagnosticLogger.warn(
            'download',
            'download_export_share_failed',
            `gid=${task.gid} format=${format} error=${shareError.message}`,
          )
        })
    }
  }

  private async exportActiveArchiverTask(format: string): Promise<void> {
    const task: DownloadArchiverTask | undefined = this.activeArchiverTask()
    this.closeActionMenu()
    if (task === undefined || !this.canReadArchiverTask(task)) {
      return
    }
    if (!await this.beginExport(`archiver:${task.tag}:${format}`)) {
      return
    }
    let file: DownloadExportFile | null = null
    try {
      file = await DownloadExportService.exportArchiver(this.ctx(), task, format)
      DiagnosticLogger.info(
        'download',
        'download_export_archiver_images',
        `gid=${task.gid} tagHash=${DiagnosticLogger.ownerHash(task.tag)} format=${format} pathHash=${DiagnosticLogger.ownerHash(file.filePath)}`,
      )
    } catch (error) {
      DiagnosticLogger.warn(
        'download',
        'download_export_archiver_images_failed',
        `gid=${task.gid} tagHash=${DiagnosticLogger.ownerHash(task.tag)} format=${format} error=${(error as Error).message}`,
      )
      this.getUIContext().getPromptAction().openToast({ message: this.exportFailureMessage(error as Error) })
        .catch((_toastError: Error) => {})
    } finally {
      this.finishExport()
    }
    if (file !== null) {
      ShareUtil.shareFile(this.ctx(), file.fileName, file.filePath, file.fileName)
        .catch((shareError: Error) => {
          DiagnosticLogger.warn(
            'download',
            'download_export_share_failed',
            `gid=${task.gid} tagHash=${DiagnosticLogger.ownerHash(task.tag)} format=${format} error=${shareError.message}`,
          )
        })
    }
  }

  private async exportActiveArchiverOriginal(): Promise<void> {
    const task: DownloadArchiverTask | undefined = this.activeArchiverTask()
    this.closeActionMenu()
    if (task === undefined || !this.canReadArchiverTask(task)) {
      return
    }
    if (!await this.beginExport(`archiver-original:${task.tag}`)) {
      return
    }
    let file: DownloadExportFile | null = null
    try {
      file = await DownloadExportService.exportArchiverOriginal(this.ctx(), task)
      DiagnosticLogger.info(
        'download',
        'download_export_archiver',
        `gid=${task.gid} tagHash=${DiagnosticLogger.ownerHash(task.tag)} pathHash=${DiagnosticLogger.ownerHash(file.filePath)}`,
      )
    } catch (error) {
      DiagnosticLogger.warn(
        'download',
        'download_export_archiver_failed',
        `gid=${task.gid} tagHash=${DiagnosticLogger.ownerHash(task.tag)} error=${(error as Error).message}`,
      )
      this.getUIContext().getPromptAction().openToast({ message: this.exportFailureMessage(error as Error) })
        .catch((_toastError: Error) => {})
    } finally {
      this.finishExport()
    }
    if (file !== null) {
      ShareUtil.shareFile(this.ctx(), file.fileName, file.filePath, file.fileName)
        .catch((shareError: Error) => {
          DiagnosticLogger.warn(
            'download',
            'download_export_share_failed',
            `gid=${task.gid} tagHash=${DiagnosticLogger.ownerHash(task.tag)} original=true error=${shareError.message}`,
          )
        })
    }
  }

  private switchActiveArchiverToBot(): void {
    const task: DownloadArchiverTask | undefined = this.activeArchiverTask()
    this.closeActionMenu()
    if (task !== undefined) {
      DownloadQueueSettings.switchArchiverToBot(this.ctx(), task.tag)
    }
  }

  private async refreshTask(task: DownloadGalleryTask): Promise<void> {
    if (this.refreshingGalleryKey.length > 0) {
      return
    }
    const key: string = this.taskKey(task)
    this.refreshingGalleryKey = key
    try {
      await DownloadQueueSettings.refreshGallerySeedsFromRemote(
        this.ctx(),
        task.gid,
        task.token,
        connectSiteMode().isEx,
        task.preferOriginal,
      )
    } catch (_error) {
      this.getUIContext()
        .getPromptAction()
        .openToast({ message: $r('app.string.common_refresh_failed') })
        .catch((_toastError: Error) => {})
    } finally {
      if (this.refreshingGalleryKey === key) {
        this.refreshingGalleryKey = ''
      }
    }
  }

  private async resumeArchiverTask(task: DownloadArchiverTask): Promise<void> {
    DownloadQueueSettings.resumeArchiverTasks(this.ctx(), [task])
  }

  private async pauseArchiverTask(task: DownloadArchiverTask): Promise<void> {
    await DownloadQueueSettings.pauseArchiverDownload(this.ctx(), task.tag)
  }

  private canResumeTask(task: DownloadGalleryTask): boolean {
    return DownloadQueueSettings.canResumeGalleryTask(task)
  }

  private galleryResumeActionIcon(task: DownloadGalleryTask): Resource {
    return $r('sys.symbol.play_fill')
  }

  private galleryResumeActionLabel(task: DownloadGalleryTask): Resource {
    const status: string = this.effectiveGalleryStatus(task.status, task.downloadedCount(), task.pageCount)
    return status === DownloadGalleryTaskStatus.ERROR
      ? $r('app.string.common_retry')
      : $r('app.string.download_resume')
  }

  private canPauseTask(task: DownloadGalleryTask): boolean {
    return DownloadQueueSettings.canPauseGalleryTask(task)
  }

  private canReadTask(task: DownloadGalleryTask): boolean {
    return task.status === DownloadGalleryTaskStatus.COMPLETE && task.isDownloadComplete()
  }

  private openTaskIfComplete(task: DownloadGalleryTask): void {
    if (this.canReadTask(task)) {
      this.openDownloadedTask(task)
    }
  }

  private canRefreshTask(task: DownloadGalleryTask): boolean {
    return task.status === DownloadGalleryTaskStatus.COMPLETE &&
      task.isDownloadComplete() &&
      task.gid.length > 0 &&
      task.token.length > 0
  }

  private canResumeArchiverTask(task: DownloadArchiverTask): boolean {
    return DownloadQueueSettings.canResumeArchiverTask(task)
  }

  private archiverResumeActionIcon(task: DownloadArchiverTask): Resource {
    return task.status === DownloadGalleryTaskStatus.ERROR || task.status === DownloadGalleryTaskStatus.PAUSED
      ? $r('sys.symbol.arrow_clockwise')
      : $r('sys.symbol.arrow_right')
  }

  private archiverResumeActionLabel(task: DownloadArchiverTask): Resource {
    return task.status === DownloadGalleryTaskStatus.ERROR || task.status === DownloadGalleryTaskStatus.PAUSED
      ? $r('app.string.common_retry')
      : $r('app.string.download_resume')
  }

  private canPauseArchiverTask(task: DownloadArchiverTask): boolean {
    return DownloadQueueSettings.canPauseArchiverTask(task)
  }

  private setSortMode(mode: string): void {
    this.downloadView.sortMode = mode
    this.sortMenuShown = false
    DiagnosticLogger.info('download', 'download_sort_change', `mode=${mode}`)
  }

  private canReadArchiverTask(task: DownloadArchiverTask): boolean {
    return DownloadQueueSettings.isArchiverTaskComplete(task)
  }

  private openArchiverTaskIfComplete(task: DownloadArchiverTask): void {
    if (this.canReadArchiverTask(task)) {
      this.openArchiverTask(task)
    }
  }

  private archiverProgressRatio(task: DownloadArchiverTask): number {
    if (task.status === DownloadGalleryTaskStatus.COMPLETE) {
      return 1
    }
    if (task.bytesTotal > 0) {
      return Math.max(0, Math.min(1, task.bytesWritten / task.bytesTotal))
    }
    return Math.max(0, Math.min(1, task.progress / 100))
  }

  private archiverProgressLabel(task: DownloadArchiverTask): string {
    if (task.status === DownloadGalleryTaskStatus.COMPLETE) {
      return this.statusText(task.status)
    }
    if (task.status === DownloadGalleryTaskStatus.ERROR) {
      if (task.error.length > 0) {
        return `${this.statusText(task.status)} · ${task.error}`
      }
      return this.statusText(task.status)
    }
    const progress: string = task.progressText()
    if (progress.length > 0) {
      return `${this.statusText(task.status)} · ${progress}`
    }
    return this.statusText(task.status)
  }

  private shouldShowGalleryProgress(
    status: string,
    downloadedFiles: number,
    seededFiles: number,
    pageCount: number,
    activeBytesWritten: number,
    activeBytesTotal: number,
  ): boolean {
    const total: number = Math.max(pageCount, downloadedFiles, seededFiles)
    const effectiveStatus: string = this.effectiveGalleryStatus(status, downloadedFiles, total)
    if (effectiveStatus === DownloadGalleryTaskStatus.COMPLETE || effectiveStatus === DownloadGalleryTaskStatus.ERROR) {
      return false
    }
    return downloadedFiles > 0 ||
      seededFiles > 0 ||
      this.activeDownloadRatio(activeBytesWritten, activeBytesTotal) > 0 ||
      effectiveStatus === DownloadGalleryTaskStatus.PREPARING ||
      effectiveStatus === DownloadGalleryTaskStatus.READY ||
      effectiveStatus === DownloadGalleryTaskStatus.DOWNLOADING ||
      effectiveStatus === DownloadGalleryTaskStatus.PAUSED ||
      effectiveStatus === DownloadGalleryTaskStatus.PARTIAL
  }

  private effectiveGalleryStatus(status: string, downloadedFiles: number, pageCount: number): string {
    if (status === DownloadGalleryTaskStatus.COMPLETE && pageCount > 0 && downloadedFiles < pageCount) {
      return DownloadGalleryTaskStatus.PARTIAL
    }
    return status
  }

  private shouldShowArchiverProgress(task: DownloadArchiverTask): boolean {
    return task.status === DownloadGalleryTaskStatus.DOWNLOADING ||
      task.status === DownloadGalleryTaskStatus.PAUSED ||
      task.status === DownloadGalleryTaskStatus.PARTIAL
  }

  private openGalleryTaskSource(task: DownloadGalleryTask): void {
    if (task.gid.length === 0 || task.token.length === 0) {
      return
    }
    DiagnosticLogger.info(
      'download',
      'gallery_open_source_from_download',
      `gid=${task.gid} tokenHash=${DiagnosticLogger.ownerHash(task.token)} status=${task.status}`,
    )
    selectGalleryDetailFromPeerList(
      this.stack,
      new GalleryDetailParams(
        task.gid,
        task.token,
        task.thumbUrl,
        task.displayTitle(),
        task.pageCount > 0 ? `${task.pageCount}` : '',
        task.imgWidth,
        task.imgHeight,
      ),
    )
  }

  private openArchiverTaskSource(task: DownloadArchiverTask): void {
    if (task.gid.length === 0 || task.token.length === 0) {
      return
    }
    DiagnosticLogger.info(
      'download',
      'archiver_open_source_from_download',
      `gid=${task.gid} tokenHash=${DiagnosticLogger.ownerHash(task.token)} tagHash=${DiagnosticLogger.ownerHash(task.tag)} status=${task.status}`,
    )
    selectGalleryDetailFromPeerList(
      this.stack,
      new GalleryDetailParams(
        task.gid,
        task.token,
        task.thumbUrl,
        task.displayTitle(),
        '',
        task.imgWidth,
        task.imgHeight,
      ),
    )
  }

  private openDownloadedTask(task: DownloadGalleryTask): void {
    const index: number = Math.max(0, this.readProgress.getIndex(task.gid))
    const params: ReaderParams | null = ReaderLocalSourceService.galleryTaskParams(task, index)
    if (params === null) {
      return
    }
    DiagnosticLogger.info(
      'download',
      'gallery_open_local_reader',
      `gid=${task.gid} images=${params.fileCount} index=${params.index} sourceHash=${DiagnosticLogger.ownerHash(params.source.sourceKey)}`,
    )
    const sourceId: string = `download-task-reader-${task.gid}`
    const entryImage: EhGalleryImage = params.seedImages.length > index
      ? params.seedImages[index] : new EhGalleryImage(index + 1)
    ReaderThumbnailTransitionCoordinator.openDirect(
      this.getUIContext(),
      sourceId,
      '',
      ReaderThumbnailTransitionCoordinator.DIRECT_KIND_CARD,
      Color.Transparent,
      ThemeConstants.DOWNLOAD_TASK_COVER_RADIUS,
      0,
      task.gid,
      index,
      entryImage,
      params,
      (animated: boolean): void => {
        connectReaderOverlayNavigation().open(params, animated)
      },
    )
  }

  private async openArchiverTask(task: DownloadArchiverTask): Promise<void> {
    if (this.openingArchiverTag.length > 0) {
      return
    }
    this.openingArchiverTag = task.tag
    try {
      const params: ReaderParams | null = await ReaderLocalSourceService.archiveTaskParams(
        this.ctx(),
        task,
        this.readProgress.getIndex(task.gid),
      )
      if (params === null) {
        return
      }
      DiagnosticLogger.info(
        'download',
        'archiver_open_local_reader',
        `gid=${task.gid} tagHash=${DiagnosticLogger.ownerHash(task.tag)} images=${params.fileCount} index=${params.index} sourceHash=${DiagnosticLogger.ownerHash(params.source.sourceKey)}`,
      )
      const sourceId: string = `download-archiver-reader-${task.gid}`
      const entryImage: EhGalleryImage = params.seedImages.length > params.index
        ? params.seedImages[params.index] : new EhGalleryImage(params.index + 1)
      ReaderThumbnailTransitionCoordinator.openDirect(
        this.getUIContext(),
        sourceId,
        '',
        ReaderThumbnailTransitionCoordinator.DIRECT_KIND_CARD,
        Color.Transparent,
        ThemeConstants.DOWNLOAD_TASK_COVER_RADIUS,
        0,
        task.gid,
        params.index,
        entryImage,
        params,
        (animated: boolean): void => {
          connectReaderOverlayNavigation().open(params, animated)
        },
      )
    } catch (error) {
      this.getUIContext().getPromptAction().showToast({ message: (error as Error).message })
    } finally {
      this.openingArchiverTag = ''
    }
  }

  @Builder
  private EmptyQueueSection(viewType: string) {
    Column() {
      CardEmptyState({ message: this.selectedEmptyMessage(viewType), expand: false })
      if (this.shouldShowEmptyNextStep(viewType)) {
        Text(this.selectedNextStep(viewType))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_secondary'))
          .textAlign(TextAlign.Center)
          .width('100%')
          .padding({
            left: ThemeConstants.SPACE_LG,
            right: ThemeConstants.SPACE_LG,
            bottom: ThemeConstants.SPACE_LG,
          })
      }
    }
    .width('100%')
    .borderRadius(ThemeConstants.RADIUS_CARD)
    .backgroundColor($r('app.color.card_background'))
  }

  @Builder
  private GalleryTaskSection() {
    this.GalleryTaskGroup(0)
    this.GalleryTaskGroup(1)
    this.GalleryTaskGroup(2)
    this.GalleryTaskGroup(3)
  }

  @Builder
  private GalleryTaskGroup(group: number) {
    if (this.galleryTasksForGroup(group).length > 0) {
      ListItemGroup({
        header: this.TaskGroupHeader(group, DownloadViewType.GALLERY),
        space: ThemeConstants.SPACE_SM - 2,
      }) {
        if (!this.downloadView.groupFolded(DownloadViewType.GALLERY, group)) {
          ForEach(
            this.galleryTasksForGroup(group),
            (task: DownloadGalleryTask) => {
              ListItem() {
                this.DownloadGalleryTaskCard(task)
              }
              .clip(false)
              .id(this.reorderItemId(DownloadViewType.GALLERY, this.galleryActionKey(task)))
              .attributeModifier(this.listReorder.modifierFor(this.galleryActionKey(task)))
            },
            (task: DownloadGalleryTask) => this.galleryRenderKey(task),
          )
        }
      }
      .clip(false)
    }
  }

  @Builder
  private ArchiverTaskSection() {
    this.ArchiverTaskGroup(0)
    this.ArchiverTaskGroup(1)
    this.ArchiverTaskGroup(2)
    this.ArchiverTaskGroup(3)
  }

  @Builder
  private ArchiverTaskGroup(group: number) {
    if (this.archiverTasksForGroup(group).length > 0) {
      ListItemGroup({
        header: this.TaskGroupHeader(group, DownloadViewType.ARCHIVER),
        space: ThemeConstants.SPACE_SM - 2,
      }) {
        if (!this.downloadView.groupFolded(DownloadViewType.ARCHIVER, group)) {
          ForEach(
            this.archiverTasksForGroup(group),
            (task: DownloadArchiverTask) => {
              ListItem() {
                this.DownloadArchiverTaskCard(task)
              }
              .clip(false)
              .id(this.reorderItemId(DownloadViewType.ARCHIVER, this.archiverActionKey(task)))
              .attributeModifier(this.listReorder.modifierFor(this.archiverActionKey(task)))
            },
            (task: DownloadArchiverTask) => this.archiverRenderKey(task),
          )
        }
      }
      .clip(false)
    }
  }

  private groupVisibleCount(group: number, viewType: string): number {
    return viewType === DownloadViewType.ARCHIVER
      ? this.archiverTasksForGroup(group).length
      : this.galleryTasksForGroup(group).length
  }

  @Builder
  private TaskGroupHeader(group: number, viewType: string) {
    DownloadTaskGroupHeader({
      group: group,
      count: this.groupVisibleCount(group, viewType),
      viewType: viewType,
      onFoldStart: (): void => {
        // Hold off any data-change reorder while the fold/unfold transaction moves rows.
        this.foldTransitioning = true
      },
      onFoldSettled: (): void => {
        // Fold/unfold re-lays the rows without a reorder; capture the settled positions as the
        // baseline (and refresh the visible-order signature) so a later queue change measures from
        // what is actually on screen and the fold itself is not treated as a population change.
        this.foldTransitioning = false
        this.syncReorderSignatures()
        this.refreshReorderBaseline()
      },
    })
    .id(this.reorderItemId(viewType, this.headerKey(viewType, group)))
    .attributeModifier(this.listReorder.modifierFor(this.headerKey(viewType, group)))
  }

  @Builder
  private DownloadGalleryTaskCard(task: DownloadGalleryTask) {
    Row({ space: ThemeConstants.SPACE_MD }) {
      Stack() {
        this.GalleryTaskCover(task)
      }
      .width(ThemeConstants.DOWNLOAD_TASK_COVER_WIDTH)
      .height(ThemeConstants.DOWNLOAD_TASK_COVER_HEIGHT)
      .id(`download-task-reader-${task.gid}`)
      .visibility(this.readerTransition.sourceHidden(`download-task-reader-${task.gid}`) ?
        Visibility.Hidden : Visibility.Visible)
      Column({ space: ThemeConstants.SPACE_XS }) {
        Text(task.displayTitle())
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor($r('sys.color.font_primary'))
          .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Row({ space: ThemeConstants.SPACE_XS }) {
          Column({ space: ThemeConstants.SPACE_XS }) {
            if (this.taskMetaText(task).length > 0 || this.galleryQualityLabel(task).length > 0) {
              this.TaskMetaLine(this.taskMetaText(task), this.galleryQualityLabel(task))
            }
            if (this.shouldShowGalleryProgress(
              task.status,
              task.downloadedFiles,
              task.seededFiles,
              task.pageCount,
              task.activeBytesWritten,
              task.activeBytesTotal,
            )) {
              this.GalleryTaskProgressBar(task)
            }
            this.GalleryTaskStatusText(task)
            this.TaskAddedTimeLine(task.queuedAt)
          }
          .layoutWeight(1)
          .height('100%')
          this.GalleryTaskInlineActionColumn(task)
        }
        .alignItems(VerticalAlign.Top)
        .width('100%')
        .height(0)
        .layoutWeight(1)
      }
      .layoutWeight(1)
      .height(ThemeConstants.DOWNLOAD_TASK_COVER_HEIGHT)
      .justifyContent(FlexAlign.Start)
      .onTouch((event: TouchEvent) => { this.selectionTouch(event) })
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ repeat: false, duration: 500 }).onAction(() => { this.beginSelection(this.galleryActionKey(task)) }),
        TapGesture().onAction(() => {
          if (!this.handleSelectionClick(this.galleryActionKey(task))) this.openTaskIfComplete(task)
        })
      ))
    }
    .width('100%')
    .padding({ left: ThemeConstants.DOWNLOAD_TASK_CARD_PADDING, right: ThemeConstants.DOWNLOAD_TASK_CARD_PADDING,
      top: ThemeConstants.DOWNLOAD_TASK_CARD_PADDING, bottom: ThemeConstants.DOWNLOAD_TASK_CARD_PADDING })
    .borderRadius(ThemeConstants.DOWNLOAD_TASK_CARD_RADIUS)
    .backgroundColor($r('app.color.card_background'))
    .alignItems(VerticalAlign.Top)

  }

  @Builder
  private TaskMetaLine(metaText: string, qualityLabel: string) {
    Row({ space: ThemeConstants.SPACE_XS }) {
      if (metaText.length > 0) {
        Text(metaText)
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      } else {
        Blank()
          .layoutWeight(1)
      }
      if (qualityLabel.length > 0) {
        this.QualityBadge(qualityLabel)
      }
    }
    .alignItems(VerticalAlign.Center)
    .width('100%')
  }

  @Builder
  private QualityBadge(label: string) {
    Text(label)
      .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
      .fontColor($r('sys.color.font_secondary'))
      .fontWeight(FontWeight.Medium)
      .maxLines(1)
      .padding({
        left: ThemeConstants.SPACE_XS,
        right: ThemeConstants.SPACE_XS,
        top: ThemeConstants.SPACE_XS,
        bottom: ThemeConstants.SPACE_XS,
      })
      .borderRadius(ThemeConstants.LIST_TAG_RADIUS)
      .backgroundColor($r('sys.color.ohos_id_color_button_normal'))
  }

  @Builder
  private DownloadArchiverTaskCard(task: DownloadArchiverTask) {
    Row({ space: ThemeConstants.SPACE_MD }) {
      Stack() {
        this.ArchiverTaskCover(task)
      }
      .width(ThemeConstants.DOWNLOAD_TASK_COVER_WIDTH)
      .height(ThemeConstants.DOWNLOAD_TASK_COVER_HEIGHT)
      .id(`download-archiver-reader-${task.gid}`)
      .visibility(this.readerTransition.sourceHidden(`download-archiver-reader-${task.gid}`) ?
        Visibility.Hidden : Visibility.Visible)
      Column({ space: ThemeConstants.SPACE_XS }) {
        Text(task.displayTitle())
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor($r('sys.color.font_primary'))
          .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Row({ space: ThemeConstants.SPACE_XS }) {
          Column({ space: ThemeConstants.SPACE_XS }) {
            if (this.archiverMetaText(task).length > 0 || this.archiverKindText(task).length > 0) {
              this.TaskMetaLine(this.archiverMetaText(task), this.archiverKindText(task))
            }
            if (this.shouldShowArchiverProgress(task)) {
              this.ArchiverProgressBar(task)
            }
            this.ArchiverTaskStatusText(task)
            this.TaskAddedTimeLine(task.queuedAt)
          }
          .layoutWeight(1)
          .height('100%')
          this.ArchiverTaskInlineActionColumn(task)
        }
        .alignItems(VerticalAlign.Top)
        .width('100%')
        .height(0)
        .layoutWeight(1)
      }
      .layoutWeight(1)
      .height(ThemeConstants.DOWNLOAD_TASK_COVER_HEIGHT)
      .justifyContent(FlexAlign.Start)
      .onTouch((event: TouchEvent) => { this.selectionTouch(event) })
      .gesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ repeat: false, duration: 500 }).onAction(() => { this.beginSelection(this.archiverActionKey(task)) }),
        TapGesture().onAction(() => {
          if (!this.handleSelectionClick(this.archiverActionKey(task))) this.openArchiverTaskIfComplete(task)
        })
      ))
    }
    .width('100%')
    .padding({ left: ThemeConstants.DOWNLOAD_TASK_CARD_PADDING, right: ThemeConstants.DOWNLOAD_TASK_CARD_PADDING,
      top: ThemeConstants.DOWNLOAD_TASK_CARD_PADDING, bottom: ThemeConstants.DOWNLOAD_TASK_CARD_PADDING })
    .borderRadius(ThemeConstants.DOWNLOAD_TASK_CARD_RADIUS)
    .backgroundColor($r('app.color.card_background'))
    .alignItems(VerticalAlign.Top)

  }

  @Builder
  private TaskAddedTimeLine(queuedAt: number) {
    if (this.addedTimeText(queuedAt).length > 0) {
      Text(this.addedTimeText(queuedAt))
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor($r('sys.color.font_tertiary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
  }

  @Builder
  private GalleryTaskCover(task: DownloadGalleryTask) {
    EhThumbnail({
      url: task.thumbUrl,
      thumbWidth: ThemeConstants.DOWNLOAD_TASK_COVER_WIDTH,
      thumbHeight: ThemeConstants.DOWNLOAD_TASK_COVER_HEIGHT,
      radius: ThemeConstants.DOWNLOAD_TASK_COVER_RADIUS,
    })
      .onTouch((event: TouchEvent) => { this.selectionTouch(event) })
      .priorityGesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ repeat: false, duration: 500 }).onAction(() => { this.beginSelection(this.galleryActionKey(task)) }),
        TapGesture().onAction(() => {
          if (!this.handleSelectionClick(this.galleryActionKey(task))) this.openGalleryTaskSource(task)
        })
      ))
  }

  @Builder
  private ArchiverTaskCover(task: DownloadArchiverTask) {
    if (task.thumbUrl.length > 0) {
      EhThumbnail({
        url: task.thumbUrl,
        thumbWidth: ThemeConstants.DOWNLOAD_TASK_COVER_WIDTH,
        thumbHeight: ThemeConstants.DOWNLOAD_TASK_COVER_HEIGHT,
        radius: ThemeConstants.DOWNLOAD_TASK_COVER_RADIUS,
      })
        .onTouch((event: TouchEvent) => { this.selectionTouch(event) })
      .priorityGesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ repeat: false, duration: 500 }).onAction(() => { this.beginSelection(this.archiverActionKey(task)) }),
        TapGesture().onAction(() => {
          if (!this.handleSelectionClick(this.archiverActionKey(task))) this.openArchiverTaskSource(task)
        })
      ))
    } else {
      Column() {
        SymbolGlyph($r('sys.symbol.arrow_down_to_line'))
          .fontSize(ThemeConstants.FONT_SIZE_H1)
          .fontColor([ThemeConstants.BRAND_PRIMARY])
      }
      .width(ThemeConstants.DOWNLOAD_TASK_COVER_WIDTH)
      .height(ThemeConstants.DOWNLOAD_TASK_COVER_HEIGHT)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .borderRadius(ThemeConstants.DOWNLOAD_TASK_COVER_RADIUS)
      .backgroundColor($r('sys.color.ohos_id_color_button_normal'))
      .onTouch((event: TouchEvent) => { this.selectionTouch(event) })
      .priorityGesture(GestureGroup(GestureMode.Exclusive,
        LongPressGesture({ repeat: false, duration: 500 }).onAction(() => { this.beginSelection(this.archiverActionKey(task)) }),
        TapGesture().onAction(() => {
          if (!this.handleSelectionClick(this.archiverActionKey(task))) this.openArchiverTaskSource(task)
        })
      ))
    }
  }

  @Builder
  private GalleryTaskStatusText(task: DownloadGalleryTask) {
    // Dynamic queue fields must be read inside the builder; scalar builder params can keep their
    // initial value under stable ListItem reuse.
    Text(this.taskProgressLabel(
      task.status,
      task.downloadedFiles,
      task.seededFiles,
      task.pageCount,
      task.prepareError,
    ))
      .fontSize(ThemeConstants.FONT_SIZE_META)
      .fontColor(this.effectiveGalleryStatus(
        task.status,
        task.downloadedFiles,
        Math.max(task.pageCount, task.downloadedFiles, task.seededFiles),
      ) === DownloadGalleryTaskStatus.ERROR ? Color.Red : $r('sys.color.font_primary'))
      .fontWeight(FontWeight.Medium)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .width('100%')
  }

  @Builder
  private ArchiverTaskStatusText(task: DownloadArchiverTask) {
    Text(this.archiverProgressLabel(task))
      .fontSize(ThemeConstants.FONT_SIZE_META)
      .fontColor(task.status === DownloadGalleryTaskStatus.ERROR ? Color.Red : $r('sys.color.font_primary'))
      .fontWeight(FontWeight.Medium)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .width('100%')
  }

  @Builder
  private GalleryTaskProgressBar(task: DownloadGalleryTask) {
    Progress({
      value: this.progressValue(this.taskProgressRatio(
        task.status,
        task.downloadedFiles,
        task.seededFiles,
        task.pageCount,
        task.activeBytesWritten,
        task.activeBytesTotal,
      )),
      total: 100,
      type: ProgressType.Linear,
    })
      .width('100%')
      .style({
        strokeWidth: ThemeConstants.DOWNLOAD_TASK_PROGRESS_HEIGHT,
        strokeRadius: ThemeConstants.DOWNLOAD_TASK_PROGRESS_HEIGHT / 2,
        enableSmoothEffect: true,
      })
      .color(task.status === DownloadGalleryTaskStatus.ERROR
        ? Color.Red
        : ThemeConstants.BRAND_PRIMARY)
      .backgroundColor($r('sys.color.ohos_id_color_button_normal'))
  }

  @Builder
  private ArchiverProgressBar(task: DownloadArchiverTask) {
    Progress({
      value: this.progressValue(this.archiverProgressRatio(task)),
      total: 100,
      type: ProgressType.Linear,
    })
      .width('100%')
      .style({
        strokeWidth: ThemeConstants.DOWNLOAD_TASK_PROGRESS_HEIGHT,
        strokeRadius: ThemeConstants.DOWNLOAD_TASK_PROGRESS_HEIGHT / 2,
        enableSmoothEffect: true,
      })
      .color(task.status === DownloadGalleryTaskStatus.ERROR
        ? Color.Red
        : ThemeConstants.BRAND_PRIMARY)
      .backgroundColor($r('sys.color.ohos_id_color_button_normal'))
  }

  @Builder
  private GalleryTaskInlineActionColumn(task: DownloadGalleryTask) {
    Column({ space: ThemeConstants.SPACE_XS }) {
      if (this.downloadView.selectionMode) {
        this.TaskSelectionCheckbox(this.galleryActionKey(task), task.displayTitle())
      } else {
        this.GalleryPrimaryAction(task)
        this.GalleryTaskMoreButton(task)
      }
    }
    .width(ThemeConstants.DOWNLOAD_TASK_ACTION_SIZE)
    .height('100%')
    .justifyContent(FlexAlign.End)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  private ArchiverTaskInlineActionColumn(task: DownloadArchiverTask) {
    Column({ space: ThemeConstants.SPACE_XS }) {
      if (this.downloadView.selectionMode) {
        this.TaskSelectionCheckbox(this.archiverActionKey(task), task.displayTitle())
      } else {
        this.ArchiverPrimaryAction(task)
        this.ArchiverTaskMoreButton(task)
      }
    }
    .width(ThemeConstants.DOWNLOAD_TASK_ACTION_SIZE)
    .height('100%')
    .justifyContent(FlexAlign.End)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  private GalleryPrimaryAction(task: DownloadGalleryTask) {
    if (this.refreshingGalleryKey === this.taskKey(task)) {
      this.LoadingTaskIconButton($r('app.string.common_refresh'))
    } else if (this.canPauseTask(task)) {
      this.PauseTaskButton(task)
    } else if (this.canResumeTask(task)) {
      this.ResumeTaskButton(task)
    }
  }

  @Builder
  private ArchiverPrimaryAction(task: DownloadArchiverTask) {
    if (this.openingArchiverTag === task.tag) {
      this.ArchiverOpeningButton(task)
    } else if (this.canPauseArchiverTask(task)) {
      this.PauseArchiverTaskButton(task)
    } else if (this.canResumeArchiverTask(task)) {
      this.ResumeArchiverTaskButton(task)
    }
  }

  @Builder
  private GalleryTaskMoreButton(task: DownloadGalleryTask) {
    Button({ type: ButtonType.Circle, stateEffect: true }) {
      SymbolGlyph($r('sys.symbol.dot_grid_2x2'))
        .fontSize(ThemeConstants.FONT_SIZE_TITLE)
        .fontColor([$r('sys.color.font_secondary')])
    }
      .buttonStyle(ButtonStyleMode.NORMAL)
      .width(ThemeConstants.DOWNLOAD_TASK_ACTION_BUTTON_SIZE)
      .height(ThemeConstants.DOWNLOAD_TASK_ACTION_BUTTON_SIZE)
      .backgroundColor(Color.Transparent)
      .accessibilityText($r('app.string.common_more_actions'))
      .onClick(() => {
        this.actionMenuKey = this.galleryActionKey(task)
      })
      .bindMenu(this.actionMenuKey === this.galleryActionKey(task), this.TaskActionMenu, appMenuOptions({
        placement: Placement.BottomRight,
        onDisappear: () => {
          if (this.actionMenuKey === this.galleryActionKey(task)) {
            this.closeActionMenu()
          }
        },
      }))
  }

  @Builder
  private ArchiverTaskMoreButton(task: DownloadArchiverTask) {
    Button({ type: ButtonType.Circle, stateEffect: true }) {
      SymbolGlyph($r('sys.symbol.dot_grid_2x2'))
        .fontSize(ThemeConstants.FONT_SIZE_TITLE)
        .fontColor([$r('sys.color.font_secondary')])
    }
      .buttonStyle(ButtonStyleMode.NORMAL)
      .width(ThemeConstants.DOWNLOAD_TASK_ACTION_BUTTON_SIZE)
      .height(ThemeConstants.DOWNLOAD_TASK_ACTION_BUTTON_SIZE)
      .backgroundColor(Color.Transparent)
      .accessibilityText($r('app.string.common_more_actions'))
      .onClick(() => {
        this.actionMenuKey = this.archiverActionKey(task)
      })
      .bindMenu(this.actionMenuKey === this.archiverActionKey(task), this.TaskActionMenu, appMenuOptions({
        placement: Placement.BottomRight,
        onDisappear: () => {
          if (this.actionMenuKey === this.archiverActionKey(task)) {
            this.closeActionMenu()
          }
        },
      }))
  }

  @Builder
  private SortMenu() {
    Menu() {
      MenuItem({
        content: $r('app.string.download_sort_added_desc'),
        symbolEndIcon: this.downloadView.sortMode === DownloadSortMode.ADDED_DESC
          ? new SymbolGlyphModifier($r('sys.symbol.checkmark'))
          : undefined,
      })
        .onClick(() => {
          this.setSortMode(DownloadSortMode.ADDED_DESC)
        })
      MenuItem({
        content: $r('app.string.download_sort_added_asc'),
        symbolEndIcon: this.downloadView.sortMode === DownloadSortMode.ADDED_ASC
          ? new SymbolGlyphModifier($r('sys.symbol.checkmark'))
          : undefined,
      })
        .onClick(() => {
          this.setSortMode(DownloadSortMode.ADDED_ASC)
        })
      MenuItem({
        content: $r('app.string.download_sort_title_asc'),
        symbolEndIcon: this.downloadView.sortMode === DownloadSortMode.TITLE_ASC
          ? new SymbolGlyphModifier($r('sys.symbol.checkmark'))
          : undefined,
      })
        .onClick(() => {
          this.setSortMode(DownloadSortMode.TITLE_ASC)
        })
      MenuItem({
        content: $r('app.string.download_sort_title_desc'),
        symbolEndIcon: this.downloadView.sortMode === DownloadSortMode.TITLE_DESC
          ? new SymbolGlyphModifier($r('sys.symbol.checkmark'))
          : undefined,
      })
        .onClick(() => {
          this.setSortMode(DownloadSortMode.TITLE_DESC)
        })
    }
  }

  private exportOptions(includeOriginal: boolean): DownloadExportOption[] {
    const options: DownloadExportOption[] = [
      { format: DownloadExportFormat.CBZ, label: $r('app.string.download_export_cbz') },
      { format: DownloadExportFormat.ZIP, label: $r('app.string.download_export_zip') },
      { format: DownloadExportFormat.EPUB, label: $r('app.string.download_export_epub') },
      { format: DownloadExportFormat.HTMLZ, label: $r('app.string.download_export_htmlz') },
      { format: DownloadExportFormat.PDF, label: $r('app.string.download_export_pdf') },
    ]
    if (includeOriginal) {
      options.push({ format: DownloadExportFormat.ORIGINAL_ARCHIVE, label: $r('app.string.download_export_archive') })
    }
    return options
  }

  private taskMenuActions(): DownloadMenuAction[] {
    if (this.actionMenuKey.length === 0) return []
    const actions: DownloadMenuAction[] = []
    const gallery: boolean = this.actionMenuKey.startsWith('gallery:')
    if (gallery ? this.activeGalleryCanRefresh() : this.activeArchiverCanSwitchToBot()) {
      actions.push(gallery
        ? { label: $r('app.string.common_refresh'), action: () => { this.refreshActiveGalleryTask() } }
        : { label: $r('app.string.download_archiver_use_bot'), action: () => { this.switchActiveArchiverToBot() } })
    }
    if (gallery ? this.activeGalleryCanExport() : this.activeArchiverCanExport()) {
      actions.push({
        label: $r('app.string.download_export'),
        children: this.exportOptions(!gallery).map((option: DownloadExportOption): DownloadMenuAction => ({
          label: option.label,
          action: () => {
            if (gallery) this.exportActiveGalleryTask(option.format)
            else if (option.format === DownloadExportFormat.ORIGINAL_ARCHIVE) this.exportActiveArchiverOriginal()
            else this.exportActiveArchiverTask(option.format)
          },
        })),
      })
    }
    actions.push({
      label: $r('app.string.download_delete_task'),
      action: () => {
        if (gallery) this.removeActiveGalleryTask()
        else this.removeActiveArchiverTask()
      },
    })
    return actions
  }

  @Builder
  private TaskActionMenu() {
    DownloadActionMenu({ actions: this.taskMenuActions() })
  }

  @Builder
  private BatchExportSheet() {
    AppModalScaffold({
      expandable: true,
      title: $r('app.string.download_export_selected'),
      showConfirmAction: false,
      closeAction: () => { this.batchExportSheetShown = false },
    }) {
      ListItem() {
        GroupedListSection({ inModal: true }) {
          ForEach(this.exportOptions(this.downloadView.viewType === DownloadViewType.ARCHIVER),
            (option: DownloadExportOption, index: number) => {
              if (index > 0) ListRowDivider()
              ConciseListRow({
                title: option.label,
                showChevron: false,
                action: () => {
                  this.pendingBatchExportFormat = option.format
                  this.batchExportSheetShown = false
                },
              })
            },
            (option: DownloadExportOption) => option.format,
          )
        }
      }
    }
  }

  @Builder
  private TaskIconButton(icon: Resource, label: Resource, tint: ResourceColor, enabled: boolean, action: () => void) {
    AppIconButton({
      icon: icon,
      label: label,
      buttonSize: ThemeConstants.DOWNLOAD_TASK_ACTION_BUTTON_SIZE,
      tint: tint,
      isEnabled: enabled,
      action: action,
    })
  }

  @Builder
  private ResumeTaskButton(task: DownloadGalleryTask) {
    this.TaskIconButton(this.galleryResumeActionIcon(task), this.galleryResumeActionLabel(task),
      ThemeConstants.BRAND_PRIMARY, true, () => {
        this.resumeTask(task)
      })
  }

  @Builder
  private PauseTaskButton(task: DownloadGalleryTask) {
    this.TaskIconButton($r('sys.symbol.pause'), $r('app.string.common_pause'),
      ThemeConstants.BRAND_PRIMARY, true, () => {
        this.pauseTask(task)
      })
  }

  @Builder
  private ResumeArchiverTaskButton(task: DownloadArchiverTask) {
    this.TaskIconButton(this.archiverResumeActionIcon(task), this.archiverResumeActionLabel(task),
      ThemeConstants.BRAND_PRIMARY, true, () => {
        this.resumeArchiverTask(task)
      })
  }

  @Builder
  private PauseArchiverTaskButton(task: DownloadArchiverTask) {
    this.TaskIconButton($r('sys.symbol.pause'), $r('app.string.common_pause'),
      ThemeConstants.BRAND_PRIMARY, true, () => {
        this.pauseArchiverTask(task)
      })
  }

  @Builder
  private ArchiverOpeningButton(_task: DownloadArchiverTask) {
    this.LoadingTaskIconButton($r('app.string.reader_loading_resolving'))
  }

  @Builder
  private LoadingTaskIconButton(label: Resource) {
    AppIconButton({
      label: label,
      buttonSize: ThemeConstants.DOWNLOAD_TASK_ACTION_BUTTON_SIZE,
      tint: ThemeConstants.BRAND_PRIMARY,
      isEnabled: false,
      loading: true,
      stateEffect: false,
    })
  }

  @Builder
  private QueuePage(viewType: string, scroller: Scroller) {
    Column() {
      SecondaryListScaffold({
        scroller: scroller,
        // HDS owns the visible pinned mirror. Native ListItemGroup sticky headers sit below the
        // immersive title layer and would duplicate an obscured copy.
        stickyHeaders: false,
        backToTop: this.galleryDetailBackToTop.primaryEnabled(),
        bottomPadding: ThemeConstants.FLOAT_BAR_HEIGHT + ThemeConstants.SPACE_LG,
        floatingBottomClearance: ThemeConstants.FLOAT_BAR_HEIGHT + ThemeConstants.SPACE_LG,
        onDidScroll: (offset: number, state: ScrollState) => {
          this.onQueueDidScroll(viewType, offset, state)
          // Keep tracking pinned headers during rebound without toggling the home tab bar.
          if (viewType === this.downloadView.viewType && this.onDidScroll &&
            (state === ScrollState.Idle || !scroller.isAtEnd())) {
            this.onDidScroll(Math.max(0, offset), state)
          }
        },
        onListAreaChange: (area: Area) => {
          this.onQueueListArea(viewType, area)
        },
        onUserScroll: () => {
          if (viewType === this.downloadView.viewType) {
            this.galleryDetailBackToTop.selectPrimary()
          }
        },
      }) {
        ListItem() {
          Column() {
            Blank()
          }
          .height(DOWNLOAD_SELECTOR_BAR_HEIGHT)
        }
        if (viewType === DownloadViewType.GALLERY && this.visibleTaskCount(viewType) > 0) {
          this.GalleryTaskSection()
        } else if (viewType === DownloadViewType.ARCHIVER && this.visibleTaskCount(viewType) > 0) {
          this.ArchiverTaskSection()
        } else {
          ListItem() {
            this.EmptyQueueSection(viewType)
          }
          .opacity(viewType === this.downloadView.viewType ? this.emptyOpacity : 1)
        }
      }
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      ForEach(this.departing, (item: DepartingTask) => {
        Image(item.pixels)
          .syncLoad(true)
          .width(item.width)
          .height(item.height)
          .position({ x: item.x, y: item.y })
          .opacity(this.departureOpacity)
          .hitTestBehavior(HitTestMode.None)
      })
      Swiper(this.swiperController) {
        this.QueuePage(DownloadViewType.GALLERY, this.galleryScroller)
        this.QueuePage(DownloadViewType.ARCHIVER, this.archiverScroller)
      }
      .index(this.swiperIndex)
      .cachedCount(1)
      .nestedScroll(SwiperNestedScrollMode.SELF_ONLY)
      .indicator(false)
      .loop(false)
      .duration(ThemeConstants.ANIM_DURATION)
      .curve(Curve.EaseOut)
      .onChange((index: number) => {
        this.onSwiperChanged(index)
      })
      .width('100%')
      .height('100%')
      Row()
        .width(1)
        .height(1)
        .hitTestBehavior(HitTestMode.None)
        .bindMenu(this.sortMenuShown, this.SortMenu, appMenuOptions({
          placement: Placement.BottomRight,
          onDisappear: () => {
            this.sortMenuShown = false
          },
        }))
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    .bindSheet(this.batchExportSheetShown, this.BatchExportSheet(), appSheetOptions({
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      showClose: false,
      onDisappear: () => {
        const format: string = this.pendingBatchExportFormat
        this.pendingBatchExportFormat = ''
        this.batchExportSheetShown = false
        if (format.length > 0) this.exportSelected(format)
      },
    }))
    .id('nexte-download-queue-root')
  }
}
