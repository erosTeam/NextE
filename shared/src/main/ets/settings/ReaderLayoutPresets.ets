import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { util } from '@kit.ArkTS'
import { StorageKeys } from '../constants/StorageKeys'
import { ReadModeState, ReaderPageGap } from '../state/ReadModeState'

export const PRESET_NAME_LIMIT: number = 32
// A count distinguishes an explicitly empty list from backups predating presets.
// One bounded value per template avoids a single growing Preferences string.
export const READER_PRESETS_KEY: string = 'reader.layoutPresets.v1'
const PREFIX: string = READER_PRESETS_KEY + '.'

export class ReaderLayout {
  mode: string
  doublePageEnabled: boolean
  spreadLayoutMode: string
  imageScaleType?: number
  zoomStart?: number
  pageGapPaged: ReaderPageGap
  pageGapContinuous: ReaderPageGap
  webtoonWidth: number
  cropBordersPaged: boolean
  cropBordersContinuous: boolean
  cropStrengthPaged: string
  cropStrengthContinuous: string

  constructor(state: ReadModeState) {
    this.mode = state.mode
    this.doublePageEnabled = state.doublePageEnabled
    this.spreadLayoutMode = state.spreadLayoutMode
    this.imageScaleType = state.imageScaleType
    this.zoomStart = state.zoomStart
    this.pageGapPaged = state.pageGapPaged
    this.pageGapContinuous = state.pageGapContinuous
    this.webtoonWidth = state.webtoonWidth
    this.cropBordersPaged = state.cropBordersPaged
    this.cropBordersContinuous = state.cropBordersContinuous
    this.cropStrengthPaged = state.cropStrengthPaged
    this.cropStrengthContinuous = state.cropStrengthContinuous
  }
}

export interface ReaderLayoutPreset {
  id: string
  name: string
  sortOrder: number
  createdAt: number
  updatedAt: number
  layout: ReaderLayout
}

type Values = Record<string, preferences.ValueType>
let operations: Promise<void> = Promise.resolve()
let restoring: boolean = false

function validLayout(value: ReaderLayout): boolean {
  const modes = ['ltr', 'rtl', 'vertical', 'topToBottom', 'horizontalContinuousLtr', 'horizontalContinuousRtl']
  const gaps = ['none', 'compact', 'normal', 'wide']
  const strengths = ['conservative', 'standard', 'strong']
  return !!value && modes.includes(value.mode) && ['joined', 'split'].includes(value.spreadLayoutMode) &&
    typeof value.doublePageEnabled === 'boolean' && typeof value.cropBordersPaged === 'boolean' &&
    typeof value.cropBordersContinuous === 'boolean' && gaps.includes(value.pageGapPaged) &&
    (value.imageScaleType === undefined || [1, 2, 3, 4, 5, 6].includes(value.imageScaleType)) &&
    (value.zoomStart === undefined || [1, 2, 3, 4].includes(value.zoomStart)) &&
    gaps.includes(value.pageGapContinuous) && strengths.includes(value.cropStrengthPaged) &&
    strengths.includes(value.cropStrengthContinuous) && Number.isInteger(value.webtoonWidth) &&
    value.webtoonWidth >= 20 && value.webtoonWidth <= 100 && value.webtoonWidth % 10 === 0
}

function presetName(input: string): string {
  const name = input.trim()
  if (!name || name.length > PRESET_NAME_LIMIT || /[\r\n\0]/.test(name)) throw new Error('Invalid preset name')
  return name
}

// Preferences updates its memory cache before flush. Restore absent keys as absent on failure.
export function commitReaderValues(store: preferences.Preferences, values: Values, remove: string[] = []): void {
  const before = store.getAllSync() as Values
  const keys = Object.keys(values)
  try {
    for (const key of remove) store.deleteSync(key)
    for (const key of keys) store.putSync(key, values[key])
    store.flushSync()
  } catch (error) {
    for (const key of remove.concat(keys)) {
      if (before[key] === undefined) store.deleteSync(key)
      else store.putSync(key, before[key])
    }
    store.flushSync()
    throw error as Error
  }
}

export class ReaderLayoutPresets {
  static async beginRestore(): Promise<void> {
    restoring = true
    await operations
  }

  static endRestore(): void {
    restoring = false
  }

  static isPresetKey(key: string): boolean {
    return key === READER_PRESETS_KEY || key.startsWith(PREFIX)
  }

