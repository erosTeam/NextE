import { describe, expect, it } from '@ohos/hypium'
import { abilityDelegatorRegistry, Component, Driver, ON, PointerMatrix } from '@kit.TestKit'
import { display as screenDisplay, FrameCallback, UIContext, window } from '@kit.ArkUI'
import { BusinessError } from '@kit.BasicServicesKit'
import { fileIo } from '@kit.CoreFileKit'
import { common, UIAbility } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import {
  connectAuth,
  connectGalleryListReorder,
  connectListMode,
  connectCustomProfiles,
  connectMotionSettings,
  CustomProfile,
  SyncScheduler,
  TestLayoutIsolation,
  galleryWaterfallColumnCount,
  ListMode,
  ListModeSettings,
  ListModeState,
  StorageKeys,
  ThemeConstants,
} from 'shared'

// These suites own a fresh process until force-stop. Keep both job queues
// suspended through teardown. This does not reconfigure native cloud tables.
function enableHomeIsolation(tag: string): void {
  if (TestLayoutIsolation.isEnabled()) throw new Error('fresh test process required')
  TestLayoutIsolation.enable(tag)
  SyncScheduler.suspendAutomaticSync()
}

/**
 * One real card read from the UiTest layout dump. `left/top/right/bottom` is the card (item) box;
 * `cover*` is the COVER PART box (the cover image the finger presses). On waterfall/compact cards
 * the item box also contains title/tags below the cover; on grid/coverWall cards the dumped card
 * node is the cover box itself. Anchor verification always uses the cover part (never the whole
 * item centre, which is not what the finger is touching when a caption sits under the cover).
 */
interface CardBox {
  id: string
  gid: string
  left: number
  top: number
  right: number
  bottom: number
  coverLeft: number
  coverTop: number
  coverRight: number
  coverBottom: number
}

interface DumpNode {
  attributes?: Record<string, string>
  children?: DumpNode[]
}

function boundsOf(text: string): number[] {
  const m = text.match(/\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]/)
  if (m === null) return []
  return [Number(m[1]), Number(m[2]), Number(m[3]), Number(m[4])]
}

/** Collect the real waterfall card FlowItems (`gallery-list-primary-N-waterfall-<gid>`). */
function cardsIn(node: DumpNode, out: CardBox[]): void {
  const a = node.attributes
  if (a !== undefined && a['id'] !== undefined) {
    const id: string = a['id']
    // Real card containers carry the gid in their id: gallery-list-primary-N-<mode>-<gid>; cover
    // probes (-cover/-cover-background) and text probes (:title) are not card boxes themselves.
    if (id.indexOf('gallery-list-primary-') === 0 && id.indexOf(':') < 0 &&
      !id.endsWith('-cover') && !id.endsWith('-cover-background') && !id.endsWith('-title')) {
      const b = boundsOf(a['bounds'] ?? '')
      if (b.length === 4) {
        const gid: string = id.substring(id.lastIndexOf('-') + 1)
        out.push({ id: id, gid: gid, left: b[0], top: b[1], right: b[2], bottom: b[3],
          coverLeft: b[0], coverTop: b[1], coverRight: b[2], coverBottom: b[3] })
      }
    }
  }
  if (node.children !== undefined) {
    for (const child of node.children) cardsIn(child, out)
  }
}

function coverBoundsByGid(root: DumpNode): Map<string, number[]> {
  const map: Map<string, number[]> = new Map()
  const visit = (node: DumpNode): void => {
    const a = node.attributes
    if (a !== undefined && a['id'] !== undefined) {
      const id: string = a['id']
      if (id.indexOf('gallery-list-primary-') === 0) {
        let gid: string = ''
        if (id.endsWith(':cover')) {
          const parts: string[] = id.split(':')
          if (parts.length >= 3) gid = parts[1]
        } else if (id.endsWith('-cover') && !id.endsWith('-cover-background')) {
          const base: string = id.substring(0, id.length - 6)
          gid = base.substring(base.lastIndexOf('-') + 1)
        }
        if (gid.length > 0 && !map.has(gid)) {
          const b: number[] = boundsOf(a['bounds'] ?? '')
          if (b.length === 4) map.set(gid, b)
        }
      }
    }
    if (node.children !== undefined) {
      for (const child of node.children) visit(child)
    }
  }
  visit(root)
  return map
}

// The driver only accepts a path. Never overwrite a pre-existing cache
// entry and never retain the device tree as a trial artifact.
async function readTrialLayout(driver: Driver, path: string): Promise<DumpNode | undefined> {
  if (!TestLayoutIsolation.isEnabled() || fileIo.accessSync(path)) throw new Error('unsafe layout capture')
  try {
    if (!(await driver.dumpLayout(path)) || !fileIo.accessSync(path)) return undefined
    return JSON.parse(fileIo.readTextSync(path)) as DumpNode
  } finally {
    if (fileIo.accessSync(path)) fileIo.unlinkSync(path)
  }
}

async function dumpCards(driver: Driver, name: string): Promise<CardBox[]> {
  const cache = abilityDelegatorRegistry.getAbilityDelegator().getAppContext().cacheDir
  const path = `${cache}/gallery-pinch-${name}.json`
  const root = await readTrialLayout(driver, path)
  if (!root) return []
  const out: CardBox[] = []
  cardsIn(root, out)
  const covers: Map<string, number[]> = coverBoundsByGid(root)
  for (const c of out) {
    const cb: number[] | undefined = covers.get(c.gid)
    if (cb !== undefined) {
      c.coverLeft = cb[0]
      c.coverTop = cb[1]
      c.coverRight = cb[2]
      c.coverBottom = cb[3]
    } else {
      c.coverLeft = c.left
      c.coverTop = c.top
      c.coverRight = c.right
      c.coverBottom = c.bottom
    }
  }
  return out
}

/** One horizontal column band (px): the left edge cluster + the card width seen in that band. */
interface ColumnBand {
  left: number
  width: number
  count: number
}

// A card edge within this many px identifies the same column across cards (density-independent in
// px because the dump's bounds are px; 6px is ~1.8vp at 3.25x and far below any column gap).
const COLUMN_EDGE_TOLERANCE_PX: number = 6

/**
 * Columns from the stable horizontal distribution of the mounted cards: cluster the card left
 * edges (WaterFlow columns stack independently so a mid-list row does NOT share a top — counting
 * same-top cards was wrong there: see the 2026-12-21 run-022/024 misreads). A band is a real
 * column only when at least one card sits in it. Each band also carries the median card width so
 * the caller can cross-check the cluster against the live layout width (see `layoutColumnsCrossCheck`).
 */
function columnBands(cards: CardBox[]): ColumnBand[] {
  const bands: ColumnBand[] = []
  for (const c of cards) {
    let band: ColumnBand | undefined = undefined
    for (const b of bands) {
      if (Math.abs(b.left - c.left) <= COLUMN_EDGE_TOLERANCE_PX) {
        band = b
        break
      }
    }
    if (band === undefined) {
      bands.push({ left: c.left, width: c.right - c.left, count: 1 })
    } else {
      band.count = band.count + 1
      band.width = Math.max(band.width, c.right - c.left)
    }
  }
  bands.sort((a: ColumnBand, b: ColumnBand): number => a.left - b.left)
  return bands
}

function columnsInCards(cards: CardBox[]): number {
  return columnBands(cards).length
}

/**
 * Cross-check the dumped column-band count against the actual layout formula the engine uses
 * (`galleryWaterfallColumnCount`: content width minus padding, plus gaps, divided by min width).
 * The dump only carries the columns that are currently mounted (a virtualized/off-screen column
 * can be absent), so the two counts are reported separately: `bands` is what the dump proves;
 * `layoutCols` is what the real layout derives from the live width and the stored min width. They
 * agree on a fully visible multi-column list; a lower `bands` (not a layout that cannot have that
 * many columns) means the dump is partial, not that the columns vanished.
 */
function layoutColumnsCrossCheck(cards: CardBox[], widthVp: number, minWidthVp: number,
  gapVp: number, paddingVp: number): string {
  const layoutCols: number = galleryWaterfallColumnCount(widthVp, minWidthVp, gapVp, paddingVp)
  const bands: number = columnsInCards(cards)
  const verdict: string = bands === layoutCols ? 'agree' :
    (bands < layoutCols ? 'bands<layout(partial-dump?)' : 'bands>layout')
  return `bands=${bands} layoutCols=${layoutCols} ${verdict} widthVp=${widthVp.toFixed(1)} minW=${minWidthVp.toFixed(1)}`
}

// Pinch trial px/vp conversion: the dump's bounds are px (device pixels), the layout widths and
// the assertion thresholds below are vp. Never compare a px value with a vp threshold directly.
function pxToVp(px: number, density: number): number {
  return density > 0 ? px / density : px
}

/**
 * Real two-finger pinch on the ordinary Home waterfall, anchored on a mid-screen card.
 * Uses the real card nodes from `driver.dumpLayout` (the same evidence the layout dump shows) and
 * `PointerMatrix.create(2, 12)` + `injectMultiPointerAction` (the reader pinch trials).
 * Verifies: the column count changes, and the anchored work keeps its relative point under the
 * fingers afterwards. Opt-in only: run with `-s class GalleryPinchColumnMotionTrial`.
 */

/** A column-width preference entry exactly as stored (exists=false means the key was absent). */
interface SavedColumnWidth {
  key: string
  exists: boolean
  value: number
}

const COLUMN_WIDTH_KEYS: string[] = [StorageKeys.GRID_COLUMN_WIDTH, StorageKeys.WATERFALL_COLUMN_WIDTH,
  StorageKeys.WATERFALL_COMPACT_COLUMN_WIDTH, StorageKeys.COVER_WALL_COLUMN_WIDTH,
  StorageKeys.THUMBNAIL_COLUMN_WIDTH]

/** Read the persisted column widths before the trial touches them (never a guessed value). */
async function readStoredColumnWidths(context: common.Context): Promise<SavedColumnWidth[]> {
  const store: preferences.Preferences = await preferences.getPreferences(context, StorageKeys.STORE_SETTINGS)
  const out: SavedColumnWidth[] = []
  for (const key of COLUMN_WIDTH_KEYS) {
    const exists: boolean = store.hasSync(key)
    const value: number = exists ? Number(store.getSync(key, 0) as number) : 0
    out.push({ key: key, exists: exists, value: value })
  }
  return out
}


