import { ThemeColorSettings } from '../settings/ThemeColorSettings'

/**
 * NextE design tokens — the SINGLE source of spacing / font-size / radius / color.
 *
 * Hard rule (mirrors V2Next): components NEVER hardcode pixel sizes, colors, or font
 * sizes. Prefer HarmonyOS system color tokens ($r('sys.color.*')) so light/dark follow
 * the platform automatically; brand-specific values are defined here. EH-domain palettes
 * (category colors, tag-namespace colors, favcat slot colors) live in EhSemanticColors.
 */
export class ThemeConstants {
  // Brand — user-selectable accent (ThemeColorSettings). A getter so every reader re-reads the @Trace color
  // and recolors when the user picks a new theme color; default 'system' returns $r('sys.color.brand').
  static get BRAND_PRIMARY(): ResourceColor {
    return ThemeColorSettings.currentColor()
  }
  static readonly BRAND_ACCENT: ResourceColor = $r('sys.color.font_secondary')
  // Readable text on a saturated/brand-colored surface (selected chips, badges). White both themes.
  static readonly TEXT_ON_BRAND: ResourceColor = $r('app.color.text_on_brand')
  // Readable text on a LIGHT accent fill. The synthetic favcat chips carry pastel accents (#B5A4A4 / #A99E68),
  // where white would wash out; fixed in both themes because it sits on a fixed accent fill, not a themed surface.
  static readonly TEXT_ON_LIGHT_ACCENT: ResourceColor = $r('app.color.text_on_light_accent')
  // Fallback heart color when a favorited gallery's favcat slot is unresolved (eros_fe default red).
  static readonly FAV_HEART_DEFAULT: ResourceColor = $r('app.color.fav_heart_default')

