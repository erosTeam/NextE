import { common } from '@kit.AbilityKit'
import {
  ReaderAsset, ReaderAssetKind, ReaderAssetProvider, ReaderCancellation, ReaderProcessingCancellation, ReaderImageInformation,
  ReaderOriginalAssetPlan, ReaderPage,
  ReaderProcessedAssetVariant, ReaderVariantAssetPlan,
} from '@reader-kit/core'
import { ReaderFileInformation } from '@reader-kit/ui'
import { ReaderSuperResolutionResult, ReaderSuperResolutionTaskPriority,
  readerSuperResolutionProcess, readerSuperResolutionReleaseOwner, readerSuperResolutionPromoteOwner } from 'shared'
import { NextEReaderCropPolicy, NextEReaderCropSource } from './NextEReaderCropSource'

export class NextEReaderSuperResolutionInformation {
  identity: string
  model: string
  applied: boolean
  reason: string

  constructor(identity: string, model: string, applied: boolean, reason: string) {
    this.identity = identity
    this.model = model
    this.applied = applied
    this.reason = reason
  }

  copy(): NextEReaderSuperResolutionInformation {
    return new NextEReaderSuperResolutionInformation(this.identity, this.model, this.applied, this.reason)
  }
}

export class NextEReaderSuperResolutionConfiguration {
  enabled: boolean
  model: string
  backend: string
  maxSourceHeight: number
  inputPercent: number
  viewportKey: string

  constructor(enabled: boolean, model: string, backend: string, maxSourceHeight: number,
    inputPercent: number = 100, viewportKey: string = '') {
    this.enabled = enabled
    this.model = model
    this.backend = backend
    this.maxSourceHeight = maxSourceHeight
    this.inputPercent = inputPercent
    this.viewportKey = viewportKey
  }

  identity(): string {
    return `nexte-super-resolution:${this.model}:${this.backend}:${this.maxSourceHeight}:${this.inputPercent}:${this.viewportKey}`
  }
}

class NextEReaderSuperResolutionPlan implements ReaderVariantAssetPlan {
  page: ReaderPage
  variant: ReaderProcessedAssetVariant = 'enhanced'
  identity: string
  private path: string
  private ownerKey: string
  private originalAvailable: boolean
  private cropConfig: NextEReaderCropPolicy
  private saveUri: string

  constructor(page: ReaderPage, identity: string, path: string, ownerKey: string, originalAvailable: boolean,
    cropConfig: NextEReaderCropPolicy = new NextEReaderCropPolicy(), saveUri: string = '') {
    this.page = page.copy()
    this.identity = identity
    this.path = path
    this.ownerKey = ownerKey
    this.originalAvailable = originalAvailable
    this.cropConfig = cropConfig
    this.saveUri = saveUri
  }

  release(): void { readerSuperResolutionReleaseOwner(this.ownerKey) }

  async load(cancellation: ReaderCancellation, _forceReload: boolean): Promise<ReaderAsset> {
    cancellation.check()
    const facts = new ReaderImageInformation()
    facts.variant = 'enhanced'
    facts.originalAvailable = this.originalAvailable
    const asset = new ReaderAsset(`file://${this.path}`,
      (): void => { readerSuperResolutionReleaseOwner(this.ownerKey) },
      new ReaderFileInformation(this.path, facts))
    asset.saveUri = this.saveUri
    asset.crop = new NextEReaderCropSource(this.path, 'reader-shared-variant', this.cropConfig, this.page)
    asset.originalAvailable = this.originalAvailable
    return asset
  }
}

/**
 * NextE owns enhancement configuration, source-file discovery and service lifetime.
 * reader-kit owns demand and receives an exact resolved recipe independent of native presentation.
 */
export class NextEReaderSuperResolutionProvider implements ReaderAssetProvider {
  private static sequence: number = 0
  cancellationMode: 'consumer-only' | 'transport'
  informationSupported: boolean
  prepareOriginal?: (page: ReaderPage, cancellation: ReaderCancellation) => Promise<ReaderOriginalAssetPlan>
  private provider: ReaderAssetProvider
  private context: common.UIAbilityContext
  private targetWidth: (page: ReaderPage) => number
  private configuration: () => NextEReaderSuperResolutionConfiguration
  private sourcePaths: Map<string, string> = new Map<string, string>()
  private informationByPage: Map<string, NextEReaderSuperResolutionInformation> =
    new Map<string, NextEReaderSuperResolutionInformation>()
  private ownerPrefix: string
  private preparationSequence: number = 0
  private cropConfig: NextEReaderCropPolicy
  private saveUriForPage: (page: ReaderPage) => string
  private preloadSource: ((page: ReaderPage, cancellation: ReaderCancellation) => Promise<ReaderAsset>) | null

  constructor(context: common.UIAbilityContext, provider: ReaderAssetProvider,
    configuration: () => NextEReaderSuperResolutionConfiguration,
    cropConfig: NextEReaderCropPolicy = new NextEReaderCropPolicy(),
    saveUriForPage: (page: ReaderPage) => string = (_page: ReaderPage): string => '',
    preloadSource: ((page: ReaderPage, cancellation: ReaderCancellation) => Promise<ReaderAsset>) | null = null,
    targetWidth: (page: ReaderPage) => number = (_page: ReaderPage): number => 0) {
    this.context = context
    this.provider = provider
    this.targetWidth = targetWidth
    this.configuration = configuration
    this.cropConfig = cropConfig
    this.saveUriForPage = saveUriForPage
    this.preloadSource = preloadSource
    this.cancellationMode = provider.cancellationMode
    this.informationSupported = provider.informationSupported === true
    this.ownerPrefix = `reader-shared:${++NextEReaderSuperResolutionProvider.sequence}`
    if (provider.prepareOriginal !== undefined) {
      this.prepareOriginal = (page: ReaderPage, cancellation: ReaderCancellation): Promise<ReaderOriginalAssetPlan> => {
        cancellation.check()
        if (this.provider.prepareOriginal === undefined) throw new Error('reader_original_unavailable')
        return this.provider.prepareOriginal(page, cancellation)
      }
    }
  }

