import { GalleryHeadingFlight, connectGalleryDetailTransition, GalleryDetailTransitionState } from '../state/GalleryDetailTransitionState'
import { ThemeConstants } from '../theme/ThemeConstants'
import { EhGallery } from '../model/EhGallery'
import { EhConstants } from '../constants/EhConstants'
import { EhThumbnail } from './EhThumbnail'
import { RatingStars } from './RatingStars'
import { connectSearchAction } from '../state/SearchActionState'
import { connectGalleryListReorder, GalleryListReorderState, ReorderPoseModifier } from '../state/GalleryListReorderState'
import { FeedFieldRig } from './GalleryFeedMotionRig'

const SIMPLE_THUMB_W: number = ThemeConstants.SIMPLE_THUMB_W
const SIMPLE_THUMB_H: number = ThemeConstants.SIMPLE_THUMB_H
const SIMPLE_STAR_SIZE: number = 12

// Reuse only rows with matching optional text/icon nodes. The thumbnail and rating subtree are otherwise
// fixed for every simple row, and all gallery values arrive through @Param on reuse.
export function gallerySimpleReuseId(gallery: EhGallery, viewedTime: string = ''): string {
  const uploaderShape: string = gallery.uploader.length > 0 ? 'uploader' : 'no_uploader'
  const favoriteShape: string = gallery.favcat.length > 0 || gallery.favTitle.length > 0
    ? 'favorite'
    : 'plain'
  const languageShape: string = gallery.translated.length > 0 ? 'translated' : 'no_translation'
  const viewedTimeShape: string = viewedTime.length > 0 ? 'viewed_time' : 'no_viewed_time'
  return `simple_${uploaderShape}_${favoriteShape}_${languageShape}_${viewedTimeShape}`
}

/**
 * Compact gallery row for ListMode.SIMPLE_LIST (eros_fe `GalleryItemSimpleWidget`): denser than
 * GalleryCard — smaller cover, no rounded card chrome, a hairline bottom divider instead of card
 * separation, and a tighter info column (title · uploader · rating/heart/lang/pages · category/time).
 * Read-only render of an EhGallery; the row onClick (navigation) is owned by the list.
 */
@ReusableV2
@ComponentV2
export struct GallerySimpleCard {
  @Require @Param gallery: EhGallery;
  @Param captionOnly: boolean = false;
  @Param selected: boolean = false;
  @Param viewedTime: string = '';
  @Param transitionCoverId: string = '';
  @Param headingMoving: boolean = false
  @Local titleRoute: GalleryDetailTransitionState = connectGalleryDetailTransition()
  private headingController: TextController = new TextController()
  private headingId(): string {
    if (!this.transitionCoverId) return ''
    const flight = this.titleRoute.heading
    const id = this.transitionCoverId + '-heading'
    return flight.source === id && flight.text !== this.gallery.title() ? '' : id
  }
  @Param reorderKey: string = '';
  @Param rigFields: FeedFieldRig | undefined = undefined
  private reorder: GalleryListReorderState = connectGalleryListReorder();

  private coverReorderModifier(): ReorderPoseModifier {
    return this.reorder.coverModifierFor(this.reorderKey, ThemeConstants.THUMB_RADIUS)
  }

  private imageReorderModifier(): ReorderPoseModifier {
    return this.reorder.imageModifierFor(this.reorderKey, ThemeConstants.THUMB_RADIUS)
  }

  private titleReorderModifier(): ReorderPoseModifier {
    return this.reorder.titleModifierFor(this.reorderKey)
  }

