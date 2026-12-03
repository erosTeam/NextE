import { common } from '@kit.AbilityKit'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { fileIo } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import {
  connectReadMode,
  READER_SUPER_RESOLUTION_MAX_SOURCE_HEIGHT,
  ReaderSuperResolutionBackend,
  ReaderSuperResolutionModel,
} from '../state/ReadModeState'
import { CacheStat } from './CacheStat'
import {
  ReaderMindSporeSuperResolution,
  ReaderMindSporeSuperResolutionPrepareResult,
  ReaderMindSporeSuperResolutionResult,
} from './ReaderMindSporeSuperResolution'
import {
  ReaderNativeBackendPreference,
  ReaderNativeSuperResolution,
  ReaderNativeSuperResolutionCapabilities,
  ReaderNativeSuperResolutionConfig,
  ReaderNativeSuperResolutionPrepareResult,
  ReaderNativeSuperResolutionResult,
} from './ReaderNativeSuperResolution'
import {
  ReaderSuperResolutionModelPaths,
  ReaderSuperResolutionModelService,
} from './ReaderSuperResolutionModelService'
import {
  ReaderSuperResolutionModelDefinition,
  ReaderSuperResolutionModelRegistry,
} from './ReaderSuperResolutionModelRegistry'
import { ReaderSystemSuperResolutionService } from './ReaderSystemSuperResolutionService'

const CACHE_DIR_NAME: string = 'reader-super-resolution-cache'
const OUTPUT_SCALE: number = 2
// Keep the execution budget aligned with the largest height exposed by settings. For ordinary
// portrait reader images, every source at or below that height must be eligible for 2x processing.
const MAX_OUTPUT_EDGE: number = READER_SUPER_RESOLUTION_MAX_SOURCE_HEIGHT * OUTPUT_SCALE
const MAX_OUTPUT_PIXELS: number = MAX_OUTPUT_EDGE * MAX_OUTPUT_EDGE
const MAX_OUTPUT_PIXEL_BYTES: number = MAX_OUTPUT_PIXELS * 4
const SYSTEM_MAX_OUTPUT_EDGE: number = READER_SUPER_RESOLUTION_MAX_SOURCE_HEIGHT * 4
const SYSTEM_MAX_OUTPUT_PIXELS: number = SYSTEM_MAX_OUTPUT_EDGE * SYSTEM_MAX_OUTPUT_EDGE
const SYSTEM_MAX_OUTPUT_PIXEL_BYTES: number = SYSTEM_MAX_OUTPUT_PIXELS * 4
const MAX_CACHE_FILE_COUNT: number = 64
const MAX_CACHE_BYTES: number = 256 * 1024 * 1024
const HASH_CHUNK_BYTES: number = 256 * 1024
const SUPER_RESOLUTION_SUPERSEDED_ERROR: string = 'super-resolution request superseded'
const NNRT_VALIDATION_BACKEND: string = 'nnrt'
// VkVersion encoding for Vulkan 1.3. This is a conservative proxy from the tested devices, not a
// Vulkan guarantee about foreground scheduling behavior.
const INTERACTION_SAFE_VULKAN_API_VERSION: number = 0x00403000
const NATIVE_PIPELINE_VERSION: string =
  'nnrt-model-contracts-v4|vulkan-gpu-prepost-tile128-fp16a-yield1-v7'

let readerSuperResolutionInteractionPauseRequested: boolean = false
let readerSuperResolutionInteractionPaused: boolean = false
let readerSuperResolutionInteractionProtectionRequired: boolean = true

function applyReaderSuperResolutionInteractionPause(): void {
  const effectivePaused: boolean = readerSuperResolutionInteractionPauseRequested &&
    readerSuperResolutionInteractionProtectionRequired
  if (readerSuperResolutionInteractionPaused === effectivePaused) return
  readerSuperResolutionInteractionPaused = effectivePaused
  ReaderNativeSuperResolution.setInteractionPaused(effectivePaused)
}

function setReaderSuperResolutionInteractionProtectionRequired(required: boolean): void {
  readerSuperResolutionInteractionProtectionRequired = required
  applyReaderSuperResolutionInteractionPause()
}

class ReaderSuperResolutionCacheEntry {
  path: string = ''
  bytes: number = 0
  mtime: number = 0

  constructor(path: string, bytes: number, mtime: number) {
    this.path = path
    this.bytes = bytes
    this.mtime = mtime
  }
}

export interface ReaderSuperResolutionOptions {
  enabled: boolean
  model: string
  backend: string
  maxHeight: number
  inputPercent: number
  targetWidth: number
  isCurrent: () => boolean
}

export class ReaderSuperResolutionResult {
  filePath: string = ''
  displayUri: string = ''
  applied: boolean = false
  sourceWidth: number = 0
  sourceHeight: number = 0
  outputWidth: number = 0
  outputHeight: number = 0
  elapsedMs: number = 0
  backend: string = ''
  reason: string = ''
}

export enum ReaderSuperResolutionTaskState {
  QUEUED = 'queued',
  PROCESSING = 'processing',
}

export enum ReaderSuperResolutionTaskPriority {
  CURRENT = 0,
  PREFETCH = 1,
}

class ReaderSuperResolutionInFlightTask {
  promise: Promise<ReaderSuperResolutionResult> = Promise.resolve(new ReaderSuperResolutionResult())
  state: ReaderSuperResolutionTaskState = ReaderSuperResolutionTaskState.QUEUED
  requestId: number = 0
  priority: number = ReaderSuperResolutionTaskPriority.CURRENT
  enqueueOrder: number = 0
  sourcePath: string = ''
  owners: Set<string> = new Set<string>()
  observers: Array<(state: ReaderSuperResolutionTaskState) => void> = []
  uncancellable: boolean = false
  superseded: boolean = false
  startAction: () => Promise<ReaderSuperResolutionResult> =
    (): Promise<ReaderSuperResolutionResult> => Promise.resolve(new ReaderSuperResolutionResult())
  resolveTask: (result: ReaderSuperResolutionResult) => void =
    (_result: ReaderSuperResolutionResult): void => {}
  rejectTask: (error: Error) => void = (_error: Error): void => {}
}

class ReaderSuperResolutionEventLoopProbe {
  private active: boolean = false
  private expectedAt: number = 0
  private delays: number[] = []

  start(): void {
    this.active = true
    this.expectedAt = Date.now() + 16
    this.schedule()
  }

  stop(): void {
    this.active = false
  }

  sampleCount(): number {
    return this.delays.length
  }

  maximumDelayMs(): number {
    return this.delays.length === 0 ? 0 : Math.max(...this.delays)
  }

  percentile95DelayMs(): number {
    if (this.delays.length === 0) {
      return 0
    }
    const ordered: number[] = this.delays.slice().sort(
      (left: number, right: number): number => left - right,
    )
    const index: number = Math.min(
      ordered.length - 1,
      Math.floor(ordered.length * 0.95),
    )
    return ordered[index]
  }

  private schedule(): void {
    setTimeout((): void => {
      if (!this.active) {
        return
      }
      const now: number = Date.now()
      this.delays.push(Math.max(0, now - this.expectedAt))
      this.expectedAt = now + 16
      this.schedule()
    }, 16)
  }
}

export class ReaderSuperResolutionCapabilities {
  vulkanAvailable: boolean = false
  nnrtAvailable: boolean = false
  vulkanApiVersion: number = 0
  gpuName: string = ''
  ncnnVersion: string = ''
}

/**
 * On-device reader image enhancement. The original image remains the display fallback and only the
 * active/visible reader page asks this service to generate a 2x cached derivative.
 */
