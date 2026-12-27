import { common } from '@kit.AbilityKit'
import { HdsNavDestination } from '@kit.UIDesignKit'
import {
  AppStrings,
  COMMENT_TRANSLATION_DISPLAY_BILINGUAL,
  COMMENT_TRANSLATION_DISPLAY_REPLACE,
  CommentTranslationService,
  CommentTranslationSettings,
  CommentTranslationSettingsSnapshot,
  CommentTranslationSettingsState,
  ConciseListRow,
  DiagnosticLogger,
  GroupedListSection,
  LLM_CONSUMER_COMMENT_TRANSLATION,
  LLM_REASONING_EFFORT_HIGH,
  LLM_REASONING_EFFORT_LOW,
  LLM_REASONING_EFFORT_MAX,
  LLM_REASONING_EFFORT_MEDIUM,
  LLM_REASONING_EFFORT_MINIMAL,
  LLM_REASONING_EFFORT_NONE,
  LLM_REASONING_EFFORT_XHIGH,
  ListRowDivider,
  LlmConsumerBinding,
  LlmSourceProfile,
  LlmSourceProfileRepository,
  LlmSourceProfilesState,
  SecondaryListScaffold,
  SettingsCheckedMenuItem,
  TextTranslationPromptProfilesState,
  ThemeConstants,
  connectCommentTranslationSettings,
  connectLlmSourceProfiles,
  connectNavStack,
  connectTextTranslationPromptProfiles,
  immersiveTitleBar,
  supportsCommentTranslation,
} from 'shared'
import { LlmModelPickerRouteParams } from './LlmProviderUiHelper'

@ComponentV2
export struct CommentTranslationSettingsPage {
  @Local private settings: CommentTranslationSettingsState = connectCommentTranslationSettings();
  @Local private llmSources: LlmSourceProfilesState = connectLlmSourceProfiles();
  @Local private promptProfiles: TextTranslationPromptProfilesState = connectTextTranslationPromptProfiles();
  @Local private cacheCount: number = 0;
  @Local private clearingCache: boolean = false;
  private scroller: Scroller = new Scroller();
  private stack: NavPathStack = connectNavStack().stack;
  private sourceSelection: number = 0;

  aboutToAppear(): void {
    this.refreshCacheCount()
  }

