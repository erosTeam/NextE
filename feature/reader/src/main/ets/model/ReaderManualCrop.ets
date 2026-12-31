import { ReaderImageCropBounds } from '@reader-kit/core'

export class NextEReaderCropPreview {
  readonly uri: string
  readonly pageKey: string
  readonly width: number
  readonly height: number
  readonly release: () => void
  constructor(uri: string, pageKey: string, width: number, height: number, release: () => void) {
    this.release = release
    this.uri = uri
    this.pageKey = pageKey
    this.width = width
    this.height = height
  }
}

// The gallery template is a geometric guard, not a detector for artwork or covers.
export function readerCropMatchesPageShape(referenceRatio: number, ratio: number): boolean {
  return Number.isFinite(ratio) && ratio > 0 && referenceRatio > 0 &&
    Math.abs(Math.log(ratio / referenceRatio)) <= Math.log(1.12)
}

export class NextEReaderCropRule {
  readonly bounds: ReaderImageCropBounds
  readonly pageRatio: number
  constructor(bounds: ReaderImageCropBounds, pageRatio: number) {
    this.bounds = bounds
    this.pageRatio = pageRatio
  }

  sameBounds(bounds: ReaderImageCropBounds): boolean {
    return this.bounds.left === bounds.left && this.bounds.top === bounds.top &&
      this.bounds.right === bounds.right && this.bounds.bottom === bounds.bottom
  }

  static from(value: NextEReaderCropRule | null | undefined): NextEReaderCropRule | undefined {
    if (value === null || value === undefined || !Number.isFinite(value.pageRatio) || value.pageRatio <= 0) return undefined
    const bounds = value.bounds
    if (bounds === null || bounds === undefined ||
      [bounds.left, bounds.top, bounds.right, bounds.bottom].some((edge: number): boolean =>
        !Number.isFinite(edge) || edge < 0 || edge > 0.49) ||
      bounds.left + bounds.right > 0.75 || bounds.top + bounds.bottom > 0.75) return undefined
    return new NextEReaderCropRule(new ReaderImageCropBounds(bounds.left, bounds.top, bounds.right, bounds.bottom), value.pageRatio)
  }
}

class NextEReaderGalleryCrop {
  template: NextEReaderCropRule | undefined = undefined
  pages: Map<string, NextEReaderCropRule> = new Map()
}

interface CropPageRecord {
  id: string
  rule: NextEReaderCropRule
}

export interface CropGalleryRecord {
  id: string
  template?: NextEReaderCropRule
  pages: CropPageRecord[]
}

export class NextEReaderCropEdits {
  templateChanged: boolean = false
  template: NextEReaderCropRule | undefined = undefined
  // A null value removes that page's override and restores normal inheritance.
  pages: Map<string, NextEReaderCropRule | null> = new Map()

  changed(): boolean { return this.templateChanged || this.pages.size > 0 }

  copy(): NextEReaderCropEdits {
    const result = new NextEReaderCropEdits()
    result.templateChanged = this.templateChanged
    result.template = this.template
    result.pages = new Map(this.pages)
    return result
  }
}

/** One work owns the persisted gallery templates and explicit source-page overrides. */
export class NextEReaderManualCrop {
  private galleries: Map<string, NextEReaderGalleryCrop> = new Map()

  static parse(value: string | undefined): NextEReaderManualCrop {
    const result = new NextEReaderManualCrop()
    if (value === undefined) return result
    try {
      const records = JSON.parse(value) as CropGalleryRecord[]
      if (!Array.isArray(records)) return result
      for (const record of records) {
        if (record === null || typeof record.id !== 'string' || record.id.length === 0 || !Array.isArray(record.pages)) continue
        const gallery = new NextEReaderGalleryCrop()
        gallery.template = NextEReaderCropRule.from(record.template)
        for (const page of record.pages) {
          if (page === null || typeof page.id !== 'string' || page.id.length === 0) continue
          const rule = NextEReaderCropRule.from(page.rule)
          if (rule !== undefined && (rule.bounds.applied() || gallery.template !== undefined)) gallery.pages.set(page.id, rule)
        }
        if (gallery.template !== undefined || gallery.pages.size > 0) result.galleries.set(record.id, gallery)
      }
    } catch (_error) {
      // An unreadable custom crop must not prevent the work from opening.
    }
    return result
  }

  serializePreference(): string | undefined {
    if (this.galleries.size === 0) return undefined
    const records: CropGalleryRecord[] = []
    this.galleries.forEach((gallery: NextEReaderGalleryCrop, id: string): void => {
      const pages: CropPageRecord[] = []
      gallery.pages.forEach((rule: NextEReaderCropRule, pageId: string): void => { pages.push({ id: pageId, rule }) })
      records.push({ id, template: gallery.template, pages })
    })
    return JSON.stringify(records)
  }

  hasRules(gallery: string): boolean { return this.galleries.has(gallery) }

  hasAnyRules(): boolean { return this.galleries.size > 0 }

  pageRule(gallery: string, page: string): NextEReaderCropRule | undefined { return this.galleries.get(gallery)?.pages.get(page) }

  template(gallery: string): NextEReaderCropRule | undefined { return this.galleries.get(gallery)?.template }

  rule(gallery: string, page: string): NextEReaderCropRule | undefined {
    return this.pageRule(gallery, page) ?? this.template(gallery)
  }

  apply(galleryId: string, edits: NextEReaderCropEdits): void {
    const gallery = this.galleries.get(galleryId) ?? new NextEReaderGalleryCrop()
    if (edits.templateChanged) gallery.template = edits.template
    edits.pages.forEach((rule: NextEReaderCropRule | null, page: string): void => {
      if (rule === null) gallery.pages.delete(page)
      else gallery.pages.set(page, rule)
    })
    if (gallery.template === undefined) {
      gallery.pages.forEach((value: NextEReaderCropRule, pageKey: string): void => {
        if (!value.bounds.applied()) gallery.pages.delete(pageKey)
      })
    }
    if (gallery.template === undefined && gallery.pages.size === 0) this.galleries.delete(galleryId)
    else this.galleries.set(galleryId, gallery)
  }
}
