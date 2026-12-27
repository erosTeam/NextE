import { common } from '@kit.AbilityKit'
import { HdsNavDestination } from '@kit.UIDesignKit'
import {
  AppSearchTitleState,
  AppStrings,
  CardEmptyState,
  ComicTranslationModelCatalogService,
  ConciseListRow,
  DefaultComicModelCatalogHttpTransport,
  GroupedListItemSection,
  GroupedListSection,
  LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL,
  ListRowDivider,
  LlmModelRoutes,
  LlmSourceConnection,
  LlmSourceProfile,
  LlmSourceProfileContract,
  LlmSourceProfilesState,
  LlmSourceSecretStore,
  MAX_LLM_MODEL_ID_CHARS,
  PageErrorState,
  PageLoadingState,
  PullRefreshListScaffold,
  SEARCH_TITLE_HEIGHT,
  SectionHeader,
  ThemeConstants,
  immersiveTitleBarWithSearch,
  connectLlmSourceProfiles,
  connectNavStack,
} from 'shared'
import { LlmModelPickerRouteParams } from './LlmProviderUiHelper'

@ComponentV2
export struct LlmModelPickerPage {
  @Local private sources: LlmSourceProfilesState = connectLlmSourceProfiles();
  @Local private connection: LlmSourceConnection = new LlmSourceConnection();
  @Local private selectedModelId: string = '';
  @Local private requireImage: boolean = false;
  @Local private manualRequested: boolean = false;
  @Local private catalogLoading: boolean = false;
  @Local private loadingConnection: boolean = false;
  @Local private connectionLoadFailed: boolean = false;
  @Local private selecting: boolean = false;
  private sourceProfileId: string = '';
  @Local private showSpinner: boolean = false;
  @Local private catalogModels: string[] = [];
  @Local private catalogStatus: string = '';
  private onSelect: (modelId: string, profile: LlmSourceProfile) => Promise<boolean> = async () => false;
  private scroller: Scroller = new Scroller();
  private search: AppSearchTitleState = new AppSearchTitleState(
    $r('app.string.llm_model_search'), (): void => {
      this.manualRequested = false
      this.scroller.scrollEdge(Edge.Top)
    },
  );
  private stack: NavPathStack = connectNavStack().stack;
  private loadingTimer: number = -1;
  private catalogGeneration: number = 0;
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true
  }

  aboutToDisappear(): void {
    this.active = false
    this.search.dispose()
    clearTimeout(this.loadingTimer)
    this.catalogGeneration++
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private isCodex(): boolean {
    return this.connection.profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL
  }

  private choiceProblem(id: string): string {
    const p: LlmSourceProfile = this.connection.profile
    if (p.modelDisabled(id)) {
      return 'llm_model_blocked'
    }
    if (this.isCodex()) {
      return ''
    }
    const api: string = LlmModelRoutes.api(p, id)
    if (api.length === 0) {
      return 'llm_no_model_api'
    }
    if (this.requireImage && !LlmModelRoutes.acceptsImage(p, id)) {
      return 'llm_no_vision_models'
    }
    return ''
  }

  @Computed
  get visibleModels(): string[] {
    const q: string = this.search.keyword.trim().toLowerCase()
    return this.catalogModels.filter((id: string): boolean =>
      this.choiceProblem(id).length === 0 && id.toLowerCase().includes(q))
  }

  @Computed
  get proposedManualId(): string {
    const modelId: string = LlmSourceProfileContract.canonicalText(this.search.keyword, MAX_LLM_MODEL_ID_CHARS)
    // A directory match already gives the exact ID its own action.
    return this.connection.profile.sourceProfileId.length > 0 && !this.catalogLoading &&
      !this.visibleModels.includes(modelId) ? modelId : ''
  }

  @Computed
  get manualModelIds(): string[] {
    const modelId: string = this.proposedManualId
    return this.manualRequested && modelId.length > 0 ? [modelId] : []
  }

  private async loadAndFetch(): Promise<void> {
    if (this.loadingConnection) {
      return
    }
    this.loadingConnection = true
    this.connectionLoadFailed = false
    const profile: LlmSourceProfile | null = this.sources.findById(this.sourceProfileId)
    try {
      if (profile === null) {
        this.catalogStatus = 'llm_source_missing'
        return
      }
      const connection: LlmSourceConnection = new LlmSourceConnection()
      connection.profile = profile.copy()
      if (profile.sourceType !== LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL) {
        connection.apiKey = await LlmSourceSecretStore.readApiKey(this.ctx(), this.sourceProfileId)
        LlmModelRoutes.bindConnection(connection.profile, connection.apiKey)
        LlmModelRoutes.restoreSelected(this.ctx(), connection.profile, this.selectedModelId)
      }
      if (!this.active) {
        return
      }
      this.connection = connection
    } catch (_) {
      if (this.active) {
        this.connectionLoadFailed = true
      }
      return
    } finally {
      this.loadingConnection = false
    }
    await this.fetchCatalog(false)
  }

  private pendingCatalog?: Promise<void>

  private fetchCatalog(pull: boolean = false): Promise<void> {
    if (this.pendingCatalog === undefined) {
      this.pendingCatalog = this.readCatalog(pull).finally(() => {
        this.pendingCatalog = undefined
      })
    }
    return this.pendingCatalog
  }

  private async readCatalog(pull: boolean = false): Promise<void> {
    const profile: LlmSourceProfile = this.connection.profile
    if (profile.sourceProfileId.length === 0) {
      return
    }
    if (!profile.capabilities.modelCatalog) {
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
      const models: string[] = this.isCodex()
        ? await ComicTranslationModelCatalogService.fetchSource(this.ctx(), profile.sourceProfileId)
        : await ComicTranslationModelCatalogService.fetchDraftApi(
          this.connection,
          new DefaultComicModelCatalogHttpTransport(),
          this.ctx(),
        )
      if (!this.active || generation !== this.catalogGeneration) {
        return
      }
      this.catalogModels = models
      if (models.length === 0) {
        this.catalogStatus = 'comment_translation_models_empty'
      } else if (!models.some((id: string): boolean => this.choiceProblem(id).length === 0)) {
        const remaining: string[] = models.filter((id: string): boolean => !profile.modelDisabled(id))
        this.catalogStatus = remaining.length === 0
          ? 'llm_model_blocked'
          : (remaining.some((id: string): boolean => this.choiceProblem(id) === 'llm_no_vision_models')
            ? 'llm_no_vision_models'
            : 'llm_no_model_api')
      }
    } catch (_) {
      if (!this.active || generation !== this.catalogGeneration) {
        return
      }
      this.catalogStatus = 'reader_translation_model_catalog_failed'
      if (this.catalogModels.length > 0 || this.visibleModels.length > 0) {
        this.getUIContext().getPromptAction().showToast({
          message: $r('app.string.reader_translation_model_catalog_failed'),
        })
      }
    } finally {
      if (generation === this.catalogGeneration) {
        clearTimeout(this.loadingTimer)
        this.showSpinner = false
        this.catalogLoading = false
      }
    }
  }

  private async pickModel(modelId: string): Promise<void> {
    const trimmed: string = modelId.trim()
    if (this.selecting || this.choiceProblem(trimmed).length > 0) {
      return
    }
    this.selecting = true
    try {
      if (await this.onSelect(trimmed, this.connection.profile) && this.active) {
        this.stack.pop()
      }
    } finally {
      this.selecting = false
    }
  }

  @Builder
  private ChoiceRow(id: string) {
    if (this.choiceProblem(id).length > 0) {
      ConciseListRow({
        title: AppStrings.get(this.choiceProblem(id)),
        wrapTitle: true,
        showChevron: false,
      })
    } else {
      ConciseListRow({
        title: id,
        wrapTitle: true,
        showChevron: false,
        trailingIcon: this.selectedModelId === id ? $r('sys.symbol.checkmark') : undefined,
        trailingIconColor: ThemeConstants.BRAND_PRIMARY,
        trailingIconAction: () => {
          void this.pickModel(id)
        },
        action: () => {
          void this.pickModel(id)
        },
      })
    }
  }

  @Builder
  private ModelRows() {
    Repeat<string>(this.visibleModels)
      .each((row: RepeatItem<string>) => {
        ListItem() {
          Column() {
            this.ChoiceRow(row.item)
            if (row.index < this.visibleModels.length - 1) {
              ListRowDivider({ insetStart: ThemeConstants.SPACE_LG })
            }
          }.width('100%')
        }
      })
      .key((model: string) => model)
      .virtualScroll({ totalCount: this.visibleModels.length, reusable: false })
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
          if (this.visibleModels.length > 0) {
            GroupedListItemSection({ content: () => {
              this.ModelRows()
            } })
          } else if (this.showSpinner || this.loadingConnection) {
            ListItem() {
              PageLoadingState({ expand: false })
            }
          } else if (this.connectionLoadFailed || this.catalogStatus === 'reader_translation_model_catalog_failed') {
            ListItem() {
              PageErrorState({
                message: this.connectionLoadFailed
                  ? $r('app.string.reader_translation_settings_load_failed') : AppStrings.get(this.catalogStatus),
                retryLabel: $r('app.string.common_retry'),
                expand: false,
                retryAction: () => {
                  if (this.connectionLoadFailed) {
                    void this.loadAndFetch()
                  } else {
                    void this.fetchCatalog(false)
                  }
                },
              })
            }
          } else if (!this.catalogLoading && this.catalogStatus.length > 0 && this.search.keyword.trim().length === 0) {
            ListItem() {
              CardEmptyState({ message: AppStrings.get(this.catalogStatus), expand: false })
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
                  this.ChoiceRow(modelId)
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
      $r('app.string.llm_binding_model'), this.search.slot(this.getUIContext()),
    ))
    .bindToScrollable([this.scroller])
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    .onBackPressed(() => this.selecting)
    .onReady((context: NavDestinationContext) => {
      const params: LlmModelPickerRouteParams | null =
        context.pathInfo.param as LlmModelPickerRouteParams | null
      if (params === null) {
        return
      }
      this.sourceProfileId = params.sourceProfileId
      this.selectedModelId = params.selectedModelId
      this.requireImage = params.requireImage
      this.onSelect = params.onSelect
      void this.loadAndFetch()
    })
  }
}
