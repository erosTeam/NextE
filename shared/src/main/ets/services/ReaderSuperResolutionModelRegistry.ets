import { ReaderSuperResolutionModel } from '../state/ReadModeState'
import { ReaderNativeModelKind, ReaderNativeSuperResolutionConfig } from './ReaderNativeSuperResolution'

export enum ReaderSuperResolutionInstallStrategy {
  DIRECT = 'direct',
  NNRT_ONLY = 'nnrtOnly',
  REAL_ESRGAN_X2PLUS_COMPAT = 'realEsrganX2plusCompat',
  ESPCN_ONNX_ZIP = 'espcnOnnxZip',
}

/** Immutable runtime and download contract for one selectable local model. */
export class ReaderSuperResolutionModelDefinition {
  id: string = ''
  title: string = ''
  titleStringKey: string = ''
  // Historical choice when the saved model disappears. Independent of the catalog's display order.
  fallbackPriority: number = Number.MAX_SAFE_INTEGER
  directoryName: string = ''
  paramFileName: string = ''
  modelFileName: string = ''
  paramBytes: number = 0
  modelBytes: number = 0
  paramSha256: string = ''
  modelSha256: string = ''
  paramUrls: string[] = []
  modelUrls: string[] = []
  packageBytes: number = 0
  packageSha256: string = ''
  packageUrls: string[] = []
  acceleratedModelFileName: string = ''
  acceleratedModelBytes: number = 0
  acceleratedModelSha256: string = ''
  acceleratedModelUrls: string[] = []
  installStrategy: string = ReaderSuperResolutionInstallStrategy.DIRECT
  pipelineVersion: string = ''
  nativeModelKind: number = ReaderNativeModelKind.WAIFU2X
  tileSize: number = 128
  prepadding: number = 7
  threads: number = 2
  inputName: string = 'Input1'
  outputName: string = 'Eltwise4'
  effectStrengthPercent: number = 100
  systemModel: boolean = false
  usageScopeStringKey: string = ''
  performanceStringKey: string = ''
  detailsStringKey: string = ''
  userAvailable: boolean = true
  legacyAvailableWhenInstalled: boolean = false
  initialDownloadBytes: number = 0

  bytes(): number {
    return this.paramBytes + this.modelBytes + this.acceleratedModelBytes
  }

  downloadBytes(): number {
    if (this.initialDownloadBytes > 0) {
      return this.initialDownloadBytes
    }
    const runtimeDownloadBytes: number = this.packageBytes > 0
      ? this.packageBytes
      : this.paramBytes + this.modelBytes
    return runtimeDownloadBytes + this.acceleratedModelBytes
  }

  nativeConfig(): ReaderNativeSuperResolutionConfig {
    const config: ReaderNativeSuperResolutionConfig = new ReaderNativeSuperResolutionConfig()
    config.modelKind = this.nativeModelKind
    config.tileSize = this.tileSize
    config.prepadding = this.prepadding
    config.threads = this.threads
    config.inputName = this.inputName
    config.outputName = this.outputName
    config.effectStrengthPercent = this.effectStrengthPercent
    return config
  }
}

function systemDefinition(): ReaderSuperResolutionModelDefinition {
  const definition: ReaderSuperResolutionModelDefinition =
    new ReaderSuperResolutionModelDefinition()
  definition.id = ReaderSuperResolutionModel.SYSTEM_CORE_VISION
  definition.systemModel = true
  definition.directoryName = 'system-core-vision'
  definition.pipelineVersion = 'system-core-vision-jpeg-v1'
  definition.usageScopeStringKey = 'settings_reader_super_resolution_scope_system'
  definition.performanceStringKey = 'settings_reader_super_resolution_performance_system'
  definition.detailsStringKey = 'settings_reader_super_resolution_details_system'
  definition.titleStringKey = 'settings_reader_super_resolution_system'
  definition.fallbackPriority = 0
  return definition
}

const WAIFU2X_REVISION: string = '64914665c45893135c9e50c1c296170a121b9f77'
const REAL_CUGAN_REVISION: string = '395302c5c70f1bff604c974e92e0a87e45c9f9ee'
const MODEL_PACK_RELEASE_BASE: string =
  'https://github.com/erosTeam/NextE-Models/releases/download/model-pack-v1.0.0'

