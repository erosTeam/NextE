import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { common } from '@kit.AbilityKit'
import { deviceInfo } from '@kit.BasicServicesKit'
import { ThemeConstants } from '../theme/ThemeConstants'
import { AppStrings } from '../i18n/AppStrings'
import { AppPrompt } from '../utils/AppPrompt'
import { PageBookmark, bookmarkImage } from '../storage/PageBookmarkFiles'
import { PageBookmarkRepository, pageBookmarkChanges } from '../storage/PageBookmarkRepository'
import { AppModalScaffold } from './AppModalScaffold'
import { ReaderSelectionToolbar, ReaderSelectionToolbarAction, bookmarkFeedback, bookmarkTransition, SELECTION_TOOLBAR_CLEARANCE } from './ReaderSelectionToolbar'

// A thumbnail may arrive without changing the bookmark. A restored or
// re-created page is a different target, even at the same page index.
function markId(mark: PageBookmark): string {
  return mark.gid + ':' + mark.pageIndex + ':' + mark.pageKey + ':' + mark.updatedAt
}

class BookmarkMenu {
  readonly id: string
  constructor(mark: PageBookmark) { this.id = markId(mark) }
}

@ComponentV2
export struct PageBookmarkGallery {
  @Require @Param active: boolean
  @Param blurEnabled: boolean = true
  @Local private listWidth: number = ThemeConstants.readerToolbarWidth(3, ThemeConstants.READER_TOOLBAR_COUNT_WIDTH)
  private layout: LayoutSafeAreaState = connectLayoutSafeArea()
  @Param marks: PageBookmark[] = []
  @Event missingImage: (mark: PageBookmark, visible: () => boolean) => void = () => {}
  @Event openPage: (mark: PageBookmark) => void = () => {}
  @Event close: () => void = () => {}
  @Local private selected: string[] = []
  @Local private selecting: boolean = false
  @Local private busy: boolean = false
  @Local private menu: BookmarkMenu | null = null
  private mounted: boolean = false
  @Local private columns: number = 3
  private scroller: Scroller = new Scroller()
  private filesDir: string = ''
  // Visibility belongs to this particular tile and sheet, even if the same book reopens.
  private visiblePlaceholders: Set<PageBookmark> = new Set<PageBookmark>()

  aboutToDisappear(): void {
    this.mounted = false
    this.menu = null
    this.visiblePlaceholders.clear()
  }

  private placeholderVisibility(mark: PageBookmark, visible: boolean): void {
    if (!visible) {
      this.visiblePlaceholders.delete(mark)
      return
    }
    this.visiblePlaceholders.add(mark)
    this.missingImage(mark, (): boolean => this.visiblePlaceholders.has(mark))
  }

  aboutToAppear(): void {
    this.mounted = true
    this.filesDir = (this.getUIContext().getHostContext() as common.UIAbilityContext).filesDir
  }

  @Monitor('marks', 'active')
  private reconcile(): void {
    if (!this.active || !this.marks.length) {
      this.menu = null
      this.selected = []
      this.selecting = false
      return
    }
    const ids = new Set(this.marks.map(markId))
    this.selected = this.selected.filter((id: string): boolean => ids.has(id))
    if (this.menu && !ids.has(this.menu.id)) this.menu = null
  }

  private available(): boolean {
    return this.mounted && this.active && !this.busy && !pageBookmarkChanges.restoring
  }

  private current(mark: PageBookmark): boolean {
    return this.available() && this.marks.some((item: PageBookmark): boolean => markId(item) === markId(mark))
  }

  private takeMenu(mark: PageBookmark, menu: BookmarkMenu | null): boolean {
    if (!menu || menu !== this.menu || this.selecting || !this.current(mark) || menu.id !== markId(mark)) return false
    this.menu = null
    return true
  }

  @Computed
  private get actions(): ReaderSelectionToolbarAction[] {
    const all = AppStrings.get(this.selected.length === this.marks.length ? 'download_deselect_all' : 'download_select_all')
    const remove = AppStrings.get('common_delete')
    const done = AppStrings.get('page_bookmark_done')
    return [
      { id: 'page-bookmark-all', label: all, accessibilityText: all, icon: $r('sys.symbol.checkmark_circle'),
        enabled: !this.busy, onClick: (): void => {
          if (this.selecting && this.available()) this.select(this.selected.length === this.marks.length ? [] :
            this.marks.map(markId))
        } },
      { id: 'page-bookmark-delete', label: remove, accessibilityText: remove, icon: $r('sys.symbol.trash'),
        enabled: !this.busy && this.selected.length > 0, onClick: (): void => {
          if (this.selecting && this.available() && this.selected.length > 0) {
            void this.remove(this.marks.filter((mark: PageBookmark): boolean => this.selected.includes(markId(mark))))
          }
        } },
      { id: 'page-bookmark-done', label: done, accessibilityText: done, icon: $r('sys.symbol.checkmark'),
        primary: true, enabled: !this.busy, onClick: (): void => { if (this.selecting && this.available()) this.finish() } },
    ]
  }

