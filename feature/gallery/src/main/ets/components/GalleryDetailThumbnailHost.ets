import { AttributeUpdater, BuilderNode, NodeContent, UIContext } from '@kit.ArkUI'
import { EhGalleryImage, PreviewThumbTile } from 'shared'

export interface GalleryDetailTileInput {
  image: EhGalleryImage
  explicitWidth: number
  sourceId: string
  reloadToken: number
  loadDuringDetailPush: boolean
  imageMotion: AttributeUpdater<CommonAttribute>
  labelMotion: AttributeUpdater<CommonAttribute>
  radiusMotion: AttributeUpdater<CommonAttribute>
  onTap: () => void
}

@Builder
export function GalleryDetailTile(input: GalleryDetailTileInput) {
  PreviewThumbTile({
    image: input.image,
    explicitWidth: input.explicitWidth,
    transitionSourceId: input.sourceId,
    reloadToken: input.reloadToken,
    loadDuringDetailPush: input.loadDuringDetailPush,
    imageScaleMotion: input.imageMotion,
    labelShiftMotion: input.labelMotion,
    radiusMotion: input.radiusMotion,
    onTap: input.onTap,
  })
}

@Builder
function retainedDetailTile(input: GalleryDetailTileInput) {
  Stack({ alignContent: Alignment.TopStart }) {
    GalleryDetailTile(input)
  }
}

class MountedDetailTile {
  readonly content: NodeContent = new NodeContent()
  private readonly node: BuilderNode<[GalleryDetailTileInput]>

  constructor(ui: UIContext, input: GalleryDetailTileInput) {
    this.node = new BuilderNode<[GalleryDetailTileInput]>(ui)
    this.node.build(wrapBuilder(retainedDetailTile), input, { nestingBuilderSupported: true })
    const frame = this.node.getFrameNode()
    if (frame) this.content.addFrameNode(frame)
  }

  update(input: GalleryDetailTileInput): void {
    this.node.update(input)
  }

  dispose(): void {
    const frame = this.node.getFrameNode()
    if (frame) this.content.removeFrameNode(frame)
    this.node.dispose()
  }
}

// The narrow preview and right-hand Scroll show the same first batch. Keep its
// live tiles across the slot change so the new pane never rebuilds them as loaders.
// Later pages belong to the windowed wide grid and are still recycled normally.
export class GalleryDetailThumbnailHost {
  private readonly contents: Map<number, MountedDetailTile> = new Map()
  private pages: Set<number> = new Set()

  retain(images: EhGalleryImage[]): void {
    this.pages = new Set(images.map((image: EhGalleryImage): number => image.page))
    this.contents.forEach((content: MountedDetailTile, page: number): void => {
      if (!this.pages.has(page)) {
        content.dispose()
        this.contents.delete(page)
      }
    })
  }

  contains(page: number): boolean {
    return this.pages.has(page)
  }

  acquire(ui: UIContext, input: GalleryDetailTileInput): MountedDetailTile {
    const previous = this.contents.get(input.image.page)
    if (previous) {
      previous.update(input)
      return previous
    }
    const content = new MountedDetailTile(ui, input)
    this.contents.set(input.image.page, content)
    return content
  }
}

@ComponentV2
export struct GalleryDetailThumbnailTile {
  @Require @Param input: GalleryDetailTileInput
  @Require @Param host: GalleryDetailThumbnailHost
  @Local private tile: MountedDetailTile | undefined = undefined

  aboutToAppear(): void {
    this.tile = this.host.acquire(this.getUIContext(), this.input)
  }

  @Monitor('input')
  private updateContent(): void {
    this.tile?.update(this.input)
  }

  build() {
    if (this.tile) {
      ContentSlot(this.tile.content)
    }
  }
}
