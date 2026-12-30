import { HdsNavDestination } from '@kit.UIDesignKit'
import { common, bundleManager } from '@kit.AbilityKit'
import { CustomContentDialog } from '@kit.ArkUI'
import {
  AppStrings,
  BackupAppMetadata,
  BackupParseResult,
  BackupPreview,
  BackupRestoreResult,
  BackupService,
  CacheStat,
  ComicTranslationRuntimeService,
  CommentTranslationService,
  ConciseListRow,
  EhPageCacheService,
  GroupedListSection,
  ImagePipelineService,
  ReaderImageCacheSettings,
  SecondaryListScaffold,
  SettingsCheckedMenuItem,
  ThemeConstants,
  ListRowDivider,
  connectNavStack,
  NavStackHolder,
  connectSafeMode,
  immersiveTitleBar,
  SafeModeState,
} from 'shared'
import {
  BackupFilePickerCoordinator,
  BackupImportSelection,
} from '../model/BackupFilePickerCoordinator'

/**
 * Storage page. Every cache is a row in a grouped card showing item count + byte size with an explicit
 * per-row clear button; clear-all sits
 * at the end of that same card. Sync is a top-level storage action; backup & restore is inlined here
 * (no separate sub-page): export dumps the settings store to a file (optionally including the sensitive
 * login/account/API bundle, which then requires a password and is AES-256-GCM encrypted); import reads a
 * file, prompts for the password if encrypted, and re-hydrates settings without a restart.
 */
@ComponentV2
export struct CacheSettingsPage {
  @Local pageStat: CacheStat = new CacheStat();
  @Local imageStat: CacheStat = new CacheStat();
  @Local commentStat: CacheStat = new CacheStat();
  @Local comicTranslationStat: CacheStat = new CacheStat();
  @Local navStackHolder: NavStackHolder = connectNavStack();
  @Local isFirstSecondaryDestination: boolean = false;
  private stack: NavPathStack = connectNavStack().stack;
  @Local clearing: boolean = false;
  @Local readerCacheLimitMb: number = 1024;
  // Backup state.
  @Local includeSecrets: boolean = false;
  @Local exportPwd: string = '';
  @Local exportPwd2: string = '';
  @Local importPwd: string = '';
  @Local busy: boolean = false;
  @Local safeMode: SafeModeState = connectSafeMode();
  private appVersion: string = '';
  private appVersionCode: number = 0;
  private pendingImportRaw: string = '';
  private scroller: Scroller = new Scroller();
  private importPasswordDialogController: CustomDialogController = new CustomDialogController({
    builder: CustomContentDialog({
      primaryTitle: $r('app.string.backup_encrypted_title'),
      contentBuilder: () => {
        this.ImportPasswordDialogContent()
      },
      buttons: [
        {
          value: $r('app.string.common_cancel'),
          buttonStyle: ButtonStyleMode.TEXTUAL,
          action: () => {
            this.closeImportPasswordDialog()
          },
        },
        {
          value: $r('app.string.backup_import'),
          buttonStyle: ButtonStyleMode.TEXTUAL,
          action: () => {
            this.confirmDecryptImport()
          },
        },
      ],
    }),
    autoCancel: true,
    onWillDismiss: (_action: DismissDialogAction) => {
      this.importPwd = ''
      this.pendingImportRaw = ''
    },
    alignment: DialogAlignment.Center,
    customStyle: false,
  });