  static decode(values: Values): ReaderLayoutPreset[] {
    const items: ReaderLayoutPreset[] = []
    for (const key of Object.keys(values)) {
      if (!key.startsWith(PREFIX)) continue
      const data = values[key]
      if (typeof data !== 'string') throw new Error('Invalid preset data')
      const item = JSON.parse(data) as ReaderLayoutPreset
      if (!item || typeof item.id !== 'string' || !/^[a-zA-Z0-9-]{1,64}$/.test(item.id) ||
        PREFIX + item.id !== key || presetName(item.name) !== item.name || !validLayout(item.layout) ||
        !Number.isSafeInteger(item.createdAt) || !Number.isSafeInteger(item.updatedAt)) throw new Error('Invalid preset')
      items.push(item)
    }
    const count = values[READER_PRESETS_KEY]
    items.sort((a: ReaderLayoutPreset, b: ReaderLayoutPreset): number => a.sortOrder - b.sortOrder)
    if ((count !== undefined || items.length > 0) && (count !== items.length ||
      items.some((item: ReaderLayoutPreset, i: number): boolean => item.sortOrder !== i))) {
      throw new Error('Incomplete preset list')
    }
    return items
  }

  static ordered<T>(work: () => Promise<T>): Promise<T> {
    if (restoring) return Promise.reject(new Error('Restore in progress'))
    const next = operations.then(work)
    operations = next.then((): void => {}, (): void => {})
    return next
  }

  static list(context: common.UIAbilityContext): Promise<ReaderLayoutPreset[]> {
    return ReaderLayoutPresets.ordered(async (): Promise<ReaderLayoutPreset[]> => {
      const store = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
      return ReaderLayoutPresets.decode(store.getAllSync() as Values)
    })
  }

  private static edit(context: common.UIAbilityContext, change: (items: ReaderLayoutPreset[]) => void):
    Promise<ReaderLayoutPreset[]> {
    return ReaderLayoutPresets.ordered(async (): Promise<ReaderLayoutPreset[]> => {
      const store = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
      const before = store.getAllSync() as Values
      const items = ReaderLayoutPresets.decode(before)
      change(items)
      const changes: Values = {}
      changes[READER_PRESETS_KEY] = items.length
      items.forEach((item: ReaderLayoutPreset, index: number): void => {
        if (item.sortOrder !== index) {
          item.sortOrder = index
          item.updatedAt = Date.now()
        }
        changes[PREFIX + item.id] = JSON.stringify(item)
      })
      const removed = Object.keys(before).filter((key: string): boolean => key.startsWith(PREFIX) &&
        changes[key] === undefined)
      commitReaderValues(store, changes, removed)
      return items
    })
  }

  static create(context: common.UIAbilityContext, name: string, layout: ReaderLayout): Promise<ReaderLayoutPreset[]> {
    const snapshot = JSON.stringify(layout)
    return ReaderLayoutPresets.edit(context, (items: ReaderLayoutPreset[]): void => {
      const value = JSON.parse(snapshot) as ReaderLayout
      if (!validLayout(value)) throw new Error('Invalid layout')
      const now = Date.now()
      items.push({ id: util.generateRandomUUID(true), name: presetName(name), sortOrder: items.length,
        createdAt: now, updatedAt: now, layout: value })
    })
  }

  static rename(context: common.UIAbilityContext, id: string, name: string): Promise<ReaderLayoutPreset[]> {
    return ReaderLayoutPresets.edit(context, (items: ReaderLayoutPreset[]): void => {
      const item = items.find((row: ReaderLayoutPreset): boolean => row.id === id)
      if (!item) throw new Error('Missing preset')
      item.name = presetName(name)
      item.updatedAt = Date.now()
    })
  }

  static move(context: common.UIAbilityContext, id: string, to: number): Promise<ReaderLayoutPreset[]> {
    return ReaderLayoutPresets.edit(context, (items: ReaderLayoutPreset[]): void => {
      const from = items.findIndex((row: ReaderLayoutPreset): boolean => row.id === id)
      if (from < 0 || !Number.isInteger(to) || to < 0 || to >= items.length) throw new Error('Invalid preset move')
      items.splice(to, 0, items.splice(from, 1)[0])
    })
  }

  static remove(context: common.UIAbilityContext, id: string): Promise<ReaderLayoutPreset[]> {
    return ReaderLayoutPresets.edit(context, (items: ReaderLayoutPreset[]): void => {
      const index = items.findIndex((row: ReaderLayoutPreset): boolean => row.id === id)
      if (index >= 0) items.splice(index, 1)
    })
  }
}