export class ReaderSuperResolutionService {
  private static inFlight: Map<string, ReaderSuperResolutionInFlightTask> = new Map<
    string,
    ReaderSuperResolutionInFlightTask
  >()
  private static ownerTasks: Map<string, ReaderSuperResolutionInFlightTask> = new Map<
    string,
    ReaderSuperResolutionInFlightTask
  >()
  private static requestSequence: number = 0
  private static enqueueSequence: number = 0
  private static pendingTasks: ReaderSuperResolutionInFlightTask[] = []
  private static activeTask: ReaderSuperResolutionInFlightTask | null = null
  private static pruneChain: Promise<void> = Promise.resolve()
  private static preparationInFlight: Map<string, Promise<void>> = new Map<string, Promise<void>>()
  static capabilities(): ReaderSuperResolutionCapabilities {
    const native: ReaderNativeSuperResolutionCapabilities =
      ReaderNativeSuperResolution.capabilities()
    const result: ReaderSuperResolutionCapabilities = new ReaderSuperResolutionCapabilities()
    result.vulkanAvailable = native.vulkanAvailable
    result.vulkanApiVersion = native.vulkanApiVersion
    try {
      result.nnrtAvailable = ReaderMindSporeSuperResolution.acceleratorAvailable()
    } catch (_error) {
      result.nnrtAvailable = false
    }
    result.gpuName = native.gpuName
    result.ncnnVersion = native.ncnnVersion
    return result
  }

  static async prepareSelectedModel(context: common.UIAbilityContext): Promise<void> {
    const readMode = connectReadMode()
    if (!readMode.superResolutionEnabled) {
      return
    }
    const model: string = readMode.superResolutionModel
    if (model === ReaderSuperResolutionModel.NONE ||
      ReaderSuperResolutionModelRegistry.find(model) === null) {
      return
    }
    const backendPreference: string = readMode.superResolutionBackend
    const preparationKey: string = `${model}|${backendPreference}`
    const existing: Promise<void> | undefined =
      ReaderSuperResolutionService.preparationInFlight.get(preparationKey)
    if (existing !== undefined) {
      await existing
      return
    }
    const preparation: Promise<void> = ReaderSuperResolutionService.prepareSelectedModelNow(
      context,
      model,
      backendPreference,
    )
    ReaderSuperResolutionService.preparationInFlight.set(preparationKey, preparation)
    try {
      await preparation
    } finally {
      if (ReaderSuperResolutionService.preparationInFlight.get(preparationKey) === preparation) {
        ReaderSuperResolutionService.preparationInFlight.delete(preparationKey)
      }
    }
  }

  private static async prepareSelectedModelNow(
    context: common.UIAbilityContext,
    model: string,
    backendPreference: string,
  ): Promise<void> {
    try {
      if (model === ReaderSuperResolutionModel.SYSTEM_CORE_VISION) {
        if (ReaderSuperResolutionModelService.systemSuperResolutionSupported()) {
          setReaderSuperResolutionInteractionProtectionRequired(true)
        }
        return
      }
      const nnrtModelPath: string | null =
        await ReaderSuperResolutionService.nnrtModelPath(context, model, backendPreference)
      const modelPaths: ReaderSuperResolutionModelPaths | null =
        await ReaderSuperResolutionModelService.pathsIfReady(context, model)
      const readMode = connectReadMode()
      if ((modelPaths === null && nnrtModelPath === null) || !readMode.superResolutionEnabled ||
        readMode.superResolutionModel !== model ||
        readMode.superResolutionBackend !== backendPreference) {
        return
      }
      DiagnosticLogger.info(
        'reader-super-resolution',
        'prepare_start',
        `model=${model} backendPreference=${backendPreference}`,
      )
      setReaderSuperResolutionInteractionProtectionRequired(true)
      if (nnrtModelPath !== null) {
        try {
          const nnrtResult: ReaderMindSporeSuperResolutionPrepareResult =
            await ReaderMindSporeSuperResolution.prepareModel(
              nnrtModelPath,
              ReaderSuperResolutionService.nativeConfig(model, backendPreference).modelKind,
            )
          DiagnosticLogger.info(
            'reader-super-resolution',
            'prepare_success',
            `model=${model} backend=${nnrtResult.backend} modelLoadMs=${nnrtResult.modelLoadMs}`,
          )
          ReaderSuperResolutionService.configureInteractionProtection(nnrtResult.backend)
          return
        } catch (error) {
          DiagnosticLogger.warn(
            'reader-super-resolution',
            'prepare_nnrt_failed',
            `model=${model} message=${(error as Error).message}`,
          )
          if (backendPreference === NNRT_VALIDATION_BACKEND) {
            throw error as Error
          }
        }
      }
      if (modelPaths === null) {
        return
      }
      const result: ReaderNativeSuperResolutionPrepareResult =
        await ReaderNativeSuperResolution.prepareModel(
          modelPaths.paramPath,
          modelPaths.modelPath,
          ReaderSuperResolutionService.nativeConfig(model, backendPreference),
        )
      DiagnosticLogger.info(
        'reader-super-resolution',
        'prepare_success',
        `model=${model} backend=${result.backend} modelLoadMs=${result.modelLoadMs}`,
      )
      ReaderSuperResolutionService.configureInteractionProtection(result.backend)
    } catch (error) {
      DiagnosticLogger.warn(
        'reader-super-resolution',
        'prepare_failed',
        `model=${model} message=${(error as Error).message}`,
      )
    }
  }

  static async stat(context: common.UIAbilityContext): Promise<CacheStat> {
    const result: CacheStat = new CacheStat()
    const entries: ReaderSuperResolutionCacheEntry[] = ReaderSuperResolutionService.cacheEntries(context)
    result.count = entries.length
    for (let i: number = 0; i < entries.length; i++) {
      result.bytes += entries[i].bytes
    }
    return result
  }

  static async clear(context: common.UIAbilityContext): Promise<void> {
    await ReaderSuperResolutionService.waitForIdle()
    const entries: ReaderSuperResolutionCacheEntry[] = ReaderSuperResolutionService.cacheEntries(context)
    for (let i: number = 0; i < entries.length; i++) {
      ReaderSuperResolutionService.removeIfExists(entries[i].path)
      ReaderSuperResolutionService.removeIfExists(
        ReaderSuperResolutionService.backendMetadataPath(entries[i].path),
      )
    }
  }

