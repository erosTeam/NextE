import { taskpool } from '@kit.ArkTS'
import { fileIo } from '@kit.CoreFileKit'
import { cryptoFramework } from '@kit.CryptoArchitectureKit'

/** Keep full-file verification off the caller's UI thread. Only primitive
 * inputs cross the worker boundary; model readiness stays with its service.
 * This preserves the pinned size/digest check, including missing/corrupt files.
 */
@Concurrent
export function validateReaderModelAssetWorker(path: string, expectedBytes: number, expectedSha256: string, verified: string): string {
  try {
    let file: fileIo.File | null = null
    try {
      file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY)
      const stat = fileIo.statSync(file.fd)
      if (!stat.isFile() || stat.size !== expectedBytes) return ''
      // The app installs immutable files by rename. A same-size replacement or in-place
      // write must still be rehashed. Older filesystems without ns timestamps never reuse a stamp.
      const stamp = stat.mtimeNs !== undefined && stat.ctimeNs !== undefined
        ? `${expectedSha256}|${stat.ino}|${stat.mtimeNs}|${stat.ctimeNs}` : ''
      if (stamp.length > 0 && verified === stamp) return stamp
      const digest = cryptoFramework.createMd('SHA256')
      const buffer = new ArrayBuffer(256 * 1024)
      while (true) {
        const read = fileIo.readSync(file.fd, buffer, { length: buffer.byteLength })
        if (read <= 0) break
        digest.updateSync({ data: new Uint8Array(buffer, 0, read) })
      }
      const matches = Array.from(digest.digestSync().data)
        .map((value: number): string => value.toString(16).padStart(2, '0')).join('') === expectedSha256
      if (!matches) return ''
      const after = fileIo.statSync(file.fd)
      if (after.size !== stat.size || after.mtimeNs !== stat.mtimeNs || after.ctimeNs !== stat.ctimeNs) return ''
      return stamp || 'verified'
    } finally {
      if (file !== null) fileIo.closeSync(file)
    }
  } catch (_error) {
    return ''
  }
}

// Cache only published model assets. Download and migration verification always reads every byte.
const verifiedAssets: Map<string, string> = new Map<string, string>()

export async function validateReaderModelAsset(path: string, expectedBytes: number, expectedSha256: string,
  installed: boolean = false): Promise<boolean> {
  const previous = installed ? verifiedAssets.get(path) ?? '' : ''
  const stamp = await taskpool.execute(validateReaderModelAssetWorker, path, expectedBytes, expectedSha256, previous) as string
  if (installed && stamp.length > 0 && stamp !== 'verified') verifiedAssets.set(path, stamp)
  return stamp.length > 0
}