  // Text (semantic aliases over system tokens)
  static readonly TEXT_PRIMARY: ResourceColor = $r('sys.color.font_primary')
  static readonly TEXT_SECONDARY: ResourceColor = $r('sys.color.font_secondary')
  static readonly TEXT_TERTIARY: ResourceColor = $r('sys.color.font_tertiary')
  static readonly TEXT_LINK: ResourceColor = $r('sys.color.font_emphasize')
  static readonly BG_PRIMARY: ResourceColor = $r('sys.color.background_primary')
  static readonly BG_SUB: ResourceColor = $r('sys.color.ohos_id_color_sub_background')
  // Cover backdrop: the grey surface BEHIND a gallery cover (the loading placeholder and the letterbox
  // bars under a Contain-fitted off-aspect cover). Deliberately DISTINCT from card_background — the system
  // sub-background ≈ card_background in both themes, so an unloaded/short cover blended into the card and
  // read as "the card is cut in half". eros_fe CoverImg uses systemGrey5/6 here, never the card surface.
  static readonly COVER_PLACEHOLDER: ResourceColor = $r('app.color.cover_placeholder')
  static readonly DIVIDER: ResourceColor = $r('sys.color.ohos_id_color_list_separator')
  // Translucent black scrim for chrome drawn OVER full-bleed images (reader page counter,
  // future over-image controls). No system token fits an over-image scrim — V2Next hardcodes
  // it per page; this is the shared, reusable version of that literal.
  static readonly OVERLAY_SCRIM: ResourceColor = '#99000000'
  // Compact colored gallery tags sit over unpredictable cover art. Keep this shadow dark and tight;
  // it supplements the colored glyph without recreating the fuzzy halo of the rejected white outline.
  // A small white mix preserves the user's category hue while lifting dark colors off cover art.
  static readonly COMPACT_TAG_TEXT_SHADOW: ResourceColor = '#CC000000'
  static readonly COMPACT_TAG_TEXT_LIGHTEN_RATIO: number = 0.2
  static readonly READER_TAP_ZONE_PREVIOUS: ResourceColor = $r('app.color.reader_tap_zone_previous')
  static readonly READER_TAP_ZONE_NEXT: ResourceColor = $r('app.color.reader_tap_zone_next')
  static readonly READER_TAP_ZONE_MENU: ResourceColor = $r('app.color.reader_tap_zone_menu')
  static readonly READER_TAP_ZONE_LEFT: ResourceColor = $r('app.color.reader_tap_zone_left')
  static readonly READER_TAP_ZONE_RIGHT: ResourceColor = $r('app.color.reader_tap_zone_right')
  static readonly READER_BACKGROUND_BLACK: ResourceColor = '#FF000000'
  static readonly READER_BACKGROUND_GRAY: ResourceColor = '#FF303030'
  static readonly READER_BACKGROUND_WHITE: ResourceColor = '#FFFFFFFF'
  static readonly READER_FOREGROUND_LIGHT: ResourceColor = '#FFFFFFFF'
  static readonly READER_FOREGROUND_DARK: ResourceColor = '#FF000000'
  static readonly READER_FOREGROUND_LIGHT_SECONDARY: ResourceColor = '#CCFFFFFF'
  static readonly READER_FOREGROUND_DARK_SECONDARY: ResourceColor = '#B3000000'
  static readonly READER_CONTROL_LIGHT_TINT: ResourceColor = '#26FFFFFF'
  static readonly READER_CONTROL_DARK_TINT: ResourceColor = '#26000000'
  static readonly READER_PAGE_NUMBER_TEXT: ResourceColor = '#99FFFFFF'
  static readonly READER_PAGE_NUMBER_OUTLINE: ResourceColor = '#80000000'
  static readonly READER_PAGE_NUMBER_STROKE_WIDTH: number = 2.5
  static readonly READER_PAGE_NUMBER_BOTTOM_GAP: number = 8
  static readonly READER_ENHANCEMENT_STATUS_OPACITY: number = 0.72
  // A subtle over-image scrim improves contrast without covering the small enhancement glyph.
  static readonly READER_ENHANCEMENT_STATUS_BACKGROUND: ResourceColor = '#26000000'
  static readonly READER_ENHANCEMENT_STATUS_CONTAINER_SIZE: number = 24
  // Lock screen overlay: blur the app itself instead of replacing it with an opaque page.
  static readonly LOCK_OVERLAY_TINT: ResourceColor = '#4D808080'
  static readonly LOCK_OVERLAY_BLUR_RADIUS: number = 60
  // Floating frosted surfaces keep most of the sampled content visible while preserving text contrast
  // in both application color modes.
  static readonly FROSTED_SURFACE_LIGHT_TINT: ResourceColor = '#33FFFFFF'
  static readonly FROSTED_SURFACE_DARK_TINT: ResourceColor = '#33000000'
  static readonly FROSTED_SURFACE_DARK_BORDER: ResourceColor = '#33FFFFFF'
  static readonly FROSTED_SURFACE_BORDER_WIDTH: number = 0.5
  static readonly FROSTED_SURFACE_BLUR_RADIUS: number = 40

  // Spacing
  static readonly SPACE_XS: number = 4
  static readonly SPACE_SM: number = 8
  static readonly SPACE_MD: number = 12
  static readonly SPACE_LG: number = 16
  static readonly SPACE_XL: number = 24
  static readonly SPACE_XXL: number = 32

  // Font sizes
  static readonly FONT_SIZE_TINY: number = 10
  static readonly FONT_SIZE_TAG: number = 11
  static readonly FONT_SIZE_CAPTION: number = 12
  static readonly FONT_SIZE_META: number = 13
  static readonly FONT_SIZE_BODY: number = 14
  static readonly FONT_SIZE_LIST_ITEM: number = 13
  static readonly FONT_SIZE_TITLE: number = 16
  static readonly FONT_SIZE_HEADING: number = 18
  static readonly FONT_SIZE_H2: number = 22
  static readonly FONT_SIZE_H1: number = 24
  static readonly FONT_SIZE_DISPLAY: number = 28