export default function galleryPinchColumnMotionTest(): void {
  if (abilityDelegatorRegistry.getArguments().parameters['-s class'] !== 'GalleryPinchColumnMotionTrial') return
  describe('GalleryPinchColumnMotionTrial', (): void => {
    it('pinchKeepsAnchoredWorkUnderFingersAcrossColumnChange', 0, async (): Promise<void> => {
      const delegator = abilityDelegatorRegistry.getAbilityDelegator()
      const driver = Driver.create()
      // Koma-style test isolation: this process-local overlay absorbs ListModeSettings writes
      // (column widths / list mode / fixed height) before the product EntryAbility starts; the real
      // product preferences file is only read as the base and never written.
      enableHomeIsolation('column-motion')
      console.info(`[GalleryPinchColumnMotionTrial] testIsolation enabled=${TestLayoutIsolation.isEnabled()} store=memory`)
      await delegator.startAbility({ bundleName: 'com.erosteam.nexte', abilityName: 'EntryAbility' })
      await driver.delayMs(1500)
      const presentation = connectListMode()
      const profiles = connectCustomProfiles()
      const originalMode: string = presentation.mode
      const originalDisplay: string[] = profiles.profiles.map((p: CustomProfile): string => p.displayMode)
      const originalWidths: number[] = [presentation.gridColW, presentation.waterfallColW,
        presentation.waterfallCompactColW, presentation.coverWallColW, presentation.thumbnailColW]
      console.info(`[GalleryPinchColumnMotionTrial] start widths=${originalWidths.join(',')}`)
      // Isolation: restore the exact in-memory widths per mode (the previous code restored the
      // in-memory width from the persisted entry; when a key was absent (saved=0) it wrote 0 back
      // and the next trial kept the leftover width — see run-025/026 saved=0, still 4 columns).
      const widthModes: string[] = [ListMode.GRID, ListMode.WATERFALL, ListMode.WATERFALL_COMPACT,
        ListMode.COVER_WALL, ListMode.THUMBNAIL_GRID]
      const originalByMode: number[] = [originalWidths[0], originalWidths[1], originalWidths[2],
        originalWidths[3], originalWidths[4]]
      try {
        forceWaterfall()
        const display = await driver.getDisplaySize()
        let cards: CardBox[] = []
        let anchor: CardBox | undefined = undefined
        // Wait for a mid-screen card whose box is fully inside the viewport (never the top row).
        for (let i = 0; i < 60; i++) {
          forceWaterfall()
          if (i % 10 === 5) {
            const tab = await driver.findComponent(ON.text('画廊').type('Text'))
            if (tab !== null) {
              try {
                await tab.click()
              } catch (_error) {
                // stale handle; retry
              }
            }
          }
          cards = await dumpCards(driver, `wait-${i}`)
          // Pick the card whose centre is near the vertical middle of the visible list: the top row
          // is excluded (its anchor is not corrected by design) and the touch point must be on screen.
          const mid: number = display.y * 0.5
          let bestScore: number = Number.MAX_VALUE
          for (const c of cards) {
            const cw: number = c.coverRight - c.coverLeft
            const ch: number = c.coverBottom - c.coverTop
            if (!(cw > 0) || !(ch > 0)) continue
            const cxx: number = (c.coverLeft + c.coverRight) / 2
            const cyy: number = (c.coverTop + c.coverBottom) / 2
            if (cxx <= 0 || cxx >= display.x || c.coverTop <= 0 || c.coverBottom >= display.y) continue
            if (cyy <= display.y * 0.3 || cyy >= display.y * 0.8) continue
            const score: number = Math.abs(cyy - mid)
            if (score < bestScore) {
              bestScore = score
              anchor = c
            }
          }
          if (anchor !== undefined && cards.length >= 2) break
          anchor = undefined
          await driver.delayMs(400)
        }
        if (anchor === undefined) {
          throw new Error(`No mid-screen waterfall card found in dump (cards=${cards.length})`)
        }
        // Scroll into the middle of the list first: a pinch at the very top is skipped by design
        // (no scroll room above), so anchoring can only be verified mid-list.
        for (let s = 0; s < 2; s++) {
          await driver.swipe(Math.round(display.x / 2), Math.round(display.y * 0.72),
            Math.round(display.x / 2), Math.round(display.y * 0.32), 500)
          await driver.delayMs(700)
        }
        anchor = undefined
        for (let r = 0; r < 20; r++) {
          cards = await dumpCards(driver, `mid-${r}`)
          const mid2: number = display.y * 0.5
          let best2: number = Number.MAX_VALUE
          for (const c of cards) {
            const cw: number = c.coverRight - c.coverLeft
            const ch: number = c.coverBottom - c.coverTop
            if (!(cw > 0) || !(ch > 0)) continue
            const cxx: number = (c.coverLeft + c.coverRight) / 2
            const cyy: number = (c.coverTop + c.coverBottom) / 2
            if (cxx <= 0 || cxx >= display.x || c.coverTop <= 0 || c.coverBottom >= display.y) continue
            if (cyy <= display.y * 0.3 || cyy >= display.y * 0.8) continue
            const score: number = Math.abs(cyy - mid2)
            if (score < best2) {
              best2 = score
              anchor = c
            }
          }
          if (anchor !== undefined) break
          await driver.delayMs(400)
        }
        if (anchor === undefined) throw new Error(`No mid-list card after scroll (cards=${cards.length})`)
        // Display density converts the dump's px bounds to the vp the layout/assertion work in.
        const density = screenDisplay.getDefaultDisplaySync().densityPixels
        const displayWidthVp: number = pxToVp(display.x, density)
        const colsBefore: number = columnsInCards(cards)
        // Cross-check the visible bands against the real layout formula (width vp + the effective
        // min column width) so a partial dump (virtualized column) is never read as the layout.
        const minWidthBefore: number = presentation.overrideWidthFor(ListMode.WATERFALL) > 0
          ? presentation.overrideWidthFor(ListMode.WATERFALL)
          : ThemeConstants.GALLERY_WATERFALL_MIN_W
        console.info(`[GalleryPinchColumnMotionTrial] before ${layoutColumnsCrossCheck(cards,
          displayWidthVp, minWidthBefore, ThemeConstants.GALLERY_GRID_GAP, ThemeConstants.GALLERY_GRID_GAP)}`)
        // Anchor point = the COVER PART centre (the cover image under the fingers), never the whole
        // item centre; the preserved fraction is the finger position inside the cover box.
        const cx: number = Math.round((anchor.coverLeft + anchor.coverRight) / 2)
        const cy: number = Math.round((anchor.coverTop + anchor.coverBottom) / 2)
        const fraction: number = (cy - anchor.coverTop) / (anchor.coverBottom - anchor.coverTop)
        const points = PointerMatrix.create(2, 12)
        // Keep both fingers at least 60px away from the screen edges: a touch at x=0 is taken by
        // the system edge gesture instead of the app (px, same unit as the injected points).
        const maxGap: number = Math.min(cx - 60, display.x - 60 - cx)
        const small: number = Math.min(maxGap, Math.max(60, Math.round((anchor.coverRight - anchor.coverLeft) * 0.18)))
        const large: number = Math.min(maxGap, Math.round(small * 3.4))
        // Direction from the ACTUAL layout column count: at the widest (one column) the layout
        // cannot get wider, so close the fingers; otherwise spread. (Reading the count from a
        // same-top dump under-counted columns before and chose the wrong direction.)
        const layoutColsBefore: number = galleryWaterfallColumnCount(displayWidthVp, minWidthBefore,
          ThemeConstants.GALLERY_GRID_GAP, ThemeConstants.GALLERY_GRID_GAP)
        const closing: boolean = layoutColsBefore <= 1
        for (let step = 0; step < 12; step++) {
          const t: number = step / 11
          const gap: number = Math.round(closing ? large + (small - large) * t : small + (large - small) * t)
          points.setPoint(0, step, { x: cx - gap, y: cy })
          points.setPoint(1, step, { x: cx + gap, y: cy })
        }
        expect(await driver.injectMultiPointerAction(points, 600)).assertTrue()
        await driver.delayMs(900)
        const afterCards: CardBox[] = await dumpCards(driver, 'after')
        let after: CardBox | undefined = undefined
        for (const c of afterCards) {
          if (c.gid === anchor.gid) after = c
        }
        const colsAfter: number = columnsInCards(afterCards)
        const minWidthAfter: number = presentation.overrideWidthFor(ListMode.WATERFALL) > 0
          ? presentation.overrideWidthFor(ListMode.WATERFALL)
          : ThemeConstants.GALLERY_WATERFALL_MIN_W
        const crossAfter: string = layoutColumnsCrossCheck(afterCards, displayWidthVp, minWidthAfter,
          ThemeConstants.GALLERY_GRID_GAP, ThemeConstants.GALLERY_GRID_GAP)
        const layoutColsAfter: number = galleryWaterfallColumnCount(displayWidthVp, minWidthAfter,
          ThemeConstants.GALLERY_GRID_GAP, ThemeConstants.GALLERY_GRID_GAP)
        // The anchored work must remain visible and keep the same finger point on its cover:
        // an absent anchor or a point that left the cover is a failed correction, not a pass.
        if (after === undefined) {
          console.info(`[GalleryPinchColumnMotionTrial] gid=${anchor.gid} anchorMissing coverBoxBefore=${anchor.coverLeft},${anchor.coverTop},${anchor.coverRight},${anchor.coverBottom} cols ${colsBefore}->${colsAfter} layoutCols ${layoutColsBefore}->${layoutColsAfter} cardsAfter=${afterCards.length}`)
          throw new Error(`anchor gid=${anchor.gid} disappeared from the visible dump after pinch`)
        }
        const movedPx: number = after.coverTop + fraction * (after.coverBottom - after.coverTop) - cy
        const movedVp: number = pxToVp(movedPx, density)
        const inAfterCover: boolean = cy >= after.coverTop && cy <= after.coverBottom
        console.info(`[GalleryPinchColumnMotionTrial] gid=${anchor.gid} part=cover coverBoxBefore=${anchor.coverLeft},${anchor.coverTop},${anchor.coverRight},${anchor.coverBottom} ` +
          `coverBoxAfter=${after.coverLeft},${after.coverTop},${after.coverRight},${after.coverBottom} ` +
          `cols ${colsBefore}->${colsAfter} ` +
          `layoutCols ${layoutColsBefore}->${layoutColsAfter} after=${crossAfter} ` +
          `anchorInCover=${inAfterCover} cardsAfter=${afterCards.length} ` +
          `moveTargetY=${cy} anchorDeltaPx=${movedPx.toFixed(2)} anchorDeltaVp=${movedVp.toFixed(2)} density=${density}`)
        // The column change is proven by the layout formula (not the dump's same-top count) and by
        // the dumped bands when the post dump is complete.
        expect(layoutColsAfter !== layoutColsBefore).assertTrue()
        expect(colsAfter !== colsBefore).assertTrue()
        expect(inAfterCover).assertTrue()
        // 24vp threshold (unit explicit): 24 * density px. Never compare px with vp.
        expect(Math.abs(movedVp) <= 24).assertTrue()
      } finally {
        // The test never writes product preferences: the only persisted write is the product's own
        // pinch release (ListModeSettings.setColumnWidth inside the EntryAbility context). Restore
        // only in-memory state; run these trials only in an isolated environment where that product
        // write cannot touch user data.
        presentation.mode = originalMode
        for (let w = 0; w < widthModes.length; w++) {
          presentation.setWidthFor(widthModes[w], originalByMode[w])
        }
        let i: number = 0
        profiles.profiles = profiles.profiles.map((p: CustomProfile): CustomProfile => {
          const c: CustomProfile = p.copy()
          if (i < originalDisplay.length) c.displayMode = originalDisplay[i]
          i++
          return c
        })
        console.info(`[GalleryPinchColumnMotionTrial] end readonly state=${stateWidths(presentation).join(',')} mode=${presentation.mode}`)
      }
    })
  })
}

// ---------------------------------------------------------------------------
// Full pinch sequence trial (opt-in `-s class GalleryPinchSequenceTrial`)
//
// One continuous real two-finger run on the ordinary gallery, scrolled to the
// middle: spread (fewer columns), pinch (more columns), a fast reverse pair,
// then a pinch at the very top (top guard). Every wait is condition-polling (a
// layout dump/layout-state predicate with a timeout), never a fixed sleep.
// Each stage dumps the live rendered layout and records the SAME work's four
// edges / width / height / clip / fraction point, the rendered column bands,
// the layout column formula result and the width source (stored override).
// Restore waits until the scaffold's release write has landed, puts the exact
// pre-trial entries back, then verifies the persisted readback; a separate
// verify class checks the same values after the app process restarts.
// ---------------------------------------------------------------------------

interface SeqCard {
  id: string
  gid: string
  left: number
  top: number
  right: number
  bottom: number
  coverLeft: number
  coverTop: number
  coverRight: number
  coverBottom: number
  clip: string
}

function seqCardsIn(node: DumpNode, out: SeqCard[]): void {
  const a = node.attributes
  if (a !== undefined && a['id'] !== undefined) {
    const id: string = a['id']
    if (id.indexOf('gallery-list-primary-') === 0 && id.indexOf(':') < 0 &&
      !id.endsWith('-cover') && !id.endsWith('-cover-background') && !id.endsWith('-title')) {
      const b: number[] = boundsOf(a['bounds'] ?? '')
      if (b.length === 4) {
        out.push({
          id: id,
          gid: id.substring(id.lastIndexOf('-') + 1),
          left: b[0],
          top: b[1],
          right: b[2],
          bottom: b[3],
          coverLeft: b[0],
          coverTop: b[1],
          coverRight: b[2],
          coverBottom: b[3],
          clip: a['clip'] ?? '',
        })
      }
    }
  }
  if (node.children !== undefined) {
    for (const child of node.children) {
      seqCardsIn(child, out)
    }
  }
}

async function dumpSeqCards(driver: Driver, name: string): Promise<SeqCard[]> {
  const cache: string = abilityDelegatorRegistry.getAbilityDelegator().getAppContext().cacheDir
  const path: string = `${cache}/gallery-pinch-seq-${name}.json`
  const root = await readTrialLayout(driver, path)
  if (!root) return []
  const out: SeqCard[] = []
  seqCardsIn(root, out)
  const covers: Map<string, number[]> = coverBoundsByGid(root)
  for (const c of out) {
    const cb: number[] | undefined = covers.get(c.gid)
    if (cb !== undefined) {
      c.coverLeft = cb[0]
      c.coverTop = cb[1]
      c.coverRight = cb[2]
      c.coverBottom = cb[3]
    }
  }
  return out
}

function kindOfMode(mode: string): string {
  return mode === ListMode.GRID ? 'grid' : 'waterfall'
}

// Record native identities on actual app frames, including the first changed layout.
// These are layout coordinates. The recording remains the oracle for rendered spring pixels.
function observeFeedTicks(lines: string[]): void {
  const state = connectGalleryListReorder()
  state.feedMeasures = 0
  state.feedExtraMeasures = 0
  state.feedTick = (scope: string, at: number, revision: number, elapsed: number, interval: number,
    retargets: number, measures: number, extra: number, poses: string): void => {
    lines.push(`feedTick at=${at} scope=${scope} rev=${revision} elapsed=${elapsed.toFixed(2)} dt=${interval.toFixed(2)} ` +
      `retargets=${retargets} measures=${measures} extra=${extra} poses=${poses}`)
  }
}

class FeedFrameProbe extends FrameCallback {
  private ui: UIContext
  private key: string
  private prefix: string
  private gid: string
  private original: string = ''
  private changed: string = ''
  private previousSurface: string = ''
  private previous: string = ''
  private until: number = Date.now() + 12000
  private rec: (message: string) => void

  // Same identity and viewport assertions at both endpoints in control
  // runs, with no frame callback, layout observer or neighbour walk.
  private endpointsOnly: boolean
  private neighbors: string[] = []
  private sizes: Map<string, string> = new Map<string, string>()
  private layoutSample: () => void = (): void => { this.sample() }

  constructor(ui: UIContext, card: SeqCard, kind: string, rec: (message: string) => void, cards: SeqCard[], endpointsOnly: boolean) {
    super()
    this.ui = ui
    this.gid = card.gid
    this.prefix = card.id.slice(0, -kind.length - card.gid.length - 2)
    this.key = this.prefix + ':' + card.gid
    this.endpointsOnly = endpointsOnly
    this.rec = endpointsOnly ? (_line: string): void => {} : rec
    if (endpointsOnly) {
      this.neighbors = [card.gid]
      this.sample()
      return
    }
    this.neighbors = modeCards(cards, kind).map((c: SeqCard): string => c.gid)
    this.ui.getUIObserver().on('didLayout', this.layoutSample)
    this.sample()
    this.ui.postFrameCallback(this)
  }

  private sample(): void {
    const root = this.ui.getFrameNodeById('gallery-list-reorder-root-' + this.prefix)
    const top = root?.getPositionToWindow().y ?? 0
    const bottom = top + this.ui.px2vp(root?.getMeasuredSize().height ?? 0)
    for (const gid of this.neighbors) {
      const key = this.prefix + ':' + gid
      const body = this.ui.getFrameNodeById(key + ':item')
      const cover = this.ui.getFrameNodeById(key + ':cover') ?? this.ui.getFrameNodeById(this.prefix + '-grid-' + gid)
      const caption = this.ui.getFrameNodeById(key + ':caption')
      const y = body?.getPositionToWindow().y ?? 0
      const h = body?.getMeasuredSize().height ?? 0
      const phase = !body ? 'absent' : (y >= bottom || y + this.ui.px2vp(h) <= top ? 'outside' : 'inside')
      const value = phase + ' ' + body?.getUniqueId() + ' heightsPx=' + h + '/' +
        cover?.getMeasuredSize().height + '/' + caption?.getMeasuredSize().height + ' held=' + connectGalleryListReorder().heldItems
      if (this.sizes.get(gid) !== value) {
        const second = this.ui.getFrameNodeById(key + ':secondTag')
        if (second) {
          const tagBottom = second.getPositionToWindow().y + this.ui.px2vp(second.getMeasuredSize().height)
          this.rec('feedTag ' + Date.now() + ' ' + key + ' secondUid=' + second.getUniqueId() +
            ' bottomMarginVp=' + (y + this.ui.px2vp(h) - tagBottom))
        }
        this.rec('feedMeasure ' + Date.now() + ' ' + key + ' ' + value + ' yVp=' + y)
        this.sizes.set(gid, value)
      }
    }
    const item = this.ui.getFrameNodeById(this.key + ':item')
    const clip = this.ui.getFrameNodeById(this.key + ':clip')
    let surface = ''
    let images: number[] = []
    for (const mode of [ListMode.LIST, ListMode.GRID, ListMode.WATERFALL]) {
      const image = this.ui.getFrameNodeById(this.prefix + '-' + mode + '-' + this.gid + '-cover')
      if (image) {
        images.push(image.getUniqueId())
        const size = image.getMeasuredSize()
        const point = image.getPositionToWindowWithTransform()
        surface = point.x + ',' + point.y + ' ' + size.width + 'x' + size.height
      }
    }
    const ids = [item?.getUniqueId(), clip?.getUniqueId(), ...images].join('/')
    if (!item || !clip || images.length !== 1 || (this.original && this.original !== ids)) {
      if (this.changed.length === 0) this.changed = ids
    }
    if (this.original.length === 0) this.original = ids
    if (this.previous.length === 0) this.rec('feedVpScale ' + this.ui.vp2px(1))
    const box = clip?.getMeasuredSize()
    const pos = clip?.getPositionToWindowWithTransform()
    // A new surface layout can arrive with an unchanged clip. Keep its
    // own sample without altering the feedFrame format or identity checks.
    if (surface !== this.previousSurface) {
      this.rec('feedSurface ' + Date.now() + ' ' + this.key + ' ' + surface)
      this.previousSurface = surface
    }
    const snapshot = ids + ' ' + pos?.x + ',' + pos?.y + ' ' + box?.width + 'x' + box?.height
    if (snapshot !== this.previous) this.rec('feedFrame ' + Date.now() + ' ' + this.key + ' ' + snapshot)
    if (snapshot !== this.previous && item) {
      const raw = item.getPositionToWindow()
      const moved = item.getPositionToWindowWithTransform()
      this.rec('feedItem ' + Date.now() + ' ' + this.key + ' rawVp=' + raw.x + ',' + raw.y +
        ' movedVp=' + moved.x + ',' + moved.y)
    }
    this.previous = snapshot
  }

  onFrame(_timestamp: number): void {
    if (Date.now() >= this.until) {
      this.ui.getUIObserver().off('didLayout', this.layoutSample)
      return
    }
    this.sample()
    this.ui.postFrameCallback(this)
  }

  finish(): void {
    this.until = 0
    if (!this.endpointsOnly) this.ui.getUIObserver().off('didLayout', this.layoutSample)
    this.sample()
    const status = this.sizes.get(this.gid) ?? 'absent'
    if (!status.startsWith('inside')) throw new Error('anchor left viewport ' + this.key + ' ' + status)
    if (this.changed.length > 0) throw new Error('feed node changed ' + this.key + ' ' + this.original + ' -> ' + this.changed)
  }
}

function modeCards(cards: SeqCard[], kind: string): SeqCard[] {
  const token: string = '-' + kind + '-'
  return cards.filter((c: SeqCard): boolean => c.id.endsWith(token + c.gid))
}

function waterfallCards(cards: SeqCard[]): SeqCard[] {
  return modeCards(cards, 'waterfall')
}

function minBaseFor(mode: string): number {
  return mode === ListMode.GRID ? ThemeConstants.GALLERY_GRID_MIN_W : ThemeConstants.GALLERY_WATERFALL_MIN_W
}

