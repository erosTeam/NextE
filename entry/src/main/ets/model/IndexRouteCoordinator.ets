export type IndexDestinationFamily =
  'galleryDetail' |
  'galleryInfo' |
  'galleryTorrents' |
  'galleryArchiver' |
  'galleryWeb' |
  'search' |
  'ehLogin' |
  'ehCookieImport' |
  'ehPasswordLogin' |
  'myTags' |
  'history' |
  'favoriteSelector' |
  'tabManager' |
  'tabEdit' |
  'allThumbnails' |
  'galleryComments' |
  'ehSettings' |
  'ehProfileSettings' |
  'account' |
  'accountLogin' |
  'accountCookie' |
  'layoutSettings' |
  'columnDensity' |
  'thumbnailColumnDensity' |
  'cacheSettings' |
  'readerPresets' |
  'readerSettings' |
  'readerSuperResolutionModels' |
  'downloadSettings' |
  'searchSettings' |
  'localBlockSettings' |
  'imageBlockSettings' |
  'tagTranslationSettings' |
  'commentTranslationSettings' |
  'comicTranslationSettings' |
  'toriiWholePageLiveEvaluation' |
  'mangaRenderingServiceSettings' |
  'llmSourceManager' |
  'llmSourceDetail' |
  'llmSourceModels' |
  'llmModelPicker' |
  'textTranslationPromptProfiles' |
  'textTranslationPromptProfileDetail' |
  'syncSettings' |
  'webDavSyncSettings' |
  'advancedSettings' |
  'securitySettings' |
  'about' |
  'systemSymbolBrowser' |
  'imagePageRouteError' |
  'coverFallbackProbe' |
  'readerGestureProbe'

export class IndexRouteCoordinator {
  private static readonly DESTINATION_FAMILIES: Record<string, IndexDestinationFamily> = {
    'GalleryDetail': 'galleryDetail',
    'GalleryInfo': 'galleryInfo',
    'GalleryTorrents': 'galleryTorrents',
    'GalleryArchiver': 'galleryArchiver',
    'GalleryWeb': 'galleryWeb',
    'Search': 'search',
    'EhLogin': 'ehLogin',
    'EhCookieImport': 'ehCookieImport',
    'EhPasswordLogin': 'ehPasswordLogin',
    'MyTags': 'myTags',
    'History': 'history',
    'FavoriteSelector': 'favoriteSelector',
    'TabManager': 'tabManager',
    'TabEdit': 'tabEdit',
    'AllThumbnails': 'allThumbnails',
    'GalleryComments': 'galleryComments',
    'EhSettings': 'ehSettings',
    'EhProfileSettings': 'ehProfileSettings',
    'Account': 'account',
    'AccountLogin': 'accountLogin',
    'AccountCookie': 'accountCookie',
    'LayoutSettings': 'layoutSettings',
    'ColumnDensity': 'columnDensity',
    'ThumbnailColumnDensity': 'thumbnailColumnDensity',
    'CacheSettings': 'cacheSettings',
    'ReaderPresets': 'readerPresets',
    'ReaderSettings': 'readerSettings',
    'ReaderSuperResolutionModels': 'readerSuperResolutionModels',
    'DownloadSettings': 'downloadSettings',
    'SearchSettings': 'searchSettings',
    'LocalBlockSettings': 'localBlockSettings',
    'ImageBlockSettings': 'imageBlockSettings',
    'TagTranslationSettings': 'tagTranslationSettings',
    'CommentTranslationSettings': 'commentTranslationSettings',
    'ComicTranslationSettings': 'comicTranslationSettings',
    'ToriiWholePageLiveEvaluation': 'toriiWholePageLiveEvaluation',
    'MangaRenderingServiceSettings': 'mangaRenderingServiceSettings',
    'LlmSourceManager': 'llmSourceManager',
    'LlmSourceDetail': 'llmSourceDetail',
    'LlmSourceModels': 'llmSourceModels',
    'LlmModelPicker': 'llmModelPicker',
    'TextTranslationPromptProfiles': 'textTranslationPromptProfiles',
    'TextTranslationPromptProfileDetail': 'textTranslationPromptProfileDetail',
    'SyncSettings': 'syncSettings',
    'WebDavSyncSettings': 'webDavSyncSettings',
    'AdvancedSettings': 'advancedSettings',
    'SecuritySettings': 'securitySettings',
    'About': 'about',
    'SystemSymbolBrowser': 'systemSymbolBrowser',
    'ImagePageRouteError': 'imagePageRouteError',
    'CoverFallbackProbe': 'coverFallbackProbe',
    'ReaderGestureProbe': 'readerGestureProbe',
  }

  static family(name: string): IndexDestinationFamily | null {
    const family: IndexDestinationFamily | undefined =
      IndexRouteCoordinator.DESTINATION_FAMILIES[(name || '').trim()]
    return family ? family : null
  }
}