function quickSrNetMediumDefinition(): ReaderSuperResolutionModelDefinition {
  const definition = new ReaderSuperResolutionModelDefinition()
  definition.id = ReaderSuperResolutionModel.QUICKSRNET_MEDIUM_2X
  definition.directoryName = 'quicksrnet-medium-2x-v1'
  const release = 'https://github.com/erosTeam/NextE-Models/releases/download/model-pack-v1.1.7'
  // Seven valid convolutions and a fixed 2× sub-pixel transform use the existing
  // RGB tile contract (156 input, 142 valid pixels, 284 output) on both backends.
  definition.paramFileName = 'quicksrnet-medium-2x.param'
  definition.paramBytes = 599
  definition.paramSha256 = '1f2e841e86e690ba65861feb341a184c811929f7d9b96f3bd9ba3c9bd22e5fed'
  definition.modelFileName = 'quicksrnet-medium-2x.bin'
  definition.modelBytes = 101948
  definition.modelSha256 = '3592c0429f7a86789b854c8b6d03f7d6b555aa8153dca9eedb54dc782a4c62a8'
  definition.acceleratedModelFileName = 'quicksrnet-medium-2x.ms'
  definition.acceleratedModelBytes = 105872
  definition.acceleratedModelSha256 = '3d6a631bd5ca1c1c7a93a126d75e9b6fe9263276e2234618d2bbce09688ed4c5'
  definition.paramUrls = [`${release}/${definition.paramFileName}`]
  definition.modelUrls = [`${release}/${definition.modelFileName}`]
  definition.acceleratedModelUrls = [`${release}/${definition.acceleratedModelFileName}`]
  definition.pipelineVersion = 'quicksrnet-medium-2x-rgb-fp16-v1'
  definition.usageScopeStringKey = 'settings_reader_super_resolution_scope_comics_illustrations'
  definition.performanceStringKey = 'settings_reader_super_resolution_quicksrnet_speed'
  definition.detailsStringKey = 'settings_reader_super_resolution_quicksrnet_details'
  definition.title = 'QuickSRNet Medium 2×'
  definition.fallbackPriority = 4
  return definition
}

function espcnDefinition(): ReaderSuperResolutionModelDefinition {
  const definition: ReaderSuperResolutionModelDefinition =
    new ReaderSuperResolutionModelDefinition()
  definition.id = ReaderSuperResolutionModel.ESPCN_X2
  definition.userAvailable = false
  definition.directoryName = 'espcn-2x-ncnn-v1'
  definition.paramFileName = 'espcn_x2.ncnn.param'
  definition.modelFileName = 'espcn_x2.ncnn.bin'
  definition.paramBytes = 587
  definition.modelBytes = 42780
  definition.paramSha256 = 'f9a70c5588dc2377e301c61729e9e488e564cca268c1f4c8d01bf259a83dd72a'
  definition.modelSha256 = '77d3889bbaf3db5748e87d216fc68c2107c7ca8d7ec1333e5158b566736af3c0'
  definition.packageBytes = 80589
  definition.packageSha256 = '11a286a0a761ec78a4f0ec17b905d2dbe12a19263e6315a25c08c6aaf983410c'
  definition.packageUrls = [
    `${MODEL_PACK_RELEASE_BASE}/espcn-x2.zip`,
    'https://hailo-model-zoo.s3.eu-west-2.amazonaws.com/SuperResolution/' +
      'espcn/espcn_x2/2022-08-02/espcn_x2.zip',
  ]
  definition.acceleratedModelFileName = 'espcn-x2-180-fp16.ms'
  definition.acceleratedModelBytes = 45312
  definition.acceleratedModelSha256 =
    'f2e84f3ce9cfc1d326a5326c116c30b3d92a8ed91dade45c37097863e7cfc7cf'
  definition.acceleratedModelUrls = [
    `${MODEL_PACK_RELEASE_BASE}/espcn-x2-180-fp16.ms`,
  ]
  definition.initialDownloadBytes = 125901
  definition.installStrategy = ReaderSuperResolutionInstallStrategy.ESPCN_ONNX_ZIP
  definition.pipelineVersion =
    'espcn-x2-hailo-onnx-20220802-ncnn-20260526|nnrt-fp16-v1'
  definition.nativeModelKind = ReaderNativeModelKind.LUMINANCE
  definition.tileSize = 128
  definition.prepadding = 4
  definition.threads = 2
  definition.inputName = 'in0'
  definition.outputName = 'out0'
  definition.usageScopeStringKey = 'settings_reader_super_resolution_scope_fast_general'
  definition.performanceStringKey =
    'settings_reader_super_resolution_performance_around_one_second'
  definition.detailsStringKey = 'settings_reader_super_resolution_details_espcn'
  definition.titleStringKey = 'settings_reader_super_resolution_espcn_2x'
  definition.fallbackPriority = 1
  return definition
}

