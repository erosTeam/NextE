import { EhGallery } from '../model/EhGallery'
import { EhConstants } from '../constants/EhConstants'
import { ThemeConstants } from '../theme/ThemeConstants'
import { EhThumbnail } from './EhThumbnail'
import { GalleryDetailTransitionSourceSlot } from './GalleryDetailTransitionSourceSlot'
import {
  CATEGORY_BADGE_COMPACT_TEXT_CENTER_X_RATIO,
  CATEGORY_BADGE_COMPACT_TEXT_CENTER_Y_RATIO,
  GalleryCategoryCornerBadge,
} from './GalleryCategoryCornerBadge'

const COVER_META_PAD_X: number = 7
const COVER_META_PAD_Y: number = 3
// Keep this classification aligned with EhThumbnail.coverObjectFit(): Grid always supplies a positive
// coverRatio, so only an extreme source aspect ratio adds the letterbox-background subtree.
const GRID_REUSE_MIN_CONTAIN_SOURCE_RATIO: number = 0.8
const GRID_REUSE_MAX_CONTAIN_SOURCE_RATIO: number = 2.2

// Reuse only cards whose conditional subtree shape matches. `EhThumbnail` adds a background layer for
// extreme source ratios, CoverMeta conditionally adds a heart, and the category badge conditionally adds
// the translated-language text. Other gallery fields only update properties on an existing subtree.
export function galleryGridReuseId(gallery: EhGallery): string {
  let coverShape: string = 'cover'
  if (gallery.imgWidth > 0 && gallery.imgHeight > 0) {
    const sourceRatio: number = gallery.imgHeight / gallery.imgWidth
    if (
      sourceRatio <= GRID_REUSE_MIN_CONTAIN_SOURCE_RATIO ||
      sourceRatio >= GRID_REUSE_MAX_CONTAIN_SOURCE_RATIO
    ) {
      coverShape = 'contain'
    }
  }
  const favoriteShape: string = gallery.favcat.length > 0 || gallery.favTitle.length > 0
    ? 'favorite'
    : 'plain'
  const languageShape: string = gallery.translated.length > 0 ? 'translated' : 'no_translation'
  return `grid_${coverShape}_${favoriteShape}_${languageShape}`
}

/**
 * Compact cover-first card for ListMode.GRID.
 *
 * Grid is a fast browsing wall: fixed card rhythm, full-width cover, small category/language signal,
 * page/favorite overlay, then title + simple date/meta. Rich tags/ratings belong to Waterfall.
 */
@ReusableV2
@ComponentV2
export struct GalleryGridCard {
  @Require @Param gallery: EhGallery;
  @Param selected: boolean = false;
  @Param transitionCoverId: string = '';
  @Param transitionSourceId: string = '';

  private metaText(): string {
    if (this.gallery.postTime.length > 0) {
      return this.gallery.postTime
    }
    if (this.gallery.fileCount.length > 0) {
      return `${this.gallery.fileCount}P`
    }
    return this.gallery.category
  }

  @Builder
  private CoverMeta() {
    Row({ space: ThemeConstants.SPACE_XS }) {
      if (this.gallery.favcat.length > 0 || this.gallery.favTitle.length > 0) {
        SymbolGlyph($r('sys.symbol.heart_fill'))
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor([
            this.gallery.favcat.length > 0
              ? EhConstants.favCatColor(this.gallery.favcat)
              : ThemeConstants.FAV_HEART_DEFAULT,
          ])
      }
      Text(`${this.gallery.fileCount}P`)
        .fontSize(ThemeConstants.FONT_SIZE_TINY)
        .fontWeight(FontWeight.Medium)
        .fontColor(ThemeConstants.TEXT_ON_BRAND)
    }
    .alignItems(VerticalAlign.Center)
    .backgroundColor('rgba(0, 0, 0, 0.48)')
    .borderRadius(ThemeConstants.RADIUS_MD)
    .padding({
      left: COVER_META_PAD_X,
      right: COVER_META_PAD_X,
      top: COVER_META_PAD_Y,
      bottom: COVER_META_PAD_Y,
    })
    .position({ right: ThemeConstants.SPACE_XS, bottom: ThemeConstants.SPACE_XS })
  }

  @Builder
  private Cover() {
    Stack({ alignContent: Alignment.TopEnd }) {
      EhThumbnail({
        url: this.gallery.thumbUrl,
        coverRatio: ThemeConstants.GALLERY_GRID_COVER_RATIO,
        radius: ThemeConstants.THUMB_RADIUS,
        sourceWidth: this.gallery.imgWidth,
        sourceHeight: this.gallery.imgHeight,
        letterboxBackground: true,
        surfaceId: this.transitionCoverId,
      })
      GalleryCategoryCornerBadge({
        category: this.gallery.category,
        translated: this.gallery.translated,
        textCenterXRatio: CATEGORY_BADGE_COMPACT_TEXT_CENTER_X_RATIO,
        textCenterYRatio: CATEGORY_BADGE_COMPACT_TEXT_CENTER_Y_RATIO,
      })
      this.CoverMeta()
    }
    .width('100%')
    .borderRadius(ThemeConstants.THUMB_RADIUS)
    .clip(true)
    .id(this.transitionSourceId)
  }

  @Builder
  private Info() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Text(this.gallery.title())
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor($r('sys.color.font_primary'))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .height(ThemeConstants.GALLERY_GRID_TITLE_HEIGHT)
        .width('100%')
      Text(this.metaText())
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor($r('sys.color.font_secondary'))
        .decoration({
          type: this.gallery.expunged && this.gallery.postTime.length > 0
            ? TextDecorationType.LineThrough
            : TextDecorationType.None,
        })
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .height(ThemeConstants.GALLERY_GRID_META_HEIGHT)
        .width('100%')
    }
    .width('100%')
    .height(ThemeConstants.GALLERY_GRID_INFO_HEIGHT)
    .justifyContent(FlexAlign.Start)
    .padding({ left: ThemeConstants.SPACE_XS, right: ThemeConstants.SPACE_XS })
  }

  build() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      // The caption remains part of the list background, even when it initiated the transition.
      GalleryDetailTransitionSourceSlot({ sourceComponentId: this.transitionSourceId }) {
        this.Cover()
      }
      this.Info()
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .borderRadius(ThemeConstants.GALLERY_GRID_CARD_RADIUS)
    .backgroundColor(
      this.selected
        ? $r('app.color.navigation_item_selected')
        : $r('app.color.card_background'),
    )
    .clip(true)
  }
}
