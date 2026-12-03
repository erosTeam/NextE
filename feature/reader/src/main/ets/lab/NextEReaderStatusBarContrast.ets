import { image } from '@kit.ImageKit'

const QUIET_PERIOD_MS = 180
const SAMPLE_WIDTH_PX = 96
// Black and white have equal WCAG contrast at luminance 0.179. Leave a
// margin on each side so small changes around that point retain the color.
const LIGHT_ICON_THRESHOLD = 0.14
const DARK_ICON_THRESHOLD = 0.22

function linearChannel(value: number): number {
  const srgb = value / 255
  return srgb <= 0.04045 ? srgb / 12.92 : Math.pow((srgb + 0.055) / 1.055, 2.4)
}

export class NextEReaderStatusBarContrast {
  private timer: number = -1
  private revision: number = 0
  private lastChange: number = 0
  private running: boolean = false
  private pending: boolean = false

  request(sample: (current: () => boolean) => Promise<void>): void {
    this.revision++
    this.lastChange = Date.now()
    this.pending = true
    this.schedule(sample)
  }

  cancel(): void {
    this.revision++
    this.pending = false
    if (this.timer >= 0) clearTimeout(this.timer)
    this.timer = -1
  }

  private schedule(sample: (current: () => boolean) => Promise<void>): void {
    if (!this.pending || this.timer >= 0 || this.running) return
    const wait = Math.max(0, this.lastChange + QUIET_PERIOD_MS - Date.now())
    this.timer = setTimeout((): void => {
      this.timer = -1
      if (Date.now() - this.lastChange < QUIET_PERIOD_MS) {
        this.schedule(sample)
        return
      }
      this.pending = false
      this.running = true
      const revision = this.revision
      void sample((): boolean => this.revision === revision).finally((): void => {
        this.running = false
        this.schedule(sample)
      })
    }, wait)
  }
}

/** Sample the composed reader rather than decoding an extra copy of a comic.
 * The component snapshot excludes system windows and the status glyphs.
 */
export async function sampleReaderStatusBarLightIcons(context: UIContext, surfaceId: string, topInset: number,
  lightIcons: boolean): Promise<boolean> {
  let pixels: image.PixelMap | undefined
  try {
    const surface = context.getComponentUtils().getRectangleById(surfaceId)
    // SnapshotRegion is local to the component in pixels. Intersect with
    // the top window band in case the Reader starts below the native bar.
    const right = Math.floor(surface.size.width)
    const top = Math.max(0, Math.ceil(-surface.windowOffset.y))
    const bottom = Math.floor(Math.min(surface.size.height, context.vp2px(topInset) - surface.windowOffset.y))
    if (right <= 0 || bottom <= top) return lightIcons
    pixels = await context.getComponentSnapshot().get(surfaceId, {
      region: { left: 0, right, top, bottom },
      scale: Math.min(1, SAMPLE_WIDTH_PX / right),
    })
    const info = pixels.getImageInfoSync()
    const bgra = info.pixelFormat === image.PixelMapFormat.BGRA_8888
    if (!bgra && info.pixelFormat !== image.PixelMapFormat.RGBA_8888) return lightIcons
    const bytes = new ArrayBuffer(pixels.getPixelBytesNumber())
    await pixels.readPixelsToBuffer(bytes)
    const data = new Uint8Array(bytes)
    const width = info.size.width
    // Read the two outer thirds, where the clock and system icons are drawn.
    // The middle is usually empty or occupied by the camera/smart capsule.
    const sideWidth = Math.max(1, Math.floor(width / 3))
    let sum = 0
    let count = 0
    for (let y = 0; y < info.size.height; y++) {
      for (let x = 0; x < width; x++) {
        if (x >= sideWidth && x < width - sideWidth) continue
        const offset = (y * width + x) * 4
        if (data[offset + 3] !== 255) continue
        sum += linearChannel(data[offset + (bgra ? 2 : 0)]) * 0.2126 +
          linearChannel(data[offset + 1]) * 0.7152 + linearChannel(data[offset + (bgra ? 0 : 2)]) * 0.0722
        count++
      }
    }
    if (count === 0) return lightIcons
    const luminance = sum / count
    return lightIcons ? luminance < DARK_ICON_THRESHOLD : luminance <= LIGHT_ICON_THRESHOLD
  } catch (_) {
    // A window with no readable top band retains the current status-bar style.
    return lightIcons
  } finally {
    await pixels?.release().catch((): void => {})
  }
}
