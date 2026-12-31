import { image } from '@kit.ImageKit'
import { ReaderPage } from '@reader-kit/core'
import { NextEReaderCropRule, readerCropMatchesPageShape } from '../model/ReaderManualCrop'

import { ReaderImageCropBounds, ReaderImageCropSource } from '@reader-kit/core'
import { DiagnosticLogger, ReaderPageCropBounds, ReaderPageCropService } from 'shared'

export class NextEReaderCropPolicy {
  strength: () => string = (): string => ''
  manual: (page: ReaderPage) => NextEReaderCropRule | undefined = () => undefined
  automatic: () => boolean = (): boolean => true
}

/** NextE owns detector policy; reader-kit consumes only normalized crop bounds. */
export class NextEReaderCropSource implements ReaderImageCropSource {
  private static sequence: number = 0
  private path: string
  private identity: string
  private policy: NextEReaderCropPolicy
  private page: ReaderPage

  constructor(path: string, identityPrefix: string, policy: NextEReaderCropPolicy, page: ReaderPage) {
    this.path = path
    this.identity = `${identityPrefix}:${++NextEReaderCropSource.sequence}`
    this.policy = policy
    this.page = page
  }

  async read(): Promise<ReaderImageCropBounds> {
    const rule = this.policy.manual(this.page)
    if (rule !== undefined) {
      if (!rule.bounds.applied()) return new ReaderImageCropBounds()
      let source: image.ImageSource | undefined = undefined
      try {
        source = image.createImageSource(this.path)
        const size = (await source.getImageInfo()).size
        return readerCropMatchesPageShape(rule.pageRatio, size.width / size.height)
          ? rule.bounds.copy() : new ReaderImageCropBounds()
      } catch (_error) {
        return new ReaderImageCropBounds()
      } finally {
        await source?.release().catch((): void => {})
      }
    }
    if (!this.policy.automatic()) return new ReaderImageCropBounds()
    const strength = this.policy.strength()
    DiagnosticLogger.info('reader-crop', 'shared_detect', `identity=${this.identity} strength=${strength}`)
    const bounds: ReaderPageCropBounds = await ReaderPageCropService.detectFile(this.path, strength)
    return new ReaderImageCropBounds(bounds.left, bounds.top, bounds.right, bounds.bottom)
  }
}
