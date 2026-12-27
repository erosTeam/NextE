export interface DetailThumbnailReadingPoint {
  page: number
  rowFraction: number
  viewportFraction: number
}

export interface DetailCompactThumbnailLayout {
  viewportWidth: number
  gridWidth: number
  gridOrigin: number
  topInset: number
}

// The compact peek and the right-hand Scroll have independent scroll origins.
// Transfer the reading point when the measured detail width changes their owner.
export class DetailThumbnailHandoff {
  read: (() => DetailThumbnailReadingPoint | undefined) | undefined = undefined
  pending: DetailThumbnailReadingPoint | undefined = undefined
  widePoint: DetailThumbnailReadingPoint | undefined = undefined
  targetWide: boolean = false
  // Captured only from the live, fully measured compact grid.
  compactLayout: DetailCompactThumbnailLayout | undefined = undefined
  compactPrepared: boolean = false
  private compactRevision: number = -1
  private observedRevision: number = -1
  private compactPoint: DetailThumbnailReadingPoint | undefined = undefined

  recordCompactScroll(revision: number): void {
    if (!this.read || revision <= this.observedRevision) return
    this.compactPoint = this.read()
    this.observedRevision = revision
  }

  switchPane(wide: boolean, revision: number): void {
    this.targetWide = wide
    const point = wide && this.observedRevision === revision ? this.compactPoint : this.read?.()
    this.pending = wide && this.compactRevision === revision ? this.widePoint ?? point : point
    if (!wide) {
      this.widePoint = point
      this.compactRevision = revision
    }
    this.read = undefined
  }
}
