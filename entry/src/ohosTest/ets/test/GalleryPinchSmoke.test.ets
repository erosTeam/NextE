import { describe, expect, it } from '@ohos/hypium'
import { abilityDelegatorRegistry, Component, Driver, ON, PointerMatrix } from '@kit.TestKit'
import { fileIo } from '@kit.CoreFileKit'
import { TestLayoutIsolation } from 'shared'

interface SmokeCard {
  id: string
  left: number
  top: number
  right: number
  bottom: number
}

interface SmokeNode {
  attributes?: Record<string, string>
  children?: SmokeNode[]
}

function parseBounds(text: string): number[] {
  const m = text.match(/\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]/)
  if (m === null) return []
  return [Number(m[1]), Number(m[2]), Number(m[3]), Number(m[4])]
}

function smokeCards(node: SmokeNode, out: SmokeCard[]): void {
  const a = node.attributes
  if (a !== undefined && a['type'] === 'FlowItem' && a['id'] !== undefined &&
    a['id'].indexOf('gallery-list-primary-') === 0) {
    const b = parseBounds(a['bounds'] ?? '')
    if (b.length === 4) out.push({ id: a['id'], left: b[0], top: b[1], right: b[2], bottom: b[3] })
  }
  if (node.children !== undefined) {
    for (const child of node.children) smokeCards(child, out)
  }
}

function summarize(text: string): string {
  try {
    const root: SmokeNode = JSON.parse(text) as SmokeNode
    const cards: SmokeCard[] = []
    smokeCards(root, cards)
    let out: string = `cards=${cards.length}`
    let shown: number = 0
    for (const c of cards) {
      if (shown >= 8) break
      out += ` ${c.id.substring(c.id.lastIndexOf('-') + 1)}:[${c.left},${c.top},${c.right},${c.bottom}]`
      shown++
    }
    return out
  } catch (_error) {
    return 'parse-failed'
  }
}

/**
 * Standalone two-finger smoke on the ordinary visible gallery: no card lookup is allowed as a
 * precondition to sending the gesture. Sends two integer touch points in the safe visible centre,
 * records whether the inject call arrived (value/exception) and whether the before/after dumps show
 * a column change. Anchor accuracy is a separate acceptance check and is not asserted here.
 * Opt-in only: run with `-s class GalleryPinchSmokeTrial`.
 */
export default function galleryPinchSmokeTest(): void {
  if (abilityDelegatorRegistry.getArguments().parameters['-s class'] !== 'GalleryPinchSmokeTrial') return
  describe('GalleryPinchSmokeTrial', (): void => {
    it('injectsTwoPointerPinchInVisibleGalleryArea', 0, async (): Promise<void> => {
      const delegator = abilityDelegatorRegistry.getAbilityDelegator()
      const driver = Driver.create()
      const cache: string = delegator.getAppContext().cacheDir
      const resultPath: string = `${cache}/pinch-smoke-result.txt`
      // Absorb any product column-width write in this process (never writes the real prefs).
      TestLayoutIsolation.enable('smoke')
      console.info(`[GalleryPinchSmokeTrial] testIsolation enabled=${TestLayoutIsolation.isEnabled()} store=memory`)
      await delegator.startAbility({ bundleName: 'com.erosteam.nexte', abilityName: 'EntryAbility' })
      await driver.delayMs(2000)
      const display = await driver.getDisplaySize()
      const root: Component | null = await driver.findComponent(ON.id('nexte-root-navigation'))
      // Safe visible centre of the list area (integer coordinates inside the screen).
      const cx: number = Math.round(display.x / 2)
      const cy: number = Math.round(display.y * 0.55)
      const beforePath: string = `${cache}/pinch-smoke-before.json`
      const afterPath: string = `${cache}/pinch-smoke-after.json`
      if (fileIo.accessSync(beforePath)) fileIo.unlinkSync(beforePath)
      if (fileIo.accessSync(afterPath)) fileIo.unlinkSync(afterPath)
      const beforeOk: boolean = await driver.dumpLayout(beforePath)
      const beforeText: string = fileIo.accessSync(beforePath) ? fileIo.readTextSync(beforePath) : ''
      const points = PointerMatrix.create(2, 12)
      for (let step = 0; step < 12; step++) {
        const gap: number = Math.round(40 + 180 * step / 11)
        points.setPoint(0, step, { x: Math.max(0, cx - gap), y: cy })
        points.setPoint(1, step, { x: Math.min(display.x - 1, cx + gap), y: cy })
      }
      let injected: boolean = false
      let injectError: string = ''
      try {
        injected = await driver.injectMultiPointerAction(points, 600)
      } catch (error) {
        injectError = `${error}`
      }
      await driver.delayMs(1000)
      const afterOk: boolean = await driver.dumpLayout(afterPath)
      const afterText: string = fileIo.accessSync(afterPath) ? fileIo.readTextSync(afterPath) : ''
      const lines: string[] = [
        `appVisible=${root !== null}`,
        `display=${display.x}x${display.y}`,
        `center=(${cx},${cy})`,
        `injectCalled=true`,
        `injectReturn=${injected}`,
        `injectError=${injectError}`,
        `beforeDump=${beforeOk} ${summarize(beforeText)}`,
        `afterDump=${afterOk} ${summarize(afterText)}`,
      ]
      fileIo.writeSync(fileIo.openSync(resultPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY).fd,
        lines.join('\n'))
      console.info(`[GalleryPinchSmokeTrial] ${lines.join(' | ')}`)
      expect(root !== null).assertTrue()
      expect(injected).assertTrue()
    })
  })
}
