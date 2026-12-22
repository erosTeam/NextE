import { observePose, controlPose } from './CatalogPose.js'
import { GalleryFeedCanvas, ReorderPoseState } from 'shared'
import { FrameCallback, UIContext, window } from '@kit.ArkUI'
import { fileIo } from '@kit.CoreFileKit'
import { abilityDelegatorRegistry, Component, Driver, MatchPattern, ON } from '@kit.TestKit'
import { common, UIAbility } from '@kit.AbilityKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { preferences } from '@kit.ArkData'
import { KeyCode } from '@kit.InputKit'
import { afterAll, Core, describe, it } from '@ohos/hypium'
import {
  connectDownloadQueue, connectDownloadView, connectMotionSettings, DownloadArchiverTask, DownloadGalleryTask,
  DownloadGalleryTaskStatus, DownloadViewType,
  connectGalleryListReorder, galleryWaterfallColumnCount, ThemeConstants, connectAuth, connectCustomProfiles, connectFavSelection, connectListMode, connectNavStack,
  connectLayoutSafeArea, connectSafeMode, connectSearchFilter, connectSearchHistory, CustomProfile, EhConstants, EhGallery, Favcat, GalleryList,
  ListMode, StorageKeys, SyncScheduler, TestLayoutIsolation
} from 'shared'
import { seqPinch, seqPinchMidReverse, waitUntil } from './GalleryPinchColumnMotion.test'

// Fixed numeric journal only. Never serialize an exception, identifier,
// preference, UI tree or input. Runner removes this suite's old file first.
enum TrialResult { Running = 0, Passed = 1, Exception = 2, Assertion = 3 }
enum Comparison { Pending = 0, Equal = 1, Changed = 2, NoBaseline = 3, Unreadable = 4 }
let journal = ''
let path = ''
let stage = 0
let assertion = false
enum Action {
  None = 0, Route = 1, Find = 2, Unavailable = 3, Click = 4, Selected = 5, Isolation = 6,
  Open = 7, Close = 8, Back = 9, Input = 10, Release = 11, Landing = 12,
  Display = 13, Query = 14, Bounds = 15, Stale = 16, Offscreen = 17, Ambiguous = 18,
  Timeout = 19, Window = 20, Keyboard = 21, Focus = 22, Identity = 23,
  Geometry = 24, NoWidth = 25, SameColumns = 26, WrongDirection = 27, Missing = 28,
  Rebound = 29, Commit = 30, Mode = 31, Travel = 32, Unstable = 33, Mask = 34, Apply = 35, Read = 36
}
let action = Action.None
let structure = '000000000'
let landing = ''
// Per gesture: lookups, unique hits, empty results, elapsed ms. No per-frame I/O.
const landingStats: number[] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
let observed = 0
let lastProbe = 0

enum Probe { Ready = 0, NoAbility = 1, NoContext = 2, WrongName = 3, WrongPath = 4,
  CatalogLost = 5, OverlayLost = 6, LookupError = 7, ContextError = 8 }

interface TrialSummary {
  total: number
  failure: number
  error: number
  pass: number
  ignore: number
}

// After specDone, before OhReport prints to aa. A missing framework summary
// remains distinguishable from a completed test body and from empty stdout.
function reportCounts(): void {
  const summary: TrialSummary = Core.getInstance().getDefaultService('suite').getSummary()
  const counts = [summary.total, summary.failure, summary.error, summary.pass, summary.ignore]
  if (!counts.every((v: number) => Number.isInteger(v) && v >= 0 && v <= 9999)) return
  const file = fileIo.openSync(path, fileIo.OpenMode.APPEND | fileIo.OpenMode.WRITE_ONLY)
  try {
    fileIo.writeSync(file.fd, 'H46 ' + counts.join(' ') + '\n')
  } finally {
    fileIo.closeSync(file)
  }
}

function requireIsolation(): void {
  if (!TestLayoutIsolation.catalogEnabled() || !TestLayoutIsolation.isEnabled()) {
    action = Action.Isolation
    lastProbe = TestLayoutIsolation.catalogEnabled() ? Probe.OverlayLost : Probe.CatalogLost
    assertion = true
    throw new Error('catalog isolation')
  }
}

function record(result: TrialResult, failed: number, comparison: Comparison, errorCode: number = 0): void {
  const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY)
  try {
    fileIo.writeSync(file.fd, `C46 ${journal} ${result} ${failed} ${comparison} ${errorCode} ${lastProbe} ${action} ${structure} ${observed},${landingStats.join(',')}${landing}\n`)
  } finally {
    fileIo.closeSync(file)
  }
}

function mark(code: number): void {
  if (code >= 4) requireIsolation()
  landing = ''
  structure = '000000000'
  action = Action.None
  stage = code
  journal += (journal.length ? ',' : '') + code
  record(TrialResult.Running, 0, Comparison.Pending)
}

// Only the list transport is synthetic. The driver never calls the page,
// changes the displayed mode, publishes a command or opens a real work.
let reorderFixture = false
let postedReceived = false
let galleryReads = 0
let filterEpoch = -1
let filteredReads = 0

function catalog(category: string, order: string): GalleryList {
  const list = new GalleryList()
  const posted = order === EhConstants.FAV_ORDER_POSTED
  if (category === '1' && posted) postedReceived = true
  if (!category) {
    galleryReads++
    if (filterEpoch > 0 && connectSearchFilter().selectedCats === 1022 &&
      connectSearchFilter().applySeq === filterEpoch && atPage(0, 'Search')) filteredReads++
  }
  list.favOrder = order
  for (let i = 0; i < 10; i++) list.favList.push(new Favcat(String(i), 'Trial ' + i, 72))
  for (let i = 0; i < 72; i++) {
    const row = new EhGallery()
    if (reorderFixture && !category && connectSearchFilter().selectedCats === 1022 && i === 0) continue
    let n = i
    if (posted && !reorderFixture) n = 71 - i
    if (posted && reorderFixture && i < 2) n = 1 - i
    row.gid = String(87000000 + n)
    row.englishTitle = 'Trial work ' + n
    row.category = reorderFixture && !category && n === 0 ? 'Misc' : 'Manga'
    row.imgWidth = 400
    row.imgHeight = 300 + n % 4 * 70
    row.uploader = 'Trial'
    row.favcat = category === 'a' ? String(n % 10) : category
    list.gallerys.push(row)
  }
  return list
}

function check(ok: boolean, stage: string): void {
  requireIsolation()
  if (!ok) {
    assertion = true
    throw new Error('catalog assertion')
  }
}