function githubRawUrls(repository: string, revision: string, path: string): string[] {
  return [
    `https://raw.githubusercontent.com/${repository}/${revision}/${path}`,
    `https://github.com/${repository}/raw/${revision}/${path}`,
  ]
}

function waifu2xDefinition(
  id: string,
  directoryName: string,
  releaseBaseName: string,
  sourcePath: string,
  paramBytes: number,
  modelBytes: number,
  paramSha256: string,
  modelSha256: string,
  prepadding: number,
  usageScopeStringKey: string,
  performanceStringKey: string,
  detailsStringKey: string,
): ReaderSuperResolutionModelDefinition {
  const definition: ReaderSuperResolutionModelDefinition =
    new ReaderSuperResolutionModelDefinition()
  definition.id = id
  definition.directoryName = directoryName
  definition.paramFileName = 'noise0_scale2.0x_model.param'
  definition.modelFileName = 'noise0_scale2.0x_model.bin'
  definition.paramBytes = paramBytes
  definition.modelBytes = modelBytes
  definition.paramSha256 = paramSha256
  definition.modelSha256 = modelSha256
  definition.paramUrls = [
    `${MODEL_PACK_RELEASE_BASE}/${releaseBaseName}.param`,
    ...githubRawUrls(
      'nihui/waifu2x-ncnn-vulkan',
      WAIFU2X_REVISION,
      `${sourcePath}/${definition.paramFileName}`,
    ),
  ]
  definition.modelUrls = [
    `${MODEL_PACK_RELEASE_BASE}/${releaseBaseName}.bin`,
    ...githubRawUrls(
      'nihui/waifu2x-ncnn-vulkan',
      WAIFU2X_REVISION,
      `${sourcePath}/${definition.modelFileName}`,
    ),
  ]
  definition.pipelineVersion = `waifu2x-${WAIFU2X_REVISION}-${directoryName}`
  definition.prepadding = prepadding
  definition.usageScopeStringKey = usageScopeStringKey
  definition.performanceStringKey = performanceStringKey
  definition.detailsStringKey = detailsStringKey
  return definition
}

function waifu2xPhotoDefinition(): ReaderSuperResolutionModelDefinition {
  const definition: ReaderSuperResolutionModelDefinition = waifu2xDefinition(
    ReaderSuperResolutionModel.WAIFU2X_PHOTO_NOISE0_2X,
    'waifu2x-photo-noise0-2x-ncnn-v1',
    'waifu2x-photo-noise0-2x',
    'models/models-upconv_7_photo',
    1047,
    1106248,
    '413195ffde05b4d43807792c6c020c916cecdf25dcf002ee83f5e28d5cc246c6',
    'fbfc8d57e4333748c9c6db2ec4d5454c98cd1c6aa53289f2989c3bdb4e84b673',
    7,
    'settings_reader_super_resolution_scope_scans_photos',
    'settings_reader_super_resolution_performance_seconds',
    'settings_reader_super_resolution_details_waifu2x_photo',
  )
  definition.acceleratedModelFileName = 'waifu2x-photo-noise0-x2-156-fp16.ms'
  definition.acceleratedModelBytes = 1110528
  definition.acceleratedModelSha256 =
    'f39e877d84c3555e2150f63098fe0e21c6d426c7e054a5a32f2371d5e5f8e2c9'
  definition.acceleratedModelUrls = [
    `${MODEL_PACK_RELEASE_BASE}/waifu2x-photo-noise0-x2-156-fp16.ms`,
  ]
  definition.initialDownloadBytes = 2217823
  definition.pipelineVersion += '|nnrt-fp16-v1'
  definition.titleStringKey = 'settings_reader_super_resolution_waifu2x_photo_noise0_2x'
  definition.fallbackPriority = 2
  return definition
}

