import { DownloadArchiverTask } from './DownloadGalleryTask'

export class ReaderZipEntry {
  readonly name: string
  readonly method: number
  readonly crc: number
  readonly packedBytes: number
  readonly bytes: number
  readonly offset: number

  constructor(name: string, method: number, crc: number, packedBytes: number, bytes: number, offset: number) {
    this.name = name
    this.method = method
    this.crc = crc
    this.packedBytes = packedBytes
    this.bytes = bytes
    this.offset = offset
  }
}

/** A route can reopen individual pages from the same immutable archive. */
export class ReaderArchiveSource {
  readonly task: DownloadArchiverTask
  readonly entries: ReaderZipEntry[]
  readonly size: number
  readonly modifiedAt: number
  readonly directoryOffset: number

  constructor(task: DownloadArchiverTask, entries: ReaderZipEntry[], size: number,
    modifiedAt: number, directoryOffset: number) {
    this.task = task
    this.entries = entries
    this.size = size
    this.modifiedAt = modifiedAt
    this.directoryOffset = directoryOffset
  }
}
