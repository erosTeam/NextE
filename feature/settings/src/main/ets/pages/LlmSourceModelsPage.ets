import { common } from '@kit.AbilityKit'
import { HdsNavDestination } from '@kit.UIDesignKit'
import {
  AppIconButton,
  AppSearchTitleState,
  AppStrings,
  CardEmptyState,
  CheckReceipt,
  ComicTranslationModelCatalogService,
  ConciseListRow,
  DefaultComicModelCatalogHttpTransport,
  GroupedListItemSection,
  GroupedListSection,
  LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL,
  ListRowDivider,
  LlmCheckHistory,
  LlmConnectionCheck,
  LlmModelRoutes,
  LlmSourceConnection,
  LlmSourceProfileContract,
  MAX_LLM_MODEL_ID_CHARS,
  PageErrorState,
  PageLoadingState,
  PullRefreshListScaffold,
  SEARCH_TITLE_HEIGHT,
  SectionHeader,
  ThemeConstants,
  immersiveTitleBarWithSearch,
  appDateTime,
} from 'shared'
import { LlmSourceModelsRouteParams } from './LlmProviderUiHelper'

@ComponentV2
export struct LlmSourceModelsPage {
  @Local private editing: LlmSourceConnection = new LlmSourceConnection();
  @Local private manualRequested: boolean = false;
  @Local private catalogLoading: boolean = false;
  @Local private showSpinner: boolean = false;
  @Local private catalogModels: string[] = [];
  @Local private catalogStatus: string = '';
  @Local private receipts: CheckReceipt[] = [];
  @Local private checking: string[] = [];
  private params: LlmSourceModelsRouteParams | null = null;
  private probes: Map<string, LlmConnectionCheck> = new Map<string, LlmConnectionCheck>();
  private scroller: Scroller = new Scroller();
  private search: AppSearchTitleState = new AppSearchTitleState(
    $r('app.string.llm_model_search'), (): void => {
      this.manualRequested = false
      this.scroller.scrollEdge(Edge.Top)
    },
  );
  private loadingTimer: number = -1;
  private catalogGeneration: number = 0;
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true
  }

  aboutToDisappear(): void {
    this.active = false
    this.search.dispose()
    this.stopProbe()
    clearTimeout(this.loadingTimer)
    this.catalogGeneration++
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private isCodex(): boolean {
    return this.editing.profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL
  }

  private isPreset(): boolean {
    return this.editing.profile.providerPresetId.length > 0
  }

  private stopProbe(model?: string): void {
    if (model !== undefined) {
      this.probes.get(model)?.cancel()
      this.probes.delete(model)
    } else {
      this.probes.forEach((check: LlmConnectionCheck) => {
        check.cancel()
      })
      this.probes.clear()
    }
    this.checking = Array.from(this.probes.keys())
  }

  @Computed
  get visibleCatalogModels(): string[] {
    const q: string = this.search.keyword.trim().toLowerCase()
    return this.catalogModels.filter((id: string): boolean =>
      id.toLowerCase().includes(q) &&
      (this.isCodex() || this.editing.profile.modelDisabled(id) ||
        LlmModelRoutes.api(this.editing.profile, id).length > 0))
  }

  @Computed
  get proposedManualId(): string {
    const modelId: string = LlmSourceProfileContract.canonicalText(this.search.keyword, MAX_LLM_MODEL_ID_CHARS)
    return !this.catalogLoading && !this.visibleCatalogModels.includes(modelId) &&
      !this.editing.profile.disabledModelIds.includes(modelId) ? modelId : ''
  }

  @Computed
  get manualModelIds(): string[] {
    // Previously disabled IDs remain manageable even when the directory no longer lists them.
    const keyword: string = this.search.keyword.trim().toLowerCase()
    const ids: string[] = this.editing.profile.disabledModelIds.filter((id: string): boolean =>
      !this.catalogModels.includes(id) && id.toLowerCase().includes(keyword))
    if (this.manualRequested && this.proposedManualId.length > 0) {
      ids.push(this.proposedManualId)
    }
    return ids
  }

  @Computed
  get visibleModels(): string[] {
    return this.visibleCatalogModels.concat(this.manualModelIds)
  }

  @Computed
  get catalogStatusVisible(): boolean {
    return this.visibleModels.length === 0
  }

  private pendingCatalog?: Promise<void>

  private fetchCatalog(pull: boolean = false, cached?: string[]): Promise<void> {
    if (this.pendingCatalog === undefined) {
      this.pendingCatalog = this.readCatalog(pull, cached).finally(() => {
        this.pendingCatalog = undefined
      })
    }
    return this.pendingCatalog
  }

  private async readCatalog(pull: boolean = false, cached?: string[]): Promise<void> {
    if (!this.editing.profile.capabilities.modelCatalog) {
      this.catalogStatus = 'llm_manual_id'
      return
    }
    const generation: number = ++this.catalogGeneration
    this.catalogStatus = ''
    this.catalogLoading = true
    if (!pull && this.catalogModels.length === 0) {
      this.loadingTimer = setTimeout(() => {
        if (this.active && this.catalogGeneration === generation && this.catalogLoading) {
          this.showSpinner = true
        }
      }, 250)
    }
    try {
      if (!this.isCodex()) {
        LlmModelRoutes.bindConnection(this.editing.profile, this.editing.apiKey)
      }
      const models: string[] = cached !== undefined
        ? cached.slice()
        : (this.isCodex()
          ? await ComicTranslationModelCatalogService.fetchSource(
            this.ctx(),
            this.editing.profile.sourceProfileId,
          )
          : await ComicTranslationModelCatalogService.fetchDraftApi(
            this.editing,
            new DefaultComicModelCatalogHttpTransport(),
            this.ctx(),
          ))
      if (!this.active || generation !== this.catalogGeneration) {
        return
      }
      this.catalogModels = models
      this.params?.onRememberModels(models)
      if (models.length === 0) {
        this.catalogStatus = 'comment_translation_models_empty'
      } else if (!this.isCodex() &&
        !models.some((id: string): boolean => LlmModelRoutes.api(this.editing.profile, id).length > 0)) {
        this.catalogStatus = 'llm_no_model_api'
      }
    } catch (_) {
      if (!this.active || generation !== this.catalogGeneration) {
        return
      }
      this.catalogStatus = 'reader_translation_model_catalog_failed'
      if (this.catalogModels.length > 0 || this.visibleModels.length > 0) {
        this.toast($r('app.string.reader_translation_model_catalog_failed'))
      }
    } finally {
      if (generation === this.catalogGeneration) {
        clearTimeout(this.loadingTimer)
        this.showSpinner = false
        this.catalogLoading = false
      }
    }
  }

  private setModelEnabled(id: string, enabled: boolean): void {
    const trimmed: string = id.trim()
    if (trimmed.length === 0) {
      return
    }
    const disabled: boolean = this.editing.profile.modelDisabled(trimmed)
    if (disabled !== enabled) {
      return
    }
    if (!enabled) {
      this.stopProbe(trimmed)
    }
    const next: LlmSourceConnection = this.editing.copy()
    if (enabled) {
      next.profile.disabledModelIds = next.profile.disabledModelIds.filter(
        (model: string): boolean => model !== trimmed,
      )
    } else {
      next.profile.disabledModelIds.push(trimmed)
    }
    this.editing = next
    this.params?.onUpdateDisabled(next.profile.disabledModelIds)
  }

  private receipt(model: string): CheckReceipt | undefined {
    for (let i: number = 0; i < this.receipts.length; i++) {
      if (this.receipts[i].model === model) {
        return this.receipts[i]
      }
    }
    return undefined
  }

  private checkSummary(model: string): string {
    const item: CheckReceipt | undefined = this.receipt(model)
    if (item === undefined) {
      return AppStrings.get('llm_check_pending')
    }
    return AppStrings.get('llm_check_' + item.result) +
      (item.elapsed >= 0 ? ' · ' + item.elapsed + ' ms' : '')
  }

  private confirmTrial(model: string): void {
    if (this.probes.has(model) || this.editing.profile.modelDisabled(model) || this.isCodex()) {
      return
    }
    if (this.isPreset() && this.editing.apiKey.trim().length === 0) {
      this.toast($r('app.string.llm_check_missing'))
      return
    }
    const last: CheckReceipt | undefined = this.receipt(model)
    const header: string = last !== undefined
      ? AppStrings.get('llm_check_last') + ' · ' + appDateTime(last.at) +
        '\n' + this.checkSummary(model) + '\n\n'
      : ''
    this.getUIContext().showAlertDialog({
      title: AppStrings.get('llm_check_trial'),
      message: header + AppStrings.format('llm_check_prompt', model),
      primaryButton: { value: AppStrings.get('common_cancel'), action: () => {} },
      secondaryButton: {
        value: AppStrings.get('llm_check_trial'),
        action: () => {
          void this.runTrial(model)
        },
      },
    })
  }

  private async runTrial(model: string): Promise<void> {
    if (!this.active || this.probes.has(model) || this.editing.profile.modelDisabled(model)) {
      return
    }
    const check: LlmConnectionCheck = new LlmConnectionCheck()
    this.probes.set(model, check)
    this.checking = Array.from(this.probes.keys())
    const start: number = Date.now()
    let result: string = 'network'
    try {
      result = await check.run(this.editing.copy(), model)
    } catch (_) {
      result = 'network'
    } finally {
      if (this.probes.get(model) === check) {
        this.probes.delete(model)
        this.checking = Array.from(this.probes.keys())
        if (this.active) {
          if (result !== 'invalid' && result !== 'missing' && result !== 'manual') {
            const receipt: CheckReceipt = {
              model: model,
              result: result,
              at: Date.now(),
              elapsed: Math.max(0, Date.now() - start),
            }
            this.receipts = LlmCheckHistory.record(this.receipts, receipt)
            this.params?.onRememberCheck(receipt)
          }
          this.toast(model + ' · ' + AppStrings.get('llm_check_' + result))
        }
      }
    }
  }

  private toast(message: ResourceStr): void {
    this.getUIContext().getPromptAction().showToast({ message: message })
  }

  @Builder
  private TrialButton(model: string) {
    if (!this.isCodex() && LlmModelRoutes.api(this.editing.profile, model).length > 0) {
      AppIconButton({
        icon: this.receipt(model) === undefined
          ? $r('sys.symbol.waveform_path_ecg_magnifyingglass')
          : (this.receipt(model)?.result === 'model'
            ? $r('sys.symbol.checkmark_circle')
            : $r('sys.symbol.exclamationmark_circle')),
        labelText: AppStrings.get('llm_check_trial') + ' ' + model + ' · ' + this.checkSummary(model),
        buttonSize: ThemeConstants.LIST_ROW_ACTION_SIZE,
        iconSize: ThemeConstants.FONT_SIZE_H2,
        tint: $r('sys.color.font_primary'),
        loading: this.checking.includes(model),
        isEnabled: !this.editing.profile.modelDisabled(model),
        action: () => {
          this.confirmTrial(model)
        },
      })
    }
  }

  @Builder
  private ModelRow(model: string) {
    ConciseListRow({
      title: model,
      wrapTitle: true,
      hasSwitch: true,
      showChevron: false,
      titlePreviewBuilder: () => {
        this.TrialButton(model)
      },
      checked: !this.editing.profile.modelDisabled(model),
      switchAction: (enabled: boolean) => {
        this.setModelEnabled(model, enabled)
      },
    })
  }

  @Builder
  private ModelRows() {
    Repeat<string>(this.visibleCatalogModels)
      .each((row: RepeatItem<string>) => {
        ListItem() {
          Column() {
            this.ModelRow(row.item)
            if (row.index < this.visibleCatalogModels.length - 1) {
              ListRowDivider({ insetStart: ThemeConstants.SPACE_LG })
            }
          }.width('100%')
        }
      })
      .key((model: string) => model)
      .virtualScroll({ totalCount: this.visibleCatalogModels.length, reusable: false })
  }

  build() {
    HdsNavDestination() {
      Column() {
        PullRefreshListScaffold({
          scroller: this.scroller,
          titleSlotHeight: SEARCH_TITLE_HEIGHT,
          listSpace: ThemeConstants.SPACE_MD,
          onRefresh: (): Promise<void> => this.fetchCatalog(true),
        }) {
          if (this.visibleCatalogModels.length > 0) {
            GroupedListItemSection({ content: () => {
              this.ModelRows()
            } })
          } else if (this.catalogStatusVisible) {
            if (this.showSpinner) {
              ListItem() {
                PageLoadingState({ expand: false })
              }
            } else if (this.catalogStatus === 'reader_translation_model_catalog_failed') {
              ListItem() {
                PageErrorState({
                  message: AppStrings.get(this.catalogStatus),
                  retryLabel: $r('app.string.common_retry'),
                  expand: false,
                  retryAction: () => {
                    void this.fetchCatalog(false)
                  },
                })
              }
            } else if (!this.catalogLoading && this.catalogStatus.length > 0 && this.search.keyword.trim().length === 0) {
              ListItem() {
                CardEmptyState({ message: AppStrings.get(this.catalogStatus), expand: false })
              }
            }
          }
          if (this.proposedManualId.length > 0 || this.manualModelIds.length > 0) {
            ListItem() {
              SectionHeader({
                title: $r('app.string.llm_model_manual_section'),
                actionLabel: !this.manualRequested && this.proposedManualId.length > 0
                  ? $r('app.string.llm_model_manual_prepare') : undefined,
                action: () => {
                  this.manualRequested = true
                },
              })
            }
            ForEach(this.manualModelIds, (modelId: string) => {
              ListItem() {
                GroupedListSection() {
                  this.ModelRow(modelId)
                }
              }
            }, (modelId: string): string => modelId)
          }
        }
      }
      .width('100%')
      .height('100%')
    }
    .titleBar(immersiveTitleBarWithSearch(
      $r('app.string.llm_model_available'), this.search.slot(this.getUIContext()),
    ))
    .bindToScrollable([this.scroller])
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    .onReady((context: NavDestinationContext) => {
      const params: LlmSourceModelsRouteParams | null =
        context.pathInfo.param as LlmSourceModelsRouteParams | null
      if (params === null) {
        return
      }
      this.params = params
      this.editing = params.connection.copy()
      this.receipts = params.receipts.slice()
      void this.fetchCatalog(false, params.cachedModels)
    })
  }
}