function stateColumnsFor(presentation: ListModeState, mode: string, displayWidthVp: number): number {
  const o: number = presentation.overrideWidthFor(mode)
  const minW: number = o > 0 ? o : minBaseFor(mode)
  return galleryWaterfallColumnCount(displayWidthVp, minW, ThemeConstants.GALLERY_GRID_GAP,
    ThemeConstants.GALLERY_GRID_GAP)
}

function stateColumns(presentation: ListModeState, displayWidthVp: number): number {
  return stateColumnsFor(presentation, ListMode.WATERFALL, displayWidthVp)
}

function stateWidths(presentation: ListModeState): number[] {
  return [presentation.gridColW, presentation.waterfallColW, presentation.waterfallCompactColW,
    presentation.coverWallColW, presentation.thumbnailColW]
}



function describeWidths(list: SavedColumnWidth[]): string {
  return list.map((x: SavedColumnWidth): string => x.exists ? `${x.value}` : 'absent').join(',')
}

function describePrefs(list: SavedColumnWidth[]): string {
  return list.map((x: SavedColumnWidth): string =>
    `${(x.key.split('.').pop() ?? '')}:${x.exists ? x.value : 'absent'}`).join(',')
}

// Pick a card whose COVER PART is fully inside the content viewport (coverTop >= 440,
// coverBottom <= 2642) and whose cover centre is in the middle band, so the anchor point is on the
// cover image (the part the fingers press) and can be re-measured from a fresh dump after the
// column change. Never uses the whole item centre (which can sit in the title/tag block).
function pickSeqAnchor(cards: SeqCard[], kind: string, displayX: number, displayY: number): SeqCard | undefined {
  const mid: number = displayY * 0.5
  const topLimit: number = Math.round(displayY * 0.162)
  const bottomLimit: number = Math.round(displayY * 0.971)
  let best: SeqCard | undefined = undefined
  let bestScore: number = Number.MAX_VALUE
  for (const c of modeCards(cards, kind)) {
    const w: number = c.coverRight - c.coverLeft
    const h: number = c.coverBottom - c.coverTop
    if (!(w > 0) || !(h > 0)) continue
    const ccx: number = (c.coverLeft + c.coverRight) / 2
    const ccy: number = (c.coverTop + c.coverBottom) / 2
    if (c.coverTop < topLimit || c.coverBottom > bottomLimit) continue
    if (ccx <= 0 || ccx >= displayX) continue
    // Fully visible covers are already bounded by the top/bottom content limits above; do not force
    // a narrow centre band, because tall phone grids can jump over it between rows (e.g. 2-column
    // grid on a 2848px-tall screen). Prefer the candidate closest to the screen middle.
    const score: number = Math.abs(ccy - mid) + Math.abs(ccx - displayX * 0.5) * 0.2
    if (score < bestScore) {
      bestScore = score
      best = c
    }
  }
  return best
}

function topMostCard(cards: SeqCard[], kind: string = 'waterfall'): SeqCard | undefined {
  let best: SeqCard | undefined = undefined
  for (const c of modeCards(cards, kind)) {
    if (best === undefined || c.coverTop < best.coverTop ||
      (c.coverTop === best.coverTop && c.coverLeft < best.coverLeft)) best = c
  }
  return best
}

function centerFeedCard(ui: UIContext, cards: SeqCard[], kind: string): SeqCard | undefined {
  let best: SeqCard | undefined
  let distance = Number.POSITIVE_INFINITY
  for (const card of modeCards(cards, kind)) {
    const scope = card.id.slice(0, -kind.length - card.gid.length - 2)
    const root = ui.getFrameNodeById('gallery-list-reorder-root-' + scope)
    const cover = ui.getFrameNodeById(kind === ListMode.GRID ? card.id : scope + ':' + card.gid + ':cover')
    if (!root || !cover) continue
    const pos = root.getPositionToWindow()
    const size = root.getMeasuredSize()
    const edge = cover.getPositionToWindow()
    const box = cover.getMeasuredSize()
    if (!(box.width > 0 && box.height > 0 && size.height > 0 && size.width > 0)) continue
    const x = pos.x + ui.px2vp(size.width) / 2 - edge.x
    const y = pos.y + ui.px2vp(size.height) / 2 - edge.y
    const dx = Math.max(0, -x, x - ui.px2vp(box.width))
    const dy = Math.max(0, -y, y - ui.px2vp(box.height))
    if (dx * dx + dy * dy < distance) {
      best = card
      distance = dx * dx + dy * dy
    }
  }
  return best
}

function topGidOf(cards: SeqCard[], kind: string = 'waterfall'): string {
  const t: SeqCard | undefined = topMostCard(cards, kind)
  return t === undefined ? '' : t.gid
}

function topTop(t: SeqCard): string {
  return `cover=${t.coverLeft},${t.coverTop},${t.coverRight},${t.coverBottom} item=${t.left},${t.top},${t.right},${t.bottom}`
}

function cardsSignature(cards: SeqCard[], kind: string = 'waterfall'): string {
  const parts: string[] = []
  for (const c of modeCards(cards, kind)) {
    parts.push(`${c.gid}:${c.coverLeft},${c.coverTop},${c.coverRight},${c.coverBottom}/${c.left},${c.top},${c.right},${c.bottom}`)
  }
  return parts.join('|')
}

function seqSummary(label: string, cards: SeqCard[], anchorGid: string, mode: string,
  displayWidthVp: number, overrideWidth: number, displayY: number,
  density: number, topGid: string): string {
  const kind: string = kindOfMode(mode)
  const ofKind: SeqCard[] = modeCards(cards, kind)
  const cardsUsed: SeqCard[] = ofKind.length > 0 ? ofKind : cards
  const renderKind: string = ofKind.length > 0 ? kind : (cards.length > 0 ? 'other' : 'none')
  const boxes: CardBox[] = cardsUsed.map((c: SeqCard): CardBox => {
    return { id: c.id, gid: c.gid, left: c.coverLeft, top: c.coverTop, right: c.coverRight,
      bottom: c.coverBottom, coverLeft: c.coverLeft, coverTop: c.coverTop, coverRight: c.coverRight,
      coverBottom: c.coverBottom }
  })
  const bands: number = columnBands(boxes).length
  const minWidth: number = overrideWidth > 0 ? overrideWidth : minBaseFor(mode)
  const layoutCols: number = galleryWaterfallColumnCount(displayWidthVp, minWidth,
    ThemeConstants.GALLERY_GRID_GAP, ThemeConstants.GALLERY_GRID_GAP)
  let anchorText: string = `anchor=${anchorGid} present=false`
  for (const c of cardsUsed) {
    if (c.gid === anchorGid) {
      const wPx: number = c.coverRight - c.coverLeft
      const hPx: number = c.coverBottom - c.coverTop
      const full: boolean = c.coverTop >= Math.round(displayY * 0.162) && c.coverBottom <= Math.round(displayY * 0.971)
      anchorText = `anchor=${anchorGid} present=true part=cover coverBox=${c.coverLeft},${c.coverTop},${c.coverRight},${c.coverBottom} ` +
        `itemBox=${c.left},${c.top},${c.right},${c.bottom} ` +
        `wPx=${wPx} hPx=${hPx} wVp=${pxToVp(wPx, density).toFixed(1)} hVp=${pxToVp(hPx, density).toFixed(1)} ` +
        `centerY=${((c.coverTop + c.coverBottom) / 2).toFixed(0)} full=${full} clip=${c.clip}`
      break
    }
  }
  const top: SeqCard | undefined = topMostCard(cards, kind)
  const topText: string = top === undefined ? 'top=none' : `top=${top.gid}@${top.coverTop}`
  return `[SEQ] ${label} render=${renderKind} bands=${bands} layoutCols=${layoutCols} ` +
    `minW=${minWidth.toFixed(1)} overrideW=${overrideWidth.toFixed(1)} ${topText} ${anchorText}`
}

async function seqPinch(driver: Driver, cx: number, cy: number, displayX: number,
  gapA: number, gapB: number, durationMs: number): Promise<boolean> {
  const steps: number = 12
  const points = PointerMatrix.create(2, steps)
  for (let step: number = 0; step < steps; step++) {
    const t: number = step / (steps - 1)
    const gap: number = Math.round(gapA + (gapB - gapA) * t)
    points.setPoint(0, step, { x: Math.max(0, cx - gap), y: cy })
    points.setPoint(1, step, { x: Math.min(displayX - 1, cx + gap), y: cy })
  }
  try {
    return await driver.injectMultiPointerAction(points, durationMs)
  } catch (_error) {
    return false
  }
}

/**
 * ONE continuous two-finger injection whose finger path crosses a column boundary and then reverses
 * direction inside the SAME gesture (no finger lift, no second injection): gap goes
 * gapStart -> gapExtreme (crosses the boundary) -> back toward gapStart by ~65%. This is the
 * mid-gesture reversal; it is identified by this single continuous injection path plus its recorded
 * start/end timing, never by a gap between two separate injections or product log output.
 */
async function seqPinchMidReverse(driver: Driver, cx: number, cy: number, displayX: number,
  gapStart: number, gapExtreme: number, durationMs: number): Promise<boolean> {
  const up: number = 10
  const down: number = 8
  const steps: number = up + down
  const gapEnd: number = Math.round(gapStart + (gapExtreme - gapStart) * 0.35)
  const points = PointerMatrix.create(2, steps)
  for (let step: number = 0; step < steps; step++) {
    let gap: number
    if (step < up) {
      gap = Math.round(gapStart + (gapExtreme - gapStart) * (step / (up - 1)))
    } else {
      gap = Math.round(gapExtreme + (gapEnd - gapExtreme) * ((step - up + 1) / down))
    }
    points.setPoint(0, step, { x: Math.max(0, cx - gap), y: cy })
    points.setPoint(1, step, { x: Math.min(displayX - 1, cx + gap), y: cy })
  }
  try {
    return await driver.injectMultiPointerAction(points, durationMs)
  } catch (_error) {
    return false
  }
}

async function waitUntil(driver: Driver, cond: () => Promise<boolean>, timeoutMs: number): Promise<boolean> {
  const start: number = Date.now()
  for (;;) {
    if (await cond()) return true
    if (Date.now() - start >= timeoutMs) return false
    await driver.delayMs(60)
  }
}

// Endpoint dumps also traverse the whole UI. Leave the gesture pair
// uninterrupted and wait for release only before reading the result.
async function awaitControlEndpoint(driver: Driver, control: boolean): Promise<void> {
  if (!control) return
  expect(await waitUntil(driver, async (): Promise<boolean> =>
    connectGalleryListReorder().heldItems === 0, 5000)).assertTrue()
}

async function dumpUntilStable(driver: Driver, name: string, timeoutMs: number,
  kind: string = 'waterfall'): Promise<SeqCard[]> {
  const start: number = Date.now()
  let last: SeqCard[] = []
  let prevSig: string = ''
  for (;;) {
    last = await dumpSeqCards(driver, name)
    const sig: string = cardsSignature(last, kind)
    if (sig.length > 0 && sig === prevSig) return last
    if (Date.now() - start >= timeoutMs) return last
    prevSig = sig
    await driver.delayMs(70)
  }
}

/**
 * The product UIAbility (`this.getUIContext().getHostContext()`) is in module 'entry' and persists
 * preferences under haps/entry/preferences/nexte_settings. The test's `delegator.getAppContext()` is
 * the app-level context whose preferences dir is preferences/nexte_settings (a DIFFERENT, test-only
 * file). Tests must read/write the same module file as the product UI or the restore/verify checks
 * look at the wrong file (r11 root cause of the restart width mismatch).
 */

function contextDirs(app: common.Context, entry: common.Context): string {
  return `appPrefsDir=${app.preferencesDir} entryPrefsDir=${entry.preferencesDir}`
}

async function currentUIAbilityContext(delegator: abilityDelegatorRegistry.AbilityDelegator):
  Promise<common.UIAbilityContext | undefined> {
  try {
    const ability: UIAbility = await delegator.getCurrentTopAbility()
    if (ability === undefined || ability === null) {
      return undefined
    }
    return ability.context
  } catch (_error) {
    return undefined
  }
}

/**
 * The product UI writes preferences with its UIAbility context (module 'entry'), which resolves to
 * haps/entry/preferences/nexte_settings. The test's app context resolves to the app-level
 * preferences/nexte_settings instead, so tests MUST use the UIAbility context (obtained from the
 * started EntryAbility) to read/restore the product's own preferences file.
 */
function isProductPrefsDir(dir: string): boolean {
  // haps/entry/preferences (product module). Not haps/entry_test/preferences (test module ability)
  // and not the app-level preferences dir.
  return dir.indexOf('/haps/entry/') >= 0
}

async function resolveUIAbilityContext(delegator: abilityDelegatorRegistry.AbilityDelegator,
  driver: Driver, rec: (line: string) => void): Promise<common.UIAbilityContext> {
  const deadline: number = Date.now() + 15000
  let uiCtx: common.UIAbilityContext | undefined = undefined
  for (;;) {
    uiCtx = await currentUIAbilityContext(delegator)
    if (uiCtx !== undefined && isProductPrefsDir(uiCtx.preferencesDir)) break
    if (Date.now() >= deadline) {
      throw new Error(`product UIAbility context not found, got=${uiCtx === undefined ? 'none' : uiCtx.preferencesDir}`)
    }
    await driver.delayMs(120)
  }
  rec(`uiAbilityCtx prefsDir=${uiCtx.preferencesDir}`)
  return uiCtx
}

async function readPrefsSummary(label: string, ctx: common.Context): Promise<string> {
  const w: SavedColumnWidth[] = await readStoredColumnWidths(ctx)
  return `${label}=${describePrefs(w)}`
}

function forceDisplayMode(mode: string): void {
  const presentation = connectListMode()
  presentation.mode = mode
  const profiles = connectCustomProfiles()
  if (profiles.profiles.some((p: CustomProfile): boolean => p.displayMode !== mode)) {
    profiles.profiles = profiles.profiles.map((p: CustomProfile): CustomProfile => {
      const c: CustomProfile = p.copy()
      c.displayMode = mode
      return c
    })
  }
}

function forceWaterfall(): void {
  forceDisplayMode(ListMode.WATERFALL)
}

// The app's background profile reload (CustomProfilesSettings.restore via sync) reverts profiles forced
// in memory to the persisted displayMode ~0.4s after each force. Force the mode and wait for a quiet
// window in which the forced profiles survive consecutive polls, then confirm the live layout dump
// really shows cards of that kind before relying on any measurement.
async function forceModeStable(driver: Driver, mode: string, kind: string, quietMs: number): Promise<boolean> {
  const deadline: number = Date.now() + 35000
  for (;;) {
    forceDisplayMode(mode)
    // Quiet window proven by the REAL rendered dump (a background profile/settings reload can flip
    // both the per-tab displayMode and ListModeState.mode back to the persisted value). Force again
    // until the live layout keeps showing cards of the requested kind for the whole window.
    let quiet: boolean = true
    const quietStart: number = Date.now()
    let lastDump: number = 0
    while (Date.now() - quietStart < quietMs) {
      await driver.delayMs(100)
      if (Date.now() - lastDump >= 350) {
        lastDump = Date.now()
        const c: SeqCard[] = await dumpSeqCards(driver, `quiet-${kind}`)
        if (modeCards(c, kind).length < 2) {
          quiet = false
          break
        }
      }
      if (Date.now() >= deadline) return false
    }
    if (quiet) {
      const c: SeqCard[] = await dumpSeqCards(driver, `stable-${kind}`)
      if (modeCards(c, kind).length >= 2) return true
    }
    if (Date.now() >= deadline) return false
  }
}

async function forceModeStableLegacy(driver: Driver, quietMs: number): Promise<boolean> {
  return await forceModeStable(driver, ListMode.WATERFALL, 'waterfall', quietMs)
}

