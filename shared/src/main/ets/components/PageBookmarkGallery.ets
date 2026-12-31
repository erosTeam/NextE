import { common } from '@kit.AbilityKit'
import { deviceInfo } from '@kit.BasicServicesKit'
import { ThemeConstants } from '../theme/ThemeConstants'
import { AppStrings } from '../i18n/AppStrings'
import { AppPrompt } from '../utils/AppPrompt'
import { PageBookmark, bookmarkImage } from '../storage/PageBookmarkFiles'
import { PageBookmarkRepository, pageBookmarkChanges } from '../storage/PageBookmarkRepository'
import { AppModalScaffold } from './AppModalScaffold'

const BOOKMARK_ACTION_LABEL: LabelStyle = {
  maxLines: 2,
  minFontSize: ThemeConstants.FONT_SIZE_TINY,
  maxFontSize: ThemeConstants.FONT_SIZE_META,
  heightAdaptivePolicy: TextHeightAdaptivePolicy.MIN_FONT_SIZE_FIRST,
  textAlign: TextAlign.Center,
}

class BookmarkBarMaterial implements AttributeModifier<CommonAttribute> {
  applyNormalAttribute(control: CommonAttribute): void {
    if (deviceInfo.apiAvailable('26.0.0')) {
      control.systemMaterial(AppPrompt.surfaceSystemMaterial())
    } else {
      control.backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
    }
  }
}

@ComponentV2
export struct PageBookmarkGallery {
  @Param marks: PageBookmark[] = []
  @Event openPage: (mark: PageBookmark) => void = () => {}
  @Event close: () => void = () => {}
  @Local private selected: number[] = []
  @Local private selecting: boolean = false
  @Local private busy: boolean = false
  @Local private menuIndex: number = -1
  @Local private columns: number = 3
  private scroller: Scroller = new Scroller()
  private filesDir: string = ''

  aboutToAppear(): void {
    this.filesDir = (this.getUIContext().getHostContext() as common.UIAbilityContext).filesDir
  }

  @Monitor('marks')
  private reconcile(): void {
    const pages = new Set(this.marks.map((mark: PageBookmark): number => mark.pageIndex))
    this.selected = this.selected.filter((index: number): boolean => pages.has(index))
    if (!pages.has(this.menuIndex)) this.menuIndex = -1
    if (!pages.size) this.finish()
  }

  private finish(): void {
    this.selecting = false
    this.selected = []
  }

  private tap(mark: PageBookmark): void {
    if (this.busy || this.menuIndex >= 0) return
    if (!this.selecting) {
      this.openPage(mark)
      return
    }
    this.selected = this.selected.includes(mark.pageIndex) ?
      this.selected.filter((index: number): boolean => index !== mark.pageIndex) : this.selected.concat(mark.pageIndex)
  }

  private async remove(marks: PageBookmark[]): Promise<void> {
    if (this.busy || pageBookmarkChanges.restoring || !marks.length) return
    this.busy = true
    try {
      await PageBookmarkRepository.remove(this.getUIContext().getHostContext() as common.UIAbilityContext, marks)
      this.finish()
    } catch (_) {
      this.getUIContext().getPromptAction().showToast({ message: AppStrings.get('page_bookmark_failed') })
    } finally { this.busy = false }
  }

