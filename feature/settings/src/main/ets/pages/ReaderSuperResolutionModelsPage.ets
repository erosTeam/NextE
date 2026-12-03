import { common } from '@kit.AbilityKit'
import { HdsNavDestination, IconStyleMode } from '@kit.UIDesignKit'
import {
  AppStrings,
  AppModalScaffold,
  ConciseListRow,
  GroupedListSection,
  ReaderSuperResolutionModel,
  ReaderSuperResolutionModelDefinition,
  ReaderSuperResolutionModelService,
  ReaderSuperResolutionModelRegistry,
  ReadModeSettings,
  ReadModeState,
  SecondaryListScaffold,
  ThemeConstants,
  ListRowDivider,
  connectReadMode,
  immersiveTitleBar,
} from 'shared'

@ObservedV2
class ReaderSuperResolutionModelFileState {
  definition: ReaderSuperResolutionModelDefinition
  @Trace installed: boolean = false
  @Trace downloading: boolean = false
  @Trace remainingDownloadBytes: number = 0

  constructor(definition: ReaderSuperResolutionModelDefinition) {
    this.definition = definition
    this.remainingDownloadBytes = definition.downloadBytes()
  }
}

/** Local model-file management. Active-model selection remains in ReaderSettingsPage. */
@ComponentV2
export struct ReaderSuperResolutionModelsPage {
  @Param modal: boolean = false
  @Param modalCloseIcon: Resource = $r('sys.symbol.xmark')
  @Param modalCloseIconStyle: IconStyleMode = IconStyleMode.SMALL
  @Event closeAction?: () => void
  @Event modelsChanged?: () => void
  @Param manageFilesOnly: boolean = false
  @Local readMode: ReadModeState = connectReadMode()
  @Local modelStates: ReaderSuperResolutionModelFileState[] = []
  private scroller: Scroller = new Scroller()

