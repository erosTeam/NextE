import { EhGallery } from '../model/EhGallery'
import { ThemeConstants } from '../theme/ThemeConstants'
import { EhThumbnail } from './EhThumbnail'
import { connectGalleryListReorder, GalleryListReorderState, ReorderPoseModifier } from '../state/GalleryListReorderState'
import {
  CATEGORY_BADGE_COMPACT_TEXT_CENTER_X_RATIO,
  CATEGORY_BADGE_COMPACT_TEXT_CENTER_Y_RATIO,
  GalleryCategoryCornerBadge,
} from './GalleryCategoryCornerBadge'
import { galleryClampedCoverRatio, GALLERY_COVER_RATIO_MIN } from '../utils/GalleryColumns'


// Reuse only cards with the same conditional image and badge subtrees. CoverWall always passes a
// positive coverRatio; the only image-structure split is the extreme-tall Contain path.
export function galleryCoverWallReuseId(gallery: EhGallery): string {
  const sourceRatio: number = gallery.imgWidth > 0 && gallery.imgHeight > 0
    ? gallery.imgWidth / gallery.imgHeight
    : ThemeConstants.GALLERY_GRID_COVER_RATIO
  const coverShape: string = sourceRatio < GALLERY_COVER_RATIO_MIN ? 'contain' : 'cover'
  const languageShape: string = gallery.translated.length > 0 ? 'translated' : 'no_translation'
  return `coverwall_${coverShape}_${languageShape}`
}

/**
 * Minimal cover wall card: WaterFlow rhythm with only the cover and category/language badge.
 */
@ReusableV2
@ComponentV2
export struct GalleryCoverWallCard {
  @Require @Param gallery: EhGallery;
  @Param selected: boolean = false;
  @Param transitionCoverId: string = '';
  @Param reorderKey: string = '';
  private reorder: GalleryListReorderState = connectGalleryListReorder();

  private coverReorderModifier(): ReorderPoseModifier {
    return this.reorder.coverModifierFor(this.reorderKey, ThemeConstants.GALLERY_GRID_CARD_RADIUS)
  }

  private imageReorderModifier(): ReorderPoseModifier {
    return this.reorder.imageModifierFor(this.reorderKey, ThemeConstants.GALLERY_GRID_CARD_RADIUS)
  }

  private coverRatio(): number {
    return galleryClampedCoverRatio(this.gallery.imgWidth, this.gallery.imgHeight)
  }

  private sourceCoverRatio(): number {
    if (this.gallery.imgWidth <= 0 || this.gallery.imgHeight <= 0) {
      return this.coverRatio()
    }
    return this.gallery.imgWidth / this.gallery.imgHeight
  }

  private isExtremeTallCover(): boolean {
    return this.sourceCoverRatio() < GALLERY_COVER_RATIO_MIN
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      EhThumbnail({
        retainCoverBitmap: true,
        imageLayoutModifier: this.imageReorderModifier(),
        url: this.gallery.thumbUrl,
        coverRatio: this.coverRatio(),
        radius: ThemeConstants.GALLERY_GRID_CARD_RADIUS,
        forceCoverFit: !this.isExtremeTallCover(),
        containFit: this.isExtremeTallCover(),
        sourceWidth: this.gallery.imgWidth,
        sourceHeight: this.gallery.imgHeight,
        letterboxBackground: true,
        surfaceId: this.transitionCoverId,
      })
      .brightness(this.selected ? 0.86 : 1)
      GalleryCategoryCornerBadge({
        category: this.gallery.category,
        translated: this.gallery.translated,
        textCenterXRatio: CATEGORY_BADGE_COMPACT_TEXT_CENTER_X_RATIO,
        textCenterYRatio: CATEGORY_BADGE_COMPACT_TEXT_CENTER_Y_RATIO,
      })
        .translate({ x: this.reorder.edgeOffset(this.reorderKey, false) })
    }
    .width('100%')
    .borderRadius(ThemeConstants.GALLERY_GRID_CARD_RADIUS)
    .clip(true)
    .id(this.reorderKey.length > 0 ? `${this.reorderKey}:cover` : '')
    .attributeModifier(this.coverReorderModifier())
  }
}