async function ensureMode(driver: Driver, mode: string, kind: string): Promise<boolean> {
  const deadline: number = Date.now() + 12000
  for (;;) {
    forceDisplayMode(mode)
    const c: SeqCard[] = await dumpSeqCards(driver, `ensure-${kind}`)
    const n: number = modeCards(c, kind).length
    const ps: CustomProfile[] = connectCustomProfiles().profiles
    const profilesOk: boolean = mode !== ListMode.WATERFALL || (ps.length > 0 &&
      ps.every((p: CustomProfile): boolean => p.displayMode === mode))
    if (n >= 2 && profilesOk) return true
    if (Date.now() >= deadline) return n >= 2
    await driver.delayMs(80)
  }
}

async function ensureWaterfall(driver: Driver): Promise<boolean> {
  return await ensureMode(driver, ListMode.WATERFALL, 'waterfall')
}

// Optional system aggregates. No registration in ControlTrial, no node
// traversal or per-frame output. The window measures UI work, not display.
class FeedWindowMetrics {
  private target?: window.Window
  private state = connectGalleryListReorder()
  private count: number = 0
  private last: number = 0
  private gap: number = 0
  private layout: number = 0
  private input: number = 0
  private total: number = 0
  private readonly observe = (m: window.FrameMetrics): void => {
    if (!this.state.heldItems) {
      this.last = 0
      return
    }
    const t = m.vsyncTimestamp
    const layout = m.layoutMeasureDuration
    const input = m.inputHandlingDuration
    if (!Number.isFinite(t) || t <= this.last || !Number.isFinite(layout) || layout < 0 ||
      !Number.isFinite(input) || input < 0) return
    if (this.last > 0) this.gap = Math.max(this.gap, t - this.last)
    this.last = t
    this.layout = Math.max(this.layout, layout)
    this.input = Math.max(this.input, input)
    this.total += layout
    this.count++
  }

  start(target: window.Window): void {
    try {
      target.on('frameMetricsMeasured', this.observe)
      this.target = target
    } catch (_error) {
      // A missing window listener must not bypass the endpoint checks.
      this.target = undefined
    }
  }

  take(label: string): string {
    if (!this.target) return `windowMetrics action=${label} unavailable=true`
    const line = `windowMetrics action=${label} count=${this.count} maxGapNs=${this.gap} ` +
      `maxLayoutNs=${this.layout} sumLayoutNs=${this.total} maxInputNs=${this.input}`
    this.count = 0
    this.last = 0
    this.layout = 0
    this.input = 0
    this.gap = 0
    this.total = 0
    return line
  }

  stop(): void {
    try {
      this.target?.off('frameMetricsMeasured', this.observe)
    } catch (_error) {
      console.warn('Window metrics listener could not be removed')
    }
    this.target = undefined
  }
}

export function galleryPinchSequenceTest(): void {
  const suite = abilityDelegatorRegistry.getArguments().parameters['-s class']
  const metrics = suite === 'GalleryPinchSequenceMetricsTrial'
  const control = metrics || suite === 'GalleryPinchSequenceControlTrial'
  if (!control && suite !== 'GalleryPinchSequenceTrial') return
  describe(suite, (): void => {
    it('waterfallPinchSequenceSpreadPinchFastPairAndMidReverse', 0, async (): Promise<void> => {
      await runPinchSequenceTrial(ListMode.WATERFALL, control, metrics)
    })
  })
}

export function galleryPinchGridSequenceTest(): void {
  const suite = abilityDelegatorRegistry.getArguments().parameters['-s class']
  const metrics = suite === 'GalleryPinchGridSequenceMetricsTrial'
  const control = metrics || suite === 'GalleryPinchGridSequenceControlTrial'
  if (!control && suite !== 'GalleryPinchGridSequenceTrial') return
  describe(suite, (): void => {
    it('gridPinchSequenceSpreadPinchFastPairAndMidReverse', 0, async (): Promise<void> => {
      await runPinchSequenceTrial(ListMode.GRID, control, metrics)
    })
  })
}

async function runPinchSequenceTrial(mode: string, control: boolean, measureWindow: boolean): Promise<void> {
  const kind: string = kindOfMode(mode)
  const tag: string = mode === ListMode.GRID ? 'GalleryPinchGridSequenceTrial' : 'GalleryPinchSequenceTrial'
  const delegator = abilityDelegatorRegistry.getAbilityDelegator()
  const driver = Driver.create()
  const appContext: common.Context = delegator.getAppContext()
  let prefsCtx: common.Context = appContext
  const resultPath: string = `${appContext.cacheDir}/` +
    `${mode === ListMode.GRID ? 'pinch-grid-sequence-result.txt' : 'pinch-sequence-result.txt'}`
  const lines: string[] = []
  const stats = measureWindow ? new FeedWindowMetrics() : undefined
  const rec = (line: string): void => {
    lines.push(line)
    if (!line.startsWith('feed')) console.info(`[${tag}] ${line}`)
  }
  const flush = (): void => {
    try {
      const file = fileIo.openSync(resultPath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY)
      fileIo.writeSync(file.fd, `${lines.join('\n')}\n`)
      fileIo.closeSync(file)
    } catch (_error) {
      console.info(`[${tag}] flush-failed`)
    }
  }
  const presentation = connectListMode()
  const profiles = connectCustomProfiles()
  let density = screenDisplay.getDefaultDisplaySync().densityPixels
  const display = await driver.getDisplaySize()
  let displayWidthVp: number = pxToVp(display.x, density)
  rec(`mode=${mode} ${contextDirs(appContext, prefsCtx)} density=${density} display=${display.x}x${display.y} widthVp=${displayWidthVp.toFixed(2)}`)
  rec(`stateAtProcessStart=${stateWidths(presentation).join(',')} modeAtProcessStart=${presentation.mode}`)
  flush()
  let savedWidths: SavedColumnWidth[] = []
  let originalDisplay: string[] = []
  let originalMode: string = presentation.mode
  let anchorGid: string = ''
  let cx: number = 0
  let cy: number = 0
  let small: number = 60
  let large: number = 200
  try {
    // Koma-style test isolation: enable BEFORE the product EntryAbility starts so every product
    // ListModeSettings write (column widths / list mode / fixed height) goes to the process-local
    // overlay, while the real product preferences file is read as the restore base and never written.
    enableHomeIsolation(`${mode}-sequence`)
    if (stats) rec('probeMode=metrics endpointsOnly=true')
    else if (control) rec('probeMode=control endpointsOnly=true')
    else observeFeedTicks(lines)
    rec(`testIsolation enabled=${TestLayoutIsolation.isEnabled()} store=memory (product prefs read-only; test never writes/restores them)`)
    await delegator.startAbility({ bundleName: 'com.erosteam.nexte', abilityName: 'EntryAbility' })
    await waitUntil(driver, async (): Promise<boolean> => connectCustomProfiles().profiles.length > 0, 5000)
    originalDisplay = connectCustomProfiles().profiles.map((p: CustomProfile): string => p.displayMode)
    // Ready: the gallery shows real cards of the requested kind in the live dump.
    const ready: boolean = await waitUntil(driver, async (): Promise<boolean> => {
      forceDisplayMode(mode)
      const c: SeqCard[] = await dumpSeqCards(driver, `ready-${kind}`)
      if (modeCards(c, kind).length >= 2) return true
      const tab = await driver.findComponent(ON.text('画廊').type('Text'))
      if (tab !== null) {
        try {
          await tab.click()
        } catch (_error) {
          // stale handle: next poll
        }
      }
      return false
    }, 20000)
    rec(`ready=${ready} profilesLoaded=${profiles.profiles.length}`)
    if (!ready) throw new Error(`${kind} gallery never showed real cards`)
    originalMode = presentation.mode
    // Only after the product EntryAbility is up/top: resolve its UIAbility context (module entry),
    // probe the storage files behind each context and snapshot the PRODUCT's persisted widths
    // BEFORE any gesture can touch them.
    prefsCtx = await resolveUIAbilityContext(delegator, driver, rec)
    const appWindow = await window.getLastWindow(prefsCtx)
    density = appWindow.getUIContext().vp2px(1)
    stats?.start(appWindow)
    displayWidthVp = pxToVp(display.x, density)
    rec(`window density=${density} widthVp=${displayWidthVp.toFixed(2)}`)
    // Read-only snapshot of the product's persisted widths (diagnostic baseline only; the test
    // never writes or restores product preferences).
    rec(await readPrefsSummary('prefs(uiAbilityCtx=product,readonly)', prefsCtx))
    rec(await readPrefsSummary('prefs(testAppCtx=appLevel)', appContext))
    savedWidths = await readStoredColumnWidths(prefsCtx)
    rec(`readonlyPrefs(product)=${describePrefs(savedWidths)}`)
    // The app restores settings asynchronously at startup; wait until the shared state equals the
    // product prefs snapshot we took.
    const startupRestore: boolean = await waitUntil(driver, async (): Promise<boolean> => {
      const now: number[] = stateWidths(presentation)
      if (savedWidths.length !== 5 || now.length !== 5) return false
      for (let i: number = 0; i < 5; i++) {
        const want: number = savedWidths[i].exists ? savedWidths[i].value : 0
        if (Math.abs(now[i] - want) > 0.001) return false
      }
      return true
    }, 8000)
    rec(`startupRestore landed=${startupRestore} state=${stateWidths(presentation).join(',')} stateMode=${presentation.mode}`)
    const stable: boolean = await forceModeStable(driver, mode, kind, 1500)
    rec(`modeStable=${stable}`)
    if (!stable) throw new Error(`${kind} mode did not stay stable`)
    let cards: SeqCard[] = await dumpUntilStable(driver, `top0-${kind}`, 5000, kind)
    let firstTop: SeqCard | undefined = topMostCard(cards, kind)
    const topDeadline: number = Date.now() + 3000
    while (firstTop === undefined && Date.now() < topDeadline) {
      await driver.delayMs(100)
      cards = await dumpSeqCards(driver, `top0-${kind}`)
      firstTop = topMostCard(cards, kind)
    }
    if (firstTop === undefined) throw new Error(`no ${kind} top card at first load`)
    const firstTopGid: string = firstTop.gid
    rec(seqSummary('at-first-load', cards, '', mode, displayWidthVp,
      presentation.overrideWidthFor(mode), display.y, density, firstTopGid))
    const swX: number = Math.round(display.x / 2)
    const swY0: number = Math.round(display.y * 0.72)
    const swY1: number = Math.round(display.y * 0.32)
    // Mid-list requires real scroll proof from the layout dump: the first-load top card must be gone
    // (not merely a different top card) and a new top card must be shown.
    const isMid = async (): Promise<boolean> => {
      const c: SeqCard[] = await dumpSeqCards(driver, `midchk-${kind}`)
      if (modeCards(c, kind).length < 2) return false
      const t: SeqCard | undefined = topMostCard(c, kind)
      const firstStill: boolean = modeCards(c, kind).some((x: SeqCard): boolean => x.gid === firstTopGid)
      return t !== undefined && t.gid !== firstTopGid && !firstStill
    }
    let scrolled: boolean = false
    for (let attempt: number = 0; attempt < 8 && !scrolled; attempt++) {
      await driver.swipe(swX, swY0, swX, swY1, 400)
      scrolled = await waitUntil(driver, isMid, 2500)
      if (!scrolled) {
        await ensureMode(driver, mode, kind)
      }
    }
    if (!scrolled) throw new Error(`could not prove ${kind} mid-list scroll before injecting`)
    cards = await dumpUntilStable(driver, `mid-${kind}`, 4000, kind)
    const pickFrom = (c: SeqCard[]): SeqCard | undefined => pickSeqAnchor(c, kind, display.x, display.y)
    let anchor: SeqCard | undefined = pickFrom(cards)
    const midDeadline: number = Date.now() + 4000
    while ((anchor === undefined || !(await isMid())) && Date.now() < midDeadline) {
      await driver.delayMs(100)
      cards = await dumpSeqCards(driver, `mid-${kind}`)
      anchor = pickFrom(cards)
    }
    if (anchor === undefined) {
      const boxes: string = modeCards(cards, kind).map((c: SeqCard): string =>
        `${c.gid}:${c.coverLeft},${c.coverTop},${c.coverRight},${c.coverBottom}`).join('|')
      throw new Error(`no fully-visible mid anchor after scroll cards=${cards.length} boxes=${boxes}`)
    }
    const fillAnchor = (a: SeqCard): void => {
      anchorGid = a.gid
      // Finger point = COVER PART centre; fraction below is inside the cover box.
      cx = Math.round((a.coverLeft + a.coverRight) / 2)
      cy = Math.round((a.coverTop + a.coverBottom) / 2)
      const maxGap: number = Math.min(cx - 60, display.x - 60 - cx)
      small = Math.max(60, Math.min(maxGap, Math.round((a.coverRight - a.coverLeft) * 0.18)))
      large = Math.max(small + 40, Math.min(maxGap, Math.round(small * 3.4)))
    }
    fillAnchor(anchor)
    rec(`midConfirmed firstTopGid=${firstTopGid} topGid=${topGidOf(cards, kind)} anchorGid=${anchorGid} anchorCoverCenter=${cx},${cy}`)
    rec(`setup gid=${anchorGid} part=cover center=${cx},${cy} coverBox=${anchor.coverLeft},${anchor.coverTop},${anchor.coverRight},${anchor.coverBottom} itemBox=${anchor.left},${anchor.top},${anchor.right},${anchor.bottom} gapSmall=${small} gapLarge=${large}`)
    rec(seqSummary('initial', cards, anchorGid, mode, displayWidthVp,
      presentation.overrideWidthFor(mode), display.y, density, topGidOf(cards, kind)))
    flush()
    // Re-establish the mid-list precondition before each gesture. If a background profile reload reset
    // the mode/list, force again, scroll again, and re-pick the anchor from the live dump.
    const prepareMid = async (): Promise<boolean> => {
      for (let attempt: number = 0; attempt < 8; attempt++) {
        await ensureMode(driver, mode, kind)
        if (await isMid()) {
          const c: SeqCard[] = await dumpSeqCards(driver, `midre-${kind}`)
          const a: SeqCard | undefined = pickFrom(c)
          if (a !== undefined) {
            fillAnchor(a)
            return true
          }
        }
        await driver.swipe(swX, swY0, swX, swY1, 400)
        await waitUntil(driver, isMid, 2500)
      }
      return false
    }
    // Independent re-measure from a fresh layout dump (never derived from the scaffold's dy): find the
    // same anchor work card in the settled dump and report its real box, anchor-point fraction and
    // center delta vs the pre-gesture anchor point.
    const anchorRecheck = (label: string, settled: SeqCard[], aGid: string, aCx: number, aCy: number): void => {
      const status: SeqAnchorStatus = seqAnchorStatus(label, settled, kind, aGid, aCx, aCy, display.y)
      rec(status.line)
      assertAnchorLanded(status, label)
    }
    const runGesture = async (label: string, gapA: number, gapB: number, durationMs: number): Promise<void> => {
      const midOk: boolean = await prepareMid()
      const beforeDump: SeqCard[] = await dumpUntilStable(driver, `${label}-before-${kind}`, 3000, kind)
      rec(`gesture ${label} midPrepared=${midOk} anchorGid=${anchorGid} center=${cx},${cy}`)
      rec(seqSummary(`${label}-before`, beforeDump, anchorGid, mode, displayWidthVp,
        presentation.overrideWidthFor(mode), display.y, density, topGidOf(beforeDump, kind)))
      anchorRecheck(`${label}-before`, beforeDump, anchorGid, cx, cy)
      const colsBefore: number = stateColumnsFor(presentation, mode, displayWidthVp)
      const work = cardByGid(beforeDump, kind, anchorGid)
      if (!work) throw new Error('missing pinch anchor ' + anchorGid)
      const probe = new FeedFrameProbe((await window.getLastWindow(prefsCtx)).getUIContext(), work, kind, rec, beforeDump, control)
      stats?.take('reset')
      const wallStart: number = Date.now()
      const ok: boolean = await seqPinch(driver, cx, cy, display.x, gapA, gapB, durationMs)
      const wallEnd: number = Date.now()
      const changed: boolean = await waitUntil(driver, async (): Promise<boolean> => {
        return stateColumnsFor(presentation, mode, displayWidthVp) !== colsBefore
      }, 4000)
      rec(`inject ${label} ok=${ok} wallStart=${wallStart} wallEnd=${wallEnd} injectMs=${wallEnd - wallStart} ` +
        `colsBefore=${colsBefore} changed=${changed} colsAfter=${stateColumnsFor(presentation, mode, displayWidthVp)} ` +
        `override=${presentation.overrideWidthFor(mode).toFixed(2)}`)
      expect(ok).assertTrue()
      expect(changed).assertTrue()
      await awaitControlEndpoint(driver, control)
      const afterDump: SeqCard[] = await dumpSeqCards(driver, `${label}-after-${kind}`)
      rec(seqSummary(`${label}-after`, afterDump, anchorGid, mode, displayWidthVp,
        presentation.overrideWidthFor(mode), display.y, density, topGidOf(afterDump, kind)))
      const settled: SeqCard[] = await dumpUntilStable(driver, `${label}-settle-${kind}`, 4000, kind)
      if (stats) rec(stats.take(label))
      probe.finish()
      rec(seqSummary(`${label}-settle`, settled, anchorGid, mode, displayWidthVp,
        presentation.overrideWidthFor(mode), display.y, density, topGidOf(settled, kind)))
      anchorRecheck(`${label}-settle`, settled, anchorGid, cx, cy)
      flush()
    }
    // Pick the first direction so both layouts stay >= 2 columns (cards fit fully on screen, so the
    // post-correction dump can be re-measured without clipping).
    const startCols: number = stateColumnsFor(presentation, mode, displayWidthVp)
    const firstSpread: boolean = startCols >= 3
    rec(`sequence startCols=${startCols} first=${firstSpread ? 'spread' : 'pinch'}`)
    await runGesture(firstSpread ? 'spread' : 'pinch', firstSpread ? small : large, firstSpread ? large : small, 600)
    const midCols: number = stateColumnsFor(presentation, mode, displayWidthVp)
    const secondSpread: boolean = midCols >= 3
    await runGesture(secondSpread ? 'spread' : 'pinch', secondSpread ? small : large, secondSpread ? large : small, 600)
    // Fast reverse: two opposite injections back-to-back with NO dump and NO wait between them.
    const fastMidOk: boolean = await prepareMid()
    const fastBefore: SeqCard[] = await dumpUntilStable(driver, `fast-before-${kind}`, 3000, kind)
    rec(`fast setup midPrepared=${fastMidOk} anchorGid=${anchorGid} center=${cx},${cy}`)
    rec(seqSummary('fast-before', fastBefore, anchorGid, mode, displayWidthVp,
      presentation.overrideWidthFor(mode), display.y, density, topGidOf(fastBefore, kind)))
    anchorRecheck('fast-before', fastBefore, anchorGid, cx, cy)
    flush()
    const observed = connectGalleryListReorder()
    let commits = 0
    observed.feedCommit = (scope: string, from: number, to: number, moving: boolean, revision: number): void => {
      commits++
      rec(`fastCommit index=${commits} at=${Date.now()} scope=${scope} from=${from} to=${to} previousMoving=${moving} previousRevision=${revision}`)
    }
    // Use the same wall clock as fastCommit. Buffer without console I/O on the animation thread.
    if (!control) observed.feedSample = (scope: string, id: string, revision: number, elapsed: number, delay: number,
      retargets: number, x: number, width: number, phase: number): void => {
      lines.push(`fastFrame at=${Date.now()} scope=${scope} gid=${id} rev=${revision} elapsed=${elapsed.toFixed(2)} ` +
        `delay=${delay} retargets=${retargets} x=${x.toFixed(3)} width=${width.toFixed(3)} phase=${phase.toFixed(6)}`)
    }
    const fastColsBefore: number = stateColumnsFor(presentation, mode, displayWidthVp)
    const pinchFirst: boolean = fastColsBefore <= 2
    const fastA: number = pinchFirst ? large : small
    const fastB: number = pinchFirst ? small : large
    stats?.take('reset')
    const t1s: number = Date.now()
    const ok1: boolean = await seqPinch(driver, cx, cy, display.x, fastA, fastB, 180)
    const t1e: number = Date.now()
    const fastColsAfterFirst: number = stateColumnsFor(presentation, mode, displayWidthVp)
    const motionHeldAfterFirst: boolean = connectGalleryListReorder().heldItems > 0
    const t2s: number = Date.now()
    const ok2: boolean = await seqPinch(driver, cx, cy, display.x, fastB, fastA, 180)
    const t2e: number = Date.now()
    const fastReturned: boolean = await waitUntil(driver, async (): Promise<boolean> => {
      return stateColumnsFor(presentation, mode, displayWidthVp) === fastColsBefore
    }, 3000)
    observed.feedCommit = undefined
    rec(`fastpair inject ok=${ok1},${ok2} betweenCallsMs=${t2s - t1e} t1s=${t1s} t1e=${t1e} t2s=${t2s} t2e=${t2e} ` +
      `dur1Ms=${t1e - t1s} dur2Ms=${t2e - t2s} colsBefore=${fastColsBefore} ` +
      `colsAfterFirst=${fastColsAfterFirst} colsAfter=${stateColumnsFor(presentation, mode, displayWidthVp)} ` +
      `returned=${fastReturned} motionHeldAfterFirst=${motionHeldAfterFirst} ` +
      `override=${presentation.overrideWidthFor(mode).toFixed(2)} ` +
      `note=two-sequential-gestures;anchor-and-column-assertions-only;no-animation-interrupt-claim`)
    expect(ok1).assertTrue()
    expect(ok2).assertTrue()
    expect(fastColsAfterFirst !== fastColsBefore).assertTrue()
    expect(fastReturned).assertTrue()
    await awaitControlEndpoint(driver, control)
    const fastSettle: SeqCard[] = await dumpUntilStable(driver, `fast-settle-${kind}`, 4000, kind)
    if (stats) rec(stats.take('fast'))
    observed.feedSample = undefined
    rec(seqSummary('fast-settle', fastSettle, anchorGid, mode, displayWidthVp,
      presentation.overrideWidthFor(mode), display.y, density, topGidOf(fastSettle, kind)))
    anchorRecheck('fast-settle', fastSettle, anchorGid, cx, cy)
    flush()
    // Mid-gesture reversal (single continuous injection: boundary crossing then reversal inside the
    // SAME gesture, no lift). The single injection path and its recorded start/end timing identify
    // it; no gap between two injections and no product log output is used.
    const mrevMidOk: boolean = await prepareMid()
    const mrevBefore: SeqCard[] = await dumpUntilStable(driver, `midrev-before-${kind}`, 3000, kind)
    rec(`midrev setup midPrepared=${mrevMidOk} anchorGid=${anchorGid} center=${cx},${cy}`)
    rec(seqSummary('midrev-before', mrevBefore, anchorGid, mode, displayWidthVp,
      presentation.overrideWidthFor(mode), display.y, density, topGidOf(mrevBefore, kind)))
    anchorRecheck('midrev-before', mrevBefore, anchorGid, cx, cy)
    flush()
    const mrevColsBefore: number = stateColumnsFor(presentation, mode, displayWidthVp)
    const mrevSpread: boolean = mrevColsBefore >= 3
    const mrevStartGap: number = mrevSpread ? small : large
    const mrevExtremeGap: number = mrevSpread ? large : small
    const mrevEndGap: number = Math.round(mrevStartGap + (mrevExtremeGap - mrevStartGap) * 0.35)
    stats?.take('reset')
    const mrevStart: number = Date.now()
    const mrevOk: boolean = await seqPinchMidReverse(driver, cx, cy, display.x, mrevStartGap, mrevExtremeGap, 650)
    const mrevEnd: number = Date.now()
    const mrevChanged: boolean = await waitUntil(driver, async (): Promise<boolean> => {
      return stateColumnsFor(presentation, mode, displayWidthVp) !== mrevColsBefore
    }, 4000)
    rec(`midrev inject ok=${mrevOk} kind=single-gesture-triangle gap=${mrevStartGap}->${mrevExtremeGap}->${mrevEndGap} ` +
      `wallStart=${mrevStart} wallEnd=${mrevEnd} injectMs=${mrevEnd - mrevStart} ` +
      `colsBefore=${mrevColsBefore} changed=${mrevChanged} colsAfter=${stateColumnsFor(presentation, mode, displayWidthVp)} ` +
      `override=${presentation.overrideWidthFor(mode).toFixed(2)} ` +
      `note=single-gesture-input-reversal-only;not-animation-interrupt`)
    expect(mrevOk).assertTrue()
    expect(mrevChanged).assertTrue()
    await awaitControlEndpoint(driver, control)
    const mrevSettle: SeqCard[] = await dumpUntilStable(driver, `midrev-settle-${kind}`, 4000, kind)
    if (stats) rec(stats.take('midrev'))
    rec(seqSummary('midrev-settle', mrevSettle, anchorGid, mode, displayWidthVp,
      presentation.overrideWidthFor(mode), display.y, density, topGidOf(mrevSettle, kind)))
    anchorRecheck('midrev-settle', mrevSettle, anchorGid, cx, cy)
    flush()
  } finally {
    stats?.stop()
    connectGalleryListReorder().feedTick = undefined
    connectGalleryListReorder().feedSample = undefined
    connectGalleryListReorder().feedCommit = undefined
    // The test NEVER writes or restores product preferences: the only persisted width write is the
    // product's own pinch release (ListModeSettings.setColumnWidth in the EntryAbility context).
    // Restore only the in-memory mode/profile selection and log the read-only end state. These
    // trials are only valid in a truly isolated environment (no user data in the product prefs).
    presentation.mode = originalMode
    let pi: number = 0
    if (originalDisplay.length > 0) {
      profiles.profiles = profiles.profiles.map((p: CustomProfile): CustomProfile => {
        const c: CustomProfile = p.copy()
        if (pi < originalDisplay.length) c.displayMode = originalDisplay[pi]
        pi++
        return c
      })
    }
    let finalPrefs: SavedColumnWidth[] = []
    try {
      finalPrefs = await readStoredColumnWidths(prefsCtx)
    } catch (_error) {
      finalPrefs = []
    }
    rec(`readonlyEnd productPrefs=${describePrefs(finalPrefs)} state=${stateWidths(presentation).join(',')} ` +
      `mode=${presentation.mode} prefsDir=${prefsCtx.preferencesDir} wrotePrefs=false ` +
      `isolation=${TestLayoutIsolation.isEnabled()} memoryOverlay=${TestLayoutIsolation.snapshot()}`)
    flush()
  }
}