  aboutToAppear(): void {
    if (this.modelStates.length === 0) {
      this.modelStates = ReaderSuperResolutionModelService.userAvailableDefinitions()
        .map((definition: ReaderSuperResolutionModelDefinition): ReaderSuperResolutionModelFileState =>
          new ReaderSuperResolutionModelFileState(definition))
    }
    this.refreshInstallState()
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private toast(message: ResourceStr): void {
    this.getUIContext().getPromptAction().showToast({ message: message })
  }

  private async refreshInstallState(): Promise<void> {
    const states: ReaderSuperResolutionModelFileState[] = []
    const definitions = ReaderSuperResolutionModelService.definitions()
    for (const definition of definitions) {
      const existing = this.modelStates.find((item: ReaderSuperResolutionModelFileState): boolean =>
        item.definition.id === definition.id)
      if (!definition.userAvailable && !definition.legacyAvailableWhenInstalled) continue
      const state = existing ?? new ReaderSuperResolutionModelFileState(definition)
      if (!state.downloading) {
        const previous = state.installed
        const installed = await ReaderSuperResolutionModelService.isInstalled(this.context(), definition.id)
        const bytes = installed ? 0 : await ReaderSuperResolutionModelService.remainingDownloadBytes(this.context(), definition.id)
        if (!state.downloading && state.installed === previous) {
          state.installed = installed
          state.remainingDownloadBytes = bytes
        }
      }
      if (definition.userAvailable || state.installed) states.push(state)
    }
    this.modelStates = states
  }

  private modelTitleText(model: string): string {
    const definition = ReaderSuperResolutionModelRegistry.find(model)
    if (definition === null) return ''
    return definition.titleStringKey.length > 0 ? AppStrings.get(definition.titleStringKey) : definition.title
  }

  private notifyModelsChanged(): void {
    if (this.modelsChanged) {
      this.modelsChanged()
    }
  }

  private modelSubtitle(state: ReaderSuperResolutionModelFileState): string {
    const definition: ReaderSuperResolutionModelDefinition = state.definition
    const scope: string = AppStrings.get(definition.usageScopeStringKey)
    const performance: string = AppStrings.get(definition.performanceStringKey)
    const details: string = AppStrings.get(definition.detailsStringKey)
    if (definition.systemModel) {
      return `${scope} · ${performance}\n${details}`
    }
    const bytes: number = definition.downloadBytes()
    const size: string = bytes < 1024 * 1024
      ? `${Math.round(bytes / 1024)} KB`
      : `${Math.round(bytes / (1024 * 1024))} MB`
    return `${scope} · ${performance} · ${size}\n${details}`
  }

  private async downloadModel(state: ReaderSuperResolutionModelFileState): Promise<void> {
    if (state.definition.systemModel || state.installed || state.downloading) {
      return
    }
    state.downloading = true
    try {
      await ReaderSuperResolutionModelService.install(this.context(), state.definition.id)
      state.installed = true
      state.remainingDownloadBytes = 0
      if (!this.manageFilesOnly && this.readMode.superResolutionModel === ReaderSuperResolutionModel.NONE) {
        ReadModeSettings.setSuperResolutionModel(this.context(), state.definition.id)
      }
      this.notifyModelsChanged()
      this.toast($r('app.string.settings_reader_super_resolution_model_downloaded'))
    } catch (_error) {
      this.toast($r('app.string.settings_reader_super_resolution_model_download_failed'))
    } finally {
      state.downloading = false
    }
  }

  private confirmRemoveModel(state: ReaderSuperResolutionModelFileState): void {
    if (state.definition.systemModel) {
      return
    }
    const message: string = AppStrings.get('settings_reader_super_resolution_model_delete_confirm')
      .replace('%s', this.modelTitleText(state.definition.id))
    this.getUIContext().showAlertDialog({
      message: message,
      primaryButton: {
        value: $r('app.string.common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: $r('app.string.common_delete'),
        fontColor: Color.Red,
        action: () => {
          this.removeModel(state)
        },
      },
    })
  }

  private removeModel(state: ReaderSuperResolutionModelFileState): void {
    if (state.definition.systemModel || !state.installed || state.downloading) {
      return
    }
    ReaderSuperResolutionModelService.remove(this.context(), state.definition.id)
    state.installed = false
    state.remainingDownloadBytes = state.definition.downloadBytes()
    if (!this.manageFilesOnly && this.readMode.superResolutionModel === state.definition.id) {
      const replacement = ReaderSuperResolutionModelRegistry.preferredInstalled(
        this.modelStates.filter((item: ReaderSuperResolutionModelFileState): boolean => item.installed)
          .map((item: ReaderSuperResolutionModelFileState): string => item.definition.id))
      ReadModeSettings.setSuperResolutionModel(this.context(), replacement)
      if (replacement === ReaderSuperResolutionModel.NONE) {
        ReadModeSettings.setSuperResolutionEnabled(this.context(), false)
      }
    }
    if (!state.definition.userAvailable) {
      const visibleStates: ReaderSuperResolutionModelFileState[] = []
      for (let i: number = 0; i < this.modelStates.length; i++) {
        if (this.modelStates[i].definition.id !== state.definition.id) {
          visibleStates.push(this.modelStates[i])
        }
      }
      this.modelStates = visibleStates
    }
    this.notifyModelsChanged()
    this.toast($r('app.string.settings_reader_super_resolution_model_deleted'))
  }

  @Builder
  private ModelAction(state: ReaderSuperResolutionModelFileState) {
    if (state.definition.systemModel) {
      Text($r('app.string.settings_reader_super_resolution_system_ready'))
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor($r('sys.color.font_secondary'))
        .accessibilityText($r('app.string.settings_reader_super_resolution_system_ready'))
    } else if (state.downloading) {
      Button({ type: ButtonType.Circle, stateEffect: false }) {
        LoadingProgress()
          .width(ThemeConstants.FONT_SIZE_TITLE)
          .height(ThemeConstants.FONT_SIZE_TITLE)
          .color(ThemeConstants.BRAND_PRIMARY)
      }
      .buttonStyle(ButtonStyleMode.NORMAL)
      .width(ThemeConstants.DOWNLOAD_TASK_ACTION_BUTTON_SIZE)
      .height(ThemeConstants.DOWNLOAD_TASK_ACTION_BUTTON_SIZE)
      .backgroundColor(Color.Transparent)
      .enabled(false)
      .accessibilityText($r('app.string.settings_reader_super_resolution_model_downloading_short'))
    } else {
      Button({ type: ButtonType.Circle, stateEffect: true }) {
        SymbolGlyph(state.installed
          ? $r('sys.symbol.trash')
          : $r('sys.symbol.arrow_down_to_line'))
          .fontSize(ThemeConstants.FONT_SIZE_TITLE)
          .fontColor([state.installed ? Color.Red : ThemeConstants.BRAND_PRIMARY])
      }
      .buttonStyle(ButtonStyleMode.NORMAL)
      .width(ThemeConstants.DOWNLOAD_TASK_ACTION_BUTTON_SIZE)
      .height(ThemeConstants.DOWNLOAD_TASK_ACTION_BUTTON_SIZE)
      .backgroundColor(Color.Transparent)
      .accessibilityText(state.installed
        ? $r('app.string.common_delete')
        : $r('app.string.settings_reader_super_resolution_model_download'))
      .onClick(() => {
        if (state.installed) {
          this.confirmRemoveModel(state)
        } else {
          this.downloadModel(state)
        }
      })
    }
  }

  @Builder
  private ModelRow(state: ReaderSuperResolutionModelFileState) {
    ConciseListRow({
      title: this.modelTitleText(state.definition.id),
      subtitle: this.modelSubtitle(state),
      subtitleMaxLines: 6,
      showChevron: false,
      suffixPaddingRight: 0,
      suffixBuilderParam: () => {
        this.ModelAction(state)
      },
    })
  }

  @Builder
  private ModelFileList() {
    ListItem() {
      Column({ space: ThemeConstants.SPACE_SM }) {
        GroupedListSection({ inModal: this.modal }) {
          ForEach(
            this.modelStates,
            (state: ReaderSuperResolutionModelFileState, index: number) => {
              this.ModelRow(state)
              if (index < this.modelStates.length - 1) {
                ListRowDivider()
              }
            },
            (state: ReaderSuperResolutionModelFileState): string => state.definition.id,
          )
        }
        Text($r('app.string.settings_reader_super_resolution_tiling_limit_description'))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_tertiary'))
          .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
          .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  build() {
    if (this.modal) {
      AppModalScaffold({
        title: $r('app.string.settings_reader_super_resolution_models'),
        showConfirmAction: false,
        closeIcon: this.modalCloseIcon,
        closeIconStyle: this.modalCloseIconStyle,
        closeAction: () => {
          if (this.closeAction) {
            this.closeAction()
          }
        },
      }) {
        this.ModelFileList()
      }
    } else {
      HdsNavDestination() {
        SecondaryListScaffold({
          scroller: this.scroller,
          bottomPadding: ThemeConstants.SPACE_XL,
          alwaysEnableEdgeSpring: true,
        }) {
          this.ModelFileList()
        }
      }
      .titleBar(immersiveTitleBar(AppStrings.get('settings_reader_super_resolution_models')))
      .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    }
  }
}
