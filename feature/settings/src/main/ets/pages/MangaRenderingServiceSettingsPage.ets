import { common } from '@kit.AbilityKit'
import { KeyboardAvoidMode } from '@kit.ArkUI'
import { HdsNavDestination } from '@kit.UIDesignKit'
import {
  AppStrings,
  appSheetOptions,
  ComicTranslationConfigurations,
  ConciseListRow,
  DiagnosticLogger,
  GroupedListSection,
  ListRowDivider,
  MangaRenderingServiceSettings,
  MangaRenderingServiceSettingsSnapshot,
  MangaTranslatorUiAccount,
  MangaTranslatorUiAccountStore,
  MangaTranslatorUiSessionService,
  MangaTranslatorUiWholePageBackend,
  SecondaryListScaffold,
  SettingsTextField,
  ThemeConstants,
  immersiveTitleBar,
} from 'shared'
import {
  loadMangaGuideMarkdown,
  MANGA_TRANSLATOR_GUIDE_FILE,
  MangaTranslationGuideSheet,
} from './MangaTranslationGuideSheet'

const CONNECTION_IDLE: string = 'idle'
const CONNECTION_RUNNING: string = 'running'
const CONNECTION_OK: string = 'ok'
const CONNECTION_FAILED: string = 'failed'

@ComponentV2
export struct MangaRenderingServiceSettingsPage {
  @Local private baseUrlDraft: string = '';
  @Local private usernameDraft: string = '';
  @Local private passwordDraft: string = '';
  @Local private credentialDirty: boolean = false;
  @Local private loaded: boolean = false;
  @Local private connectionState: string = CONNECTION_IDLE;
  @Local private connectionFailure: string = '';
  @Local private guideShown: boolean = false;
  @Local private guideMarkdown: string = '';
  private scroller: Scroller = new Scroller();
  private guideScroller: Scroller = new Scroller();
  private loadedCredential: MangaTranslatorUiAccount = new MangaTranslatorUiAccount();
  private loadedSnapshot: MangaRenderingServiceSettingsSnapshot =
    new MangaRenderingServiceSettingsSnapshot();

