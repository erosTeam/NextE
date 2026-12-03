import { ReaderDisplayPolicy, ReaderPage, ReaderPagedFrame, readerPagedFrameAspectRatio,
  readerPolicyRotatesPage } from '@reader-kit/core'

/** The automatic input scale follows the unzoomed reading surface in physical pixels. */
export class NextEReaderSuperResolutionViewport {
  readonly width: number
  readonly height: number
  readonly policy: ReaderDisplayPolicy

  constructor(width: number, height: number, policy: ReaderDisplayPolicy) {
    this.width = width
    this.height = height
    this.policy = policy
  }

  identity(): string {
    return [this.width, this.height, this.policy.layout, this.policy.continuousAxis, this.policy.spreadLayout,
      this.policy.firstPageAlone, this.policy.splitWidePages, this.policy.rotateWidePages].join('-')
  }

  targetWidth(page: ReaderPage, frames: ReaderPagedFrame[]): number {
    if (this.width <= 0 || this.height <= 0) return 0
    const frame = frames.find((entry: ReaderPagedFrame): boolean =>
      entry.part.sourceIndex === page.sourceIndex && entry.part.unit.equals(page.unit))
    const region = frame?.crop.region(frame.part)
    const fractionW = region?.width ?? 1
    const fractionH = region?.height ?? 1
    const rotated = readerPolicyRotatesPage(this.policy, page) && (frame?.part.fragment ?? 'whole') === 'whole'
    const displayScale = rotated && page.width > 0 && page.height > 0 ?
      page.width / (page.height * fractionH) : 1 / fractionW
    const ratio = page.width > 0 && page.height > 0 ? (rotated ?
      page.height * fractionH / (page.width * fractionW) : page.width * fractionW / (page.height * fractionH)) : 0
    let available = this.width
    if (this.policy.layout === 'continuous') {
      if (this.policy.continuousAxis === 'horizontal' && ratio > 0) available = this.height * ratio
    } else {
      if (this.policy.layout === 'spread' && frame !== undefined && frames.length === 2) {
        const ratios = frames.map((part: ReaderPagedFrame): number => readerPagedFrameAspectRatio(part, this.policy))
        if (this.policy.spreadLayout === 'split' || ratios.some((value: number): boolean => value <= 0)) {
          available = this.width / 2
        } else {
          available = this.width * ratios[frames.indexOf(frame)] / (ratios[0] + ratios[1])
        }
      }
      if (ratio > 0) available = Math.min(available, this.height * ratio)
    }
    // Outside the loaded spread window reserve room for a whole page. Zoom still uses the generated file.
    return Math.max(1, Math.ceil(available * displayScale))
  }
}