  async load(page: ReaderPage, kind: ReaderAssetKind, cancellation: ReaderCancellation,
    forceReload: boolean, onProgress?: (loaded: number, total: number) => void): Promise<ReaderAsset> {
    const asset = await this.provider.load(page, kind, cancellation, forceReload, onProgress)
    if (kind === 'original') {
      const path = NextEReaderSuperResolutionProvider.localPath(asset.uri)
      if (path.length > 0 && asset.notice === null) this.sourcePaths.set(this.pageIdentity(page), path)
      else this.sourcePaths.delete(this.pageIdentity(page))
    }
    return asset
  }

  async prepareVariant(page: ReaderPage, variant: ReaderProcessedAssetVariant, identity: string,
    cancellation: ReaderCancellation): Promise<ReaderVariantAssetPlan> {
    cancellation.check()
    const configuration = this.configuration()
    if (variant !== 'enhanced' || !configuration.enabled || configuration.identity() !== identity) {
      throw new Error('reader_variant_unavailable')
    }
    const sourceKey = `${page.unit.scope}:${page.unit.work}:${page.unit.unit}:${page.key}:${page.sourceIndex}`
    const ownerKey = `${this.ownerPrefix}:task:${++this.preparationSequence}:${page.unit.scope}:${page.unit.work}:${page.unit.unit}:${page.key}:${identity}`
    const detach = cancellation.onCancel((): void => {
      readerSuperResolutionReleaseOwner(ownerKey)
    })
    const promotion = cancellation instanceof ReaderProcessingCancellation
      ? cancellation.onPromotion((): void => readerSuperResolutionPromoteOwner(ownerKey)) : (): void => {}
    let sourceAsset: ReaderAsset | null = null
    let retained: boolean = false
    try {
      if (this.preloadSource !== null) {
        sourceAsset = await this.preloadSource(page, cancellation)
        cancellation.check()
        const path = NextEReaderSuperResolutionProvider.localPath(sourceAsset.uri)
        if (sourceAsset.notice !== null || path.length === 0) throw new Error('reader_variant_source_unavailable')
        this.sourcePaths.set(this.pageIdentity(page), path)
      }
      const sourcePath = this.sourcePaths.get(this.pageIdentity(page)) ?? ''
      if (sourcePath.length === 0) throw new Error('reader_variant_source_unavailable')
      const result: ReaderSuperResolutionResult = await readerSuperResolutionProcess(
        this.context, sourcePath, sourceKey, (state: string): void => {
          this.rememberInformation(page, identity, configuration.model, false, state)
        }, ownerKey,
        cancellation instanceof ReaderProcessingCancellation && cancellation.priority === 'prefetch'
          ? ReaderSuperResolutionTaskPriority.PREFETCH : ReaderSuperResolutionTaskPriority.CURRENT,
        { enabled: configuration.enabled, model: configuration.model, backend: configuration.backend,
          maxHeight: configuration.maxSourceHeight, inputPercent: configuration.inputPercent,
          targetWidth: this.targetWidth(page), isCurrent: (): boolean => {
            try {
              cancellation.check()
              return this.configuration().identity() === identity
            } catch (_) {
              return false
            }
          } })
      cancellation.check()
      this.rememberInformation(page, identity, configuration.model, result.applied, result.reason)
      const current = this.configuration()
      if (!current.enabled || current.identity() !== identity || !result.applied) {
        throw new Error(`reader_variant_not_applied:${result.reason}`)
      }
      const path = result.filePath.length > 0
        ? result.filePath
        : NextEReaderSuperResolutionProvider.localPath(result.displayUri)
      if (path.length === 0) throw new Error('reader_variant_output_unavailable')
      const saveUri = this.saveUriForPage(page)
      if (saveUri.length === 0) throw new Error('reader_variant_save_source_unavailable')
      retained = true
      return new NextEReaderSuperResolutionPlan(page, identity, path, ownerKey,
        this.provider.prepareOriginal !== undefined, this.cropConfig, saveUri)
    } catch (error) {
      const current = this.informationByPage.get(this.pageIdentity(page))
      if (current !== undefined && current.identity === identity && !current.applied &&
        (current.reason === 'queued' || current.reason === 'processing')) {
        this.rememberInformation(page, identity, configuration.model, false, (error as Error).message)
      }
      throw error as Error
    } finally {
      detach(); promotion(); sourceAsset?.release()
      if (!retained) readerSuperResolutionReleaseOwner(ownerKey)
    }
  }

  information(page: ReaderPage, identity: string): NextEReaderSuperResolutionInformation | null {
    const value = this.informationByPage.get(this.pageIdentity(page))
    return value !== undefined && value.identity === identity ? value.copy() : null
  }

  private rememberInformation(page: ReaderPage, identity: string, model: string,
    applied: boolean, reason: string): void {
    this.informationByPage.set(this.pageIdentity(page),
      new NextEReaderSuperResolutionInformation(identity, model, applied, reason))
  }

  private pageIdentity(page: ReaderPage): string {
    return JSON.stringify([page.unit.scope, page.unit.work, page.unit.unit, page.key, page.sourceIndex])
  }

  private static localPath(uri: string): string {
    return uri.startsWith('file://') ? uri.substring('file://'.length) : ''
  }
}
