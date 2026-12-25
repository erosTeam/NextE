import { common } from '@kit.AbilityKit'
import { HdsNavDestination } from '@kit.UIDesignKit'
import {
  AppSearchField,
  AppStrings,
  CardEmptyState,
  ComicTranslationModelCatalogService,
  ConciseListRow,
  DefaultComicModelCatalogHttpTransport,
  GroupedListSection,
  LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL,
  LayoutSafeAreaState,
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
  ThemeConstants,
  connectLayoutSafeArea,
  connectLlmSourceProfiles,
  connectNavStack,
  immersiveTitleBar,
} from 'shared'
import { LlmModelPickerRouteParams } from './LlmProviderUiHelper'

@ComponentV2
export struct LlmModelPickerPage {
  @Local private sources: LlmSourceProfilesState = connectLlmSourceProfiles();
  @Local private connection: LlmSourceConnection = new LlmSourceConnection();
  @Local private query: string = '';
  @Local private selectedModelId: string = '';
  @Local private requireImage: boolean = false;
  @Local private commentMode: boolean = false;
  @Local private catalogLoading: boolean = false;
  @Local private showSpinner: boolean = false;
  @Local private catalogModels: string[] = [];
  @Local private catalogStatus: string = '';
  private onSelect: (modelId: string) => void = () => {};
  private layout: LayoutSafeAreaState = connectLayoutSafeArea();
  private scroller: Scroller = new Scroller();
  private stack: NavPathStack = connectNavStack().stack;
  private loadingTimer: number = -1;
  private catalogGeneration: number = 0;
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true
  }

  aboutToDisappear(): void {
    this.active = false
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
    if (this.commentMode && api !== 'chat') {
      return 'llm_no_model_api'
    }
    if (this.requireImage && !LlmModelRoutes.acceptsImage(p, id)) {
      return 'llm_no_vision_models'
    }
    return ''
  }

  private visibleModels(): string[] {
    const q: string = this.query.trim().toLowerCase()
    return this.catalogModels.filter((id: string): boolean =>
      this.choiceProblem(id).length === 0 && id.toLowerCase().includes(q))
  }

  private canUseManualId(): boolean {
    return !this.catalogLoading &&
      LlmSourceProfileContract.canonicalText(this.query, MAX_LLM_MODEL_ID_CHARS).length > 0
  }

  private async loadAndFetch(sourceProfileId: string): Promise<void> {
    const profile: LlmSourceProfile | null = this.sources.findById(sourceProfileId)
    if (profile === null) {
      this.catalogStatus = 'llm_source_missing'
      return
    }
    const connection: LlmSourceConnection = new LlmSourceConnection()
    connection.profile = profile.copy()
    if (profile.sourceType !== LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL) {
      connection.apiKey = await LlmSourceSecretStore.readApiKey(this.ctx(), sourceProfileId)
      if (!profile.providerPresetId) {
        LlmModelRoutes.bind(connection.profile, sourceProfileId)
      }
    }
    if (!this.active) {
      return
    }
    this.connection = connection
    await this.fetchCatalog(false)
  }

  private async fetchCatalog(pull: boolean = false): Promise<void> {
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
      if (this.visibleModels().length > 0) {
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

  private pickModel(modelId: string): void {
    const trimmed: string = modelId.trim()
    if (this.choiceProblem(trimmed).length > 0) {
      return
    }
    this.onSelect(trimmed)
    this.stack.pop()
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
          this.pickModel(id)
        },
        action: () => {
          this.pickModel(id)
        },
      })
    }
  }

  build() {
    HdsNavDestination() {
      Column() {
        Blank().height(this.layout.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT)
        Row() {
          AppSearchField({
            text: this.query,
            placeholder: $r('app.string.llm_model_search'),
            onTextChange: (value: string) => {
              this.query = value
              this.scroller.scrollEdge(Edge.Top)
            },
          })
        }
        .width('100%')
        .padding({
          left: ThemeConstants.SPACE_MD,
          right: ThemeConstants.SPACE_MD,
          bottom: ThemeConstants.SPACE_SM,
        })
        Column() {
          PullRefreshListScaffold({
            scroller: this.scroller,
            listSpace: ThemeConstants.SPACE_MD,
            onRefresh: (): Promise<void> => this.fetchCatalog(true),
          }) {
          if (this.showSpinner && this.visibleModels().length === 0) {
            ListItem() {
              PageLoadingState({ expand: false })
            }
          } else if (this.visibleModels().length > 0) {
            ListItem() {
              GroupedListSection() {
                ForEach(
                  this.visibleModels(),
                  (model: string, index: number) => {
                    if (index > 0) {
                      ListRowDivider()
                    }
                    this.ChoiceRow(model)
                  },
                  (id: string) => id,
                )
              }
            }
          } else if (this.canUseManualId()) {
            ListItem() {
              GroupedListSection() {
                this.ChoiceRow(this.query.trim())
              }
            }
          } else if (this.catalogStatus.length > 0) {
            ListItem() {
              if (this.catalogStatus === 'reader_translation_model_catalog_failed') {
                PageErrorState({
                  message: AppStrings.get(this.catalogStatus),
                  retryLabel: $r('app.string.common_retry'),
                  expand: false,
                  retryAction: () => {
                    void this.fetchCatalog(false)
                  },
                })
              } else {
                CardEmptyState({
                  message: AppStrings.get(this.catalogStatus),
                  expand: false,
                })
              }
            }
          }
        }
        }
        .width('100%')
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
    }
    .titleBar(immersiveTitleBar(AppStrings.get('llm_binding_model')))
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    .onReady((context: NavDestinationContext) => {
      const params: LlmModelPickerRouteParams | null =
        context.pathInfo.param as LlmModelPickerRouteParams | null
      if (params === null) {
        return
      }
      this.selectedModelId = params.selectedModelId
      this.requireImage = params.requireImage
      this.commentMode = params.commentMode
      this.onSelect = params.onSelect
      void this.loadAndFetch(params.sourceProfileId)
    })
  }
}