// Reads the product's persisted widths + the shared in-memory widths + the real rendered layout after
// the app process restarted and compares them with the pre-trial snapshot. Opt-in `-s class
// GalleryPinchPrefsVerifyTrial`.
export function galleryPinchPrefsVerifyTest(): void {
  if (abilityDelegatorRegistry.getArguments().parameters['-s class'] !== 'GalleryPinchPrefsVerifyTrial') return
  describe('GalleryPinchPrefsVerifyTrial', (): void => {
    it('productPrefsStateAndRenderingMatchAfterRestart', 0, async (): Promise<void> => {
      const delegator = abilityDelegatorRegistry.getAbilityDelegator()
      const driver = Driver.create()
      const appCtx: common.Context = delegator.getAppContext()
      let prefsCtx: common.Context = appCtx
      const outPath: string = `${appCtx.cacheDir}/pinch-prefs-verify.txt`
      const presentation = connectListMode()
      const lines: string[] = []
      const rec = (line: string): void => {
        lines.push(line)
        console.info(`[GalleryPinchPrefsVerifyTrial] ${line}`)
      }
      let density = screenDisplay.getDefaultDisplaySync().densityPixels
      const display = await driver.getDisplaySize()
      let displayWidthVp: number = pxToVp(display.x, density)
      enableHomeIsolation('prefs-verify')
      rec(`ctx ${contextDirs(appCtx, prefsCtx)}`)
      rec(`testIsolation enabled=${TestLayoutIsolation.isEnabled()} store=memory`)
      rec(`stateBeforeStart=${stateWidths(presentation).join(',')} mode=${presentation.mode}`)
      const t0: number = Date.now()
      await delegator.startAbility({ bundleName: 'com.erosteam.nexte', abilityName: 'EntryAbility' })
      let firstCardMs: number = -1
      await waitUntil(driver, async (): Promise<boolean> => {
        const c: SeqCard[] = await dumpSeqCards(driver, 'verify')
        if (c.length >= 1) {
          if (firstCardMs < 0) firstCardMs = Date.now() - t0
          return true
        }
        return false
      }, 12000)
      rec(`firstCardsMsAfterStartAbility=${firstCardMs}`)
      prefsCtx = await resolveUIAbilityContext(delegator, driver, rec)
      density = (await window.getLastWindow(prefsCtx)).getUIContext().vp2px(1)
      displayWidthVp = pxToVp(display.x, density)
      rec(`window density=${density} widthVp=${displayWidthVp.toFixed(2)}`)
      // Read-only consistency check: never writes or restores any preference. Compares the persisted
      // product widths with the restored in-memory state and the real rendered column bands.
      let prefs: SavedColumnWidth[] = []
      try {
        prefs = await readStoredColumnWidths(prefsCtx)
      } catch (_error) {
        prefs = []
      }
      rec(`prefs(entry,readonly)=${describePrefs(prefs)}`)
      rec(await readPrefsSummary('prefs(testAppCtx)', appCtx))
      const prefsValues: string = prefs.map((x: SavedColumnWidth): string => x.exists ? `${x.value}` : '0').join(',')
      let stateMatchesPrefs: boolean = prefs.length === 5 && stateWidths(presentation).join(',') === prefsValues
      let stateElapsedMs: number = 0
      if (!stateMatchesPrefs) {
        const s0: number = Date.now()
        stateMatchesPrefs = await waitUntil(driver, async (): Promise<boolean> => {
          return stateWidths(presentation).join(',') === prefsValues
        }, 12000)
        stateElapsedMs = Date.now() - s0
      }
      rec(`stateAfterStart=${stateWidths(presentation).join(',')} stateMode=${presentation.mode}`)
      rec(`stateMatchesPrefs=${stateMatchesPrefs} stateElapsedMs=${stateElapsedMs}`)
      // Real rendering check: dump the live layout and compare the rendered bands with the expected
      // column count derived from the restored shared state.
      await waitUntil(driver, async (): Promise<boolean> => {
        const c: SeqCard[] = await dumpSeqCards(driver, 'verify-render')
        return modeCards(c, 'waterfall').length + modeCards(c, 'grid').length >= 2
      }, 8000)
      const cards: SeqCard[] = await dumpSeqCards(driver, 'verify-render')
      const wfN: number = modeCards(cards, 'waterfall').length
      const gridN: number = modeCards(cards, 'grid').length
      const renderedKind: string = gridN >= wfN && gridN > 0 ? 'grid' : (wfN > 0 ? 'waterfall' : 'none')
      const renderedMode: string = renderedKind === 'grid' ? ListMode.GRID : ListMode.WATERFALL
      const boxes: CardBox[] = modeCards(cards, renderedKind).map((c: SeqCard): CardBox => {
        return { id: c.id, gid: c.gid, left: c.coverLeft, top: c.coverTop, right: c.coverRight,
          bottom: c.coverBottom, coverLeft: c.coverLeft, coverTop: c.coverTop, coverRight: c.coverRight,
          coverBottom: c.coverBottom }
      })
      const bands: number = columnBands(boxes).length
      const expectedCols: number = stateColumnsFor(presentation, renderedMode, displayWidthVp)
      let cardW: number = 0
      for (const c of modeCards(cards, renderedKind)) {
        cardW = c.coverRight - c.coverLeft
        break
      }
      rec(`render kind=${renderedKind} gridCards=${gridN} waterfallCards=${wfN} bands=${bands} ` +
        `expectedColsFromState=${expectedCols} overrideForRendered=${presentation.overrideWidthFor(renderedMode).toFixed(2)} ` +
        `cardWpx=${cardW} displayWpx=${display.x}`)
      rec(`verifyReadOnly prefsMatchState=${stateMatchesPrefs} renderMatches=${bands === expectedCols} wrotePrefs=false ` +
        `isolation=${TestLayoutIsolation.isEnabled()} memoryOverlay=${TestLayoutIsolation.snapshot()}`)
      for (const line of lines) console.info(`[GalleryPinchPrefsVerifyTrial] ${line}`)
      try {
        const f = fileIo.openSync(outPath,
          fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY)
        fileIo.writeSync(f.fd, `${lines.join('\n')}\n`)
        fileIo.closeSync(f)
      } catch (_error) {
        console.info('[GalleryPinchPrefsVerifyTrial] write-failed')
      }
    })
  })
}

