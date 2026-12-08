import { ReaderPaperTexturePreset } from './ReaderDisplaySettings'

export interface ReaderPaperTextureOption {
  preset: ReaderPaperTexturePreset
  label: string
  preview: Resource
  texture?: Resource
  tone?: number[]
}

// Both settings entry points and the reader resolve the same bundled presets.
// Each swatch combines this paper tone and its fibers at the default strength.
export const READER_PAPER_TEXTURES: ReaderPaperTextureOption[] = [
  { preset: ReaderPaperTexturePreset.Off, label: 'common_off', preview: $r('app.media.reader_paper_preview_off') },
  { preset: ReaderPaperTexturePreset.Fine, label: 'reader_display_paper_fine', preview: $r('app.media.reader_paper_preview_fine'),
    texture: $r('app.media.reader_paper_tile_fine'), tone: [253, 243, 223] },
  { preset: ReaderPaperTexturePreset.Fiber, label: 'reader_display_paper_fiber', preview: $r('app.media.reader_paper_preview_fiber'),
    texture: $r('app.media.reader_paper_tile_fiber'), tone: [250, 230, 203] },
  { preset: ReaderPaperTexturePreset.Newsprint, label: 'reader_display_paper_newsprint', preview: $r('app.media.reader_paper_preview_newsprint'),
    texture: $r('app.media.reader_paper_tile_newsprint'), tone: [233, 223, 198] },
  { preset: ReaderPaperTexturePreset.Cotton, label: 'reader_display_paper_cotton', preview: $r('app.media.reader_paper_preview_cotton'),
    texture: $r('app.media.reader_paper_tile_cotton'), tone: [255, 253, 248] },
  { preset: ReaderPaperTexturePreset.Bamboo, label: 'reader_display_paper_bamboo', preview: $r('app.media.reader_paper_preview_bamboo'),
    texture: $r('app.media.reader_paper_tile_bamboo'), tone: [243, 245, 220] },
  { preset: ReaderPaperTexturePreset.Aged, label: 'reader_display_paper_aged', preview: $r('app.media.reader_paper_preview_aged'),
    texture: $r('app.media.reader_paper_tile_aged'), tone: [237, 198, 157] },
]
