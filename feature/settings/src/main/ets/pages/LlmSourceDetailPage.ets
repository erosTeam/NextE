import { common, Want } from '@kit.AbilityKit'
import { KeyboardAvoidMode } from '@kit.ArkUI'
import { pasteboard } from '@kit.BasicServicesKit'
import { HdsNavDestination } from '@kit.UIDesignKit'
import {
  AppIconButton,
  AppModalScaffold,
  AppSearchTitleState,
  AppStrings,
  CardEmptyState,
  CheckReceipt,
  CodexOAuthDeviceSession,
  CodexOAuthTokenSet,
  CodexUsageHttpError,
  CodexUsageSnapshot,
  CodexUsageWindow,
  ComicTranslationCodexUsageService,
  ComicTranslationConfigurations,
  ConciseListRow,
  DiagnosticLogger,
  ExperimentalCodexOAuthService,
  GroupedListSection,
  LLM_CONSUMER_COMMENT_TRANSLATION,
  LLM_CONSUMER_MANGA_TRANSLATION,
  LLM_PROVIDER_PRESETS,
  LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL,
  LLM_SOURCE_TYPE_OPENAI_COMPATIBLE,
  ListRowDivider,
  LlmCheckHistory,
  LlmConnectionCheck,
  LlmConsumerBinding,
  LlmModelRoutes,
  LlmProviderPreset,
  LlmQuota,
  LlmQuotaCache,
  LlmSourceConnection,
  LlmSourceProfile,
  LlmSourceProfileContract,
  LlmSourceProfileRepository,
  LlmSourceProfilesState,
  LlmSourceSecretStore,
  ModelProviderUsage,
  PageErrorState,
  PageLoadingState,
  QuotaLine,
  QuotaSnapshot,
  SecondaryListScaffold,
  SectionHeader,
  SettingsTextField,
  ThemeConstants,
  appDateTime,
  appSheetOptions,
  normalizeQuotaErrorCode,
  connectLlmSourceProfiles,
  connectNavStack,
  findLlmProviderPreset,
  generateLlmSourceProfileId,
  immersiveTitleBar,
  resolveOpenAiEndpoint,
} from 'shared'
import {
  LlmSourceDetailRouteParams,
  LlmSourceModelsRouteParams,
  llmProfileProviderName,
  llmProviderIcon,
  llmProviderName,
} from './LlmProviderUiHelper'

@ComponentV2
export struct LlmSourceDetailPage {
  @Local private sources: LlmSourceProfilesState = connectLlmSourceProfiles();
  @Local private editing: LlmSourceConnection = new LlmSourceConnection();
  @Local private isNew: boolean = false;
  @Local private providerPending: boolean = false;
  @Local private providerSheet: boolean = false;
  @Local private loaded: boolean = false;
  @Local private loadFailed: boolean = false;
  private sourceProfileId: string = '';
  @Local private secretLoaded: boolean = false;
  @Local private deleting: boolean = false;
  @Local private receipts: CheckReceipt[] = [];
  @Local private checking: string[] = [];
  @Local private quotaSnapshot: QuotaSnapshot | undefined = undefined;
  @Local private quotaError: string = '';
  @Local private quotaRequest: string = '';
  @Local private quotaDirty: boolean = false;
  @Local private codexConnected: boolean = false;
  @Local private codexAccountId: string = '';
  @Local private codexLoginBusy: boolean = false;
  @Local private codexUserCode: string = '';
  @Local private codexVerificationUrl: string = '';
  @Local private codexUsage: CodexUsageSnapshot | null = null;
  @Local private codexUsageRefreshing: boolean = false;

  private nameEdited: boolean = false;
  private savedUpdatedAt: number | null = null;
  private savedGlmGeneral: boolean = false;
  private savedCheckIdentity: string = '';
  private savedQuotaIdentity: string = '';
  private sessionCatalog: string[] | undefined = undefined;
  private probes: Map<string, LlmConnectionCheck> = new Map<string, LlmConnectionCheck>();
  private codexRequest?: Promise<string>;
  private pasteTimer: number = -1;
  private editorLifetime: number = 0;
  private active: boolean = false;
  private backSaveInFlight: boolean = false;
  private suppressDisappearSave: boolean = false;
  private scroller: Scroller = new Scroller();
  private providerSheetScroller: Scroller = new Scroller();
  private providerSearch: AppSearchTitleState = new AppSearchTitleState(
    $r('app.string.llm_provider_search'), (): void => { this.providerSheetScroller.scrollEdge(Edge.Top) },
  );
  private stack: NavPathStack = connectNavStack().stack;