async function clickLabel(driver: Driver, label: string, scroll: boolean = false,
  beforeClick?: () => Promise<void>): Promise<void> {
  action = Action.Find
  const display = await driver.getDisplaySize()
  for (let pass = 0; pass < (scroll ? 4 : 1); pass++) {
    const found = await waitUntil(driver, async (): Promise<boolean> => {
      let control = await driver.findComponent(ON.description(label))
      if (!control) control = await driver.findComponent(ON.text(label))
      if (!control) return false
      const b = await control.getBounds()
      action = Action.Unavailable
      if (!await control.isEnabled() || b.top < 0 || b.bottom > display.y || b.right <= b.left || b.bottom <= b.top) return false
      requireIsolation()
      action = Action.Click
      if (beforeClick) await beforeClick()
      await control.click()
      action = Action.Selected
      return true
    }, scroll ? 850 : 2500)
    if (found) return
    if (scroll && pass < 3) {
      const x = Math.round(display.x / 2)
      await driver.swipe(x, Math.round(display.y * 0.73), x, Math.round(display.y * 0.42), 500)
    }
  }
  throw new Error('catalog control unavailable ' + label)
}

// The icon uses a physical HdsTabs index, NavStackHolder publishes logical tabs.
// Restricted mode removes Favorites and Search. Never click a remapped tab.
function atPage(tab: number, route: string = ''): boolean {
  requireIsolation()
  const nav = connectNavStack()
  const names = nav.stack.getAllPathName()
  return !nav.isSplitMode && !connectSafeMode().restricted() && nav.rootTab === tab &&
    (route.length === 0 ? !nav.destinationShowing && names.length === 0 :
      nav.destinationShowing && names.length === 1 && names[0] === route)
}

async function waitPage(driver: Driver, tab: number, route: string = ''): Promise<void> {
  action = Action.Route
  check(await waitUntil(driver, async () => atPage(tab, route), 5000), 'expected page')
}

async function backFrom(driver: Driver, tab: number, route: string): Promise<void> {
  action = Action.Route
  check(atPage(tab, route), 'expected child')
  action = Action.Keyboard
  check(connectLayoutSafeArea().keyboardHeight === 0, 'keyboard')
  action = Action.Back
  await driver.triggerKey(KeyCode.KEYCODE_BACK)
  await waitPage(driver, tab)
  await driver.waitForIdle(250, 3000)
  check(atPage(tab), 'root settled')
}

async function hasLabel(driver: Driver, name: string): Promise<boolean> {
  requireIsolation()
  return !!await driver.findComponent(ON.text(name)) || !!await driver.findComponent(ON.description(name))
}

async function tab(driver: Driver, index: number, previous: number = 4): Promise<void> {
  await waitPage(driver, previous)
  const display = await driver.getDisplaySize()
  check(await waitUntil(driver, async () => {
    action = Action.Route
    check(atPage(previous), 'source root')
    action = Action.Find
    const icon = await driver.findComponent(ON.id('nexte-root-tab-' + index))
    if (!icon) return false
    action = Action.Unavailable
    const box = await icon.getBounds()
    if (box.left < 0 || box.top < 0 || box.right > display.x || box.bottom > display.y ||
      box.right <= box.left || box.bottom <= box.top || !await icon.isEnabled() || !await icon.isClickable()) return false
    action = Action.Route
    check(atPage(previous), 'root before click')
    action = Action.Click
    await icon.click()
    return true
  }, 8000), 'root available')
  action = Action.Selected
  check(await waitUntil(driver, async () => atPage(index), 5000), 'root selected')
  await driver.waitForIdle(250, 3000)
  check(atPage(index), 'root settled')
}

async function displayMode(driver: Driver, mode: string): Promise<void> {
  mark(20)
  await tab(driver, 4, 0)
  mark(21)
  await clickLabel(driver, '界面', true)
  await waitPage(driver, 4, 'LayoutSettings')
  mark(22)
  await clickLabel(driver, '列表视图', true)
  mark(23)
  // A selected mode can also be the underlying row's suffix. Require a
  // different menu-only option and a new commit even for a same-mode tap.
  action = Action.Open
  const marker = connectListMode().mode === ListMode.SIMPLE_LIST ? '紧凑瀑布流' : '简洁'
  check(await waitUntil(driver, async () => hasLabel(driver, marker), 3000), 'menu open')
  const revision = connectListMode().layoutRevision
  const label = mode === ListMode.GRID ? '网格' : '瀑布流'
  action = Action.Find
  const option = await driver.findComponent(ON.type('MenuItem').text(label))
  if (option) {
    action = Action.Unavailable
    check(await option.isEnabled(), 'menu enabled')
    action = Action.Click
    await option.click()
  } else {
    await clickLabel(driver, label)
  }
  mark(24)
  action = Action.Selected
  check(await waitUntil(driver, async () => TestLayoutIsolation.getString(StorageKeys.LIST_MODE) === mode &&
    connectListMode().mode === mode && connectListMode().layoutRevision > revision, 3000), 'view menu')
  mark(25)
  action = Action.Close
  check(await waitUntil(driver, async () => !await hasLabel(driver, marker) &&
    await hasLabel(driver, '列表视图'), 4000), 'menu dismissed')
  await driver.waitForIdle(250, 3000)
  check(!await hasLabel(driver, marker), 'menu closed')
  await backFrom(driver, 4, 'LayoutSettings')
}

const APP = 'com.erosteam.nexte'

// Exact semantics only. A button's position in HDS, the glyph order and
// the number of other buttons never identify it. Counts saturate at nine.
async function foreground(driver: Driver, tabIndex: number, route: string): Promise<void> {
  action = Action.Route
  check(atPage(tabIndex, route), 'route')
  action = Action.Window
  const app = await driver.findWindow({ bundleName: APP, focused: true, active: true })
  check(!!app && await app.isFocused() && await app.isActive(), 'foreground')
  requireIsolation()
}

// Only the existing input has a generated suffix. Title actions have exact
// component IDs. Neither labels nor button positions identify an action.
async function titleTarget(driver: Driver, tabIndex: number, route: string, id: string): Promise<Component> {
  const field = id === 'appSearchField-'
  const deadline = Date.now() + 4000
  for (;;) {
    await foreground(driver, tabIndex, route)
    action = Action.Display
    const display = await driver.getDisplaySize()
    check(display.x > 0 && display.y > 0, 'display')
    action = Action.Query
    const query = field ? ON.id(id, MatchPattern.STARTS_WITH) : ON.id(id)
    const matches: Component[] = (await driver.findComponents(query.inWindow(APP))) ?? []
    structure = Math.min(9, matches.length).toString() + '00000000'
    if (matches.length > 0) {
      action = Action.Ambiguous
      check(matches.length === 1, 'unique')
      const node = matches[0]
      action = Action.Identity
      const actual = await node.getId()
      check(field ? /^appSearchField-[0-9]+$/.test(actual) : actual === id, 'identity')
      action = Action.Bounds
      const b = await node.getBounds()
      action = Action.Offscreen
      check(b.left >= 0 && b.top >= 0 && b.right <= display.x && b.bottom <= display.y / 4 &&
        b.right > b.left && b.bottom > b.top, 'visible title')
      await foreground(driver, tabIndex, route)
      action = Action.Bounds
      const current = await node.getBounds()
      check(b.left === current.left && b.top === current.top && b.right === current.right &&
        b.bottom === current.bottom, 'stationary')
      action = Action.Identity
      check(await node.getId() === actual, 'identity')
      action = Action.Unavailable
      check(await node.isEnabled() && (field || await node.isClickable()), 'available')
      return node
    }
    action = Action.Timeout
    check(Date.now() < deadline, 'title unavailable')
    await driver.delayMs(100)
  }
}

