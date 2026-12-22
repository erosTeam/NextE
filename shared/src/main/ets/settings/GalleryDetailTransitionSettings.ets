import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { TestLayoutIsolation } from './TestLayoutIsolation'
import { StorageKeys } from '../constants/StorageKeys'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import {
  GalleryDetailTransitionMode,
  connectGalleryDetailTransitionSettings,
  GalleryDetailTransitionSettingsState,
} from '../state/GalleryDetailTransitionSettingsState'

/** Single persistence writer for GalleryDetail and Reader thumbnail transitions. */
export class GalleryDetailTransitionSettings {
  // Synced from Koma CURRENT_STATUS #359 (cover expansion is the new default). Explicit saved
  // choices still win: `restore` keeps a stored mode and never migrates it to this default.
  static readonly DEFAULT_MODE: string = GalleryDetailTransitionMode.COVER_EXPAND

  static normalize(mode: string): string {
    if (
      mode === GalleryDetailTransitionMode.SYSTEM ||
      mode === GalleryDetailTransitionMode.SEAMLESS ||
      mode === GalleryDetailTransitionMode.COVER_EXPAND
    ) {
      return mode
    }
    return GalleryDetailTransitionSettings.DEFAULT_MODE
  }

  static async restore(context: common.UIAbilityContext): Promise<void> {
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      const state: GalleryDetailTransitionSettingsState = connectGalleryDetailTransitionSettings()
      const storedMode: string = TestLayoutIsolation.getString(StorageKeys.GALLERY_DETAIL_TRANSITION_MODE) ?? store.getSync(
        StorageKeys.GALLERY_DETAIL_TRANSITION_MODE,
        '',
      ) as string
      if (storedMode.length > 0) {
        // Explicit saved mode wins over the new default.
        state.mode = GalleryDetailTransitionSettings.normalize(storedMode)
      } else if (store.hasSync(StorageKeys.GALLERY_DETAIL_TRANSITION_ENABLED)) {
        // Legacy explicit on/off: preserve the effect the user chose before the default changed.
        const legacyEnabled: boolean = store.getSync(
          StorageKeys.GALLERY_DETAIL_TRANSITION_ENABLED,
          true,
        ) as boolean
        state.mode = legacyEnabled
          ? GalleryDetailTransitionMode.SEAMLESS
          : GalleryDetailTransitionMode.SYSTEM
      } else {
        // No explicit choice: adopt the synced default (Koma #359 cover expansion).
        state.mode = GalleryDetailTransitionSettings.DEFAULT_MODE
      }
      // On migration, either custom detail mode opts into the Reader transition while system mode
      // stays off. Once persisted, the Reader preference no longer follows later detail-mode changes.
      state.readerThumbnailEnabled = TestLayoutIsolation.getBoolean(StorageKeys.READER_THUMBNAIL_TRANSITION_ENABLED) ?? store.getSync(
        StorageKeys.READER_THUMBNAIL_TRANSITION_ENABLED,
        state.mode !== GalleryDetailTransitionMode.SYSTEM,
      ) as boolean
    } catch (error) {
      DiagnosticLogger.warn('settings', 'gallery_detail_transition_restore_failed', (error as Error).message)
    }
  }

  static async setMode(context: common.UIAbilityContext, mode: string): Promise<void> {
    const normalized: string = GalleryDetailTransitionSettings.normalize(mode)
    connectGalleryDetailTransitionSettings().mode = normalized
    if (TestLayoutIsolation.isEnabled()) {
      TestLayoutIsolation.putString(StorageKeys.GALLERY_DETAIL_TRANSITION_MODE, normalized)
      return
    }
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.GALLERY_DETAIL_TRANSITION_MODE, normalized)
      store.putSync(
        StorageKeys.GALLERY_DETAIL_TRANSITION_ENABLED,
        normalized !== GalleryDetailTransitionMode.SYSTEM,
      )
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'gallery_detail_transition_save_failed', (error as Error).message)
    }
  }

  static async setReaderThumbnailEnabled(
    context: common.UIAbilityContext,
    enabled: boolean,
  ): Promise<void> {
    connectGalleryDetailTransitionSettings().readerThumbnailEnabled = enabled
    if (TestLayoutIsolation.isEnabled()) {
      TestLayoutIsolation.putBoolean(StorageKeys.READER_THUMBNAIL_TRANSITION_ENABLED, enabled)
      return
    }
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.READER_THUMBNAIL_TRANSITION_ENABLED, enabled)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'reader_thumbnail_transition_save_failed', (error as Error).message)
    }
  }
}
