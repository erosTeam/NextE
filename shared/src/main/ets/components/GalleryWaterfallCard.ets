import { GalleryHeadingFlight, connectGalleryDetailTransition, GalleryDetailTransitionState } from '../state/GalleryDetailTransitionState'
import { EhConstants } from '../constants/EhConstants'
import { EhGallery } from '../model/EhGallery'
import { EhUsertag } from '../model/EhMytags'
import { SimpleTag } from '../model/SimpleTag'
import { connectSearchAction } from '../state/SearchActionState'
import { connectGalleryListReorder, GalleryListReorderState, ReorderPoseModifier } from '../state/GalleryListReorderState'
import { TagTranslationSettingsState } from '../state/TagTranslationSettingsState'
import { UserTagSignal } from '../state/UserTagSignal'
import { UserTagStore } from '../state/UserTagStore'
import { ThemeConstants } from '../theme/ThemeConstants'
import { EhThumbnail } from './EhThumbnail'
import { GalleryCategoryCornerBadge } from './GalleryCategoryCornerBadge'
import { galleryClampedCoverRatio, galleryCompactCoverRatio, GALLERY_COVER_RATIO_MIN } from '../utils/GalleryColumns'
import { FeedFieldRig, FeedTextUpdater } from './GalleryFeedMotionRig'

const WATERFALL_TAG_LIMIT: number = 8
export const WATERFALL_TAG_STRIP_HEIGHT: number = 48
const WATERFALL_NO_TEXT_SHADOWS: Array<ShadowOptions> = []
const WATERFALL_COMPACT_TAG_TEXT_SHADOWS: Array<ShadowOptions> = [{
  radius: ThemeConstants.COMPACT_TAG_TEXT_SHADOW_RADIUS,
  color: ThemeConstants.COMPACT_TAG_TEXT_SHADOW,
  offsetX: 0,
  offsetY: 0,
}]

function compactTagColorChannelHex(value: number): string {
  const channel: string = Math.max(0, Math.min(255, value)).toString(16).toUpperCase()
  return channel.length === 1 ? `0${channel}` : channel
}

function compactTagColorTowardWhite(color: string): string {
  if (!/^#[0-9a-fA-F]{6}$/.test(color)) {
    return color
  }
  const rgb: number = Number.parseInt(color.substring(1), 16)
  if (Number.isNaN(rgb)) {
    return color
  }
  const ratio: number = ThemeConstants.COMPACT_TAG_TEXT_LIGHTEN_RATIO
  const red: number = Math.round(((rgb >> 16) & 255) + (255 - ((rgb >> 16) & 255)) * ratio)
  const green: number = Math.round(((rgb >> 8) & 255) + (255 - ((rgb >> 8) & 255)) * ratio)
  const blue: number = Math.round((rgb & 255) + (255 - (rgb & 255)) * ratio)
  return `#${compactTagColorChannelHex(red)}${compactTagColorChannelHex(green)}${compactTagColorChannelHex(blue)}`
}

// Reuse only cards whose conditional subtree shape matches. The identifiers deliberately use
// letters and underscores only, so they are also valid ArkUI state-management keys.
export function galleryWaterfallReuseId(gallery: EhGallery): string {
  const sourceRatio: number = gallery.imgWidth > 0 && gallery.imgHeight > 0
    ? gallery.imgWidth / gallery.imgHeight
    : ThemeConstants.GALLERY_GRID_COVER_RATIO
  const coverShape: string = sourceRatio < GALLERY_COVER_RATIO_MIN ? 'contain' : 'cover'
  const favoriteShape: string = gallery.favcat.length > 0 || gallery.favTitle.length > 0
    ? 'favorite'
    : 'plain'
  const ratingShape: string = gallery.ratingFallBack > 0 || gallery.rating > 0
    ? 'rated'
    : 'unrated'
  const noteShape: string = gallery.favNote.length > 0 ? 'note' : 'no_note'
  const tagShape: string = gallery.simpleTags.length > 0 ? 'tags' : 'no_tags'
  const languageShape: string = gallery.translated.length > 0 ? 'translated' : 'no_translation'
  return `waterfall_${coverShape}_${favoriteShape}_${ratingShape}_${noteShape}_${tagShape}_${languageShape}`
}