async function titleClick(driver: Driver, tabIndex: number, route: string, id: string): Promise<void> {
  const control = await titleTarget(driver, tabIndex, route, id)
  requireIsolation()
  action = Action.Click
  await control.click()
  action = Action.Selected
}

// Opt-in component pixels, never a screen or window capture. Search reuses its
// root for history, so require the surviving synthetic card under that exact
// root on both sides of every async operation. Keep only the first caption band.
class CatalogBand extends FrameCallback {
  private win: window.Window
  private ui: UIContext
  private fav: boolean
  private slots: TrialBox[]
  private root: string
  private rootUid: number = -1
  private itemUid: number = -1
  private top: number = 0
  private height: number = 0
  private width: number = 0
  private start: number = Date.now()
  private buffers: ArrayBuffer[] = []
  private inFlight: boolean = false
  private pending: Promise<void> | undefined = undefined
  private running: boolean = false
  private broken: boolean = false
  private events: number[] = []
  private detach: (() => void) | undefined = undefined
  private control: boolean = false
  private limit: number = 128

  private closeProbe(): void {
    this.detach?.()
    this.detach = undefined
  }

  // Positive control only after the real action, landing and release. It
  // borrows the synthetic survivor, never inserts another card or view.
  async reference(driver: Driver): Promise<void> {
    const scope = this.slots[1].scope
    const pose = controlPose(connectGalleryListReorder(), scope) as ReorderPoseState
    try {
      check(await waitUntil(driver, async () => !pose.active, 3000), 'release')
      this.guard(true)
      check(pose.x === 0 && pose.y === 0 && pose.alpha === 1, 'identity')
      this.control = true
      this.limit = this.buffers.length + 72
      await this.take(3)
      this.guard(true)
      let done = false
      this.running = true
      this.ui.postFrameCallback(this)
      try {
        this.ui.animateTo({ duration: 0 }, () => { pose.active = true })
        this.ui.animateTo({ duration: 480, curve: Curve.Linear, onFinish: () => { done = true } },
          () => { pose.x = 60 })
        check(await waitUntil(driver, async () => done || this.broken, 3000) && done, 'reference')
        this.running = false
        await this.pending
        check(!this.broken, 'reference read')
        await this.take(5)
      } finally {
        this.running = false
        this.ui.animateTo({ duration: 0 }, () => { pose.x = 0; pose.active = false })
      }
    } finally {
      this.closeProbe()
    }
  }

  constructor(win: window.Window, fav: boolean, slots: TrialBox[]) {
    super()
    this.win = win
    this.ui = win.getUIContext()
    this.fav = fav
    this.slots = slots
    const scope = slots[1].scope
    check(slots[0].scope === scope && slots[0].gid === '87000000' && slots[1].gid === '87000001' &&
      new RegExp('^gallery-list-' + (fav ? 'favorites' : 'search') + '-[0-9]+$').test(scope), 'samples')
    this.root = (fav ? 'gallery-list-layout-root-' : 'search-list-layout-root-') + scope
  }

  private guard(first: boolean): void {
    check(reorderFixture && this.win.isFocused() && this.win.isWindowShowing() &&
      connectLayoutSafeArea().keyboardHeight === 0 && connectCustomProfiles().selectedUuid === 'catalogtrial' &&
      atPage(this.fav ? 1 : 0, this.fav ? '' : 'Search') && (this.fav ?
      connectFavSelection().selectedFavcat === '1' : connectSearchHistory().items[0] === 'catalogtrial'), 'source')
    const root = this.ui.getFrameNodeById(this.root)
    if (!root || !root.isVisible()) throw new Error('missing root')
    const size = root.getMeasuredSize()
    const pos = root.getPositionToWindow()
    const width = Math.round(size.width / 2)
    const top = Math.floor((this.slots[1].bottom - this.ui.vp2px(pos.y + 4)) / 2)
    if (this.rootUid === -1) {
      this.rootUid = root.getUniqueId()
      this.width = width
      this.top = top
      this.height = Math.ceil(this.ui.vp2px(54) / 2)
    }
    check(this.rootUid === root.getUniqueId() && width === this.width && width > 0 && width <= 680 &&
      size.height <= 3000 && top === this.top && top >= 0 && this.height > 0 && this.height <= 110 &&
      top + this.height <= size.height / 2, 'root geometry')
    for (let i = this.fav || first ? 0 : 1; i <= 1; i++) {
      const sample = this.slots[i]
      const card = this.ui.getFrameNodeById(sample.scope + ':' + sample.gid + ':item')
      if (!card || !card.isVisible()) throw new Error('missing item')
      if (i === 1) {
        if (this.itemUid === -1) this.itemUid = card.getUniqueId()
        check(this.itemUid === card.getUniqueId(), 'item changed')
      }
      let parent = card.getParent()
      for (let n = 0; parent && n < 40 && parent.getUniqueId() !== this.rootUid; n++) parent = parent.getParent()
      check(parent?.getUniqueId() === this.rootUid, 'scope changed')
    }
  }

  private async take(phase: number): Promise<void> {
    this.guard(phase === 0)
    const sent = Date.now() - this.start
    const map = await this.ui.getComponentSnapshot().get(this.root, { scale: 0.5, waitUntilRenderFinished: true })
    try {
      const received = Date.now() - this.start
      this.guard(phase === 0)
      const size = map.getImageInfoSync().size
      check(Math.abs(size.width - this.width) <= 1 && size.height >= this.top + this.height &&
        size.height <= 1501, 'snapshot geometry')
      const width = Math.min(this.width, size.width)
      const data = new ArrayBuffer(width * this.height * 4)
      await map.readPixels({ pixels: data, offset: 0, stride: width * 4, region: {
        x: 0, y: this.top, size: { width: width, height: this.height } } })
      this.guard(phase === 0)
      const done = Date.now() - this.start
      check(sent >= 0 && received >= sent && done >= received && done < 60000, 'clock')
      const header = new ArrayBuffer(32)
      new Uint32Array(header).set([58, phase, sent, received, done, width, this.height, this.top])
      this.buffers.push(header)
      this.buffers.push(data)
    } finally {
      await map.release()
    }
  }

  async begin(): Promise<void> {
    await this.take(0)
    this.guard(true)
    if (diagnose) {
      this.detach = observePose(GalleryFeedCanvas, connectGalleryListReorder(), this.slots[1].scope, this.start, this.events)
    }
    this.running = true
    this.ui.postFrameCallback(this)
  }

  onFrame(_time: number): void {
    if (this.inFlight || !this.running || this.broken || this.buffers.length >= this.limit) return
    this.inFlight = true
    this.pending = this.take(this.control ? 4 : 1).then(() => {
      this.inFlight = false
      if (this.running) this.ui.postFrameCallback(this)
    }).catch(() => { this.broken = true })
  }

