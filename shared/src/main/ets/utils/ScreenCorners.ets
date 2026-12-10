import { UIContext, display, window } from '@kit.ArkUI'

export function screenCornerRadii(uiContext: UIContext): number | BorderRadiuses {
  try {
    const windowName = uiContext.getWindowName()
    if (windowName === undefined) return 0
    const properties = window.findWindow(windowName).getWindowProperties()
    const screen = properties.displayId === undefined ? display.getDefaultDisplaySync() :
      display.getDisplayByIdSync(properties.displayId)
    // Physical screen corners apply only when the window covers the display.
    if (properties.windowRect.width !== screen.width || properties.windowRect.height !== screen.height) return 0
    const corners = screen.getRoundedCorner()
    const radii: BorderRadiuses = { topLeft: 0, topRight: 0, bottomLeft: 0, bottomRight: 0 }
    for (const corner of corners) {
      const radius = uiContext.px2vp(corner.radius)
      switch (corner.type) {
        case display.CornerType.TOP_LEFT: radii.topLeft = radius; break
        case display.CornerType.TOP_RIGHT: radii.topRight = radius; break
        case display.CornerType.BOTTOM_LEFT: radii.bottomLeft = radius; break
        case display.CornerType.BOTTOM_RIGHT: radii.bottomRight = radius; break
      }
    }
    return radii
  } catch (_error) {
    // Some physical displays do not report their rounding.
    return 0
  }
}

/** Minimum right inset when the bottom edge is already inside a circular corner. */
export function bottomRightCornerClearance(radius: number, bottom: number): number {
  const rise = Math.max(0, radius - bottom)
  return radius - Math.sqrt(Math.max(0, radius * radius - rise * rise))
}