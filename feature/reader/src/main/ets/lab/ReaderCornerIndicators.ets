import { batteryInfo, commonEventManager } from '@kit.BasicServicesKit'
import { display, RectShape } from '@kit.ArkUI'
import { i18n } from '@kit.LocalizationKit'
import { ReaderStatusText, READER_PERSISTENT_STATUS_BOTTOM_MARGIN_VP, READER_STATUS_INK,
  READER_STATUS_OUTLINE } from '@reader-kit/ui'
import { bottomRightCornerClearance, connectLayoutSafeArea, LayoutSafeAreaState, screenCornerRadii } from 'shared'

// The centered status and corner labels share the same text size and center line.
export const NextEReaderStatusFontSize = 12
export const NextEReaderStatusHeightVp = 16
const CORNER_INSET_VP: number = 8
const INDICATOR_GAP_VP: number = 6
const MINUTE_MS: number = 60_000
// Keep the visible glyph at the clock's ink height.
const BATTERY_ICON_SIZE_VP = 17.5
const BATTERY_ICON_CENTER_OFFSET_VP = -1
const BATTERY_SHADOW_BLUR_PX = 3
const BATTERY_SHADOW_PADDING_VP = 4
const BATTERY_SHADOW_WIDTH_VP = BATTERY_ICON_SIZE_VP + 2 * BATTERY_SHADOW_PADDING_VP
const BATTERY_SHADOW_HEIGHT_VP = NextEReaderStatusHeightVp + 2 * BATTERY_SHADOW_PADDING_VP
const BATTERY_NUMBER_FONT_SIZE = '6vp'
const BATTERY_FULL_NUMBER_FONT_SIZE = '5.25vp'
const BATTERY_NUMBER_WIDTH_VP = 12
const BATTERY_NUMBER_HEIGHT_VP = 8
const BATTERY_FILLED_NUMBER_INK = '#D9000000'
// The system symbol's glyph box includes the terminal and has extra padding above the visible body.
const BATTERY_BODY_CENTER_X_VP = -1.375
const BATTERY_BODY_CENTER_Y_VP = 0.7
const BATTERY_BODY_WIDTH_VP = BATTERY_ICON_SIZE_VP + 2 * BATTERY_BODY_CENTER_X_VP
// The progress edge travels between the inner edges of the shell, excluding the terminal.
const BATTERY_FILL_START_VP = 1.5
const BATTERY_FILL_END_VP = BATTERY_BODY_WIDTH_VP - 1.25
const BATTERY_INK_OPACITY = Number.parseInt(READER_STATUS_INK.slice(1, 3), 16) / 255
const EMPTY_BATTERY_ICON = $r('sys.symbol.battery')
const SOLID_BATTERY_ICON = $r('sys.symbol.battery_fill')

// Descending thresholds keep the icon at or below the exact displayed percent.
const BATTERY_FILL_LEVELS = [100, 95, 90, 80, 75, 70, 60, 50, 40, 30, 20, 15, 10, 5]

@ComponentV2
struct BatteryNumber {
  @Require @Param charge: number
  @Param overFill: boolean = false
  @Param accessible: boolean = true
  private readonly context = new CanvasRenderingContext2D(new RenderingContextSettings(true))

  @Monitor('charge', 'overFill')
  private draw(): void {
    const context = this.context
    if (context.width === 0 || context.height === 0) return
    const value = `${this.charge}`
    const size = this.charge === 100 ? BATTERY_FULL_NUMBER_FONT_SIZE : BATTERY_NUMBER_FONT_SIZE
    context.clearRect(0, 0, context.width, context.height)
    context.font = `500 ${size} sans-serif`
    context.textAlign = 'left'
    context.textBaseline = 'alphabetic'
    const ink = context.measureText(value)
    // Align the actual glyphs, since the typographic box includes unused space.
    const left = (context.width + ink.actualBoundingBoxLeft - ink.actualBoundingBoxRight) / 2
    const baseline = (context.height + ink.actualBoundingBoxAscent - ink.actualBoundingBoxDescent) / 2
    const color = this.overFill ? BATTERY_FILLED_NUMBER_INK : READER_STATUS_INK
    context.fillStyle = '#' + color.slice(3)
    context.globalAlpha = Number.parseInt(color.slice(1, 3), 16) / 255
    context.fillText(value, left, baseline)
  }