function waifu2xArtDefinition(): ReaderSuperResolutionModelDefinition {
  const definition: ReaderSuperResolutionModelDefinition = waifu2xDefinition(
    ReaderSuperResolutionModel.WAIFU2X_ART_NOISE0_2X,
    'waifu2x-art-noise0-2x-ncnn-v1',
    'waifu2x-art-noise0-2x',
    'models/models-upconv_7_anime_style_art_rgb',
    1047,
    1106248,
    '413195ffde05b4d43807792c6c020c916cecdf25dcf002ee83f5e28d5cc246c6',
    'e1d2c4d91be98e72c0d48d08626cbe7d879aa2b80f740133dcc0d860eabb4189',
    7,
    'settings_reader_super_resolution_scope_comics_illustrations',
    'settings_reader_super_resolution_performance_seconds',
    'settings_reader_super_resolution_details_waifu2x_art',
  )
  definition.acceleratedModelFileName = 'waifu2x-art-noise0-x2-156-fp16.ms'
  definition.acceleratedModelBytes = 1110528
  definition.acceleratedModelSha256 =
    '1ee87330e366afb0ad84752ab7e1acecbbcdbc17ee15ed18e546f336fe85bf52'
  definition.acceleratedModelUrls = [
    `${MODEL_PACK_RELEASE_BASE}/waifu2x-art-noise0-x2-156-fp16.ms`,
  ]
  definition.initialDownloadBytes = 2217823
  definition.pipelineVersion += '|nnrt-fp16-v1'
  definition.titleStringKey = 'settings_reader_super_resolution_waifu2x_art_noise0_2x'
  definition.fallbackPriority = 3
  return definition
}

function waifu2xCunetDefinition(): ReaderSuperResolutionModelDefinition {
  const definition: ReaderSuperResolutionModelDefinition = waifu2xDefinition(
    ReaderSuperResolutionModel.WAIFU2X_CUNET_NOISE0_2X,
    'waifu2x-cunet-noise0-2x-ncnn-v1',
    'waifu2x-cunet-noise0-2x',
    'models/models-cunet',
    7249,
    2776400,
    'ccc3b2f1c9fad829ecdda40cac8dc853fcddf14917170efba888b256fbf9074a',
    '5329a9375c9cfb64a60a2903fd8ae6e2851d9b069556bf025dbab9d0216fb27c',
    18,
    'settings_reader_super_resolution_scope_comics_detail',
    'settings_reader_super_resolution_performance_device_dependent',
    'settings_reader_super_resolution_details_waifu2x_cunet',
  )
  definition.nativeModelKind = ReaderNativeModelKind.WAIFU2X_CUNET
  definition.tileSize = 128
  definition.acceleratedModelFileName = 'waifu2x-cunet-noise0-x2-164-fp16.ms'
  definition.acceleratedModelBytes = 2596352
  definition.acceleratedModelSha256 =
    'b1863d489cd99428bf61f9d9302ef310ba72008d61621726fa480199f1bfc5b1'
  definition.acceleratedModelUrls = [
    `${MODEL_PACK_RELEASE_BASE}/waifu2x-cunet-noise0-x2-164-fp16.ms`,
  ]
  definition.initialDownloadBytes = 5380001
  definition.pipelineVersion += '|nnrt-fp16-self-test-v1'
  definition.userAvailable = false
  definition.legacyAvailableWhenInstalled = true
  definition.titleStringKey = 'settings_reader_super_resolution_waifu2x_cunet_noise0_2x'
  definition.fallbackPriority = 13
  return definition
}