  private finish(): void {
    this.select([], false)
  }

  private select(pages: string[], active: boolean = true): void {
    this.getUIContext().animateTo(bookmarkFeedback(), (): void => {
      this.selected = pages
      this.selecting = active
    })
  }

  private tap(mark: PageBookmark): void {
    if (!this.current(mark) || this.menu) return
    if (!this.selecting) {
      this.openPage(mark)
      return
    }
    this.select(this.selected.includes(markId(mark)) ?
      this.selected.filter((id: string): boolean => id !== markId(mark)) : this.selected.concat(markId(mark)))
  }

  private async remove(marks: PageBookmark[]): Promise<void> {
    if (!this.available() || !marks.length) return
    this.busy = true
    try {
      await PageBookmarkRepository.remove(this.getUIContext().getHostContext() as common.UIAbilityContext, marks)
      if (this.mounted && this.active) this.finish()
    } catch (_) {
      if (!this.mounted || !this.active) return
      this.getUIContext().getPromptAction().showToast({ message: AppStrings.get('page_bookmark_failed') })
    } finally { this.busy = false }
  }

  @Builder
  private PageMenu(mark: PageBookmark, menu: BookmarkMenu | null) {
    Menu() {
      MenuItem({ content: AppStrings.get('page_bookmark_jump') })
        .onClick((): void => { if (this.takeMenu(mark, menu)) this.openPage(mark) })
      MenuItem({ content: AppStrings.get('download_select') })
        .onClick((): void => {
          if (this.takeMenu(mark, menu)) this.select([markId(mark)])
        })
      MenuItem({ content: AppStrings.get('common_delete') })
        .contentFontColor($r('app.color.page_bookmark_danger'))
        .onClick((): void => { if (this.takeMenu(mark, menu)) void this.remove([mark]) })
    }
  }