  @Builder
  private Info() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      // The real title and uploader stay mounted through flight and handoff;
      // the flexible space keeps both footer rows bottom-aligned.
      if (!this.headingMoving) {
        Text(this.gallery.title(), { controller: this.headingController })
          .onAppear(() => {
            if (this.transitionCoverId) {
              GalleryHeadingFlight.layouts.set(this.headingController, (): string => this.headingId())
            }
          })
          .onDisAppear(() => { GalleryHeadingFlight.layouts.delete(this.headingController) })
          .id(this.headingId() || (this.reorderKey.length > 0 ? `${this.reorderKey}:title` : ''))
          .visibility((this.titleRoute.heading.omit.length > 0 &&
            this.titleRoute.heading.omit === this.headingId()) ? Visibility.Hidden : Visibility.Visible)
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .fontColor($r('sys.color.font_primary'))
          .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .attributeModifier(this.rigFields?.title ?? this.titleReorderModifier())
        // eros_fe's simple item shows the uploader under the title (fills the fixed-height row).
        if (this.gallery.displayUploader().length > 0) {
          Text(this.gallery.displayUploader())
            .id(this.transitionCoverId ? this.transitionCoverId + '-uploader' : '')
            .visibility(this.titleRoute.heading.omit && this.titleRoute.heading.uploader?.source ===
              this.transitionCoverId + '-uploader' && this.titleRoute.heading.uploader?.text === this.gallery.displayUploader()
              ? Visibility.Hidden : Visibility.Visible)
            .fontSize(ThemeConstants.FONT_SIZE_TINY)
            .fontColor($r('sys.color.font_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .onClick(() => {
              connectSearchAction().publishUploader(this.gallery.displayUploader())
            })
            .attributeModifier(this.rigFields?.author)
        }
      }
      Blank()
      Row({ space: ThemeConstants.SPACE_XS }) {
        if (this.headingMoving) {
          // Same intrinsic five-cell slot as RatingStars. The live stars are
          // drawn once at the measured position, including during reversal.
          Row().width(5 * SIMPLE_STAR_SIZE).height(SIMPLE_STAR_SIZE)
        } else {
          RatingStars({
            rating: this.gallery.ratingFallBack,
            colorRating: this.gallery.colorRating,
            starSize: SIMPLE_STAR_SIZE,
          })
            .id(this.reorderKey ? this.reorderKey + ':rating' : '')
            .attributeModifier(this.rigFields?.ratingRow)
        }
        Text(this.gallery.ratingFallBack.toFixed(2))
          .id(this.reorderKey ? this.reorderKey + ':value' : '')
          .visibility(this.headingMoving ? Visibility.Hidden : Visibility.Visible)
          .attributeModifier(this.rigFields?.value)
          .fontSize(ThemeConstants.FONT_SIZE_TINY)
          .fontColor($r('sys.color.font_tertiary'))
        if (this.gallery.favcat.length > 0 || this.gallery.favTitle.length > 0) {
          SymbolGlyph($r('sys.symbol.heart_fill'))
            .id(this.reorderKey ? this.reorderKey + ':favorite' : '')
            .visibility(this.headingMoving ? Visibility.Hidden : Visibility.Visible)
            .attributeModifier(this.rigFields?.favorite)
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor([
              this.gallery.favcat.length > 0
                ? EhConstants.favCatColor(this.gallery.favcat)
                : ThemeConstants.FAV_HEART_DEFAULT,
            ])
        }
        Blank()
        if (this.gallery.translated.length > 0) {
          Text(this.gallery.translated)
            .id(this.reorderKey ? this.reorderKey + ':language' : '')
            .visibility(this.headingMoving ? Visibility.Hidden : Visibility.Visible)
            .attributeModifier(this.rigFields?.language)
            .fontSize(ThemeConstants.FONT_SIZE_TINY)
            .fontColor($r('sys.color.font_tertiary'))
            .margin({ right: ThemeConstants.SPACE_XS })
        }
        Text(`${this.gallery.fileCount}P`)
          .id(this.reorderKey ? this.reorderKey + ':pages' : '')
          .visibility(this.headingMoving ? Visibility.Hidden : Visibility.Visible)
          .attributeModifier(this.rigFields?.pages)
          .fontSize(ThemeConstants.FONT_SIZE_TINY)
          .fontColor($r('sys.color.font_secondary'))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      Row() {
        Text(this.gallery.category)
          .id(this.reorderKey ? this.reorderKey + ':category' : '')
          .visibility(this.headingMoving ? Visibility.Hidden : Visibility.Visible)
          .attributeModifier(this.rigFields?.category)
          .fontSize(ThemeConstants.FONT_SIZE_TINY)
          .fontColor(ThemeConstants.TEXT_ON_BRAND)
          .backgroundColor(EhConstants.categoryColor(this.gallery.category))
          .borderRadius(ThemeConstants.RADIUS_SM)
          .padding({ left: 6, right: 6, top: 1, bottom: 1 })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Blank()
        if (this.viewedTime.length > 0) {
          Row({ space: 2 }) {
            SymbolGlyph($r('sys.symbol.clock'))
              .fontSize(ThemeConstants.FONT_SIZE_TINY)
              .fontColor([$r('sys.color.font_tertiary')])
            Text(this.viewedTime)
              .fontSize(ThemeConstants.FONT_SIZE_TINY)
              .fontColor($r('sys.color.font_tertiary'))
          }
          .margin({ right: ThemeConstants.SPACE_SM })
        }
        Text(this.gallery.postTime)
          .id(this.reorderKey ? this.reorderKey + ':date' : '')
          .visibility(this.headingMoving && this.gallery.postTime.length > 0 ? Visibility.Hidden : Visibility.Visible)
          .attributeModifier(this.rigFields?.date)
          .fontSize(ThemeConstants.FONT_SIZE_TINY)
          .fontColor($r('sys.color.font_tertiary'))
          .decoration({
            type: this.gallery.expunged
              ? TextDecorationType.LineThrough
              : TextDecorationType.None,
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .layoutWeight(1)
    .height(SIMPLE_THUMB_H)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private FullRow() {
    Row({ space: ThemeConstants.SPACE_SM }) {
      Stack() {
        EhThumbnail({
          retainCoverBitmap: true,
          imageLayoutModifier: this.imageReorderModifier(),
          url: this.gallery.thumbUrl,
          coverRatio: SIMPLE_THUMB_W / SIMPLE_THUMB_H,
          radius: ThemeConstants.THUMB_RADIUS,
          sourceWidth: this.gallery.imgWidth,
          sourceHeight: this.gallery.imgHeight,
          letterboxBackground: true,
          surfaceId: this.transitionCoverId,
        })
          .width(SIMPLE_THUMB_W)
      }
      .width(SIMPLE_THUMB_W)
      .id(this.reorderKey.length > 0 ? `${this.reorderKey}:cover` : '')
      .attributeModifier(this.coverReorderModifier())
      this.Info()
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({
      left: ThemeConstants.SPACE_MD,
      right: ThemeConstants.SPACE_MD,
      top: ThemeConstants.SPACE_SM,
      bottom: ThemeConstants.SPACE_SM,
    })
    .border({ width: { bottom: ThemeConstants.SIMPLE_DIVIDER }, color: ThemeConstants.DIVIDER })
    .backgroundColor(
      this.selected
        ? $r('app.color.navigation_item_selected')
        : Color.Transparent,
    )
  }

  build() {
    if (this.captionOnly) {
      Row() {
        this.Info()
      }
      .width('100%')
    } else {
      this.FullRow()
    }
  }
}
