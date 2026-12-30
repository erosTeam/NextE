import { common } from '@kit.AbilityKit'
import { HdsNavDestination } from '@kit.UIDesignKit'
import { AdvancedDialogV2Button, CustomContentDialogV2 } from '@kit.ArkUI'
import {
  AppStrings, ConciseListRow, GroupedListSection, immersiveTitleBar, isContinuousReadMode, ListRowDivider,
  PRESET_NAME_LIMIT, ReaderGallerySettings, ReaderLayout, ReaderLayoutPreset, ReaderLayoutPresets,
  readerModeLabel, ReadMode, ReadModeSettings, ReadModeState, ReadSpreadLayout, SecondaryListScaffold, ThemeConstants,
} from 'shared'

@ComponentV2
export struct ReaderPresetPanel {
  @Param gallery: ReaderGallerySettings | null = null
  @Local private items: ReaderLayoutPreset[] = []
  @Local private failed: boolean = false
  @Local private ready: boolean = false
  @Local private busy: boolean = false
  @Local private draft: string = ''
  @Local private editingId: string = ''
  @Local private snapshot: ReaderLayout = new ReaderLayout(new ReadModeState())
  private dialog: number = -1
  private active: boolean = false
  private scroller: Scroller = new Scroller()

  aboutToAppear(): void {
    this.active = true
    void this.load()
  }

  aboutToDisappear(): void {
    this.active = false
    this.dismiss()
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private async load(): Promise<void> {
    try {
      const scope = this.gallery
      if (scope) await ReadModeSettings.prepareGallery(this.context(), scope)
      this.items = await ReaderLayoutPresets.list(this.context())
      this.ready = true
      this.failed = false
    } catch (_) {
      this.failed = true
    }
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

  private dismiss(): void {
    if (this.dialog < 0) return
    const id = this.dialog
    this.dialog = -1
    try { this.getUIContext().getPromptAction().closeCustomDialog(id) } catch (_) {}
  }

  private edit(item?: ReaderLayoutPreset): void {
    if (this.busy || this.dialog !== -1 || (!item && !this.gallery)) return
    this.draft = item?.name ?? ''
    this.editingId = item?.id ?? ''
    if (item) this.snapshot = item.layout
    else if (this.gallery) this.snapshot = new ReaderLayout(this.gallery.mode)
    this.dialog = -2
    void this.getUIContext().getPromptAction().openCustomDialog({
      builder: (): void => { this.NameDialog() }, autoCancel: true, alignment: DialogAlignment.Center,
      onDidDisappear: (): void => { this.dialog = -1 },
    }).then((id: number): void => {
      this.dialog = id
      if (!this.active) this.dismiss()
    }).catch((): void => {
      this.dialog = -1
      this.notify('reader_preset_failed')
    })
  }

  private async save(): Promise<void> {
    if (this.busy || !this.validName()) return
    this.busy = true
    try {
      this.items = this.editingId ? await ReaderLayoutPresets.rename(this.context(), this.editingId, this.draft) :
        await ReaderLayoutPresets.create(this.context(), this.draft, this.snapshot)
      this.dismiss()
      if (!this.editingId) this.notify('reader_preset_saved')
    } catch (_) {
      this.notify('reader_preset_failed')
    } finally { this.busy = false }
  }

  private validName(): boolean {
    const name = this.draft.trim()
    return name.length > 0 && name.length <= PRESET_NAME_LIMIT && !/[\r\n\0]/.test(name)
  }

  @Builder
  private NameDialog() {
    CustomContentDialogV2({
      primaryTitle: AppStrings.get(this.editingId ? 'reader_preset_rename' : 'reader_preset_new'),
      contentBuilder: (): void => { this.NameInput() },
      buttons: [
        new AdvancedDialogV2Button({ content: $r('app.string.common_cancel'), buttonStyle: ButtonStyleMode.TEXTUAL,
          action: (): void => { this.dismiss() } }),
        new AdvancedDialogV2Button({ content: $r('app.string.common_save'), buttonStyle: ButtonStyleMode.TEXTUAL,
          enabled: this.validName() && !this.busy, action: (): void => { void this.save() } }),
      ],
    })
  }

  @Builder
  private NameInput() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Text(this.summary(this.snapshot)).width('100%').fontColor(ThemeConstants.TEXT_SECONDARY)
      TextInput({ text: this.draft, placeholder: AppStrings.get('reader_preset_name') })
        .onChange((value: string): void => { this.draft = value })
        .showError(this.draft.trim().length > PRESET_NAME_LIMIT ?
          AppStrings.format('reader_preset_limit', PRESET_NAME_LIMIT) : '')
        .onSubmit((): void => { void this.save() })
    }
  }