  private exportDialogController: CustomDialogController = new CustomDialogController({
    builder: CustomContentDialog({
      primaryTitle: $r('app.string.backup_export'),
      contentBuilder: () => {
        this.ExportDialogContent()
      },
      buttons: [
        {
          value: $r('app.string.common_cancel'),
          buttonStyle: ButtonStyleMode.TEXTUAL,
          action: () => {
            this.closeExportDialog()
          },
        },
        {
          value: $r('app.string.backup_export'),
          buttonStyle: ButtonStyleMode.TEXTUAL,
          action: () => {
            this.confirmExport()
          },
        },
      ],
    }),
    autoCancel: true,
    onWillDismiss: (_action: DismissDialogAction) => {
      this.includeSecrets = false
      this.exportPwd = ''
      this.exportPwd2 = ''
    },
    alignment: DialogAlignment.Center,
    customStyle: false,
  });

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  aboutToAppear(): void {
    this.readerCacheLimitMb = ReaderImageCacheSettings.limitMb()
    this.refreshAll()
    try {
      const info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION,
      )
      this.appVersion = info.versionName
      this.appVersionCode = info.versionCode
    } catch (_error) {
      this.appVersion = '0'
      this.appVersionCode = 0
    }
  }

  // ── Cache ───────────────────────────────────────────────────────────────
  private refreshAll(): void {
    EhPageCacheService.stat(this.ctx()).then((s: CacheStat) => {
      this.pageStat = s
    })
    ImagePipelineService.stat(this.ctx()).then((s: CacheStat) => {
      this.imageStat = s
    })
    CommentTranslationService.stat(this.ctx()).then((s: CacheStat) => {
      this.commentStat = s
    })
    ComicTranslationRuntimeService.statGeneratedCache(this.ctx()).then((s: CacheStat) => {
      this.comicTranslationStat = s
    })
  }

  private statFor(key: string): CacheStat {
    if (key === 'page') {
      return this.pageStat
    }
    if (key === 'image') {
      return this.imageStat
    }
    if (key === 'comment') {
      return this.commentStat
    }
    if (key === 'comic') {
      return this.comicTranslationStat
    }
    return this.pageStat
  }

  private clearFor(key: string): Promise<void> {
    if (key === 'page') {
      return EhPageCacheService.clearAll(this.ctx())
    }
    if (key === 'image') {
      return this.clearImageCaches()
    }
    if (key === 'comment') {
      return CommentTranslationService.clear(this.ctx())
    }
    if (key === 'comic') {
      return ComicTranslationRuntimeService.clearGeneratedCache(this.ctx())
    }
    return Promise.resolve()
  }

  private formatBytes(bytes: number): string {
    if (bytes < 1024) {
      return `${bytes} B`
    }
    const kb: number = bytes / 1024
    if (kb < 1024) {
      return `${kb.toFixed(1)} KB`
    }
    const mb: number = kb / 1024
    if (mb < 1024) {
      return `${mb.toFixed(1)} MB`
    }
    return `${(mb / 1024).toFixed(2)} GB`
  }

  private summary(stat: CacheStat): string {
    return `${stat.count} ${AppStrings.get('cache_items_unit')} · ${this.formatBytes(stat.bytes)}`
  }

  private totalBytes(): number {
    return this.pageStat.bytes + this.imageStat.bytes + this.commentStat.bytes +
      this.comicTranslationStat.bytes
  }

  private readerCacheLimitLabel(): string {
    if (this.readerCacheLimitMb >= 1024) {
      return `${this.readerCacheLimitMb / 1024} GB`
    }
    return `${this.readerCacheLimitMb} MB`
  }

  private setReaderCacheLimit(limitMb: number): void {
    this.readerCacheLimitMb = limitMb
    ReaderImageCacheSettings.setLimitMb(this.ctx(), limitMb)
      .then(() => ImagePipelineService.pruneReaderFileCache(this.ctx()))
      .then(() => this.refreshAll())
  }

  @Builder
  private ReaderCacheLimitMenuItem(
    limitMb: number,
    label: string,
    select: (action: () => void) => void,
  ) {
    SettingsCheckedMenuItem({
      label: label,
      selected: this.readerCacheLimitMb === limitMb,
      selectAction: () => {
        select(() => {
          this.setReaderCacheLimit(limitMb)
        })
      },
    })
  }

  @Builder
  private ReaderCacheLimitMenu(select: (action: () => void) => void) {
    Menu() {
      this.ReaderCacheLimitMenuItem(256, '256 MB', select)
      this.ReaderCacheLimitMenuItem(512, '512 MB', select)
      this.ReaderCacheLimitMenuItem(1024, '1 GB', select)
      this.ReaderCacheLimitMenuItem(2048, '2 GB', select)
    }
  }

  private confirmThenClear(message: Resource, clear: () => void): void {
    this.getUIContext().showAlertDialog({
      message: message,
      primaryButton: {
        value: $r('app.string.common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: $r('app.string.common_clear'),
        fontColor: Color.Red,
        action: clear,
      },
    })
  }

  private runClear(work: Promise<void>): void {
    if (this.clearing) {
      return
    }
    this.clearing = true
    work
      .then(() => {
        this.getUIContext()
          .getPromptAction()
          .showToast({ message: $r('app.string.cache_cleared') })
      })
      .finally(() => {
        this.clearing = false
        this.refreshAll()
      })
  }

  private async clearEverything(): Promise<void> {
    await EhPageCacheService.clearAll(this.ctx())
    await this.clearImageCaches()
    await CommentTranslationService.clear(this.ctx())
    await ComicTranslationRuntimeService.clearGeneratedCache(this.ctx())
  }

  private async clearImageCaches(): Promise<void> {
    await ImagePipelineService.clearCache(this.ctx())
  }

  // ── Backup ──────────────────────────────────────────────────────────────
  private toast(message: ResourceStr): void {
    this.getUIContext().getPromptAction().showToast({ message: message })
  }

  private metadata(): BackupAppMetadata {
    return { appVersion: this.appVersion, appVersionCode: this.appVersionCode }
  }

  private importFailureText(result: BackupParseResult): ResourceStr {
    if (result.code === 'too_large') {
      return $r('app.string.backup_import_too_large')
    }
    if (result.code === 'not_json') {
      return $r('app.string.backup_import_not_json')
    }
    if (result.code === 'foreign_backup') {
      return $r('app.string.backup_import_foreign')
    }
    if (result.code === 'unsupported_version') {
      return $r('app.string.backup_import_unsupported')
    }
    if (result.code === 'bad_checksum') {
      return $r('app.string.backup_import_bad_checksum')
    }
    if (result.code === 'malformed') {
      return $r('app.string.backup_import_malformed')
    }
    return $r('app.string.backup_import_invalid')
  }

  private localDataCount(preview: BackupPreview): number {
    const counts = preview.counts.localData
    if (counts === undefined) {
      return 0
    }
    return counts.readProgress + counts.viewedHistory + counts.localFavorites + counts.searchHistory +
      counts.localBlockRules + counts.imageBlockRules + counts.customProfiles + (counts.pageBookmarks ?? 0)
  }

  private restorePreviewMessage(preview: BackupPreview): string {
    const lines: string[] = [
      AppStrings.get('backup_restore_confirm_message'),
      '',
      `${AppStrings.get('backup_restore_preview_version')}: ${preview.appVersion} (${preview.appVersionCode})`,
      `${AppStrings.get('backup_restore_preview_type')}: ${preview.hasSecrets ?
        AppStrings.get('backup_restore_preview_encrypted') :
        AppStrings.get('backup_restore_preview_plain')}`,
      `${AppStrings.get('backup_restore_preview_preferences')}: ${preview.counts.preferences}`,
      `${AppStrings.get('backup_restore_preview_local_data')}: ${this.localDataCount(preview)}`,
    ]
    if (preview.hasSecrets) {
      const secretCount: number = preview.counts.secrets === undefined ? 0 : preview.counts.secrets
      lines.push(`${AppStrings.get('backup_restore_preview_secrets')}: ${secretCount}`)
    }
    return lines.join('\n')
  }

  private timeStamp(): string {
    const d: Date = new Date()
    const p = (n: number): string => (n < 10 ? `0${n}` : `${n}`)
    return `${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}${p(d.getHours())}${p(d.getMinutes())}`
  }

  private openExport(): void {
    this.includeSecrets = false
    this.exportPwd = ''
    this.exportPwd2 = ''
    this.exportDialogController.open()
  }

  private confirmExport(): void {
    if (this.busy) {
      return
    }
    if (this.includeSecrets) {
      if (this.exportPwd.length === 0) {
        this.toast($r('app.string.backup_password_required'))
        return
      }
      if (this.exportPwd !== this.exportPwd2) {
        this.toast($r('app.string.backup_password_mismatch'))
        return
      }
    }
    this.busy = true
    BackupFilePickerCoordinator.exportBackup(
      this.ctx(),
      this.metadata(),
      { includeSecrets: this.includeSecrets, password: this.exportPwd },
      this.timeStamp(),
    )
      .then(() => {
        this.closeExportDialog()
        this.exportPwd = ''
        this.exportPwd2 = ''
        this.toast($r('app.string.backup_export_done'))
      })
      .catch((error: Error) => {
        if (error.message !== 'save cancelled') {
          this.toast($r('app.string.backup_export_failed'))
        }
      })
      .finally(() => {
        this.busy = false
      })
  }

  private startImport(): void {
    if (this.busy) {
      return
    }
    this.busy = true
    BackupFilePickerCoordinator.selectImport(this.ctx())
      .then((selection: BackupImportSelection) => {
        const result: BackupParseResult = selection.parseResult
        if (result.encrypted === true) {
          this.pendingImportRaw = selection.raw
          this.importPwd = ''
          this.importPasswordDialogController.open()
          return
        }
        if (!result.ok || result.envelope === undefined) {
          if (result.code === 'plaintext_secret') {
            this.showRestoreFailure({ ok: false, restoredSections: [], failedSections: ['secrets'], message: result.code })
          } else {
            this.toast(this.importFailureText(result))
          }
          return
        }
        this.confirmRestore(result)
      })
      .catch((error: Error) => {
        if (error.message === 'backup file is too large') {
          this.toast($r('app.string.backup_import_too_large'))
        } else if (error.message !== 'open cancelled') {
          this.toast($r('app.string.backup_import_invalid'))
        }
      })
      .finally(() => {
        this.busy = false
      })
  }

  private confirmDecryptImport(): void {
    if (this.busy || this.importPwd.length === 0) {
      return
    }
    this.busy = true
    BackupFilePickerCoordinator.decryptSelected(this.pendingImportRaw, this.importPwd)
      .then((result: BackupParseResult) => {
        if (!result.ok || result.envelope === undefined) {
          this.toast(
            result.code === 'bad_password'
              ? $r('app.string.backup_bad_password')
              : this.importFailureText(result),
          )
          return
        }
        this.closeImportPasswordDialog()
        this.importPwd = ''
        this.pendingImportRaw = ''
        this.confirmRestore(result)
      })
      .finally(() => {
        this.busy = false
      })
  }

  private closeImportPasswordDialog(): void {
    try {
      this.importPasswordDialogController.close()
    } catch (_error) {
      // Dialog may already be dismissed by tapping outside.
    }
    this.importPwd = ''
    this.pendingImportRaw = ''
  }

  private closeExportDialog(): void {
    try {
      this.exportDialogController.close()
    } catch (_error) {
      // Dialog may already be dismissed by tapping outside.
    }
  }

  private showRestoreFailure(result: BackupRestoreResult): void {
    const lines: string[] = []
    for (const section of result.failedSections) {
      if (section === 'preferences') {
        lines.push(AppStrings.get('backup_restore_preview_preferences'))
      } else if (section === 'localData') {
        lines.push(AppStrings.get('backup_restore_preview_local_data'))
      } else if (section === 'secrets') {
        lines.push(AppStrings.get('backup_restore_preview_secrets'))
      }
    }
    // Only translated, allowlisted messages reach the dialog. Never interpolate file or error text.
    const phase: string = result.message.split('_rollback_failed')[0]
    switch (phase) {
      case 'plaintext_secret':
        lines.push(AppStrings.get('backup_failure_plaintext'))
        break
      case 'sync':
        lines.push(AppStrings.get('backup_failure_sync'))
        break
      case 'snapshot':
        lines.push(AppStrings.get('backup_failure_snapshot'))
        break
      case 'webdav':
        lines.push(AppStrings.get('backup_failure_webdav'))
        break
      case 'reapply':
        lines.push(AppStrings.get('backup_failure_reapply'))
        break
      case 'write':
        lines.push(AppStrings.get('backup_failure_write'))
        break
      default:
        lines.push(AppStrings.get('backup_import_invalid'))
    }
    if (result.message.endsWith('_rollback_failed')) {
      lines.push(AppStrings.get('backup_failure_rollback'))
    } else if (phase === 'write' || phase === 'webdav' || phase === 'reapply') {
      lines.push(AppStrings.get('backup_failure_reverted'))
    }
    this.getUIContext().showAlertDialog({
      title: $r('app.string.backup_failure_title'),
      message: lines.join('\n'),
      confirm: { value: $r('app.string.common_ok'), action: () => {} },
    })
  }

  // Restore overwrites the current settings, so confirm first.
  private confirmRestore(result: BackupParseResult): void {
    const envelope = result.envelope
    if (envelope === undefined) {
      return
    }
    const preview: BackupPreview = BackupService.preview(envelope)
    this.getUIContext().showAlertDialog({
      title: $r('app.string.backup_restore_confirm_title'),
      message: this.restorePreviewMessage(preview),
      primaryButton: { value: $r('app.string.common_cancel'), action: () => {} },
      secondaryButton: {
        value: $r('app.string.backup_restore_apply'),
        action: () => {
          this.busy = true
          BackupFilePickerCoordinator.restoreSelected(this.ctx(), envelope)
            .then((restore: BackupRestoreResult) => {
              if (restore.ok) {
                this.toast($r('app.string.backup_import_done'))
              } else {
                this.showRestoreFailure(restore)
              }
            })
            .catch(() => {
              this.showRestoreFailure({ ok: false, restoredSections: [], failedSections: [], message: '' })
            })
            .finally(() => {
              this.busy = false
            })
        },
      },
    })
  }

  private refreshFirstSecondaryDestination(pathStack: NavPathStack): void {
    const pathNames: string[] = pathStack.getAllPathName()
    this.isFirstSecondaryDestination = pathNames.length === 1 && pathNames[0] === 'CacheSettings'
  }

  build() {
    HdsNavDestination() {
      SecondaryListScaffold({
        scroller: this.scroller,
        bottomPadding: ThemeConstants.SPACE_XL,
        alwaysEnableEdgeSpring: true,
      }) {
          ListItem() {
            Column({ space: ThemeConstants.SPACE_MD }) {
              if (!this.safeMode.restricted()) {
                GroupedListSection() {
                  ConciseListRow({
                    title: $r('app.string.settings_sync'),
                    subtitle: $r('app.string.settings_sync_hint'),
                    leadingIcon: $r('sys.symbol.cloud'),
                    action: () => {
                      connectNavStack().stack.pushPathByName('SyncSettings', null)
                    },
                  })
                }
              }
              // Backup & restore stays inlined: export and the encrypted-import password both use a
              // Dialog, keeping the two actions on the same presentation model.
              GroupedListSection() {
                ConciseListRow({
                  title: $r('app.string.backup_export'),
                  subtitle: $r('app.string.backup_export_subtitle'),
                  leadingIcon: $r('sys.symbol.cloud_and_arrow_up'),
                  showChevron: false,
                  isEnabled: !this.busy,
                  action: () => {
                    this.openExport()
                  },
                })
                ListRowDivider()
                ConciseListRow({
                  title: $r('app.string.backup_import'),
                  subtitle: $r('app.string.backup_import_subtitle'),
                  leadingIcon: $r('sys.symbol.cloud_and_arrow_down'),
                  showChevron: false,
                  isEnabled: !this.busy,
                  action: () => {
                    this.startImport()
                  },
                })
              }
              GroupedListSection() {
                ConciseListRow({
                  title: $r('app.string.cache_reader_image_limit'),
                  leadingIcon: $r('sys.symbol.externaldrive'),
                  trailingText: this.readerCacheLimitLabel(),
                  trailingDropdown: true,
                  dropdownMenuEnabled: true,
                  dropdownMenuBuilder: (select: (action: () => void) => void) => {
                    this.ReaderCacheLimitMenu(select)
                  },
                })
              }
              // Total usage header.
              Row({ space: ThemeConstants.SPACE_XS }) {
                Text($r('app.string.cache_total'))
                  .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
                  .fontColor($r('sys.color.font_secondary'))
                Text(this.formatBytes(this.totalBytes()))
                  .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('sys.color.font_secondary'))
              }
              .width('100%')
              .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
              // Caches + clear-all, all in one card (clear-all is a cache action).
              GroupedListSection() {
                this.CacheRow('page', $r('app.string.cache_page'), $r('sys.symbol.doc_text'))
                ListRowDivider()
                this.CacheRow('image', $r('app.string.cache_image'), $r('sys.symbol.picture'))
                ListRowDivider()
                this.CacheRow(
                  'comment',
                  $r('app.string.cache_comment_translation'),
                  $r('sys.symbol.translate'),
                )
                ListRowDivider()
                this.CacheRow(
                  'comic',
                  $r('app.string.cache_comic_translation'),
                  $r('sys.symbol.text_bubble_left_2'),
                )
                ListRowDivider()
                ConciseListRow({
                  title: $r('app.string.cache_clear_all'),
                  leadingIcon: $r('sys.symbol.trash'),
                  destructive: true,
                  showChevron: false,
                  isEnabled: !this.clearing,
                  action: () => {
                    this.confirmThenClear($r('app.string.cache_clear_all_confirm'), () => {
                      this.runClear(this.clearEverything())
                    })
                  },
                })
              }
            }.width('100%')
          }
        }
    }
    .titleBar(immersiveTitleBar(AppStrings.get('settings_cache')))
    .hideBackButton(this.navStackHolder.isSplitMode && this.isFirstSecondaryDestination)
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    .onReady((context: NavDestinationContext) => {
      this.refreshFirstSecondaryDestination(context.pathStack)
    })
    .onWillShow(() => {
      this.refreshFirstSecondaryDestination(this.stack)
    })
  }

  @Builder
  CacheRow(key: string, title: ResourceStr, icon: Resource) {
    ConciseListRow({
      title: title,
      subtitle: this.summary(this.statFor(key)),
      leadingIcon: icon,
      showChevron: false,
      suffixPaddingRight: 0,
      suffixBuilderParam: () => {
        this.ClearSuffix(key)
      },
    })
  }

  // Explicit per-cache clear control (the ONLY way a single cache is cleared). Disabled while a clear is
  // running or when that cache is already empty.
  @Builder
  ClearSuffix(key: string) {
    Button($r('app.string.common_clear'))
      .buttonStyle(ButtonStyleMode.NORMAL)
      .backgroundColor(Color.Transparent)
      .fontSize(ThemeConstants.FONT_SIZE_BODY)
      .fontColor(
        this.statFor(key).count > 0 && !this.clearing ? Color.Red : $r('sys.color.font_tertiary'),
      )
      .enabled(this.statFor(key).count > 0 && !this.clearing)
      .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_MD })
      .onClick(() => {
        this.confirmThenClear($r('app.string.cache_clear_confirm'), () => {
          this.runClear(this.clearFor(key))
        })
      })
  }

  @Builder
  ExportDialogContent() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      Row({ space: ThemeConstants.SPACE_SM }) {
        Column({ space: ThemeConstants.SPACE_XS }) {
          Text($r('app.string.backup_include_secrets'))
            .fontSize(ThemeConstants.FONT_SIZE_TITLE)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('sys.color.font_primary'))
            .width('100%')
          Text($r('app.string.backup_include_secrets_hint'))
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor($r('sys.color.font_secondary'))
            .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Toggle({ type: ToggleType.Switch, isOn: this.includeSecrets })
          .selectedColor(ThemeConstants.BRAND_PRIMARY)
          .onChange((value: boolean) => {
            this.includeSecrets = value
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      if (this.includeSecrets) {
        this.PasswordField(this.exportPwd, $r('app.string.backup_password'), (value: string) => {
          this.exportPwd = value
        })
        this.PasswordField(this.exportPwd2, $r('app.string.backup_password_repeat'), (value: string) => {
          this.exportPwd2 = value
        })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  ImportPasswordDialogContent() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      Text($r('app.string.backup_encrypted_hint'))
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor($r('sys.color.font_secondary'))
        .width('100%')
      TextInput({ text: this.importPwd, placeholder: $r('app.string.backup_password') })
        .type(InputType.Password)
        .defaultFocus(true)
        .width('100%')
        .onChange((value: string) => {
          this.importPwd = value
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  PasswordField(text: string, placeholder: ResourceStr, onChange: (value: string) => void) {
    TextInput({ text: text, placeholder: placeholder })
      .type(InputType.Password)
      .width('100%')
      .onChange((value: string) => {
        onChange(value)
      })
  }

}
