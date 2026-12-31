import { common } from '@kit.AbilityKit'
import { KeyboardAvoidMode } from '@kit.ArkUI'
import { HdsNavDestination } from '@kit.UIDesignKit'
import {
  AppModalScaffold,
  AppStrings,
  COMIC_TRANSLATION_DEFAULT_SOURCE_LANGUAGE,
  COMIC_TRANSLATION_DEFAULT_TARGET_LANGUAGE,
  COMIC_TRANSLATION_SOURCE_LANGUAGES,
  COMIC_TRANSLATION_TARGET_LANGUAGES,
  COMIC_VISUAL_ROUTE_KOHARU,
  COMIC_VISUAL_ROUTE_LOCAL,
  COMIC_VISUAL_ROUTE_SELF_HOSTED,
  COMIC_VISUAL_ROUTE_TORII,
  ComicTranslationConfiguration,
  ComicTranslationConfigurations,
  ComicTranslationConfigurationsSnapshot,
  ComicTranslationLanguageSettings,
  ComicVisualProviderSettings,
  ComicVisualProviderSettingsSnapshot,
  ComicTranslationLiveEvaluationReport,
  ComicTranslationLiveEvaluationService,
  ComicTranslationModelService,
  ConciseListRow,
  DiagnosticLogger,
  GroupedListSection,
  KoharuWholePageRenderBackend,
  LLM_CONSUMER_MANGA_TRANSLATION,
  LLM_REASONING_EFFORT_HIGH,
  LLM_REASONING_EFFORT_LOW,
  LLM_REASONING_EFFORT_MAX,
  LLM_REASONING_EFFORT_MEDIUM,
  LLM_REASONING_EFFORT_MINIMAL,
  LLM_REASONING_EFFORT_NONE,
  LLM_REASONING_EFFORT_XHIGH,
  LlmConsumerBinding,
  LlmSourceProfile,
  LlmSourceProfileRepository,
  LlmSourceProfilesState,
  MAX_COMIC_TRANSLATION_CONFIGURATION_NAME,
  MAX_COMIC_TRANSLATION_CONFIGURATIONS,
  MangaRenderingServiceSettings,
  MangaRenderingServiceSettingsSnapshot,
  MangaTranslatorUiAccount,
  MangaTranslatorUiAccountStore,
  MangaTranslatorUiSessionService,
  MangaTranslatorUiWholePageBackend,
  SecondaryListScaffold,
  SectionHeader,
  SettingsTextField,
  SettingsCheckedMenuItem,
  TORII_DEFAULT_MODEL_ID,
  TORII_FONT_NOTO,
  ThemeConstants,
  ListRowDivider,
  ToriiFontCatalog,
  ToriiFontOption,
  ToriiCreditsService,
  ToriiCreditsSnapshot,
  ToriiTranslatorModel,
  ToriiTranslatorModelCatalog,
  ToriiWholePageLiveEvaluationReport,
  ToriiWholePageLiveEvaluationService,
  ToriiWholePageCredential,
  ToriiWholePageSecretStore,
  appSheetOptions,
  connectLlmSourceProfiles,
  connectNavStack,
  immersiveTitleBar,
  supportsMangaTranslation,
} from 'shared'
import { LlmModelPickerRouteParams } from './LlmProviderUiHelper'
import {
  KOHARU_GUIDE_FILE,
  loadMangaGuideMarkdown,
  MANGA_TRANSLATOR_GUIDE_FILE,
  MangaTranslationGuideSheet,
} from './MangaTranslationGuideSheet'
import { ToriiWholePageLiveEvaluationRouteParams } from './ToriiWholePageLiveEvaluationPage'

// The active configuration shares one set of local stores across page instances.
// A reopened page must wait for the previous page's exit save, and a switch
// must keep its save, activation and reload together even when storage is slow.
let visualOperations: Promise<void> = Promise.resolve()

function orderedVisualOperation<T>(work: () => Promise<T>): Promise<T> {
  const result = visualOperations.then(work)
  visualOperations = result.then((): void => {}, (): void => {})
  return result
}

@ComponentV2
export struct ComicTranslationSettingsPage {
  @Local private llmSources: LlmSourceProfilesState = connectLlmSourceProfiles();
  @Local private configSnapshot: ComicTranslationConfigurationsSnapshot =
    new ComicTranslationConfigurationsSnapshot();
  @Local private configNameSheetShown: boolean = false;
  @Local private configNameCreating: boolean = false;
  @Local private configNameDraft: string = '';
  @Local private configBusy: boolean = false;
  @Local private liveEvaluationRunning: boolean = false;
  @Local private liveEvaluationReport: ComicTranslationLiveEvaluationReport | null = null;
  @Local private visualRoute: string = COMIC_VISUAL_ROUTE_LOCAL;
  @Local private sourceLanguageDraft: string = COMIC_TRANSLATION_DEFAULT_SOURCE_LANGUAGE;
  @Local private targetLanguageDraft: string = COMIC_TRANSLATION_DEFAULT_TARGET_LANGUAGE;
  @Local private multimodalTranslationEnabled: boolean = true;
  @Local private selfHostedUrlDraft: string = '';
  @Local private selfHostedUsernameDraft: string = '';
  @Local private selfHostedPasswordDraft: string = '';
  @Local private selfHostedUrlDirty: boolean = false;
  @Local private selfHostedCredentialDirty: boolean = false;
  @Local private selfHostedChecking: boolean = false;
  @Local private selfHostedStatus: string = '';
  @Local private koharuUrlDraft: string = '';
  @Local private koharuTokenDraft: string = '';
  @Local private koharuChecking: boolean = false;
  @Local private koharuStatus: string = '';
  @Local private toriiModelId: string = TORII_DEFAULT_MODEL_ID;
  @Local private toriiFontId: string = TORII_FONT_NOTO;
  @Local private toriiApiKeyDraft: string = '';
  @Local private toriiCredits: ToriiCreditsSnapshot | null = null;
  @Local private toriiCreditsRefreshing: boolean = false;
  @Local private toriiLiveEvaluationRunning: boolean = false;
  @Local private toriiLiveEvaluationReport: ToriiWholePageLiveEvaluationReport | null = null;
  @Local private visualSettingsLoaded: boolean = false;
  @Local private localDetectorInstalled: boolean = false;
  @Local private localDetectorBusy: boolean = false;
  @Local private guideShown: boolean = false;
  @Local private guideFile: string = '';
  @Local private guideMarkdown: string = '';
  private scroller: Scroller = new Scroller();
  private stack: NavPathStack = connectNavStack().stack;

