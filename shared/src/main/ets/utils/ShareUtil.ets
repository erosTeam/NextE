import { systemShare } from '@kit.ShareKit'
import { uniformTypeDescriptor as utd } from '@kit.ArkData'
import { common } from '@kit.AbilityKit'
import { fileUri } from '@kit.CoreFileKit'
import { EhConstants } from '../constants/EhConstants'

interface ShareFileEntry {
  fileName: string
  filePath: string
  description: string
}

/**
 * System share helpers (ShareKit `systemShare`). Shared by the detail page and the reader so the share
 * payload (a gallery's public /g/<gid>/<token>/ URL as a HYPERLINK + its title) is built one way.
 */
export class ShareUtil {
  /** Open the system share sheet for an arbitrary URL. */
  static shareUrl(
    context: common.UIAbilityContext,
    url: string,
    title: string,
  ): void {
    if (url.length === 0) {
      return
    }
    const record: systemShare.SharedRecord = {
      utd: utd.UniformDataType.HYPERLINK,
      content: url,
      title: title,
    }
    const data: systemShare.SharedData = new systemShare.SharedData(record)
    const controller: systemShare.ShareController = new systemShare.ShareController(data)
    controller
      .show(context, {
        selectionMode: systemShare.SelectionMode.SINGLE,
        previewMode: systemShare.SharePreviewMode.DETAIL,
      })
      .catch(() => {})
  }

  /** Open the system share sheet for a gallery's public URL. No-op when gid/token are missing. */
  static shareGallery(
    context: common.UIAbilityContext,
    gid: string,
    token: string,
    isEx: boolean,
    title: string,
  ): void {
    if (gid.length === 0 || token.length === 0) {
      return
    }
    const url: string = `${EhConstants.baseUrl(isEx)}/g/${gid}/${token}/`
    ShareUtil.shareUrl(context, url, title)
  }

  /** Open the system share sheet for an app-local file path. */
  static async shareFile(
    context: common.UIAbilityContext,
    fileName: string,
    filePath: string,
    description: string,
  ): Promise<void> {
    await ShareUtil.shareFiles(context, [{ fileName, filePath, description }])
  }

  static async shareFiles(context: common.UIAbilityContext, files: ShareFileEntry[]): Promise<void> {
    const records: systemShare.SharedRecord[] = files
      .filter((file: ShareFileEntry) => file.filePath.length > 0)
      .map((file: ShareFileEntry): systemShare.SharedRecord => ({
        utd: utd.UniformDataType.FILE,
        title: file.fileName,
        description: file.description,
        uri: fileUri.getUriFromPath(file.filePath),
      }))
    if (records.length === 0) {
      return
    }
    // ShareKit caps one payload at 500 records. The caller still owns the exported files if sharing fails.
    if (records.length > 500) {
      throw new Error('Too many files for one ShareKit session')
    }
    const data: systemShare.SharedData = new systemShare.SharedData(records[0])
    for (let index: number = 1; index < records.length; index++) {
      data.addRecord(records[index])
    }
    const controller: systemShare.ShareController = new systemShare.ShareController(data)
    await controller.show(context, {
      selectionMode: records.length > 1 ? systemShare.SelectionMode.BATCH : systemShare.SelectionMode.SINGLE,
      previewMode: systemShare.SharePreviewMode.DEFAULT,
    })
  }

}