  async end(success: boolean): Promise<void> {
    this.running = false
    await this.pending
    if (!success) {
      this.closeProbe()
      this.buffers = []
      return
    }
    check(!this.broken && this.buffers.length >= 4, 'sampling')
    await this.take(2)
  }

  save(): void {
    check(!this.running && !this.broken && this.buffers.length >= 6, 'incomplete')
    const file = fileIo.openSync(path + '.band', fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC)
    try {
      if (diagnose) {
        const header = new ArrayBuffer((2 + this.events.length) * 4)
        new Int32Array(header).set([59, this.events.length, ...this.events])
        check(fileIo.writeSync(file.fd, header) === header.byteLength, 'diagnostic header')
      }
      for (const bytes of this.buffers) check(fileIo.writeSync(file.fd, bytes) === bytes.byteLength, 'short write')
    } finally {
      fileIo.closeSync(file)
      this.buffers = []
    }
  }
}

let band: CatalogBand | undefined = undefined
let captureBand = false
let diagnose = false

async function beginBand(driver: Driver, entry: common.UIAbilityContext, fav: boolean, slots: TrialBox[]): Promise<void> {
  await foreground(driver, fav ? 1 : 0, fav ? '' : 'Search')
  band = new CatalogBand(await window.getLastWindow(entry), fav, slots)
  await band.begin()
}

async function favorite(driver: Driver, entry: common.UIAbilityContext): Promise<void> {
  mark(30)
  check(connectAuth().isLogin, 'existing authenticated session required')
  mark(31)
  await tab(driver, 1)
  mark(32)
  check(await waitUntil(driver, async () => connectFavSelection().favList[0]?.favTitle === 'Trial 0', 6000),
    'catalog categories')
  mark(33)
  await titleClick(driver, 1, '', 'hdsNavigationMoreButton')
  mark(34)
  await clickLabel(driver, '收藏分类')
  await waitPage(driver, 1, 'FavoriteSelector')
  mark(35)
  await clickLabel(driver, 'Trial 0')
  check(await waitUntil(driver, async () => connectFavSelection().selectedFavcat === '0' &&
    atPage(1), 4000), 'selector return')
  await driver.waitForIdle(250, 3000)
  mark(36)
  await clickLabel(driver, 'Trial 1')
  check(await waitUntil(driver, async () => connectFavSelection().selectedFavcat === '1', 3000), 'category')
  const slots = reorderFixture ? await reorderSlot(driver, true) : undefined
  mark(37)
  await titleClick(driver, 1, '', 'nexte-favorites-sort')
  mark(38)
  if (captureBand && slots) {
    await clickLabel(driver, '发布时间', false, (): Promise<void> => beginBand(driver, entry, true, slots))
  } else {
    await clickLabel(driver, '发布时间')
  }
  check(await waitUntil(driver, async () => connectFavSelection().orderByPosted && postedReceived, 3000), 'order')
  if (slots) await reorderSlot(driver, true, slots)
  if (band) {
    await band.end(true)
    if (diagnose) await band.reference(driver)
  }
}

// The unfiltered first card also renders Text("Misc"). Only the sheet has
// CategorySelector's clickable, equal-height Misc / Doujinshi pair.
async function filterButton(driver: Driver, ui: UIContext): Promise<Component> {
  const d = await driver.getDisplaySize()
  let target: Component | undefined = undefined
  let last = ''
  check(await waitUntil(driver, async () => {
    await foreground(driver, 0, 'Search')
    action = Action.Find
    const peers = await driver.findComponents(ON.text('Doujinshi').clickable(true).inWindow(APP)) ?? []
    const buttons = await driver.findComponents(ON.text('Misc').clickable(true).inWindow(APP)) ?? []
    action = Action.Ambiguous
    check(peers.length <= 1 && buttons.length <= 1, 'duplicate category')
    if (!peers.length || !buttons.length) {
      last = ''
      action = Action.Open
      return false
    }
    const node = buttons[0]
    const peer = peers[0]
    action = Action.Unavailable
    if (!await node.isEnabled() || !await peer.isEnabled() || !await node.isClickable() || !await peer.isClickable()) {
      last = ''
      return false
    }
    const a = await node.getBounds()
    const b = await peer.getBounds()
    action = Action.Bounds
    if (a.left < 0 || a.right <= a.left || a.right >= b.left || b.right > d.x || b.right <= b.left ||
      a.top < 0 || b.top < 0 || a.bottom > d.y || b.bottom > d.y || Math.abs(a.top - b.top) > 2 ||
      Math.abs(a.bottom - b.bottom) > 2 || Math.abs(a.bottom - a.top - ui.vp2px(42)) > 2 ||
      Math.abs((a.right - a.left) - (b.right - b.left)) > 2) {
      last = ''
      return false
    }
    const box = [a.left, a.top, a.right, a.bottom, b.left, b.right].join(',')
    action = Action.Unstable
    if (last !== box) {
      last = box
      return false
    }
    target = node
    return true
  }, 4000), 'filter row')
  if (!target) throw new Error('missing category')
  return target
}

// SearchFilterGrid only. No frame files, pixels, tree dumps or identifiers.
// Fields 5..11: samples, missing, rebound, intermediate, max step px,
// max interval ms, backward steps. These do not certify presented frames.
class FilterTrace extends FrameCallback {
  active: boolean = true
  private original: number = -1
  private previous: number = -1
  private time: number = 0
  private ui: UIContext
  private slots: TrialBox[]

  constructor(ui: UIContext, slots: TrialBox[]) {
    super()
    this.ui = ui
    this.slots = slots
  }

  onFrame(_timestamp: number): void {
    if (!this.active || !TestLayoutIsolation.catalogEnabled() || !TestLayoutIsolation.isEnabled() ||
      !atPage(0, 'Search') || landingStats[5] >= 1200) return
    const now = Date.now()
    if (this.time) landingStats[10] = Math.max(landingStats[10], now - this.time)
    this.time = now
    landingStats[5]++
    try {
      const node = this.ui.getFrameNodeById(this.slots[1].id)
      if (node) {
        const id = node.getUniqueId()
        if (this.original === -1) this.original = id
        if (id !== this.original) landingStats[7]++
        const x = Math.round(this.ui.vp2px(node.getPositionToWindowWithTransform().x) + node.getMeasuredSize().width / 2)
        if (x > this.slots[0].x + 4 && x < this.slots[1].x - 4) landingStats[8]++
        if (this.previous !== -1) {
          landingStats[9] = Math.max(landingStats[9], Math.abs(x - this.previous))
          if (x > this.previous + 4) landingStats[11]++
        }
        this.previous = x
      } else landingStats[6]++
    } catch (_) {
      landingStats[6]++
    }
    this.ui.postFrameCallback(this)
  }
}

