import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { AppStorageV2 } from '@kit.ArkUI'
import { StorageKeys } from '../constants/StorageKeys'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'

@ObservedV2
export class ReaderContinuationSettingsState {
  @Trace enabled: boolean = true
}

export function connectReaderContinuationSettings(): ReaderContinuationSettingsState {
  return AppStorageV2.connect(ReaderContinuationSettingsState, 'v2_readerContinuationSettings',
    () => new ReaderContinuationSettingsState())!
}

export class ReaderContinuationSettings {
  static async restore(context: common.UIAbilityContext): Promise<void> {
    try {
      const store = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
      connectReaderContinuationSettings().enabled = store.getSync(StorageKeys.READER_CONTINUATION_ENABLED, true) === true
    } catch (error) {
      DiagnosticLogger.warn('continuation', 'restore_failed', (error as Error).message)
    }
  }

  static async setEnabled(context: common.UIAbilityContext, enabled: boolean): Promise<void> {
    const store = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
    store.putSync(StorageKeys.READER_CONTINUATION_ENABLED, enabled)
    store.flushSync()
    connectReaderContinuationSettings().enabled = enabled
  }
}