function realCuganDefinition(): ReaderSuperResolutionModelDefinition {
  const definition: ReaderSuperResolutionModelDefinition =
    new ReaderSuperResolutionModelDefinition()
  definition.id = ReaderSuperResolutionModel.REAL_CUGAN_SE_2X_CONSERVATIVE
  definition.directoryName = 'realcugan-se-2x-conservative-ncnn-v1'
  definition.paramFileName = 'up2x-conservative.param'
  definition.modelFileName = 'up2x-conservative.bin'
  definition.paramBytes = 4761
  definition.modelBytes = 2573648
  definition.paramSha256 = '4b3b5c5710ad1d00503c8243417aa75f13fe497723e8b4952e8b1abfc08f9b84'
  definition.modelSha256 = '91c72c136e7ff8556323d4449c5ceeff22d9829bf8463a01137cadb8d59b84a0'
  definition.paramUrls = githubRawUrls(
    'nihui/realcugan-ncnn-vulkan',
    REAL_CUGAN_REVISION,
    `models/models-se/${definition.paramFileName}`,
  )
  definition.modelUrls = githubRawUrls(
    'nihui/realcugan-ncnn-vulkan',
    REAL_CUGAN_REVISION,
    `models/models-se/${definition.modelFileName}`,
  )
  definition.paramUrls.unshift(
    `${MODEL_PACK_RELEASE_BASE}/realcugan-se-2x-conservative.param`,
  )
  definition.modelUrls.unshift(
    `${MODEL_PACK_RELEASE_BASE}/realcugan-se-2x-conservative.bin`,
  )
  definition.acceleratedModelFileName = 'realcugan-se-2x-conservative-164-fp16.ms'
  definition.acceleratedModelBytes = 2595776
  definition.acceleratedModelSha256 =
    'fd4795aa3ce7932049a280907ce4c5c01a99f1584864e8a54d869355fe4f162e'
  definition.acceleratedModelUrls = [
    `${MODEL_PACK_RELEASE_BASE}/realcugan-se-2x-conservative-164-fp16.ms`,
  ]
  definition.initialDownloadBytes = 5174185
  definition.pipelineVersion =
    `realcugan-${REAL_CUGAN_REVISION}-se-2x-conservative-syncgap0|nnrt-fp16-v1`
  definition.nativeModelKind = ReaderNativeModelKind.REAL_CUGAN
  definition.tileSize = 128
  definition.prepadding = 18
  definition.inputName = 'in0'
  definition.outputName = 'out0'
  definition.usageScopeStringKey = 'settings_reader_super_resolution_scope_comics_conservative'
  definition.performanceStringKey = 'settings_reader_super_resolution_performance_seconds'
  definition.detailsStringKey = 'settings_reader_super_resolution_details_realcugan'
  definition.userAvailable = false
  definition.legacyAvailableWhenInstalled = true
  definition.titleStringKey = 'settings_reader_super_resolution_realcugan_se_2x_conservative'
  definition.fallbackPriority = 14
  return definition
}

