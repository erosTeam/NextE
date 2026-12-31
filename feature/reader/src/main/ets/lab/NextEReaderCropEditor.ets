import { ReaderCancellation, ReaderImageCropBounds } from '@reader-kit/core'
import { AppIconButton, AppStrings, ThemeConstants } from 'shared'
import { NextEReaderCropEdits, NextEReaderCropPreview, NextEReaderCropRule, NextEReaderManualCrop,
  readerCropMatchesPageShape } from '../model/ReaderManualCrop'

const HANDLE_SIZE = 36
// Match the existing ReaderChrome action targets for this temporary reading mode.
const READER_ACTION_SIZE: number = 44

class CropHandle {
  readonly x: number
  readonly y: number
  constructor(x: number, y: number) { this.x = x; this.y = y }
}

class CropPreviewFrame {
  readonly id: number
  readonly index: number
  readonly preview: NextEReaderCropPreview

  constructor(id: number, index: number, preview: NextEReaderCropPreview) {
    this.id = id
    this.index = index
    this.preview = preview
  }
}

const CROP_HANDLES: CropHandle[] = [new CropHandle(-1, -1), new CropHandle(0, -1), new CropHandle(1, -1),
  new CropHandle(-1, 0), new CropHandle(1, 0),
  new CropHandle(-1, 1), new CropHandle(0, 1), new CropHandle(1, 1)]

@ComponentV2
export struct NextEReaderCropEditor {
  @Require @Param pageIndex: number
  @Require @Param pageCount: number
  @Require @Param galleryId: string
  @Require @Param saved: NextEReaderManualCrop
  @Param canvasColor: ResourceColor = ThemeConstants.READER_BACKGROUND_BLACK
  @Param canvasInk: ResourceColor = Color.White
  @Param saving: boolean = false
  @Param topInset: number = 0
  @Param bottomInset: number = 0
  @Event loadPage: (index: number, cancellation: ReaderCancellation) => Promise<NextEReaderCropPreview> =
    async () => { throw new Error('reader_crop_preview_unavailable') }
  @Event onSave: (edits: NextEReaderCropEdits) => void = () => {}
  @Event onDraftChange: (dirty: boolean) => void = () => {}
  @Event onCancel: () => void = () => {}
  @Local private targetIndex: number = 0
  @Local private visibleFrame: CropPreviewFrame | null = null
  @Local private pendingFrame: CropPreviewFrame | null = null
  @Local private loading: boolean = false
  @Local private failed: boolean = false
  @Local private original: boolean = false
  @Local private draft: ReaderImageCropBounds = new ReaderImageCropBounds()
  @Local private dirty: boolean = false
  @Local private areaWidth: number = 0
  @Local private areaHeight: number = 0
  private dragStart: ReaderImageCropBounds = new ReaderImageCropBounds()
  private dragFrame: CropPreviewFrame | null = null
  private request: ReaderCancellation | null = null
  private frameId: number = 0
  private edits: NextEReaderCropEdits = new NextEReaderCropEdits()

  aboutToAppear(): void { this.showPage(this.pageIndex) }

  aboutToDisappear(): void {
    this.visibleFrame?.preview.release()
    this.visibleFrame = null
    this.request?.cancel()
    this.request = null
    this.pendingFrame?.preview.release()
    this.pendingFrame = null
  }

  private showPage(index: number): void {
    if (this.saving || index < 0 || index >= this.pageCount) return
    this.request?.cancel()
    this.request = null
    this.pendingFrame?.preview.release()
    this.pendingFrame = null
    this.targetIndex = index
    this.failed = false
    if (this.visibleFrame?.index === index) {
      this.loading = false
      return
    }
    const request = new ReaderCancellation()
    this.request = request
    this.loading = true
    void this.loadPage(index, request).then((preview: NextEReaderCropPreview): void => {
      if (this.request === request) this.pendingFrame = new CropPreviewFrame(++this.frameId, index, preview)
      else preview.release()
    }).catch((): void => {
      if (this.request === request) this.failPreview()
    })
  }

  private showDecodedFrame(frame: CropPreviewFrame): void {
    if (this.pendingFrame !== frame) return
    // Keep the displayed image, page number and crop frame together until the next Image has pixels.
    this.readDraft(frame.preview)
    this.original = false
    this.visibleFrame?.preview.release()
    this.visibleFrame = frame
    this.pendingFrame = null
    this.request = null
    this.loading = false
  }

  private failPreview(): void {
    this.request = null
    this.pendingFrame?.preview.release()
    this.pendingFrame = null
    this.loading = false
    this.failed = true
  }

  @Computed private get previewFrames(): CropPreviewFrame[] {
    const frames: CropPreviewFrame[] = []
    if (this.visibleFrame !== null) frames.push(this.visibleFrame)
    if (this.pendingFrame !== null) frames.push(this.pendingFrame)
    return frames
  }

