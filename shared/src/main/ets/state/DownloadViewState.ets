import { AppStorageV2 } from '@kit.ArkUI'

export enum DownloadViewType {
  GALLERY = 'gallery',
  ARCHIVER = 'archiver',
}

export class DownloadSortMode {
  static readonly ADDED_DESC: string = 'added_desc'
  static readonly ADDED_ASC: string = 'added_asc'
  static readonly TITLE_ASC: string = 'title_asc'
  static readonly TITLE_DESC: string = 'title_desc'
}

/**
 * Downloads tab queue selector. The segmented control is pinned in Index's HDS title-bar
 * bottomBuilder, while DownloadQueuePage renders the queue body in a separate component tree.
 * This V2 holder is the single channel between them.
 */
@ObservedV2
export class DownloadViewState {
  @Trace selectionMode: boolean = false
  @Trace selectedCount: number = 0
  @Trace selectedPausable: number = 0
  @Trace selectedResumable: number = 0
  @Trace selectedExportable: number = 0
  @Trace visibleCount: number = 0
  @Trace allSelected: boolean = false
  @Trace batchBusy: boolean = false
  @Trace batchProgress: string = ''
  @Trace viewType: string = DownloadViewType.GALLERY
  @Trace searchActive: boolean = false
  @Trace searchText: string = ''
  @Trace sortMode: string = DownloadSortMode.ADDED_DESC
  // HDS title-bar mirror state. It intentionally carries only a stable task-group id, never a
  // rendered label or count: those derive from the live queue projection in the title builder.
  @Trace private foldedGalleries: number = 0
  @Trace private foldedArchives: number = 0
  @Trace pinnedGroup: number = -1
  @Trace pinnedGroupVisible: boolean = false
  // Measured lower edge of the always-visible download selector in window coordinates. This changes
  // with HDS title-area collapse and replaces static title-bar-height assumptions in the queue.
  @Trace hdsSelectorBottomY: number = -1
  // Title-bar action bus. The title bar cannot anchor a native Menu, so DownloadQueuePage owns it.
  @Trace cmdKind: string = ''
  @Trace cmdSeq: number = 0

  groupFolded(viewType: string, group: number): boolean {
    const folded = viewType === DownloadViewType.ARCHIVER ? this.foldedArchives : this.foldedGalleries
    return (folded & (1 << group)) !== 0
  }

  toggleGroup(viewType: string, group: number): void {
    if (viewType === DownloadViewType.ARCHIVER) this.foldedArchives ^= 1 << group
    else this.foldedGalleries ^= 1 << group
  }
}

const DOWNLOAD_VIEW_KEY: string = 'v2_downloadView'

export function connectDownloadView(): DownloadViewState {
  return AppStorageV2.connect(DownloadViewState, DOWNLOAD_VIEW_KEY, () => new DownloadViewState())!
}

export const DOWNLOAD_SELECTOR_BAR_HEIGHT: number = 52