  private async apply(id: string): Promise<void> {
    if (!this.gallery || this.busy) return
    this.busy = true
    try {
      await ReadModeSettings.applyPreset(this.context(), this.gallery, id)
      this.notify('reader_preset_applied')
    } catch (_) {
      this.notify('reader_preset_failed')
    } finally { this.busy = false }
  }

  private confirmDelete(item: ReaderLayoutPreset): void {
    this.getUIContext().showAlertDialog({
      title: AppStrings.get('reader_preset_delete'), message: item.name + '\n' + AppStrings.get('reader_preset_delete_hint'),
      primaryButton: { value: AppStrings.get('common_cancel'), action: (): void => {} },
      secondaryButton: { value: AppStrings.get('common_delete'), fontColor: Color.Red,
        action: (): void => { void this.remove(item.id) } },
    })
  }

  private async remove(id: string): Promise<void> {
    if (this.busy) return
    this.busy = true
    try {
      this.items = await ReaderLayoutPresets.remove(this.context(), id)
    } catch (_) {
      this.notify('reader_preset_failed')
    } finally { this.busy = false }
  }

  private move(from: number, to: number): void {
    if (this.busy || from === to || !this.items[from] || !this.items[to]) return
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
        .onClick((): void => { select((): void => { this.edit(item) }) })
      MenuItem({ content: AppStrings.get('common_delete') })
        .onClick((): void => { select((): void => { this.confirmDelete(item) }) })
    }
  }

  @Builder
  private ManagementList() {
    SecondaryListScaffold({ scroller: this.scroller }) {
      ForEach(this.items, (item: ReaderLayoutPreset) => {
        ListItem() {
          GroupedListSection() {
            Row() {
              ConciseListRow({ title: item.name, wrapTitle: true, subtitle: this.summary(item.layout),
                subtitleMaxLines: 4, showChevron: false, trailingText: AppStrings.get('common_more_actions'),
                trailingDropdown: true, dropdownMenuEnabled: true,
                dropdownMenuBuilder: (select: (action: () => void) => void) => { this.EditMenu(item, select) } })
                .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.line_3_horizontal')).fontSize(22)
                .fontColor([$r('sys.color.font_secondary')]).margin({ right: ThemeConstants.SPACE_MD })
            }.width('100%')
          }
        }
      }, (item: ReaderLayoutPreset): string => item.id + ':' + item.name)
        .onMove((from: number, to: number): void => { this.move(from, to) })
      if (this.items.length === 0 && (this.ready || this.failed)) {
        ListItem() {
          GroupedListSection() {
            ConciseListRow({ title: AppStrings.get(this.failed ? 'reader_preset_failed' : 'reader_preset_none'),
              subtitle: AppStrings.get(this.failed ? 'common_retry' : 'reader_preset_empty'), subtitleMaxLines: 4,
              showChevron: false, action: (): void => { if (this.failed) void this.load() } })
          }
        }
      }
    }
  }

  build() {
    if (!this.gallery) {
      HdsNavDestination() {
        this.ManagementList()
      }.titleBar(immersiveTitleBar(AppStrings.get('reader_presets')))
        .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    } else {
      GroupedListSection({ inModal: true }) {
        ConciseListRow({ title: AppStrings.get('reader_preset_apply'), showChevron: false,
          isEnabled: this.failed || this.items.length > 0,
          trailingText: this.failed ? AppStrings.get('common_retry') : this.items.length > 0 ?
            String(this.items.length) : AppStrings.get('reader_preset_none'),
          trailingDropdown: this.items.length > 0, dropdownMenuEnabled: this.items.length > 0,
          dropdownMenuBuilder: (select: (action: () => void) => void) => { this.ApplyMenu(select) },
          action: (): void => { if (this.failed) void this.load() } })
        ListRowDivider()
        ConciseListRow({ title: AppStrings.get('reader_preset_save'), showChevron: false,
          wrapTitle: true, isEnabled: this.ready && !this.busy, action: (): void => { this.edit() } })
      }
    }
  }
}