async function filterSwap(driver: Driver, entry: common.UIAbilityContext, slots: TrialBox[]): Promise<void> {
  const ui = (await window.getLastWindow(entry)).getUIContext()
  const button = await filterButton(driver, ui)
  mark(46)
  await foreground(driver, 0, 'Search')
  const state = connectSearchFilter()
  check(state.selectedCats === 0 && connectLayoutSafeArea().keyboardHeight === 0, 'filter baseline')
  const before = galleryReads
  filteredReads = 0
  filterEpoch = state.applySeq + 1
  const trace = new FilterTrace(ui, slots)
  try {
    if (captureBand) await beginBand(driver, entry, false, slots)
    trace.onFrame(0)
    action = Action.Click
    await button.click()
    landingStats[0] = 1
    check(await waitUntil(driver, async () => {
      check(atPage(0, 'Search'), 'search filter route')
      landingStats[1] = state.selectedCats
      landingStats[2] = state.applySeq - filterEpoch + 1
      landingStats[3] = galleryReads - before
      landingStats[4] = filteredReads
      action = Action.Mask
      if (state.selectedCats !== 1022) return false
      action = Action.Apply
      if (state.applySeq !== filterEpoch) return false
      action = Action.Read
      return galleryReads > before && landingStats[4] > 0
    }, 3000), 'filter reapply')
    mark(47)
    await filterButton(driver, ui)
    await foreground(driver, 0, 'Search')
    action = Action.Keyboard
    check(connectLayoutSafeArea().keyboardHeight === 0, 'keyboard')
    action = Action.Back
    await driver.triggerKey(KeyCode.KEYCODE_BACK)
    action = Action.Close
    check(await waitUntil(driver, async () => atPage(0, 'Search') &&
      !await driver.findComponent(ON.text('Doujinshi').inWindow(APP)) &&
      !await driver.findComponent(ON.text('Artist CG').inWindow(APP)) &&
      !!await driver.findComponent(ON.id('nexte-search-filter').inWindow(APP)), 4000), 'panel dismissed')
    await reorderSlot(driver, false, slots)
    check(state.selectedCats === 1022 && state.applySeq === filterEpoch, 'stable category')
    if (band) await band.end(true)
  } finally {
    trace.active = false
    filterEpoch = -1
  }
}

async function search(driver: Driver, entry: common.UIAbilityContext): Promise<void> {
  mark(40)
  await tab(driver, 0)
  mark(41)
  await titleClick(driver, 0, '', 'nexte-home-search')
  await waitPage(driver, 0, 'Search')
  mark(42)
  const field = await titleTarget(driver, 0, 'Search', 'appSearchField-')
  const fieldId = await field.getId()
  requireIsolation()
  mark(43)
  action = Action.Input
  await field.inputText('catalogtrial')
  mark(44)
  await foreground(driver, 0, 'Search')
  action = Action.Focus
  check(await waitUntil(driver, async () => {
    requireIsolation()
    const selector = ON.id(fieldId)
    return !!await driver.findComponent(selector.focused(true).inWindow(APP)) ||
      !!await driver.findComponent(ON.focused(true).within(ON.id(fieldId)).inWindow(APP))
  }, 3000), 'search focus')
  action = Action.Input
  await foreground(driver, 0, 'Search')
  action = Action.Input
  const reads = galleryReads
  await driver.triggerKey(KeyCode.KEYCODE_ENTER)
  action = Action.Selected
  check(await waitUntil(driver, async () => galleryReads > reads && connectSearchHistory().items[0] === 'catalogtrial', 4000), 'submit')
  mark(45)
  action = Action.Keyboard
  check(await waitUntil(driver, async () => atPage(0, 'Search') &&
    connectLayoutSafeArea().keyboardHeight === 0, 4000), 'keyboard dismissed')
  const slots = reorderFixture ? await reorderSlot(driver, false) : undefined
  if (slots) check(connectSearchFilter().selectedCats === 0, 'all categories before tap')
  await titleClick(driver, 0, 'Search', 'nexte-search-filter')
  if (slots) return filterSwap(driver, entry, slots)
  action = Action.Open
  check(await waitUntil(driver, async () => hasLabel(driver, 'Misc'), 4000), 'filter open')
  const before = galleryReads
  mark(46)
  await clickLabel(driver, 'Misc')
  check(await waitUntil(driver, async () => connectSearchFilter().selectedCats !== 0 && galleryReads > before, 3000), 'category filter')
  mark(47)
  action = Action.Route
  check(atPage(0, 'Search') && await hasLabel(driver, 'Misc'), 'filter visible')
  action = Action.Keyboard
  check(connectLayoutSafeArea().keyboardHeight === 0, 'keyboard')
  action = Action.Back
  await driver.triggerKey(KeyCode.KEYCODE_BACK)
  action = Action.Close
  check(await waitUntil(driver, async () => atPage(0, 'Search') && !await hasLabel(driver, 'Misc'), 4000), 'filter closed')
  await driver.waitForIdle(250, 3000)
}

interface TrialBox {
  id: string
  scope: string
  gid: string
  top: number
  bottom: number
  x: number
  y: number
  width: number
}

// Only synthetic IDs and native bounds, no hierarchy dump or user text.
async function covers(driver: Driver, page: string, mode: string, target?: TrialBox,
  landingOnly: boolean = false): Promise<TrialBox[]> {
  const d = landingOnly ? undefined : await driver.getDisplaySize()
  // Keep the scope wildcard: an exact old ID would hide a second binding.
  const gid = target ? target.gid : (reorderFixture ? '8700000[01]' : '870000[0-9]{2}')
  const pattern = '^gallery-list-' + page + '-[0-9]+' +
    (mode === ListMode.GRID ? '-grid-' + gid + '$' : ':' + gid + ':cover$')
  const nodes: Component[] = (await driver.findComponents(ON.id(pattern, MatchPattern.REG_EXP).inWindow(APP))) ?? []
  if (target) {
    requireIsolation()
    action = Action.Rebound
    check(nodes.length <= 1, 'unique binding')
  }
  const result: TrialBox[] = []
  for (const node of nodes) {
    const b = await node.getBounds()
    if (d && (b.left < 0 || b.right > d.x || b.top < d.y * 0.17 || b.bottom > d.y * 0.92 ||
      b.right <= b.left || b.bottom <= b.top)) continue
    const id = await node.getId()
    action = Action.Rebound
    check(new RegExp(pattern).test(id) && (!target || id === target.id), 'scope')
    const parts = id.split(mode === ListMode.GRID ? '-grid-' : ':')
    result.push({ id: id, scope: parts[0], gid: parts[1], top: b.top, bottom: b.bottom, x: Math.round((b.left + b.right) / 2),
      y: Math.round((b.top + b.bottom) / 2), width: b.right - b.left })
  }
  if (d) result.sort((a: TrialBox, b: TrialBox) => Math.abs(a.y - d.y / 2) - Math.abs(b.y - d.y / 2))
  return result
}

function minimum(mode: string): number {
  const value = connectListMode().overrideWidthFor(mode)
  return value > 0 ? value : mode === ListMode.GRID ? ThemeConstants.GALLERY_GRID_MIN_W :
    ThemeConstants.GALLERY_WATERFALL_MIN_W
}