  aboutToDisappear(): void {
    this.sourceSelection++
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private snapshot(): CommentTranslationSettingsSnapshot {
    const snapshot: CommentTranslationSettingsSnapshot = new CommentTranslationSettingsSnapshot()
    snapshot.enabled = this.settings.enabled
    snapshot.autoTranslate = this.settings.autoTranslate
    snapshot.displayMode = this.settings.displayMode
    snapshot.useGoogleOnly = this.settings.useGoogleOnly
    snapshot.apiUrl = this.settings.apiUrl
    snapshot.apiKey = this.settings.apiKey
    snapshot.model = this.settings.model
    return snapshot
  }

  private save(snapshot: CommentTranslationSettingsSnapshot): void {
    CommentTranslationSettings.save(this.ctx(), snapshot)
  }

  private setEnabled(value: boolean): void {
    const snapshot: CommentTranslationSettingsSnapshot = this.snapshot()
    snapshot.enabled = value
    this.save(snapshot)
  }

  private setAutoTranslate(value: boolean): void {
    const snapshot: CommentTranslationSettingsSnapshot = this.snapshot()
    snapshot.autoTranslate = value
    this.save(snapshot)
  }

  private setUseGoogleOnly(value: boolean): void {
    const snapshot: CommentTranslationSettingsSnapshot = this.snapshot()
    snapshot.useGoogleOnly = value
    this.save(snapshot)
  }

  private setDisplayMode(value: string): void {
    const snapshot: CommentTranslationSettingsSnapshot = this.snapshot()
    snapshot.displayMode = value
    this.save(snapshot)
  }

  private displayModeText(): ResourceStr {
    return this.settings.displayMode === COMMENT_TRANSLATION_DISPLAY_BILINGUAL
      ? $r('app.string.comment_translation_display_bilingual')
      : $r('app.string.comment_translation_display_replace')
  }

  private currentBinding(): LlmConsumerBinding {
    return this.llmSources.commentBinding
  }

  private currentProfile(): LlmSourceProfile | null {
    return this.llmSources.findById(this.currentBinding().sourceProfileId)
  }

  private compatibleSources(): LlmSourceProfile[] {
    const profiles: LlmSourceProfile[] = []
    for (let index: number = 0; index < this.llmSources.profiles.length; index++) {
      const profile: LlmSourceProfile = this.llmSources.profiles[index]
      if (supportsCommentTranslation(profile)) {
        profiles.push(profile)
      }
    }
    return profiles
  }

  private selectedSourceText(): ResourceStr {
    const profile: LlmSourceProfile | null = this.currentProfile()
    return profile === null
      ? $r('app.string.llm_binding_not_configured')
      : profile.displayName
  }

  private bindingHint(
    profile: LlmSourceProfile | null = this.currentProfile(),
    modelId: string = this.currentBinding().modelId,
  ): ResourceStr {
    if (profile === null) {
      return $r('app.string.llm_pick_connection_first')
    }
    if (modelId.length > 0 && profile.modelDisabled(modelId)) {
      return $r('app.string.llm_model_blocked')
    }
    if (!supportsCommentTranslation(profile, modelId)) {
      return $r('app.string.llm_no_model_api')
    }
    return ''
  }

  private selectedModelText(): ResourceStr {
    const modelId: string = this.currentBinding().modelId
    return modelId.length > 0
      ? modelId
      : $r('app.string.llm_binding_not_configured')
  }

  private reasoningEffortOptions(): string[] {
    return [
      '',
      LLM_REASONING_EFFORT_NONE,
      LLM_REASONING_EFFORT_MINIMAL,
      LLM_REASONING_EFFORT_LOW,
      LLM_REASONING_EFFORT_MEDIUM,
      LLM_REASONING_EFFORT_HIGH,
      LLM_REASONING_EFFORT_XHIGH,
      LLM_REASONING_EFFORT_MAX,
    ]
  }

  private reasoningEffortText(reasoningEffort: string = this.currentBinding().reasoningEffort): ResourceStr {
    return reasoningEffort.length === 0
      ? $r('app.string.llm_reasoning_effort_model_default')
      : reasoningEffort
  }

  private selectSource(sourceProfileId: string): void {
    const current: LlmConsumerBinding = this.currentBinding()
    if (sourceProfileId === current.sourceProfileId) {
      return
    }
    const selection: number = ++this.sourceSelection
    const next: LlmConsumerBinding = new LlmConsumerBinding()
    next.consumerId = LLM_CONSUMER_COMMENT_TRANSLATION
    next.sourceProfileId = sourceProfileId
    next.modelId = ''
    next.reasoningEffort = sourceProfileId.length > 0 ? current.reasoningEffort : ''
    // Immediate save: clear model when switching connection (User Decision 2).
    if (sourceProfileId.length === 0) {
      LlmSourceProfileRepository.saveBinding(this.ctx(), next)
        .catch((error: Error) => {
          this.toast($r('app.string.llm_binding_save_failed', error.message))
        })
      return
    }
    const profile: LlmSourceProfile | null = this.llmSources.findById(sourceProfileId)
    if (profile === null) {
      return
    }
    LlmSourceProfileRepository.saveBinding(this.ctx(), next)
      .then(() => {
        if (selection === this.sourceSelection) {
          this.openModelPickerFor(sourceProfileId, '')
        }
      })
      .catch((error: Error) => {
        this.toast($r('app.string.llm_binding_save_failed', error.message))
      })
  }

  private openModelPicker(): void {
    const binding: LlmConsumerBinding = this.currentBinding()
    if (binding.sourceProfileId.length === 0) {
      this.stack.pushPathByName('LlmSourceManager', null)
      return
    }
    this.openModelPickerFor(binding.sourceProfileId, binding.modelId)
  }

  private openModelPickerFor(sourceProfileId: string, selectedModelId: string): void {
    const params: LlmModelPickerRouteParams = new LlmModelPickerRouteParams()
    params.sourceProfileId = sourceProfileId
    params.selectedModelId = selectedModelId
    params.requireImage = false
    params.onSelect = async (modelId: string, selected: LlmSourceProfile): Promise<boolean> => {
      const issue: ResourceStr = this.bindingHint(selected, modelId)
      if (issue !== '') {
        this.toast(issue)
        return false
      }
      const next: LlmConsumerBinding = new LlmConsumerBinding()
      next.consumerId = LLM_CONSUMER_COMMENT_TRANSLATION
      next.sourceProfileId = sourceProfileId
      next.modelId = modelId
      next.reasoningEffort = this.currentBinding().reasoningEffort
      try {
        await LlmSourceProfileRepository.saveBinding(this.ctx(), next, selected)
        return true
      } catch (error) {
        this.toast($r('app.string.llm_binding_save_failed', (error as Error).message))
        return false
      }
    }
    this.stack.pushPathByName('LlmModelPicker', params)
  }

  private selectReasoningEffort(reasoningEffort: string): void {
    const current: LlmConsumerBinding = this.currentBinding()
    if (current.sourceProfileId.length === 0 || current.modelId.length === 0) {
      return
    }
    const next: LlmConsumerBinding = current.copy()
    next.reasoningEffort = reasoningEffort
    LlmSourceProfileRepository.saveBinding(this.ctx(), next)
      .catch((error: Error) => {
        this.toast($r('app.string.llm_binding_save_failed', error.message))
      })
  }

  private refreshCacheCount(): void {
    CommentTranslationService.count(this.ctx())
      .then((count: number) => {
        this.cacheCount = count
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn('comment-translation', 'cache_count_failed', error.message)
      })
  }

  private confirmClearCache(): void {
    if (this.clearingCache) {
      return
    }
    this.getUIContext().showAlertDialog({
      title: $r('app.string.comment_translation_clear_cache'),
      message: $r('app.string.comment_translation_clear_cache_confirm'),
      primaryButton: { value: $r('app.string.common_cancel'), action: () => {} },
      secondaryButton: {
        value: $r('app.string.common_delete'),
        action: () => {
          this.clearCache()
        },
      },
    })
  }

  private clearCache(): void {
    this.clearingCache = true
    CommentTranslationService.clear(this.ctx())
      .then(() => {
        this.cacheCount = 0
        this.toast($r('app.string.comment_translation_cache_cleared'))
      })
      .finally(() => {
        this.clearingCache = false
      })
  }

  private toast(message: ResourceStr): void {
    this.getUIContext().getPromptAction().showToast({ message: message })
  }

  @Builder
  private DisplayModeMenu(select: (action: () => void) => void) {
    Menu() {
      SettingsCheckedMenuItem({
        label: $r('app.string.comment_translation_display_replace'),
        selected: this.settings.displayMode === COMMENT_TRANSLATION_DISPLAY_REPLACE,
        selectAction: () => {
          select(() => {
            this.setDisplayMode(COMMENT_TRANSLATION_DISPLAY_REPLACE)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.comment_translation_display_bilingual'),
        selected: this.settings.displayMode === COMMENT_TRANSLATION_DISPLAY_BILINGUAL,
        selectAction: () => {
          select(() => {
            this.setDisplayMode(COMMENT_TRANSLATION_DISPLAY_BILINGUAL)
          })
        },
      })
    }
  }

  @Builder
  private SourceMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(
        this.compatibleSources(),
        (profile: LlmSourceProfile) => {
          SettingsCheckedMenuItem({
            label: profile.displayName,
            selected: this.currentBinding().sourceProfileId === profile.sourceProfileId,
            selectAction: () => {
              select(() => {
                this.selectSource(profile.sourceProfileId)
              })
            },
          })
        },
        (profile: LlmSourceProfile) => profile.sourceProfileId,
      )
    }
  }

  @Builder
  private ReasoningEffortMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(
        this.reasoningEffortOptions(),
        (reasoningEffort: string) => {
          SettingsCheckedMenuItem({
            label: this.reasoningEffortText(reasoningEffort),
            selected: this.currentBinding().reasoningEffort === reasoningEffort,
            selectAction: () => {
              select(() => {
                this.selectReasoningEffort(reasoningEffort)
              })
            },
          })
        },
        (reasoningEffort: string) => reasoningEffort.length === 0 ? 'model-default' : reasoningEffort,
      )
    }
  }