function realEsrganAnimeDefinition(): ReaderSuperResolutionModelDefinition {
  const definition: ReaderSuperResolutionModelDefinition =
    new ReaderSuperResolutionModelDefinition()
  definition.id = ReaderSuperResolutionModel.REAL_ESRGAN_ANIMEVIDEO_V3_X2
  definition.directoryName = 'realesrgan-animevideov3-2x-ncnn-v1'
  definition.paramFileName = 'realesr-animevideov3-x2.param'
  definition.modelFileName = 'realesr-animevideov3-x2.bin'
  definition.paramBytes = 3173
  definition.modelBytes = 1247368
  definition.paramSha256 = 'b88ff4f00ebf019a7fdac17fdd45a7fd3665d37509efc5baf2e4da2e24420a04'
  definition.modelSha256 = '548a36f9c3f4ab8da56cd3b13badf23968bee207b396dad14d04b830e5f2ab2d'
  // The pair is byte-verified against the official v0.2.5.0 ncnn release archive. This mirror keeps
  // the two files independently downloadable; the immutable hashes remain the trust boundary.
  definition.paramUrls = [
    `${MODEL_PACK_RELEASE_BASE}/${definition.paramFileName}`,
    'https://huggingface.co/datasets/Pratofeitoo/sd-upscalers/resolve/main/' +
      definition.paramFileName,
  ]
  definition.modelUrls = [
    `${MODEL_PACK_RELEASE_BASE}/${definition.modelFileName}`,
    'https://huggingface.co/datasets/Pratofeitoo/sd-upscalers/resolve/main/' +
      definition.modelFileName,
  ]
  definition.pipelineVersion = 'realesrgan-animevideov3-x2-official-v0.2.5.0'
  definition.nativeModelKind = ReaderNativeModelKind.REAL_ESRGAN
  definition.tileSize = 128
  definition.prepadding = 10
  definition.threads = 4
  definition.inputName = 'data'
  definition.outputName = 'output'
  definition.usageScopeStringKey = 'settings_reader_super_resolution_scope_animation_comics'
  definition.performanceStringKey =
    'settings_reader_super_resolution_performance_tens_seconds'
  definition.detailsStringKey = 'settings_reader_super_resolution_details_animevideov3'
  definition.userAvailable = false
  definition.legacyAvailableWhenInstalled = true
  definition.titleStringKey = 'settings_reader_super_resolution_realesrgan_animevideov3_2x'
  definition.fallbackPriority = 12
  return definition
}

function realEsrganPhotoDefinition(): ReaderSuperResolutionModelDefinition {
  const definition: ReaderSuperResolutionModelDefinition =
    new ReaderSuperResolutionModelDefinition()
  definition.id = ReaderSuperResolutionModel.REAL_ESRGAN_X2PLUS
  definition.directoryName = 'realesrgan-x2plus-ncnn-fp32-v1'
  definition.paramFileName = 'realesrgan_x2plus.compat.param'
  definition.modelFileName = 'realesrgan_x2plus.bin'
  definition.paramBytes = 288376
  definition.modelBytes = 66814088
  definition.paramSha256 = 'b17f57a46574e28bbe405ed1d95edc99d6fa2abc777b477a2ba8399ffa3ea4dd'
  definition.modelSha256 = '80154ed738cd609c639fed031e9d2bc5d612f4895b91b73e623e88fa0c19f8b9'
  definition.acceleratedModelFileName = 'realesrgan-x2plus-180-fp16.ms'
  definition.acceleratedModelBytes = 33735064
  definition.acceleratedModelSha256 =
    'b6ee78c1e01d79fa5fb4ccb0b1bca039f804eb9c8f77e6c37b065869eb25866a'
  definition.acceleratedModelUrls = [
    `${MODEL_PACK_RELEASE_BASE}/realesrgan-x2plus-180-fp16.ms`,
  ]
  definition.initialDownloadBytes = 100841392
  definition.installStrategy = ReaderSuperResolutionInstallStrategy.REAL_ESRGAN_X2PLUS_COMPAT
  definition.pipelineVersion = 'realesrgan-x2plus-ncnn-fp32-compat-v1|residual-strength80-v1'
  definition.nativeModelKind = ReaderNativeModelKind.REAL_ESRGAN
  definition.tileSize = 128
  definition.prepadding = 10
  definition.threads = 4
  definition.inputName = 'input'
  definition.outputName = 'output'
  definition.effectStrengthPercent = 80
  definition.usageScopeStringKey = 'settings_reader_super_resolution_scope_photos_textures'
  definition.performanceStringKey =
    'settings_reader_super_resolution_performance_device_dependent'
  definition.detailsStringKey = 'settings_reader_super_resolution_details_realesrgan_x2plus'
  definition.titleStringKey = 'settings_reader_super_resolution_realesrgan_x2plus'
  definition.fallbackPriority = 15
  return definition
}

const READER_COMPARISON_RELEASE = 'https://github.com/erosTeam/NextE-Models/releases/download/model-pack-v1.1.9'

class ReaderAssetDigest {
  readonly bytes: number
  readonly sha256: string

  constructor(bytes: number, sha256: string) {
    this.bytes = bytes
    this.sha256 = sha256
  }
}