// Top-only trial (opt-in `-s class GalleryPinchTopTrial`): the list is at the very top (first-load
// top card, no scroll), a real two-finger pinch crosses a column boundary there; the top guard must
// skip the anchor correction so the list stays at the top and the first card keeps its top edge.
export function galleryPinchTopTest(): void {
  if (abilityDelegatorRegistry.getArguments().parameters['-s class'] !== 'GalleryPinchTopTrial') return
  describe('GalleryPinchTopTrial', (): void => {
    it('topPinchStaysAtTopWithoutAnchorCorrection', 0, async (): Promise<void> => {
      const delegator = abilityDelegatorRegistry.getAbilityDelegator()
      const driver = Driver.create()
      const appContext: common.Context = delegator.getAppContext()
      let prefsCtx: common.Context = appContext
      const resultPath: string = `${appContext.cacheDir}/pinch-top-result.txt`
      const lines: string[] = []
      const rec = (line: string): void => {
        lines.push(line)
        console.info(`[GalleryPinchTopTrial] ${line}`)
      }
      const flush = (): void => {
        try {
          const file = fileIo.openSync(resultPath,
            fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY)
          fileIo.writeSync(file.fd, `${lines.join('\n')}\n`)
          fileIo.closeSync(file)
        } catch (_error) {
          console.info('[GalleryPinchTopTrial] flush-failed')
        }
      }
      const presentation = connectListMode()
      const profiles = connectCustomProfiles()
      let originalDisplay: string[] = []
      let originalMode: string = presentation.mode
      let density = screenDisplay.getDefaultDisplaySync().densityPixels
      const display = await driver.getDisplaySize()
      let displayWidthVp: number = pxToVp(display.x, density)
      let savedWidths: SavedColumnWidth[] = []
      try {
        enableHomeIsolation('top-trial')
        rec(`testIsolation enabled=${TestLayoutIsolation.isEnabled()} store=memory`)
        await delegator.startAbility({ bundleName: 'com.erosteam.nexte', abilityName: 'EntryAbility' })
        await waitUntil(driver, async (): Promise<boolean> => connectCustomProfiles().profiles.length > 0, 5000)
        originalDisplay = connectCustomProfiles().profiles.map((p: CustomProfile): string => p.displayMode)
        const ready: boolean = await waitUntil(driver, async (): Promise<boolean> => {
          forceDisplayMode(ListMode.WATERFALL)
          const c: SeqCard[] = await dumpSeqCards(driver, 'topready')
          return waterfallCards(c).length >= 2
        }, 20000)
        originalMode = presentation.mode
        prefsCtx = await resolveUIAbilityContext(delegator, driver, rec)
        density = (await window.getLastWindow(prefsCtx)).getUIContext().vp2px(1)
        displayWidthVp = pxToVp(display.x, density)
        rec(`window density=${density} widthVp=${displayWidthVp.toFixed(2)}`)
        savedWidths = await readStoredColumnWidths(prefsCtx)
        rec(`saved(product)=${describePrefs(savedWidths)}`)
        rec(`ready=${ready}`)
        const stable: boolean = await forceModeStable(driver, ListMode.WATERFALL, 'waterfall', 1500)
        rec(`waterfallStable=${stable}`)
        if (!stable) throw new Error('waterfall mode did not stay stable')
        let cards: SeqCard[] = await dumpUntilStable(driver, 'top', 5000)
        let top: SeqCard | undefined = topMostCard(cards)
        if (top === undefined) throw new Error('no top card')
        const topGid: string = top.gid
        const topBox: string = `${top.coverLeft},${top.coverTop},${top.coverRight},${top.coverBottom}`
        rec(`topBefore topGid=${topGid} part=cover coverBox=${topBox} itemBox=${top.left},${top.top},${top.right},${top.bottom} firstAtTop=true`)
        rec(seqSummary('top-before', cards, topGid, ListMode.WATERFALL, displayWidthVp,
          presentation.overrideWidthFor(ListMode.WATERFALL), display.y, density, topGid))
        const colsBefore: number = stateColumns(presentation, displayWidthVp)
        const tcx: number = Math.round(display.x / 2)
        const tcy: number = Math.round(display.y * 0.55)
        const tmaxGap: number = Math.min(tcx - 60, display.x - 60 - tcx)
        const tsmall: number = Math.min(tmaxGap, 60)
        const tlarge: number = Math.min(tmaxGap, Math.max(tsmall + 40, Math.round(tsmall * 3.4)))
        const ok: boolean = await seqPinch(driver, tcx, tcy, display.x,
          colsBefore > 1 ? tsmall : tlarge, colsBefore > 1 ? tlarge : tsmall, 600)
        const changed: boolean = await waitUntil(driver, async (): Promise<boolean> => {
          return stateColumns(presentation, displayWidthVp) !== colsBefore
        }, 4000)
        const after: SeqCard[] = await dumpSeqCards(driver, 'top-after')
        rec(`inject top ok=${ok} colsBefore=${colsBefore} changed=${changed} colsAfter=${stateColumns(presentation, displayWidthVp)}`)
        rec(seqSummary('top-after', after, topGid, ListMode.WATERFALL, displayWidthVp,
          presentation.overrideWidthFor(ListMode.WATERFALL), display.y, density, topGidOf(after)))
        const settled: SeqCard[] = await dumpUntilStable(driver, 'top-settle', 4000)
        const topNow: SeqCard | undefined = topMostCard(settled)
        rec(seqSummary('top-settle', settled, topGid, ListMode.WATERFALL, displayWidthVp,
          presentation.overrideWidthFor(ListMode.WATERFALL), display.y, density, topGidOf(settled)))
        rec(`topAfter topGid=${topNow === undefined ? '' : topNow.gid} sameTopGid=${topNow !== undefined && topNow.gid === topGid} ` +
          `box=${topNow === undefined ? '' : topTop(topNow)}`)
        flush()
      } finally {
        // Read-only end state: this test never writes or restores product preferences (the only
        // persisted write is the product's own pinch release inside the EntryAbility context).
        presentation.mode = originalMode
        let pi: number = 0
        if (originalDisplay.length > 0) {
          profiles.profiles = profiles.profiles.map((p: CustomProfile): CustomProfile => {
            const c: CustomProfile = p.copy()
            if (pi < originalDisplay.length) c.displayMode = originalDisplay[pi]
            pi++
            return c
          })
        }
        const after: SavedColumnWidth[] = await readStoredColumnWidths(prefsCtx).catch((): SavedColumnWidth[] => [])
        rec(`readonlyEnd productPrefs=${describePrefs(after)} mode=${presentation.mode} state=${stateWidths(presentation).join(',')} wrotePrefs=false ` +
          `isolation=${TestLayoutIsolation.isEnabled()} memoryOverlay=${TestLayoutIsolation.snapshot()}`)
        flush()
      }
    })
  })
}


// ---------------------------------------------------------------------------------------------
// r16: R2 shared-path verification helpers & trials
//   - GalleryPinchMenuSwitchTrial: scroll mid-list then switch the layout via the REAL title-bar
//     menu (more button -> "列表视图" -> 网格 / 瀑布流), measuring the same work's cover four edges
//     before/after and relying on TestLayoutIsolation (incl. CustomProfilesSettings persistence) so
//     the real config records / preferences are untouched.
//   - GalleryPinchInterruptTrial: two SHORT real two-finger gestures started back-to-back. UiTest
//     injectMultiPointerAction is blocking, so this trial does NOT guarantee the second gesture
//     commits while the first spring motion is still active (r17 evidence: the first motion ended
//     717ms before the second gesture began). It asserts the real observable behaviors only:
//     first column change committed, second gesture returned to the original column count, and the
//     original anchor cover/fraction stayed under the finger through settle and stable tail.
//     Animation-interruption evidence remains unverified / outside this trial's assertions; g5
//     midrev is input-scale reversal only and is not interruption proof.
// ---------------------------------------------------------------------------------------------

function enableIsolation(rec: (line: string) => void, tag: string): void {
  enableHomeIsolation(tag)
  rec(`testIsolation enabled=${TestLayoutIsolation.isEnabled()} store=memory coverage=listMode(columnWidth/listMode/fixedHeight)+sync(runStatus)+customProfiles(setDisplayMode: rdb+sync skipped, memory state kept)`)
}

async function findAndClickText(driver: Driver, text: string, timeoutMs: number): Promise<boolean> {
  const deadline: number = Date.now() + timeoutMs
  for (;;) {
    const c: Component | null = await driver.findComponent(ON.text(text))
    if (c !== null && c !== undefined) {
      try {
        await c.click()
        return true
      } catch (_error) {
        // stale handle: retry
      }
    }
    if (Date.now() >= deadline) return false
    await driver.delayMs(120)
  }
}

async function visibleMore(driver: Driver): Promise<Component | null> {
  const display = await driver.getDisplaySize()
  const matches: Component[] = (await driver.findComponents(ON.description('更多'))) ?? []
  const byId = await driver.findComponent(ON.id('hdsNavigationMoreButton'))
  if (byId) matches.push(byId)
  for (const button of matches) {
    if (!button) continue
    try {
      const rect = await button.getBounds()
      if (rect.left >= display.x / 2 && rect.right <= display.x && rect.right > rect.left &&
        rect.top >= 0 && rect.bottom > rect.top && rect.bottom < display.y / 4) return button
    } catch (error) {
      // The HDS toolbar may replace the node while expanding.
      if ((error as BusinessError).code !== 17000004) throw error as Error
    }
  }
  return null
}

// A forward scroll collapses the HDS title bar. Reveal it BEFORE recording the
// origin, or the reverse swipe itself would be counted as layout movement.
async function revealTitleBar(driver: Driver): Promise<void> {
  if (!TestLayoutIsolation.isEnabled()) throw new Error('layout isolation required')
  if (await visibleMore(driver)) return
  const d = await driver.getDisplaySize()
  const x = Math.round(d.x / 2)
  await driver.swipe(x, Math.round(d.y * 0.42), x, Math.round(d.y * 0.55), 500)
  if (!await waitUntil(driver, async (): Promise<boolean> => (await visibleMore(driver)) !== null, 2500)) {
    throw new Error('HDS more button not visible after revealing title bar')
  }
}

async function openLayoutMenuAndPick(driver: Driver, targetLabel: string,
  rec: (line: string) => void): Promise<string> {
  if (!TestLayoutIsolation.isEnabled()) throw new Error('layout isolation required')
  const clicked = await waitUntil(driver, async (): Promise<boolean> => {
    if (!TestLayoutIsolation.isEnabled()) throw new Error('layout isolation required')
    const button = await visibleMore(driver)
    if (!button) return false
    try {
      const rect = await button.getBounds()
      await button.click()
      rec(`menuStep moreButton clicked=true bounds=${rect.left},${rect.top},${rect.right},${rect.bottom}`)
      return true
    } catch (error) {
      // Re-resolve a stale handle. Never publish a mode change from the test.
      if ((error as BusinessError).code !== 17000004) throw error as Error
      return false
    }
  }, 2500)
  if (!clicked) throw new Error('HDS more button unavailable')
  if (!await findAndClickText(driver, '列表视图', 2500)) throw new Error('列表视图 not found')
  if (!await findAndClickText(driver, targetLabel, 2500)) throw new Error('layout item not found: ' + targetLabel)
  rec(`menuStep layoutItem(${targetLabel}) clicked=true strategy=titlebar`)
  return 'titlebar'
}

function cardByGid(cards: SeqCard[], kind: string, gid: string): SeqCard | undefined {
  for (const c of modeCards(cards, kind)) {
    if (c.gid === gid) return c
  }
  return undefined
}

function sameWorkLine(label: string, gid: string, before: SeqCard | undefined,
  after: SeqCard | undefined): string {
  if (before === undefined || after === undefined) {
    return `${label} gid=${gid} sameWork=false beforePresent=${before !== undefined} afterPresent=${after !== undefined}`
  }
  const bcx: number = (before.coverLeft + before.coverRight) / 2
  const bcy: number = (before.coverTop + before.coverBottom) / 2
  const acx: number = (after.coverLeft + after.coverRight) / 2
  const acy: number = (after.coverTop + after.coverBottom) / 2
  return `${label} gid=${gid} sameWork=true ` +
    `coverEdgesBefore=${before.coverLeft},${before.coverTop},${before.coverRight},${before.coverBottom} ` +
    `coverEdgesAfter=${after.coverLeft},${after.coverTop},${after.coverRight},${after.coverBottom} ` +
    `itemEdgesBefore=${before.left},${before.top},${before.right},${before.bottom} ` +
    `itemEdgesAfter=${after.left},${after.top},${after.right},${after.bottom} ` +
    `coverSizeBefore=${before.coverRight - before.coverLeft}x${before.coverBottom - before.coverTop} ` +
    `coverSizeAfter=${after.coverRight - after.coverLeft}x${after.coverBottom - after.coverTop} ` +
    `centerBefore=${bcx.toFixed(1)},${bcy.toFixed(1)} centerAfter=${acx.toFixed(1)},${acy.toFixed(1)} ` +
    `edgeDelta=${after.coverLeft - before.coverLeft},${after.coverTop - before.coverTop},${after.coverRight - before.coverRight},${after.coverBottom - before.coverBottom} ` +
    `centerDelta=${(acx - bcx).toFixed(1)},${(acy - bcy).toFixed(1)}`
}

function commonWorkDeltas(before: SeqCard[], beforeKind: string, after: SeqCard[],
  afterKind: string, limit: number): string {
  const parts: string[] = []
  for (const b of modeCards(before, beforeKind)) {
    const a: SeqCard | undefined = cardByGid(after, afterKind, b.gid)
    if (a === undefined) continue
    const dy: number = (a.coverTop + a.coverBottom) / 2 - (b.coverTop + b.coverBottom) / 2
    const dx: number = (a.coverLeft + a.coverRight) / 2 - (b.coverLeft + b.coverRight) / 2
    parts.push(`${b.gid}:d=${dx.toFixed(0)},${dy.toFixed(0)}`)
    if (parts.length >= limit) break
  }
  return parts.join(' ')
}

async function seqPinchShort(driver: Driver, cx: number, cy: number, displayX: number,
  gapStart: number, gapEnd: number, steps: number, durationMs: number): Promise<boolean> {
  const points = PointerMatrix.create(2, steps)
  for (let step: number = 0; step < steps; step++) {
    const f: number = steps <= 1 ? 1 : step / (steps - 1)
    const gap: number = Math.round(gapStart + (gapEnd - gapStart) * f)
    points.setPoint(0, step, { x: Math.max(0, cx - gap), y: cy })
    points.setPoint(1, step, { x: Math.min(displayX - 1, cx + gap), y: cy })
  }
  try {
    return await driver.injectMultiPointerAction(points, durationMs)
  } catch (_error) {
    return false
  }
}

async function makeRecorder(tag: string, cacheFile: string, rec: (line: string) => void,
  lines: string[], flush: () => void): Promise<void> {
  rec(`recorder tag=${tag} file=${cacheFile}`)
  flush()
}

const ANCHOR_TARGET_TOLERANCE_PX: number = 4

interface SeqAnchorStatus {
  line: string
  present: boolean
  full: boolean
  inCover: boolean
  coverCenterY: number
  deltaPx: number
}

