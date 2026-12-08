import { AppPrompt } from '../utils/AppPrompt'

export function appMenuOptions(options: MenuOptions): MenuOptions {
  // Leave menu backgrounds to ArkUI; opaque fills can obscure the system backdrop.
  options.systemMaterial = AppPrompt.surfaceSystemMaterial()
  return options
}