function readerComparisonDefinition(
  id: ReaderSuperResolutionModel, kind: ReaderNativeModelKind, details: string,
  title: string, fallbackPriority: number,
  accelerator: ReaderAssetDigest, param?: ReaderAssetDigest, weights?: ReaderAssetDigest,
): ReaderSuperResolutionModelDefinition {
  const d = new ReaderSuperResolutionModelDefinition()
  d.id = id
  d.title = title
  d.fallbackPriority = fallbackPriority
  d.directoryName = id + '-v1'
  d.pipelineVersion = id + '|' + accelerator.sha256
  d.nativeModelKind = kind
  d.acceleratedModelFileName = id + '.ms'
  d.acceleratedModelBytes = accelerator.bytes
  d.acceleratedModelSha256 = accelerator.sha256
  d.acceleratedModelUrls = [READER_COMPARISON_RELEASE + '/' + d.acceleratedModelFileName]
  d.usageScopeStringKey = 'settings_reader_super_resolution_scope_comics_detail'
  d.performanceStringKey = 'settings_reader_super_resolution_comparison_2x'
  d.detailsStringKey = 'settings_reader_super_resolution_comparison_' + details
  if (param === undefined || weights === undefined) {
    // Both distilled models use a 176 x 240 valid tile and the same weights across each page.
    d.installStrategy = ReaderSuperResolutionInstallStrategy.NNRT_ONLY
    return d
  }
  d.paramFileName = id + '.param'
  d.modelFileName = id + '.bin'
  d.paramBytes = param.bytes
  d.paramSha256 = param.sha256
  d.modelBytes = weights.bytes
  d.modelSha256 = weights.sha256
  d.paramUrls = [READER_COMPARISON_RELEASE + '/' + d.paramFileName]
  d.modelUrls = [READER_COMPARISON_RELEASE + '/' + d.modelFileName]
  if (kind !== ReaderNativeModelKind.WAIFU2X) d.prepadding = 18
  if (kind === ReaderNativeModelKind.REAL_CUGAN) {
    d.inputName = 'in0'
    d.outputName = 'out0'
  }
  return d
}