  private fitWidth(ratio: number): number {
    return Math.max(0, Math.min(this.areaWidth - HANDLE_SIZE, (this.areaHeight - HANDLE_SIZE) * ratio))
  }

  private fitHeight(ratio: number): number { return this.fitWidth(ratio) / ratio }

  @Computed private get imageRatio(): number {
    const preview = this.visibleFrame?.preview
    return preview === undefined ? 1 : preview.width / preview.height
  }

  @Computed private get imageWidth(): number { return this.fitWidth(this.imageRatio) }
  @Computed private get imageHeight(): number { return this.fitHeight(this.imageRatio) }

  private editable(): boolean {
    return !this.saving && !this.loading && this.visibleFrame !== null && !this.failed
  }

  private template(): NextEReaderCropRule | undefined {
    return this.edits.templateChanged ? this.edits.template : this.saved.template(this.galleryId)
  }

  private readDraft(preview: NextEReaderCropPreview): void {
    const page = this.edits.pages.has(preview.pageKey) ? this.edits.pages.get(preview.pageKey) :
      this.saved.pageRule(this.galleryId, preview.pageKey)
    const rule = page ?? this.template()
    this.draft = rule !== undefined && readerCropMatchesPageShape(rule.pageRatio, preview.width / preview.height)
      ? rule.bounds.copy() : new ReaderImageCropBounds()
  }

  private updateDirtyState(): void {
    const dirty = this.edits.changed()
    if (dirty === this.dirty) return
    this.dirty = dirty
    this.onDraftChange(dirty)
  }

  private recordPage(pageKey: string, rule: NextEReaderCropRule | null): void {
    const saved = this.saved.pageRule(this.galleryId, pageKey)
    if (rule === null ? saved === undefined : saved !== undefined && saved.sameBounds(rule.bounds) &&
      readerCropMatchesPageShape(saved.pageRatio, rule.pageRatio)) {
      this.edits.pages.delete(pageKey)
    } else {
      this.edits.pages.set(pageKey, rule)
    }
    this.updateDirtyState()
  }

  private updateFrame(bounds: ReaderImageCropBounds): void {
    const preview = this.visibleFrame?.preview
    if (preview === undefined || !this.editable()) return
    this.draft = bounds
    const ratio = preview.width / preview.height
    const template = this.template()
    const inherits = template !== undefined && readerCropMatchesPageShape(template.pageRatio, ratio)
    // Reset exempts this page from an applicable template. Otherwise it drops the page's override.
    const followsTemplate = inherits ? template?.sameBounds(bounds) === true : !bounds.applied()
    this.recordPage(preview.pageKey, followsTemplate ? null : new NextEReaderCropRule(bounds.copy(), ratio))
  }

  private stageGallery(): void {
    const preview = this.visibleFrame?.preview
    if (preview === undefined || !this.editable()) return
    const ratio = preview.width / preview.height
    const saved = this.saved.template(this.galleryId)
    this.edits.template = this.draft.applied() ? new NextEReaderCropRule(this.draft.copy(), ratio) : undefined
    this.edits.templateChanged = this.edits.template === undefined ? saved !== undefined :
      saved === undefined || !saved.sameBounds(this.draft) || saved.pageRatio !== ratio
    // Its crop is now inherited from the gallery. Any other page's own edit keeps priority.
    this.recordPage(preview.pageKey, null)
    this.readDraft(preview)
    if (this.dirty) {
      this.getUIContext().getPromptAction().showToast({ message: AppStrings.get('reader_manual_crop_gallery_staged') })
    }
  }

  private inset(value: number, opposite: number): number {
    // Keep enough image to manipulate the frame even when opposite handles meet.
    return Math.max(0, Math.min(0.49, 0.75 - opposite, value))
  }

  private drag(handle: CropHandle, event: GestureEvent): void {
    if (!this.editable() || this.dragFrame !== this.visibleFrame || this.imageWidth <= 0 || this.imageHeight <= 0) return
    const start = this.dragStart
    const dx = event.offsetX / this.imageWidth
    const dy = event.offsetY / this.imageHeight
    this.updateFrame(new ReaderImageCropBounds(
      handle.x < 0 ? this.inset(start.left + dx, start.right) : start.left,
      handle.y < 0 ? this.inset(start.top + dy, start.bottom) : start.top,
      handle.x > 0 ? this.inset(start.right - dx, start.left) : start.right,
      handle.y > 0 ? this.inset(start.bottom - dy, start.top) : start.bottom))
  }

  private frameX(handle: CropHandle): number {
    return handle.x < 0 ? this.draft.left : handle.x > 0 ? 1 - this.draft.right :
      (1 + this.draft.left - this.draft.right) / 2
  }