function columns(width: number, minimumWidth: number): number {
  const gap = ThemeConstants.GALLERY_GRID_GAP
  return galleryWaterfallColumnCount(width, minimumWidth, gap, gap)
}

function cardColumns(card: TrialBox, width: number, density: number): number {
  // Invert FeedPlane's equal-width slots, including both outer gutters.
  const gap = density * ThemeConstants.GALLERY_GRID_GAP
  const count = Math.round((width - gap) / (card.width + gap))
  return count > 0 && Math.abs((width - gap) / count - gap - card.width) <= 2 ? count : 0
}

// Only two endpoint reads. Driver bounds are screen px; FrameNode positions
// are window vp and measured sizes are px. Never export a work or node id.
function endpoint(ui: UIContext, fav: boolean, box: TrialBox): number[] {
  const values = [box.x, box.top, box.bottom, box.width]
  const root = (fav ? 'gallery-list-layout-root-' : 'search-list-layout-root-') + box.scope
  for (const id of [root, box.scope + ':' + box.gid + ':item', box.id]) {
    const node = ui.getFrameNodeById(id)
    if (node) {
      const y = ui.vp2px(node.getPositionToWindow().y)
      const size = node.getMeasuredSize()
      values.push(y, y + size.height)
      if (id === box.id) values.push(size.width)
    } else {
      values.push(-1, -1)
      if (id === box.id) values.push(-1)
    }
  }
  values.push(ui.vp2px(connectLayoutSafeArea().bottomAvoidHeight))
  return values
}

async function gestures(driver: Driver, page: string, mode: string, entry: common.UIAbilityContext): Promise<void> {
  const fav = page === 'favorites'
  const tabIndex = fav ? 1 : 0
  const route = fav ? '' : 'Search'
  await foreground(driver, tabIndex, route)
  const ui = (await window.getLastWindow(entry)).getUIContext()
  const density = ui.vp2px(1)
  const reorder = connectGalleryListReorder()
  const d = await driver.getDisplaySize()
  const x = Math.round(d.x / 2)
  mark(50)
  check(await waitUntil(driver, async () => (await covers(driver, page, mode)).length >= 2, 5000), 'visible works')
  mark(51)
  const first = (await covers(driver, page, mode))[0]
  for (let i = 0; i < 3; i++) {
    await driver.swipe(x, Math.round(d.y * 0.73), x, Math.round(d.y * 0.34), 450)
  }
  mark(52)
  await driver.waitForIdle(300, 3000)
  const mid = await covers(driver, page, mode)
  check(mid.length >= 2 && !mid.some((b: TrialBox) => b.id === first.id), 'mid scroll')
  const vp = d.x / density
  let firstSpread = false
  let previous = 0
  let workId = ''
  for (let i = 0; i < 3; i++) {
    mark(60 + i * 4)
    await foreground(driver, tabIndex, route)
    action = Action.Mode
    check(connectListMode().mode === mode && reorder.heldItems === 0 && !reorder.feedCommit, 'active mode')
    const raw = connectListMode().overrideWidthFor(mode)
    const start = minimum(mode)
    const before = columns(vp, start)
    const visible = await covers(driver, page, mode)
    action = Action.Geometry
    check(visible.length >= 2 && visible.every((work: TrialBox) =>
      work.scope === mid[0].scope && cardColumns(work, d.x, density) === before), 'native columns')
    if (i === 0) firstSpread = before >= 3
    const outward = i === 1 ? !firstSpread : before >= 3
    // Prefer the interior column. Edge clamping must not move the gesture centre.
    visible.sort((a: TrialBox, b: TrialBox) =>
      Math.abs(a.x - x) + Math.abs(a.y - d.y / 2) - Math.abs(b.x - x) - Math.abs(b.y - d.y / 2))
    if (!i) workId = visible[0].gid
    const anchor = visible.filter((v: TrialBox) => v.gid === workId)
    action = Action.Missing
    check(anchor.length > 0, 'same work before reversal')
    action = Action.Rebound
    check(anchor.length === 1, 'unique anchor')
    const card = anchor[0]
    const large = Math.min(card.x - 60, d.x - 60 - card.x, Math.round(card.width * 0.18 * 3.4))
    const small = Math.max(60, Math.round(large / 3.4))
    const a = outward ? small : large
    const b = outward ? large : small
    const extreme = Math.min(ThemeConstants.GALLERY_COL_MIN_W_CEIL,
      Math.max(ThemeConstants.GALLERY_COL_MIN_W_FLOOR, start * b / a))
    action = Action.Travel
    check(large > small && card.x - large >= 60 && card.x + large <= d.x - 60 &&
      card.y > card.top && card.y < card.bottom && (outward ? columns(vp, extreme) < before :
      columns(vp, extreme) > before), 'reachable')
    const stable = await covers(driver, page, mode, card)
    action = Action.Unstable
    check(stable.length === 1 && stable[0].id === card.id && stable[0].x === card.x &&
      stable[0].y === card.y && stable[0].width === card.width && (!i || before === previous), 'stable')
    await foreground(driver, tabIndex, route)
    const origin = endpoint(ui, fav, card)
    let commits = 0
    let from = 0
    let to = 0
    let same = true
    reorder.feedCommit = (scope: string, oldCount: number, newCount: number): void => {
      commits++
      same = same && scope === card.scope
      from = oldCount
      to = newCount
    }
    try {
      mark(61 + i * 4)
      action = Action.Input
      check(i === 2 ? await seqPinchMidReverse(driver, card.x, card.y, d.x, a, b, 650) :
        await seqPinch(driver, card.x, card.y, d.x, a, b, 600), 'two pointers')
      mark(62 + i * 4)
      await waitUntil(driver, async () => {
        requireIsolation()
        return commits > 0 || connectListMode().mode !== mode
      }, 4000)
      await foreground(driver, tabIndex, route)
      const after = columns(vp, minimum(mode))
      const changed = connectListMode().overrideWidthFor(mode) !== raw
      structure = [before, after, from, to, commits, Number(outward), Number(changed), Number(same),
        Number(reorder.heldItems > 0)].map((n: number) => Math.min(n, 9)).join('')
      action = Action.Mode
      check(connectListMode().mode === mode, 'mode')
      action = Action.Rebound
      check(same, 'owner')
      action = changed ? Action.SameColumns : Action.NoWidth
      check(after !== before, 'column change')
      action = Action.WrongDirection
      check(outward ? after < before : after > before, 'direction')
      action = Action.Commit
      check(commits === 1 && from === before && to === after, 'active commit')
      action = Action.Release
      check(await waitUntil(driver, async () => {
        requireIsolation()
        return reorder.heldItems === 0
      }, 5000), 'released')
      previous = after
      // Re-query by synthetic work identity. A new scope is not continuity.
      let last = ''
      let mask = 0
      let samples = 0
      let finalBox: TrialBox | undefined = undefined
      const startMs = Date.now()
      const slot = i * 4
      const settled = await waitUntil(driver, async () => {
        requireIsolation()
        if (Date.now() - startMs >= 4000) return false
        landingStats[slot]++
        let hits: TrialBox[]
        try {
          hits = await covers(driver, page, mode, card, true)
        } finally {
          landingStats[slot + 3] = Math.max(0, Math.min(99999, Date.now() - startMs))
        }
        requireIsolation()
        action = Action.Missing
        if (!hits.length) {
          landingStats[slot + 2]++
          finalBox = undefined
          last = ''
          return false
        }
        const v = hits[0]
        action = Action.Landing
        const signature = [v.x, v.top, v.bottom, v.width].join(',')
        const repeat = signature === last
        last = signature
        finalBox = v
        samples++
        landingStats[slot + 1] = samples
        mask = (repeat ? 0 : 1) | (v.top >= d.y * 0.162 ? 0 : 2) | (v.bottom <= d.y * 0.971 ? 0 : 4) |
          (v.top <= card.y && v.bottom >= card.y ? 0 : 8) |
          (Math.abs((v.top + v.bottom) / 2 - card.y) <= 4 ? 0 : 16) |
          (cardColumns(v, d.x, density) === after ? 0 : 32) |
          ((outward ? v.width > card.width : v.width < card.width) ? 0 : 64)
        if (landingStats[slot + 3] > 4000) mask |= 128
        return mask === 0
      }, 4000)
      if (!settled && finalBox) {
        requireIsolation()
        landing = ' D49 ' + [mask, samples, d.y, density * 1000].concat(origin, endpoint(ui, fav, finalBox))
          .map((n: number): number => Number.isFinite(n) ? Math.max(-99999, Math.min(99999, Math.round(n))) : -1)
          .join(' ')
      }
      check(settled, 'anchor landing')
      await foreground(driver, tabIndex, route)
      action = Action.Commit
      check(same && commits === 1 && reorder.heldItems === 0 && connectListMode().mode === mode &&
        columns(vp, minimum(mode)) === after, 'single settled change')
      mark(63 + i * 4)
    } finally {
      reorder.feedCommit = undefined
    }
  }
}