  build() {
    Canvas(this.context)
      .width(BATTERY_NUMBER_WIDTH_VP)
      .height(BATTERY_NUMBER_HEIGHT_VP)
      .onReady(() => this.draw())
      .translate({ x: BATTERY_BODY_CENTER_X_VP, y: BATTERY_BODY_CENTER_Y_VP })
      .accessibilityText(`${this.charge}%`)
      .accessibilityLevel(this.accessible ? 'yes' : 'no')
      .id(this.accessible ? 'nexte-reader-battery-text' : '')
  }
}

@ComponentV2
struct ReaderBatteryIndicator {
  @Require @Param charge: number

  @Computed private get fillLevel(): number {
    return BATTERY_FILL_LEVELS.find((level: number): boolean => this.charge >= level) ?? 0
  }

  private fillClip(): RectShape {
    return new RectShape({
      width: this.fillLevel === 100 ? BATTERY_ICON_SIZE_VP :
        BATTERY_FILL_START_VP + (BATTERY_FILL_END_VP - BATTERY_FILL_START_VP) * this.fillLevel / 100,
      height: NextEReaderStatusHeightVp,
    })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Stack({ alignContent: Alignment.Center }) {
        if (this.fillLevel < 100) {
          SymbolGlyph(EMPTY_BATTERY_ICON)
            .fontSize(BATTERY_ICON_SIZE_VP)
            .fontColor([Color.White])
        }
        if (this.fillLevel > 0) {
          Stack({ alignContent: Alignment.Center }) {
            SymbolGlyph(SOLID_BATTERY_ICON)
              .fontSize(BATTERY_ICON_SIZE_VP)
              .fontColor([Color.White])
            BatteryNumber({ charge: this.charge, overFill: true, accessible: this.fillLevel === 100 })
          }.clipShape(this.fillClip())
        }
      }
      // Apply the opacity once across the shared contour and fill.
      .opacity(BATTERY_INK_OPACITY)
      .renderGroup(true)
      if (this.fillLevel < 100) {
        Stack({ alignContent: Alignment.Center }) {
          BatteryNumber({ charge: this.charge })
          if (this.fillLevel > 0) {
            SymbolGlyph(SOLID_BATTERY_ICON)
              .fontSize(BATTERY_ICON_SIZE_VP)
              .fontColor([Color.White])
              .clipShape(this.fillClip())
              .blendMode(BlendMode.DST_OUT, BlendApplyType.OFFSCREEN)
          }
        }.blendMode(BlendMode.DIFFERENCE, BlendApplyType.OFFSCREEN)
      }
    }
    .width(BATTERY_ICON_SIZE_VP)
    .height(NextEReaderStatusHeightVp)
    .translate({ y: BATTERY_ICON_CENTER_OFFSET_VP })
    .id('nexte-reader-battery')
    .hitTestBehavior(HitTestMode.None)
  }
}

/** Mounted only while the host's reading chrome and system status bar are hidden. */
@ComponentV2
export struct ReaderCornerIndicators {
  @Require @Param showClock: boolean
  @Require @Param showBattery: boolean
  @Local private readonly safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private timeText: string = ''
  @Local private charge: number = -1
  @Local private cornerRadius: number = 0
  private timer: number = -1
  private batteryRevision: number = 0
  private batterySubscription?: commonEventManager.CommonEventSubscriber
  private readonly displayChanged = (): void => { this.refreshCorner() }

  aboutToAppear(): void {
    this.refreshCorner()
    try { display.on('change', this.displayChanged) } catch (_) {}
    this.refreshClock()
    this.refreshBatterySubscription()
  }

  aboutToDisappear(): void {
    clearTimeout(this.timer)
    this.stopBatterySubscription()
    try { display.off('change', this.displayChanged) } catch (_) {}
  }

  @Monitor('safeArea.mainWindowWidthPx', 'safeArea.mainWindowHeightPx')
  private refreshCorner(): void {
    const radii = screenCornerRadii(this.getUIContext())
    this.cornerRadius = typeof radii === 'number' ? radii : Number(radii.bottomRight)
  }

