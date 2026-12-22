import galleryCatalogTrial from './GalleryCatalogTrial.test'
import galleryDetailParserTest from './GalleryDetailParser.test'
import gallerySplitTransitionTest from './GallerySplitTransition.test'
import galleryPinchColumnMotionTest, {
  galleryPinchSequenceTest,
  galleryPinchGridSequenceTest,
  galleryPinchTopTest,
  galleryPinchPrefsVerifyTest,
  galleryPinchMenuSwitchTest,
  galleryPinchInterruptTest,
} from './GalleryPinchColumnMotion.test'
import galleryPinchSmokeTest from './GalleryPinchSmoke.test'
import readerLabReflowTest from './ReaderLabReflow.test'
import readerChromeTest from './ReaderChrome.test'
import readerPagingAxisTest from './ReaderPagingAxis.test'
import readerSpreadLayoutTest from './ReaderSpreadLayout.test'
import readerInitialPolicyTest from './ReaderInitialPolicy.test'
import readerThumbnailInitialPolicyTest from './ReaderThumbnailInitialPolicy.test'
import readerTapZonesTest from './ReaderTapZones.test'
import readerPageNumberTest from './ReaderPageNumber.test'
import readerThumbnailRailTest from './ReaderThumbnailRail.test'
import readerSliderLifecycleTest from './ReaderSliderLifecycle.test'
import readerThumbnailRetryTest from './ReaderThumbnailRetry.test'
import readerVolumeKeysTest from './ReaderVolumeKeys.test'
import readerImageShareTest from './ReaderImageShare.test'
import readerImageInformationTest from './ReaderImageInformation.test'
import readerThumbnailEntryTest from './ReaderThumbnailEntry.test'
import readProgressStateTest from './ReadProgressState.test'
import readerImagePrioritySchedulerTest from './ReaderImagePriorityScheduler.test'
import commentTranslationQueueSchedulerTest from './CommentTranslationQueueScheduler.test'
import commentTranslationMemoryCacheTest from './CommentTranslationMemoryCache.test'
import commentTranslationCacheEpochTest from './CommentTranslationCacheEpoch.test'
import commentReferenceSnapshotCacheTest from './CommentReferenceSnapshotCache.test'
import imageResolveMemoryCacheTest from './ImageResolveMemoryCache.test'
import gallerySeedSchedulerTest from './GallerySeedScheduler.test'
import imageBlockThumbnailHashMemoryCacheTest from './ImageBlockThumbnailHashMemoryCache.test'
import imageBlockThumbnailHashQueueSchedulerTest from './ImageBlockThumbnailHashQueueScheduler.test'
import coverColorResourceBoundsTest from './CoverColorResourceBounds.test'
import preloadedGalleryListMemoryCacheTest from './PreloadedGalleryListMemoryCache.test'
import recentGalleryDetailMemoryCacheTest from './RecentGalleryDetailMemoryCache.test'
import galleryDetailCacheMigrationTest from './GalleryDetailCacheMigration.test'
import userTagStoreInlineCacheTest from './UserTagStoreInlineCache.test'
import userTagRequestFenceTest from './UserTagRequestFence.test'
import cookieJarRefreshIdentityTest from './CookieJarRefreshIdentity.test'
import siteModeRequestFenceTest from './SiteModeRequestFence.test'
import ehProfileSettingsRequestFenceTest from './EhProfileSettingsRequestFence.test'
import userProfileRequestFenceTest from './UserProfileRequestFence.test'
import ehProfileSelectionCookieTest from './EhProfileSelectionCookie.test'
import diagnosticsLogFileSinkTest from './DiagnosticsLogFileSink.test'
import imageBlockPreviewCacheMaintenanceTest from './ImageBlockPreviewCacheMaintenance.test'
import cachedImageFileMaintenanceTest from './CachedImageFileMaintenance.test'
import searchFilterPersistSchedulerTest from './SearchFilterPersistScheduler.test'
import webDavConfigPersistSchedulerTest from './WebDavConfigPersistScheduler.test'
import webDavManifestWriteGuardTest from './WebDavManifestWriteGuard.test'
import downloadQueueRestoreReconcilerTest from './DownloadQueueRestoreReconciler.test'
import downloadQueueTaskProjectionTest from './DownloadQueueTaskProjection.test'
import favoritesTagTranslationRaceTest from './FavoritesTagTranslationRace.test'
import readerSessionCacheStateTest from './ReaderSessionCacheState.test'
import basicDataSourceChangeNotificationTest from './BasicDataSourceChangeNotification.test'
import customProfilesPersistSchedulerTest from './CustomProfilesPersistScheduler.test'
import customProfileSyncSemanticsTest from './CustomProfileSyncSemantics.test'
import allThumbnailsTailAppendTest from './AllThumbnailsTailAppend.test'
import galleryListMutationTargetedUpdateTest from './GalleryListMutationTargetedUpdate.test'
import galleryResumeBatchTest from './GalleryResumeBatch.test'
import listTagTranslationMutationRaceTest from './ListTagTranslationMutationRace.test'
import readerImageLoadPresentationTest from './ReaderImageLoadPresentation.test'
import readerImageLoadPriorityTest from './ReaderImageLoadPriority.test'
import gallerySeedDetailRefreshGateTest from './GallerySeedDetailRefreshGate.test'
import readerImageSourceRequestGateTest from './ReaderImageSourceRequestGate.test'
import readerSessionRequestGateTest from './ReaderSessionRequestGate.test'
import readerComicTranslationAutoPolicyTest from './ReaderComicTranslationAutoPolicy.test'
import readerThumbnailGeometryTest from './ReaderThumbnailGeometry.test'
import readerPageCropDetectorTest from './ReaderPageCropDetector.test'
import imageResolveSourceGateTest from './ImageResolveSourceGate.test'
import backupCipherMetadataGuardTest from './BackupCipherMetadataGuard.test'
import backupLocalDataStructureGuardTest from './BackupLocalDataStructureGuard.test'
import backupWebDavCredentialGroupTest from './BackupWebDavCredentialGroup.test'
import readerSuperResolutionBackendTest from './ReaderSuperResolutionBackend.test'
import readerSuperResolutionModelIntegrationTest from './ReaderSuperResolutionModelIntegration.test'
import comicTranslationPhase0Test from './ComicTranslationPhase0.test'
import comicTranslationProvidersTest from './ComicTranslationProviders.test'
import comicResponsesTextTranslatorTest from './ComicResponsesTextTranslator.test'
import comicTranslationOrchestratorTest from './ComicTranslationOrchestrator.test'
import comicTranslationPersistentRepositoryTest from './ComicTranslationPersistentRepository.test'
import comicVisualTranslationContractTest from './ComicVisualTranslationContract.test'
import comicVisualTranslationOrchestratorTest from './ComicVisualTranslationOrchestrator.test'
import mangaTranslatorUiSidecarProtocolTest from './MangaTranslatorUiSidecarProtocol.test'
import mangaTranslatorUiSidecarBackendTest from './MangaTranslatorUiSidecarBackend.test'
import mangaTranslatorUiSidecarConnectionTest from './MangaTranslatorUiSidecarConnection.test'
import mangaTranslatorUiSidecarSessionTest from './MangaTranslatorUiSidecarSession.test'
import llmSourceProfileRepositoryTest from './LlmSourceProfileRepository.test'
import llmSourceMigrationTest from './LlmSourceMigration.test'
import indexRouteCoordinatorTest from './IndexRouteCoordinator.test'
import textTranslationPromptProfilesTest from './TextTranslationPromptProfiles.test'
import comicLocalVisualBackendTest from './ComicLocalVisualBackend.test'
import comicWholePageTranslationOrchestratorTest from './ComicWholePageTranslationOrchestrator.test'
import toriiWholePageSettingsTest from './ToriiWholePageSettings.test'
import toriiWholePageRenderBackendTest from './ToriiWholePageRenderBackend.test'
import comicNativeSourceInpainterTest from './ComicNativeSourceInpainter.test'
import comicNativeTextMaskerTest from './ComicNativeTextMasker.test'
import comicNativeBubbleMaskerTest from './ComicNativeBubbleMasker.test'
import comicLocalProductionQualityTest from './ComicLocalProductionQuality.test'
import comicLocalExternalReplayTest from './ComicLocalExternalReplay.test'
import customProfileNameVerifyTrialTest from './CustomProfileNameRepair.test'
import readerProgressDurabilityTest from './ReaderProgressDurability.test'
import readerLocalSourceTrialTest from './ReaderLocalSourceTrial.test'
import nextERuntimeContinuityTest from './ReaderRuntimeContinuity.test'
import readerLegacyEnhancementCrashTrialTest from './ReaderLegacyEnhancementCrashTrial.test' 
import bingTranslationIntegrationTest from './BingTranslationIntegration.test'
import publicModelDownloadIntegrationTest from './PublicModelDownloadIntegration.test'
import commentBlockTrialTest from './CommentBlockTrial.test'

