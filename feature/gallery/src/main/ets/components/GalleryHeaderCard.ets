import {
  ThemeConstants,
  EhGallery,
  EhThumbnail,
  GroupedListSection,
  GalleryTitleState,
  connectGalleryTitle,
  GalleryDetailTransitionState,
  GalleryHeadingFlight,
  connectGalleryDetailTransition,
  appSheetOptions,
} from 'shared'

const COVER_W: number = 124
const COVER_H: number = 175

/**
 * Detail-page header card: cover on the left; the right column holds title (+ JP title) + uploader at
 * the top. Rating/category/meta live in the GalleryInfoBar below, while the primary read/resume action
 * is owned by GalleryDetailPage as a page-level FAB so it stays reachable outside this dense header.
 */
@ComponentV2
export struct GalleryHeaderCard {
  @Require @Param gallery: EhGallery;
  @Event onUploader: (name: string) => void = (_name: string) => {};
  @Event onTitleTap: () => void = () => {};
  @Param transitionCoverId: string = '';
  @Param titleSheetShown: boolean = false;
  @BuilderParam titleSheetContent: () => void;
  @Event onTitleSheetDisappear: () => void = () => {};
  @Local titlePref: GalleryTitleState = connectGalleryTitle();
  @Local galleryDetailTransition: GalleryDetailTransitionState = connectGalleryDetailTransition();

  private transitionCoverMasked(): boolean {
    return this.transitionCoverId.length > 0 &&
      this.galleryDetailTransition.targetCoverComponentId === this.transitionCoverId &&
      this.galleryDetailTransition.coverMaskVisible()
  }

  private primaryController: TextController = new TextController()
  private secondaryController: TextController = new TextController()

  // Navigation can take its first measurement before Text.onAppear runs.
  // Register both owners before building the header so PUSH sees the very
  // same line starts as POP, even if the secondary title arrives later.
  aboutToAppear(): void {
    GalleryHeadingFlight.layouts.set(this.primaryController, (): string => this.titleNode(this.primaryTitle(), '-primary'))
    GalleryHeadingFlight.layouts.set(this.secondaryController, (): string => this.titleNode(this.secondaryTitle(), '-secondary'))
  }

  aboutToDisappear(): void {
    GalleryHeadingFlight.layouts.delete(this.primaryController)
    GalleryHeadingFlight.layouts.delete(this.secondaryController)
  }

  private titleNode(text: string, role: string): string {
    const flight = this.galleryDetailTransition.heading
    return this.transitionCoverId && text.length && text === flight.text ?
      this.transitionCoverId + role : ''
  }

  private primaryTitle(): string {
    return this.gallery.displayTitle(this.titlePref.japaneseTitleInGalleryPage)
  }

  private secondaryTitle(): string {
    return this.gallery.secondaryTitle(this.titlePref.japaneseTitleInGalleryPage)
  }

  // Title line budget against the FIXED card height (COVER_H) so the JP title and uploader stay
  // inside the card — the title truncates first.
  // The layoutWeight+clip text group in build() is the structural backstop if real font metrics differ.
  private titleMaxLines(): number {
    const hasSecondary: boolean = this.secondaryTitle().length > 0
    const hasUploader: boolean = this.gallery.uploader.length > 0
    // Fixed cover height minus the JP (2 lines) + uploader (1 line) reserves; the remainder is title
    // lines at LINE_HEIGHT_TITLE.
    const textArea: number = COVER_H
    const secondaryReserve: number = hasSecondary
      ? 2 * ThemeConstants.LINE_HEIGHT_BODY + ThemeConstants.SPACE_XS
      : 0
    const uploaderReserve: number = hasUploader
      ? ThemeConstants.LINE_HEIGHT_BODY + ThemeConstants.SPACE_XS
      : 0
    const lines: number = Math.floor(
      (textArea - secondaryReserve - uploaderReserve) / ThemeConstants.LINE_HEIGHT_TITLE,
    )
    // At least 1 line; cap at eros_fe's 6-line maximum.
    return Math.min(Math.max(lines, 1), 6)
  }

