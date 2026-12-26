import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { connectListMode, ListMode, ListModeState } from '../state/ListModeState'
import { runGalleryLayoutChange } from '../state/GalleryLayoutMotion'
import { StorageKeys } from '../constants/StorageKeys'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { TestLayoutIsolation } from './TestLayoutIsolation'

/** Persists the gallery list/grid view mode + is the single writer of ListModeState. */
export class ListModeSettings {
  static async restore(context: common.UIAbilityContext): Promise<void> {
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      // The real preferences file is always the base read (the product EntryAbility restores the
      // user's persisted values). During an ohosTest trial with TestLayoutIsolation enabled, keys
      // written earlier in this process come from the process-local overlay instead.
      const mode: string = ListModeSettings.readString(store, StorageKeys.LIST_MODE, ListMode.LIST)
      const gridColW: number = ListModeSettings.readNumber(store, StorageKeys.GRID_COLUMN_WIDTH, 0)
      const waterfallColW: number =
        ListModeSettings.readNumber(store, StorageKeys.WATERFALL_COLUMN_WIDTH, 0)
      const waterfallCompactColW: number =
        ListModeSettings.readNumber(store, StorageKeys.WATERFALL_COMPACT_COLUMN_WIDTH, 0)
      const coverWallColW: number =
        ListModeSettings.readNumber(store, StorageKeys.COVER_WALL_COLUMN_WIDTH, 0)
      const thumbnailColW: number =
        ListModeSettings.readNumber(store, StorageKeys.THUMBNAIL_COLUMN_WIDTH, 0)
      const state: ListModeState = connectListMode()
      state.mode = mode
      state.gridColW = gridColW
      state.waterfallColW = waterfallColW
      state.waterfallCompactColW = waterfallCompactColW
      state.coverWallColW = coverWallColW
      state.thumbnailColW = thumbnailColW
    } catch (error) {
      DiagnosticLogger.warn('settings', 'listmode_restore_failed', (error as Error).message)
    }
  }

  static async setMode(context: common.UIAbilityContext, mode: string): Promise<void> {
    runGalleryLayoutChange((): void => {
      connectListMode().mode = mode
      connectListMode().commitLayoutRevision()
    })
    if (TestLayoutIsolation.isEnabled()) {
      TestLayoutIsolation.putString(StorageKeys.LIST_MODE, mode)
      return
    }
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.LIST_MODE, mode)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'listmode_save_failed', (error as Error).message)
    }
  }

  // Single writer of the per-mode column min-width override (pinch-zoom / settings slider). The live
  // in-memory updates during a pinch/drag are written directly to ListModeState; this persists the
  // final value on release. `mode` is one of the grid-like ListMode values.
  static async setColumnWidth(
    context: common.UIAbilityContext,
    mode: string,
    width: number,
  ): Promise<void> {
    connectListMode().setWidthFor(mode, width)
    const key: string = ListModeSettings.columnWidthKey(mode)
    if (key.length === 0) {
      return
    }
    if (TestLayoutIsolation.isEnabled()) {
      TestLayoutIsolation.putNumber(key, width)
      return
    }
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(key, width)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn(
        'settings',
        'listmode_column_width_save_failed',
        (error as Error).message,
      )
    }
  }

  private static readNumber(store: preferences.Preferences, key: string, fallback: number): number {
    const overlay: number | undefined = TestLayoutIsolation.getNumber(key)
    if (overlay !== undefined) {
      return overlay
    }
    return store.getSync(key, fallback) as number
  }

  private static readString(store: preferences.Preferences, key: string, fallback: string): string {
    const overlay: string | undefined = TestLayoutIsolation.getString(key)
    if (overlay !== undefined) {
      return overlay
    }
    return store.getSync(key, fallback) as string
  }

  private static columnWidthKey(mode: string): string {
    if (mode === ListMode.GRID) {
      return StorageKeys.GRID_COLUMN_WIDTH
    }
    if (mode === ListMode.WATERFALL) {
      return StorageKeys.WATERFALL_COLUMN_WIDTH
    }
    if (mode === ListMode.WATERFALL_COMPACT) {
      return StorageKeys.WATERFALL_COMPACT_COLUMN_WIDTH
    }
    if (mode === ListMode.COVER_WALL) {
      return StorageKeys.COVER_WALL_COLUMN_WIDTH
    }
    if (mode === ListMode.THUMBNAIL_GRID) {
      return StorageKeys.THUMBNAIL_COLUMN_WIDTH
    }
    return ''
  }
}