export default function testsuite(): void {
  galleryCatalogTrial()
  gallerySplitTransitionTest()
  galleryPinchColumnMotionTest()
  galleryPinchSequenceTest()
  galleryPinchGridSequenceTest()
  galleryPinchTopTest()
  galleryPinchPrefsVerifyTest()
  galleryPinchMenuSwitchTest()
  galleryPinchInterruptTest()
  galleryPinchSmokeTest()
  readerLabReflowTest()
  readerChromeTest()
  readerPagingAxisTest()
  readerSpreadLayoutTest()
  readerInitialPolicyTest()
  readerThumbnailInitialPolicyTest()
  readerTapZonesTest()
  readerPageNumberTest()
  readerThumbnailRailTest()
  readerSliderLifecycleTest()
  readerThumbnailRetryTest()
  readerVolumeKeysTest()
  readerImageShareTest()
  readerImageInformationTest()
  readerThumbnailEntryTest()
  galleryDetailParserTest()
  readProgressStateTest()
  readerImagePrioritySchedulerTest()
  commentTranslationQueueSchedulerTest()
  commentTranslationMemoryCacheTest()
  commentTranslationCacheEpochTest()
  commentReferenceSnapshotCacheTest()
  imageResolveMemoryCacheTest()
  gallerySeedSchedulerTest()
  imageBlockThumbnailHashMemoryCacheTest()
  imageBlockThumbnailHashQueueSchedulerTest()
  coverColorResourceBoundsTest()
  preloadedGalleryListMemoryCacheTest()
  recentGalleryDetailMemoryCacheTest()
  galleryDetailCacheMigrationTest()
  userTagStoreInlineCacheTest()
  userTagRequestFenceTest()
  cookieJarRefreshIdentityTest()
  siteModeRequestFenceTest()
  ehProfileSettingsRequestFenceTest()
  userProfileRequestFenceTest()
  ehProfileSelectionCookieTest()
  diagnosticsLogFileSinkTest()
  imageBlockPreviewCacheMaintenanceTest()
  cachedImageFileMaintenanceTest()
  searchFilterPersistSchedulerTest()
  webDavConfigPersistSchedulerTest()
  webDavManifestWriteGuardTest()
  downloadQueueRestoreReconcilerTest()
  downloadQueueTaskProjectionTest()
  favoritesTagTranslationRaceTest()
  readerSessionCacheStateTest()
  basicDataSourceChangeNotificationTest()
  customProfilesPersistSchedulerTest()
  customProfileSyncSemanticsTest()
  allThumbnailsTailAppendTest()
  galleryListMutationTargetedUpdateTest()
  galleryResumeBatchTest()
  listTagTranslationMutationRaceTest()
  readerImageLoadPresentationTest()
  readerImageLoadPriorityTest()
  gallerySeedDetailRefreshGateTest()
  readerImageSourceRequestGateTest()
  readerSessionRequestGateTest()
  readerComicTranslationAutoPolicyTest()
  readerThumbnailGeometryTest()
  readerPageCropDetectorTest()
  imageResolveSourceGateTest()
  backupCipherMetadataGuardTest()
  backupLocalDataStructureGuardTest()
  backupWebDavCredentialGroupTest()
  readerSuperResolutionBackendTest()
  readerSuperResolutionModelIntegrationTest()
  comicTranslationPhase0Test()
  comicTranslationProvidersTest()
  comicResponsesTextTranslatorTest()
  comicTranslationOrchestratorTest()
  comicTranslationPersistentRepositoryTest()
  comicVisualTranslationContractTest()
  comicVisualTranslationOrchestratorTest()
  mangaTranslatorUiSidecarProtocolTest()
  mangaTranslatorUiSidecarBackendTest()
  mangaTranslatorUiSidecarConnectionTest()
  mangaTranslatorUiSidecarSessionTest()
  llmSourceProfileRepositoryTest()
  llmSourceMigrationTest()
  indexRouteCoordinatorTest()
  textTranslationPromptProfilesTest()
  comicLocalVisualBackendTest()
  comicWholePageTranslationOrchestratorTest()
  toriiWholePageSettingsTest()
  toriiWholePageRenderBackendTest()
  comicNativeSourceInpainterTest()
  comicNativeTextMaskerTest()
  comicNativeBubbleMaskerTest()
  comicLocalProductionQualityTest()
  comicLocalExternalReplayTest()
  customProfileNameVerifyTrialTest()
  readerProgressDurabilityTest()
  readerLocalSourceTrialTest()
  nextERuntimeContinuityTest()
  readerLegacyEnhancementCrashTrialTest() 
  bingTranslationIntegrationTest()
  publicModelDownloadIntegrationTest()
  commentBlockTrialTest()
}