// Keep raw values in this process only. The external runner separately
// compares database rows with their WAL and the entire entry preferences.
function persisted(store: preferences.Preferences): string {
  const keys: string[] = [StorageKeys.LIST_MODE, StorageKeys.GRID_COLUMN_WIDTH, StorageKeys.WATERFALL_COLUMN_WIDTH,
    StorageKeys.LIST_ITEM_FIXED_HEIGHT, StorageKeys.FAVORITES_FAVCAT, StorageKeys.FAVORITES_FAVCATS,
    StorageKeys.SEARCH_FILTER, StorageKeys.SEARCH_HISTORY, StorageKeys.SEARCH_HISTORY_TRANSLATE,
    StorageKeys.HOME_CUSTOM_PROFILES_SELECTED, StorageKeys.SYNC_LAST_RUN_AT, StorageKeys.SYNC_LAST_STATUS]
  return JSON.stringify(keys.map((key: string): string =>
    store.hasSync(key) ? JSON.stringify(store.getSync(key, '')) : 'absent'))
}

// Process-only tasks. No enqueue, files, URLs, real queue restore or batch actions.
function seedSelection(): void {
  const queue = connectDownloadQueue()
  check(!queue.galleryTasks.length && !queue.archiverTasks.length, 'fresh queue')
  for (let i = 0; i < 2; i++) {
    const gallery = new DownloadGalleryTask()
    gallery.gid = String(88000000 + i)
    gallery.title = 'Trial G' + i
    gallery.status = DownloadGalleryTaskStatus.PAUSED
    queue.galleryTasks.push(gallery)
    const archive = new DownloadArchiverTask()
    archive.tag = 'trial' + i
    archive.gid = String(89000000 + i)
    archive.title = 'Trial A' + i
    archive.status = DownloadGalleryTaskStatus.PAUSED
    queue.archiverTasks.push(archive)
  }
}

async function selection(driver: Driver, archive: boolean): Promise<void> {
  const view = connectDownloadView()
  const type = archive ? DownloadViewType.ARCHIVER : DownloadViewType.GALLERY
  const prefix = archive ? 'Trial A' : 'Trial G'
  const base = archive ? 55 : 50
  for (let step = 0; step < 4; step++) {
    mark(base + step)
    await driver.waitForIdle(250, 3000)
    await foreground(driver, 3, '')
    action = Action.Selected
    check(view.viewType === type && view.visibleCount === 2 && !view.batchBusy &&
      view.selectionMode === (step > 0) && view.selectedCount === [0, 1, 2, 1][step], 'selection source')
    if (step === 3) {
      action = Action.Back
      await driver.triggerKey(KeyCode.KEYCODE_BACK)
    } else {
      action = Action.Find
      const nodes = await driver.findComponents(ON.text(prefix + (step === 1 ? '1' : '0')).inWindow(APP))
      check(!!nodes && nodes.length === 1, 'unique task title')
      const b = await nodes[0].getBounds()
      const d = await driver.getDisplaySize()
      action = Action.Bounds
      check(b.left >= 0 && b.right <= d.x && b.top > 0 && b.bottom < d.y &&
        b.right > b.left && b.bottom > b.top && await nodes[0].isEnabled(), 'visible task')
      await foreground(driver, 3, '')
      action = Action.Click
      if (!step) await nodes[0].longClick()
      else await nodes[0].click()
    }
    action = Action.Selected
    check(await waitUntil(driver, async () => atPage(3) && view.viewType === type &&
      view.selectionMode === (step !== 3) && view.selectedCount === [1, 2, 1, 0][step] &&
      view.allSelected === (step === 1) && !view.batchBusy, 4000), 'selection result')
  }
}

async function selectionTrial(driver: Driver): Promise<void> {
  await tab(driver, 3, 0)
  await selection(driver, false)
  mark(54)
  await foreground(driver, 3, '')
  await clickLabel(driver, '归档')
  check(await waitUntil(driver, async () => connectDownloadView().viewType === DownloadViewType.ARCHIVER, 4000), 'archive')
  await selection(driver, true)
}

// A settled slot is a capture boundary only. Continuity needs the original frames.
async function reorderSlot(driver: Driver, fav: boolean, before?: TrialBox[]): Promise<TrialBox[]> {
  const page = fav ? 'favorites' : 'search'
  const d = await driver.getDisplaySize()
  let pair: TrialBox[] = []
  await driver.waitForIdle(250, 3000)
  await foreground(driver, fav ? 1 : 0, fav ? '' : 'Search')
  action = Action.Landing
  check(connectMotionSettings().layoutMotion !== 'off', 'motion required')
  check(await waitUntil(driver, async () => {
    const nodes = await covers(driver, page, ListMode.GRID, undefined, true)
    const visible = nodes.filter((v: TrialBox) => v.x > 0 && v.x < d.x && v.y > 0 && v.y < d.y)
    const first = visible.filter((v: TrialBox) => v.gid === '87000000')
    const second = visible.filter((v: TrialBox) => v.gid === '87000001')
    if (second.length !== 1 || first.length !== (before && !fav ? 0 : 1)) return false
    if (!before) {
      if (first[0].scope !== second[0].scope || first[0].x >= second[0].x) return false
      pair = [first[0], second[0]]
      return true
    }
    return second[0].id === before[1].id && Math.abs(second[0].x - before[0].x) <= 4 &&
      Math.abs(second[0].y - before[0].y) <= 4 && (!fav || (first[0].id === before[0].id &&
        Math.abs(first[0].x - before[1].x) <= 4 && Math.abs(first[0].y - before[1].y) <= 4))
  }, 4000), 'same work slot')
  await driver.waitForIdle(250, 3000)
  return pair
}