  @Builder
  private Tile(mark: PageBookmark) {
    Stack({ alignContent: Alignment.BottomStart }) {
      if (bookmarkImage(this.filesDir, mark)) {
        Image('file://' + this.filesDir + '/' + mark.thumbPath)
          .width('100%').height('100%').objectFit(ImageFit.Contain)
          .interpolation(ImageInterpolation.Medium).draggable(false)
      } else {
        SymbolGlyph($r('sys.symbol.bookmark')).fontSize(ThemeConstants.FONT_SIZE_H2)
          .fontColor([ThemeConstants.TEXT_TERTIARY]).align(Alignment.Center).width('100%').height('100%')
          // The reader may already be several pages ahead. Ask only for
          // visible placeholders and use the repository's exact-row guard.
          .onVisibleAreaChange([0], (visible: boolean): void => { this.placeholderVisibility(mark, visible) })
          .onDisAppear((): void => { this.visiblePlaceholders.delete(mark) })
      }
      Text('P' + (mark.pageIndex + 1))
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontWeight(FontWeight.Medium)
        .fontColor(ThemeConstants.TEXT_ON_BRAND).backgroundColor(ThemeConstants.BOOKMARK_PAGE_BADGE_BG)
        .borderRadius(ThemeConstants.SPACE_SM)
        .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM,
          top: ThemeConstants.SPACE_XS, bottom: ThemeConstants.SPACE_XS })
        .margin(ThemeConstants.SPACE_XS)
      if (this.selecting) {
        Column() {
          SymbolGlyph(this.selected.includes(markId(mark)) ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.circle'))
            .fontSize(ThemeConstants.FONT_SIZE_H2)
            .fontColor([this.selected.includes(markId(mark)) ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_SECONDARY])
            .backgroundColor(ThemeConstants.BG_PRIMARY).borderRadius(ThemeConstants.RADIUS_ROUND)
        }.alignItems(HorizontalAlign.End).width('100%').height('100%').padding(ThemeConstants.SPACE_XS)
          .hitTestBehavior(HitTestMode.None).transition(bookmarkTransition())
      }
      // The outer columns are clipped at the viewport. Paint the whole stroke inside each tile.
      if (this.selecting && this.selected.includes(markId(mark))) {
        Column().width('100%').height('100%')
          .border({ width: 2, color: ThemeConstants.BRAND_PRIMARY, radius: ThemeConstants.RADIUS_COVER })
          .hitTestBehavior(HitTestMode.None)
      }
    }.layoutWeight(1).aspectRatio(0.75).clip(true).borderRadius(ThemeConstants.RADIUS_COVER)
      .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
      .accessibilityText('P' + (mark.pageIndex + 1))
      .onClick((): void => { this.tap(mark) })
      .gesture(LongPressGesture().onAction((): void => {
        // Koma 3b3a9494c opens a menu only outside selection mode.
        if (!this.selecting && this.current(mark)) this.menu = new BookmarkMenu(mark)
      }))
      // Bind @Builder directly. ArkUI resolves this.menu when it builds the menu,
      // then PageMenu captures that opening's instance. A plain lambda here fails
      // to generate the native builder object even though the gesture fires.
      .bindContextMenu(this.active && !this.selecting && this.menu?.id === markId(mark),
        this.PageMenu(mark, this.menu), this.menuOptions(this.menu))
  }

  private menuOptions(menu: BookmarkMenu | null): ContextMenuOptions {
    const options: ContextMenuOptions = {
      onDisappear: (): void => { if (this.menu === menu) this.menu = null },
    }
    if (deviceInfo.apiAvailable('26.0.0')) options.systemMaterial = AppPrompt.surfaceSystemMaterial()
    return options
  }

  @Computed
  private get rows(): PageBookmark[][] {
    const result: PageBookmark[][] = []
    for (let i = 0; i < this.marks.length; i += this.columns) result.push(this.marks.slice(i, i + this.columns))
    return result
  }

  build() {
    AppModalScaffold({
      title: AppStrings.get('page_bookmarks'), showConfirmAction: false, contentOwnsScrolling: true,
      scroller: this.scroller,
      closeAction: (): void => { this.close() },
    }) {
      Stack({ alignContent: Alignment.Bottom }) {
        if (this.marks.length === 0) {
          Text(AppStrings.get('page_bookmark_empty')).fontColor(ThemeConstants.TEXT_SECONDARY)
            .width('100%').height('100%').textAlign(TextAlign.Center)
        } else {
          List({ space: ThemeConstants.SPACE_SM, scroller: this.scroller }) {
            ForEach(this.rows, (row: PageBookmark[]) => {
              ListItem() {
                Row({ space: ThemeConstants.SPACE_SM }) {
                  ForEach(row, (mark: PageBookmark) => {
                    this.Tile(mark)
                  }, (mark: PageBookmark): string => String(mark.pageIndex))
                  ForEach(new Array<number>(this.columns - row.length).fill(0), (_: number, i: number) => {
                    Blank().layoutWeight(1)
                  }, (_: number, i: number): string => i.toString())
                }.width('100%')
              }
            }, (row: PageBookmark[]): string => JSON.stringify(row) +
              row.map((item: PageBookmark): string => bookmarkImage(this.filesDir, item) ? '1' : '0').join(''))
          }.width('100%').height('100%').scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
            .contentEndOffset(ThemeConstants.SPACE_XL + this.layout.bottomAvoidHeight +
              (this.selecting ? SELECTION_TOOLBAR_CLEARANCE : 0))
            .onAreaChange((_old: Area, area: Area): void => {
              const width = Number(area.width)
              if (width > 0) {
                this.listWidth = width
                this.columns = Math.max(3, Math.floor((width + ThemeConstants.SPACE_SM) / 112))
              }
            })
          if (this.active && this.selecting) {
            // A modifier on the full-screen custom component wraps the transparent
            // Stack in a hit-testable __Common__ that covers the bookmark tiles.
            ReaderSelectionToolbar({
              actions: this.actions, sheetFeedback: true, availableWidth: this.listWidth,
              countValue: String(this.selected.length), countCaption: AppStrings.get('page_bookmark_selected_caption'),
              countText: AppStrings.format('page_bookmark_selected', this.selected.length),
              blurEnabled: this.blurEnabled, bottomInset: this.layout.bottomAvoidHeight,
            })
          }
        }
      }.width('100%').height('100%')
    }
  }
}