  static async process(
    context: common.UIAbilityContext,
    sourcePath: string,
    sourceKey: string,
    onTaskState: (state: ReaderSuperResolutionTaskState) => void = (_state: ReaderSuperResolutionTaskState) => {},
    ownerKey: string = '',
    priority: number = ReaderSuperResolutionTaskPriority.CURRENT,
    options: ReaderSuperResolutionOptions | null = null,
  ): Promise<ReaderSuperResolutionResult> {
    const defaults = connectReadMode()
    const settings: ReaderSuperResolutionOptions = options ?? {
      enabled: defaults.superResolutionEnabled, model: defaults.superResolutionModel,
      backend: defaults.superResolutionBackend, maxHeight: defaults.superResolutionMaxHeight,
      inputPercent: defaults.superResolutionInputPercent, targetWidth: 0, isCurrent: (): boolean => true,
    }
    if (!settings.isCurrent()) return ReaderSuperResolutionService.originalResult(sourcePath, 'cancelled')
    if (!settings.enabled) {
      ReaderSuperResolutionService.releaseOwner(ownerKey)
      return ReaderSuperResolutionService.originalResult(sourcePath, 'disabled')
    }
    const model: string = settings.model
    if (model === ReaderSuperResolutionModel.NONE) {
      ReaderSuperResolutionService.releaseOwner(ownerKey)
      return ReaderSuperResolutionService.originalResult(sourcePath, 'model_not_selected')
    }
    if (ReaderSuperResolutionModelRegistry.find(model) === null) {
      ReaderSuperResolutionService.releaseOwner(ownerKey)
      return ReaderSuperResolutionService.originalResult(sourcePath, 'backend_unavailable')
    }
    if (model === ReaderSuperResolutionModel.SYSTEM_CORE_VISION &&
      !ReaderSuperResolutionModelService.systemSuperResolutionSupported()) {
      ReaderSuperResolutionService.releaseOwner(ownerKey)
      return ReaderSuperResolutionService.originalResult(sourcePath, 'backend_unavailable')
    }
    const backendPreference: string = settings.backend

    const sourceStat: fileIo.Stat | null = ReaderSuperResolutionService.fileStat(sourcePath)
    if (sourceStat === null || sourceStat.size <= 0) {
      ReaderSuperResolutionService.releaseOwner(ownerKey)
      return ReaderSuperResolutionService.originalResult(sourcePath, 'source_missing')
    }
    const maxHeight: number = settings.maxHeight
    let sourceDigest: string = ''
    try {
      sourceDigest = ReaderSuperResolutionService.hashFile(sourcePath)
    } catch (error) {
      DiagnosticLogger.warn(
        'reader-super-resolution',
        'source_hash_failed',
        `message=${(error as Error).message} keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
      )
      ReaderSuperResolutionService.releaseOwner(ownerKey)
      return ReaderSuperResolutionService.originalResult(sourcePath, 'source_hash_failed')
    }
    let inputPercent = settings.inputPercent
    const targetWidth = Math.max(0, Math.round(settings.targetWidth))
    if (inputPercent < 0) {
      let header: image.ImageSource | undefined = undefined
      try {
        header = image.createImageSource(sourcePath)
        const width = (await header.getImageInfo()).size.width
        if (targetWidth <= 0 || width <= targetWidth) inputPercent = 100
      } catch (_) {
        // Normal decode reports bad input; it owns error feedback.
      } finally {
        if (header !== undefined) await header.release()
      }
    }
    if (!settings.isCurrent()) return ReaderSuperResolutionService.originalResult(sourcePath, 'cancelled')
    const inputSuffix = inputPercent < 0 ? `|auto-input-width=${targetWidth}px-hq-v2` :
      inputPercent < 100 ? `|input=${inputPercent}-hq-v1` : ''
    const cacheIdentity: string =
      `${ReaderSuperResolutionService.pipelineVersion(model)}|${model}|${sourceKey}|` +
        `${sourceStat.size}|${sourceDigest}|maxHeight=${maxHeight}|backend=${backendPreference}${inputSuffix}`
    let outputPath: string = ''
    try {
      outputPath = ReaderSuperResolutionService.outputPath(context, cacheIdentity)
    } catch (error) {
      DiagnosticLogger.warn(
        'reader-super-resolution',
        'cache_prepare_failed',
        `message=${(error as Error).message} keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
      )
      ReaderSuperResolutionService.releaseOwner(ownerKey)
      return ReaderSuperResolutionService.originalResult(sourcePath, 'cache_unavailable')
    }
    const cachedBytes: number = ReaderSuperResolutionService.fileSize(outputPath)
    if (cachedBytes > 0) {
      ReaderSuperResolutionService.releaseOwner(ownerKey)
      ReaderSuperResolutionService.touch(outputPath)
      DiagnosticLogger.info(
        'reader-super-resolution',
        'cache_hit',
        `bytes=${cachedBytes} keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
      )
      const cachedResult: ReaderSuperResolutionResult = new ReaderSuperResolutionResult()
      cachedResult.filePath = outputPath
      cachedResult.displayUri = ReaderSuperResolutionService.displayUri(outputPath)
      cachedResult.applied = true
      cachedResult.backend = ReaderSuperResolutionService.readBackendMetadata(outputPath)
      cachedResult.reason = cachedResult.backend.length > 0
        ? `cache_hit:${cachedResult.backend}`
        : 'cache_hit'
      let cachedSource: image.ImageSource | undefined = undefined
      let cachedOutput: image.ImageSource | undefined = undefined
      try {
        cachedSource = image.createImageSource(sourcePath)
        const cachedSourceInfo: image.ImageInfo = await cachedSource.getImageInfo()
        cachedResult.sourceWidth = cachedSourceInfo.size.width
        cachedResult.sourceHeight = cachedSourceInfo.size.height
        if (model === ReaderSuperResolutionModel.SYSTEM_CORE_VISION || inputPercent < 100) {
          cachedOutput = image.createImageSource(outputPath)
          const cachedOutputInfo: image.ImageInfo = await cachedOutput.getImageInfo()
          cachedResult.outputWidth = cachedOutputInfo.size.width
          cachedResult.outputHeight = cachedOutputInfo.size.height
        } else {
          cachedResult.outputWidth = cachedResult.sourceWidth * OUTPUT_SCALE
          cachedResult.outputHeight = cachedResult.sourceHeight * OUTPUT_SCALE
        }
      } catch (error) {
        DiagnosticLogger.warn(
          'reader-super-resolution',
          'cache_dimensions_failed',
          `message=${(error as Error).message} keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
        )
      } finally {
        if (cachedSource !== undefined) {
          await cachedSource.release()
        }
        if (cachedOutput !== undefined) {
          await cachedOutput.release()
        }
      }
      return cachedResult
    }

    const existing: ReaderSuperResolutionInFlightTask | undefined =
      ReaderSuperResolutionService.inFlight.get(outputPath)
    if (existing !== undefined) {
      ReaderSuperResolutionService.claimOwner(ownerKey, existing, onTaskState)
      ReaderSuperResolutionService.promote(existing, priority, sourceKey)
      onTaskState(existing.state)
      DiagnosticLogger.info(
        'reader-super-resolution',
        'queue_join',
        `state=${existing.state} keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
      )
      return await existing.promise
    }
    const inFlight: ReaderSuperResolutionInFlightTask = new ReaderSuperResolutionInFlightTask()
    ReaderSuperResolutionService.requestSequence += 1
    inFlight.requestId = ReaderSuperResolutionService.requestSequence
    ReaderSuperResolutionService.enqueueSequence += 1
    inFlight.enqueueOrder = ReaderSuperResolutionService.enqueueSequence
    inFlight.priority = priority
    inFlight.sourcePath = sourcePath
    ReaderSuperResolutionService.claimOwner(ownerKey, inFlight, onTaskState)
    const task: Promise<ReaderSuperResolutionResult> =
      new Promise<ReaderSuperResolutionResult>(
        (
          resolve: (result: ReaderSuperResolutionResult) => void,
          reject: (error: Error) => void,
        ): void => {
          inFlight.resolveTask = resolve
          inFlight.rejectTask = reject
        },
      )
    inFlight.promise = task
    inFlight.startAction = (): Promise<ReaderSuperResolutionResult> =>
      model === ReaderSuperResolutionModel.SYSTEM_CORE_VISION
        ? ReaderSuperResolutionService.processNowSystem(
          context,
          sourcePath,
          sourceKey,
          outputPath,
          maxHeight,
          inFlight,
          inputPercent,
          targetWidth,
        )
        : ReaderSuperResolutionService.processNow(
          context,
          sourcePath,
          sourceKey,
          outputPath,
          maxHeight,
          model,
          backendPreference,
          inFlight,
          inputPercent,
          targetWidth,
        )
    ReaderSuperResolutionService.inFlight.set(outputPath, inFlight)
    onTaskState(ReaderSuperResolutionTaskState.QUEUED)
    DiagnosticLogger.info(
      'reader-super-resolution',
      'queue_enqueue',
      `priority=${priority} keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
    )
    ReaderSuperResolutionService.enqueue(inFlight, sourceKey)
    try {
      return await task
    } finally {
      ReaderSuperResolutionService.cleanupTask(outputPath, inFlight)
    }
  }

  static promoteOwner(ownerKey: string): void {
    for (const task of ReaderSuperResolutionService.inFlight.values()) {
      if (task.owners.has(ownerKey)) {
        ReaderSuperResolutionService.promote(task, ReaderSuperResolutionTaskPriority.CURRENT, ownerKey)
      }
    }
  }