  private frameY(handle: CropHandle): number {
    return handle.y < 0 ? this.draft.top : handle.y > 0 ? 1 - this.draft.bottom :
      (1 + this.draft.top - this.draft.bottom) / 2
  }

  @Builder private CropFrame() {
    // Read the live draft in the node modifiers so the shading follows the handles during a drag.
    Row().width(this.imageWidth).height(this.draft.top * this.imageHeight)
      .position({ x: 0, y: 0 }).backgroundColor('#99000000').hitTestBehavior(HitTestMode.None)
    Row().width(this.imageWidth).height(this.draft.bottom * this.imageHeight)
      .position({ x: 0, y: (1 - this.draft.bottom) * this.imageHeight })
      .backgroundColor('#99000000').hitTestBehavior(HitTestMode.None)
    Row().width(this.draft.left * this.imageWidth).height((1 - this.draft.top - this.draft.bottom) * this.imageHeight)
      .position({ x: 0, y: this.draft.top * this.imageHeight })
      .backgroundColor('#99000000').hitTestBehavior(HitTestMode.None)
    Row().width(this.draft.right * this.imageWidth).height((1 - this.draft.top - this.draft.bottom) * this.imageHeight)
      .position({ x: (1 - this.draft.right) * this.imageWidth, y: this.draft.top * this.imageHeight })
      .backgroundColor('#99000000').hitTestBehavior(HitTestMode.None)
    Row().width((1 - this.draft.left - this.draft.right) * this.imageWidth)
      .height((1 - this.draft.top - this.draft.bottom) * this.imageHeight)
      .position({ x: this.draft.left * this.imageWidth, y: this.draft.top * this.imageHeight })
      .border({ width: 2, color: Color.White }).hitTestBehavior(HitTestMode.None)
  }

  @Builder private Handle(handle: CropHandle) {
    Row() {
      Row().width(12).height(12).borderRadius(6).backgroundColor(Color.White)
        .border({ width: 1, color: '#6B6B6B' }).hitTestBehavior(HitTestMode.None)
    }.justifyContent(FlexAlign.Center).width(HANDLE_SIZE).height(HANDLE_SIZE)
      .hitTestBehavior(HitTestMode.Block)
      .position({ x: this.frameX(handle) * this.imageWidth, y: this.frameY(handle) * this.imageHeight })
      .gesture(PanGesture({ fingers: 1, distance: 1 })
        .onActionStart((): void => {
          this.dragFrame = this.editable() ? this.visibleFrame : null
          this.dragStart = this.draft.copy()
        })
        .onActionUpdate((event: GestureEvent): void => { this.drag(handle, event) }))
  }

  @Builder private PreviewImage(frame: CropPreviewFrame) {
    // Reuse the decoded Image node when it becomes the visible frame.
    Image(frame.preview.uri)
      .width(this.fitWidth(frame.preview.width / frame.preview.height))
      .height(this.fitHeight(frame.preview.width / frame.preview.height))
      .objectFit(ImageFit.Contain)
      .opacity(this.visibleFrame === frame && !this.failed ? 1 : 0)
      .hitTestBehavior(HitTestMode.None)
      .onComplete((event): void => {
        if (event?.loadingStatus === 1) this.showDecodedFrame(frame)
      })
      .onError((): void => {
        if (this.pendingFrame === frame) this.failPreview()
      })
  }

