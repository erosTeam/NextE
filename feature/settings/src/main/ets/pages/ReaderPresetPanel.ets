import { common } from '@kit.AbilityKit'
import { HdsNavDestination } from '@kit.UIDesignKit'
import { CustomContentDialogV2 } from '@kit.ArkUI'
import {
  AppStrings, ConciseListRow, GroupedListSection, SectionHeader, immersiveTitleBar, isContinuousReadMode, ListRowDivider,
  PRESET_NAME_LIMIT, ReaderGallerySettings, ReaderLayout, ReaderLayoutPreset, ReaderLayoutPresets,
  readerModeLabel, ReadMode, ReadModeSettings, ReadSpreadLayout, SecondaryListScaffold, ThemeConstants,
  SettingsTextField, MotionPolicy, appMotion,
} from 'shared'

function feedback(): AnimateParam {
  return { duration: MotionPolicy.animated() ? appMotion().duration(200) : 0, curve: Curve.EaseInOut }
}

function rowTransition(): TransitionEffect {
  return MotionPolicy.animated() ? TransitionEffect.OPACITY.animation(feedback()) : TransitionEffect.IDENTITY
}

// Capture the layout once when the user opens the form. A late dialog callback
// must never close a newer edit, even if both were opened for the same preset.
@ObservedV2
class PresetDraft {
  readonly id: string
  readonly layout: ReaderLayout
  dialogId: number = -1
  @Trace name: string = ''
  @Trace saveFailed: boolean = false

  constructor(layout: ReaderLayout, item?: ReaderLayoutPreset) {
    this.layout = layout
    this.id = item?.id ?? ''
    this.name = item?.name ?? ''
  }

  valid(): boolean {
    const text = this.name.trim()
    return text.length > 0 && text.length <= PRESET_NAME_LIMIT && !/[\r\n\0]/.test(text)
  }

  error(): string {
    if (this.name.trim().length > PRESET_NAME_LIMIT) {
      return AppStrings.format('reader_preset_limit', PRESET_NAME_LIMIT)
    }
    return this.saveFailed ? AppStrings.get('reader_preset_failed') : ''
  }
}

@ComponentV2
export struct ReaderPresetPanel {
  @Param gallery: ReaderGallerySettings | null = null
  @Local private items: ReaderLayoutPreset[] = []
  @Local private ready: boolean = false
  @Local private failed: boolean = false
  @Local private busy: boolean = false
  private editor: PresetDraft | null = null
  private scroller: Scroller = new Scroller()
  private active: boolean = false
  private loadRevision: number = 0

  aboutToAppear(): void {
    this.active = true
    void this.load()
  }

