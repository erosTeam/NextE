import { AppStorageV2 } from '@kit.ArkUI'
import { ReaderGallerySettings } from '../settings/ReaderGallerySettings'
import { ReaderParams } from '../model/RouteParams'
import { NextEReaderBackend, resolveNextEReaderBackendSelection } from './NextEReaderBackendSelectionState'
import { connectReaderThumbnailTransition } from './ReaderThumbnailTransitionState'

/** Host-owned route envelope; reader-kit never chooses the app implementation. */
export class ReaderOverlayRoute {
  params: ReaderParams
  backend: NextEReaderBackend

  constructor(params: ReaderParams, backend: NextEReaderBackend) {
    params.readerSettings = params.gid.length > 0 ? new ReaderGallerySettings(params.gid) : null
    this.params = params
    this.backend = backend
  }
}

/** Last observed page of the current route, independent of a concurrent incoming sync snapshot. */
export class ReaderActiveReadingPosition {
  readonly gid: string
  readonly token: string
  readonly site: string
  readonly index: number

  constructor(gid: string, token: string, site: string, index: number) {
    this.gid = gid
    this.token = token
    this.site = site
    this.index = index
  }
}

/**
 * Owns Reader's full-window navigation stack independently of the adaptive root HDS navigation.
 *
 * The root split remains mounted and keeps its geometry while Reader is visible. The next open
 * clears this private stack before mounting it again, so close never clears a stack during teardown.
 */
@ObservedV2
export class ReaderOverlayNavigationState {
  @Trace visible: boolean = false
  @Trace stack: NavPathStack = new NavPathStack()
  // Overlay lifecycle only. Reader progress publication is gated by Reader presentation ownership;
  // GalleryDetail must not derive its update timing from this closing flag.
  @Trace closing: boolean = false
  @Trace activeReading: ReaderActiveReadingPosition | null = null
  private activeParams: ReaderParams | null = null
  private pendingReader: ReaderOverlayRoute | null = null
  private pendingReaderAnimated: boolean = true

  open(params: ReaderParams, animated: boolean = true): void {
    const navigationVisible: boolean = this.visible
    this.clearActiveReading()
    this.stack.clear(false)
    this.stack.pushPathByName('ReaderOverlayBackdrop', null, false)
    // Snapshot the admission-time authority (durable user choice, or an active
    // rehearsal override) so an open session cannot switch implementation when
    // the settings row changes later. An explicit durable legacy choice stays
    // legacy; durable shared is no longer silently downgraded to legacy just
    // because a thumbnail flight is active (that implicit downgrade was the
    // release tile-entry defect). Claimed production entries, preview-failure
    // fallbacks and their entry logs keep their existing chains unchanged.
    this.pendingReader = new ReaderOverlayRoute(params, resolveNextEReaderBackendSelection())
    this.pendingReaderAnimated = animated
    this.closing = false
    this.visible = true
    if (navigationVisible) this.presentPendingReader()
  }

  /** Root-host-only entry after a live shared thumbnail source was claimed. */
  openSharedTransition(params: ReaderParams, animated: boolean = false): void {
    const navigationVisible: boolean = this.visible
    this.clearActiveReading()
    this.stack.clear(false)
    this.stack.pushPathByName('ReaderOverlayBackdrop', null, false)
    this.pendingReader = new ReaderOverlayRoute(params, NextEReaderBackend.SHARED)
    this.pendingReaderAnimated = animated
    this.closing = false
    this.visible = true
    if (navigationVisible) this.presentPendingReader()
  }

  presentPendingReader(): void {
    const route: ReaderOverlayRoute | null = this.pendingReader
    if (!this.visible || this.closing || route === null) {
      return
    }
    this.pendingReader = null
    this.activeParams = route.params
    if (route.backend === NextEReaderBackend.SHARED) {
      this.stack.pushPathByName('ReaderShared', route, this.pendingReaderAnimated)
    } else {
      // Keep the accepted legacy destination contract byte-for-byte: it reads
      // ReaderParams from NavDestinationContext itself.
      this.stack.pushPathByName('Reader', route.params, this.pendingReaderAnimated)
    }
    this.pendingReaderAnimated = true
  }

  publishReading(scope: ReaderGallerySettings | null, isEx: boolean, index: number): void {
    const params = this.activeParams
    if (!this.visible || this.closing || params === null || scope === null || params.readerSettings !== scope) return
    const site = isEx ? 'ex' : 'eh'
    if (this.activeReading?.index === index && this.activeReading.site === site) return
    this.activeReading = new ReaderActiveReadingPosition(params.gid, params.token, site, index)
  }

  private clearActiveReading(): void {
    this.activeReading = null
    this.activeParams = null
  }

  openGestureProbe(): void {
    this.clearActiveReading()
    this.stack.clear(false)
    this.stack.pushPathByName('ReaderGestureProbe', null, false)
    this.pendingReader = null
    this.pendingReaderAnimated = true
    this.closing = false
    this.visible = true
  }

  /** Cancel an unpresented route before a late Navigation onAppear can admit it. */
  cancelPendingReader(): boolean {
    if (!this.visible || this.closing || this.pendingReader === null) return false
    this.reset()
    return true
  }

  close(animated: boolean = true): void {
    if (!this.visible || this.closing) {
      return
    }
    this.pendingReader = null
    this.clearActiveReading()
    if (this.stack.getAllPathName().length === 0) {
      this.finishClose()
      return
    }
    this.closing = true
    this.stack.pop(animated)
  }

  finishClose(): void {
    if (!this.closing) {
      return
    }
    this.closing = false
    this.visible = false
    this.stack.clear(false)
    this.pendingReaderAnimated = true
    connectReaderThumbnailTransition().reset()
  }

  reset(): void {
    this.clearActiveReading()
    this.pendingReader = null
    this.pendingReaderAnimated = true
    this.closing = false
    this.visible = false
    this.stack.clear(false)
    connectReaderThumbnailTransition().reset()
  }
}

const READER_OVERLAY_NAVIGATION_KEY: string = 'v2_readerOverlayNavigation'

export function connectReaderOverlayNavigation(): ReaderOverlayNavigationState {
  return AppStorageV2.connect(
    ReaderOverlayNavigationState,
    READER_OVERLAY_NAVIGATION_KEY,
    () => new ReaderOverlayNavigationState(),
  )!
}