  // System-symbol glyph scale
  static readonly SYMBOL_SIZE_TINY: number = 12
  static readonly SYMBOL_SIZE_COMPACT: number = 14
  static readonly SYMBOL_SIZE_ACTION: number = 18
  static readonly SYMBOL_SIZE_CONTROL: number = 20
  static readonly SYMBOL_SIZE_ROW: number = 22
  static readonly SYMBOL_SIZE_STANDARD: number = 24
  static readonly SYMBOL_SIZE_PROMINENT: number = 28
  static readonly SYMBOL_SIZE_FEATURE: number = 30
  static readonly SYMBOL_SIZE_LARGE: number = 32
  static readonly SYMBOL_SIZE_HERO: number = 36

  // Border radius
  static readonly RADIUS_SM: number = 4
  static readonly RADIUS_MD: number = 22
  static readonly RADIUS_CARD: number = 24
  static readonly RADIUS_ROUND: number = 999
  // Gallery list / waterfall tag chips: slightly rounder than tiny badges, but still compact.
  static readonly LIST_TAG_RADIUS: number = 6
  static readonly COMPACT_TAG_TEXT_SHADOW_RADIUS: number = 2
  // Detail header cover is inset inside the large card chrome: larger than compact thumbnails,
  // but intentionally smaller than the surrounding card radius.
  static readonly DETAIL_COVER_RADIUS: number = 16
  static readonly RADIUS_COVER: number = 12
  static readonly BOOKMARK_PAGE_BADGE_BG: ResourceColor = '#80000000'
  // Thumbnail/cover border radius — distinct from RADIUS_SM so thumb roundness can be tuned independently.
  static readonly THUMB_RADIUS: number = 8
  // Blur radius for the optional blurred cover background behind an off-aspect (Contain) cover. Only used
  // when the user enables blurringOfCoverBackground; the default fill is the cheaper color gradient.
  static readonly COVER_BG_BLUR_RADIUS: number = 40
  // Detail tag chip (namespace label + member tags, eros_fe TagButton borderRadius 8): a comfortably
  // rounded chip — RADIUS_SM(4) read as a flat box on the ~18px chip. CHIP_LINE_HEIGHT (eros_fe height
  // 1.3 over a 12px caption) + the chip's 4px vertical padding give it a comfortable, even-rounded height.
  static readonly CHIP_RADIUS: number = 8
  static readonly CHIP_LINE_HEIGHT: number = 16
  // Comfortable detail-chip vertical padding — the single source for the detail tag chips AND the detail
  // category/type badge, so the badge reads as a peer of the chip family instead of a thinner box. (The
  // dense LIST-card chips deliberately stay snugger at 3px; this token is the comfortable detail scale.)
  static readonly CHIP_PADDING_V: number = 4
  // Comment header badges (UP / community score): align with eros_fe's compact 18px pill grammar while
  // keeping NextE's theme-token styling centralized.
  static readonly COMMENT_BADGE_HEIGHT: number = 18
  static readonly COMMENT_BADGE_MIN_WIDTH: number = 18
  static readonly COMMENT_BADGE_PADDING_H: number = 7
  static readonly COMMENT_BADGE_RADIUS: number = 9
  static readonly COMMENT_QUOTE_RADIUS: number = 8
  // Full-comment inline references preserve their source aspect ratio inside this compact bounding box.
  static readonly COMMENT_INLINE_IMAGE_MAX_HEIGHT: number = 160
  static readonly COMMENT_INLINE_IMAGE_MAX_WIDTH: number = 120

  // Grouped list (SecondaryListScaffold / GroupedListSection / ConciseListRow — V2Next pattern)
  static readonly LIST_SECTION_INSET: number = 4
  static readonly LIST_ROW_RADIUS: number = 19
  static readonly LIST_ROW_TEXT_INDENT: number = 8
  // Dropdown values stay content-sized until this cap; without it a long selected value can consume the
  // HDS card's primary-text area and hide the setting title and description.
  static readonly LIST_ROW_DROPDOWN_VALUE_MAX_WIDTH: number = 144