  @Builder private CropOverlay() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack({ alignContent: Alignment.TopStart }) {
        this.CropFrame()
      }.width(this.imageWidth).height(this.imageHeight).position({ x: HANDLE_SIZE / 2, y: HANDLE_SIZE / 2 })
        .hitTestBehavior(HitTestMode.None)
      if (!this.saving) {
        ForEach(CROP_HANDLES, (handle: CropHandle): void => { this.Handle(handle) },
          (handle: CropHandle): string => `${handle.x}:${handle.y}`)
      }
    }.width(this.imageWidth + HANDLE_SIZE).height(this.imageHeight + HANDLE_SIZE)
  }

  @Builder
  private ToolbarAction(label: () => string, icon: () => Resource, enabled: () => boolean, action: () => void, id: string) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: ThemeConstants.SPACE_XS }) {
        SymbolGlyph(icon()).fontSize(21).fontColor([Color.White])
        Text(label()).fontColor(Color.White).textAlign(TextAlign.Center)
          .maxLines(2).minFontSize(9).maxFontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .heightAdaptivePolicy(TextHeightAdaptivePolicy.MIN_FONT_SIZE_FIRST)
      }
    }.layoutWeight(1).height(56).backgroundColor(Color.Transparent).borderRadius(24)
      .accessibilityText(label()).enabled(enabled()).onClick((): void => { if (enabled()) action() }).id(id)
  }

  @Builder
  private EditorActions() {
    Row() {
      this.ToolbarAction(
        (): string => AppStrings.get(this.original ? 'reader_manual_crop_show_frame' : 'reader_manual_crop_show_original'),
        (): Resource => this.original ? $r('sys.symbol.crop') : $r('sys.symbol.arrow_outward_and_rectangle'),
        (): boolean => this.editable(), (): void => { this.original = !this.original }, 'reader-crop-original')
      if (this.pageCount > 1) {
        this.ToolbarAction((): string => AppStrings.get('reader_manual_crop_stage_gallery'), (): Resource => $r('sys.symbol.book'),
          (): boolean => this.editable(), (): void => { this.stageGallery() }, 'reader-crop-stage-gallery')
      }
      this.ToolbarAction((): string => AppStrings.get('common_save'), (): Resource => $r('sys.symbol.checkmark'),
        (): boolean => this.dirty && !this.saving && !this.loading,
        (): void => { this.onSave(this.edits.copy()) }, 'reader-crop-save')
    }.width(ThemeConstants.readerToolbarWidth(this.pageCount > 1 ? 3 : 2))
      .constraintSize({ maxWidth: '100%' })
      .padding({ left: ThemeConstants.READER_TOOLBAR_INSET, right: ThemeConstants.READER_TOOLBAR_INSET })
      .borderRadius(28)
      .backgroundColor(ThemeConstants.READER_BACKGROUND_GRAY)
      .margin({ bottom: this.bottomInset + ThemeConstants.SPACE_SM })
  }

  @Builder private ReaderHeader() {
    Row() {
      AppIconButton({ icon: $r('sys.symbol.chevron_left'), labelText: AppStrings.get('common_cancel'),
        buttonSize: READER_ACTION_SIZE, tint: Color.White, isEnabled: !this.saving, action: this.onCancel })
        .id('reader-crop-cancel')
      Column() {
        Text(AppStrings.get('reader_manual_crop')).fontColor(Color.White).maxLines(1)
        Text(((this.failed ? this.targetIndex : this.visibleFrame?.index ?? this.targetIndex) + 1).toString() +
          ' / ' + this.pageCount).fontColor(ThemeConstants.READER_FOREGROUND_LIGHT_SECONDARY).fontSize(12)
      }.layoutWeight(1)
      AppIconButton({ icon: $r('sys.symbol.chevron_left'), labelText: AppStrings.get('reader_manual_crop_previous'),
        buttonSize: READER_ACTION_SIZE, tint: Color.White,
        isEnabled: !this.saving && this.targetIndex > 0,
        action: (): void => { this.showPage(this.targetIndex - 1) } }).id('reader-crop-previous')
      AppIconButton({ icon: $r('sys.symbol.chevron_right'), labelText: AppStrings.get('reader_manual_crop_next'),
        buttonSize: READER_ACTION_SIZE, tint: Color.White,
        isEnabled: !this.saving && this.targetIndex + 1 < this.pageCount,
        action: (): void => { this.showPage(this.targetIndex + 1) } }).id('reader-crop-next')
      AppIconButton({ icon: $r('sys.symbol.arrow_counterclockwise'), labelText: AppStrings.get('common_reset'),
        buttonSize: READER_ACTION_SIZE, tint: Color.White, isEnabled: this.editable(),
        action: (): void => { this.original = false; this.updateFrame(new ReaderImageCropBounds()) } }).id('reader-crop-reset')
    }.width('100%').height(ThemeConstants.TITLE_BAR_HEIGHT)
      .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        this.ReaderHeader()
        Stack() {
          ForEach(this.previewFrames, (frame: CropPreviewFrame): void => { this.PreviewImage(frame) },
            (frame: CropPreviewFrame): string => `${frame.id}`)
          if (this.failed) {
            Column({ space: ThemeConstants.SPACE_SM }) {
              Text(AppStrings.get('reader_page_load_failed')).fontColor(this.canvasInk)
              Button(AppStrings.get('common_retry')).onClick(() => { this.showPage(this.targetIndex) })
            }
          } else if (this.visibleFrame === null) {
            LoadingProgress().width(ThemeConstants.LOADING_SIZE_LARGE).height(ThemeConstants.LOADING_SIZE_LARGE)
              .color(this.canvasInk)
          } else if (!this.original && this.imageWidth > 0 && this.imageHeight > 0) {
            this.CropOverlay()
          }
        }.width('100%').layoutWeight(1).backgroundColor(this.canvasColor)
          .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
            this.areaWidth = Number(size.width)
            this.areaHeight = Number(size.height)
          })
        Blank().height(72)
      }.width('100%').height('100%').padding({ top: this.topInset, bottom: this.bottomInset })
        .backgroundColor(ThemeConstants.READER_BACKGROUND_BLACK)
      this.EditorActions()
    }.width('100%').height('100%').id('nexte-reader-manual-crop-editor')
  }
}
