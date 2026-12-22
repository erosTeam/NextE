import { FeedInk, CaptionField } from '../state/GalleryFeedPlane'
import { GalleryHeadingFlight, connectGalleryDetailTransition, GalleryDetailTransitionState } from '../state/GalleryDetailTransitionState'
import { AttributeUpdater, UIUtils } from '@kit.ArkUI'
import { FeedCommonUpdater } from './GalleryFeedMotionRig'
import { ThemeConstants } from '../theme/ThemeConstants'
import { EhGallery } from '../model/EhGallery'
import { SimpleTag } from '../model/SimpleTag'
import { EhUsertag } from '../model/EhMytags'
import { EhConstants } from '../constants/EhConstants'
import { EhThumbnail } from './EhThumbnail'
import { RatingStars } from './RatingStars'
import { UserTagStore } from '../state/UserTagStore'
import { connectUserTagSignal, UserTagSignal } from '../state/UserTagSignal'
import { connectListMode, ListModeState } from '../state/ListModeState'
import { connectSearchAction } from '../state/SearchActionState'
import { connectGalleryListReorder, GalleryListReorderState, ReorderPoseModifier } from '../state/GalleryListReorderState'
import {
  connectTagTranslationSettings,
  TagTranslationSettingsState,
} from '../state/TagTranslationSettingsState'

// Cap list-card tags so the wrapped chips fill ~3 rows (eros_fe's listViewTagLimit keeps cards balanced).
const CARD_TAG_LIMIT: number = 8

/**
 * Gallery list-row card (eros_fe list card on V2Next TopicCard structure): a rounded `card_background`
 * card on the page sub-background. The cover is an explicit row-height slot, so a very tall source cover
 * cannot contribute intrinsic height and blow up the list rhythm. The right column flows title → uploader
 * → tags → (spacer) → rating/meta → category/date.
 *
 * Tag chips are NEUTRAL by default (a flat light-grey fill, no stroke — verified against eros_fe source:
 * TagItem has no border). A chip only takes color when the USER colored that exact tag in "My Tags"
 * (looked up at render in UserTagStore, eros_fe's getColorCode) — list tags are NOT colored by namespace.
 * Reading `tagSig.version` subscribes the card so chips re-color the moment My Tags finish loading.
 * Read-only render of an EhGallery; the row's onClick (navigation) is owned by the list.
 */
@ComponentV2
export struct GalleryCard {
  @Require @Param gallery: EhGallery;
  @Param flying: FeedInk | undefined = undefined;
  @Param rigTags: FeedCommonUpdater[] | undefined = undefined;
  @Param captionOnly: boolean = false;
  @Local visibleUploader: string = ''
  private boundGallery?: EhGallery

  @Computed
  get uploaderName(): string {
    return this.gallery.displayUploader()
  }

  aboutToAppear(): void {
    this.boundGallery = this.gallery
    this.visibleUploader = this.uploaderName
  }

  // Only a late favorite lookup moves the note and tags. Bind existing names immediately.
  @Monitor('gallery', 'uploaderName')
  syncUploader(): void {
    const name = this.uploaderName
    const arriving = this.boundGallery === this.gallery && !this.visibleUploader && !!name &&
      this.gallery.hasFavoriteUploaderLookup()
    this.boundGallery = this.gallery
    if (arriving) {
      this.getUIContext().animateTo({ duration: ThemeConstants.ANIM_DURATION, curve: Curve.EaseOut }, () => {
        UIUtils.applySync(() => {
          this.visibleUploader = name
        })
      })
    } else {
      this.visibleUploader = name
    }
  }

  @Param selected: boolean = false;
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
  // Current list content width (vp), measured by PullRefreshListScaffold after horizontal padding. This is
  // pane-local so fold/unfold and split-pane changes recompute in the same app process.
  @Param listContentWidth: number = 0;
  // Stable reorder key for the Koma container-swap motion (empty disables part poses).
  @Param reorderKey: string = '';
  // Reactive bump from the usertag loader; read while calculating chip colors after a late My Tags load.
  @Local tagSig: UserTagSignal = connectUserTagSignal();
  @Local tagTranslation: TagTranslationSettingsState = connectTagTranslationSettings();
  // eros_fe `fixedHeightOfListItems` (default true). FIXED → every row is one portrait-cover height with
  // title/tags clipped and the meta foot-anchored (uniform list rhythm); ADAPTIVE → the row grows with its
  // content. Read reactively (@Trace) so flipping the setting re-lays the visible cards live.
  private listMode: ListModeState = connectListMode();
  private reorder: GalleryListReorderState = connectGalleryListReorder();
  @Local coverSlotHeight: number = 0;

