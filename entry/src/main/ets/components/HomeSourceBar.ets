import { connectLayoutSafeArea, CutoutRect, LayoutSafeAreaState, viewportFromArea } from 'shared'
import {
  AuthState,
  connectAuth,
  connectHomeSourceVisualIndex,
  TabVisualIndexState,
  SubTabBar,
  SubTabCapsuleSurface,
  ImmersiveMaterialSettingsState,
  connectImmersiveMaterialSettings,
  TabItem,
  CustomProfilesState,
  connectCustomProfiles,
  CustomProfile,
  connectNavStack,
  ThemeConstants,
  SafeModeState,
  connectSafeMode,
  ThemeDisplayState,
  connectThemeDisplay,
  SubtabTransitionBridge,
  SUBTAB_TRANSITION_SCOPE_HOME,
  SubTabStyleSettings,
  SubTabStyleState,
  connectSubTabStyle,
} from 'shared'

/**
 * Gallery-tab source switcher, PINNED in the HDS title bar via a `bottomBuilder` (V2Next FeedPills
 * pattern) — never a scrolling list item. 默认 (front page) + 热门 (popular) always show; 订阅 (watched)
 * only when logged in (its tab list must match HomePage.visibleSources()).
 *
 * The indicator is the shared SubTabBar's sliding underline, driven by the per-frame visual index that
 * HomePage's retained Swiper publishes — so the bar tracks the finger/page swipe instead of jumping on
 * settle. A tap requests the host's native transition; the selected profile is published after it settles.
 */
@ComponentV2
export struct HomeSourceBar {
  @Local profiles: CustomProfilesState = connectCustomProfiles();
  @Local auth: AuthState = connectAuth();
  @Local visual: TabVisualIndexState = connectHomeSourceVisualIndex();
  @Local safeMode: SafeModeState = connectSafeMode();
  @Local themeDisplay: ThemeDisplayState = connectThemeDisplay();
  @Local tabStyle: SubTabStyleState = connectSubTabStyle();
  @Local private immersiveMaterial: ImmersiveMaterialSettingsState = connectImmersiveMaterialSettings();

  // Must mirror HomePage.visibleSources() order so the visual index lines up with the right tab:
  // non-hidden profiles, login-gated (watched/favorite need an account). The TabItem label is the
  // profile name (a plain string), so a rename produces a new label → SubTabBar redraws.
  private tabs(): TabItem[] {
    const items: TabItem[] = []
    this.profiles.profiles.forEach((p: CustomProfile) => {
      if (!p.hidden && !(p.requiresLogin() && !this.auth.isLogin)) {
        items.push(new TabItem(p.uuid, p.name))
      }
    })
    return items
  }

  private selectedIndex(): number {
    const items: TabItem[] = this.tabs()
    const index: number = items.findIndex((item: TabItem) => item.key === this.profiles.selectedUuid)
    return index < 0 ? 0 : index
  }

  private themeTracked(color: ResourceColor): ResourceColor {
    return this.themeDisplay.effectiveDark ? color : color
  }

  private isCapsule(): boolean {
    return SubTabStyleSettings.isCapsule(this.tabStyle.style)
  }

  @Local private layout: LayoutSafeAreaState = connectLayoutSafeArea();
  @Local private viewport: CutoutRect | undefined = undefined;

  build() {
    Row() {
      SubTabBar({
        tabs: this.tabs(),
        visualIndex: this.visual.value,
        selectedIndex: this.selectedIndex(),
        fadeCapsuleEdges: !this.safeMode.restricted(),
        onSelect: (index: number) => {
          const items: TabItem[] = this.tabs()
          if (index >= 0 && index < items.length && items[index].key !== this.profiles.selectedUuid) {
            SubtabTransitionBridge.request(SUBTAB_TRANSITION_SCOPE_HOME, items[index].key)
          }
        },
      })
        .layoutWeight(1)
      // Pinned trailing affordance to manage tabs (outside the scroll so it never scrolls away).
      // Top-aligned (alignSelf) so the chip sits on the same line as the top-aligned tab labels — only
      // the chip moves; the SubTabBar position is untouched.
      if (!this.safeMode.restricted()) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.list_square'))
            .fontSize(ThemeConstants.FONT_SIZE_TITLE)
            .fontColor([this.themeTracked($r('sys.color.font_secondary'))])
        }
        .width(28)
        .height(28)
        .margin({
          left: this.isCapsule() ? 0 : ThemeConstants.SPACE_XS,
          right: this.isCapsule() ? ThemeConstants.SPACE_MD : ThemeConstants.SPACE_SM,
        })
        .attributeModifier(new SubTabCapsuleSurface(this.isCapsule(), this.immersiveMaterial.level))
        .backgroundColor(this.isCapsule() ? this.themeTracked(SubTabCapsuleSurface.fill()) : Color.Transparent)
        .alignSelf(this.isCapsule() ? ItemAlign.Center : ItemAlign.Start)
        // Fine nudge so the chip's center matches the top-aligned tab labels' baseline exactly.
        .offset({ y: this.isCapsule() ? 0 : -2 })
        .onClick(() => {
          connectNavStack().stack.pushPathByName('TabManager', null)
        })
      }
    }
    .width('100%')
    .padding(this.viewport ? this.layout.sidePadding(0, this.viewport, false) : { left: 0, right: 0 })
    .onAreaChange((_old: Area, area: Area) => { this.viewport = viewportFromArea(area) })
    .height('100%')
    .alignItems(VerticalAlign.Center)
  }
}
@Builder
export function HomeSourceBarCCBuilder(_arg: Object) {
  HomeSourceBar()
}