  build() {
    GroupedListSection({
      inset: ThemeConstants.SPACE_MD,
      surfaceColor: $r('app.color.gallery_detail_card_background'),
    }) {
      Row({ space: ThemeConstants.SPACE_MD }) {
        Stack({ alignContent: Alignment.Center }) {
          EhThumbnail({
            url: this.gallery.thumbUrl,
            thumbWidth: COVER_W,
            thumbHeight: COVER_H,
            radius: ThemeConstants.DETAIL_COVER_RADIUS,
            sourceWidth: this.gallery.imgWidth,
            sourceHeight: this.gallery.imgHeight,
            // Detail cover slot is fixed for the header layout, but the visible image itself keeps the real
            // EH cover proportion and owns the rounded clip. The slot must not become a grey letterbox box.
            containFit: true,
            surfaceId: this.transitionCoverId,
          })
            // Preserve the measured cover slot while the flight owns its image. Reveal the same
            // translucent card underneath, including when taking the detail snapshot for POP.
            .opacity(this.transitionCoverMasked() ? 0 : 1)
        }
        .width(COVER_W)
        .height(COVER_H)
        Column({ space: ThemeConstants.SPACE_XS }) {
          // Flexible text group: fills the cover-height column and clips, so a long title cannot
          // overflow the card. The title line count is budgeted by titleMaxLines() so the JP title +
          // uploader stay visible.
          Column({ space: ThemeConstants.SPACE_XS }) {
            Column({ space: ThemeConstants.SPACE_XS }) {
              Text(this.primaryTitle(), { controller: this.primaryController })
                .id(this.titleNode(this.primaryTitle(), '-primary'))
                .opacity(this.galleryDetailTransition.heading.active &&
                  this.galleryDetailTransition.heading.target === this.titleNode(this.primaryTitle(), '-primary') ? 0 : 1)
                .fontSize(ThemeConstants.FONT_SIZE_TITLE)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.font_primary'))
                .lineHeight(ThemeConstants.LINE_HEIGHT_TITLE)
                // Budgeted line count (titleMaxLines): fills the space when alone, fewer when the JP title
                // / uploader are also shown — the title truncates before metadata overflows.
                .maxLines(this.titleMaxLines())
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .copyOption(CopyOptions.LocalDevice)
                .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
                .width('100%')
                .onClick(() => {
                  this.onTitleTap()
                })
              if (this.secondaryTitle().length > 0) {
                Text(this.secondaryTitle(), { controller: this.secondaryController })
                  .id(this.titleNode(this.secondaryTitle(), '-secondary'))
                  .opacity(this.galleryDetailTransition.heading.active &&
                    this.galleryDetailTransition.heading.target === this.titleNode(this.secondaryTitle(), '-secondary') ? 0 : 1)
                  .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
                  .fontColor($r('sys.color.font_secondary'))
                  .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .copyOption(CopyOptions.LocalDevice)
                  .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE)
                  .width('100%')
                  .onClick(() => {
                    this.onTitleTap()
                  })
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .bindSheet(this.titleSheetShown, this.titleSheetContent(), appSheetOptions({
              detents: [SheetSize.LARGE],
              showClose: false,
              keyboardAvoidMode: SheetKeyboardAvoidMode.TRANSLATE_AND_RESIZE,
              onDisappear: () => {
                this.onTitleSheetDisappear()
              },
            }))
            if (this.gallery.uploader.length > 0) {
              // Tappable → search this uploader's galleries (eros_fe GalleryUploader). eros_fe styles the
              // uploader as muted secondaryLabel GREY (w500), NOT a colored link — it's metadata that
              // happens to be tappable, distinct from the blue Similar/Parent action links.
              Text(this.gallery.uploader)
                .id(this.transitionCoverId && this.galleryDetailTransition.heading.uploader?.text === this.gallery.uploader
                  ? this.transitionCoverId + '-uploader' : '')
                .visibility(this.galleryDetailTransition.heading.active &&
                  this.galleryDetailTransition.heading.uploader?.active &&
                  this.galleryDetailTransition.heading.uploader?.target === this.transitionCoverId + '-uploader' &&
                  this.galleryDetailTransition.heading.uploader?.text === this.gallery.uploader
                  ? Visibility.Hidden : Visibility.Visible)
                .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.font_secondary'))
                .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .onClick(() => {
                  this.onUploader(this.gallery.uploader)
                })
            }
          }
          .layoutWeight(1)
          .width('100%')
          .clip(true)
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)
        .height(COVER_H)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
    }
  }
}
