import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { TestLayoutIsolation } from './TestLayoutIsolation'
import { StorageKeys } from '../constants/StorageKeys'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import {
  AnimationSpeed,
  MotionSettingsState,
  connectMotionSettings,
  normalizedAnimationSpeed,
  normalizedLayoutMotion,
} from '../state/MotionSettings'

/** Single persistence writer for the motion settings (animation speed and layout switch mode). */
export class MotionSettings {
  static readonly DEFAULT_SPEED: AnimationSpeed = AnimationSpeed.BALANCED

  /**
   * Restore saved motion preferences. Missing keys keep the defaults so existing users migrate
   * without a change in feel; invalid persisted values fall back to the default.
   */
  static async restore(context: common.UIAbilityContext): Promise<void> {
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      const state: MotionSettingsState = connectMotionSettings()
      state.speed = normalizedAnimationSpeed(
        TestLayoutIsolation.getString(StorageKeys.ANIMATION_SPEED) ??
        store.getSync(StorageKeys.ANIMATION_SPEED, MotionSettings.DEFAULT_SPEED) as string,
      )
      state.layoutMotion = normalizedLayoutMotion(
        TestLayoutIsolation.getString(StorageKeys.LAYOUT_MOTION) ??
        store.getSync(StorageKeys.LAYOUT_MOTION, 'staggered') as string,
      )
    } catch (error) {
      DiagnosticLogger.warn('settings', 'motion_restore_failed', (error as Error).message)
    }
  }

  static async setSpeed(context: common.UIAbilityContext, speed: AnimationSpeed): Promise<void> {
    connectMotionSettings().speed = speed
    if (TestLayoutIsolation.isEnabled()) {
      TestLayoutIsolation.putString(StorageKeys.ANIMATION_SPEED, speed)
      return
    }
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.ANIMATION_SPEED, speed)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'motion_speed_save_failed', (error as Error).message)
    }
  }

  static async setLayoutMotion(
    context: common.UIAbilityContext,
    mode: string,
  ): Promise<void> {
    const normalized: string = normalizedLayoutMotion(mode)
    connectMotionSettings().layoutMotion = normalizedLayoutMotion(normalized)
    if (TestLayoutIsolation.isEnabled()) {
      TestLayoutIsolation.putString(StorageKeys.LAYOUT_MOTION, normalized)
      return
    }
    try {
      const store: preferences.Preferences = await preferences.getPreferences(
        context,
        StorageKeys.STORE_SETTINGS,
      )
      store.putSync(StorageKeys.LAYOUT_MOTION, normalized)
      store.flushSync()
    } catch (error) {
      DiagnosticLogger.warn('settings', 'motion_layout_save_failed', (error as Error).message)
    }
  }
}
