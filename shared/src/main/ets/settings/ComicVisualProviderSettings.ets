import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { StorageKeys } from '../constants/StorageKeys'
import { COMIC_VISUAL_ROUTE_KOHARU } from './KoharuServerEndpoint'

export const COMIC_VISUAL_ROUTE_LOCAL: string = 'local'
export const COMIC_VISUAL_ROUTE_SELF_HOSTED: string = 'self_hosted'
export const COMIC_VISUAL_ROUTE_TORII: string = 'torii_whole_page'
export { COMIC_VISUAL_ROUTE_KOHARU }
export const TORII_FONT_NOTO: string = 'noto'
export const TORII_FONT_WILDWORDS: string = 'wildwords'
export const TORII_FONT_MA_SHAN_ZHENG: string = 'mashanzheng'
export const TORII_MODEL_CATALOG_REVIEWED_AT: string = '2026-07-22'
export const TORII_DEFAULT_MODEL_ID: string = 'gemini-3.1-flash-lite'
export const COMIC_TRANSLATION_LANGUAGE_AUTO: string = 'auto'
export const COMIC_TRANSLATION_DEFAULT_SOURCE_LANGUAGE: string = 'auto'
export const COMIC_TRANSLATION_DEFAULT_TARGET_LANGUAGE: string = 'zh-CN'
export const COMIC_TRANSLATION_SOURCE_LANGUAGES: string[] = [
  'auto', 'zh-CN', 'zh-TW', 'en', 'ja', 'ko', 'fr', 'de', 'es', 'pt', 'ru',
]
export const COMIC_TRANSLATION_TARGET_LANGUAGES: string[] = [
  'zh-CN', 'zh-TW', 'en', 'ja', 'ko', 'fr', 'de', 'es', 'pt', 'ru',
]

export class ComicTranslationLanguages {
  static isSupportedSource(language: string): boolean {
    return COMIC_TRANSLATION_SOURCE_LANGUAGES.includes(language)
  }

  static isSupportedTarget(language: string): boolean {
    return COMIC_TRANSLATION_TARGET_LANGUAGES.includes(language)
  }

  static normalizeSource(language: string): string {
    return ComicTranslationLanguages.isSupportedSource(language)
      ? language
      : COMIC_TRANSLATION_DEFAULT_SOURCE_LANGUAGE
  }

  static normalizeTarget(language: string): string {
    return ComicTranslationLanguages.isSupportedTarget(language)
      ? language
      : COMIC_TRANSLATION_DEFAULT_TARGET_LANGUAGE
  }

  static labelKey(language: string): string {
    return 'reader_translation_language_' + language.replace('-', '_')
  }
}

export class ComicTranslationLanguageSettings {
  sourceLanguage: string = COMIC_TRANSLATION_DEFAULT_SOURCE_LANGUAGE
  targetLanguage: string = COMIC_TRANSLATION_DEFAULT_TARGET_LANGUAGE
}

export class ToriiFontOption {
  fontId: string = ''
  displayName: string = ''

  static create(fontId: string, displayName: string): ToriiFontOption {
    const option: ToriiFontOption = new ToriiFontOption()
    option.fontId = fontId
    option.displayName = displayName
    return option
  }
}

/** Target-aware subset of Torii's published font catalog used by NextE. */
export class ToriiFontCatalog {
  static forTargetLanguage(targetLanguage: string): ToriiFontOption[] {
    const options: ToriiFontOption[] = [
      ToriiFontOption.create(TORII_FONT_NOTO, 'NotoSans'),
    ]
    if (ToriiFontCatalog.isEnglish(targetLanguage)) {
      options.push(ToriiFontOption.create(TORII_FONT_WILDWORDS, 'WildWords'))
      options.push(ToriiFontOption.create(
        TORII_FONT_MA_SHAN_ZHENG,
        'MaShanZheng',
      ))
    } else if (ToriiFontCatalog.isSimplifiedChinese(targetLanguage)) {
      options.push(ToriiFontOption.create(
        TORII_FONT_MA_SHAN_ZHENG,
        'MaShanZheng',
      ))
    }
    return options
  }

  static supports(fontId: string, targetLanguage: string): boolean {
    const options: ToriiFontOption[] =
      ToriiFontCatalog.forTargetLanguage(targetLanguage)
    for (let index: number = 0; index < options.length; index++) {
      if (options[index].fontId === fontId) {
        return true
      }
    }
    return false
  }

