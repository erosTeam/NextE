import { ReaderLayoutPresets, commitReaderValues } from './ReaderLayoutPresets'
import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { StorageKeys } from '../constants/StorageKeys'
import { ReaderDisplayState } from '../state/ReaderDisplayState'
import { ReadModeState } from '../state/ReadModeState'

const FAVORITE_KEY: string = 'reader.favoriteSettings.v1'
let favoriteWrites: Promise<void> = Promise.resolve()

/** A route owns its effective settings. Only explicit edits create per-gallery keys. */
@ObservedV2
export class ReaderGallerySettings {
  readonly mode: ReadModeState = new ReadModeState()
  readonly display: ReaderDisplayState
  readonly prefix: string
  // Geometry belongs to this gallery only. Individual preference strings are bounded.
  @Trace manualCropData: string = ''

  loadManualCrop(store: preferences.Preferences): void {
    const key = this.prefix + 'manualCrop.'
    const count = store.getSync(key + 'count', 0) as number
    let data = ''
    if (Number.isSafeInteger(count) && count > 0) {
      for (let i = 0; i < count; i++) {
        const piece = store.getSync(key + i, '')
        if (typeof piece !== 'string' || !piece.length) {
          data = ''
          break
        }
        data += piece
      }
    }
    this.manualCropData = data
  }

  async saveManualCrop(context: common.UIAbilityContext, data: string): Promise<void> {
    await ReaderLayoutPresets.ordered(async (): Promise<void> => {
      const store = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
      const key = this.prefix + 'manualCrop.'
      const remove = Object.keys(store.getAllSync()).filter((name: string): boolean => name.startsWith(key))
      const values: Record<string, preferences.ValueType> = {}
      if (data.length > 0) {
        const count = Math.ceil(data.length / 2000)
        values[key + 'count'] = count
        for (let i = 0; i < count; i++) values[key + i] = data.slice(i * 2000, (i + 1) * 2000)
      }
      commitReaderValues(store, values, remove)
      this.manualCropData = data
      this.inspectOverrides(store)
    })
  }

  @Trace hasOverrides: boolean = false
  @Trace favoriteKeys: string[] = []
  private loadTask: Promise<void> | null = null

  constructor(gid: string) {
    this.prefix = 'reader.gallery.v1.' + gid + '.'
    this.display = new ReaderDisplayState(this.prefix, (): void => { this.hasOverrides = true })
  }

  prepare(load: () => Promise<void>): Promise<void> {
    if (this.loadTask === null) this.loadTask = load()
    return this.loadTask
  }

  read(store: preferences.Preferences, key: string, fallback: preferences.ValueType): preferences.ValueType {
    return store.getSync(this.prefix + key, store.getSync(key, fallback))
  }

  async write(context: common.UIAbilityContext, key: string, value: preferences.ValueType): Promise<void> {
    const store = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
    store.putSync(this.prefix + key, value)
    store.flushSync()
    this.hasOverrides = true
  }

  inspectOverrides(store: preferences.Preferences): void {
    this.hasOverrides = Object.keys(store.getAllSync()).some((key: string): boolean => key.startsWith(this.prefix))
  }

  async reset(context: common.UIAbilityContext): Promise<void> {
    await ReaderLayoutPresets.ordered(async (): Promise<void> => {
      await this.display.finishWrites()
      const store = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
      const keys = Object.keys(store.getAllSync()).filter((key: string): boolean => key.startsWith(this.prefix))
      commitReaderValues(store, {}, keys)
      this.manualCropData = ''
      this.hasOverrides = false
    })
  }

  async loadFavorites(context: common.UIAbilityContext): Promise<void> {
    await favoriteWrites
    const store = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
    this.favoriteKeys = ReaderGallerySettings.readFavoriteKeys(store)
  }

  toggleFavorite(context: common.UIAbilityContext, key: string): Promise<void> {
    const operation = favoriteWrites.then(async (): Promise<void> => {
      const store = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
      const keys = ReaderGallerySettings.readFavoriteKeys(store)
      const next = keys.includes(key) ? keys.filter((value: string): boolean => value !== key) : keys.concat([key])
      store.putSync(FAVORITE_KEY, JSON.stringify(next))
      store.flushSync()
      this.favoriteKeys = next
    })
    favoriteWrites = operation.catch((): void => {})
    return operation
  }

  private static readFavoriteKeys(store: preferences.Preferences): string[] {
    try {
      const value = JSON.parse(store.getSync(FAVORITE_KEY, '[]') as string) as string[]
      return Array.isArray(value) ? value.filter((key: string): boolean => typeof key === 'string') : []
    } catch (_) {
      return []
    }
  }
}
