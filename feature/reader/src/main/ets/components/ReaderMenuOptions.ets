import { UIContext, uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'
import { AppPrompt, ThemeConstants } from 'shared'

// Koma 的菜单在弹出前取宿主前景色。原生菜单及其子菜单有独立主题，
// 直接把动态资源传进去会在弹层内重新解析。
export function readerMenuTextColor(ui: UIContext, blur: boolean): ResourceColor {
  if (!blur) return ThemeConstants.TEXT_PRIMARY
  try {
    return ui.getHostContext()?.resourceManager.getColorSync($r('sys.color.font_primary').id) ??
      ThemeConstants.TEXT_PRIMARY
  } catch {
    return ThemeConstants.TEXT_PRIMARY
  }
}

// 原生菜单和长按菜单共用阅读器偏好，保留调用方的定位、触感和生命周期。
export function applyReaderMaterial(options: ContextMenuOptions, blur: boolean): void {
  if (deviceInfo.apiAvailable('26.0.0')) {
    options.colorMode = AnchoredColorMode.FOLLOW_TARGET
    options.systemMaterial = blur ? AppPrompt.surfaceSystemMaterial() : uiMaterial.Material.empty
  }
  if (!blur) {
    options.backgroundBlurStyle = BlurStyle.NONE
    options.backgroundColor = $r('sys.color.background_primary')
  }
}

export function readerMenuOptions(options: MenuOptions, blur: boolean): MenuOptions {
  applyReaderMaterial(options, blur)
  return options
}

// 原生堆叠子菜单不会继承父菜单的底板。恢复模糊时也要清除旧的纯色填充。
export class ReaderSubmenuMaterial implements AttributeModifier<MenuAttribute> {
  private readonly blur: boolean

  constructor(blur: boolean) {
    this.blur = blur
  }

  applyNormalAttribute(menu: MenuAttribute): void {
    const surface = readerMenuOptions({}, this.blur)
    menu.backgroundColor(surface.backgroundColor)
    menu.backgroundBlurStyle(surface.backgroundBlurStyle, surface.backgroundBlurStyleOptions)
    if (deviceInfo.apiAvailable('26.0.0')) {
      menu.systemMaterial(surface.systemMaterial)
    }
  }
}

export function applyReaderInformationMaterial(options: AlertDialogParam, blur: boolean): void {
  if (blur) return
  if (deviceInfo.apiAvailable('26.0.0')) options.systemMaterial = uiMaterial.Material.empty
  options.backgroundBlurStyle = BlurStyle.NONE
  options.backgroundColor = $r('sys.color.background_primary')
}