  @Monitor('showClock')
  private refreshClock(): void {
    clearTimeout(this.timer)
    if (!this.showClock) return
    const now = new Date()
    this.timeText = new Intl.DateTimeFormat(undefined, {
      hour: '2-digit', minute: '2-digit', hour12: !i18n.System.is24HourClock(),
    }).format(now)
    this.timer = setTimeout((): void => { this.refreshClock() }, MINUTE_MS - now.getTime() % MINUTE_MS)
  }

  @Monitor('showBattery')
  private refreshBatterySubscription(): void {
    this.stopBatterySubscription()
    if (this.showBattery) void this.watchBattery(this.batteryRevision)
  }

  private updateBattery(): void {
    try {
      const level = batteryInfo.batterySOC
      if (level >= 0 && level <= 100) this.charge = level
    } catch (_) {
      // A transient read failure leaves the last known value on screen.
    }
  }

  private async watchBattery(revision: number): Promise<void> {
    try {
      this.updateBattery()
      const subscriber = await commonEventManager.createSubscriber({
        events: [commonEventManager.Support.COMMON_EVENT_BATTERY_CHANGED],
      })
      await commonEventManager.subscribeToEvent(subscriber, (): void => {
        if (this.batteryRevision === revision) this.updateBattery()
      })
      if (this.batteryRevision === revision) this.batterySubscription = subscriber
      else commonEventManager.unsubscribe(subscriber)
    } catch (_) {
      // Keep a valid initial reading if the event service is unavailable.
    }
  }

  private stopBatterySubscription(): void {
    this.batteryRevision += 1
    const subscriber = this.batterySubscription
    this.batterySubscription = undefined
    if (subscriber !== undefined) {
      try { commonEventManager.unsubscribe(subscriber) } catch (_) {}
    }
  }

  private bottomInset(): number {
    return this.safeArea.bottomAvoidHeight + READER_PERSISTENT_STATUS_BOTTOM_MARGIN_VP
  }

  private rightInset(): number {
    const window = this.safeArea.cutoutLayout?.window
    const bottom = this.bottomInset()
    const cutoutInset = this.safeArea.sidePadding(CORNER_INSET_VP, window === undefined ? undefined : {
      left: window.left, width: window.width, height: NextEReaderStatusHeightVp,
      top: window.top + window.height - bottom - NextEReaderStatusHeightVp,
    }, false).right
    return Math.max(cutoutInset, CORNER_INSET_VP + bottomRightCornerClearance(this.cornerRadius, bottom))
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      if (this.showBattery && this.charge >= 0) {
        // Give the shadow a larger drawing area outside the clock and battery row.
        Stack({ alignContent: Alignment.Center }) {
          SymbolGlyph(EMPTY_BATTERY_ICON)
            .fontSize(BATTERY_ICON_SIZE_VP)
            .height(NextEReaderStatusHeightVp)
            .fontWeight(FontWeight.Bold)
            .fontColor([READER_STATUS_OUTLINE])
        }
        .size({ width: BATTERY_SHADOW_WIDTH_VP, height: BATTERY_SHADOW_HEIGHT_VP })
        .margin({
          right: this.rightInset() - BATTERY_SHADOW_PADDING_VP,
          bottom: this.bottomInset() - BATTERY_SHADOW_PADDING_VP,
        })
        .translate({ y: BATTERY_ICON_CENTER_OFFSET_VP })
        .blur(BATTERY_SHADOW_BLUR_PX)
        .hitTestBehavior(HitTestMode.None)
      }
      Row({ space: INDICATOR_GAP_VP }) {
        if (this.showClock) {
          ReaderStatusText({ value: this.timeText, fontSize: NextEReaderStatusFontSize,
            textId: 'nexte-reader-clock-text' })
        }
        if (this.showBattery && this.charge >= 0) {
          ReaderBatteryIndicator({ charge: this.charge })
        }
      }
      .id('nexte-reader-corner-indicators')
      .height(NextEReaderStatusHeightVp)
      .margin({ right: this.rightInset(), bottom: this.bottomInset() })
      .hitTestBehavior(HitTestMode.None)
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)
  }
}