  aboutToAppear(): void {
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE)
    void this.loadVisualSettings()
    this.refreshLocalDetector()
  }

  aboutToDisappear(): void {
    if (this.visualSettingsLoaded) {
      void this.persistVisualSettings(false)
    }
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.OFFSET)
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private loadVisualSettings(): Promise<void> {
    const context = this.ctx()
    return orderedVisualOperation(() => this.readVisualSettings(context))
  }

  private async readVisualSettings(context: common.UIAbilityContext): Promise<void> {
    this.visualSettingsLoaded = false
    try {
      const configs: ComicTranslationConfigurationsSnapshot =
        await ComicTranslationConfigurations.load(context)
      this.configSnapshot = configs
      const snapshot: ComicVisualProviderSettingsSnapshot =
        await ComicVisualProviderSettings.load(context)
      const credential: ToriiWholePageCredential =
        await ToriiWholePageSecretStore.read(context)
      const selfHostedSettings: MangaRenderingServiceSettingsSnapshot =
        await MangaRenderingServiceSettings.load(context)
      const selfHostedAccount: MangaTranslatorUiAccount =
        await MangaTranslatorUiAccountStore.read(context)
      const koharuToken: string = await ComicVisualProviderSettings.readKoharuToken(context)
      this.visualRoute = snapshot.route
      this.sourceLanguageDraft = snapshot.sourceLanguage
      this.targetLanguageDraft = snapshot.targetLanguage
      this.multimodalTranslationEnabled = snapshot.multimodalTranslationEnabled
      this.koharuUrlDraft = snapshot.koharuUrl
      this.koharuTokenDraft = koharuToken
      this.koharuStatus = ''
      this.selfHostedUrlDraft = selfHostedSettings.baseUrl
      this.selfHostedUsernameDraft = selfHostedAccount.username
      this.selfHostedPasswordDraft = selfHostedAccount.password
      this.selfHostedUrlDirty = false
      this.selfHostedCredentialDirty = false
      this.selfHostedStatus = ''
      this.toriiModelId = snapshot.toriiModelId
      this.toriiFontId = ToriiFontCatalog.effectiveFontId(
        snapshot.toriiFontId,
        snapshot.targetLanguage,
      )
      this.toriiApiKeyDraft = credential.toriiApiKey
      this.toriiCredits = await ToriiCreditsService.cached(
        context,
        credential.toriiApiKey,
      )
      this.liveEvaluationReport = null
      this.toriiLiveEvaluationReport = null
      this.visualSettingsLoaded = true
      if (snapshot.route === COMIC_VISUAL_ROUTE_TORII) {
        this.refreshToriiCredits()
      }
    } catch (error) {
      DiagnosticLogger.warn(
        'comic-translation',
        'visual_settings_load_failed',
        (error as Error).message,
      )
      this.toast($r('app.string.comic_torii_save_failed', (error as Error).message))
    }
  }

  private persistVisualSettings(showFailureToast: boolean = true): Promise<boolean> {
    if (!this.visualSettingsLoaded) return Promise.resolve(false)
    const context = this.ctx()
    const owner = this.configSnapshot.activeId
    return orderedVisualOperation(async (): Promise<boolean> => {
      if (!this.visualSettingsLoaded || owner !== this.configSnapshot.activeId) return false
      return this.saveVisualSettings(context, showFailureToast)
    })
  }

  private async saveBeforeActivation(context: common.UIAbilityContext): Promise<boolean> {
    if (!this.visualSettingsLoaded) return true
    // Edits made while flushing the old configuration still belong to it.
    let key: string
    do {
      key = this.toriiApiKeyDraft.trim()
      if (!await this.saveVisualSettings(context, true)) return false
    } while (this.toriiApiKeyDraft.trim() !== key)
    return true
  }

  private async saveVisualSettings(context: common.UIAbilityContext, showFailureToast: boolean): Promise<boolean> {
    const snapshot: ComicVisualProviderSettingsSnapshot =
      new ComicVisualProviderSettingsSnapshot()
    snapshot.route = this.visualRoute
    snapshot.sourceLanguage = this.sourceLanguageDraft
    snapshot.targetLanguage = this.targetLanguageDraft
    snapshot.multimodalTranslationEnabled = this.multimodalTranslationEnabled
    snapshot.toriiModelId = this.toriiModelId
    snapshot.toriiFontId = this.toriiFontId
    snapshot.koharuUrl = this.koharuUrlDraft.trim()
    const credential: ToriiWholePageCredential = new ToriiWholePageCredential()
    const draft = this.toriiApiKeyDraft
    credential.toriiApiKey = draft.trim()
    const koharuToken = this.koharuTokenDraft
    try {
      await ComicVisualProviderSettings.save(context, snapshot)
      await ComicVisualProviderSettings.saveKoharuToken(context, koharuToken)
      await ToriiWholePageSecretStore.save(context, credential)
      // Normalize only the draft that was saved. The field stays editable during I/O.
      if (this.toriiApiKeyDraft === draft) this.toriiApiKeyDraft = credential.toriiApiKey
    } catch (error) {
      DiagnosticLogger.warn(
        'comic-translation',
        'visual_settings_save_failed',
        (error as Error).message,
      )
      if (showFailureToast) {
        this.toast($r('app.string.comic_torii_save_failed', (error as Error).message))
      }
      return false
    }
    if (!await this.persistSelfHostedDrafts(context, showFailureToast)) {
      return false
    }
    try {
      await ComicTranslationConfigurations.syncActive(context)
      this.configSnapshot = await ComicTranslationConfigurations.load(context)
    } catch (error) {
      DiagnosticLogger.warn(
        'comic-translation',
        'visual_settings_sync_failed',
        (error as Error).message,
      )
      if (showFailureToast) {
        this.toast($r('app.string.comic_torii_save_failed', (error as Error).message))
      }
      return false
    }
    return true
  }

  private async persistSelfHostedDrafts(context: common.UIAbilityContext, showFailureToast: boolean): Promise<boolean> {
    if (!this.visualSettingsLoaded ||
      (!this.selfHostedUrlDirty && !this.selfHostedCredentialDirty)) {
      return true
    }
    try {
      const snapshot: MangaRenderingServiceSettingsSnapshot =
        new MangaRenderingServiceSettingsSnapshot()
      snapshot.baseUrl = this.selfHostedUrlDraft.trim()
      await MangaRenderingServiceSettings.save(context, snapshot)
      if (this.selfHostedCredentialDirty) {
        const account: MangaTranslatorUiAccount = this.selfHostedDraftAccount()
        await MangaTranslatorUiAccountStore.save(context, account)
        MangaTranslatorUiSessionService.clearCachedSessions()
        this.selfHostedUsernameDraft = account.username
        this.selfHostedPasswordDraft = account.password
      }
      this.selfHostedUrlDirty = false
      this.selfHostedCredentialDirty = false
      const stored: MangaRenderingServiceSettingsSnapshot =
        await MangaRenderingServiceSettings.load(context)
      this.selfHostedUrlDraft = stored.baseUrl
      return true
    } catch (error) {
      DiagnosticLogger.warn(
        'comic-translation',
        'render_service_save_failed',
        (error as Error).message,
      )
      if (showFailureToast) {
        this.toast($r('app.string.comic_render_service_save_failed', (error as Error).message))
      }
      return false
    }
  }

  private selfHostedDraftAccount(): MangaTranslatorUiAccount {
    if (this.selfHostedUsernameDraft.length === 0 && this.selfHostedPasswordDraft.length === 0) {
      return new MangaTranslatorUiAccount()
    }
    return MangaTranslatorUiAccount.account(
      this.selfHostedUsernameDraft,
      this.selfHostedPasswordDraft,
    )
  }

  private refreshLocalDetector(): void {
    ComicTranslationModelService.isInstalled(this.ctx())
      .then((installed: boolean) => {
        this.localDetectorInstalled = installed
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn(
          'comic-translation',
          'local_detector_state_failed',
          error.message,
        )
      })
  }

  private localDetectorTrailingText(): ResourceStr {
    if (this.localDetectorBusy) {
      return $r('app.string.comic_local_detector_downloading')
    }
    return this.localDetectorInstalled
      ? $r('app.string.settings_reader_super_resolution_system_ready')
      : ''
  }

  private localDetectorActionText(): ResourceStr {
    return this.localDetectorInstalled
      ? $r('app.string.comic_local_detector_remove')
      : $r('app.string.comic_local_detector_install')
  }

  private manageLocalDetector(): void {
    if (this.localDetectorBusy) {
      return
    }
    if (this.localDetectorInstalled) {
      this.getUIContext().showAlertDialog({
        title: $r('app.string.comic_local_detector_remove_title'),
        message: $r('app.string.comic_local_detector_remove_message'),
        primaryButton: {
          value: $r('app.string.common_cancel'),
          action: () => {},
        },
        secondaryButton: {
          value: $r('app.string.comic_local_detector_remove'),
          action: () => {
            ComicTranslationModelService.remove(this.ctx())
            this.localDetectorInstalled = false
            this.toast($r('app.string.comic_local_detector_removed'))
          },
        },
      })
      return
    }
    this.getUIContext().showAlertDialog({
      title: $r('app.string.comic_local_detector_install_title'),
      message: $r('app.string.comic_local_detector_install_message'),
      primaryButton: {
        value: $r('app.string.common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: $r('app.string.comic_local_detector_install'),
        action: () => {
          this.installLocalDetector()
        },
      },
    })
  }

  private async installLocalDetector(): Promise<void> {
    if (this.localDetectorBusy) {
      return
    }
    this.localDetectorBusy = true
    try {
      await ComicTranslationModelService.install(this.ctx())
      this.localDetectorInstalled = true
      this.toast($r('app.string.comic_local_detector_install_success'))
    } catch (error) {
      // The service fails over across several sources, so the message carries which asset and which
      // failure ended the chain. Without it the user only sees "download failed" and cannot tell a
      // dead host from a slow link, which is what made this unactionable in the field.
      const reason: string = (error as Error).message
      DiagnosticLogger.warn(
        'comic-translation',
        'local_detector_install_failed',
        reason,
      )
      this.toast($r('app.string.comic_local_detector_install_failed', reason))
    } finally {
      this.localDetectorBusy = false
    }
  }

  private configTitle(config: ComicTranslationConfiguration): string {
    const name: string = config.configurationName.trim()
    return name.length > 0 ? name : AppStrings.get('comic_translation_configuration_default')
  }

  private routeLabelFor(route: string): string {
    if (route === COMIC_VISUAL_ROUTE_KOHARU) {
      return AppStrings.get('comic_visual_route_koharu')
    }
    if (route === COMIC_VISUAL_ROUTE_TORII) {
      return AppStrings.get('comic_visual_route_torii')
    }
    if (route === COMIC_VISUAL_ROUTE_SELF_HOSTED) {
      return AppStrings.get('comic_visual_route_self_hosted')
    }
    return AppStrings.get('comic_visual_route_local')
  }

  private async switchConfiguration(targetId: string): Promise<void> {
    if (this.configBusy || targetId === this.configSnapshot.activeId) {
      return
    }
    const context = this.ctx()
    this.configBusy = true
    try {
      await orderedVisualOperation(async (): Promise<void> => {
        if (!await this.saveBeforeActivation(context)) {
          return
        }
        this.configSnapshot = await ComicTranslationConfigurations.switchTo(context, targetId)
        this.liveEvaluationReport = null
        this.toriiLiveEvaluationReport = null
        this.koharuStatus = ''
        await this.readVisualSettings(context)
      })
    } catch (error) {
      this.toast((error as Error).message)
    } finally {
      this.configBusy = false
    }
  }

  private openConfigurationSheet(create: boolean): void {
    if (this.configBusy) {
      return
    }
    if (create && this.configSnapshot.items.length >= MAX_COMIC_TRANSLATION_CONFIGURATIONS) {
      return
    }
    this.configNameCreating = create
    this.configNameDraft = create ? '' : this.configTitle(this.configSnapshot.active())
    this.configNameSheetShown = true
  }

  private async submitConfigurationName(): Promise<void> {
    const name: string = ComicTranslationConfigurations.normalizeName(this.configNameDraft)
    if (name.length === 0 || this.configBusy) {
      return
    }
    const context = this.ctx()
    this.configBusy = true
    try {
      await orderedVisualOperation(async (): Promise<void> => {
        if (this.configNameCreating) {
          if (!await this.saveBeforeActivation(context)) {
            return
          }
          this.configSnapshot = await ComicTranslationConfigurations.create(context, name)
          this.liveEvaluationReport = null
          this.toriiLiveEvaluationReport = null
          this.koharuStatus = ''
          await this.readVisualSettings(context)
        } else {
          this.configSnapshot = await ComicTranslationConfigurations.rename(
            context,
            this.configSnapshot.activeId,
            name,
          )
        }
        this.configNameSheetShown = false
      })
    } catch (error) {
      this.toast((error as Error).message)
    } finally {
      this.configBusy = false
    }
  }

  private confirmDeleteConfiguration(): void {
    if (this.configBusy || this.configSnapshot.items.length <= 1) {
      return
    }
    const active: ComicTranslationConfiguration = this.configSnapshot.active()
    this.getUIContext().showAlertDialog({
      title: AppStrings.get('comic_translation_configuration_delete'),
      message: AppStrings.format(
        'comic_translation_configuration_delete_message',
        this.configTitle(active),
      ),
      primaryButton: { value: AppStrings.get('common_cancel'), action: () => {} },
      secondaryButton: {
        value: AppStrings.get('common_delete'),
        action: () => {
          void this.deleteActiveConfiguration(active.configurationId)
        },
      },
    })
  }

  private async deleteActiveConfiguration(id: string): Promise<void> {
    if (this.configBusy) {
      return
    }
    const context = this.ctx()
    this.configBusy = true
    try {
      await orderedVisualOperation(async (): Promise<void> => {
        this.configSnapshot = await ComicTranslationConfigurations.remove(context, id)
        this.liveEvaluationReport = null
        this.toriiLiveEvaluationReport = null
        this.koharuStatus = ''
        await this.readVisualSettings(context)
      })
    } catch (error) {
      this.toast((error as Error).message)
    } finally {
      this.configBusy = false
    }
  }

  @Builder
  private ConfigurationMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(
        this.configSnapshot.items,
        (item: ComicTranslationConfiguration) => {
          SettingsCheckedMenuItem({
            label: `${this.configTitle(item)} · ${this.routeLabelFor(item.route)}`,
            selected: this.configSnapshot.activeId === item.configurationId,
            selectAction: () => {
              select(() => {
                void this.switchConfiguration(item.configurationId)
              })
            },
          })
        },
        (item: ComicTranslationConfiguration) => item.configurationId,
      )
    }
  }

  @Builder
  private ConfigurationNameSheet() {
    AppModalScaffold({
      title: AppStrings.get(this.configNameCreating
        ? 'comic_translation_configuration_add'
        : 'comic_translation_configuration_rename'),
      showConfirmAction: true,
      confirmEnabled: ComicTranslationConfigurations.normalizeName(this.configNameDraft).length > 0 &&
        !this.configBusy,
      closeAction: () => {
        this.configNameSheetShown = false
      },
      confirmAction: () => {
        void this.submitConfigurationName()
      },
    }) {
      ListItem() {
        GroupedListSection({ inModal: true }) {
          SettingsTextField({
            inputHeight: ThemeConstants.COMPACT_FORM_INPUT_HEIGHT,
            label: $r('app.string.comic_translation_configuration_name'),
            value: this.configNameDraft,
            placeholder: $r('app.string.comic_translation_configuration_default'),
            onChange: (value: string) => {
              this.configNameDraft = value.replace(/[\r\n\t]/g, '')
                .slice(0, MAX_COMIC_TRANSLATION_CONFIGURATION_NAME)
            },
          })
        }
      }
    }
  }

  private visualRouteText(): ResourceStr {
    if (this.visualRoute === COMIC_VISUAL_ROUTE_KOHARU) {
      return $r('app.string.comic_visual_route_koharu')
    }
    if (this.visualRoute === COMIC_VISUAL_ROUTE_TORII) {
      return $r('app.string.comic_visual_route_torii')
    }
    if (this.visualRoute === COMIC_VISUAL_ROUTE_SELF_HOSTED) {
      return $r('app.string.comic_visual_route_self_hosted')
    }
    return $r('app.string.comic_visual_route_local')
  }

  private languageLabel(language: string): string {
    return AppStrings.get('reader_translation_language_' + language.replace('-', '_'))
  }

  private selectSourceLanguage(language: string): void {
    if (language === this.sourceLanguageDraft) {
      return
    }
    this.sourceLanguageDraft = language
    this.liveEvaluationReport = null
    void this.persistVisualSettings(true)
  }

  private selectTargetLanguage(language: string): void {
    if (language === this.targetLanguageDraft) {
      return
    }
    this.targetLanguageDraft = language
    this.toriiFontId = ToriiFontCatalog.effectiveFontId(this.toriiFontId, language)
    this.liveEvaluationReport = null
    this.toriiLiveEvaluationReport = null
    void this.persistVisualSettings(true)
  }

  private async checkSelfHostedConnection(): Promise<void> {
    if (this.selfHostedChecking || this.selfHostedUrlDraft.trim().length === 0 ||
      this.selfHostedUsernameDraft.length === 0 || this.selfHostedPasswordDraft.length === 0) {
      return
    }
    if (!await this.persistVisualSettings(true)) {
      return
    }
    this.selfHostedChecking = true
    this.selfHostedStatus = AppStrings.get('comic_render_service_check_running')
    try {
      const backend: MangaTranslatorUiWholePageBackend = new MangaTranslatorUiWholePageBackend(
        this.ctx(),
        this.selfHostedUrlDraft.trim(),
        this.selfHostedUsernameDraft.trim(),
        this.selfHostedPasswordDraft,
      )
      await backend.checkConnection()
      this.selfHostedStatus = AppStrings.get('comic_render_service_check_success')
    } catch (error) {
      DiagnosticLogger.warn(
        'comic-translation',
        'render_service_check_failed',
        (error as Error).message,
      )
      this.selfHostedStatus = AppStrings.get('comic_render_service_check_failed')
    } finally {
      this.selfHostedChecking = false
    }
  }

  private async checkKoharuConnection(): Promise<void> {
    if (this.koharuChecking || this.koharuUrlDraft.trim().length === 0) {
      return
    }
    if (!await this.persistVisualSettings(true)) {
      return
    }
    this.koharuChecking = true
    this.koharuStatus = AppStrings.get('comic_koharu_checking')
    try {
      const backend: KoharuWholePageRenderBackend = new KoharuWholePageRenderBackend(
        this.ctx(),
        this.koharuUrlDraft.trim(),
        this.koharuTokenDraft.trim(),
      )
      await backend.checkConnection()
      this.koharuStatus = AppStrings.get('comic_koharu_check_success')
    } catch (error) {
      DiagnosticLogger.warn(
        'comic-translation',
        'koharu_connection_failed',
        (error as Error).message,
      )
      this.koharuStatus = AppStrings.get('comic_render_service_check_failed')
    } finally {
      this.koharuChecking = false
    }
  }

  private async openGuide(file: string): Promise<void> {
    this.guideFile = file
    this.guideMarkdown = ''
    this.guideShown = true
    try {
      const markdown: string = await loadMangaGuideMarkdown(this.ctx(), file)
      if (this.guideShown && this.guideFile === file) {
        this.guideMarkdown = markdown
      }
    } catch (error) {
      DiagnosticLogger.warn(
        'comic-translation',
        'guide_load_failed',
        (error as Error).message,
      )
      if (this.guideShown && this.guideFile === file) {
        this.toast($r('app.string.comic_render_service_guide_failed'))
      }
    }
  }

  @Builder
  private GuideSheet() {
    MangaTranslationGuideSheet({
      guideFile: this.guideFile,
      guideMarkdown: this.guideMarkdown,
      onClose: () => {
        this.guideShown = false
      },
    })
  }

  private selectVisualRoute(route: string): void {
    if (route === this.visualRoute) {
      return
    }
    if (route === COMIC_VISUAL_ROUTE_TORII) {
      this.getUIContext().showAlertDialog({
        title: $r('app.string.comic_visual_route_torii_confirm_title'),
        message: $r('app.string.comic_visual_route_torii_confirm'),
        primaryButton: {
          value: $r('app.string.common_cancel'),
          action: () => {},
        },
        secondaryButton: {
          value: $r('app.string.common_ok'),
          action: () => {
            this.applyVisualRoute(COMIC_VISUAL_ROUTE_TORII)
          },
        },
      })
      return
    }
    if (route === COMIC_VISUAL_ROUTE_SELF_HOSTED) {
      this.getUIContext().showAlertDialog({
        title: $r('app.string.comic_visual_route_self_hosted_confirm_title'),
        message: $r('app.string.comic_visual_route_self_hosted_confirm'),
        primaryButton: {
          value: $r('app.string.common_cancel'),
          action: () => {},
        },
        secondaryButton: {
          value: $r('app.string.common_ok'),
          action: () => {
            this.applyVisualRoute(COMIC_VISUAL_ROUTE_SELF_HOSTED)
          },
        },
      })
      return
    }
    if (route === COMIC_VISUAL_ROUTE_KOHARU) {
      this.applyVisualRoute(COMIC_VISUAL_ROUTE_KOHARU)
      return
    }
    this.applyVisualRoute(COMIC_VISUAL_ROUTE_LOCAL)
  }

  private applyVisualRoute(route: string): void {
    this.visualRoute = route
    this.selfHostedStatus = ''
    this.koharuStatus = ''
    this.liveEvaluationReport = null
    this.toriiLiveEvaluationReport = null
    void this.persistVisualSettings(true)
    if (route === COMIC_VISUAL_ROUTE_TORII) {
      this.refreshToriiCredits()
    }
  }

  private toriiModels(): ToriiTranslatorModel[] {
    return ToriiTranslatorModelCatalog.all()
  }

  private toriiModelText(): string {
    const model: ToriiTranslatorModel | null =
      ToriiTranslatorModelCatalog.find(this.toriiModelId)
    if (model === null) {
      return this.toriiModelId
    }
    return `${model.displayName} · ${model.baseCredits}+`
  }

  private selectToriiModel(modelId: string): void {
    this.toriiModelId = modelId
    this.liveEvaluationReport = null
    this.toriiLiveEvaluationReport = null
    void this.persistVisualSettings(true)
  }

  private toriiFontText(): string {
    return ToriiFontCatalog.displayName(this.toriiFontId)
  }

  private toriiFonts(): ToriiFontOption[] {
    return ToriiFontCatalog.forTargetLanguage(this.targetLanguageDraft)
  }

  private selectToriiFont(fontId: string): void {
    if (!ToriiFontCatalog.supports(fontId, this.targetLanguageDraft)) {
      return
    }
    this.toriiFontId = fontId
    this.liveEvaluationReport = null
    this.toriiLiveEvaluationReport = null
    void this.persistVisualSettings(true)
  }

  private refreshToriiCredits(): void {
    const apiKey: string = this.toriiApiKeyDraft.trim()
    if (apiKey.length === 0 || this.toriiCreditsRefreshing) {
      return
    }
    this.toriiCreditsRefreshing = true
    ToriiCreditsService.fetch(apiKey)
      .then((snapshot: ToriiCreditsSnapshot): Promise<void> => {
        if (this.toriiApiKeyDraft.trim() !== apiKey) {
          return Promise.resolve()
        }
        this.toriiCredits = snapshot
        return ToriiCreditsService.saveCached(this.ctx(), apiKey, snapshot)
      })
      .catch((error: Error) => {
        DiagnosticLogger.warn(
          'comic-translation',
          'torii_credits_failed',
          error.message,
        )
        if (this.toriiApiKeyDraft.trim() === apiKey) {
          this.toast($r('app.string.comic_torii_credits_failed'))
        }
      })
      .finally(() => {
        this.toriiCreditsRefreshing = false
      })
  }

  private toriiCreditsText(): string {
    if (this.toriiCredits === null) {
      return ''
    }
    return this.toriiCredits.credits.toFixed(2).replace(/\.00$/, '')
  }

  private toriiLiveEvaluationTrailingText(): ResourceStr {
    if (this.toriiLiveEvaluationReport === null) {
      return $r('app.string.comic_torii_live_evaluation_pages')
    }
    return this.toriiLiveEvaluationReport.passed()
      ? $r('app.string.comic_torii_live_evaluation_view')
      : $r('app.string.comic_torii_live_evaluation_pages')
  }

  private toriiLiveEvaluationFailureMessage(
    report: ToriiWholePageLiveEvaluationReport,
  ): string {
    const page: string = report.failedPageIndex >= 0
      ? `P${report.failedPageIndex + 1}`
      : 'setup'
    const detail: string = report.errorDetail.length > 0
      ? `\n${report.errorDetail}`
      : ''
    return `${page} · ${report.errorCode || 'failed'}${detail}`
  }

  private openToriiLiveEvaluation(): void {
    if (this.toriiLiveEvaluationRunning) {
      return
    }
    if (this.toriiLiveEvaluationReport !== null) {
      if (!this.toriiLiveEvaluationReport.passed()) {
        this.showToriiLiveEvaluationFailure(this.toriiLiveEvaluationReport)
        return
      }
      const params: ToriiWholePageLiveEvaluationRouteParams =
        new ToriiWholePageLiveEvaluationRouteParams()
      params.report = this.toriiLiveEvaluationReport
      this.stack.pushPathByName('ToriiWholePageLiveEvaluation', params)
      return
    }
    this.getUIContext().showAlertDialog({
      title: $r('app.string.comic_translation_live_evaluation_title'),
      message: $r('app.string.comic_translation_live_evaluation_confirm'),
      primaryButton: {
        value: $r('app.string.common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: $r('app.string.comic_translation_live_evaluation_start'),
        action: () => {
          this.runToriiLiveEvaluation()
        },
      },
    })
  }

  private toriiReady(): boolean {
    return this.toriiApiKeyDraft.trim().length > 0
  }

  private async runToriiLiveEvaluation(): Promise<void> {
    if (this.toriiLiveEvaluationRunning || !this.toriiReady()) {
      return
    }
    this.toriiLiveEvaluationRunning = true
    this.toriiLiveEvaluationReport = null
    try {
      if (!await this.persistVisualSettings(true)) {
        return
      }
      const report: ToriiWholePageLiveEvaluationReport =
        await ToriiWholePageLiveEvaluationService.run(this.ctx())
      this.toriiLiveEvaluationReport = report
      this.refreshToriiCredits()
      if (report.passed()) {
        const params: ToriiWholePageLiveEvaluationRouteParams =
          new ToriiWholePageLiveEvaluationRouteParams()
        params.report = report
        this.stack.pushPathByName('ToriiWholePageLiveEvaluation', params)
      } else {
        this.showToriiLiveEvaluationFailure(report)
      }
    } catch (error) {
      DiagnosticLogger.warn(
        'comic-translation',
        'torii_live_evaluation_failed',
        (error as Error).message,
      )
      this.toast($r('app.string.comic_translation_live_evaluation_not_passed'))
    } finally {
      this.toriiLiveEvaluationRunning = false
    }
  }

  private showToriiLiveEvaluationFailure(
    report: ToriiWholePageLiveEvaluationReport,
  ): void {
    this.getUIContext().showAlertDialog({
      title: $r('app.string.comic_torii_live_evaluation_failed_short'),
      message: this.toriiLiveEvaluationFailureMessage(report),
      primaryButton: {
        value: $r('app.string.common_ok'),
        action: () => {},
      },
    })
  }

  private currentBinding(): LlmConsumerBinding {
    return this.llmSources.mangaBinding
  }

  private currentProfile(): LlmSourceProfile | null {
    return this.llmSources.findById(this.currentBinding().sourceProfileId)
  }

  private compatibleSources(): LlmSourceProfile[] {
    const profiles: LlmSourceProfile[] = []
    for (let index: number = 0; index < this.llmSources.profiles.length; index++) {
      const profile: LlmSourceProfile = this.llmSources.profiles[index]
      if (supportsMangaTranslation(profile, false)) {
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

  private selectedModelText(): ResourceStr {
    const modelId: string = this.currentBinding().modelId
    return modelId.length > 0
      ? modelId
      : $r('app.string.llm_binding_not_configured')
  }

  private bindingHint(
    profile: LlmSourceProfile | null = this.currentProfile(),
    modelId: string = this.currentBinding().modelId,
    requireImage: boolean = this.multimodalTranslationEnabled,
  ): ResourceStr {
    if (profile === null) {
      return $r('app.string.llm_pick_connection_first')
    }
    if (modelId.length > 0 && profile.modelDisabled(modelId)) {
      return $r('app.string.llm_model_blocked')
    }
    if (!supportsMangaTranslation(profile, false, modelId)) {
      return $r('app.string.llm_no_model_api')
    }
    if (requireImage &&
      !supportsMangaTranslation(profile, true, modelId)) {
      return $r('app.string.llm_no_vision_models')
    }
    return ''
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
    if (sourceProfileId === this.currentBinding().sourceProfileId) {
      return
    }
    this.liveEvaluationReport = null
    this.toriiLiveEvaluationReport = null
    // Immediate save: switch connection and clear the old model; the model row opens the picker.
    const binding: LlmConsumerBinding = new LlmConsumerBinding()
    binding.consumerId = LLM_CONSUMER_MANGA_TRANSLATION
    binding.sourceProfileId = sourceProfileId
    binding.modelId = ''
    binding.reasoningEffort = this.currentBinding().reasoningEffort
    LlmSourceProfileRepository.saveBinding(this.ctx(), binding)
      .then(() => this.persistVisualSettings(false))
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
    params.requireImage = this.multimodalTranslationEnabled
    params.onSelect = async (modelId: string, selected: LlmSourceProfile): Promise<boolean> => {
      const issue: ResourceStr = this.bindingHint(selected, modelId)
      if (issue !== '') {
        this.toast(issue)
        return false
      }
      const binding: LlmConsumerBinding = new LlmConsumerBinding()
      binding.consumerId = LLM_CONSUMER_MANGA_TRANSLATION
      binding.sourceProfileId = sourceProfileId
      binding.modelId = modelId
      binding.reasoningEffort = this.currentBinding().reasoningEffort
      try {
        await LlmSourceProfileRepository.saveBinding(this.ctx(), binding, selected)
        this.liveEvaluationReport = null
        this.toriiLiveEvaluationReport = null
        void this.persistVisualSettings(false)
        return true
      } catch (error) {
        this.toast($r('app.string.llm_binding_save_failed', (error as Error).message))
        return false
      }
    }
    this.stack.pushPathByName('LlmModelPicker', params)
  }

  private setMultimodalTranslationEnabled(value: boolean): void {
    if (value) {
      const binding: LlmConsumerBinding = this.currentBinding()
      const profile: LlmSourceProfile | null = this.currentProfile()
      if (profile !== null) {
        const issue: ResourceStr = this.bindingHint(profile, binding.modelId, false)
        if (issue !== '') {
          this.toast(issue)
          return
        }
        if (!supportsMangaTranslation(profile, true, binding.modelId)) {
          this.toast($r('app.string.comic_translation_multimodal_source_unsupported'))
          return
        }
      }
    }
    this.multimodalTranslationEnabled = value
    this.liveEvaluationReport = null
    this.toriiLiveEvaluationReport = null
    void this.persistVisualSettings(true)
  }

  private selectReasoningEffort(reasoningEffort: string): void {
    const current: LlmConsumerBinding = this.currentBinding()
    if (current.sourceProfileId.length === 0 || current.modelId.length === 0) {
      return
    }
    const binding: LlmConsumerBinding = current.copy()
    binding.reasoningEffort = reasoningEffort
    LlmSourceProfileRepository.saveBinding(this.ctx(), binding)
      .then(() => {
        this.liveEvaluationReport = null
        void this.persistVisualSettings(false)
      })
      .catch((error: Error) => {
        this.toast($r('app.string.llm_binding_save_failed', error.message))
      })
  }

  private liveEvaluationAvailable(): boolean {
    return this.llmSources.mangaBinding.configured() &&
      this.llmSources.findById(this.llmSources.mangaBinding.sourceProfileId) !== null
  }

  private liveEvaluationSubtitle(): ResourceStr {
    const running: boolean = this.visualRoute === COMIC_VISUAL_ROUTE_TORII
      ? this.toriiLiveEvaluationRunning
      : this.liveEvaluationRunning
    if (running) {
      return $r('app.string.comic_translation_live_evaluation_running')
    }
    if (this.liveEvaluationReport === null) {
      return $r('app.string.comic_translation_live_evaluation_hint')
    }
    const report: ComicTranslationLiveEvaluationReport = this.liveEvaluationReport
    const pageText: string = `${report.completedPages()}/2`
    if (report.errorCode.length > 0) {
      return AppStrings.format('comic_translation_live_evaluation_failed', pageText)
    }
    return AppStrings.format(
      'comic_translation_live_evaluation_result',
      pageText,
      `${report.matchedBlocks()}/${report.expectedBlocks()}`,
      `${(report.totalImageBytes / 1024).toFixed(0)} KB`,
      `${(report.elapsedMs() / 1000).toFixed(1)} s`,
    )
  }

  private providerEvaluationTrailingText(): ResourceStr {
    if (this.visualRoute !== COMIC_VISUAL_ROUTE_TORII) {
      return ''
    }
    return this.toriiLiveEvaluationTrailingText()
  }

  private providerEvaluationEnabled(): boolean {
    if (this.visualRoute === COMIC_VISUAL_ROUTE_TORII) {
      return this.toriiReady() && !this.toriiLiveEvaluationRunning
    }
    return this.liveEvaluationAvailable() && !this.liveEvaluationRunning
  }

  private confirmLiveEvaluation(): void {
    if (!this.liveEvaluationAvailable() || this.liveEvaluationRunning) {
      return
    }
    this.getUIContext().showAlertDialog({
      title: $r('app.string.comic_translation_live_evaluation_title'),
      message: $r('app.string.comic_translation_live_evaluation_confirm'),
      primaryButton: {
        value: $r('app.string.common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: $r('app.string.comic_translation_live_evaluation_start'),
        action: () => {
          this.runLiveEvaluation()
        },
      },
    })
  }

  private async runLiveEvaluation(): Promise<void> {
    if (!this.liveEvaluationAvailable() || this.liveEvaluationRunning) {
      return
    }
    this.liveEvaluationRunning = true
    try {
      const report: ComicTranslationLiveEvaluationReport =
        await ComicTranslationLiveEvaluationService.run(this.ctx())
      this.liveEvaluationReport = report
      this.toast(report.passed()
        ? $r('app.string.comic_translation_live_evaluation_passed')
        : $r('app.string.comic_translation_live_evaluation_not_passed'))
    } catch (error) {
      DiagnosticLogger.warn('comic-translation', 'live_evaluation_failed', (error as Error).message)
      this.toast($r('app.string.comic_translation_live_evaluation_not_passed'))
    } finally {
      this.liveEvaluationRunning = false
    }
  }

  private toast(message: ResourceStr): void {
    this.getUIContext().getPromptAction().showToast({ message: message })
  }

  @Builder
  private VisualRouteMenu(select: (action: () => void) => void) {
    Menu() {
      SettingsCheckedMenuItem({
        label: $r('app.string.comic_visual_route_local'),
        selected: this.visualRoute === COMIC_VISUAL_ROUTE_LOCAL,
        selectAction: () => {
          select(() => {
            this.selectVisualRoute(COMIC_VISUAL_ROUTE_LOCAL)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.comic_visual_route_self_hosted'),
        selected: this.visualRoute === COMIC_VISUAL_ROUTE_SELF_HOSTED,
        selectAction: () => {
          select(() => {
            this.selectVisualRoute(COMIC_VISUAL_ROUTE_SELF_HOSTED)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.comic_visual_route_torii'),
        selected: this.visualRoute === COMIC_VISUAL_ROUTE_TORII,
        selectAction: () => {
          select(() => {
            this.selectVisualRoute(COMIC_VISUAL_ROUTE_TORII)
          })
        },
      })
      SettingsCheckedMenuItem({
        label: $r('app.string.comic_visual_route_koharu'),
        selected: this.visualRoute === COMIC_VISUAL_ROUTE_KOHARU,
        selectAction: () => {
          select(() => {
            this.selectVisualRoute(COMIC_VISUAL_ROUTE_KOHARU)
          })
        },
      })
    }
  }

  @Builder
  private LanguageMenu(source: boolean, select: (action: () => void) => void) {
    Menu() {
      ForEach(
        source ? COMIC_TRANSLATION_SOURCE_LANGUAGES : COMIC_TRANSLATION_TARGET_LANGUAGES,
        (language: string) => {
          SettingsCheckedMenuItem({
            label: this.languageLabel(language),
            selected: source
              ? this.sourceLanguageDraft === language
              : this.targetLanguageDraft === language,
            selectAction: () => {
              select(() => {
                if (source) {
                  this.selectSourceLanguage(language)
                } else {
                  this.selectTargetLanguage(language)
                }
              })
            },
          })
        },
        (language: string) => language,
      )
    }
  }

  @Builder
  private ToriiModelMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(
        this.toriiModels(),
        (model: ToriiTranslatorModel) => {
          SettingsCheckedMenuItem({
            label: `${model.displayName} · ${model.baseCredits}+`,
            selected: this.toriiModelId === model.modelId,
            selectAction: () => {
              select(() => {
                this.selectToriiModel(model.modelId)
              })
            },
          })
        },
        (model: ToriiTranslatorModel) => model.modelId,
      )
    }
  }

  @Builder
  private ToriiFontMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(
        this.toriiFonts(),
        (font: ToriiFontOption) => {
          SettingsCheckedMenuItem({
            label: font.displayName,
            selected: this.toriiFontId === font.fontId,
            selectAction: () => {
              select(() => {
                this.selectToriiFont(font.fontId)
              })
            },
          })
        },
        (font: ToriiFontOption) => font.fontId,
      )
    }
  }

  @Builder
  private ToriiSecretRow() {
    SettingsTextField({
      inputHeight: ThemeConstants.COMPACT_FORM_INPUT_HEIGHT,
      hidePadding: true,
      label: $r('app.string.comic_torii_api_key'),
      value: this.toriiApiKeyDraft,
      inputType: InputType.Password,
      onChange: (value: string) => {
        this.toriiApiKeyDraft = value
        this.toriiCredits = null
        this.toriiLiveEvaluationReport = null
      },
    })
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

  @Builder
  private Configurations() {
    ListItem() {
      Column({ space: ThemeConstants.SPACE_XS }) {
        SectionHeader({ title: $r('app.string.comic_translation_configurations') })
        GroupedListSection() {
          ConciseListRow({
            title: $r('app.string.comic_translation_configuration_use'),
            subtitle: $r('app.string.comic_translation_configuration_use_hint'),
            leadingIcon: $r('sys.symbol.slider_horizontal_2_square'),
            trailingText: this.configTitle(this.configSnapshot.active()),
            trailingDropdown: this.configSnapshot.items.length > 1,
            dropdownMenuEnabled: this.configSnapshot.items.length > 1,
            showChevron: false,
            dropdownMenuBuilder: (select: (action: () => void) => void) => {
              this.ConfigurationMenu(select)
            },
          })
          if (this.configSnapshot.items.length < MAX_COMIC_TRANSLATION_CONFIGURATIONS) {
            ListRowDivider()
            ConciseListRow({
              title: $r('app.string.comic_translation_configuration_add'),
              leadingIcon: $r('sys.symbol.plus'),
              showChevron: false,
              action: () => {
                this.openConfigurationSheet(true)
              },
            })
          }
          ListRowDivider()
          ConciseListRow({
            title: $r('app.string.comic_translation_configuration_rename'),
            leadingIcon: $r('sys.symbol.textformat'),
            showChevron: false,
            action: () => {
              this.openConfigurationSheet(false)
            },
          })
          if (this.configSnapshot.items.length > 1) {
            ListRowDivider()
            ConciseListRow({
              title: $r('app.string.comic_translation_configuration_delete'),
              leadingIcon: $r('sys.symbol.trash'),
              destructive: true,
              showChevron: false,
              action: () => {
                this.confirmDeleteConfiguration()
              },
            })
          }
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  private RouteAndLanguages() {
    ListItem() {
      Column({ space: ThemeConstants.SPACE_XS }) {
        SectionHeader({ title: $r('app.string.comic_translation_group_language') })
        GroupedListSection() {
          ConciseListRow({
            title: $r('app.string.comic_visual_route'),
            leadingIcon: $r('sys.symbol.point_bottomleft_forward_to_point_topright_scurvepath'),
            trailingText: this.visualRouteText(),
            trailingDropdown: true,
            dropdownMenuEnabled: true,
            dropdownMenuBuilder: (select: (action: () => void) => void) => {
              this.VisualRouteMenu(select)
            },
          })
          if (this.visualRoute !== COMIC_VISUAL_ROUTE_KOHARU &&
            this.visualRoute !== COMIC_VISUAL_ROUTE_SELF_HOSTED) {
            ListRowDivider()
            ConciseListRow({
              title: $r('app.string.reader_translation_source_language'),
              leadingIcon: $r('sys.symbol.translate'),
              trailingText: this.languageLabel(this.sourceLanguageDraft),
              trailingDropdown: true,
              dropdownMenuEnabled: true,
              dropdownMenuBuilder: (select: (action: () => void) => void) => {
                this.LanguageMenu(true, select)
              },
            })
          }
          ListRowDivider()
          ConciseListRow({
            title: $r('app.string.reader_translation_target_language'),
            leadingIcon: $r('sys.symbol.textformat'),
            trailingText: this.languageLabel(this.targetLanguageDraft),
            trailingDropdown: true,
            dropdownMenuEnabled: true,
            dropdownMenuBuilder: (select: (action: () => void) => void) => {
              this.LanguageMenu(false, select)
            },
          })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  private ModelBinding() {
    ListItem() {
      Column({ space: ThemeConstants.SPACE_XS }) {
        SectionHeader({ title: $r('app.string.llm_translation_model') })
        GroupedListSection() {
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
            })
          } else {
            ConciseListRow({
              title: $r('app.string.llm_binding_select_source'),
              subtitle: this.llmSources.profiles.length > 0
                ? $r('app.string.llm_no_model_api')
                : $r('app.string.llm_sources_empty'),
              leadingIcon: $r('sys.symbol.link'),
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
            })
          } else {
            ConciseListRow({
              title: $r('app.string.llm_pick_model'),
              leadingIcon: $r('sys.symbol.archivebox'),
              trailingText: $r('app.string.llm_pick_connection_first'),
              showChevron: false,
            })
          }
          ListRowDivider()
          ConciseListRow({
            title: $r('app.string.llm_binding_manage_sources'),
            leadingIcon: $r('sys.symbol.gearshape'),
            action: () => {
              this.stack.pushPathByName('LlmSourceManager', null)
            },
          })
          ListRowDivider()
          ConciseListRow({
            title: $r('app.string.comic_translation_multimodal_assist'),
            subtitle: $r('app.string.comic_translation_multimodal_assist_notice'),
            subtitleMaxLines: 4,
            leadingIcon: $r('sys.symbol.picture'),
            hasSwitch: true,
            checked: this.multimodalTranslationEnabled,
            showChevron: false,
            switchAction: (value: boolean) => {
              this.setMultimodalTranslationEnabled(value)
            },
          })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  private DetectorSettings() {
    ListItem() {
      GroupedListSection() {
        ConciseListRow({
          title: $r('app.string.comic_local_detector_model'),
          subtitle: $r('app.string.comic_local_detector_notice'),
          subtitleMaxLines: 3,
          leadingIcon: $r('sys.symbol.viewfinder_square'),
          trailingText: this.localDetectorTrailingText(),
          actionButtonText: this.localDetectorActionText(),
          actionButtonEnabled: !this.localDetectorBusy,
          actionButtonAction: () => {
            this.manageLocalDetector()
          },
          showChevron: false,
        })
      }
    }
  }

  @Builder
  private MtuSettings() {
    ListItem() {
      Column({ space: ThemeConstants.SPACE_XS }) {
        SectionHeader({ title: $r('app.string.comic_render_service_title') })
        GroupedListSection() {
          ConciseListRow({
            title: $r('app.string.comic_render_service_guide'),
            subtitle: $r('app.string.comic_render_service_guide_hint'),
            leadingIcon: $r('sys.symbol.link'),
            action: () => {
              void this.openGuide(MANGA_TRANSLATOR_GUIDE_FILE)
            },
          })
          ListRowDivider()
          Column({ space: ThemeConstants.SPACE_MD }) {
            SettingsTextField({
              inputHeight: ThemeConstants.COMPACT_FORM_INPUT_HEIGHT,
              hidePadding: true,
              label: $r('app.string.comic_render_service_url'),
              value: this.selfHostedUrlDraft,
              placeholder: 'http://192.168.1.100:8000',
              onChange: (value: string) => {
                this.selfHostedUrlDraft = value
                this.selfHostedUrlDirty = true
                this.selfHostedStatus = ''
              },
            })
            SettingsTextField({
              inputHeight: ThemeConstants.COMPACT_FORM_INPUT_HEIGHT,
              hidePadding: true,
              label: $r('app.string.comic_render_service_username'),
              value: this.selfHostedUsernameDraft,
              onChange: (value: string) => {
                this.selfHostedUsernameDraft = value
                this.selfHostedCredentialDirty = true
                this.selfHostedStatus = ''
              },
            })
            SettingsTextField({
              inputHeight: ThemeConstants.COMPACT_FORM_INPUT_HEIGHT,
              hidePadding: true,
              label: $r('app.string.comic_render_service_password'),
              value: this.selfHostedPasswordDraft,
              inputType: InputType.Password,
              onChange: (value: string) => {
                this.selfHostedPasswordDraft = value
                this.selfHostedCredentialDirty = true
                this.selfHostedStatus = ''
              },
            })
          }.padding(ThemeConstants.SPACE_MD)
          ListRowDivider()
          ConciseListRow({
            title: $r('app.string.comic_render_service_check'),
            subtitle: this.selfHostedStatus.length > 0
              ? this.selfHostedStatus
              : AppStrings.get('comic_render_service_check_hint'),
            subtitleMaxLines: 3,
            showChevron: false,
            isEnabled: !this.selfHostedChecking && this.selfHostedUrlDraft.trim().length > 0 &&
              this.selfHostedUsernameDraft.length > 0 && this.selfHostedPasswordDraft.length > 0,
            action: () => {
              void this.checkSelfHostedConnection()
            },
          })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .bindSheet($$this.guideShown, this.GuideSheet, appSheetOptions({
        height: SheetSize.LARGE,
        showClose: false,
      }))
    }
  }

  @Builder
  private KoharuSettings() {
    ListItem() {
      Column({ space: ThemeConstants.SPACE_XS }) {
        SectionHeader({ title: $r('app.string.comic_visual_route_koharu') })
        GroupedListSection() {
          ConciseListRow({
            title: $r('app.string.comic_koharu_guide'),
            subtitle: $r('app.string.comic_koharu_guide_hint'),
            leadingIcon: $r('sys.symbol.link'),
            action: () => {
              void this.openGuide(KOHARU_GUIDE_FILE)
            },
          })
          ListRowDivider()
          Column({ space: ThemeConstants.SPACE_MD }) {
            SettingsTextField({
              inputHeight: ThemeConstants.COMPACT_FORM_INPUT_HEIGHT,
              hidePadding: true,
              label: $r('app.string.comic_render_service_url'),
              value: this.koharuUrlDraft,
              placeholder: 'http://192.168.1.100:8080',
              onChange: (value: string) => {
                this.koharuUrlDraft = value
                this.koharuStatus = ''
              },
            })
            SettingsTextField({
              inputHeight: ThemeConstants.COMPACT_FORM_INPUT_HEIGHT,
              hidePadding: true,
              label: $r('app.string.comic_koharu_token'),
              value: this.koharuTokenDraft,
              inputType: InputType.Password,
              onChange: (value: string) => {
                this.koharuTokenDraft = value
                this.koharuStatus = ''
              },
            })
          }.padding(ThemeConstants.SPACE_MD)
          ListRowDivider()
          ConciseListRow({
            title: $r('app.string.comic_render_service_check'),
            subtitle: this.koharuStatus.length > 0
              ? this.koharuStatus
              : AppStrings.get('comic_koharu_check_hint'),
            subtitleMaxLines: 3,
            showChevron: false,
            isEnabled: !this.koharuChecking && this.koharuUrlDraft.trim().length > 0,
            action: () => {
              void this.checkKoharuConnection()
            },
          })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .bindSheet($$this.guideShown, this.GuideSheet, appSheetOptions({
        height: SheetSize.LARGE,
        showClose: false,
      }))
    }
  }

  @Builder
  private ToriiSettings() {
    ListItem() {
      Column({ space: ThemeConstants.SPACE_XS }) {
        SectionHeader({ title: $r('app.string.comic_visual_route_torii') })
        GroupedListSection() {
          Column() {
            this.ToriiSecretRow()
          }.padding(ThemeConstants.SPACE_MD)
          ListRowDivider()
          ConciseListRow({
            title: $r('app.string.comic_torii_model'),
            trailingText: this.toriiModelText(),
            trailingDropdown: true,
            dropdownMenuEnabled: true,
            dropdownMenuBuilder: (select: (action: () => void) => void) => {
              this.ToriiModelMenu(select)
            },
          })
          ListRowDivider()
          ConciseListRow({
            title: $r('app.string.comic_torii_font'),
            trailingText: this.toriiFontText(),
            trailingDropdown: true,
            dropdownMenuEnabled: true,
            dropdownMenuBuilder: (select: (action: () => void) => void) => {
              this.ToriiFontMenu(select)
            },
          })
          ListRowDivider()
          ConciseListRow({
            title: $r('app.string.comic_torii_available_credits'),
            trailingText: this.toriiCreditsText(),
            isEnabled: !this.toriiCreditsRefreshing && this.toriiReady(),
            showChevron: false,
            action: () => {
              this.refreshToriiCredits()
            },
          })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  private ProviderEvaluation() {
    ListItem() {
      GroupedListSection() {
        ConciseListRow({
          title: $r('app.string.comic_translation_live_evaluation_title'),
          subtitle: this.liveEvaluationSubtitle(),
          subtitleMaxLines: 3,
          leadingIcon: $r('sys.symbol.checkmark_circle'),
          trailingText: this.providerEvaluationTrailingText(),
          showChevron: false,
          isEnabled: this.providerEvaluationEnabled(),
          action: () => {
            if (this.visualRoute === COMIC_VISUAL_ROUTE_TORII) {
              this.openToriiLiveEvaluation()
            } else {
              this.confirmLiveEvaluation()
            }
          },
        })
      }
    }
  }

  build() {
    HdsNavDestination() {
      Column() {
        SecondaryListScaffold({
          scroller: this.scroller,
          bottomPadding: ThemeConstants.SPACE_XL,
          alwaysEnableEdgeSpring: true,
        }) {
          this.Configurations()
          this.RouteAndLanguages()
          if (this.visualRoute === COMIC_VISUAL_ROUTE_LOCAL) {
            this.ModelBinding()
            this.DetectorSettings()
          } else if (this.visualRoute === COMIC_VISUAL_ROUTE_SELF_HOSTED) {
            this.MtuSettings()
          } else if (this.visualRoute === COMIC_VISUAL_ROUTE_KOHARU) {
            this.KoharuSettings()
          } else if (this.visualRoute === COMIC_VISUAL_ROUTE_TORII) {
            this.ToriiSettings()
          }
          if ((this.visualRoute === COMIC_VISUAL_ROUTE_LOCAL &&
            this.multimodalTranslationEnabled &&
            this.liveEvaluationAvailable()) ||
            (this.visualRoute === COMIC_VISUAL_ROUTE_TORII && this.toriiReady())) {
            this.ProviderEvaluation()
          }
        }
      }
      .width('100%')
      .height('100%')
      .bindSheet($$this.configNameSheetShown, this.ConfigurationNameSheet, appSheetOptions({
        height: SheetSize.MEDIUM,
        showClose: false,
      }))
    }
    .titleBar(immersiveTitleBar(AppStrings.get('comic_translation_settings_title')))
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }
}