/** Compact cards have a different conditional subtree and must never enter the regular reuse pool. */
export function galleryWaterfallCompactReuseId(gallery: EhGallery): string {
  const tagShape: string = gallery.simpleTags.length > 0 ? 'tags' : 'no_tags'
  const languageShape: string = gallery.translated.length > 0 ? 'translated' : 'no_translation'
  return `waterfall_compact_${tagShape}_${languageShape}`
}

/**
 * Masonry card for ListMode.WATERFALL. Unlike GalleryGridCard, this deliberately allows variable
 * height: the cover follows the EH source aspect ratio and the compact info block can grow within
 * bounded text/tag lines. Grid remains the uniform-cell browsing mode.
 */
@ReusableV2
@ComponentV2
export struct GalleryWaterfallCard {
  @Require @Param gallery: EhGallery;
  @Param captionOnly: boolean = false;
  @Param selected: boolean = false;
  @Param compact: boolean = false;
  @Param transitionCoverId: string = '';
  @Param headingMoving: boolean = false
  @Param titleMoving: boolean = false
  @Param hideCompactTags: boolean = false
  @Param rigTags: FeedTextUpdater[] | undefined = undefined
  @Param rigTagWidth: number = 0
  @Param rigFields: FeedFieldRig | undefined = undefined
  @Local titleRoute: GalleryDetailTransitionState = connectGalleryDetailTransition()
  private headingController: TextController = new TextController()
  private headingId(): string {
    if (!this.transitionCoverId) return ''
    const flight = this.titleRoute.heading
    const id = this.transitionCoverId + '-heading'
    return flight.source === id && flight.text !== this.gallery.title() ? '' : id
  }
  // Stable reorder key for this card (scope + gallery id); empty disables reorder part poses.
  @Param reorderKey: string = '';
  @Event onCoverReady: () => void = () => {};
  @Event onCoverFailed: () => void = () => {};
  // Page-owned shared signals avoid reconnecting AppStorageV2 for every prebuilt/reused card.
  @Require @Param tagSig: UserTagSignal;
  @Require @Param tagTranslation: TagTranslationSettingsState;
  private tagScroller: Scroller = new Scroller();
  private reorder: GalleryListReorderState = connectGalleryListReorder();

  // Cover part: translate + old/new aspect scale + corner-radius compensation. Title part: translate only.
  private coverReorderModifier(): ReorderPoseModifier {
    return this.reorder.coverModifierFor(this.reorderKey, ThemeConstants.THUMB_RADIUS)
  }

  private imageReorderModifier(): ReorderPoseModifier {
    return this.reorder.imageModifierFor(this.reorderKey, ThemeConstants.RADIUS_CARD,
      this.compact ? ThemeConstants.RADIUS_CARD : ThemeConstants.THUMB_RADIUS)
  }

  private titleReorderModifier(): ReorderPoseModifier {
    return this.reorder.titleModifierFor(this.reorderKey)
  }

  // Reused component instances keep these handlers. Each handler resolves the tag through the current
  // @Param gallery when tapped, so recycling does not capture data from the card that first owned a slot.
  private tagClickHandlers: Array<() => void> = [
    (): void => { this.searchTagAt(0) },
    (): void => { this.searchTagAt(1) },
    (): void => { this.searchTagAt(2) },
    (): void => { this.searchTagAt(3) },
    (): void => { this.searchTagAt(4) },
    (): void => { this.searchTagAt(5) },
    (): void => { this.searchTagAt(6) },
    (): void => { this.searchTagAt(7) },
  ]