  aboutToAppear(): void {
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE)
    void this.load()
  }

  aboutToDisappear(): void {
    if (this.loaded) {
      void this.persist(false)
    }
    this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.OFFSET)
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private async load(): Promise<void> {
    try {
      const snapshot: MangaRenderingServiceSettingsSnapshot =
        await MangaRenderingServiceSettings.load(this.ctx())
      const credential: MangaTranslatorUiAccount =
        await MangaTranslatorUiAccountStore.read(this.ctx())
      this.loadedSnapshot = snapshot.copy()
      this.baseUrlDraft = snapshot.baseUrl
      this.loadedCredential = credential.copy()
      this.usernameDraft = credential.username
      this.passwordDraft = credential.password
      this.credentialDirty = false
      this.loaded = true
    } catch (error) {
      DiagnosticLogger.warn('comic-translation', 'render_service_load_failed', (error as Error).message)
      this.toast($r('app.string.comic_render_service_save_failed', (error as Error).message))
    }
  }

  private async persist(showFailureToast: boolean = true): Promise<boolean> {
    const snapshot: MangaRenderingServiceSettingsSnapshot = this.loadedSnapshot.copy()
    snapshot.baseUrl = this.baseUrlDraft
    try {
      const credential: MangaTranslatorUiAccount | null = this.credentialDirty
        ? this.draftCredential()
        : null
      await MangaRenderingServiceSettings.save(this.ctx(), snapshot)
      if (credential !== null) {
        await MangaTranslatorUiAccountStore.save(this.ctx(), credential)
        this.loadedCredential = credential.copy()
        this.credentialDirty = false
        MangaTranslatorUiSessionService.clearCachedSessions()
      }
      await ComicTranslationConfigurations.syncActive(this.ctx())
      const stored: MangaRenderingServiceSettingsSnapshot =
        await MangaRenderingServiceSettings.load(this.ctx())
      this.loadedSnapshot = stored.copy()
      this.baseUrlDraft = stored.baseUrl
      return true
    } catch (error) {
      DiagnosticLogger.warn('comic-translation', 'render_service_save_failed', (error as Error).message)
      if (showFailureToast) {
        this.toast($r('app.string.comic_render_service_save_failed', (error as Error).message))
      }
      return false
    }
  }

  private draftCredential(): MangaTranslatorUiAccount {
    if (this.usernameDraft.length === 0 && this.passwordDraft.length === 0) {
      return new MangaTranslatorUiAccount()
    }
    return MangaTranslatorUiAccount.account(this.usernameDraft, this.passwordDraft)
  }

  private effectiveCredential(): MangaTranslatorUiAccount {
    return this.credentialDirty ? this.draftCredential() : this.loadedCredential.copy()
  }

  private connectionSubtitle(): ResourceStr {
    if (this.connectionState === CONNECTION_RUNNING) {
      return $r('app.string.comic_render_service_check_running')
    }
    if (this.connectionState === CONNECTION_OK) {
      return $r('app.string.comic_render_service_check_success')
    }
    if (this.connectionState === CONNECTION_FAILED) {
      return $r('app.string.comic_render_service_check_failed')
    }
    return $r('app.string.comic_render_service_check_hint')
  }

  private checkEnabled(): boolean {
    return this.connectionState !== CONNECTION_RUNNING &&
      this.baseUrlDraft.trim().length > 0 &&
      this.usernameDraft.length > 0 &&
      this.passwordDraft.length > 0
  }

  private async checkConnection(): Promise<void> {
    if (this.connectionState === CONNECTION_RUNNING || !await this.persist(true)) {
      return
    }
    if (this.baseUrlDraft.trim().length === 0) {
      this.toast($r('app.string.comic_render_service_url_required'))
      return
    }
    this.connectionState = CONNECTION_RUNNING
    this.connectionFailure = ''
    const credential: MangaTranslatorUiAccount = this.effectiveCredential()
    try {
      const backend: MangaTranslatorUiWholePageBackend = new MangaTranslatorUiWholePageBackend(
        this.ctx(),
        this.baseUrlDraft.trim(),
        credential.username,
        credential.password,
      )
      await backend.checkConnection()
      this.connectionState = CONNECTION_OK
      this.toast($r('app.string.comic_render_service_check_success'))
    } catch (error) {
      this.connectionState = CONNECTION_FAILED
      const failure: Error = error as Error
      this.connectionFailure = failure.message
      DiagnosticLogger.warn('comic-translation', 'render_service_check_failed', failure.message)
    }
  }

  private async openGuide(): Promise<void> {
    this.guideShown = true
    this.guideMarkdown = ''
    try {
      const markdown: string = await loadMangaGuideMarkdown(this.ctx(), MANGA_TRANSLATOR_GUIDE_FILE)
      if (this.guideShown) {
        this.guideMarkdown = markdown
      }
    } catch (error) {
      DiagnosticLogger.warn('comic-translation', 'render_service_guide_failed', (error as Error).message)
      if (this.guideShown) {
        this.toast($r('app.string.comic_render_service_guide_failed'))
      }
    }
  }

  private toast(message: ResourceStr): void {
    this.getUIContext().getPromptAction().showToast({ message: message })
  }

  @Builder
  private CheckingSuffix() {
    LoadingProgress()
      .width(22)
      .height(22)
      .color(ThemeConstants.BRAND_PRIMARY)
  }

  @Builder
  private GuideSheet() {
    MangaTranslationGuideSheet({
      guideFile: MANGA_TRANSLATOR_GUIDE_FILE,
      guideMarkdown: this.guideMarkdown,
      onClose: () => {
        this.guideShown = false
      },
    })
  }

  build() {
    HdsNavDestination() {
      SecondaryListScaffold({
        scroller: this.scroller,
        bottomPadding: ThemeConstants.SPACE_XL,
        alwaysEnableEdgeSpring: true,
      }) {
        if (this.loaded) {
          ListItem() {
            GroupedListSection() {
              Column() {
                ConciseListRow({
                  title: $r('app.string.comic_render_service_guide'),
                  subtitle: $r('app.string.comic_render_service_guide_hint'),
                  leadingIcon: $r('sys.symbol.link'),
                  action: () => {
                    void this.openGuide()
                  },
                })
              }
              .bindSheet($$this.guideShown, this.GuideSheet, appSheetOptions({
                height: SheetSize.LARGE,
                showClose: false,
              }))
              ListRowDivider()
              Column({ space: ThemeConstants.SPACE_MD }) {
                SettingsTextField({
                  label: $r('app.string.comic_render_service_url'),
                  value: this.baseUrlDraft,
                  placeholder: 'http://192.168.1.100:8000',
                  onChange: (value: string) => {
                    this.baseUrlDraft = value
                    this.connectionState = CONNECTION_IDLE
                  },
                })
                SettingsTextField({
                  label: $r('app.string.comic_render_service_username'),
                  value: this.usernameDraft,
                  onChange: (value: string) => {
                    this.usernameDraft = value
                    this.credentialDirty = true
                    this.connectionState = CONNECTION_IDLE
                  },
                })
                SettingsTextField({
                  label: $r('app.string.comic_render_service_password'),
                  value: this.passwordDraft,
                  inputType: InputType.Password,
                  onChange: (value: string) => {
                    this.passwordDraft = value
                    this.credentialDirty = true
                    this.connectionState = CONNECTION_IDLE
                  },
                })
              }
              .width('100%')
              .padding(ThemeConstants.SPACE_MD)
              ListRowDivider()
              if (this.connectionState === CONNECTION_RUNNING) {
                ConciseListRow({
                  title: $r('app.string.comic_render_service_check'),
                  subtitle: this.connectionSubtitle(),
                  subtitleMaxLines: 3,
                  showChevron: false,
                  isEnabled: false,
                  suffixBuilderParam: () => {
                    this.CheckingSuffix()
                  },
                  action: () => {
                    void this.checkConnection()
                  },
                })
              } else {
                ConciseListRow({
                  title: $r('app.string.comic_render_service_check'),
                  subtitle: this.connectionSubtitle(),
                  subtitleMaxLines: 3,
                  showChevron: false,
                  isEnabled: this.checkEnabled(),
                  action: () => {
                    void this.checkConnection()
                  },
                })
              }
            }
          }
        }
      }
    }
    .titleBar(immersiveTitleBar(AppStrings.get('comic_render_service_title')))
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
  }
}
