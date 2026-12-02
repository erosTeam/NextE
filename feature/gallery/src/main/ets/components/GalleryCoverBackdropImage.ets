import { common } from '@kit.AbilityKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { effectKit } from '@kit.ArkGraphics2D'
import { image } from '@kit.ImageKit'
import { DiagnosticLogger, EhImageKnifeImage, EH_IMAGE_PRIORITY_LOW, ImageKnifeProRuntime } from 'shared'

// The blur is specified in display vp. Like Koma's detail backdrop, prepare it in
// image pixels before Cover fitting and move the resulting bitmap with the page.
const BACKDROP_BLUR_VP: number = 12
const MAX_CACHE_ENTRIES: number = 6
const MAX_CACHE_BYTES: number = 12 * 1024 * 1024

class BackdropEntry {
  users: number = 0
  bytes: number = 0
  bitmap?: image.PixelMap
  ready: Promise<image.PixelMap | undefined>

  constructor(ready: Promise<image.PixelMap | undefined>) {
    this.ready = ready
  }
}

const backdrops: Map<string, BackdropEntry> = new Map()

function trimBackdropCache(): void {
  let bytes: number = 0
  backdrops.forEach((entry: BackdropEntry) => { bytes += entry.bytes })
  for (const key of backdrops.keys()) {
    if (backdrops.size <= MAX_CACHE_ENTRIES && bytes <= MAX_CACHE_BYTES) return
    const entry: BackdropEntry | undefined = backdrops.get(key)
    if (entry?.bitmap !== undefined && entry.users === 0) {
      backdrops.delete(key)
      bytes -= entry.bytes
      void entry.bitmap.release().catch(() => {})
    }
  }
}

async function prepareBackdrop(context: common.UIAbilityContext, url: string,
  width: number, height: number, blur: number): Promise<image.PixelMap | undefined> {
  let source: image.ImageSource | undefined
  let input: image.PixelMap | undefined
  let stage: string = 'cover_file'
  try {
    const path: string = await ImageKnifeProRuntime.coverFile(context, url)
    if (path.length === 0) {
      DiagnosticLogger.warn('gallery', 'detail_backdrop_fallback', 'stage=cover_file')
      return undefined
    }
    stage = 'image_info'
    source = image.createImageSource(path)
    const info: image.ImageInfo = await source.getImageInfo()
    if ((info.mimeType === 'image/gif' || info.mimeType === 'image/webp' || info.mimeType === 'image/apng') &&
      await source.getFrameCount().catch((): number => 1) > 1) return undefined
    const size: image.Size = info.size
    if (size.width <= 0 || size.height <= 0) return undefined
    const edge: number = Math.max(320, Math.min(1600, Math.ceil(Math.max(width / 0.68, height) / 128) * 128))
    const factor: number = Math.min(1, edge / Math.max(size.width, size.height))
    stage = 'decode'
    input = await source.createPixelMap({
      desiredSize: {
        width: Math.max(1, Math.round(size.width * factor)),
        height: Math.max(1, Math.round(size.height * factor)),
      },
      desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
    })
    const decoded: image.Size = input.getImageInfoSync().size
    const coverScale: number = Math.max(width / decoded.width, height / decoded.height)
    const radius: number = blur / coverScale
    stage = 'effect'
    const result: image.PixelMap = await effectKit.createEffect(input).blur(radius).getEffectPixelMap(true)
    if (result === input) input = undefined
    DiagnosticLogger.info('gallery', 'detail_backdrop_prepared',
      `width=${decoded.width} height=${decoded.height} radiusPx=${radius.toFixed(2)}`)
    return result
  } catch (error) {
    DiagnosticLogger.warn('gallery', 'detail_backdrop_fallback', `stage=${stage} code=${(error as BusinessError).code}`)
    return undefined
  } finally {
    await input?.release().catch(() => {})
    await source?.release().catch(() => {})
  }
}

function acquireBackdrop(context: common.UIAbilityContext, url: string,
  width: number, height: number, blur: number): BackdropEntry {
  const key: string = `${url}|${width}x${height}|${blur}`
  const cached: BackdropEntry | undefined = backdrops.get(key)
  if (cached !== undefined) {
    cached.users += 1
    backdrops.delete(key)
    backdrops.set(key, cached)
    return cached
  }

  const entry = new BackdropEntry(prepareBackdrop(context, url, width, height, blur))
  entry.users = 1
  backdrops.set(key, entry)
  void entry.ready.then((bitmap: image.PixelMap | undefined) => {
    if (bitmap === undefined) {
      backdrops.delete(key)
      return
    }
    entry.bitmap = bitmap
    entry.bytes = bitmap.getPixelBytesNumber()
    trimBackdropCache()
  })
  return entry
}

@ComponentV2
export struct GalleryCoverBackdropImage {
  @Require @Param url: string
  @Local private viewportWidth: number = 0
  @Local private viewportHeight: number = 0
  @Local private bitmap?: image.PixelMap
  @Local private useLiveBlur: boolean = false
  private entry?: BackdropEntry

  aboutToDisappear(): void {
    this.releaseBackdrop()
  }

  @Monitor('url', 'viewportWidth', 'viewportHeight')
  private updateBackdrop(): void {
    this.bitmap = undefined
    this.useLiveBlur = false
    this.releaseBackdrop()
    if (this.viewportWidth <= 0 || this.viewportHeight <= 0 || this.url.length === 0) return
    const ui: UIContext = this.getUIContext()
    const context: common.UIAbilityContext = ui.getHostContext() as common.UIAbilityContext
    const entry: BackdropEntry = acquireBackdrop(context, this.url, Math.round(ui.vp2px(this.viewportWidth)),
      Math.round(ui.vp2px(this.viewportHeight)), Math.round(ui.vp2px(BACKDROP_BLUR_VP)))
    this.entry = entry
    if (entry.bitmap !== undefined) {
      this.bitmap = entry.bitmap
      return
    }
    void entry.ready.then((bitmap: image.PixelMap | undefined) => {
      if (this.entry !== entry) return
      this.bitmap = bitmap
      this.useLiveBlur = bitmap === undefined
    })
  }

  private releaseBackdrop(): void {
    if (this.entry === undefined) return
    this.entry.users -= 1
    this.entry = undefined
    trimBackdropCache()
  }

  build() {
    Stack() {
      if (this.bitmap !== undefined) {
        Image(this.bitmap)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .interpolation(ImageInterpolation.Medium)
      } else if (this.useLiveBlur) {
        Column() {
          EhImageKnifeImage({ src: this.url, priority: EH_IMAGE_PRIORITY_LOW })
        }
        .width('100%')
        .height('100%')
        .blur(BACKDROP_BLUR_VP)
      }
    }
    .width('100%')
    .height('100%')
    .onSizeChange((_oldSize: SizeOptions, size: SizeOptions) => {
      this.viewportWidth = Number(size.width)
      this.viewportHeight = Number(size.height)
    })
  }
}