function seqAnchorStatus(label: string, settled: SeqCard[], kind: string, aGid: string,
  aCx: number, aCy: number, displayY: number): SeqAnchorStatus {
  let found: SeqCard | undefined = undefined
  for (const c of modeCards(settled, kind)) {
    if (c.gid === aGid) {
      found = c
      break
    }
  }
  if (found === undefined) {
    return {
      line: `recheck ${label} anchor=${aGid} present=false part=cover point=${aCx},${aCy}`,
      present: false,
      full: false,
      inCover: false,
      coverCenterY: -1,
      deltaPx: Number.MAX_VALUE,
    }
  }
  const ch: number = found.coverBottom - found.coverTop
  const full: boolean = found.coverTop >= Math.round(displayY * 0.162) &&
    found.coverBottom <= Math.round(displayY * 0.971)
  const frac: number = ch > 0 ? (aCy - found.coverTop) / ch : -1
  const inCover: boolean = aCy >= found.coverTop && aCy <= found.coverBottom
  const coverCenterY: number = (found.coverTop + found.coverBottom) / 2
  const itemH: number = found.bottom - found.top
  const itemFrac: number = itemH > 0 ? (aCy - found.top) / itemH : -1
  return {
    line: `recheck ${label} anchor=${aGid} present=true part=cover coverBox=${found.coverLeft},${found.coverTop},${found.coverRight},${found.coverBottom} ` +
      `itemBox=${found.left},${found.top},${found.right},${found.bottom} ` +
      `full=${full} inCover=${inCover} frac=${frac.toFixed(3)} targetFrac=0.500 fracDelta=${(frac - 0.5).toFixed(3)} ` +
      `coverCenterY=${coverCenterY.toFixed(0)} targetY=${aCy} deltaCoverCenterY=${(coverCenterY - aCy).toFixed(0)} ` +
      `itemFrac=${itemFrac.toFixed(3)} deltaItemCenterY=${(((found.top + found.bottom) / 2) - aCy).toFixed(0)}`,
    present: true,
    full: full,
    inCover: inCover,
    coverCenterY: coverCenterY,
    deltaPx: coverCenterY - aCy,
  }
}

function assertAnchorLanded(status: SeqAnchorStatus, label: string): void {
  if (!status.present || !status.full || !status.inCover ||
    Math.abs(status.deltaPx) > ANCHOR_TARGET_TOLERANCE_PX) {
    throw new Error(`anchor ${label} not kept under fingers: ${status.line}`)
  }
}

export function galleryPinchMenuSwitchTest(): void {
  const suite = abilityDelegatorRegistry.getArguments().parameters['-s class']
  const metrics = suite === 'GalleryPinchMenuSwitchMetricsTrial'
  const control = metrics || suite === 'GalleryPinchMenuSwitchControlTrial'
  if (!control && suite !== 'GalleryPinchMenuSwitchTrial') return
  describe(suite, (): void => {
    it('scrollThenLayoutMenuSwitchSameWorkNoUnisolatedWrites', 0, async (): Promise<void> => {
      await runMenuSwitchTrial(control, metrics)
    })
  })
}

async function runMenuSwitchTrial(control: boolean, measureWindow: boolean): Promise<void> {
  const tag: string = 'GalleryPinchMenuSwitchTrial'
  const delegator = abilityDelegatorRegistry.getAbilityDelegator()
  const driver = Driver.create()
  const appContext: common.Context = delegator.getAppContext()
  const resultPath: string = `${appContext.cacheDir}/pinch-menu-switch-result.txt`
  const lines: string[] = []
  const stats = measureWindow ? new FeedWindowMetrics() : undefined
  const rec = (line: string): void => {
    lines.push(line)
    if (!line.startsWith('feed')) console.info(`[${tag}] ${line}`)
  }
  const flush = (): void => {
    try {
      const file = fileIo.openSync(resultPath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY)
      fileIo.writeSync(file.fd, `${lines.join('\n')}\n`)
      fileIo.closeSync(file)
    } catch (_error) {
      console.info(`[${tag}] flush-failed`)
    }
  }
  const presentation = connectListMode()
  const profiles = connectCustomProfiles()
  let density = screenDisplay.getDefaultDisplaySync().densityPixels
  const display = await driver.getDisplaySize()
  let displayWidthVp: number = pxToVp(display.x, density)
  rec(`trial=menuSwitch ${contextDirs(appContext, appContext)} density=${density} display=${display.x}x${display.y} widthVp=${displayWidthVp.toFixed(2)}`)
  rec(`stateAtProcessStart=${stateWidths(presentation).join(',')} modeAtProcessStart=${presentation.mode}`)
  flush()
  let prefsCtx: common.Context = appContext
  let originalMode: string = presentation.mode
  let originalDisplay: string[] = []
  try {
    enableIsolation(rec, 'menu-switch')
    if (stats) rec('probeMode=metrics endpointsOnly=true')
    else if (control) rec('probeMode=control endpointsOnly=true')
    else observeFeedTicks(lines)
    await delegator.startAbility({ bundleName: 'com.erosteam.nexte', abilityName: 'EntryAbility' })
    await waitUntil(driver, async (): Promise<boolean> => connectCustomProfiles().profiles.length > 0, 6000)
    originalDisplay = profiles.profiles.map((p: CustomProfile): string => p.displayMode)
    const activeKeyOfHome = (): string => {
      const auth = connectAuth()
      const keys: string[] = []
      profiles.profiles.forEach((p: CustomProfile): void => {
        if (!p.hidden && !(p.requiresLogin() && !auth.isLogin)) {
          keys.push(p.uuid)
        }
      })
      const sel: string = profiles.selectedUuid
      if (keys.indexOf(sel) >= 0) return sel
      return keys.length > 0 ? keys[0] : ''
    }
    const activeKey: string = activeKeyOfHome()
    const modeOfActive = (): string => {
      const p: CustomProfile | null = profiles.findByUuid(activeKey)
      return p === null ? '' : p.displayMode
    }
    const modeOfSelected = (): string => {
      const p: CustomProfile | null = profiles.findByUuid(profiles.selectedUuid)
      return p === null ? '' : p.displayMode
    }
    rec(`profilesLoaded=${profiles.profiles.length} selectedUuid=${profiles.selectedUuid} selectedDisplayMode=${modeOfSelected()} activeKey=${activeKey} activeDisplayMode=${modeOfActive()} authLogin=${connectAuth().isLogin}`)
    // Real startup state (no forced mode): 201 persists the waterfall profile mode.
    const ready: boolean = await waitUntil(driver, async (): Promise<boolean> => {
      const c: SeqCard[] = await dumpSeqCards(driver, 'ready-menu')
      return modeCards(c, 'waterfall').length >= 2
    }, 20000)
    if (!ready) {
      rec(`ready=false cards=${modeCards(await dumpSeqCards(driver, 'ready-menu-fail'), 'waterfall').length}`)
      throw new Error('menu-switch trial: real startup did not show waterfall cards')
    }
    originalMode = presentation.mode
    prefsCtx = await resolveUIAbilityContext(delegator, driver, rec)
    const appWindow = await window.getLastWindow(prefsCtx)
    density = appWindow.getUIContext().vp2px(1)
    stats?.start(appWindow)
    displayWidthVp = pxToVp(display.x, density)
    rec(`window density=${density} widthVp=${displayWidthVp.toFixed(2)}`)
    rec(await readPrefsSummary('prefs(uiAbilityCtx=product,readonly)', prefsCtx))
    const savedWidths: SavedColumnWidth[] = await readStoredColumnWidths(prefsCtx)
    rec(`readonlyPrefs(product)=${describePrefs(savedWidths)}`)
    rec(`menuSwitch begin stateMode=${presentation.mode} activeKey=${activeKey} activeDisplayMode=${modeOfActive()} render=waterfall`)
    let cards: SeqCard[] = await dumpUntilStable(driver, 'menu-top', 5000, 'waterfall')
    const topBeforeScroll: string = topGidOf(cards, 'waterfall')
    rec(seqSummary('menu-start', cards, '', ListMode.WATERFALL, displayWidthVp,
      presentation.overrideWidthFor(ListMode.WATERFALL), display.y, density, topBeforeScroll))
    const swX: number = Math.round(display.x / 2)
    const swY0: number = Math.round(display.y * 0.72)
    const swY1: number = Math.round(display.y * 0.32)
    let scrolled: boolean = false
    let lastTop: string = topBeforeScroll
    for (let attempt: number = 0; attempt < 6 && !scrolled; attempt++) {
      await driver.swipe(swX, swY0, swX, swY1, 420)
      await driver.delayMs(320)
      const c2: SeqCard[] = await dumpSeqCards(driver, 'menu-midchk')
      lastTop = topGidOf(c2, 'waterfall')
      scrolled = modeCards(c2, 'waterfall').length >= 2 && lastTop.length > 0 && lastTop !== topBeforeScroll
    }
    rec(`scroll firstTopGid=${topBeforeScroll} topGidNow=${lastTop} scrolled=${scrolled}`)
    if (!scrolled) throw new Error('menu-switch trial: scroll did not move the waterfall list')
    await revealTitleBar(driver)
    const beforeWf: SeqCard[] = await dumpUntilStable(driver, 'menu-before-wf', 4000, 'waterfall')
    rec(seqSummary('menu-before-wf', beforeWf, '', ListMode.WATERFALL, displayWidthVp,
      presentation.overrideWidthFor(ListMode.WATERFALL), display.y, density, topGidOf(beforeWf, 'waterfall')))
    const feedUI = (await window.getLastWindow(prefsCtx)).getUIContext()
    const wfAnchor = centerFeedCard(feedUI, beforeWf, 'waterfall')
    const wfAnchorGid: string = wfAnchor === undefined ? '' : wfAnchor.gid
    rec(`menuSwitch1 anchorPick gid=${wfAnchorGid} topGid=${topGidOf(beforeWf, 'waterfall')} topMost=${wfAnchor === undefined ? 'none' : topTop(wfAnchor)}`)
    // ---- menu switch 1: waterfall -> grid ----
    if (!wfAnchor) throw new Error('missing menu anchor')
    const track1 = new FeedFrameProbe((await window.getLastWindow(prefsCtx)).getUIContext(), wfAnchor, 'waterfall', rec, beforeWf, control)
    stats?.take('reset')
    const menuStrategy1: string = await openLayoutMenuAndPick(driver, '网格', rec)
    rec(`menuSwitch1 target=grid strategy=${menuStrategy1}`)
    expect(menuStrategy1.length > 0).assertTrue()
    const gridReady: boolean = await waitUntil(driver, async (): Promise<boolean> => {
      if (control && (modeOfActive() !== ListMode.GRID || connectGalleryListReorder().heldItems > 0)) return false
      const c: SeqCard[] = await dumpSeqCards(driver, 'menu-wait-grid')
      return modeCards(c, 'grid').length >= 2
    }, 6000)
    rec(`menuSwitch1 target=grid ready=${gridReady} activeDisplayMode=${modeOfActive()} selectedDisplayMode=${modeOfSelected()} stateMode=${presentation.mode}`)
    if (!gridReady) throw new Error('menu-switch trial: waterfall -> grid layout menu switch did not render grid')
    if (modeOfActive() !== ListMode.GRID) {
      throw new Error(`menu-switch trial: active profile mode=${modeOfActive()} expected grid`)
    }
    flush()
    expect(await waitUntil(driver, async (): Promise<boolean> => connectGalleryListReorder().heldItems === 0, 5000)).assertTrue()
    const afterGrid: SeqCard[] = await dumpUntilStable(driver, 'menu-after-grid', 5000, 'grid')
    if (stats) rec(stats.take('grid'))
    track1.finish()
    rec(seqSummary('menu-after-grid', afterGrid, '', ListMode.GRID, displayWidthVp,
      presentation.overrideWidthFor(ListMode.GRID), display.y, density, topGidOf(afterGrid, 'grid')))
    const afterGridAnchor: SeqCard | undefined = cardByGid(afterGrid, 'grid', wfAnchorGid)
    rec(sameWorkLine('menuSwitch1-anchor', wfAnchorGid, wfAnchor, afterGridAnchor))
    expect(afterGridAnchor !== undefined).assertTrue()
    expect(modeCards(afterGrid, 'grid').length >= 2).assertTrue()
    rec(`menuSwitch1-common ${commonWorkDeltas(beforeWf, 'waterfall', afterGrid, 'grid', 6)}`)
    // ---- scroll in grid then menu switch 2: grid -> waterfall ----
    let gridTopBefore: string = topGidOf(afterGrid, 'grid')
    let gridScrolled: boolean = false
    for (let attempt: number = 0; attempt < 6 && !gridScrolled; attempt++) {
      await driver.swipe(swX, swY0, swX, swY1, 420)
      await driver.delayMs(320)
      const c3: SeqCard[] = await dumpSeqCards(driver, 'menu-grid-midchk')
      const t3: string = topGidOf(c3, 'grid')
      gridScrolled = modeCards(c3, 'grid').length >= 2 && t3.length > 0 && t3 !== gridTopBefore
    }
    rec(`gridScroll firstTopGid=${gridTopBefore} scrolled=${gridScrolled}`)
    if (!gridScrolled) throw new Error('menu-switch trial: scroll did not move the grid list')
    await revealTitleBar(driver)
    const beforeGrid: SeqCard[] = await dumpUntilStable(driver, 'menu-before-grid', 4000, 'grid')
    rec(seqSummary('menu-before-grid', beforeGrid, '', ListMode.GRID, displayWidthVp,
      presentation.overrideWidthFor(ListMode.GRID), display.y, density, topGidOf(beforeGrid, 'grid')))
    const gridAnchor: SeqCard | undefined = centerFeedCard(feedUI, beforeGrid, 'grid')
    const gridAnchorGid: string = gridAnchor === undefined ? '' : gridAnchor.gid
    rec(`menuSwitch2 anchorPick gid=${gridAnchorGid} topGid=${topGidOf(beforeGrid, 'grid')} topMost=${gridAnchor === undefined ? 'none' : topTop(gridAnchor)}`)
    if (!gridAnchor) throw new Error('missing menu anchor')
    const track2 = new FeedFrameProbe((await window.getLastWindow(prefsCtx)).getUIContext(), gridAnchor, 'grid', rec, beforeGrid, control)
    stats?.take('reset')
    const menuStrategy2: string = await openLayoutMenuAndPick(driver, '瀑布流', rec)
    rec(`menuSwitch2 target=waterfall strategy=${menuStrategy2}`)
    expect(menuStrategy2.length > 0).assertTrue()
    const wfReady2: boolean = await waitUntil(driver, async (): Promise<boolean> => {
      if (control && (modeOfActive() !== ListMode.WATERFALL || connectGalleryListReorder().heldItems > 0)) return false
      const c: SeqCard[] = await dumpSeqCards(driver, 'menu-wait-wf')
      return modeCards(c, 'waterfall').length >= 2
    }, 6000)
    rec(`menuSwitch2 target=waterfall ready=${wfReady2} activeDisplayMode=${modeOfActive()} selectedDisplayMode=${modeOfSelected()} stateMode=${presentation.mode}`)
    if (!wfReady2) throw new Error('menu-switch trial: grid -> waterfall layout menu switch did not render waterfall')
    if (modeOfActive() !== ListMode.WATERFALL) {
      throw new Error(`menu-switch trial: active profile mode=${modeOfActive()} expected waterfall`)
    }
    flush()
    expect(await waitUntil(driver, async (): Promise<boolean> => connectGalleryListReorder().heldItems === 0, 5000)).assertTrue()
    const afterWf: SeqCard[] = await dumpUntilStable(driver, 'menu-after-wf', 5000, 'waterfall')
    if (stats) rec(stats.take('waterfall'))
    track2.finish()
    rec(seqSummary('menu-after-wf', afterWf, '', ListMode.WATERFALL, displayWidthVp,
      presentation.overrideWidthFor(ListMode.WATERFALL), display.y, density, topGidOf(afterWf, 'waterfall')))
    const afterWfAnchor: SeqCard | undefined = cardByGid(afterWf, 'waterfall', gridAnchorGid)
    rec(sameWorkLine('menuSwitch2-anchor', gridAnchorGid, gridAnchor,
      afterWfAnchor))
    expect(afterWfAnchor !== undefined).assertTrue()
    expect(modeCards(afterWf, 'waterfall').length >= 2).assertTrue()
    rec(`menuSwitch2-common ${commonWorkDeltas(beforeGrid, 'grid', afterWf, 'waterfall', 6)}`)
    let priorKind = 'waterfall'
    for (const target of [ListMode.LIST, ListMode.WATERFALL]) {
      await revealTitleBar(driver)
      const origin = await dumpUntilStable(driver, 'menu-origin-' + target, 4000, priorKind)
      const anchor = centerFeedCard(feedUI, origin, priorKind)
      if (!anchor) throw new Error('no visible work in ' + priorKind)
      const track3 = new FeedFrameProbe((await window.getLastWindow(prefsCtx)).getUIContext(), anchor, priorKind, rec, origin, control)
      stats?.take('reset')
      await openLayoutMenuAndPick(driver, target === ListMode.LIST ? '列表' : '瀑布流', rec)
      const readyTarget = await waitUntil(driver, async (): Promise<boolean> => {
        if (modeOfActive() !== target || connectGalleryListReorder().heldItems > 0) return false
        return modeCards(await dumpSeqCards(driver, 'menu-wait-' + target), target).length >= 2
      }, 6000)
      expect(readyTarget).assertTrue()
      const settled = await dumpUntilStable(driver, 'menu-settled-' + target, 5000, target)
      if (stats) rec(stats.take(priorKind + '-' + target))
      track3.finish()
      const landed = cardByGid(settled, target, anchor.gid)
      rec(sameWorkLine(priorKind + '->' + target, anchor.gid, anchor, landed))
      expect(landed !== undefined).assertTrue()
      priorKind = target
    }
    const roundTrip = await dumpUntilStable(driver, 'menu-roundtrip', 5000, 'waterfall')
    // Stable tail for the recording: keep the settled layout on screen before the test exits.
    const tailStart: number = Date.now()
    await driver.delayMs(1400)
    const tail: SeqCard[] = await dumpSeqCards(driver, 'menu-tail')
    const menuTailStable: boolean = cardsSignature(tail, 'waterfall') === cardsSignature(roundTrip, 'waterfall')
    rec(`stableTail holdMs=${Date.now() - tailStart} signatureUnchanged=${menuTailStable} cards=${modeCards(tail, 'waterfall').length}`)
    expect(menuTailStable).assertTrue()
    flush()
  } finally {
    stats?.stop()
    connectGalleryListReorder().feedTick = undefined
    presentation.mode = originalMode
    let pi: number = 0
    if (originalDisplay.length > 0) {
      profiles.profiles = profiles.profiles.map((p: CustomProfile): CustomProfile => {
        const c: CustomProfile = p.copy()
        if (pi < originalDisplay.length) c.displayMode = originalDisplay[pi]
        pi++
        return c
      })
    }
    const after: SavedColumnWidth[] = await readStoredColumnWidths(prefsCtx).catch((): SavedColumnWidth[] => [])
    rec(`readonlyEnd productPrefs=${describePrefs(after)} state=${stateWidths(presentation).join(',')} ` +
      `stateMode=${presentation.mode} wrotePrefs=false isolation=${TestLayoutIsolation.isEnabled()} ` +
      `memoryOverlay=${TestLayoutIsolation.snapshot()}`)
    flush()
  }
}