  @Builder
  private PageMenu(mark: PageBookmark) {
    Menu() {
      MenuItem({ content: AppStrings.get('page_bookmark_jump') })
        .onClick((): void => { this.menuIndex = -1; this.openPage(mark) })
      MenuItem({ content: AppStrings.get('download_select') })
        .onClick((): void => {
          this.menuIndex = -1
          this.selected = [mark.pageIndex]
          this.selecting = true
        })
      MenuItem({ content: AppStrings.get('common_delete') })
        .onClick((): void => { this.menuIndex = -1; void this.remove([mark]) })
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
      }
      Text('P' + (mark.pageIndex + 1))
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontWeight(FontWeight.Medium)
        .fontColor(ThemeConstants.TEXT_ON_BRAND).backgroundColor(ThemeConstants.BOOKMARK_PAGE_BADGE_BG)
        .borderRadius(ThemeConstants.RADIUS_ROUND)
        .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM, top: 2, bottom: 2 })
        .margin(ThemeConstants.SPACE_XS)
      if (this.selecting) {
        Column() {
          SymbolGlyph(this.selected.includes(mark.pageIndex) ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.circle'))
            .fontSize(ThemeConstants.FONT_SIZE_H2)
            .fontColor([this.selected.includes(mark.pageIndex) ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_SECONDARY])
            .backgroundColor(ThemeConstants.BG_PRIMARY).borderRadius(ThemeConstants.RADIUS_ROUND)
        }.alignItems(HorizontalAlign.End).width('100%').height('100%').padding(ThemeConstants.SPACE_XS)
          .hitTestBehavior(HitTestMode.None)
      }
      // The outer columns are clipped at the viewport. Paint the whole stroke inside each tile.
      if (this.selecting && this.selected.includes(mark.pageIndex)) {
        Column().width('100%').height('100%')
          .border({ width: 2, color: ThemeConstants.BRAND_PRIMARY, radius: ThemeConstants.RADIUS_COVER })
          .hitTestBehavior(HitTestMode.None)
      }
    }.layoutWeight(1).aspectRatio(0.75).clip(true).borderRadius(ThemeConstants.RADIUS_COVER)
      .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
      .accessibilityText('P' + (mark.pageIndex + 1))
      .onClick((): void => { this.tap(mark) })
      .gesture(LongPressGesture().onAction((): void => {
        if (!this.selecting && !this.busy) this.menuIndex = mark.pageIndex
      }))
      .bindContextMenu(this.menuIndex === mark.pageIndex && !this.selecting, this.PageMenu(mark), this.menuOptions(mark))
  }

  private menuOptions(mark: PageBookmark): ContextMenuOptions {
    const options: ContextMenuOptions = {
      onDisappear: (): void => { if (this.menuIndex === mark.pageIndex) this.menuIndex = -1 },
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

  @Builder
  private SelectionBar() {
    Row() {
      Text(AppStrings.format('page_bookmark_selected', this.selected.length))
        .width(ThemeConstants.READER_TOOLBAR_COUNT_WIDTH).fontColor(ThemeConstants.TEXT_PRIMARY)
        .maxLines(2).minFontSize(ThemeConstants.FONT_SIZE_TINY).maxFontSize(ThemeConstants.FONT_SIZE_META)
        .heightAdaptivePolicy(TextHeightAdaptivePolicy.MIN_FONT_SIZE_FIRST).textAlign(TextAlign.Center)
      Button(AppStrings.get(this.selected.length === this.marks.length ? 'download_deselect_all' : 'download_select_all'))
        .buttonStyle(ButtonStyleMode.TEXTUAL).labelStyle(BOOKMARK_ACTION_LABEL).layoutWeight(1)
        .padding(0).onClick((): void => {
          this.selected = this.selected.length === this.marks.length ? [] :
            this.marks.map((mark: PageBookmark): number => mark.pageIndex)
        })
      Button(AppStrings.get('common_delete'))
        .buttonStyle(ButtonStyleMode.TEXTUAL).labelStyle(BOOKMARK_ACTION_LABEL).layoutWeight(1)
        .padding(0).fontColor(Color.Red)
        .enabled(this.selected.length > 0).onClick((): void => {
          void this.remove(this.marks.filter((mark: PageBookmark): boolean => this.selected.includes(mark.pageIndex)))
        })
      Button(AppStrings.get('page_bookmark_done'))
        .buttonStyle(ButtonStyleMode.TEXTUAL).labelStyle(BOOKMARK_ACTION_LABEL).layoutWeight(1)
        .padding(0).onClick((): void => { this.finish() })
    }.width(ThemeConstants.readerToolbarWidth(3, ThemeConstants.READER_TOOLBAR_COUNT_WIDTH))
      .constraintSize({ maxWidth: '100%' }).height(ThemeConstants.TITLE_BAR_HEIGHT)
      .padding({ left: ThemeConstants.READER_TOOLBAR_INSET, right: ThemeConstants.READER_TOOLBAR_INSET })
      .borderRadius(ThemeConstants.RADIUS_ROUND).attributeModifier(new BookmarkBarMaterial())
      .margin({ bottom: ThemeConstants.SPACE_SM }).enabled(!this.busy)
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
            .contentEndOffset(ThemeConstants.SPACE_XL + (this.selecting ? ThemeConstants.TITLE_BAR_HEIGHT : 0))
            .onAreaChange((_old: Area, area: Area): void => {
              const width = Number(area.width)
              if (width > 0) this.columns = Math.max(3, Math.floor((width + ThemeConstants.SPACE_SM) / 112))
            })
          if (this.selecting) {
            this.SelectionBar()
          }
        }
      }.width('100%').height('100%')
    }
  }
}