  static releaseOwner(ownerKey: string): void {
    if (ownerKey.length <= 0) {
      return
    }
    const task: ReaderSuperResolutionInFlightTask | undefined =
      ReaderSuperResolutionService.ownerTasks.get(ownerKey)
    if (task === undefined) {
      return
    }
    ReaderSuperResolutionService.ownerTasks.delete(ownerKey)
    task.owners.delete(ownerKey)
    if (task.owners.size <= 0) {
      ReaderNativeSuperResolution.setRequestActive(task.requestId, false)
      DiagnosticLogger.info(
        'reader-super-resolution',
        'queue_release',
        `request=${task.requestId} state=${task.state}`,
      )
    }
  }

  static setInteractionPaused(paused: boolean, enabled: boolean = connectReadMode().superResolutionEnabled): void {
    readerSuperResolutionSetInteractionPaused(paused, enabled)
  }

  private static configureInteractionProtection(backend: string): void {
    let gpuName: string = ''
    let vulkanApiVersion: number = 0
    try {
      const capabilities: ReaderNativeSuperResolutionCapabilities =
        ReaderNativeSuperResolution.capabilities()
      gpuName = capabilities.gpuName.trim()
      vulkanApiVersion = capabilities.vulkanApiVersion
    } catch (_error) {
      gpuName = ''
      vulkanApiVersion = 0
    }
    const supportsConcurrentVulkanInteraction: boolean = backend === 'vulkan' &&
      vulkanApiVersion >= INTERACTION_SAFE_VULKAN_API_VERSION
    setReaderSuperResolutionInteractionProtectionRequired(!supportsConcurrentVulkanInteraction)
    DiagnosticLogger.info(
      'reader-super-resolution',
      'interaction_policy',
      `backend=${backend} gpu=${gpuName.length > 0 ? gpuName : 'unknown'} ` +
        `vulkanApiVersion=${vulkanApiVersion} ` +
        `pauseDuringInteraction=${!supportsConcurrentVulkanInteraction}`,
    )
  }

  private static claimOwner(
    ownerKey: string,
    task: ReaderSuperResolutionInFlightTask,
    observer: (state: ReaderSuperResolutionTaskState) => void,
  ): void {
    task.observers.push(observer)
    if (ownerKey.length <= 0) {
      task.uncancellable = true
      ReaderNativeSuperResolution.setRequestActive(task.requestId, true)
      return
    }
    const previous: ReaderSuperResolutionInFlightTask | undefined =
      ReaderSuperResolutionService.ownerTasks.get(ownerKey)
    if (previous !== undefined && previous !== task) {
      ReaderSuperResolutionService.releaseOwner(ownerKey)
    }
    task.owners.add(ownerKey)
    ReaderSuperResolutionService.ownerTasks.set(ownerKey, task)
    ReaderNativeSuperResolution.setRequestActive(task.requestId, true)
  }

  private static hasActiveOwner(task: ReaderSuperResolutionInFlightTask): boolean {
    return !task.superseded && (task.uncancellable || task.owners.size > 0)
  }

  private static ensureTaskActive(task: ReaderSuperResolutionInFlightTask): void {
    if (ReaderSuperResolutionService.hasActiveOwner(task)) {
      return
    }
    ReaderNativeSuperResolution.setRequestActive(task.requestId, false)
    throw new Error(SUPER_RESOLUTION_SUPERSEDED_ERROR)
  }

  private static notifyProcessing(task: ReaderSuperResolutionInFlightTask): void {
    task.state = ReaderSuperResolutionTaskState.PROCESSING
    for (let i: number = 0; i < task.observers.length; i++) {
      task.observers[i](ReaderSuperResolutionTaskState.PROCESSING)
    }
  }

  private static cleanupTask(
    outputPath: string,
    task: ReaderSuperResolutionInFlightTask,
  ): void {
    if (ReaderSuperResolutionService.inFlight.get(outputPath) === task) {
      ReaderSuperResolutionService.inFlight.delete(outputPath)
    }
    task.owners.forEach((ownerKey: string): void => {
      if (ReaderSuperResolutionService.ownerTasks.get(ownerKey) === task) {
        ReaderSuperResolutionService.ownerTasks.delete(ownerKey)
      }
    })
    task.owners.clear()
    ReaderNativeSuperResolution.setRequestActive(task.requestId, true)
  }

  private static enqueue(
    inFlight: ReaderSuperResolutionInFlightTask,
    sourceKey: string,
  ): void {
    ReaderSuperResolutionService.pendingTasks.push(inFlight)
    ReaderSuperResolutionService.sortPendingTasks()
    if (inFlight.priority === ReaderSuperResolutionTaskPriority.CURRENT) {
      ReaderSuperResolutionService.preemptActivePrefetch(sourceKey)
    }
    ReaderSuperResolutionService.drainQueue()
  }

  private static promote(
    task: ReaderSuperResolutionInFlightTask,
    priority: number,
    sourceKey: string,
  ): void {
    if (priority >= task.priority) {
      return
    }
    task.priority = priority
    ReaderSuperResolutionService.sortPendingTasks()
    if (priority === ReaderSuperResolutionTaskPriority.CURRENT) {
      ReaderSuperResolutionService.preemptActivePrefetch(sourceKey)
    }
    DiagnosticLogger.info(
      'reader-super-resolution',
      'queue_promote',
      `request=${task.requestId} priority=${priority} state=${task.state} ` +
        `keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
    )
  }

  private static sortPendingTasks(): void {
    ReaderSuperResolutionService.pendingTasks.sort(
      (
        left: ReaderSuperResolutionInFlightTask,
        right: ReaderSuperResolutionInFlightTask,
      ): number => {
        if (left.priority !== right.priority) {
          return left.priority - right.priority
        }
        return left.enqueueOrder - right.enqueueOrder
      },
    )
  }

  private static preemptActivePrefetch(sourceKey: string): void {
    const active: ReaderSuperResolutionInFlightTask | null =
      ReaderSuperResolutionService.activeTask
    if (active === null ||
      active.priority === ReaderSuperResolutionTaskPriority.CURRENT || active.superseded) {
      return
    }
    active.superseded = true
    ReaderNativeSuperResolution.setRequestActive(active.requestId, false)
    DiagnosticLogger.info(
      'reader-super-resolution',
      'queue_preempt',
      `request=${active.requestId} byKeyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
    )
  }

  private static drainQueue(): void {
    if (ReaderSuperResolutionService.activeTask !== null) {
      return
    }
    while (ReaderSuperResolutionService.pendingTasks.length > 0) {
      const next: ReaderSuperResolutionInFlightTask | undefined =
        ReaderSuperResolutionService.pendingTasks.shift()
      if (next === undefined) {
        return
      }
      if (!ReaderSuperResolutionService.hasActiveOwner(next)) {
        next.resolveTask(
          ReaderSuperResolutionService.originalResult(next.sourcePath, 'superseded'),
        )
        continue
      }
      ReaderSuperResolutionService.activeTask = next
      ReaderSuperResolutionService.notifyProcessing(next)
      next.startAction()
        .then((result: ReaderSuperResolutionResult): void => {
          next.resolveTask(result)
        })
        .catch((error: Error): void => {
          next.rejectTask(error)
        })
        .finally((): void => {
          if (ReaderSuperResolutionService.activeTask === next) {
            ReaderSuperResolutionService.activeTask = null
          }
          ReaderSuperResolutionService.drainQueue()
        })
      return
    }
  }

  private static async waitForIdle(): Promise<void> {
    while (ReaderSuperResolutionService.activeTask !== null ||
      ReaderSuperResolutionService.pendingTasks.length > 0) {
      await new Promise<void>((resolve: () => void): void => {
        setTimeout((): void => resolve(), 20)
      })
    }
  }

