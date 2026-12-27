import { common } from '@kit.AbilityKit'
import {
  COMMENT_TRANSLATION_PRIORITY_INTERACTIVE,
  CommentTranslationService,
} from './CommentTranslationService'
import { TEXT_TRANSLATION_CONTENT_GALLERY_TITLE } from '../model/TextTranslationPromptProfile'

/**
 * Title-facing boundary over the shared short-text translation pipeline.
 *
 * Gallery titles intentionally reuse the existing provider, target-locale, cache, queue, and fallback
 * behavior used by manual comment translation. The title content kind selects its own prompt and cache scope.
 */
export class GalleryTitleTranslationService {
  static translate(context: common.UIAbilityContext, sourceText: string): Promise<string> {
    return CommentTranslationService.translate(
      context,
      sourceText,
      false,
      COMMENT_TRANSLATION_PRIORITY_INTERACTIVE,
      TEXT_TRANSLATION_CONTENT_GALLERY_TITLE,
    )
  }
}