export default function galleryCatalogTrial(): void {
  const suite = abilityDelegatorRegistry.getArguments().parameters['-s class']
  if (suite !== 'GalleryDownloadSelectionTrial' && suite !== 'GalleryFavoriteSwapGridTrial' &&
    suite !== 'GallerySearchFilterGridTrial' && suite !== 'GalleryFavoriteGridTrial' && suite !== 'GalleryFavoriteWaterfallTrial' &&
    suite !== 'GallerySearchGridTrial' && suite !== 'GallerySearchWaterfallTrial') return
  try {
    path = abilityDelegatorRegistry.getAbilityDelegator().getAppContext().cacheDir + '/' + suite + '-c46.txt'
    if (fileIo.accessSync(path) || fileIo.accessSync(path + '.band')) throw new Error('existing trial result')
    mark(1)
    describe(suite, () => {
      afterAll(reportCounts)
      it('ordinaryRouteWithIsolatedCatalog', 0, async () => {
        await runCatalog(suite)
      })
      mark(2)
    })
  } catch (_) {
    throw new Error('catalog registration failed')
  }
}

// Mirror the pinch trial's bounded lookup without logging a path or exception.
async function productContext(delegator: abilityDelegatorRegistry.AbilityDelegator,
  driver: Driver): Promise<common.UIAbilityContext> {
  const deadline = Date.now() + 15000
  mark(14)
  for (;;) {
    requireIsolation()
    let entry: common.UIAbilityContext | undefined = undefined
    let reason = Probe.LookupError
    let problem: Error | undefined = undefined
    try {
      const ability: UIAbility = await delegator.getCurrentTopAbility()
      reason = Probe.NoAbility
      if (ability) {
        reason = Probe.ContextError
        entry = ability.context
        if (!entry) reason = Probe.NoContext
        else if (entry.abilityInfo?.name !== 'EntryAbility') reason = Probe.WrongName
        else if (!entry.preferencesDir?.includes('/haps/entry/')) reason = Probe.WrongPath
        else reason = Probe.Ready
      }
    } catch (error) {
      problem = error as Error
    }
    requireIsolation()
    lastProbe = reason
    if (reason === Probe.Ready && entry) {
      mark(15)
      return entry
    }
    observed |= 1 << reason
    if (Date.now() >= deadline) {
      if (problem) throw problem
      check(false, 'entry unavailable')
    }
    await driver.delayMs(120)
  }
}

async function runCatalog(suite: string): Promise<void> {
  let initial: string | undefined = undefined
  let store: preferences.Preferences | undefined = undefined
  let failed = 0
  let errorCode = 0
  let comparison = Comparison.NoBaseline
  try {
    mark(3)
    TestLayoutIsolation.enableCatalog(catalog)
    mark(4)
    SyncScheduler.suspendAutomaticSync()
    mark(5)
    const profile = new CustomProfile()
    profile.uuid = 'catalogtrial'
    profile.name = 'Trial'
    connectCustomProfiles().profiles = [profile]
    connectCustomProfiles().selectedUuid = profile.uuid
    const driver = Driver.create()
    const fav = suite.startsWith('GalleryFavorite')
    const mode = suite.endsWith('GridTrial') ? ListMode.GRID : ListMode.WATERFALL
    const delegator = abilityDelegatorRegistry.getAbilityDelegator()
    mark(6)
    // The external runner checks the full entry digest, lock and idle state before each invocation.
    check(abilityDelegatorRegistry.getArguments().parameters['-s catalogGuard'] === suite &&
      TestLayoutIsolation.isEnabled(), 'guarded launch')
    reorderFixture = suite === 'GalleryFavoriteSwapGridTrial' || suite === 'GallerySearchFilterGridTrial'
    const request = abilityDelegatorRegistry.getArguments().parameters['-s catalogBand']
    captureBand = request === suite && reorderFixture
    check(!request || captureBand, 'capture group')
    const diagnostic = abilityDelegatorRegistry.getArguments().parameters['-s catalogPose']
    diagnose = captureBand && suite === 'GalleryFavoriteSwapGridTrial' && diagnostic === suite
    check(!diagnostic || diagnose, 'diagnostic group')
    const download = suite === 'GalleryDownloadSelectionTrial'
    if (download) seedSelection()
    mark(11)
    await delegator.startAbility({ bundleName: 'com.erosteam.nexte', abilityName: 'EntryAbility' })
    const entry = await productContext(delegator, driver)
    mark(7)
    check(entry.preferencesDir.includes('/haps/entry/'), 'product preferences')
    mark(8)
    store = await preferences.getPreferences(entry, StorageKeys.STORE_SETTINGS)
    mark(9)
    check(store.getSync(StorageKeys.SECURITY_AUTO_LOCK_SEC, -1) === -1, 'app lock enabled')
    mark(10)
    initial = persisted(store)
    mark(12)
    check(await waitUntil(driver, async () => galleryReads > 0, 10000), 'same process catalog')
    mark(13)
    check(!connectNavStack().isSplitMode, 'portrait single pane required')
    if (download) {
      await selectionTrial(driver)
    } else {
      await displayMode(driver, mode)
      if (fav) await favorite(driver, entry)
      else await search(driver, entry)
      if (!reorderFixture) await gestures(driver, fav ? 'favorites' : 'search', mode, entry)
      if (!fav) {
        mark(80)
        await backFrom(driver, 0, 'Search')
      }
    }
    mark(81)
    check(TestLayoutIsolation.isEnabled(), 'isolation')
    if (captureBand) {
      if (!band) throw new Error('missing samples')
      band.save()
    }
  } catch (error) {
    failed = stage
    if (band) await band.end(false)
    const code = (error as BusinessError)?.code
    if (!assertion && typeof code === 'number' && Number.isInteger(code) && Math.abs(code) <= 2147483647) {
      errorCode = code
      if (code === 17000004) action = Action.Stale
    }
  } finally {
    if (initial !== undefined && store !== undefined) {
      try {
        comparison = initial === persisted(store) ? Comparison.Equal : Comparison.Changed
      } catch (_) {
        comparison = Comparison.Unreadable
      }
    }
    journal += ',90'
    if (!failed && comparison !== Comparison.Equal) failed = 90
    const result = failed ? (assertion ? TrialResult.Assertion : TrialResult.Exception) : TrialResult.Passed
    try {
      record(result, failed, comparison, errorCode)
    } catch (_) {
      throw new Error('catalog result unavailable')
    }
  }
  if (failed) throw new Error('catalog stage failed ' + failed)
}