// All model lists preserve this order and filter it for availability at each entry point.
const MODEL_DEFINITIONS: ReaderSuperResolutionModelDefinition[] = [
  systemDefinition(),
  waifu2xPhotoDefinition(),
  waifu2xArtDefinition(),
  readerComparisonDefinition(ReaderSuperResolutionModel.WAIFU2X_FAST_NOISE2, ReaderNativeModelKind.WAIFU2X, 'fast',
    'waifu2x Fast (upconv7) 2×', 5,
    new ReaderAssetDigest(1110528, '08b000825a6fd2184f7ea728651d74bb3c0ef33fed9335760a2e5ad0a32d043c'),
    new ReaderAssetDigest(1047, '413195ffde05b4d43807792c6c020c916cecdf25dcf002ee83f5e28d5cc246c6'),
    new ReaderAssetDigest(1106248, '435f9082425c4520d3586757411ac409b1d67e428ed37ec571feb06f823e245e'),
  ),
  readerComparisonDefinition(ReaderSuperResolutionModel.WAIFU2X_CUNET_NOISE2, ReaderNativeModelKind.WAIFU2X_CUNET_NOISE2, 'cunet2',
    'waifu2x CUNet (noise2) 2×', 6,
    new ReaderAssetDigest(2595776, '1a65b10e6d493bc5842d36cfc2e8505d5eb0ffa7e3ff3d8de80f36fbf8c39e36'),
    new ReaderAssetDigest(7249, 'ccc3b2f1c9fad829ecdda40cac8dc853fcddf14917170efba888b256fbf9074a'),
    new ReaderAssetDigest(2776400, '5c836e6ae022636cdd5590fbb66dbca2a5fc20bbf8e628884c3612ef72d51858'),
  ),
  waifu2xCunetDefinition(),
  quickSrNetMediumDefinition(),
  readerComparisonDefinition(ReaderSuperResolutionModel.REAL_CUGAN_SE, ReaderNativeModelKind.REAL_CUGAN, 'cugan_se',
    'Real-CUGAN SE 2×', 7,
    new ReaderAssetDigest(2595776, '773f1885ff59d3b17ce0fd3220136fe541dd79285731f257f6ac914f02487659'),
    new ReaderAssetDigest(4761, '4b3b5c5710ad1d00503c8243417aa75f13fe497723e8b4952e8b1abfc08f9b84'),
    new ReaderAssetDigest(2573648, '7f135a712830b16678cb8247b9517308c5f3858fca9b10e1c3ad5ef6e261de0c'),
  ),
  readerComparisonDefinition(ReaderSuperResolutionModel.REAL_CUGAN_PRO, ReaderNativeModelKind.REAL_CUGAN, 'cugan_pro',
    'Real-CUGAN Pro 2×', 8,
    new ReaderAssetDigest(2595776, 'fe8dcdcae367237ec410831ef852eb6715c8b48a25b7dcca79090889c6134cd5'),
    new ReaderAssetDigest(4765, '0ce323af8f840a68f7d43df195cb413184583f8ee3c43a3c1fdcb1c7b7f56821'),
    new ReaderAssetDigest(2573648, 'd99abb3266d08b04aadd6008b8855eee06b78055f202c7b93fbf34ab8365cbc9'),
  ),
  readerComparisonDefinition(ReaderSuperResolutionModel.REAL_CUGAN_NOSE, ReaderNativeModelKind.REAL_CUGAN, 'cugan_nose',
    'Real-CUGAN Nose 2×', 9,
    new ReaderAssetDigest(2595776, '27179e6ed81767161acf14edf85ba64f055a078f240419c63be7a90b43402154'),
    new ReaderAssetDigest(3309, 'c370b70321d45301b9c682121130ad167b3dd1bc8e122c1d77c7ac44f1943708'),
    new ReaderAssetDigest(2551408, '2b6f4db8fdc04336ac68ba954b4cd3b280beb5e7b6b0bcd97f769accc512cf4a'),
  ),
  realCuganDefinition(),
  realEsrganPhotoDefinition(),
  realEsrganAnimeDefinition(),
  readerComparisonDefinition(ReaderSuperResolutionModel.MANGAJANAI_12, ReaderNativeModelKind.MANGAJANAI_12, 'mangajanai12',
    'MangaJaNai 12 RRDB 2×', 10,
    new ReaderAssetDigest(17826248, '8f8f1e239e796f88096cbd03bae1aa530aeac644c29228013da6e76a30600950'),
  ),
  readerComparisonDefinition(ReaderSuperResolutionModel.MANGAJANAI_8, ReaderNativeModelKind.MANGAJANAI_12, 'mangajanai8',
    'MangaJaNai 8 RRDB 2×', 11,
    new ReaderAssetDigest(33735064, '05e71dcc82a2523c6789c0c4ab5c2fca3e5b286da939b5815e6420fdfc077971'),
  ),
  espcnDefinition(),
]

export class ReaderSuperResolutionModelRegistry {
  static all(): ReaderSuperResolutionModelDefinition[] {
    return MODEL_DEFINITIONS.slice()
  }

  static preferredInstalled(ids: string[], fallback: string = ReaderSuperResolutionModel.NONE): string {
    let preferred: ReaderSuperResolutionModelDefinition | null = null
    for (const definition of MODEL_DEFINITIONS) {
      if (ids.includes(definition.id) && (preferred === null || definition.fallbackPriority < preferred.fallbackPriority)) {
        preferred = definition
      }
    }
    return preferred?.id ?? fallback
  }

  static userAvailable(): ReaderSuperResolutionModelDefinition[] {
    return MODEL_DEFINITIONS.filter((definition: ReaderSuperResolutionModelDefinition): boolean => definition.userAvailable)
  }

  static find(model: string): ReaderSuperResolutionModelDefinition | null {
    for (let i: number = 0; i < MODEL_DEFINITIONS.length; i++) {
      if (MODEL_DEFINITIONS[i].id === model) {
        return MODEL_DEFINITIONS[i]
      }
    }
    return null
  }
}