  private static inputRatio(width: number, inputPercent: number, targetWidth: number): number {
    // Cap the input at the actual display width, independent of the selected model's output factor.
    if (inputPercent < 0) return width > 0 && targetWidth > 0 ? Math.min(1, targetWidth / width) : 1
    return Math.min(1, inputPercent / 100)
  }

  private static async processNowSystem(
    context: common.UIAbilityContext,
    sourcePath: string,
    sourceKey: string,
    outputPath: string,
    maxHeight: number,
    inFlight: ReaderSuperResolutionInFlightTask,
    inputPercent: number,
    targetWidth: number,
  ): Promise<ReaderSuperResolutionResult> {
    const startedAt: number = Date.now()
    const eventLoopProbe: ReaderSuperResolutionEventLoopProbe =
      new ReaderSuperResolutionEventLoopProbe()
    eventLoopProbe.start()
    let source: image.ImageSource | undefined = undefined
    let outputPixelMap: image.PixelMap | undefined = undefined
    let normalizedPixelMap: image.PixelMap | undefined = undefined
    let packer: image.ImagePacker | undefined = undefined
    let outputFile: fileIo.File | null = null
    const tmpPath: string = `${outputPath}.part`
    let sourceWidth: number = 0
    let sourceHeight: number = 0
    let processingStage: string = 'system_source'
    try {
      ReaderSuperResolutionService.ensureTaskActive(inFlight)
      source = image.createImageSource(sourcePath)
      const sourceInfo: image.ImageInfo = await source.getImageInfo()
      sourceWidth = sourceInfo.size.width
      sourceHeight = sourceInfo.size.height
      if (sourceWidth <= 0 || sourceHeight <= 0) {
        return ReaderSuperResolutionService.skipResult(
          sourcePath,
          sourceWidth,
          sourceHeight,
          startedAt,
          'invalid_dimensions',
        )
      }
      if (sourceHeight > maxHeight) {
        return ReaderSuperResolutionService.skipResult(
          sourcePath,
          sourceWidth,
          sourceHeight,
          startedAt,
          'height_limit',
        )
      }
      DiagnosticLogger.info(
        'reader-super-resolution',
        'process_start',
        `model=${ReaderSuperResolutionModel.SYSTEM_CORE_VISION} ` +
          `source=${sourceWidth}x${sourceHeight} keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
      )
      processingStage = 'system_process'
      outputPixelMap = await ReaderSystemSuperResolutionService.process(sourcePath, maxHeight,
        ReaderSuperResolutionService.inputRatio(sourceWidth, inputPercent, targetWidth))
      ReaderSuperResolutionService.ensureTaskActive(inFlight)
      if (outputPixelMap === undefined) {
        throw new Error('system image super-resolution returned no output')
      }
      const outputInfo: image.ImageInfo = await outputPixelMap.getImageInfo()
      const outputWidth: number = outputInfo.size.width
      const outputHeight: number = outputInfo.size.height
      const outputPixels: number = outputWidth * outputHeight
      if (outputWidth <= 0 || outputHeight <= 0) {
        return ReaderSuperResolutionService.skipResult(
          sourcePath,
          sourceWidth,
          sourceHeight,
          startedAt,
          'invalid_dimensions',
        )
      }
      if (outputWidth > SYSTEM_MAX_OUTPUT_EDGE || outputHeight > SYSTEM_MAX_OUTPUT_EDGE ||
        outputPixels > SYSTEM_MAX_OUTPUT_PIXELS ||
        outputPixels * 4 > SYSTEM_MAX_OUTPUT_PIXEL_BYTES) {
        return ReaderSuperResolutionService.skipResult(
          sourcePath,
          sourceWidth,
          sourceHeight,
          startedAt,
          'device_size_limit',
        )
      }
      // Core Vision may return an internal hardware layout that ImagePacker cannot encode.
      processingStage = 'system_normalize'
      const normalizedBuffer: ArrayBuffer = new ArrayBuffer(outputPixels * 4)
      await outputPixelMap.readPixelsToBuffer(normalizedBuffer)
      ReaderSuperResolutionService.ensureTaskActive(inFlight)
      const normalizedOptions: image.InitializationOptions = {
        size: { width: outputWidth, height: outputHeight },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false,
      }
      normalizedPixelMap = await image.createPixelMap(normalizedBuffer, normalizedOptions)
      ReaderSuperResolutionService.removeIfExists(tmpPath)
      processingStage = 'output_file'
      outputFile = fileIo.openSync(
        tmpPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC,
      )
      packer = image.createImagePacker()
      processingStage = 'output_pack'
      await packer.packToFile(normalizedPixelMap, outputFile.fd, {
        format: 'image/jpeg',
        quality: 98,
      })
      ReaderSuperResolutionService.ensureTaskActive(inFlight)
      fileIo.closeSync(outputFile)
      outputFile = null
      ReaderSuperResolutionService.removeIfExists(outputPath)
      ReaderSuperResolutionService.removeIfExists(
        ReaderSuperResolutionService.backendMetadataPath(outputPath),
      )
      fileIo.renameSync(tmpPath, outputPath)
      ReaderSuperResolutionService.writeBackendMetadata(outputPath, 'system')
      const outputBytes: number = ReaderSuperResolutionService.fileSize(outputPath)
      if (outputBytes <= 0) {
        throw new Error('enhanced image file is empty')
      }
      ReaderSuperResolutionService.touch(outputPath)
      const elapsedMs: number = Date.now() - startedAt
      DiagnosticLogger.info(
        'reader-super-resolution',
        'process_success',
        `model=${ReaderSuperResolutionModel.SYSTEM_CORE_VISION} ` +
          `source=${sourceWidth}x${sourceHeight} output=${outputWidth}x${outputHeight} ` +
          `backend=system bytes=${outputBytes} elapsedMs=${elapsedMs} ` +
          `keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
      )
      await ReaderSuperResolutionService.pruneToLimit(context, outputPath)
      const result: ReaderSuperResolutionResult = new ReaderSuperResolutionResult()
      result.filePath = outputPath
      result.displayUri = ReaderSuperResolutionService.displayUri(outputPath)
      result.applied = true
      result.sourceWidth = sourceWidth
      result.sourceHeight = sourceHeight
      result.outputWidth = outputWidth
      result.outputHeight = outputHeight
      result.elapsedMs = elapsedMs
      result.backend = 'system'
      result.reason = 'processed:system'
      return result
    } catch (error) {
      ReaderSuperResolutionService.removeIfExists(tmpPath)
      const message: string = (error as Error).message
      if (message === SUPER_RESOLUTION_SUPERSEDED_ERROR ||
        !ReaderSuperResolutionService.hasActiveOwner(inFlight)) {
        DiagnosticLogger.info(
          'reader-super-resolution',
          'process_superseded',
          `request=${inFlight.requestId} keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
        )
        return ReaderSuperResolutionService.skipResult(
          sourcePath,
          sourceWidth,
          sourceHeight,
          startedAt,
          'superseded',
        )
      }
      DiagnosticLogger.warn(
        'reader-super-resolution',
        'process_failed',
        `stage=${processingStage} message=${message} ` +
          `keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
      )
      return ReaderSuperResolutionService.originalResult(sourcePath, 'processing_failed')
    } finally {
      eventLoopProbe.stop()
      DiagnosticLogger.info(
        'reader-super-resolution',
        'event_loop_probe',
        `samples=${eventLoopProbe.sampleCount()} ` +
          `p95DelayMs=${eventLoopProbe.percentile95DelayMs()} ` +
          `maxDelayMs=${eventLoopProbe.maximumDelayMs()} ` +
          `keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
      )
      if (outputFile !== null) {
        try {
          fileIo.closeSync(outputFile)
        } catch (_error) {}
      }
      if (packer !== undefined) {
        try {
          await packer.release()
        } catch (_releaseError) {}
      }
      if (normalizedPixelMap !== undefined) {
        try {
          await normalizedPixelMap.release()
        } catch (_releaseError) {}
      }
      if (outputPixelMap !== undefined) {
        try {
          await outputPixelMap.release()
        } catch (_releaseError) {}
      }
      if (source !== undefined) {
        try {
          await source.release()
        } catch (_releaseError) {}
      }
    }
  }

  private static async processNow(
    context: common.UIAbilityContext,
    sourcePath: string,
    sourceKey: string,
    outputPath: string,
    maxHeight: number,
    model: string,
    backendPreference: string,
    inFlight: ReaderSuperResolutionInFlightTask,
    inputPercent: number,
    targetWidth: number,
  ): Promise<ReaderSuperResolutionResult> {
    const startedAt: number = Date.now()
    const eventLoopProbe: ReaderSuperResolutionEventLoopProbe =
      new ReaderSuperResolutionEventLoopProbe()
    eventLoopProbe.start()
    let source: image.ImageSource | undefined = undefined
    let sourcePixelMap: image.PixelMap | undefined = undefined
    let outputPixelMap: image.PixelMap | undefined = undefined
    let packer: image.ImagePacker | undefined = undefined
    let outputFile: fileIo.File | null = null
    let actualBackend: string = ''
    const tmpPath: string = `${outputPath}.part`
    let sourceWidth: number = 0
    let sourceHeight: number = 0
    try {
      ReaderSuperResolutionService.ensureTaskActive(inFlight)
      source = image.createImageSource(sourcePath)
      const sourceInfo: image.ImageInfo = await source.getImageInfo()
      ReaderSuperResolutionService.ensureTaskActive(inFlight)
      sourceWidth = sourceInfo.size.width
      sourceHeight = sourceInfo.size.height
      if (sourceWidth <= 0 || sourceHeight <= 0) {
        return ReaderSuperResolutionService.skipResult(
          sourcePath,
          sourceWidth,
          sourceHeight,
          startedAt,
          'invalid_dimensions',
        )
      }
      if (sourceHeight > maxHeight) {
        return ReaderSuperResolutionService.skipResult(
          sourcePath,
          sourceWidth,
          sourceHeight,
          startedAt,
          'height_limit',
        )
      }
      const maxOutputWidth: number = sourceWidth * OUTPUT_SCALE
      const maxOutputHeight: number = sourceHeight * OUTPUT_SCALE
      const outputPixels: number = maxOutputWidth * maxOutputHeight
      if (maxOutputWidth > MAX_OUTPUT_EDGE || maxOutputHeight > MAX_OUTPUT_EDGE ||
        outputPixels > MAX_OUTPUT_PIXELS) {
        return ReaderSuperResolutionService.skipResult(
          sourcePath,
          sourceWidth,
          sourceHeight,
          startedAt,
          'device_size_limit',
        )
      }
      const outputPixelBytes: number = outputPixels * 4
      if (outputPixelBytes > MAX_OUTPUT_PIXEL_BYTES) {
        return ReaderSuperResolutionService.skipResult(
          sourcePath,
          sourceWidth,
          sourceHeight,
          startedAt,
          'memory_limit',
        )
      }

      DiagnosticLogger.info(
        'reader-super-resolution',
        'process_start',
        `model=${model} source=${sourceWidth}x${sourceHeight} inputPercent=${inputPercent} targetWidth=${targetWidth} ` +
          `keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
      )
      const ratio = ReaderSuperResolutionService.inputRatio(sourceWidth, inputPercent, targetWidth)
      const decodingOptions: image.DecodingOptions = {
        editable: ratio < 1,
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
      }
      sourcePixelMap = await source.createPixelMap(decodingOptions)
      ReaderSuperResolutionService.ensureTaskActive(inFlight)
      if (ratio < 1) {
        await sourcePixelMap.scale(Math.max(1, Math.round(sourceWidth * ratio)) / sourceWidth,
          Math.max(1, Math.round(sourceHeight * ratio)) / sourceHeight, image.AntiAliasingLevel.HIGH)
        ReaderSuperResolutionService.ensureTaskActive(inFlight)
      }
      const inputSize = (await sourcePixelMap.getImageInfo()).size
      const inputWidth = inputSize.width
      const inputHeight = inputSize.height
      const outputWidth = inputWidth * OUTPUT_SCALE
      const outputHeight = inputHeight * OUTPUT_SCALE
      DiagnosticLogger.info(
        'reader-super-resolution',
        'source_decoded',
        `source=${sourceWidth}x${sourceHeight} keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
      )
      const nnrtModelPath = await ReaderSuperResolutionService.nnrtModelPath(context, model, backendPreference)
      let modelPaths: ReaderSuperResolutionModelPaths | null = nnrtModelPath === null ?
        await ReaderSuperResolutionModelService.pathsIfReady(context, model) : null
      ReaderSuperResolutionService.ensureTaskActive(inFlight)
      if (modelPaths === null && nnrtModelPath === null) {
        return ReaderSuperResolutionService.skipResult(
          sourcePath,
          sourceWidth,
          sourceHeight,
          startedAt,
          'model_not_installed',
        )
      }
      const inputBuffer: ArrayBuffer = new ArrayBuffer(sourcePixelMap.getPixelBytesNumber())
      await sourcePixelMap.readPixelsToBuffer(inputBuffer)
      ReaderSuperResolutionService.ensureTaskActive(inFlight)
      // readPixelsToBuffer exports packed RGBA, without allocator stride padding.
      const stride: number = inputWidth * 4
      let enhancedPixels: ArrayBuffer = new ArrayBuffer(0)
      let modelLoadMs: number = 0
      let inferenceMs: number = 0
      let tileCount: number = 0
      const nativeConfig: ReaderNativeSuperResolutionConfig =
        ReaderSuperResolutionService.nativeConfig(model, backendPreference)
      if (nnrtModelPath !== null) {
        try {
          const nnrtResult: ReaderMindSporeSuperResolutionResult =
            await ReaderMindSporeSuperResolution.upscaleRgba(
              inputBuffer,
              inputWidth,
              inputHeight,
              stride,
              nnrtModelPath,
              nativeConfig.modelKind,
              inFlight.requestId,
              nativeConfig.effectStrengthPercent,
            )
          enhancedPixels = nnrtResult.pixels
          actualBackend = nnrtResult.backend
          modelLoadMs = nnrtResult.modelLoadMs
          inferenceMs = nnrtResult.inferenceMs
          tileCount = nnrtResult.tileCount
        } catch (error) {
          ReaderSuperResolutionService.ensureTaskActive(inFlight)
          DiagnosticLogger.warn(
            'reader-super-resolution',
            'nnrt_fallback',
            `model=${model} message=${(error as Error).message}`,
          )
        }
      }
      if (enhancedPixels.byteLength === 0) {
        if (backendPreference === NNRT_VALIDATION_BACKEND) {
          throw new Error('NNRT-only validation failed')
        }
        if (modelPaths === null && nnrtModelPath !== null) {
          modelPaths = await ReaderSuperResolutionModelService.pathsIfReady(context, model)
          ReaderSuperResolutionService.ensureTaskActive(inFlight)
        }
        if (modelPaths === null) throw new Error('NNRT model failed and ncnn fallback is unavailable')
        const nativeResult: ReaderNativeSuperResolutionResult =
          await ReaderNativeSuperResolution.upscaleRgba(
            inputBuffer,
            inputWidth,
            inputHeight,
            stride,
            modelPaths.paramPath,
            modelPaths.modelPath,
            nativeConfig,
            inFlight.requestId,
          )
        enhancedPixels = nativeResult.pixels
        actualBackend = nativeResult.backend
        modelLoadMs = nativeResult.modelLoadMs
        inferenceMs = nativeResult.inferenceMs
      }
      ReaderSuperResolutionService.ensureTaskActive(inFlight)
      const initializationOptions: image.InitializationOptions = {
        size: { width: outputWidth, height: outputHeight },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888,
        editable: false,
      }
      outputPixelMap = await image.createPixelMap(enhancedPixels, initializationOptions)
      ReaderSuperResolutionService.ensureTaskActive(inFlight)
      DiagnosticLogger.info(
        'reader-super-resolution',
        'model_inference_done',
        `model=${model} backend=${actualBackend} output=${outputWidth}x${outputHeight} ` +
          `modelLoadMs=${modelLoadMs} inferenceMs=${inferenceMs} tiles=${tileCount} ` +
          `keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
      )

      ReaderSuperResolutionService.removeIfExists(tmpPath)
      outputFile = fileIo.openSync(
        tmpPath,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC,
      )
      packer = image.createImagePacker()
      const packOptions: image.PackingOption = { format: 'image/jpeg', quality: 98 }
      await packer.packToFile(outputPixelMap, outputFile.fd, packOptions)
      ReaderSuperResolutionService.ensureTaskActive(inFlight)
      fileIo.closeSync(outputFile)
      outputFile = null
      ReaderSuperResolutionService.removeIfExists(outputPath)
      ReaderSuperResolutionService.removeIfExists(
        ReaderSuperResolutionService.backendMetadataPath(outputPath),
      )
      fileIo.renameSync(tmpPath, outputPath)
      ReaderSuperResolutionService.writeBackendMetadata(outputPath, actualBackend)
      const outputBytes: number = ReaderSuperResolutionService.fileSize(outputPath)
      if (outputBytes <= 0) {
        throw new Error('enhanced image file is empty')
      }
      ReaderSuperResolutionService.touch(outputPath)
      const elapsedMs: number = Date.now() - startedAt
      DiagnosticLogger.info(
        'reader-super-resolution',
        'process_success',
        `model=${model} source=${sourceWidth}x${sourceHeight} output=${outputWidth}x${outputHeight} ` +
          `backend=${actualBackend} bytes=${outputBytes} elapsedMs=${elapsedMs} ` +
            `keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
      )
      await ReaderSuperResolutionService.pruneToLimit(context, outputPath)
      const result: ReaderSuperResolutionResult = new ReaderSuperResolutionResult()
      result.filePath = outputPath
      result.displayUri = ReaderSuperResolutionService.displayUri(outputPath)
      result.applied = true
      result.sourceWidth = sourceWidth
      result.sourceHeight = sourceHeight
      result.outputWidth = outputWidth
      result.outputHeight = outputHeight
      result.elapsedMs = elapsedMs
      result.backend = actualBackend
      result.reason = `processed:${actualBackend}`
      return result
    } catch (error) {
      ReaderSuperResolutionService.removeIfExists(tmpPath)
      const message: string = (error as Error).message
      if (message === SUPER_RESOLUTION_SUPERSEDED_ERROR ||
        !ReaderSuperResolutionService.hasActiveOwner(inFlight)) {
        DiagnosticLogger.info(
          'reader-super-resolution',
          'process_superseded',
          `request=${inFlight.requestId} keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
        )
        return ReaderSuperResolutionService.skipResult(
          sourcePath,
          sourceWidth,
          sourceHeight,
          startedAt,
          'superseded',
        )
      }
      DiagnosticLogger.warn(
        'reader-super-resolution',
        'process_failed',
        `message=${message} keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
      )
      return ReaderSuperResolutionService.originalResult(sourcePath, 'processing_failed')
    } finally {
      eventLoopProbe.stop()
      DiagnosticLogger.info(
        'reader-super-resolution',
        'event_loop_probe',
        `samples=${eventLoopProbe.sampleCount()} ` +
          `p95DelayMs=${eventLoopProbe.percentile95DelayMs()} ` +
          `maxDelayMs=${eventLoopProbe.maximumDelayMs()} ` +
          `keyHash=${DiagnosticLogger.ownerHash(sourceKey)}`,
      )
      if (outputFile !== null) {
        try {
          fileIo.closeSync(outputFile)
        } catch (_error) {}
      }
      if (packer !== undefined) {
        await packer.release()
      }
      if (outputPixelMap !== undefined) {
        await outputPixelMap.release()
      }
      if (sourcePixelMap !== undefined) {
        await sourcePixelMap.release()
      }
      if (source !== undefined) {
        await source.release()
      }
    }
  }

  private static pipelineVersion(model: string): string {
    const definition: ReaderSuperResolutionModelDefinition | null =
      ReaderSuperResolutionModelRegistry.find(model)
    if (definition === null) {
      return 'unsupported'
    }
    return definition.systemModel
      ? definition.pipelineVersion
      : `${definition.pipelineVersion}|runtime=${NATIVE_PIPELINE_VERSION}`
  }

  private static nativeConfig(
    model: string,
    backendPreference: string,
  ): ReaderNativeSuperResolutionConfig {
    const definition: ReaderSuperResolutionModelDefinition | null =
      ReaderSuperResolutionModelRegistry.find(model)
    const config: ReaderNativeSuperResolutionConfig = definition === null
      ? new ReaderNativeSuperResolutionConfig()
      : definition.nativeConfig()
    if (backendPreference === ReaderSuperResolutionBackend.VULKAN) {
      config.backendPreference = ReaderNativeBackendPreference.VULKAN
    } else if (backendPreference === ReaderSuperResolutionBackend.CPU) {
      config.backendPreference = ReaderNativeBackendPreference.CPU
    }
    return config
  }

  private static async nnrtModelPath(
    context: common.UIAbilityContext,
    model: string,
    backendPreference: string,
  ): Promise<string | null> {
    const definition = ReaderSuperResolutionModelRegistry.find(model)
    const nnrtSupported: boolean = definition !== null && definition.acceleratedModelFileName.length > 0
    if (!nnrtSupported ||
      (backendPreference !== ReaderSuperResolutionBackend.AUTO &&
        backendPreference !== NNRT_VALIDATION_BACKEND)) {
      return null
    }
    try {
      const acceleratorAvailable: boolean =
        ReaderMindSporeSuperResolution.acceleratorAvailable()
      const modelPath: string | null = acceleratorAvailable
        ? await ReaderSuperResolutionModelService.verifiedAcceleratedModelPath(context, model)
        : null
      DiagnosticLogger.info(
        'reader-super-resolution',
        'nnrt_probe',
        `model=${model} accelerator=${acceleratorAvailable} modelReady=${modelPath !== null}`,
      )
      if (!acceleratorAvailable) {
        return null
      }
      return modelPath
    } catch (_error) {
      return null
    }
  }

  private static async waitForNnrtAllowed(
    task: ReaderSuperResolutionInFlightTask,
  ): Promise<void> {
    while (readerSuperResolutionInteractionPaused) {
      ReaderSuperResolutionService.ensureTaskActive(task)
      await new Promise<void>((resolve: () => void): void => {
        setTimeout(resolve, 16)
      })
    }
    ReaderSuperResolutionService.ensureTaskActive(task)
  }

  private static skipResult(
    sourcePath: string,
    width: number,
    height: number,
    startedAt: number,
    reason: string,
  ): ReaderSuperResolutionResult {
    const result: ReaderSuperResolutionResult = ReaderSuperResolutionService.originalResult(sourcePath, reason)
    result.sourceWidth = width
    result.sourceHeight = height
    result.elapsedMs = Date.now() - startedAt
    DiagnosticLogger.info(
      'reader-super-resolution',
      'process_skipped',
      `source=${width}x${height} reason=${reason}`,
    )
    return result
  }

  private static originalResult(sourcePath: string, reason: string): ReaderSuperResolutionResult {
    const result: ReaderSuperResolutionResult = new ReaderSuperResolutionResult()
    result.filePath = sourcePath
    result.displayUri = ReaderSuperResolutionService.displayUri(sourcePath)
    result.reason = reason
    return result
  }

  private static pruneToLimit(
    context: common.UIAbilityContext,
    protectedPath: string,
  ): Promise<void> {
    const task: Promise<void> = ReaderSuperResolutionService.pruneChain.then(
      (): Promise<void> => ReaderSuperResolutionService.pruneNow(context, protectedPath),
      (): Promise<void> => ReaderSuperResolutionService.pruneNow(context, protectedPath),
    )
    ReaderSuperResolutionService.pruneChain = task
    return task
  }

  private static async pruneNow(
    context: common.UIAbilityContext,
    protectedPath: string,
  ): Promise<void> {
    const entries: ReaderSuperResolutionCacheEntry[] = ReaderSuperResolutionService.cacheEntries(context)
    entries.sort(
      (left: ReaderSuperResolutionCacheEntry, right: ReaderSuperResolutionCacheEntry): number =>
        left.mtime - right.mtime,
    )
    let totalBytes: number = 0
    for (let i: number = 0; i < entries.length; i++) {
      totalBytes += entries[i].bytes
    }
    let remaining: number = entries.length
    for (let i: number = 0; i < entries.length; i++) {
      if ((totalBytes <= MAX_CACHE_BYTES && remaining <= MAX_CACHE_FILE_COUNT) || remaining <= 1) {
        break
      }
      if (entries[i].path === protectedPath) {
        continue
      }
      ReaderSuperResolutionService.removeIfExists(entries[i].path)
      ReaderSuperResolutionService.removeIfExists(
        ReaderSuperResolutionService.backendMetadataPath(entries[i].path),
      )
      totalBytes -= entries[i].bytes
      remaining--
    }
  }

  private static cacheEntries(context: common.UIAbilityContext): ReaderSuperResolutionCacheEntry[] {
    const entries: ReaderSuperResolutionCacheEntry[] = []
    const dir: string = ReaderSuperResolutionService.cacheDir(context)
    try {
      if (!fileIo.accessSync(dir)) {
        return entries
      }
      const names: string[] = fileIo.listFileSync(dir)
      for (let i: number = 0; i < names.length; i++) {
        const path: string = `${dir}/${names[i]}`
        if (names[i].endsWith('.part')) {
          ReaderSuperResolutionService.removeIfExists(path)
          continue
        }
        if (!names[i].endsWith('.jpg')) {
          continue
        }
        const stat: fileIo.Stat | null = ReaderSuperResolutionService.fileStat(path)
        if (stat !== null && stat.size > 0) {
          entries.push(new ReaderSuperResolutionCacheEntry(path, stat.size, stat.mtime))
        }
      }
    } catch (error) {
      DiagnosticLogger.warn('reader-super-resolution', 'cache_scan_failed', (error as Error).message)
    }
    return entries
  }

  private static outputPath(context: common.UIAbilityContext, identity: string): string {
    const dir: string = ReaderSuperResolutionService.cacheDir(context)
    ReaderSuperResolutionService.ensureDir(dir)
    return `${dir}/${ReaderSuperResolutionService.hashKey(identity)}.jpg`
  }

  private static cacheDir(context: common.UIAbilityContext): string {
    return `${context.cacheDir}/${CACHE_DIR_NAME}`
  }

  private static ensureDir(dir: string): void {
    try {
      fileIo.mkdirSync(dir, true)
    } catch (error) {
      if (!fileIo.accessSync(dir)) {
        throw error as Error
      }
    }
  }

  private static fileStat(path: string): fileIo.Stat | null {
    try {
      return fileIo.statSync(path)
    } catch (_error) {
      return null
    }
  }

  private static fileSize(path: string): number {
    const stat: fileIo.Stat | null = ReaderSuperResolutionService.fileStat(path)
    return stat === null ? 0 : stat.size
  }

  private static touch(path: string): void {
    try {
      fileIo.utimes(path, Date.now())
    } catch (_error) {}
  }

  private static removeIfExists(path: string): void {
    try {
      fileIo.unlinkSync(path)
    } catch (_error) {}
  }

  private static backendMetadataPath(outputPath: string): string {
    return `${outputPath}.backend`
  }

  private static writeBackendMetadata(outputPath: string, backend: string): void {
    if (backend !== 'vulkan' && backend !== 'cpu' && backend !== 'system') {
      return
    }
    const path: string = ReaderSuperResolutionService.backendMetadataPath(outputPath)
    let file: fileIo.File | null = null
    try {
      file = fileIo.openSync(
        path,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC,
      )
      fileIo.writeSync(file.fd, backend)
    } catch (error) {
      ReaderSuperResolutionService.removeIfExists(path)
      DiagnosticLogger.warn(
        'reader-super-resolution',
        'cache_backend_write_failed',
        (error as Error).message,
      )
    } finally {
      if (file !== null) {
        try {
          fileIo.closeSync(file)
        } catch (_error) {}
      }
    }
  }

  private static readBackendMetadata(outputPath: string): string {
    try {
      const value: string = fileIo.readTextSync(
        ReaderSuperResolutionService.backendMetadataPath(outputPath),
      ).trim()
      return value === 'vulkan' || value === 'cpu' || value === 'system' ? value : ''
    } catch (_error) {
      return ''
    }
  }

  private static displayUri(path: string): string {
    if (path.startsWith('file://')) {
      return path
    }
    if (path.startsWith('/')) {
      return `file://${path}`
    }
    return `file:///${path}`
  }

  private static hashKey(value: string): string {
    let hash: number = 5381
    for (let i: number = 0; i < value.length; i++) {
      hash = ((hash << 5) + hash + value.charCodeAt(i)) >>> 0
    }
    return hash.toString(16)
  }

  private static hashFile(path: string): string {
    const md = cryptoFramework.createMd('SHA256')
    let file: fileIo.File | null = null
    try {
      file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY)
      while (true) {
        const buffer: ArrayBuffer = new ArrayBuffer(HASH_CHUNK_BYTES)
        const read: number = fileIo.readSync(file.fd, buffer, { length: HASH_CHUNK_BYTES })
        if (read <= 0) {
          break
        }
        md.updateSync({ data: new Uint8Array(buffer, 0, read) })
      }
      return ReaderSuperResolutionService.toHex(md.digestSync().data)
    } finally {
      if (file !== null) {
        fileIo.closeSync(file)
      }
    }
  }