  aboutToAppear(): void {
    this.active = true
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE)
  }

  aboutToDisappear(): void {
    this.active = false
    this.providerSearch.dispose()
    this.stopProbe()
    if (!this.deleting && !this.suppressDisappearSave) {
      void this.persistDrafts(false)
    }
    this.resetQuota()
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.OFFSET)
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private isCodexSource(): boolean {
    return this.editing.profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL
  }

  private isPreset(): boolean {
    return this.editing.profile.providerPresetId.length > 0
  }

  private presetName(): string {
    return llmProfileProviderName(this.editing.profile)
  }

  private editorCurrent(id: string, lifetime: number): boolean {
    return this.active && this.editing.profile.sourceProfileId === id &&
      this.editorLifetime === lifetime
  }

  private async load(sourceProfileId: string): Promise<void> {
    this.editorLifetime++
    const lifetime: number = this.editorLifetime
    this.sourceProfileId = sourceProfileId
    this.loadFailed = false
    this.loaded = false
    this.secretLoaded = false
    this.nameEdited = false
    this.savedUpdatedAt = null
    this.savedGlmGeneral = false
    this.codexConnected = false
    this.codexAccountId = ''
    this.codexUserCode = ''
    this.codexVerificationUrl = ''
    this.codexUsage = null
    this.codexRequest = undefined
    this.codexLoginBusy = false
    this.codexUsageRefreshing = false
    this.sessionCatalog = undefined

    if (sourceProfileId.length === 0) {
      const fresh: LlmSourceConnection = new LlmSourceConnection()
      fresh.profile.sourceProfileId = generateLlmSourceProfileId()
      fresh.profile.sourceRevision = 1
      fresh.profile.createdAt = Date.now()
      fresh.profile.updatedAt = fresh.profile.createdAt
      this.editing = fresh
      this.isNew = true
      this.providerPending = true
      this.secretLoaded = true
      this.loaded = true
      this.receipts = []
      this.savedCheckIdentity = ''
      this.savedQuotaIdentity = ''
      return
    }

    const profile: LlmSourceProfile | null = this.sources.findById(sourceProfileId)
    if (profile === null) {
      this.toast($r('app.string.llm_source_missing'))
      this.suppressDisappearSave = true
      this.stack.pop()
      return
    }

    const connection: LlmSourceConnection = new LlmSourceConnection()
    connection.profile = profile.copy()
    this.isNew = false
    this.providerPending = false
    this.savedUpdatedAt = profile.updatedAt
    this.savedGlmGeneral = profile.glmGeneral === true
    this.editing = connection

    if (profile.sourceType === LLM_SOURCE_TYPE_OPENAI_COMPATIBLE) {
      let apiKey: string
      try {
        apiKey = await LlmSourceSecretStore.readApiKey(this.ctx(), sourceProfileId)
        LlmModelRoutes.bindConnection(connection.profile, apiKey)
      } catch (_) {
        if (this.editorCurrent(sourceProfileId, lifetime)) {
          this.loadFailed = true
        }
        return
      }
      if (!this.editorCurrent(sourceProfileId, lifetime)) {
        return
      }
      const hydrated: LlmSourceConnection = this.editing.copy()
      hydrated.apiKey = apiKey
      this.editing = hydrated
      this.secretLoaded = true
      this.loaded = true
      this.savedCheckIdentity = LlmCheckHistory.identity(hydrated)
      this.receipts = LlmCheckHistory.read(this.ctx(), hydrated)
      if (this.hasQuota()) {
        this.savedQuotaIdentity = LlmQuotaCache.identity(hydrated)
        this.quotaSnapshot = LlmQuotaCache.read(this.ctx(), sourceProfileId, this.savedQuotaIdentity)
        this.quotaDirty = true
        void this.refreshQuota()
      }
      return
    }

    this.secretLoaded = true
    this.loaded = true
    this.savedCheckIdentity = LlmCheckHistory.identity(connection)
    this.receipts = LlmCheckHistory.read(this.ctx(), connection)
    void this.loadCodexAccount(lifetime)
  }

  private chooseProvider(preset?: LlmProviderPreset, codex: boolean = false): void {
    if (this.deleting || this.codexLoginBusy) {
      return
    }
    this.getUIContext().getFocusController().clearFocus()
    const current: LlmSourceProfile = this.editing.profile
    if (!this.providerPending && this.isCodexSource() === codex &&
      current.providerPresetId === (preset?.id ?? '')) {
      return
    }
    const next: LlmSourceConnection = new LlmSourceConnection()
    next.profile.sourceProfileId = current.sourceProfileId
    next.profile.createdAt = current.createdAt
    next.profile.updatedAt = current.updatedAt
    next.profile.sourceRevision = current.sourceRevision
    next.profile.disabledModelIds = current.disabledModelIds.slice()
    next.profile.displayName = !this.nameEdited && current.displayName === this.presetName()
      ? ''
      : current.displayName
    next.profile.sourceType = codex
      ? LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL
      : LLM_SOURCE_TYPE_OPENAI_COMPATIBLE
    next.profile.providerPresetId = preset?.id ?? ''
    if (preset?.id === 'glm-cn' && (this.isNew || this.savedGlmGeneral)) {
      next.profile.glmGeneral = true
    }
    next.profile.baseUrl = preset?.baseUrl ?? ''
    next.profile.capabilities.responses = preset?.responses ?? codex
    next.profile.capabilities.imageInput = preset?.imageInput ?? codex
    next.profile.capabilities.modelCatalog = preset?.modelCatalog ?? true
    next.profile.capabilities.chatCompletions = !codex
    next.profile.capabilities.usage = codex
    this.editorLifetime++
    this.stopProbe()
    this.resetQuota()
    this.sessionCatalog = undefined
    this.receipts = []
    this.editing = next
    this.providerPending = false
    this.codexConnected = false
    this.codexAccountId = ''
    this.codexUsage = null
    this.codexRequest = undefined
    this.codexUsageRefreshing = false
    if (codex) {
      void this.loadCodexAccount(this.editorLifetime)
    }
  }

  private validDraft(): boolean {
    if (this.providerPending) {
      return false
    }
    const profile: LlmSourceProfile = this.editing.profile.copy()
    profile.displayName = profile.displayName.trim() || this.presetName()
    try {
      LlmSourceProfileContract.validateProfile(profile)
      if (!this.isCodexSource()) {
        resolveOpenAiEndpoint(profile.baseUrl, '/models')
      }
      return !this.isPreset() || this.editing.apiKey.trim().length > 0
    } catch (_) {
      return false
    }
  }

  private canPersistDraft(): boolean {
    if (!this.loaded || this.providerPending || !this.secretLoaded) {
      return false
    }
    if (this.isPreset() && this.editing.apiKey.trim().length === 0) {
      return false
    }
    return this.validDraft()
  }

  private async persistDrafts(
    showFailureToast: boolean = true,
    codexTokens?: CodexOAuthTokenSet | null,
  ): Promise<boolean> {
    if (!this.canPersistDraft()) {
      return false
    }
    const id: string = this.editing.profile.sourceProfileId
    const lifetime: number = this.editorLifetime
    const source: LlmSourceConnection = this.editing.copy()
    const receipts: CheckReceipt[] = codexTokens === undefined ? this.receipts.slice() : []
    const quotaSnapshot: QuotaSnapshot | undefined = this.quotaSnapshot
    const candidate: LlmSourceProfile = source.profile.copy()
    candidate.displayName = candidate.displayName.trim() || this.presetName()
    if (candidate.sourceType === LLM_SOURCE_TYPE_OPENAI_COMPATIBLE) {
      candidate.baseUrl = candidate.baseUrl.trim()
      if (!this.isPreset()) {
        candidate.baseUrl = candidate.baseUrl.replace(/\/+$/, '')
      }
      candidate.capabilities.usage = false
    } else {
      candidate.baseUrl = ''
      candidate.providerPresetId = ''
      candidate.capabilities.chatCompletions = false
      candidate.capabilities.responses = true
      candidate.capabilities.imageInput = true
      candidate.capabilities.modelCatalog = true
      candidate.capabilities.usage = true
      if (codexTokens !== undefined) {
        candidate.accountIdentityHash = ExperimentalCodexOAuthService.accountIdentityHash(codexTokens?.accountId ?? '')
      }
    }
    try {
      // The connection metadata and API key must become visible together at automatic save.
      const saved: LlmSourceProfile = await LlmSourceProfileRepository.upsert(
        this.ctx(), candidate, source.apiKey.trim(), this.savedUpdatedAt, codexTokens,
      )
      source.profile = saved
      source.apiKey = source.apiKey.trim()
      LlmCheckHistory.save(this.ctx(), source, receipts)
      const identity: string = source.apiKey.length > 0 &&
        LlmQuota.supported(source.profile.providerPresetId)
        ? LlmQuotaCache.identity(source)
        : ''
      if (identity !== this.savedQuotaIdentity) {
        LlmQuotaCache.saveConnection(this.ctx(), source, identity, quotaSnapshot)
        if (this.editorCurrent(id, lifetime)) {
          this.savedQuotaIdentity = identity
        }
      }
      if (this.editorCurrent(id, lifetime)) {
        this.isNew = false
        this.savedUpdatedAt = saved.updatedAt
        this.savedGlmGeneral = saved.glmGeneral === true
        this.savedCheckIdentity = LlmCheckHistory.identity(source)
        if (codexTokens !== undefined) {
          this.editing.profile.accountIdentityHash = saved.accountIdentityHash
          this.receipts = []
        }
      }
      return true
    } catch (error) {
      DiagnosticLogger.warn('llm-source', 'profile_save_failed', (error as Error).message)
      if (showFailureToast) {
        if ((error as Error).message === 'llm_source_edit_conflict') {
          this.showEditConflict()
        } else {
          this.toast($r('app.string.llm_source_save_failed', (error as Error).message))
        }
      }
      return false
    }
  }

  private showEditConflict(): void {
    if (!this.backSaveInFlight) {
      this.toast($r('app.string.llm_source_edit_conflict'))
      return
    }
    this.getUIContext().showAlertDialog({
      title: $r('app.string.text_translation_prompt_discard_changes'),
      message: $r('app.string.llm_source_edit_conflict'),
      primaryButton: { value: $r('app.string.common_cancel'), action: () => {} },
      secondaryButton: {
        value: $r('app.string.common_ok'),
        action: () => {
          if (this.active) {
            this.suppressDisappearSave = true
            this.stack.pop()
          }
        },
      },
    })
  }

  private saveAndExit(): boolean {
    if (!this.loaded || this.deleting) {
      return false
    }
    if (this.isNew && !this.canPersistDraft()) {
      this.suppressDisappearSave = true
      this.stack.pop()
      return true
    }
    if (this.backSaveInFlight) {
      return true
    }
    if (!this.canPersistDraft()) {
      this.toast(this.isPreset() && this.editing.apiKey.trim().length === 0
        ? $r('app.string.llm_check_missing')
        : $r('app.string.llm_check_invalid'))
      this.suppressDisappearSave = true
      this.stack.pop()
      return true
    }
    this.backSaveInFlight = true
    this.persistDrafts(true)
      .then((saved: boolean) => {
        if (saved) {
          this.suppressDisappearSave = true
          this.stack.pop()
        }
      })
      .finally(() => {
        this.backSaveInFlight = false
      })
    return true
  }

  private editField(field: string, value: string): void {
    const next: LlmSourceConnection = this.editing.copy()
    if (field === 'name') {
      this.nameEdited = true
      next.profile.displayName = value
    } else if (field === 'url') {
      next.profile.baseUrl = value.trim()
    } else if (field === 'key') {
      const trimmed: string = value.trim()
      if (trimmed !== next.apiKey) {
        next.apiKey = trimmed
        this.resetQuota()
        this.quotaDirty = true
        if (trimmed.length >= 16 && trimmed.length - this.editing.apiKey.length >= 16) {
          this.pasteTimer = setTimeout(() => {
            void this.refreshQuota()
          }, 500)
        }
      }
    }
    if (next.profile.baseUrl !== this.editing.profile.baseUrl ||
      next.apiKey !== this.editing.apiKey) {
      this.stopProbe()
      this.sessionCatalog = undefined
      this.receipts = []
    }
    this.editing = next
  }

  private setCapability(field: string, value: boolean): void {
    this.stopProbe()
    const next: LlmSourceConnection = this.editing.copy()
    if (field === 'chat') {
      next.profile.capabilities.chatCompletions = value
    } else if (field === 'responses') {
      next.profile.capabilities.responses = value
    } else if (field === 'image-input') {
      next.profile.capabilities.imageInput = value
    } else if (field === 'catalog') {
      this.sessionCatalog = undefined
      next.profile.capabilities.modelCatalog = value
    }
    if (next.profile.capabilities.requestIdentity() !==
      this.editing.profile.capabilities.requestIdentity()) {
      this.receipts = []
    }
    this.editing = next
  }

  private openModels(): void {
    if (this.deleting) {
      return
    }
    this.stopProbe()
    const lifetime: number = this.editorLifetime
    const params: LlmSourceModelsRouteParams = new LlmSourceModelsRouteParams()
    params.connection = this.editing.copy()
    params.cachedModels = this.sessionCatalog !== undefined
      ? this.sessionCatalog.slice()
      : undefined
    params.receipts = this.receipts.slice()
    params.onRememberModels = (models: string[]) => {
      if (this.active && this.editorLifetime === lifetime) {
        this.sessionCatalog = models.length > 0 ? models.slice() : undefined
      }
    }
    params.onRememberCheck = (receipt: CheckReceipt) => {
      if (this.active && this.editorLifetime === lifetime) {
        this.recordCheck(receipt)
      }
    }
    params.onUpdateDisabled = (ids: string[]) => {
      if (!this.active || this.editorLifetime !== lifetime) {
        return
      }
      const next: LlmSourceConnection = this.editing.copy()
      next.profile.disabledModelIds = ids.slice()
      this.editing = next
    }
    this.stack.pushPathByName('LlmSourceModels', params)
  }

  private hasQuota(): boolean {
    return this.editing.apiKey.trim().length > 0 &&
      LlmQuota.supported(this.editing.profile.providerPresetId)
  }

  private resetQuota(): void {
    clearTimeout(this.pasteTimer)
    if (this.quotaRequest.length > 0) {
      LlmQuotaCache.discardDraft(this.quotaRequest)
    }
    this.quotaRequest = ''
    this.quotaDirty = false
    this.quotaSnapshot = undefined
    this.quotaError = ''
  }

  private async refreshQuota(manual: boolean = false): Promise<void> {
    if (!this.active || this.quotaRequest.length > 0 || (!manual && !this.quotaDirty) ||
      !this.hasQuota()) {
      return
    }
    this.quotaDirty = false
    const source: LlmSourceConnection = this.editing.copy()
    const id: string = source.profile.sourceProfileId
    const identity: string = LlmQuotaCache.identity(source)
    if (this.quotaSnapshot?.identity !== identity) {
      this.quotaSnapshot = LlmQuotaCache.read(this.ctx(), id, identity)
    }
    const lifetime: number = this.editorLifetime
    this.quotaRequest = identity
    try {
      const snapshot: QuotaSnapshot = await LlmQuotaCache.refresh(
        this.ctx(),
        source,
        new LlmQuota(),
        identity === this.savedQuotaIdentity,
      )
      if (!this.editorCurrent(id, lifetime) || this.quotaRequest !== identity) {
        return
      }
      this.quotaSnapshot = snapshot
      this.quotaError = ''
    } catch (error) {
      if (!this.editorCurrent(id, lifetime) || this.quotaRequest !== identity) {
        return
      }
      const reason: string = (error as Error).message
      this.quotaError = normalizeQuotaErrorCode(reason) || 'unavailable'
    } finally {
      if (this.quotaRequest === identity) {
        this.quotaRequest = ''
      }
    }
  }

  private recordCheck(receipt: CheckReceipt): void {
    this.receipts = LlmCheckHistory.record(this.receipts, receipt)
    if (this.savedCheckIdentity.length > 0 &&
      this.sources.findById(this.editing.profile.sourceProfileId)?.updatedAt === this.savedUpdatedAt &&
      this.savedCheckIdentity === LlmCheckHistory.identity(this.editing)) {
      LlmCheckHistory.save(this.ctx(), this.editing, this.receipts)
    }
  }

  private receipt(model: string): CheckReceipt | undefined {
    for (let i: number = 0; i < this.receipts.length; i++) {
      if (this.receipts[i].model === model) {
        return this.receipts[i]
      }
    }
    return undefined
  }

  private checkText(result: string): string {
    if (result === 'emptylist') {
      return AppStrings.get('comment_translation_models_empty')
    }
    if (result === 'public') {
      return AppStrings.get(this.editing.apiKey.trim().length > 0
        ? 'llm_check_public'
        : 'llm_check_catalog')
    }
    return AppStrings.get('llm_check_' + result)
  }

  private checkSummary(model: string): string {
    const item: CheckReceipt | undefined = this.receipt(model)
    if (item === undefined) {
      return AppStrings.get('llm_check_pending')
    }
    return this.checkText(item.result) +
      (item.elapsed >= 0 ? ' · ' + item.elapsed + ' ms' : '')
  }

  private connectionIcon(): Resource {
    const status: string | undefined = this.receipt('')?.result
    if (status === undefined) {
      return $r('sys.symbol.waveform_path_ecg_magnifyingglass')
    }
    if (status === 'public') {
      return $r('sys.symbol.info_circle')
    }
    if (status === 'verified' || status === 'account') {
      return $r('sys.symbol.checkmark_circle')
    }
    return $r('sys.symbol.exclamationmark_circle')
  }

  private probeLabel(): string {
    if (this.checking.includes('')) {
      return AppStrings.get('llm_check_action')
    }
    if (this.receipt('') !== undefined) {
      return AppStrings.get('llm_check_last') + ' · ' + this.checkSummary('')
    }
    if (this.isCodexSource() || !this.editing.profile.capabilities.modelCatalog) {
      return AppStrings.get('llm_check_action')
    }
    return AppStrings.get(this.isPreset() || this.editing.apiKey.trim().length > 0
      ? 'llm_check_key'
      : 'llm_check_directory')
  }

  private stopProbe(): void {
    this.probes.forEach((check: LlmConnectionCheck) => {
      check.cancel()
    })
    this.probes.clear()
    this.checking = []
  }

  private inspectConnection(): void {
    if (this.probes.has('')) {
      return
    }
    const last: CheckReceipt | undefined = this.receipt('')
    if (last === undefined) {
      void this.checkConnection()
      return
    }
    const lifetime: number = this.editorLifetime
    this.getUIContext().showAlertDialog({
      title: AppStrings.get('llm_check_last'),
      message: this.checkSummary('') + '\n' + appDateTime(last.at),
      primaryButton: { value: AppStrings.get('common_close'), action: () => {} },
      secondaryButton: {
        value: AppStrings.get('llm_check_again'),
        action: () => {
          if (this.active && this.editorLifetime === lifetime && this.receipt('') === last) {
            void this.checkConnection()
          }
        },
      },
    })
  }

  private async checkConnection(): Promise<void> {
    if (this.probes.has('') || this.deleting || this.providerPending) {
      return
    }
    if (this.isPreset() && this.editing.apiKey.trim().length === 0) {
      this.toast($r('app.string.llm_check_missing'))
      return
    }
    if (!this.isCodexSource() && this.editing.profile.baseUrl.trim().length === 0) {
      this.toast($r('app.string.llm_check_invalid'))
      return
    }
    const check: LlmConnectionCheck = new LlmConnectionCheck()
    this.probes.set('', check)
    this.checking = ['']
    const source: LlmSourceConnection = this.editing.copy()
    const lifetime: number = this.editorLifetime
    const start: number = Date.now()
    let result: string = 'network'
    try {
      if (this.isCodexSource()) {
        result = await this.refreshCodexUsage()
      } else {
        result = await check.run(source, '')
      }
    } catch (_) {
      result = 'network'
    } finally {
      if (this.probes.get('') === check) {
        this.probes.delete('')
        this.checking = []
        if (this.editorCurrent(source.profile.sourceProfileId, lifetime)) {
          const elapsed: number = Date.now() - start
          if (result !== 'invalid' && result !== 'missing' && result !== 'manual') {
            this.recordCheck({
              model: '',
              result: result,
              at: Date.now(),
              elapsed: Math.max(0, elapsed),
            })
          }
          this.toast(this.checkText(result))
        }
      }
    }
  }

  private async loadCodexAccount(lifetime: number): Promise<void> {
    const id: string = this.editing.profile.sourceProfileId
    try {
      const tokens: CodexOAuthTokenSet | null = await LlmSourceSecretStore.readCodexTokens(
        this.ctx(),
        id,
      )
      if (!this.editorCurrent(id, lifetime)) {
        return
      }
      this.codexConnected = tokens !== null
      this.codexAccountId = tokens?.accountId ?? ''
      if (tokens === null || tokens.accountId.length === 0) {
        return
      }
      const cached: CodexUsageSnapshot | null = await ComicTranslationCodexUsageService.cachedSource(
        this.ctx(),
        id,
        tokens.accountId,
      )
      if (!this.editorCurrent(id, lifetime)) {
        return
      }
      this.codexUsage = cached
      void this.refreshCodexUsage()
    } catch (error) {
      DiagnosticLogger.warn('llm-source', 'codex_account_load_failed', (error as Error).message)
    }
  }

  private codexStatusSubtitle(): ResourceStr {
    if (this.codexLoginBusy && this.codexUserCode.length > 0) {
      return AppStrings.format('comic_translation_codex_code', this.codexUserCode)
    }
    if (this.codexLoginBusy) {
      return $r('app.string.comic_translation_codex_requesting')
    }
    if (this.codexConnected) {
      return this.codexAccountId.length > 0
        ? this.codexAccountId
        : $r('app.string.comic_translation_codex_connected')
    }
    return $r('app.string.comic_translation_codex_login_hint')
  }

  private copyCodexUserCode(): void {
    if (this.codexUserCode.length === 0) {
      return
    }
    try {
      pasteboard.getSystemPasteboard().setDataSync(
        pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.codexUserCode),
      )
      this.toast($r('app.string.llm_source_codex_code_copied'))
    } catch (_) {
      this.toast($r('app.string.llm_source_codex_code_copy_failed'))
    }
  }

  private openCodexLoginPage(): void {
    if (this.codexVerificationUrl.length === 0) {
      return
    }
    const want: Want = { action: 'ohos.want.action.viewData', uri: this.codexVerificationUrl }
    this.ctx().startAbility(want).catch(() => {
      this.toast($r('app.string.comic_translation_codex_open_failed'))
    })
  }

  private async startCodexLogin(): Promise<void> {
    if (this.deleting || this.codexLoginBusy) {
      return
    }
    const id: string = this.editing.profile.sourceProfileId
    const lifetime: number = this.editorLifetime
    this.codexLoginBusy = true
    try {
      if (!await this.persistDrafts(true) || !this.editorCurrent(id, lifetime)) {
        return
      }
      const session: CodexOAuthDeviceSession = await ExperimentalCodexOAuthService.requestDeviceCode()
      if (!this.editorCurrent(id, lifetime)) {
        return
      }
      this.codexUserCode = session.userCode
      this.codexVerificationUrl = session.verificationUrl
      this.openCodexLoginPage()
      const tokens: CodexOAuthTokenSet = await ExperimentalCodexOAuthService.completeLogin(session)
      if (!this.editorCurrent(id, lifetime) || !await this.persistDrafts(true, tokens) ||
        !this.editorCurrent(id, lifetime)) {
        return
      }
      this.toast($r('app.string.comic_translation_codex_login_success'))
      await this.loadCodexAccount(lifetime)
    } catch (error) {
      DiagnosticLogger.warn('llm-source', 'codex_login_failed', (error as Error).message)
      if (this.editorCurrent(id, lifetime)) {
        this.toast($r('app.string.comic_translation_codex_login_failed', (error as Error).message))
      }
    } finally {
      if (this.editorCurrent(id, lifetime)) {
        this.codexLoginBusy = false
        this.codexUserCode = ''
        this.codexVerificationUrl = ''
      }
    }
  }

  private handleCodexAccountAction(): void {
    if (this.codexLoginBusy) {
      this.copyCodexUserCode()
      return
    }
    if (!this.codexConnected) {
      void this.startCodexLogin()
      return
    }
    this.getUIContext().showAlertDialog({
      title: $r('app.string.comic_translation_codex_logout'),
      message: $r('app.string.llm_source_codex_logout_confirm'),
      primaryButton: { value: $r('app.string.common_cancel'), action: () => {} },
      secondaryButton: {
        value: $r('app.string.comic_translation_codex_logout'),
        action: () => {
          void this.logoutCodex()
        },
      },
    })
  }

  private async logoutCodex(): Promise<void> {
    const id: string = this.editing.profile.sourceProfileId
    const lifetime: number = this.editorLifetime
    try {
      if (!await this.persistDrafts(true, null) || !this.editorCurrent(id, lifetime)) {
        return
      }
      this.stopProbe()
      this.resetQuota()
      this.codexRequest = undefined
      this.codexUsageRefreshing = false
      this.codexConnected = false
      this.codexAccountId = ''
      this.receipts = []
      this.codexUsage = null
      this.toast($r('app.string.comic_translation_codex_logout_success'))
      await ComicTranslationCodexUsageService.clearCachedSource(this.ctx(), id).catch(() => {})
      await LlmQuotaCache.write(this.ctx(), id).catch(() => {})
    } catch (_) {
      if (this.editorCurrent(id, lifetime)) {
        this.toast($r('app.string.comic_translation_codex_logout_failed'))
      }
    }
  }

  private refreshCodexUsage(): Promise<string> {
    if (!this.codexConnected || this.codexAccountId.length === 0) {
      return Promise.resolve('login')
    }
    if (this.codexRequest !== undefined) {
      return this.codexRequest
    }
    const request: Promise<string> = this.requestCodexUsage().finally(() => {
      if (this.codexRequest === request) {
        this.codexRequest = undefined
        this.codexUsageRefreshing = false
      }
    })
    this.codexRequest = request
    return request
  }

  private async requestCodexUsage(): Promise<string> {
    const id: string = this.editing.profile.sourceProfileId
    const accountId: string = this.codexAccountId
    const lifetime: number = this.editorLifetime
    this.codexUsageRefreshing = true
    try {
      const value: CodexUsageSnapshot = await ComicTranslationCodexUsageService.fetchSource(
        this.ctx(),
        id,
      )
      if (!this.editorCurrent(id, lifetime) || this.codexAccountId !== accountId) {
        return 'invalid'
      }
      this.quotaError = ''
      this.codexUsage = value
      void ComicTranslationCodexUsageService.saveCachedSource(
        this.ctx(),
        id,
        accountId,
        value,
      ).catch(() => {})
      return 'account'
    } catch (error) {
      if (this.editorCurrent(id, lifetime) && this.codexAccountId === accountId) {
        const status: number = error instanceof CodexUsageHttpError ? error.statusCode : 0
        this.quotaError = status === 401 ? 'auth' : (status === 429 ? 'rate' : (status === 403 ? 'denied' : 'unavailable'))
      }
      return 'login'
    }
  }

  private codexMeters(): QuotaLine[] {
    const snapshot: CodexUsageSnapshot | null = this.codexUsage
    const lines: QuotaLine[] = []
    if (snapshot === null) {
      return lines
    }
    const add = (label: string, item: CodexUsageWindow | null): void => {
      if (item === null) {
        return
      }
      const remaining: number = Math.max(0, Math.min(100, Math.round(100 - item.usedPercent)))
      lines.push({ label: label, value: `${remaining}%`, reset: item.resetsAtMs })
    }
    add('5h', snapshot.fiveHour)
    add('week', snapshot.weekly)
    const extras: (CodexUsageWindow | null)[] = [snapshot.primary, snapshot.secondary]
    for (let i: number = 0; i < extras.length; i++) {
      const item: CodexUsageWindow | null = extras[i]
      if (item !== null &&
        item.windowSeconds !== snapshot.fiveHour?.windowSeconds &&
        item.windowSeconds !== snapshot.weekly?.windowSeconds) {
        add('plan', item)
      }
    }
    return lines
  }

  private referencedConsumers(): string[] {
    const bindings: LlmConsumerBinding[] = [
      this.sources.commentBinding,
      this.sources.mangaBinding,
    ]
    const consumers: string[] = LlmSourceProfileRepository.referencedConsumers(
      this.editing.profile.sourceProfileId,
      bindings,
    )
    if (consumers.indexOf(LLM_CONSUMER_MANGA_TRANSLATION) < 0 &&
      ComicTranslationConfigurations.referencesSourceSync(
        this.ctx(),
        this.editing.profile.sourceProfileId,
      )) {
      consumers.push(LLM_CONSUMER_MANGA_TRANSLATION)
    }
    return consumers
  }

  private consumerNames(consumers: string[]): string {
    const names: string[] = []
    if (consumers.indexOf(LLM_CONSUMER_COMMENT_TRANSLATION) >= 0) {
      names.push(AppStrings.get('comment_translation_settings_title'))
    }
    if (consumers.indexOf(LLM_CONSUMER_MANGA_TRANSLATION) >= 0) {
      names.push(AppStrings.get('comic_translation_settings_title'))
    }
    return names.join('、')
  }

  private confirmDelete(): void {
    if (this.deleting) {
      return
    }
    const consumers: string[] = this.referencedConsumers()
    const message: ResourceStr = consumers.length > 0
      ? AppStrings.format('llm_source_delete_referenced', this.consumerNames(consumers))
      : $r('app.string.llm_source_delete_confirm')
    this.getUIContext().showAlertDialog({
      title: $r('app.string.llm_source_delete'),
      message: message,
      primaryButton: { value: $r('app.string.common_cancel'), action: () => {} },
      secondaryButton: {
        value: $r('app.string.common_delete'),
        action: () => {
          void this.deleteSource()
        },
      },
    })
  }

  private async deleteSource(): Promise<void> {
    const id: string = this.editing.profile.sourceProfileId
    if (this.savedUpdatedAt === null) return
    this.deleting = true
    this.stopProbe()
    this.resetQuota()
    try {
      await LlmSourceProfileRepository.remove(this.ctx(), id, this.savedUpdatedAt)
      LlmCheckHistory.clear(this.ctx(), id)
      await LlmQuotaCache.write(this.ctx(), id)
      this.suppressDisappearSave = true
      this.stack.pop()
    } catch (error) {
      this.deleting = false
      this.toast((error as Error).message === 'llm_source_edit_conflict'
        ? $r('app.string.llm_source_edit_conflict')
        : $r('app.string.llm_source_delete_failed', (error as Error).message))
    }
  }

  private providers(gateway: boolean): LlmProviderPreset[] {
    const query: string = this.providerSearch.keyword.trim().toLowerCase()
    return LLM_PROVIDER_PRESETS.filter((preset: LlmProviderPreset): boolean => {
      const aliases: string = preset.id === 'glm-cn' || preset.id === 'zai'
        ? ' glm 智谱 智譜 zhipu'
        : (preset.id === 'siliconflow' ? ' 硅基流动 矽基流動' : '')
      return (preset.gateway === true) === gateway &&
        (llmProviderName(preset) + ' ' + preset.id + aliases).toLowerCase().includes(query)
    })
  }

  private matchesProvider(key: string): boolean {
    return AppStrings.get(key).toLowerCase().includes(this.providerSearch.keyword.trim().toLowerCase())
  }

  private selectedProvider(id: string): boolean {
    return !this.providerPending &&
      (this.isCodexSource() ? id === 'codex' : this.editing.profile.providerPresetId === id)
  }

  private pickProvider(preset?: LlmProviderPreset, codex: boolean = false): void {
    this.providerSheet = false
    this.chooseProvider(preset, codex)
  }

  private toast(message: ResourceStr): void {
    this.getUIContext().getPromptAction().showToast({ message: message })
  }

  @Builder
  private ProviderMark(id: string) {
    if (llmProviderIcon(id) !== undefined) {
      Image(llmProviderIcon(id))
        .width(22)
        .height(22)
        .objectFit(ImageFit.Contain)
    } else {
      SymbolGlyph($r('sys.symbol.cloud'))
        .fontSize(22)
        .fontColor([$r('sys.color.font_secondary')])
    }
  }

  @Builder
  private ProviderRow(id: string, title: string, preset?: LlmProviderPreset) {
    ConciseListRow({
      title: title,
      prefixActsAsLeading: true,
      prefixPaddingLeft: ThemeConstants.SPACE_MD,
      prefixBuilderParam: () => {
        this.ProviderMark(id)
      },
      showChevron: false,
      trailingIcon: this.selectedProvider(id) ? $r('sys.symbol.checkmark') : undefined,
      trailingIconColor: ThemeConstants.BRAND_PRIMARY,
      trailingIconAction: () => {
        this.pickProvider(preset, id === 'codex')
      },
      action: () => {
        this.pickProvider(preset, id === 'codex')
      },
    })
  }

  @Builder
  private ProviderSection(gateway: boolean) {
    if (this.providers(gateway).length > 0) {
      ListItem() {
        Column({ space: ThemeConstants.SPACE_XS }) {
          SectionHeader({ title: AppStrings.get(gateway ? 'llm_provider_gateways' : 'llm_provider_direct') })
          GroupedListSection({ inModal: true }) {
            ForEach(this.providers(gateway), (item: LlmProviderPreset, index: number) => {
              if (index > 0) {
                ListRowDivider()
              }
              this.ProviderRow(item.id, llmProviderName(item), item)
            }, (item: LlmProviderPreset): string => item.id)
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
    }
  }

  @Builder
  private ProviderPicker() {
    AppModalScaffold({
      title: AppStrings.get('llm_provider_choose'),
      titleBottom: this.providerSearch.slot(this.getUIContext()),
      showConfirmAction: false,
      closeAction: () => {
        this.providerSheet = false
      },
      scroller: this.providerSheetScroller,
    }) {
      this.ProviderSection(false)
      this.ProviderSection(true)
      if (this.matchesProvider('llm_source_custom') ||
        this.matchesProvider('llm_source_type_codex')) {
        ListItem() {
          GroupedListSection({ inModal: true }) {
            if (this.matchesProvider('llm_source_custom')) {
              this.ProviderRow('', AppStrings.get('llm_source_custom'))
            }
            if (this.matchesProvider('llm_source_type_codex')) {
              if (this.matchesProvider('llm_source_custom')) {
                ListRowDivider()
              }
              this.ProviderRow('codex', AppStrings.get('llm_source_type_codex'))
            }
          }
        }
      } else if (this.providers(false).length === 0 && this.providers(true).length === 0) {
        ListItem() {
          CardEmptyState({
            message: $r('app.string.search_no_results'),
            expand: false,
          })
        }
      }
    }
  }

  @Builder
  private KeyField() {
    Row({ space: ThemeConstants.SPACE_SM }) {
      SettingsTextField({
        label: $r('app.string.llm_source_api_key'),
        value: this.editing.apiKey,
        inputType: InputType.Password,
        automaticInputFill: false,
        inputHeight: ThemeConstants.COMPACT_FORM_INPUT_HEIGHT,
        hidePadding: true,
        isEnabled: !this.deleting,
        onInputBlur: () => {
          void this.refreshQuota()
        },
        onSubmit: () => {
          void this.refreshQuota()
        },
        onChange: (value: string) => {
          if (!this.deleting) {
            this.editField('key', value)
          }
        },
      }).layoutWeight(1)
      AppIconButton({
        icon: this.connectionIcon(),
        labelText: this.probeLabel(),
        isEnabled: !this.deleting,
        // Detection shares the native input surface height and aligns to its bottom.
        buttonSize: ThemeConstants.COMPACT_FORM_INPUT_HEIGHT,
        iconSize: ThemeConstants.FONT_SIZE_H2,
        tint: $r('sys.color.font_primary'),
        loading: this.checking.includes(''),
        action: () => {
          this.inspectConnection()
        },
      })
    }.width('100%').alignItems(VerticalAlign.Bottom)
  }

  // Let ArkUI instantiate and update the icon through a named builder in the row's suffix slot.
  @Builder
  private CodexConnectionCheckButton() {
    AppIconButton({
      icon: this.connectionIcon(),
      labelText: this.probeLabel(),
      iconSize: ThemeConstants.FONT_SIZE_H2,
      tint: $r('sys.color.font_primary'),
      loading: this.checking.includes(''),
      action: () => {
        this.inspectConnection()
      },
    })
  }

  build() {
    HdsNavDestination() {
      Column() {
        SecondaryListScaffold({
          scroller: this.scroller,
          bottomPadding: ThemeConstants.SPACE_XL,
          alwaysEnableEdgeSpring: true,
        }) {
        if (this.loaded) {
          ListItem() {
            GroupedListSection() {
              ConciseListRow({
                title: $r('app.string.llm_provider_label'),
                prefixActsAsLeading: true,
                prefixPaddingLeft: ThemeConstants.SPACE_MD,
                prefixBuilderParam: () => {
                  this.ProviderMark(
                    this.isCodexSource() ? 'codex' : this.editing.profile.providerPresetId,
                  )
                },
                trailingText: this.providerPending
                  ? $r('app.string.llm_provider_choose')
                  : (this.presetName().length > 0
                    ? this.presetName()
                    : $r('app.string.llm_source_custom')),
                isEnabled: !this.deleting && !this.codexLoginBusy && !this.codexConnected,
                action: () => {
                  this.getUIContext().getFocusController().clearFocus()
                  this.providerSearch.keyword = ''
                  this.providerSearch.seedSeq++
                  this.providerSheet = true
                },
              })
            }
          }
          ListItem() {
            GroupedListSection() {
              Column({ space: ThemeConstants.SPACE_MD }) {
                SettingsTextField({
                  label: $r('app.string.llm_source_name'),
                  value: this.editing.profile.displayName,
                  placeholder: this.presetName().length > 0
                    ? this.presetName()
                    : $r('app.string.llm_source_name_hint'),
                  inputHeight: ThemeConstants.COMPACT_FORM_INPUT_HEIGHT,
                  hidePadding: true,
                  isEnabled: !this.deleting,
                  onChange: (value: string) => {
                    if (!this.deleting) {
                      this.editField('name', value)
                    }
                  },
                })
                if (!this.providerPending && !this.isCodexSource()) {
                  if (!this.isPreset()) {
                    SettingsTextField({
                      label: $r('app.string.llm_source_base_url'),
                      value: this.editing.profile.baseUrl,
                      placeholder: 'https://api.openai.com/v1',
                      inputHeight: ThemeConstants.COMPACT_FORM_INPUT_HEIGHT,
                      hidePadding: true,
                      isEnabled: !this.deleting,
                      onChange: (value: string) => {
                        if (!this.deleting) {
                          this.editField('url', value)
                        }
                      },
                    })
                  }
                  this.KeyField()
                }
              }.padding(ThemeConstants.SPACE_MD)
            }
          }
          if (!this.providerPending && !this.isPreset()) {
            if (this.isCodexSource()) {
              ListItem() {
                Column({ space: ThemeConstants.SPACE_SM }) {
                  GroupedListSection() {
                    ConciseListRow({
                      title: this.codexConnected
                        ? $r('app.string.llm_source_codex_account')
                        : $r('app.string.comic_translation_codex_login'),
                      subtitle: this.codexStatusSubtitle(),
                      subtitleMaxLines: 20,
                      wrapTitle: true,
                      leadingIcon: $r('sys.symbol.person'),
                      showChevron: false,
                      trailingText: this.codexConnected
                        ? $r('app.string.comic_translation_codex_connected')
                        : (this.codexLoginBusy && this.codexUserCode.length > 0
                          ? $r('app.string.llm_source_codex_copy_code')
                          : ''),
                      isEnabled: !this.deleting,
                      action: () => {
                        this.handleCodexAccountAction()
                      },
                    })
                  }
                  Text($r('app.string.comic_translation_codex_experimental_hint'))
                    .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
                    .fontColor($r('sys.color.font_tertiary'))
                    .width('100%')
                    .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
                }.width('100%').alignItems(HorizontalAlign.Start)
              }
            } else {
              ListItem() {
                Column({ space: ThemeConstants.SPACE_XS }) {
                  SectionHeader({ title: $r('app.string.llm_supported_apis') })
                  GroupedListSection() {
                    ConciseListRow({
                      title: 'Chat Completions',
                      wrapTitle: true,
                      hasSwitch: true,
                      showChevron: false,
                      checked: this.editing.profile.capabilities.chatCompletions,
                      switchAction: (value: boolean) => {
                        if (!this.deleting) {
                          this.setCapability('chat', value)
                        }
                      },
                    })
                    ListRowDivider()
                    ConciseListRow({
                      title: 'Responses',
                      wrapTitle: true,
                      hasSwitch: true,
                      showChevron: false,
                      checked: this.editing.profile.capabilities.responses,
                      switchAction: (value: boolean) => {
                        if (!this.deleting) {
                          this.setCapability('responses', value)
                        }
                      },
                    })
                    ListRowDivider()
                    ConciseListRow({
                      title: $r('app.string.llm_source_support_manga'),
                      wrapTitle: true,
                      hasSwitch: true,
                      showChevron: false,
                      checked: this.editing.profile.capabilities.imageInput,
                      switchAction: (value: boolean) => {
                        if (!this.deleting) {
                          this.setCapability('image-input', value)
                        }
                      },
                    })
                    ListRowDivider()
                    ConciseListRow({
                      title: $r('app.string.llm_source_support_catalog'),
                      wrapTitle: true,
                      hasSwitch: true,
                      showChevron: false,
                      checked: this.editing.profile.capabilities.modelCatalog,
                      switchAction: (value: boolean) => {
                        if (!this.deleting) {
                          this.setCapability('catalog', value)
                        }
                      },
                    })
                  }
                }.width('100%').alignItems(HorizontalAlign.Start)
              }
            }
          }
          if ((!this.isCodexSource() && this.editing.profile.baseUrl.length > 0) ||
            this.codexConnected) {
            ListItem() {
              GroupedListSection() {
                if (this.isCodexSource()) {
                  ConciseListRow({
                    title: $r('app.string.llm_check_action'),
                    showChevron: false,
                    suffixBuilderParam: () => {
                      this.CodexConnectionCheckButton()
                    },
                    action: () => {
                      this.inspectConnection()
                    },
                  })
                  ListRowDivider()
                }
                ConciseListRow({
                  title: $r('app.string.llm_model_available'),
                  leadingIcon: $r('sys.symbol.list_square'),
                  isEnabled: !this.deleting,
                  action: () => {
                    this.openModels()
                  },
                })
              }
            }
          }
          if (this.isCodexSource() && this.codexConnected && this.codexAccountId.length > 0) {
            ListItem() {
              ModelProviderUsage({
                lines: this.codexMeters(),
                refreshing: this.codexUsageRefreshing,
                plan: this.codexUsage?.planType ?? '',
                updatedAt: this.codexUsage?.fetchedAtMs ?? 0,
                errorCode: this.quotaError.length > 0
                  ? this.quotaError
                  : (this.codexUsage !== null && this.codexMeters().length === 0
                    ? 'unavailable'
                    : ''),
                refresh: () => {
                  void this.refreshCodexUsage()
                },
              })
            }
          } else if (this.hasQuota() && !this.quotaDirty) {
            ListItem() {
              ModelProviderUsage({
                lines: this.quotaSnapshot?.lines ?? [],
                refreshing: this.quotaRequest.length > 0,
                updatedAt: this.quotaSnapshot?.at ?? 0,
                errorCode: this.quotaError,
                refresh: () => {
                  void this.refreshQuota(true)
                },
              })
            }
          }
          if (!this.isNew) {
            ListItem() {
              GroupedListSection() {
                ConciseListRow({
                  title: $r('app.string.llm_source_delete'),
                  leadingIcon: $r('sys.symbol.trash'),
                  destructive: true,
                  showChevron: false,
                  isEnabled: !this.deleting && !this.codexLoginBusy,
                  action: () => {
                    this.confirmDelete()
                  },
                })
              }
            }
          }
        } else if (this.loadFailed) {
          ListItem() {
            PageErrorState({
              message: $r('app.string.reader_translation_settings_load_failed'),
              expand: false,
              retryAction: () => {
                void this.load(this.sourceProfileId)
              },
            })
          }
        } else {
          ListItem() {
            PageLoadingState({ expand: false })
          }
        }
      }
      }
      .width('100%')
      .height('100%')
      .bindSheet($$this.providerSheet, this.ProviderPicker, appSheetOptions({
        height: SheetSize.LARGE,
        showClose: false,
      }))
    }
    .titleBar(immersiveTitleBar(AppStrings.get(this.isNew ? 'llm_source_add' : 'llm_source_detail_title')))
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    .onBackPressed(() => {
      return this.saveAndExit()
    })
    .onReady((context: NavDestinationContext) => {
      const params: LlmSourceDetailRouteParams | null =
        context.pathInfo.param as LlmSourceDetailRouteParams | null
      void this.load(params?.sourceProfileId ?? '')
    })
  }
}