  static effectiveFontId(fontId: string, targetLanguage: string): string {
    return ToriiFontCatalog.supports(fontId, targetLanguage)
      ? fontId
      : TORII_FONT_NOTO
  }

  static displayName(fontId: string): string {
    if (fontId === TORII_FONT_WILDWORDS) {
      return 'WildWords'
    }
    if (fontId === TORII_FONT_MA_SHAN_ZHENG) {
      return 'MaShanZheng'
    }
    return 'NotoSans'
  }

  private static normalizedLanguage(targetLanguage: string): string {
    return targetLanguage.trim().toLowerCase().replace('_', '-')
  }

  private static isEnglish(targetLanguage: string): boolean {
    const normalized: string = ToriiFontCatalog.normalizedLanguage(targetLanguage)
    return normalized === 'en' || normalized.startsWith('en-')
  }

  private static isSimplifiedChinese(targetLanguage: string): boolean {
    const normalized: string = ToriiFontCatalog.normalizedLanguage(targetLanguage)
    return normalized === 'zh' || normalized === 'zh-cn' ||
      normalized === 'zh-hans' || normalized.startsWith('zh-hans-')
  }
}

export class ToriiTranslatorModel {
  modelId: string = ''
  displayName: string = ''
  baseCredits: number = 0

  copy(): ToriiTranslatorModel {
    const value: ToriiTranslatorModel = new ToriiTranslatorModel()
    value.modelId = this.modelId
    value.displayName = this.displayName
    value.baseCredits = this.baseCredits
    return value
  }
}

/** Versioned snapshot of the model IDs published by Torii's official API reference. */
export class ToriiTranslatorModelCatalog {
  static all(): ToriiTranslatorModel[] {
    return [
      ToriiTranslatorModelCatalog.model(
        'gemini-3.1-flash-lite', 'Gemini 3.1 Flash Lite', 1,
      ),
      ToriiTranslatorModelCatalog.model('deepseek', 'DeepSeek V4 Flash', 1),
      ToriiTranslatorModelCatalog.model('grok-4.20', 'Grok 4.20', 1),
      ToriiTranslatorModelCatalog.model('kimi-k2.5', 'Kimi K2.5', 2),
      ToriiTranslatorModelCatalog.model('gpt-5.4', 'GPT-5.4', 2),
      ToriiTranslatorModelCatalog.model('gemini-3-flash', 'Gemini 3 Flash', 2),
      ToriiTranslatorModelCatalog.model(
        'claude-sonnet-4.6', 'Claude Sonnet 4.6', 2,
      ),
      ToriiTranslatorModelCatalog.model(
        'gemini-3.5-flash', 'Gemini 3.5 Flash', 3,
      ),
    ]
  }

  static find(modelId: string): ToriiTranslatorModel | null {
    const models: ToriiTranslatorModel[] = ToriiTranslatorModelCatalog.all()
    for (let index: number = 0; index < models.length; index++) {
      if (models[index].modelId === modelId) {
        return models[index]
      }
    }
    return null
  }

  private static model(
    modelId: string,
    displayName: string,
    baseCredits: number,
  ): ToriiTranslatorModel {
    const model: ToriiTranslatorModel = new ToriiTranslatorModel()
    model.modelId = modelId
    model.displayName = displayName
    model.baseCredits = baseCredits
    return model
  }
}

export class ComicVisualProviderSettingsSnapshot {
  route: string = COMIC_VISUAL_ROUTE_LOCAL
  sourceLanguage: string = COMIC_TRANSLATION_DEFAULT_SOURCE_LANGUAGE
  targetLanguage: string = COMIC_TRANSLATION_DEFAULT_TARGET_LANGUAGE
  multimodalTranslationEnabled: boolean = true
  toriiModelId: string = TORII_DEFAULT_MODEL_ID
  toriiFontId: string = TORII_FONT_NOTO
  koharuUrl: string = ''

  copy(): ComicVisualProviderSettingsSnapshot {
    const value: ComicVisualProviderSettingsSnapshot =
      new ComicVisualProviderSettingsSnapshot()
    value.route = this.route
    value.sourceLanguage = this.sourceLanguage
    value.targetLanguage = this.targetLanguage
    value.multimodalTranslationEnabled = this.multimodalTranslationEnabled
    value.toriiModelId = this.toriiModelId
    value.toriiFontId = this.toriiFontId
    value.koharuUrl = this.koharuUrl
    return value
  }