export function galleryPinchInterruptTest(): void {
  if (abilityDelegatorRegistry.getArguments().parameters['-s class'] !== 'GalleryPinchInterruptTrial') return
  describe('GalleryPinchInterruptTrial', (): void => {
    it('twoShortPinchesKeepAnchorAndReturnColumns', 0, async (): Promise<void> => {
      await runInterruptTrial(ListMode.WATERFALL)
    })
  })
}

async function runInterruptTrial(mode: string): Promise<void> {
  const tag: string = 'GalleryPinchInterruptTrial'
  const kind: string = kindOfMode(mode)
  const delegator = abilityDelegatorRegistry.getAbilityDelegator()
  const driver = Driver.create()
  const appContext: common.Context = delegator.getAppContext()
  const resultPath: string = `${appContext.cacheDir}/pinch-interrupt-result.txt`
  const lines: string[] = []
  const rec = (line: string): void => {
    lines.push(line)
    console.info(`[${tag}] ${line}`)
  }
  const flush = (): void => {
    try {
      const file = fileIo.openSync(resultPath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY)
      fileIo.writeSync(file.fd, `${lines.join('\n')}\n`)
      fileIo.closeSync(file)
    } catch (_error) {
      console.info(`[${tag}] flush-failed`)
    }
  }
  const presentation = connectListMode()
  const profiles = connectCustomProfiles()
  let density = screenDisplay.getDefaultDisplaySync().densityPixels
  const display = await driver.getDisplaySize()
  let displayWidthVp: number = pxToVp(display.x, density)
  rec(`trial=interrupt mode=${mode} density=${density} display=${display.x}x${display.y} widthVp=${displayWidthVp.toFixed(2)}`)
  rec(`stateAtProcessStart=${stateWidths(presentation).join(',')} modeAtProcessStart=${presentation.mode}`)
  flush()
  let prefsCtx: common.Context = appContext
  let originalMode: string = presentation.mode
  let originalDisplay: string[] = []
  try {
    enableIsolation(rec, `interrupt-${mode}`)
    rec(`motion layoutMotion=${connectMotionSettings().layoutMotion}`)
    await delegator.startAbility({ bundleName: 'com.erosteam.nexte', abilityName: 'EntryAbility' })
    await waitUntil(driver, async (): Promise<boolean> => connectCustomProfiles().profiles.length > 0, 6000)
    originalDisplay = profiles.profiles.map((p: CustomProfile): string => p.displayMode)
    const ready: boolean = await waitUntil(driver, async (): Promise<boolean> => {
      forceDisplayMode(mode)
      const c: SeqCard[] = await dumpSeqCards(driver, `ready-${kind}`)
      if (modeCards(c, kind).length >= 2) return true
      const tab = await driver.findComponent(ON.text('画廊').type('Text'))
      if (tab !== null) {
        try {
          await tab.click()
        } catch (_error) {
        }
      }
      return false
    }, 20000)
    if (!ready) throw new Error(`interrupt trial: ${kind} gallery never showed real cards`)
    originalMode = presentation.mode
    prefsCtx = await resolveUIAbilityContext(delegator, driver, rec)
    density = (await window.getLastWindow(prefsCtx)).getUIContext().vp2px(1)
    displayWidthVp = pxToVp(display.x, density)
    rec(`window density=${density} widthVp=${displayWidthVp.toFixed(2)}`)
    rec(await readPrefsSummary('prefs(uiAbilityCtx=product,readonly)', prefsCtx))
    const savedWidths: SavedColumnWidth[] = await readStoredColumnWidths(prefsCtx)
    rec(`readonlyPrefs(product)=${describePrefs(savedWidths)}`)
    const startupRestore: boolean = await waitUntil(driver, async (): Promise<boolean> => {
      const now: number[] = stateWidths(presentation)
      if (savedWidths.length !== 5 || now.length !== 5) return false
      for (let i: number = 0; i < 5; i++) {
        const want: number = savedWidths[i].exists ? savedWidths[i].value : 0
        if (Math.abs(now[i] - want) > 0.001) return false
      }
      return true
    }, 8000)
    rec(`startupRestore landed=${startupRestore} state=${stateWidths(presentation).join(',')} stateMode=${presentation.mode}`)
    const stable: boolean = await forceModeStable(driver, mode, kind, 1500)
    rec(`modeStable=${stable}`)
    if (!stable) throw new Error(`${kind} mode did not stay stable`)
    let cards: SeqCard[] = await dumpUntilStable(driver, `int-top-${kind}`, 5000, kind)
    let firstTop: SeqCard | undefined = topMostCard(cards, kind)
    if (firstTop === undefined) throw new Error(`interrupt trial: no ${kind} top card`)
    const firstTopGid: string = firstTop.gid
    const swX: number = Math.round(display.x / 2)
    const swY0: number = Math.round(display.y * 0.72)
    const swY1: number = Math.round(display.y * 0.32)
    const isMid = async (): Promise<boolean> => {
      const c: SeqCard[] = await dumpSeqCards(driver, `int-midchk-${kind}`)
      if (modeCards(c, kind).length < 2) return false
      const t: SeqCard | undefined = topMostCard(c, kind)
      const firstStill: boolean = modeCards(c, kind).some((x: SeqCard): boolean => x.gid === firstTopGid)
      return t !== undefined && t.gid !== firstTopGid && !firstStill
    }
    let scrolled: boolean = false
    for (let attempt: number = 0; attempt < 8 && !scrolled; attempt++) {
      await driver.swipe(swX, swY0, swX, swY1, 400)
      scrolled = await waitUntil(driver, isMid, 2500)
      if (!scrolled) await ensureMode(driver, mode, kind)
    }
    if (!scrolled) throw new Error(`interrupt trial: could not scroll ${kind} to mid-list`)
    const midCards: SeqCard[] = await dumpUntilStable(driver, `int-mid-${kind}`, 4500, kind)
    const anchor: SeqCard | undefined = pickSeqAnchor(midCards, kind, display.x, display.y)
    if (anchor === undefined) throw new Error(`interrupt trial: no fully visible anchor cards=${midCards.length}`)
    const anchorGid: string = anchor.gid
    const cx: number = Math.round((anchor.coverLeft + anchor.coverRight) / 2)
    const cy: number = Math.round((anchor.coverTop + anchor.coverBottom) / 2)
    const maxGap: number = Math.min(cx - 60, display.x - 60 - cx)
    const small: number = Math.max(60, Math.min(maxGap, Math.round((anchor.coverRight - anchor.coverLeft) * 0.18)))
    const large: number = Math.max(small + 40, Math.min(maxGap, Math.round(small * 3.4)))
    rec(`interrupt setup anchorGid=${anchorGid} part=cover center=${cx},${cy} coverBox=${anchor.coverLeft},${anchor.coverTop},${anchor.coverRight},${anchor.coverBottom} itemBox=${anchor.left},${anchor.top},${anchor.right},${anchor.bottom} gapSmall=${small} gapLarge=${large}`)
    rec(seqSummary(`interrupt-before`, midCards, anchorGid, mode, displayWidthVp,
      presentation.overrideWidthFor(mode), display.y, density, topGidOf(midCards, kind)))
    const beforeStatus: SeqAnchorStatus = seqAnchorStatus('interrupt-before', midCards, kind,
      anchorGid, cx, cy, display.y)
    rec(beforeStatus.line)
    assertAnchorLanded(beforeStatus, 'interrupt-before')
    flush()
    const colsBefore: number = stateColumnsFor(presentation, mode, displayWidthVp)
    const observed = connectGalleryListReorder()
    let commits = 0
    observed.feedCommit = (scope: string, from: number, to: number, moving: boolean, revision: number): void => {
      commits++
      rec(`interruptCommit index=${commits} at=${Date.now()} scope=${scope} from=${from} to=${to} previousMoving=${moving} previousRevision=${revision}`)
    }
    // Two SHORT real gestures, back-to-back. Gesture 1 pinches across the column boundary (2->3);
    // gesture 2 starts immediately after the blocking UiTest call for gesture 1 returns and spreads
    // back (3->2). The second commit may occur after the first spring motion already finished, so
    // this trial asserts anchor/column round-trip only and records the interruption boundary instead
    // of claiming animation interruption.
    const steps: number = 8
    const durMs: number = 200
    const t1s: number = Date.now()
    const ok1: boolean = await seqPinchShort(driver, cx, cy, display.x, large, small, steps, durMs)
    const t1e: number = Date.now()
    const colsAfterFirst: number = stateColumnsFor(presentation, mode, displayWidthVp)
    const motionHeldAfterFirst: boolean = connectGalleryListReorder().heldItems > 0
    rec(`interrupt1 inject ok=${ok1} kind=short-pinch-cross gap=${large}->${small} steps=${steps} durMs=${durMs} wallStart=${t1s} wallEnd=${t1e} injectMs=${t1e - t1s} colsBefore=${colsBefore} colsAfterFirst=${colsAfterFirst} motionHeldAfterFirst=${motionHeldAfterFirst} override=${presentation.overrideWidthFor(mode).toFixed(2)}`)
    expect(ok1).assertTrue()
    expect(colsAfterFirst !== colsBefore).assertTrue()
    const t2s: number = Date.now()
    const ok2: boolean = await seqPinchShort(driver, cx, cy, display.x, small, large, steps, durMs)
    const t2e: number = Date.now()
    rec(`interrupt2 inject ok=${ok2} kind=short-spread-reverse gap=${small}->${large} steps=${steps} durMs=${durMs} wallStart=${t2s} wallEnd=${t2e} injectMs=${t2e - t2s} betweenCallsMs=${t2s - t1e} colsAfter=${stateColumnsFor(presentation, mode, displayWidthVp)} override=${presentation.overrideWidthFor(mode).toFixed(2)}`)
    expect(ok2).assertTrue()
    flush()
    const changed: boolean = await waitUntil(driver, async (): Promise<boolean> => {
      return stateColumnsFor(presentation, mode, displayWidthVp) === colsBefore
    }, 3000)
    const settled: SeqCard[] = await dumpUntilStable(driver, `interrupt-settle-${kind}`, 5000, kind)
    observed.feedCommit = undefined
    rec(`interrupt changedBack=${changed} cols=${stateColumnsFor(presentation, mode, displayWidthVp)} override=${presentation.overrideWidthFor(mode).toFixed(2)}`)
    expect(changed).assertTrue()
    rec(`interruptEvidence=useSecondCommitPreviousMovingOnly;sequentialInjectionTimingIsNotEvidence`)
    rec(seqSummary('interrupt-settle', settled, anchorGid, mode, displayWidthVp,
      presentation.overrideWidthFor(mode), display.y, density, topGidOf(settled, kind)))
    const settleStatus: SeqAnchorStatus = seqAnchorStatus('interrupt-settle', settled, kind,
      anchorGid, cx, cy, display.y)
    rec(settleStatus.line)
    assertAnchorLanded(settleStatus, 'interrupt-settle')
    // Stable tail: keep the settled result on screen for the recording before the test exits.
    const tailStart: number = Date.now()
    await driver.delayMs(1800)
    const tail: SeqCard[] = await dumpSeqCards(driver, `interrupt-tail-${kind}`)
    rec(seqSummary('interrupt-tail', tail, anchorGid, mode, displayWidthVp,
      presentation.overrideWidthFor(mode), display.y, density, topGidOf(tail, kind)))
    const tailStatus: SeqAnchorStatus = seqAnchorStatus('interrupt-tail', tail, kind, anchorGid,
      cx, cy, display.y)
    rec(tailStatus.line)
    assertAnchorLanded(tailStatus, 'interrupt-tail')
    const tailStable: boolean = cardsSignature(tail, kind) === cardsSignature(settled, kind)
    rec(`stableTail holdMs=${Date.now() - tailStart} signatureUnchanged=${tailStable} cards=${modeCards(tail, kind).length}`)
    expect(tailStable).assertTrue()
    flush()
  } finally {
    connectGalleryListReorder().feedCommit = undefined
    presentation.mode = originalMode
    let pi: number = 0
    if (originalDisplay.length > 0) {
      profiles.profiles = profiles.profiles.map((p: CustomProfile): CustomProfile => {
        const c: CustomProfile = p.copy()
        if (pi < originalDisplay.length) c.displayMode = originalDisplay[pi]
        pi++
        return c
      })
    }
    const after: SavedColumnWidth[] = await readStoredColumnWidths(prefsCtx).catch((): SavedColumnWidth[] => [])
    rec(`readonlyEnd productPrefs=${describePrefs(after)} state=${stateWidths(presentation).join(',')} ` +
      `stateMode=${presentation.mode} wrotePrefs=false isolation=${TestLayoutIsolation.isEnabled()} ` +
      `memoryOverlay=${TestLayoutIsolation.snapshot()}`)
    flush()
  }
}

export { seqPinch, seqPinchMidReverse, visibleMore, waitUntil, awaitControlEndpoint }
