import { common, Want } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import {
  AppModalScaffold,
  AppStrings,
  ConciseListRow,
  GroupedListSection,
  MarkdownContent,
  ThemeConstants,
} from 'shared'

export const NEXTE_MANGA_GUIDE_URL_BASE: string =
  'https://github.com/erosTeam/NextE/blob/main/docs/'
export const MANGA_TRANSLATOR_GUIDE_FILE: string = 'manga-translation-self-hosted.md'
export const KOHARU_GUIDE_FILE: string = 'manga-translation-koharu.md'

export async function loadMangaGuideMarkdown(
  context: common.UIAbilityContext,
  fileName: string,
): Promise<string> {
  const bytes: Uint8Array = await context.resourceManager.getRawFileContent('help/' + fileName)
  return util.TextDecoder.create('utf-8').decodeToString(bytes)
}

export function openMangaGuideUrl(context: common.UIAbilityContext, url: string): Promise<void> {
  const want: Want = { action: 'ohos.want.action.viewData', uri: url }
  return context.startAbility(want)
}

@ComponentV2
export struct MangaTranslationGuideSheet {
  @Param guideFile: string = ''
  @Param guideMarkdown: string = ''
  @Event onClose: () => void = () => {
    // Default no-op; the host page hides its sheet.
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private open(url: string): void {
    openMangaGuideUrl(this.context(), url).catch(() => {
      this.getUIContext().getPromptAction().showToast({
        message: $r('app.string.comic_render_service_guide_failed'),
      })
    })
  }

  build() {
    AppModalScaffold({
      title: AppStrings.get('comic_render_service_guide_title'),
      showConfirmAction: false,
      closeAction: () => {
        this.onClose()
      },
    }) {
      ListItem() {
        GroupedListSection({ inModal: true }) {
          ConciseListRow({
            title: $r('app.string.comic_render_service_guide_online'),
            leadingIcon: $r('sys.symbol.link'),
            action: () => {
              this.open(NEXTE_MANGA_GUIDE_URL_BASE + this.guideFile)
            },
          })
        }
      }
      if (this.guideMarkdown.length > 0) {
        ListItem() {
          MarkdownContent({
            markdown: this.guideMarkdown,
            onLinkClick: (url: string) => {
              this.open(url)
            },
          })
            .width('100%')
            .padding({ top: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_MD })
        }
      }
    }
  }
}