  private coverReorderModifier(): ReorderPoseModifier {
    return this.reorder.coverModifierFor(this.reorderKey, 0)
  }

  private imageReorderModifier(): ReorderPoseModifier {
    return this.reorder.imageModifierFor(this.reorderKey, 0)
  }

  private titleReorderModifier(): ReorderPoseModifier {
    return this.reorder.titleModifierFor(this.reorderKey)
  }

  private coverWidth(): number {
    const contentWidth: number =
      this.listContentWidth > 0
        ? this.listContentWidth
        : ThemeConstants.LIST_CARD_WIDE_COVER_WIDTH * 3
    const narrowWidth: number = contentWidth / 3
    return narrowWidth < ThemeConstants.LIST_CARD_WIDE_COVER_WIDTH
      ? narrowWidth
      : ThemeConstants.LIST_CARD_WIDE_COVER_WIDTH
  }

  private adaptiveMinHeight(): number {
    return this.coverWidth() / ThemeConstants.LIST_CARD_COVER_ASPECT
  }

  private coverHeight(): number {
    return this.listMode.fixedHeight
      ? ThemeConstants.LIST_CARD_FIXED_HEIGHT
      : this.adaptiveMinHeight()
  }

  private activeCoverHeight(): number {
    if (!this.listMode.fixedHeight && this.coverSlotHeight > 0) {
      return this.coverSlotHeight
    }
    const synced: number = this.reorder.coverHeightFor(this.reorderKey)
    if (!this.listMode.fixedHeight && synced > 0) {
      return synced
    }
    return this.coverHeight()
  }

  // eros_fe cover fit (gallery_item.dart _fit): when the source cover ratio is close to the card cover slot,
  // fill it (Cover, light crop); when it is far (very wide / very tall), letterbox it (Contain) so the whole
  // cover shows and EhThumbnail fills the gaps with the cover-color gradient (or blur). The slot ratio uses
  // the actual stretched cover slot when adaptive rows are taller than the initial estimate.
  private coverFillsSlot(): boolean {
    if (this.gallery.imgWidth <= 0 || this.gallery.imgHeight <= 0) {
      return false
    }
    const imageRatio: number = this.gallery.imgWidth / this.gallery.imgHeight
    const slotRatio: number = this.coverWidth() / this.activeCoverHeight()
    return imageRatio - slotRatio <= 0.28 && slotRatio - imageRatio <= 0.2
  }

  /**
   * The store is intentionally a plain Map. Its snapshot version is therefore an explicit render
   * dependency for the chip colors, while the ForEach key stays tied to the tag item's identity.
   */
  private userTagAtSnapshot(t: SimpleTag, _revision: number): EhUsertag | undefined {
    return UserTagStore.getInstance().lookup(t.namespace, t.text)
  }

  // Chip background: the user's editable MyTags color, else EH preview fill, else inline-style fallback.
  // Never namespace-derived.
  chipBg(t: SimpleTag): ResourceColor {
    const u: EhUsertag | undefined = this.userTagAtSnapshot(t, this.tagSig.version)
    if (u !== undefined && u.colorCode.length > 0) {
      return u.colorCode
    }
    if (u !== undefined && u.fillColor.length > 0) {
      return u.fillColor
    }
    if (t.backgroundColor.length > 0) {
      return t.backgroundColor
    }
    return $r('sys.color.ohos_id_color_button_normal')
  }

  // Chip text: the user's own (EH-chosen readable) text color for this tag, else inline-style, else grey.
  chipText(t: SimpleTag): ResourceColor {
    const u: EhUsertag | undefined = this.userTagAtSnapshot(t, this.tagSig.version)
    if (u !== undefined && u.textColor.length > 0) {
      return u.textColor
    }
    if (t.color.length > 0) {
      return t.color
    }
    return $r('sys.color.font_secondary')
  }

