import { ComponentContent, UIContext } from '@kit.ArkUI'
import { BottomBuilderParams, BottomBuilderShowType } from '@kit.UIDesignKit'
import { AppSearchField } from './AppSearchField'
import { AppStrings } from '../i18n/AppStrings'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { ContentSidePadding, CutoutRect, viewportFromArea } from '../utils/ContentCutout'
import { ThemeConstants } from '../theme/ThemeConstants'

export const SEARCH_TITLE_HEIGHT: number = ThemeConstants.TITLE_BAR_HEIGHT + ThemeConstants.SPACE_SM

/** Each route or sheet owns its search state and stable native title-bar input. */
@ObservedV2
export class AppSearchTitleState {
  @Trace keyword: string = ''
  @Trace submitSeq: number = 0
  @Trace seedSeq: number = 0
  @Trace focusOnAppear: boolean = false
  readonly placeholder: ResourceStr
  private readonly onChange?: () => void
  private content?: ComponentContent<AppSearchTitleState>

  constructor(placeholder: ResourceStr = $r('app.string.search_placeholder'), onChange?: () => void) {
    this.placeholder = placeholder
    this.onChange = onChange
  }

  change(keyword: string): void {
    if (this.keyword !== keyword) {
      this.keyword = keyword
      this.onChange?.()
    }
  }

  slot(context: UIContext): BottomBuilderParams {
    // Keep the same AppSearchField across title, search result and material updates so focus survives.
    if (this.content === undefined || this.content.isDisposed()) {
      this.content = new ComponentContent<AppSearchTitleState>(
        context, wrapBuilder<[AppSearchTitleState]>(AppSearchTitleContent), this,
      )
    }
    return {
      builderComponent: this.content,
      height: SEARCH_TITLE_HEIGHT,
      showType: BottomBuilderShowType.DIRECTLY_SHOW,
    } as BottomBuilderParams
  }

  dispose(): void {
    this.content?.dispose()
    this.content = undefined
  }
}

@ComponentV2
struct AppSearchTitleField {
  @Param fieldState: AppSearchTitleState = new AppSearchTitleState();
  @Local private fieldText: string = '';
  @Local private layout: LayoutSafeAreaState = connectLayoutSafeArea();
  @Local private viewport: CutoutRect | undefined = undefined;

  aboutToAppear(): void {
    this.fieldText = this.fieldState.keyword
  }

  @Monitor('fieldState.seedSeq')
  onSeed(): void {
    this.fieldText = this.fieldState.keyword
  }

  private sides(): ContentSidePadding {
    const base: number = ThemeConstants.SPACE_LG
    return this.viewport ? this.layout.sidePadding(base, this.viewport, false) : { left: base, right: base }
  }

  build() {
    Row() {
      AppSearchField({
        text: this.fieldText,
        placeholder: this.fieldState.placeholder,
        // Manual Search opens focus the field; action-seeded searches render results first without IME.
        autoFocus: this.fieldState.focusOnAppear,
        searchButtonText: AppStrings.get('tab_search'),
        useSystemMaterial: true,
        onTextChange: (value: string) => {
          this.fieldText = value
          this.fieldState.change(value)
        },
        onSubmit: (value: string) => {
          this.fieldText = value
          this.fieldState.change(value)
          this.fieldState.submitSeq = this.fieldState.submitSeq + 1
        },
      }).layoutWeight(1)
    }
    .width('100%')
    .height(SEARCH_TITLE_HEIGHT)
    .alignItems(VerticalAlign.Center)
    .padding({
      left: this.sides().left,
      right: this.sides().right,
      bottom: ThemeConstants.SPACE_SM,
    })
    .onAreaChange((_old: Area, area: Area) => { this.viewport = viewportFromArea(area) })
  }
}
@Builder
function AppSearchTitleContent(state: AppSearchTitleState) {
  AppSearchTitleField({ fieldState: state })
}
