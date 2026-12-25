import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { StorageKeys } from '../constants/StorageKeys'

const RENDER_SERVICE_URL_MAX_CHARS: number = 2048
const RENDER_SERVICE_URL_PATTERN: RegExp = /^https?:\/\/[^\s/@?#\\]+(?:\/[^\s?#\\]*)?$/

export class MangaRenderingServiceSettingsSnapshot {
  baseUrl: string = ''

  configured(): boolean {
    return this.baseUrl.length > 0
  }

  copy(): MangaRenderingServiceSettingsSnapshot {
    const value: MangaRenderingServiceSettingsSnapshot =
      new MangaRenderingServiceSettingsSnapshot()
    value.baseUrl = this.baseUrl
    return value
  }

  assertValid(): void {
    if (this.baseUrl.length > RENDER_SERVICE_URL_MAX_CHARS ||
      (this.baseUrl.length > 0 && !RENDER_SERVICE_URL_PATTERN.test(this.baseUrl))) {
      throw new Error('Manga Translator UI address is invalid')
    }
  }
}

/** Persists the official Manga Translator UI service address (server picks default translator/model). */
export class MangaRenderingServiceSettings {
  static async load(
    context: common.UIAbilityContext,
  ): Promise<MangaRenderingServiceSettingsSnapshot> {
    const store: preferences.Preferences = await preferences.getPreferences(
      context,
      StorageKeys.STORE_SETTINGS,
    )
    const snapshot: MangaRenderingServiceSettingsSnapshot =
      new MangaRenderingServiceSettingsSnapshot()
    snapshot.baseUrl = MangaRenderingServiceSettings.normalizeBaseUrl(
      store.getSync(StorageKeys.COMIC_TRANSLATION_RENDER_SERVICE_URL, '') as string,
    )
    return snapshot
  }

  static async save(
    context: common.UIAbilityContext,
    snapshot: MangaRenderingServiceSettingsSnapshot,
  ): Promise<void> {
    snapshot.assertValid()
    const baseUrl: string = MangaRenderingServiceSettings.normalizeBaseUrl(snapshot.baseUrl)
    const stored: MangaRenderingServiceSettingsSnapshot =
      new MangaRenderingServiceSettingsSnapshot()
    stored.baseUrl = baseUrl
    stored.assertValid()
    const store: preferences.Preferences = await preferences.getPreferences(
      context,
      StorageKeys.STORE_SETTINGS,
    )
    if (baseUrl.length === 0) {
      store.deleteSync(StorageKeys.COMIC_TRANSLATION_RENDER_SERVICE_URL)
    } else {
      store.putSync(StorageKeys.COMIC_TRANSLATION_RENDER_SERVICE_URL, baseUrl)
    }
    store.flushSync()
  }

  private static normalizeBaseUrl(value: string): string {
    let output: string = typeof value === 'string' ? value.trim() : ''
    while (output.endsWith('/')) {
      output = output.substring(0, output.length - 1)
    }
    return output
  }
}