  private searchTag(t: SimpleTag): void {
    const query: string = EhConstants.exactTagSearchQuery(t.namespace, t.text)
    if (query.length === 0) {
      return
    }
    connectSearchAction().publishQuery(query)
  }

  private tagLabel(t: SimpleTag): string {
    return this.tagTranslation.enabled ? t.display() : t.text
  }

  private safeForEachKeyPart(value: string): string {
    const out: string = value.replace(/[^A-Za-z0-9_]/g, '_')
    return out.length > 0 ? out : '_'
  }

  // Neutral tag chips (flat light-grey fill, no stroke) wrapping up to CARD_TAG_LIMIT. A chip only colors
  // when the tag carries the user's own per-tag color value — never by namespace. Shared by both height
  // modes; the FIXED-mode wrapper clips overflow, the ADAPTIVE-mode card grows to show every row.
  @Builder
  tagChips() {
    if (this.gallery.simpleTags.length > 0) {
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(
          this.gallery.simpleTags.slice(0, CARD_TAG_LIMIT),
          (t: SimpleTag, index: number) => {
            Text(this.tagLabel(t))
              .id(this.reorderKey ? this.reorderKey + ':chip' + index : '')
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(this.chipText(t))
              .backgroundColor(this.chipBg(t))
              .borderRadius(ThemeConstants.LIST_TAG_RADIUS)
              // Snug padding so short tags hug their text (eros_fe TagItem is 4/2; 6/3 is the
              // native-snug equivalent — 8/4 ballooned short chips into wide pills with grey flanks).
              .padding({ left: 6, right: 6, top: 3, bottom: 3 })
              .margin({ right: ThemeConstants.SPACE_XS, bottom: ThemeConstants.SPACE_XS })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .lineHeight(ThemeConstants.CHIP_LINE_HEIGHT)
              .onClick(() => {
                this.searchTag(t)
              })
          },
          (t: SimpleTag, index: number) =>
            `tag_${index}_${this.safeForEachKeyPart(t.namespace)}_${this.safeForEachKeyPart(t.text)}`,
        )
      }.width('100%')
    }
  }

  @Builder
  private ListInfo() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Text(this.gallery.title(), { controller: this.headingController })
        .onAppear(() => {
          if (this.transitionCoverId) {
            GalleryHeadingFlight.layouts.set(this.headingController, (): string => this.headingId())
          }
        })
        .onDisAppear(() => { GalleryHeadingFlight.layouts.delete(this.headingController) })
        .id(this.headingId() || (this.reorderKey.length > 0 ? `${this.reorderKey}:title` : ''))
        .visibility(this.headingMoving || (this.titleRoute.heading.omit.length > 0 &&
          this.titleRoute.heading.omit === this.headingId()) ? Visibility.Hidden : Visibility.Visible)
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor($r('sys.color.font_primary'))
        .lineHeight(ThemeConstants.LINE_HEIGHT_TITLE)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .attributeModifier(this.titleReorderModifier())

      if (this.visibleUploader.length > 0) {
        Text(this.visibleUploader)
          .id(this.transitionCoverId ? this.transitionCoverId + '-uploader' : (this.reorderKey ? this.reorderKey + ':author' : ''))
          .visibility(this.headingMoving || this.titleRoute.heading.omit && this.titleRoute.heading.uploader?.source ===
            this.transitionCoverId + '-uploader' && this.titleRoute.heading.uploader?.text === this.visibleUploader
            ? Visibility.Hidden : Visibility.Visible)
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .onClick(() => {
            connectSearchAction().publishUploader(this.gallery.displayUploader())
          })
      } else if (!this.gallery.hasFavoriteUploaderLookup() && this.gallery.favNote.length === 0) {
        Text('')
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .width('100%')
      }
      // The name can arrive after the card is visible. Keep the user's note visible in either state.
      if (this.gallery.favNote.length > 0) {
        Text($r('app.string.gallery_fav_note', this.gallery.favNote))
          .id(this.reorderKey ? this.reorderKey + ':note' : '')
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_emphasize'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }

      // Middle (tags). FIXED: the tag block fills the uniform row's slack and CLIPS overflow so the row
      // stays one cover height with the meta foot-anchored (eros_fe's fixed-height tag waterfall truncates
      // the same way). ADAPTIVE: the tags float centered between two springs (eros_fe's two Spacers) and
      // the card grows to fit every wrapped row.
      if (this.listMode.fixedHeight) {
        Column() {
          this.tagChips()
        }
        .width('100%')
        .layoutWeight(1)
        .clip(true)
        .alignItems(HorizontalAlign.Start)
      } else {
        Blank()
        this.tagChips()
        Blank()
      }
      // Meta row 1 — rating stars (left, fills) · favcat heart · translated-language + page count.
      // eros_fe puts the favcat heart here (between rating and filecount), shows stars only (no number).
      Row({ space: ThemeConstants.SPACE_XS }) {
        // eros_fe StaticRatingBar (gallery_item.dart:478-482): stars tinted by colorRatingMap[colorRating]
        // (community orange / personal-rating variant), NOT system yellow. RatingStars is an intrinsic
        // 5-star cluster (width = 5·starSize), so the bar stays tight like eros_fe — no layoutWeight spread.
        RatingStars({
          rating: this.gallery.ratingFallBack,
          colorRating: this.gallery.colorRating,
          starSize: 16,
        })
          .id(this.reorderKey ? this.reorderKey + ':rating' : '')
          .visibility(this.headingMoving ? Visibility.Hidden : Visibility.Visible)
        Blank()
        if (this.gallery.favcat.length > 0 || this.gallery.favTitle.length > 0) {
          SymbolGlyph($r('sys.symbol.heart_fill'))
            .id(this.reorderKey ? this.reorderKey + ':favorite' : '')
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor([
              this.gallery.favcat.length > 0
                ? EhConstants.favCatColor(this.gallery.favcat)
                : ThemeConstants.FAV_HEART_DEFAULT,
            ])
        }
        if (this.gallery.translated.length > 0) {
          Text(this.gallery.translated)
            .id(this.reorderKey ? this.reorderKey + ':language' : '')
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor($r('sys.color.font_tertiary'))
        }
        Text(`${this.gallery.fileCount}P`)
          .id(this.reorderKey ? this.reorderKey + ':pages' : '')
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_secondary'))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      // Meta row 2 — category badge (left, solid, white text), post date (right).
      Row() {
        if (this.gallery.category.length > 0) {
          Text(this.gallery.category)
            .id(this.reorderKey ? this.reorderKey + ':category' : '')
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeConstants.TEXT_ON_BRAND)
            .backgroundColor(EhConstants.categoryColor(this.gallery.category))
            .borderRadius(ThemeConstants.LIST_TAG_RADIUS)
            .padding({
              left: ThemeConstants.SPACE_SM,
              right: ThemeConstants.SPACE_SM,
              top: 3,
              bottom: 3,
            })
        }
        Blank()
        Text(this.gallery.postTime)
          .id(this.reorderKey ? this.reorderKey + ':date' : '')
          .visibility(this.headingMoving && this.gallery.postTime.length > 0 ? Visibility.Hidden : Visibility.Visible)
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_tertiary'))
          // Expunged/replaced galleries show a struck-through date (eros_fe PostTime lineThrough).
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
    .alignItems(HorizontalAlign.Start)
    .padding({
      left: ThemeConstants.SPACE_SM,
      right: ThemeConstants.SPACE_MD,
      top: ThemeConstants.SPACE_SM,
      bottom: ThemeConstants.SPACE_SM,
    })
    // FIXED → pin every row to eros_fe's kFixedHeight rhythm (min=max);
    // ADAPTIVE → floor at a responsive cover slot height so sparse cards don't collapse, but grow past it
    // for a 2-line title + wrapped tags. The cover stays in its slot instead of driving row height.
    .constraintSize(
      this.listMode.fixedHeight
        ? {
            minHeight: ThemeConstants.LIST_CARD_FIXED_HEIGHT,
            maxHeight: ThemeConstants.LIST_CARD_FIXED_HEIGHT,
          }
        : { minHeight: this.adaptiveMinHeight() },
    )
  }

  @Builder
  private FullCard() {
    // Flex with ItemAlign.Stretch: the text column defines the card height (its content, responsive min).
    // The cover itself is an explicit slot; otherwise a very tall EH cover can feed intrinsic height back
    // into the row before the right column's fixed-height constraint settles.
    Flex({ direction: FlexDirection.Row, alignItems: ItemAlign.Stretch }) {
      // Cover: the wrapper is stretched by the row, so adaptive cards compare the image ratio against the
      // real container height after tags/title have laid out. The thumbnail still receives explicit numbers.
      Stack({ alignContent: Alignment.Center }) {
        EhThumbnail({
          retainCoverBitmap: true,
          imageLayoutModifier: this.imageReorderModifier(),
          url: this.gallery.thumbUrl,
          thumbWidth: this.coverWidth(),
          thumbHeight: this.activeCoverHeight(),
          radius: 0,
          sourceWidth: this.gallery.imgWidth,
          sourceHeight: this.gallery.imgHeight,
          // Close cover ratios fill the slot (Cover, light crop); far ratios (very wide/tall) letterbox
          // (Contain) so the whole cover shows, and the cover-color gradient (or blur) fills the gaps.
          containFit: !this.coverFillsSlot(),
          letterboxBackground: true,
          surfaceId: this.transitionCoverId,
        })
      }
      .width(this.coverWidth())
      .id(this.reorderKey.length > 0 ? `${this.reorderKey}:cover` : '')
      .attributeModifier(this.coverReorderModifier())
      .onAreaChange((_oldArea: Area, area: Area) => {
        if (this.listMode.fixedHeight) {
          return
        }
        const height: number = area.height as number
        if (height > 0 && Math.abs(height - this.coverSlotHeight) > 0.5) {
          this.coverSlotHeight = height
        }
      })
      this.ListInfo()
    }
    .width('100%')
    .borderRadius(ThemeConstants.RADIUS_MD)
    .backgroundColor(
      this.selected
        ? $r('app.color.navigation_item_selected')
        : $r('app.color.card_background'),
    )
  }

  build() {
    if (this.flying) {
      if (this.rigTags) {
        Stack({ alignContent: Alignment.TopStart }) {
          ForEach(this.flying.tags, (_chip: CaptionField, index: number) => {
            Text(this.tagLabel(this.gallery.simpleTags[index]))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(this.chipText(this.gallery.simpleTags[index]))
              .backgroundColor(this.chipBg(this.gallery.simpleTags[index]))
              .borderRadius(ThemeConstants.LIST_TAG_RADIUS)
              .padding({ left: 6, right: 6, top: 3, bottom: 3 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .lineHeight(ThemeConstants.CHIP_LINE_HEIGHT)
              .position({ x: this.rigTags![index].baseX, y: this.rigTags![index].baseY })
              .attributeModifier(this.rigTags![index])
          }, (_chip: CaptionField, index: number) => index.toString())
        }
        .width('100%')
        .height('100%')
        .position({ x: 0, y: 0 })
        .clip(false)
      } else {
        Stack({ alignContent: Alignment.TopStart }) {
          ForEach(this.flying.tags, (chip: CaptionField, index: number) => {
            Text(this.tagLabel(this.gallery.simpleTags[index]))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(this.chipText(this.gallery.simpleTags[index]))
              .backgroundColor(this.chipBg(this.gallery.simpleTags[index]))
              .borderRadius(ThemeConstants.LIST_TAG_RADIUS)
              .padding({ left: 6, right: 6, top: 3, bottom: 3 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .lineHeight(ThemeConstants.CHIP_LINE_HEIGHT)
              .position({ x: this.flying!.tags![index].x - this.flying!.x,
                y: this.flying!.tags![index].y - this.flying!.metaY })
              .opacity(this.flying!.tags![index].alpha)
          }, (_chip: CaptionField, index: number) => index.toString())
        }
        .width(this.flying.width)
        .height(this.flying.surfaceHeight)
        .position({ x: this.flying.x - this.flying.metaX, y: 0 })
        .clip(true)
      }
    } else if (this.captionOnly) {
      this.ListInfo()
    } else {
      this.FullCard()
    }
  }
}