  assertValid(): void {
    if ((this.route !== COMIC_VISUAL_ROUTE_LOCAL &&
      this.route !== COMIC_VISUAL_ROUTE_SELF_HOSTED &&
      this.route !== COMIC_VISUAL_ROUTE_KOHARU &&
      this.route !== COMIC_VISUAL_ROUTE_TORII) ||
      ToriiTranslatorModelCatalog.find(this.toriiModelId) === null ||
      (this.toriiFontId !== TORII_FONT_NOTO &&
        this.toriiFontId !== TORII_FONT_WILDWORDS &&
        this.toriiFontId !== TORII_FONT_MA_SHAN_ZHENG) ||
      !ComicTranslationLanguages.isSupportedSource(this.sourceLanguage) ||
      !ComicTranslationLanguages.isSupportedTarget(this.targetLanguage)) {
      throw new Error('Comic visual provider settings are invalid')
    }
  }
}

export class ComicVisualProviderSettings {
  private static runtimeRevisionValue: number = 0

  static runtimeRevision(): number {
    return ComicVisualProviderSettings.runtimeRevisionValue
  }

  static assertRuntimeRevision(expected: number): void {
    if (expected >= 0 && ComicVisualProviderSettings.runtimeRevisionValue !== expected) {
      throw new Error('Comic translation settings changed during request')
    }
  }

  static async readKoharuToken(context: common.UIAbilityContext): Promise<string> {
    const store: preferences.Preferences = await preferences.getPreferences(
      context,
      StorageKeys.STORE_SETTINGS,
    )
    return (store.getSync(StorageKeys.COMIC_TRANSLATION_KOHARU_TOKEN, '') as string).trim()
  }

  static loadLanguagesSync(
    context: common.UIAbilityContext,
  ): ComicTranslationLanguageSettings {
    const languages: ComicTranslationLanguageSettings = new ComicTranslationLanguageSettings()
    try {
      const store: preferences.Preferences = preferences.getPreferencesSync(
        context,
        { name: StorageKeys.STORE_SETTINGS },
      )
      languages.sourceLanguage = ComicTranslationLanguages.normalizeSource(
        store.getSync(
          StorageKeys.COMIC_TRANSLATION_SOURCE_LANGUAGE,
          COMIC_TRANSLATION_DEFAULT_SOURCE_LANGUAGE,
        ) as string,
      )
      languages.targetLanguage = ComicTranslationLanguages.normalizeTarget(
        store.getSync(
          StorageKeys.COMIC_TRANSLATION_TARGET_LANGUAGE,
          COMIC_TRANSLATION_DEFAULT_TARGET_LANGUAGE,
        ) as string,
      )
    } catch (_error) {
      // Fall back to the defaults when settings storage is unavailable.
    }
    return languages
  }

  static async saveKoharuToken(
    context: common.UIAbilityContext,
    token: string,
  ): Promise<void> {
    const trimmed: string = token.trim()
    const store: preferences.Preferences = await preferences.getPreferences(
      context,
      StorageKeys.STORE_SETTINGS,
    )
    if (trimmed.length === 0) {
      store.deleteSync(StorageKeys.COMIC_TRANSLATION_KOHARU_TOKEN)
    } else {
      store.putSync(StorageKeys.COMIC_TRANSLATION_KOHARU_TOKEN, trimmed)
    }
    store.flushSync()
    ComicVisualProviderSettings.runtimeRevisionValue++
  }

  static async load(
    context: common.UIAbilityContext,
  ): Promise<ComicVisualProviderSettingsSnapshot> {
    const store: preferences.Preferences = await preferences.getPreferences(
      context,
      StorageKeys.STORE_SETTINGS,
    )
    const snapshot: ComicVisualProviderSettingsSnapshot =
      new ComicVisualProviderSettingsSnapshot()
    snapshot.route = store.getSync(
      StorageKeys.COMIC_TRANSLATION_VISUAL_ROUTE,
      COMIC_VISUAL_ROUTE_LOCAL,
    ) as string
    snapshot.sourceLanguage = ComicTranslationLanguages.normalizeSource(
      store.getSync(
        StorageKeys.COMIC_TRANSLATION_SOURCE_LANGUAGE,
        COMIC_TRANSLATION_DEFAULT_SOURCE_LANGUAGE,
      ) as string,
    )
    snapshot.targetLanguage = ComicTranslationLanguages.normalizeTarget(
      store.getSync(
        StorageKeys.COMIC_TRANSLATION_TARGET_LANGUAGE,
        COMIC_TRANSLATION_DEFAULT_TARGET_LANGUAGE,
      ) as string,
    )
    snapshot.multimodalTranslationEnabled = store.getSync(
      StorageKeys.COMIC_TRANSLATION_MULTIMODAL_ASSIST,
      true,
    ) as boolean
    snapshot.toriiModelId = store.getSync(
      StorageKeys.COMIC_TRANSLATION_TORII_MODEL,
      TORII_DEFAULT_MODEL_ID,
    ) as string
    snapshot.toriiFontId = store.getSync(
      StorageKeys.COMIC_TRANSLATION_TORII_FONT,
      TORII_FONT_NOTO,
    ) as string
    snapshot.koharuUrl = (store.getSync(
      StorageKeys.COMIC_TRANSLATION_KOHARU_URL,
      '',
    ) as string).trim()
    ComicVisualProviderSettings.retireLegacyByokSettings(store)
    try {
      snapshot.assertValid()
      return snapshot
    } catch (_error) {
      return new ComicVisualProviderSettingsSnapshot()
    }
  }