  @Monitor('gallery')
  onGalleryChange(): void {
    // A ReusableV2 instance keeps its Scroller. Reset the horizontal tag position when the slot is
    // rebound so a gallery never inherits another gallery's partially-scrolled tag strip.
    try {
      this.tagScroller.scrollTo({ xOffset: 0, yOffset: 0 })
    } catch (_error) {
    }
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

  private compactCoverRatio(): number {
    return galleryCompactCoverRatio(this.gallery.imgWidth, this.gallery.imgHeight)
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

  // The store is a plain Map; its snapshot version is the explicit render dependency for chip colors.
  private userTagAtSnapshot(t: SimpleTag, _revision: number): EhUsertag | undefined {
    return UserTagStore.getInstance().lookup(t.namespace, t.text)
  }

  private chipBg(t: SimpleTag, u: EhUsertag | undefined): ResourceColor {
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

  private chipText(t: SimpleTag, u: EhUsertag | undefined): ResourceColor {
    if (u !== undefined && u.textColor.length > 0) {
      return u.textColor
    }
    if (t.color.length > 0) {
      return t.color
    }
    return $r('sys.color.font_secondary')
  }

  private tagAt(index: number): SimpleTag | undefined {
    if (index < 0 || index >= WATERFALL_TAG_LIMIT || index >= this.gallery.simpleTags.length) {
      return undefined
    }
    return this.gallery.simpleTags[index]
  }

  private tagLabelAt(index: number): string {
    const t: SimpleTag | undefined = this.tagAt(index)
    return t === undefined ? '' : this.tagLabel(t)
  }

  private chipBgAt(index: number): ResourceColor {
    const t: SimpleTag | undefined = this.tagAt(index)
    if (t === undefined) {
      return Color.Transparent
    }
    return this.chipBg(t, this.userTagAtSnapshot(t, this.tagSig.version))
  }

  private chipTextAt(index: number): ResourceColor {
    const t: SimpleTag | undefined = this.tagAt(index)
    if (t === undefined) {
      return Color.Transparent
    }
    return this.chipText(t, this.userTagAtSnapshot(t, this.tagSig.version))
  }

  private compactTagTextColorAt(index: number): ResourceColor {
    const t: SimpleTag | undefined = this.tagAt(index)
    if (t === undefined) {
      return ThemeConstants.TEXT_ON_BRAND
    }
    const u: EhUsertag | undefined = this.userTagAtSnapshot(t, this.tagSig.version)
    if (u !== undefined && u.colorCode.length > 0) {
      return compactTagColorTowardWhite(u.colorCode)
    }
    if (u !== undefined && u.fillColor.length > 0) {
      return compactTagColorTowardWhite(u.fillColor)
    }
    if (t.backgroundColor.length > 0) {
      return compactTagColorTowardWhite(t.backgroundColor)
    }
    if (t.color.length > 0) {
      return compactTagColorTowardWhite(t.color)
    }
    return ThemeConstants.TEXT_ON_BRAND
  }

  private compactTagHasCustomColorAt(index: number): boolean {
    const t: SimpleTag | undefined = this.tagAt(index)
    if (t === undefined) {
      return false
    }
    const u: EhUsertag | undefined = this.userTagAtSnapshot(t, this.tagSig.version)
    return (u !== undefined && (u.colorCode.length > 0 || u.fillColor.length > 0)) ||
      t.backgroundColor.length > 0 || t.color.length > 0
  }

  private compactTagFontWeightAt(index: number): FontWeight {
    return this.compactTagHasCustomColorAt(index) ? FontWeight.Medium : FontWeight.Normal
  }

  private compactTagTextShadowsAt(index: number): Array<ShadowOptions> {
    return this.compactTagHasCustomColorAt(index)
      ? WATERFALL_COMPACT_TAG_TEXT_SHADOWS
      : WATERFALL_NO_TEXT_SHADOWS
  }

  private searchTagAt(index: number): void {
    const t: SimpleTag | undefined = this.tagAt(index)
    if (t !== undefined) {
      this.searchTag(t)
    }
  }

  @Builder
  private TagChipAt(index: number) {
    if (this.tagAt(index) !== undefined) {
      Text(this.tagLabelAt(index))
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor(this.chipTextAt(index))
        .backgroundColor(this.chipBgAt(index))
        .borderRadius(ThemeConstants.LIST_TAG_RADIUS)
        .padding({ left: 6, right: 6, top: 3, bottom: 3 })
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .lineHeight(ThemeConstants.CHIP_LINE_HEIGHT)
        .id(this.captionOnly && this.reorderKey ? this.reorderKey + (index === 1 ? ':secondTag' : ':chip' + index) : '')
        .attributeModifier(this.rigTags?.[index])
        .onClick(this.tagClickHandlers[index])
    }
  }

  @Builder
  private CompactTagTextAt(index: number) {
    if (this.tagAt(index) !== undefined) {
      Text(this.tagLabelAt(index))
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor(this.compactTagTextColorAt(index))
        .fontWeight(this.compactTagFontWeightAt(index))
        .textShadow(this.compactTagTextShadowsAt(index))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .lineHeight(ThemeConstants.CHIP_LINE_HEIGHT)
        .onClick(this.tagClickHandlers[index])
    }
  }

  @Builder
  private TagRow(remainder: number) {
    Row({ space: ThemeConstants.SPACE_XS }) {
      this.TagChipAt(remainder)
      this.TagChipAt(remainder + 2)
      this.TagChipAt(remainder + 4)
      this.TagChipAt(remainder + 6)
    }
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private Tags() {
    if (this.gallery.simpleTags.length > 0) {
      Scroll(this.tagScroller) {
        Column({ space: ThemeConstants.SPACE_XS }) {
          this.TagRow(0)
          this.TagRow(1)
        }
        .alignItems(HorizontalAlign.Start)
      }
      .scrollable(ScrollDirection.Horizontal)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      // Keep handing continued drags to the pager at either edge. Spring motion alone must never select a tab.
      .nestedScroll({
        scrollForward: NestedScrollMode.SELF_FIRST,
        scrollBackward: NestedScrollMode.SELF_FIRST,
      })
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .width(this.rigTagWidth > 0 ? this.rigTagWidth : '100%')
      .height(WATERFALL_TAG_STRIP_HEIGHT)
      // Tags stay unchanged while the card moves through WaterFlow. Cache this bounded subtree as one
      // drawing group instead of traversing every chip on each scroll frame; reuse invalidates it per item.
      .renderGroup(this.rigTags === undefined)
      .clip(this.rigTags === undefined)
    }
  }

  @Builder
  private CompactTags() {
    if (this.gallery.simpleTags.length > 0) {
      Scroll(this.tagScroller) {
        Row({ space: ThemeConstants.SPACE_XS }) {
          this.CompactTagTextAt(0)
          this.CompactTagTextAt(1)
          this.CompactTagTextAt(2)
          this.CompactTagTextAt(3)
          this.CompactTagTextAt(4)
          this.CompactTagTextAt(5)
          this.CompactTagTextAt(6)
          this.CompactTagTextAt(7)
        }
        .alignItems(VerticalAlign.Center)
      }
      .scrollable(ScrollDirection.Horizontal)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      // Keep handing continued drags to the pager at either edge. Spring motion alone must never select a tab.
      .nestedScroll({
        scrollForward: NestedScrollMode.SELF_FIRST,
        scrollBackward: NestedScrollMode.SELF_FIRST,
      })
      .scrollBar(BarState.Off)
      .align(Alignment.Start)
      .width('100%')
      .height(ThemeConstants.CHIP_LINE_HEIGHT + ThemeConstants.SPACE_SM)
      .renderGroup(true)
    }
  }

  @Builder
  private CompactInfo() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      if (!this.hideCompactTags) {
        this.CompactTags()
      }
      Text(this.gallery.title(), { controller: this.headingController })
        .onAppear(() => {
          if (this.transitionCoverId) {
            GalleryHeadingFlight.layouts.set(this.headingController, (): string => this.headingId())
          }
        })
        .onDisAppear(() => { GalleryHeadingFlight.layouts.delete(this.headingController) })
        .id(this.headingId() || (this.reorderKey.length > 0 ? `${this.reorderKey}:title` : ''))
        // One persistent title owns the flight: while the shared moving title is active it
        // carries the compact geometry, line spacing, colour and cover-above z-order. The
        // static copy must stay hidden so the same work never paints two titles.
        .visibility(this.titleMoving || this.headingMoving || (this.titleRoute.heading.omit.length > 0 &&
          this.titleRoute.heading.omit === this.headingId()) ? Visibility.Hidden : Visibility.Visible)
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor(ThemeConstants.TEXT_ON_BRAND)
        .fontWeight(FontWeight.Medium)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .attributeModifier(this.titleMoving ? undefined : (this.rigFields?.title ?? this.titleReorderModifier()))
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({
      left: ThemeConstants.SPACE_SM,
      right: ThemeConstants.SPACE_SM,
      top: ThemeConstants.SPACE_XL,
      bottom: ThemeConstants.SPACE_SM,
    })
    .linearGradient({
      direction: GradientDirection.Bottom,
      colors: [
        [Color.Transparent, 0.0],
        [ThemeConstants.OVERLAY_SCRIM, 1.0],
      ],
    })
  }

  @Builder
  private CompactCard() {
    Stack({ alignContent: Alignment.BottomStart }) {
      EhThumbnail({
        retainCoverBitmap: true,
        imageLayoutModifier: this.imageReorderModifier(),
        onCoverReady: this.onCoverReady,
        onCoverFailed: this.onCoverFailed,
        url: this.gallery.thumbUrl,
        coverRatio: this.compactCoverRatio(),
        radius: ThemeConstants.THUMB_RADIUS,
        containFit: true,
        sourceWidth: this.gallery.imgWidth,
        sourceHeight: this.gallery.imgHeight,
        surfaceId: this.transitionCoverId,
      })
        .brightness(this.selected ? 0.86 : 1)
      this.CompactInfo()
      GalleryCategoryCornerBadge({
        category: this.gallery.category,
        translated: this.gallery.translated,
      })
        .translate({ x: this.reorder.edgeOffset(this.reorderKey, false) })
        .position({ right: 0, top: 0 })
    }
    .width('100%')
    .id(this.reorderKey.length > 0 ? `${this.reorderKey}:cover` : '')
    .attributeModifier(this.coverReorderModifier())
    // Match eros_n's outer AspectRatio: the cover determines the masonry height even when a very wide
    // image has less room than the bounded overlay content. Stack clipping then keeps that overlay inside.
    .aspectRatio(this.compactCoverRatio())
    .borderRadius(ThemeConstants.RADIUS_CARD)
    .backgroundColor(
      this.selected
        ? $r('app.color.navigation_item_selected')
        : $r('app.color.card_background'),
    )
    .clip(!this.reorder.movingCover(this.reorderKey))
  }

  @Builder
  private RegularCard() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        EhThumbnail({
        retainCoverBitmap: true,
        imageLayoutModifier: this.imageReorderModifier(),
        onCoverReady: this.onCoverReady,
        onCoverFailed: this.onCoverFailed,
          url: this.gallery.thumbUrl,
          coverRatio: this.coverRatio(),
          radius: ThemeConstants.THUMB_RADIUS,
          forceCoverFit: !this.isExtremeTallCover(),
          containFit: this.isExtremeTallCover(),
          sourceWidth: this.gallery.imgWidth,
          sourceHeight: this.gallery.imgHeight,
          letterboxBackground: true,
          surfaceId: this.transitionCoverId,
        })
        GalleryCategoryCornerBadge({
          category: this.gallery.category,
          translated: this.gallery.translated,
        })
          .translate({ x: this.reorder.edgeOffset(this.reorderKey, false) })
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
        .padding({ left: 7, right: 7, top: 3, bottom: 3 })
        .position({ right: ThemeConstants.SPACE_XS, bottom: ThemeConstants.SPACE_XS })
        .translate({ x: this.reorder.edgeOffset(this.reorderKey, false), y: this.reorder.edgeOffset(this.reorderKey, true) })
      }
      .width('100%')
      .id(this.reorderKey.length > 0 ? `${this.reorderKey}:cover` : '')
      .attributeModifier(this.coverReorderModifier())
      this.RegularInfo()
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .borderRadius(ThemeConstants.RADIUS_CARD)
    .backgroundColor(
      this.selected
        ? $r('app.color.navigation_item_selected')
        : $r('app.color.card_background'),
    )
    // The static card keeps its original 24vp clip. During relayout the clipped
    // thumbnail owns the moving bounds, otherwise the new column cuts off the old image.
    .clip(!this.reorder.movingCover(this.reorderKey))
  }

  @Builder
  private RegularInfo() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      GalleryWaterfallMeta({ gallery: this.gallery, reorderKey: this.reorderKey, headingMoving: this.headingMoving,
        rigFields: this.rigFields })
        .id(this.headingId() ? this.headingId() + '-meta' : '')
        .visibility(this.titleRoute.heading.meta && this.titleRoute.heading.omit === this.headingId() &&
          this.headingId().length > 0 ? Visibility.Hidden : Visibility.Visible)
      Text(this.gallery.title(), { controller: this.headingController })
        .onAppear(() => {
          if (this.transitionCoverId) {
            GalleryHeadingFlight.layouts.set(this.headingController, (): string => this.headingId())
          }
        })
        .onDisAppear(() => { GalleryHeadingFlight.layouts.delete(this.headingController) })
        .id(this.headingId())
        .visibility(this.titleMoving || this.headingMoving || (this.titleRoute.heading.omit.length > 0 &&
          this.titleRoute.heading.omit === this.headingId()) ? Visibility.Hidden : Visibility.Visible)
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor($r('sys.color.font_primary'))
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .attributeModifier(this.titleMoving ? undefined : this.rigFields?.title)
      if (this.gallery.favNote.length > 0) {
        Text($r('app.string.gallery_fav_note', this.gallery.favNote))
          .id(this.reorderKey ? this.reorderKey + ':note' : '')
          .visibility(this.headingMoving ? Visibility.Hidden : Visibility.Visible)
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor($r('sys.color.font_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .attributeModifier(this.rigFields?.note)
      }
      this.Tags()
    }
    .width('100%')
    .id(this.reorderKey.length > 0 ? `${this.reorderKey}:title` : '')
    .attributeModifier(this.titleReorderModifier())
    .padding({
      left: ThemeConstants.SPACE_SM,
      right: ThemeConstants.SPACE_SM,
      bottom: ThemeConstants.SPACE_SM,
    })
  }

  build() {
    if (this.captionOnly) {
      if (this.compact) {
        this.CompactInfo()
      } else {
        this.RegularInfo()
      }
    } else if (this.compact) {
      this.CompactCard()
    } else {
      this.RegularCard()
    }
  }
}


// Reuse the original rating/date row with the title in root coordinates.
// This source-only row leaves with the card and has no detail counterpart.
@ComponentV2
export struct GalleryWaterfallMeta {
  @Require @Param gallery: EhGallery
  @Param reorderKey: string = ''
  @Param headingMoving: boolean = false
  @Param rigFields: FeedFieldRig | undefined = undefined

