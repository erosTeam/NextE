import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { StorageKeys } from '../constants/StorageKeys'

const MTU_ACCOUNT_VERSION: number = 1
const MAX_MTU_ACCOUNT_SECRET_CHARS: number = 8192
const MIN_MTU_USERNAME_CHARS: number = 2
const MAX_MTU_USERNAME_CHARS: number = 50
const MIN_MTU_PASSWORD_CHARS: number = 6
const MAX_MTU_PASSWORD_CHARS: number = 2048

class StoredMangaTranslatorUiAccount {
  version: number = MTU_ACCOUNT_VERSION
  username: string = ''
  password: string = ''
}

/** Manga Translator UI web account used for the official /auth/login session. */
export class MangaTranslatorUiAccount {
  username: string = ''
  password: string = ''

  hasAccount(): boolean {
    return this.username.length > 0 && this.password.length > 0
  }

  copy(): MangaTranslatorUiAccount {
    const output: MangaTranslatorUiAccount = new MangaTranslatorUiAccount()
    output.username = this.username
    output.password = this.password
    return output
  }

  static account(username: string, password: string): MangaTranslatorUiAccount {
    const output: MangaTranslatorUiAccount = new MangaTranslatorUiAccount()
    output.username = username.trim()
    output.password = password
    MangaTranslatorUiAccount.validate(output)
    return output
  }

  static parseStored(rawValue: string): MangaTranslatorUiAccount {
    const raw: string = MangaTranslatorUiAccount.validateStoredString(rawValue)
    const output: MangaTranslatorUiAccount = new MangaTranslatorUiAccount()
    if (raw.length === 0) {
      return output
    }
    if (!raw.startsWith('{')) {
      // Earlier builds could store a manual session token; the official login flow needs an account.
      return output
    }
    let stored: StoredMangaTranslatorUiAccount
    try {
      stored = JSON.parse(raw) as StoredMangaTranslatorUiAccount
    } catch (_error) {
      throw new Error('Manga Translator UI account is invalid')
    }
    if (stored === null || typeof stored !== 'object' ||
      stored.version !== MTU_ACCOUNT_VERSION ||
      typeof stored.username !== 'string' || typeof stored.password !== 'string') {
      throw new Error('Manga Translator UI account is invalid')
    }
    output.username = stored.username
    output.password = stored.password
    MangaTranslatorUiAccount.validate(output)
    return output
  }

  static serialize(value: MangaTranslatorUiAccount): string {
    MangaTranslatorUiAccount.validate(value)
    if (!value.hasAccount()) {
      return ''
    }
    const stored: StoredMangaTranslatorUiAccount = new StoredMangaTranslatorUiAccount()
    stored.username = value.username
    stored.password = value.password
    const output: string = JSON.stringify(stored)
    MangaTranslatorUiAccount.validateStoredString(output)
    return output
  }

  private static validate(value: MangaTranslatorUiAccount): void {
    const hasUsername: boolean = value.username.length > 0
    const hasPassword: boolean = value.password.length > 0
    if (hasUsername !== hasPassword) {
      throw new Error('Manga Translator UI account is incomplete')
    }
    if (hasUsername && (value.username !== value.username.trim() ||
      value.username.length < MIN_MTU_USERNAME_CHARS ||
      value.username.length > MAX_MTU_USERNAME_CHARS ||
      /[\r\n\t]/.test(value.username) || value.username.includes('\u0000') ||
      value.password.length < MIN_MTU_PASSWORD_CHARS ||
      value.password.length > MAX_MTU_PASSWORD_CHARS ||
      value.password.includes('\u0000'))) {
      throw new Error('Manga Translator UI account is invalid')
    }
  }

  private static validateStoredString(value: string): string {
    if (typeof value !== 'string' || value.length > MAX_MTU_ACCOUNT_SECRET_CHARS ||
      /[\r\n]/.test(value) || value.includes('\u0000')) {
      throw new Error('Manga Translator UI account is invalid')
    }
    return value
  }
}

/** Stores Manga Translator UI account credentials separately from ordinary settings. */
export class MangaTranslatorUiAccountStore {
  static async read(
    context: common.UIAbilityContext,
  ): Promise<MangaTranslatorUiAccount> {
    const store: preferences.Preferences = await preferences.getPreferences(
      context,
      StorageKeys.STORE_SETTINGS,
    )
    return MangaTranslatorUiAccount.parseStored(
      store.getSync(StorageKeys.COMIC_TRANSLATION_RENDER_SERVICE_CREDENTIAL, '') as string,
    )
  }

  static async save(
    context: common.UIAbilityContext,
    value: MangaTranslatorUiAccount,
  ): Promise<void> {
    const credential: string = MangaTranslatorUiAccount.serialize(value)
    const store: preferences.Preferences = await preferences.getPreferences(
      context,
      StorageKeys.STORE_SETTINGS,
    )
    if (credential.length === 0) {
      store.deleteSync(StorageKeys.COMIC_TRANSLATION_RENDER_SERVICE_CREDENTIAL)
    } else {
      store.putSync(StorageKeys.COMIC_TRANSLATION_RENDER_SERVICE_CREDENTIAL, credential)
    }
    store.flushSync()
  }
}