  static async save(
    context: common.UIAbilityContext,
    snapshot: ComicVisualProviderSettingsSnapshot,
  ): Promise<void> {
    snapshot.assertValid()
    const store: preferences.Preferences = await preferences.getPreferences(
      context,
      StorageKeys.STORE_SETTINGS,
    )
    store.putSync(StorageKeys.COMIC_TRANSLATION_VISUAL_ROUTE, snapshot.route)
    store.putSync(
      StorageKeys.COMIC_TRANSLATION_SOURCE_LANGUAGE,
      ComicTranslationLanguages.normalizeSource(snapshot.sourceLanguage),
    )
    store.putSync(
      StorageKeys.COMIC_TRANSLATION_TARGET_LANGUAGE,
      ComicTranslationLanguages.normalizeTarget(snapshot.targetLanguage),
    )
    store.putSync(
      StorageKeys.COMIC_TRANSLATION_MULTIMODAL_ASSIST,
      snapshot.multimodalTranslationEnabled,
    )
    store.putSync(StorageKeys.COMIC_TRANSLATION_TORII_MODEL, snapshot.toriiModelId)
    store.putSync(StorageKeys.COMIC_TRANSLATION_TORII_FONT, snapshot.toriiFontId)
    const koharuUrl: string = snapshot.koharuUrl.trim()
    if (koharuUrl.length === 0) {
      store.deleteSync(StorageKeys.COMIC_TRANSLATION_KOHARU_URL)
    } else {
      store.putSync(StorageKeys.COMIC_TRANSLATION_KOHARU_URL, koharuUrl)
    }
    ComicVisualProviderSettings.deleteLegacyByokSettings(store)
    store.flushSync()
    ComicVisualProviderSettings.runtimeRevisionValue++
  }

  private static retireLegacyByokSettings(store: preferences.Preferences): void {
    const billingMode: string = store.getSync(
      StorageKeys.COMIC_TRANSLATION_TORII_LEGACY_BILLING_MODE,
      '',
    ) as string
    const provider: string = store.getSync(
      StorageKeys.COMIC_TRANSLATION_TORII_LEGACY_BYOK_PROVIDER,
      '',
    ) as string
    const sourceProfile: string = store.getSync(
      StorageKeys.COMIC_TRANSLATION_TORII_LEGACY_BYOK_SOURCE_PROFILE,
      '',
    ) as string
    const model: string = store.getSync(
      StorageKeys.COMIC_TRANSLATION_TORII_LEGACY_BYOK_MODEL,
      '',
    ) as string
    if (billingMode.length === 0 && provider.length === 0 &&
      sourceProfile.length === 0 && model.length === 0) {
      return
    }
    ComicVisualProviderSettings.deleteLegacyByokSettings(store)
    store.flushSync()
  }

  private static deleteLegacyByokSettings(store: preferences.Preferences): void {
    store.deleteSync(StorageKeys.COMIC_TRANSLATION_TORII_LEGACY_BILLING_MODE)
    store.deleteSync(StorageKeys.COMIC_TRANSLATION_TORII_LEGACY_BYOK_PROVIDER)
    store.deleteSync(StorageKeys.COMIC_TRANSLATION_TORII_LEGACY_BYOK_SOURCE_PROFILE)
    store.deleteSync(StorageKeys.COMIC_TRANSLATION_TORII_LEGACY_BYOK_MODEL)
  }
}