  private ratingText(): string {
    if (this.gallery.ratingFallBack > 0) {
      return this.gallery.ratingFallBack.toFixed(2)
    }
    if (this.gallery.rating > 0) {
      return this.gallery.rating.toFixed(2)
    }
    return ''
  }

  build() {
    Row({ space: ThemeConstants.SPACE_XS }) {
      if (this.ratingText().length > 0) {
        SymbolGlyph($r('sys.symbol.star_fill'))
          .id(this.reorderKey ? this.reorderKey + ':rating' : '')
          .visibility(this.headingMoving ? Visibility.Hidden : Visibility.Visible)
          .attributeModifier(this.rigFields?.ratingRegular)
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor([EhConstants.ratingStarColor(this.gallery.colorRating)])
        Text(this.ratingText())
          .id(this.reorderKey ? this.reorderKey + ':value' : '')
          .visibility(this.headingMoving ? Visibility.Hidden : Visibility.Visible)
          .attributeModifier(this.rigFields?.value)
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.font_secondary'))
      }
      Text(this.gallery.postTime.length > 0 ? this.gallery.postTime : this.gallery.category)
        .id(this.reorderKey ? this.reorderKey + ':date' : '')
        .visibility(this.headingMoving ? Visibility.Hidden : Visibility.Visible)
        .attributeModifier(this.gallery.postTime.length > 0 ? this.rigFields?.date : this.rigFields?.category)
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor($r('sys.color.font_secondary'))
        .decoration({
          type: this.gallery.expunged
            ? TextDecorationType.LineThrough
            : TextDecorationType.None,
        })
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
        .textAlign(TextAlign.End)
        .margin({ left: ThemeConstants.SPACE_XS })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }
}