  private static toHex(bytes: Uint8Array): string {
    const parts: string[] = []
    for (let i: number = 0; i < bytes.length; i++) {
      parts.push(bytes[i].toString(16).padStart(2, '0'))
    }
    return parts.join('')
  }
}

/** Feature-HAR safe calls for the optional shared reader adapter. */
export function readerSuperResolutionSetInteractionPaused(paused: boolean,
  enabled: boolean = connectReadMode().superResolutionEnabled): void {
  readerSuperResolutionInteractionPauseRequested = paused && enabled
  applyReaderSuperResolutionInteractionPause()
}

export function readerSuperResolutionPromoteOwner(ownerKey: string): void {
  ReaderSuperResolutionService.promoteOwner(ownerKey)
}

export function readerSuperResolutionReleaseOwner(ownerKey: string): void {
  ReaderSuperResolutionService.releaseOwner(ownerKey)
}

export function readerSuperResolutionProcess(
  context: common.UIAbilityContext,
  sourcePath: string,
  sourceKey: string,
  onTaskState: (state: ReaderSuperResolutionTaskState) => void = (_state: ReaderSuperResolutionTaskState): void => {},
  ownerKey: string = '',
  priority: number = ReaderSuperResolutionTaskPriority.CURRENT,
  options: ReaderSuperResolutionOptions | null = null,
): Promise<ReaderSuperResolutionResult> {
  return ReaderSuperResolutionService.process(context, sourcePath, sourceKey, onTaskState, ownerKey, priority, options)
}