  // Dimensions
  static readonly TITLE_BAR_HEIGHT: number = 56
  static readonly FLOAT_BAR_HEIGHT: number = 56
  // Keep crop and bookmark actions together instead of spreading them across the window.
  // Reserve the count separately so only the equal action slots shrink in a narrow parent.
  static readonly READER_TOOLBAR_INSET: number = ThemeConstants.SPACE_SM
  static readonly READER_TOOLBAR_ACTION_WIDTH: number = 58
  static readonly READER_TOOLBAR_COUNT_WIDTH: number = 68

  static readerToolbarWidth(actions: number, countWidth: number = 0): number {
    return 2 * ThemeConstants.READER_TOOLBAR_INSET + actions * ThemeConstants.READER_TOOLBAR_ACTION_WIDTH + countWidth
  }

  static readonly FOOTER_HEIGHT: number = 48
  static readonly BUTTON_HEIGHT: number = 46 // primary action buttons (reader/detail Read, etc.)
  // Compact form fields in the ported provider and translation settings (KomaFormTextField).
  static readonly COMPACT_FORM_INPUT_HEIGHT: number = 40
  static readonly LIST_ROW_ACTION_SIZE: number = 32
  static readonly SEARCH_FIELD_HEIGHT: number = 40
  static readonly SYSTEM_SYMBOL_GRID_MIN_WIDTH: number = 112
  static readonly SYSTEM_SYMBOL_CARD_HEIGHT: number = 112
  static readonly SYSTEM_SYMBOL_GLYPH_SIZE: number = 36
  static readonly ACCOUNT_AVATAR_SIZE: number = 44
  static readonly DOWNLOAD_TASK_COVER_WIDTH: number = 78
  static readonly DOWNLOAD_TASK_COVER_HEIGHT: number = 110
  static readonly DOWNLOAD_TASK_CARD_RADIUS: number = ThemeConstants.RADIUS_CARD
  static readonly DOWNLOAD_TASK_CARD_PADDING: number = ThemeConstants.SPACE_SM
  // Inner cover radius follows the concentric-corner rule: outer radius minus the cover inset.
  static readonly DOWNLOAD_TASK_COVER_RADIUS: number =
    ThemeConstants.DOWNLOAD_TASK_CARD_RADIUS - ThemeConstants.DOWNLOAD_TASK_CARD_PADDING
  static readonly DOWNLOAD_TASK_ACTION_SIZE: number = 32
  static readonly DOWNLOAD_TASK_ACTION_BUTTON_SIZE: number =
    ThemeConstants.DOWNLOAD_TASK_ACTION_SIZE - ThemeConstants.SPACE_XS
  static readonly DOWNLOAD_TASK_PROGRESS_HEIGHT: number = 4
  static readonly ARCHIVER_BALANCE_BADGE_SIZE: number = 18
  // Segment plate height for the shared NextESegmentedControl, copied from Koma's ThemeConstants.
  // Koma's BUTTON_HEIGHT (40) is what its segment uses; NextE's BUTTON_HEIGHT (46) is reserved for
  // primary action buttons, so the segment keeps its own named height.
  static readonly SEGMENT_CONTROL_HEIGHT: number = 40
  // Compact width for two-item segmented controls hosted in title bars, matching the V2Next HDS pattern.
  static readonly COMPACT_SEGMENT_BUTTON_WIDTH: number = 216
  // HDS defaults its split navigation bar to 240vp, which is too narrow for NextE's gallery cards,
  // source selector and five-tab bar on the 1077vp tablet baseline. The primary pane starts at 320vp,
  // while HDS's range plus the 320vp content minimum lets the user drag either pane up to the other
  // pane's usable edge on every wide display.
  static readonly TABLET_PRIMARY_PANE_WIDTH: number = 320
  static readonly TABLET_PRIMARY_PANE_MIN_WIDTH: number = 320
  static readonly TABLET_DETAIL_MIN_WIDTH: number = 320
  // GalleryDetail only composes metadata and the full preview browser side by side when both equal
  // panes can retain a 360vp content surface. Below that it keeps the established compact detail.
  static readonly GALLERY_DETAIL_SPLIT_MIN_WIDTH: number = 720
  // Gallery list card rhythm. eros_fe uses kFixedHeight=204 and, on non-phone layouts, cover width =
  // 0.7 * kFixedHeight = 142.8; narrow phone-like panes still derive cover width from contentWidth / 3.
  static readonly LIST_CARD_FIXED_HEIGHT: number = 204
  static readonly LIST_CARD_WIDE_COVER_WIDTH: number = 142.8
  static readonly LIST_CARD_COVER_ASPECT: number = 0.71
  // Detail-header action row: the Read pill and the favourite block share this height + vertical center
  // so they read as one coordinated family (eros_fe: Read filled pill is primary, favourite heart is the
  // secondary bare-icon to its left). ACTION_FAV_ICON is the favourite heart glyph, a peer to the pill.
  static readonly ACTION_HEIGHT: number = 36
  // Standalone text actions keep a horizontal footprint even with a one-character label.
  static readonly TEXT_ACTION_HEIGHT: number = 40
  static readonly TEXT_ACTION_MIN_WIDTH: number = 120
  static readonly TEXT_ACTION_HORIZONTAL_PADDING: number = 24
  static readonly ACTION_FAV_ICON: number = 18
  static readonly DETAIL_ACTION_CHIP_HEIGHT: number = 28
  static readonly DETAIL_ACTION_CHIP_GAP: number = 2
  static readonly LOADING_SIZE: number = 32
  static readonly LOADING_SIZE_SMALL: number = 24
  static readonly LOADING_SIZE_LARGE: number = 40
  static readonly INDICATOR_SIZE: number = 28
  static readonly THUMB_ASPECT: number = 1.414 // EH cover/thumbnail default H:W ≈ √2 (A-series)
  // Min comfortable preview-thumbnail column width (vp). The detail inline grid + the all-thumbnails
  // page derive their column count from the pane width and this min (eros_fe max-cross-axis-extent),
  // so narrow panes stay readable and wider panes scale up — never a hardcoded column count.
  static readonly PREVIEW_THUMB_MIN_W: number = 90
  // Gallery browsing grid: compact phone-first wall. The native repeat template derives columns from
  // the pane width while keeping ordinary phone panes in the intended compact browsing density.
  static readonly GALLERY_GRID_MIN_W: number = 106
  static readonly GALLERY_WATERFALL_MIN_W: number = 160
  static readonly GALLERY_WATERFALL_COMPACT_MIN_W: number = 160
  static readonly GALLERY_COVER_WALL_MIN_W: number = 120
  static readonly GALLERY_GRID_GAP: number = 6
  // Clamp for the pinch-zoom / slider column min-width override (vp). Mirrors eros_n's 80–300 extent range.
  static readonly GALLERY_COL_MIN_W_FLOOR: number = 80
  static readonly GALLERY_COL_MIN_W_CEIL: number = 300
  static readonly SIMPLE_THUMB_W: number = 72
  static readonly SIMPLE_THUMB_H: number = 102
  static readonly SIMPLE_DIVIDER: number = 0.5
  // Compact grid cards are much narrower than list/detail/settings cards, so they keep the pre-large-card
  // radius instead of inheriting RADIUS_CARD(24).
  static readonly GALLERY_GRID_CARD_RADIUS: number = 16
  static readonly GALLERY_GRID_COVER_RATIO: number = 0.7
  static readonly GALLERY_GRID_INFO_HEIGHT: number = 66
  static readonly GALLERY_GRID_TITLE_HEIGHT: number = 40
  static readonly GALLERY_GRID_META_HEIGHT: number = 18

  // Line heights
  static readonly LINE_HEIGHT_TITLE: number = 22
  static readonly LINE_HEIGHT_BODY: number = 20

  // Animations
  static readonly ANIM_DURATION: number = 400
  static readonly ANIM_STATE_RESET_MS: number = 420
  static readonly ANIM_DONE_DELAY_MS: number = 200
}
