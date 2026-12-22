import { AppStorageV2 } from '@kit.ArkUI'

export enum GalleryDetailTransitionMode {
  SYSTEM = 'system',
  SEAMLESS = 'seamless',
  COVER_EXPAND = 'coverExpand',
}

/** Persisted preferences for GalleryDetail and Reader thumbnail transitions. */
@ObservedV2
export class GalleryDetailTransitionSettingsState {
  // Default synced from Koma CURRENT_STATUS #359: cover expansion is the default effect. Explicit
  // saved choices still win; `restore` never migrates them to this default.
  @Trace mode: string = GalleryDetailTransitionMode.COVER_EXPAND
  @Trace readerThumbnailEnabled: boolean = true
}

const GALLERY_DETAIL_TRANSITION_SETTINGS_KEY: string = 'v2_galleryDetailTransitionSettings'

export function connectGalleryDetailTransitionSettings(): GalleryDetailTransitionSettingsState {
  return AppStorageV2.connect(
    GalleryDetailTransitionSettingsState,
    GALLERY_DETAIL_TRANSITION_SETTINGS_KEY,
    () => new GalleryDetailTransitionSettingsState(),
  )!
}