  build() {
    HdsNavDestination() {
      SecondaryListScaffold({
        scroller: this.scroller,
        bottomPadding: ThemeConstants.SPACE_XL,
        alwaysEnableEdgeSpring: true,
      }) {
        ListItem() {
          GroupedListSection() {
            ConciseListRow({
              title: $r('app.string.comment_translation_enable'),
              subtitle: $r('app.string.comment_translation_enable_hint'),
              leadingIcon: $r('sys.symbol.translate'),
              hasSwitch: true,
              checked: this.settings.enabled,
              switchAction: (value: boolean) => {
                this.setEnabled(value)
              },
            })
            ListRowDivider()
            ConciseListRow({
              title: $r('app.string.comment_translation_auto'),
              subtitle: $r('app.string.comment_translation_auto_hint'),
              leadingIcon: $r('sys.symbol.clock'),
              hasSwitch: true,
              checked: this.settings.autoTranslate,
              isEnabled: this.settings.enabled,
              switchAction: (value: boolean) => {
                this.setAutoTranslate(value)
              },
            })
            ListRowDivider()
            ConciseListRow({
              title: $r('app.string.comment_translation_display_mode'),
              leadingIcon: $r('sys.symbol.textformat'),
              trailingText: this.displayModeText(),
              trailingDropdown: true,
              dropdownMenuEnabled: true,
              dropdownMenuBuilder: (select: (action: () => void) => void) => {
                this.DisplayModeMenu(select)
              },
              isEnabled: this.settings.enabled,
            })
          }
        }
        ListItem() {
          GroupedListSection() {
            ConciseListRow({
              title: $r('app.string.comment_translation_google_only'),
              subtitle: $r('app.string.comment_translation_google_only_hint'),
              leadingIcon: $r('sys.symbol.cloud'),
              hasSwitch: true,
              checked: this.settings.useGoogleOnly,
              isEnabled: this.settings.enabled,
              switchAction: (value: boolean) => {
                this.setUseGoogleOnly(value)
              },
            })
            ListRowDivider()
            if (this.compatibleSources().length > 0) {
              ConciseListRow({
                title: $r('app.string.llm_binding_select_source'),
                leadingIcon: $r('sys.symbol.link'),
                trailingText: this.selectedSourceText(),
                trailingDropdown: true,
                dropdownMenuEnabled: true,
                dropdownMenuBuilder: (select: (action: () => void) => void) => {
                  this.SourceMenu(select)
                },
                isEnabled: this.settings.enabled && !this.settings.useGoogleOnly,
              })
            } else {
              ConciseListRow({
                title: $r('app.string.llm_binding_select_source'),
                subtitle: this.llmSources.profiles.length > 0
                  ? $r('app.string.llm_no_model_api')
                  : $r('app.string.llm_sources_empty'),
                leadingIcon: $r('sys.symbol.link'),
                showChevron: true,
                isEnabled: this.settings.enabled && !this.settings.useGoogleOnly,
                action: () => {
                  this.stack.pushPathByName('LlmSourceManager', null)
                },
              })
            }
            ListRowDivider()
            if (this.currentProfile() !== null) {
              ConciseListRow({
                title: $r('app.string.llm_pick_model'),
                subtitle: this.bindingHint(),
                subtitleMaxLines: 2147483647,
                leadingIcon: $r('sys.symbol.archivebox'),
                trailingText: this.selectedModelText(),
                showChevron: true,
                isEnabled: this.settings.enabled && !this.settings.useGoogleOnly,
                action: () => {
                  this.openModelPicker()
                },
              })
              ListRowDivider()
              ConciseListRow({
                title: $r('app.string.llm_reasoning_effort'),
                leadingIcon: $r('sys.symbol.slider_horizontal_2_square'),
                trailingText: this.reasoningEffortText(),
                trailingDropdown: true,
                dropdownMenuEnabled: true,
                dropdownMenuBuilder: (select: (action: () => void) => void) => {
                  this.ReasoningEffortMenu(select)
                },
                isEnabled: this.settings.enabled && !this.settings.useGoogleOnly &&
                  this.currentBinding().modelId.length > 0,
              })
            } else {
              ConciseListRow({
                title: $r('app.string.llm_pick_model'),
                leadingIcon: $r('sys.symbol.archivebox'),
                trailingText: $r('app.string.llm_pick_connection_first'),
                showChevron: false,
                isEnabled: this.settings.enabled && !this.settings.useGoogleOnly,
              })
            }
            ListRowDivider()
            ConciseListRow({
              title: $r('app.string.llm_binding_manage_sources'),
              leadingIcon: $r('sys.symbol.gearshape'),
              showChevron: true,
              action: () => {
                this.stack.pushPathByName('LlmSourceManager', null)
              },
            })
            ListRowDivider()
            ConciseListRow({
              title: $r('app.string.comment_translation_prompt_profile'),
              subtitle: $r('app.string.comment_translation_prompt_profile_hint'),
              leadingIcon: $r('sys.symbol.textformat'),
              trailingText: this.promptProfiles.selectedProfile().displayName,
              showChevron: true,
              action: () => {
                this.stack.pushPathByName('TextTranslationPromptProfiles', null)
              },
            })
          }
        }
        ListItem() {
          GroupedListSection() {
            ConciseListRow({
              title: $r('app.string.comment_translation_clear_cache'),
              subtitle: $r('app.string.comment_translation_cache_entries', this.cacheCount),
              leadingIcon: $r('sys.symbol.trash'),
              destructive: true,
              showChevron: false,
              isEnabled: !this.clearingCache,
              action: () => {
                this.confirmClearCache()
              },
            })
          }
        }
      }
    }
    .titleBar(immersiveTitleBar(AppStrings.get('comment_translation_settings_title')))
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }
}