  aboutToDisappear(): void {
    this.active = false
    this.loadRevision++
    if (this.editor) this.close(this.editor)
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private async load(): Promise<void> {
    const revision = ++this.loadRevision
    try {
      const scope = this.gallery
      if (scope) await ReadModeSettings.prepareGallery(this.context(), scope)
      const items = await ReaderLayoutPresets.list(this.context())
      if (this.active && revision === this.loadRevision) this.publish(items)
    } catch (_) {
      if (this.active && revision === this.loadRevision) this.failed = true
    }
  }

  private publish(items: ReaderLayoutPreset[]): void {
    if (!this.active) return
    const update = (): void => {
      this.items = items
      this.ready = true
      this.failed = false
    }
    if (!this.ready || !MotionPolicy.animated()) update()
    else this.getUIContext().animateTo(feedback(), update)
  }

  private summary(layout: ReaderLayout): string {
    const parts = [this.context().resourceManager.getStringSync(readerModeLabel(layout.mode).id)]
    const continuous = isContinuousReadMode(layout.mode)
    if (layout.mode === ReadMode.VERTICAL) parts.push(AppStrings.format('reader_preset_width', layout.webtoonWidth))
    if (!continuous && layout.doublePageEnabled) {
      parts.push(AppStrings.get('settings_reader_double_page'), AppStrings.get(layout.spreadLayoutMode ===
        ReadSpreadLayout.SPLIT ? 'settings_reader_spread_layout_split' : 'settings_reader_spread_layout_joined'))
    }
    if (!continuous || layout.mode === ReadMode.VERTICAL) {
      const gap = continuous ? layout.pageGapContinuous : layout.pageGapPaged
      parts.push(AppStrings.format('reader_preset_gap', AppStrings.get('settings_reader_page_gap_' + gap)))
    }
    if (continuous ? layout.cropBordersContinuous : layout.cropBordersPaged) parts.push(AppStrings.get('reader_preset_trim'))
    return parts.join(' · ')
  }

  private notify(key: string): void {
    if (this.active) this.getUIContext().getPromptAction().showToast({ message: AppStrings.get(key) })
  }

  private close(draft: PresetDraft): void {
    if (this.editor === draft) this.editor = null
    if (draft.dialogId < 0) return
    try {
      this.getUIContext().getPromptAction().closeCustomDialog(draft.dialogId)
    } catch (_) {
      // The native dialog can disappear with its containing destination.
    }
    draft.dialogId = -1
  }

  private edit(item?: ReaderLayoutPreset): void {
    if (!this.active || this.busy || this.editor || !this.ready) return
    const layout = item?.layout ?? (this.gallery ? new ReaderLayout(this.gallery.mode) : null)
    if (!layout) return
    const draft = new PresetDraft(layout, item)
    this.editor = draft
    void this.getUIContext().getPromptAction().openCustomDialog({
      builder: (): void => { this.NameDialog(draft) },
      alignment: DialogAlignment.Center, autoCancel: true,
      onWillDismiss: (action: DismissDialogAction): void => {
        if (!this.busy || !this.active) action.dismiss()
      },
      onDidDisappear: (): void => {
        if (this.editor === draft) this.editor = null
      },
    }).then((id: number): void => {
      draft.dialogId = id
      if (!this.active || this.editor !== draft) this.close(draft)
    }).catch((): void => {
      if (this.editor === draft) {
        this.editor = null
        this.notify('reader_preset_failed')
      }
    })
  }

  private async save(draft: PresetDraft): Promise<void> {
    if (this.editor !== draft || this.busy || !draft.valid()) return
    this.busy = true
    draft.saveFailed = false
    try {
      const items = draft.id ? await ReaderLayoutPresets.rename(this.context(), draft.id, draft.name) :
        await ReaderLayoutPresets.create(this.context(), draft.name, draft.layout)
      if (this.editor === draft) this.close(draft)
      this.publish(items)
      if (!draft.id) this.notify('reader_preset_saved')
    } catch (_) {
      draft.saveFailed = true
    } finally {
      this.busy = false
    }
  }

  // AdvancedDialogV2Button dismisses on return. Keep native buttons in the
  // content so a failed async write leaves the user's name available to retry.
  @Builder
  private NameDialog(draft: PresetDraft) {
    CustomContentDialogV2({
      primaryTitle: AppStrings.get(draft.id ? 'reader_preset_rename' : 'reader_preset_new'),
      contentBuilder: (): void => { this.NameForm(draft) },
    })
  }

  @Builder
  private NameForm(draft: PresetDraft) {
    Column({ space: ThemeConstants.SPACE_SM }) {
      SettingsTextField({
        // Use native touch focus. The dialog container can be focused before
        // the name field is ready, so its appearance is not an editing signal.
        inputId: 'nexte-preset-name', label: this.summary(draft.layout),
        placeholder: AppStrings.get('reader_preset_name'), value: draft.name,
        inputHeight: 40, hidePadding: true, isEnabled: !this.busy,
        onChange: (value: string): void => { draft.name = value; draft.saveFailed = false },
        onSubmit: (): void => { void this.save(draft) },
      })
      Row({ space: ThemeConstants.SPACE_SM }) {
        Text(draft.error()).layoutWeight(1).fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
        LoadingProgress().width(24).height(24).color(ThemeConstants.BRAND_PRIMARY)
          .visibility(this.busy ? Visibility.Visible : Visibility.Hidden)
      }.width('100%').constraintSize({ minHeight: 24 })
      Row({ space: ThemeConstants.SPACE_SM }) {
        Button(AppStrings.get('common_cancel')).buttonStyle(ButtonStyleMode.TEXTUAL)
          .layoutWeight(1).enabled(!this.busy).onClick((): void => { this.close(draft) })
        Divider().vertical(true).height(24)
        Button(AppStrings.get('common_save')).buttonStyle(ButtonStyleMode.TEXTUAL)
          .layoutWeight(1).enabled(!this.busy && draft.valid()).onClick((): void => { void this.save(draft) })
      }.width('100%').padding({ top: ThemeConstants.SPACE_SM })
    }.width('100%')
  }

  private async apply(id: string): Promise<void> {
    const gallery = this.gallery
    if (!gallery || this.busy || !this.active) return
    this.busy = true
    try {
      await ReadModeSettings.applyPreset(this.context(), gallery, id)
      this.notify('reader_preset_applied')
    } catch (_) {
      this.notify('reader_preset_failed')
    } finally {
      this.busy = false
    }
  }

  private confirmDelete(item: ReaderLayoutPreset): void {
    if (this.busy || !this.active) return
    this.getUIContext().showAlertDialog({
      title: AppStrings.get('reader_preset_delete'),
      message: item.name + '\n' + AppStrings.get('reader_preset_delete_hint'),
      primaryButton: { value: AppStrings.get('common_cancel'), action: (): void => {} },
      secondaryButton: { value: AppStrings.get('common_delete'), fontColor: Color.Red,
        action: (): void => { void this.remove(item.id) } },
    })
  }

  private async remove(id: string): Promise<void> {
    if (this.busy || !this.active) return
    this.busy = true
    try {
      this.publish(await ReaderLayoutPresets.remove(this.context(), id))
    } catch (_) {
      this.notify('reader_preset_failed')
    } finally {
      this.busy = false
    }
  }

  private move(from: number, to: number): void {
    if (this.busy || from === to || !this.items[from] || !this.items[to]) return
    // Native onMove takes the new stable-key order synchronously.
    const previous = this.items
    const next = previous.slice()
    const item = next.splice(from, 1)[0]
    next.splice(to, 0, item)
    this.items = next
    this.busy = true
    void ReaderLayoutPresets.move(this.context(), item.id, to).catch((): void => {
      this.items = previous
      this.notify('reader_preset_failed')
    }).finally((): void => { this.busy = false })
  }

  @Builder
  private ApplyMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(this.items, (item: ReaderLayoutPreset) => {
        MenuItem({ content: item.name }).onClick((): void => { select((): void => { void this.apply(item.id) }) })
      }, (item: ReaderLayoutPreset): string => item.id)
    }
  }

  @Builder
  private EditMenu(item: ReaderLayoutPreset, select: (action: () => void) => void) {
    Menu() {
      MenuItem({ content: AppStrings.get('reader_preset_rename') })
        .onClick((): void => { select((): void => { this.edit(this.current(item)) }) })
      MenuItem({ content: AppStrings.get('common_delete') })
        .onClick((): void => { select((): void => { this.confirmDelete(this.current(item)) }) })
    }
  }

  private current(item: ReaderLayoutPreset): ReaderLayoutPreset {
    return this.items.find((row: ReaderLayoutPreset): boolean => row.id === item.id) ?? item
  }

  @Builder
  private EmptyState() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Text(AppStrings.get(this.failed ? 'reader_preset_failed' : 'reader_preset_none'))
        .fontSize(ThemeConstants.FONT_SIZE_TITLE).fontWeight(FontWeight.Medium)
        .fontColor(ThemeConstants.TEXT_PRIMARY).textAlign(TextAlign.Center)
      if (this.failed) {
        Button(AppStrings.get('common_retry')).type(ButtonType.Capsule)
          .fontSize(ThemeConstants.FONT_SIZE_BODY).fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.TEXT_ON_BRAND).backgroundColor(ThemeConstants.BRAND_PRIMARY)
          .margin({ top: ThemeConstants.SPACE_MD }).onClick((): void => { void this.load() })
      } else {
        Text(AppStrings.get('reader_preset_empty')).fontSize(ThemeConstants.FONT_SIZE_BODY)
          .lineHeight(ThemeConstants.LINE_HEIGHT_TITLE).fontColor(ThemeConstants.TEXT_SECONDARY).textAlign(TextAlign.Center)
      }
    }.width('100%').padding({ top: 80, bottom: ThemeConstants.SPACE_XXL, left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG })
      .alignItems(HorizontalAlign.Center)
  }

  @Builder
  private ManagementList() {
    SecondaryListScaffold({ scroller: this.scroller }) {
      ForEach(this.items, (item: ReaderLayoutPreset) => {
        ListItem() {
          GroupedListSection() {
            Row() {
              ConciseListRow({ title: this.current(item).name, wrapTitle: true, subtitle: this.summary(item.layout),
                subtitleMaxLines: 4, showChevron: false, trailingText: AppStrings.get('common_more_actions'),
                trailingDropdown: true, dropdownMenuEnabled: true,
                dropdownMenuBuilder: (select: (action: () => void) => void) => { this.EditMenu(item, select) } })
                .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.line_3_horizontal')).fontSize(22)
                .fontColor([$r('sys.color.font_secondary')]).margin({ right: ThemeConstants.SPACE_MD })
            }.width('100%')
          }
        }.transition(rowTransition())
      }, (item: ReaderLayoutPreset): string => item.id)
        .onMove((from: number, to: number): void => { this.move(from, to) })
      if (this.items.length === 0 && (this.ready || this.failed)) {
        ListItem() { this.EmptyState() }.transition(rowTransition())
      }
    }
  }

  build() {
    if (!this.gallery) {
      HdsNavDestination() {
        this.ManagementList()
      }
      .titleBar(immersiveTitleBar(AppStrings.get('reader_presets')))
      .bindToScrollable([this.scroller])
      .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    } else {
      Column({ space: ThemeConstants.SPACE_SM }) {
        SectionHeader({ title: AppStrings.get('reader_presets') })
        GroupedListSection({ inModal: true }) {
          ConciseListRow({ title: AppStrings.get('reader_preset_apply'), showChevron: false,
            isEnabled: !this.busy && (this.failed || this.items.length > 0),
            trailingText: this.failed ? AppStrings.get('common_retry') : !this.ready ? '' :
              this.items.length > 0 ? String(this.items.length) : AppStrings.get('reader_preset_none'),
            trailingDropdown: this.items.length > 0, dropdownMenuEnabled: this.items.length > 0,
            dropdownMenuBuilder: (select: (action: () => void) => void) => { this.ApplyMenu(select) },
            action: (): void => { if (this.failed) void this.load() } })
          ListRowDivider()
          ConciseListRow({ title: AppStrings.get('reader_preset_save'), showChevron: false,
            wrapTitle: true, isEnabled: this.ready && !this.busy, action: (): void => { this.edit() } })
        }
      }.width('100%')
    }
  }
}
