import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import vm from 'node:vm'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'

// Exercises the pure reorder plan shared by every gallery layout: a survivor that changed position
// moves by (old - new), an unchanged item is left alone, and a fresh id fades in only when there was
// a layout before. Run the coordinator too, with native transactions and timers under test control.
const require = createRequire(import.meta.url)
const studio = process.env.DEVECO_STUDIO_APP ?? '/Applications/DevEco-Studio.app'
const ts = require(process.env.TYPESCRIPT_PATH ?? path.join(studio, 'Contents/tools/hvigor/hvigor/node_modules/typescript'))
const root = fileURLToPath(new URL('../', import.meta.url))

function loadReorder(timers = []) {
  const stateSource = fs.readFileSync(path.resolve(root, 'shared/src/main/ets/state/MotionSettings.ets'), 'utf8')
  const reorderSource = fs.readFileSync(path.resolve(root, 'shared/src/main/ets/state/GalleryListReorderState.ets'), 'utf8')
  const store = { value: undefined }
  const arkui = {
    curves: { springMotion: (response, damping) => ({ response, damping }) },
    AppStorageV2: { connect: (_type, _key, create) => {
      if (store.value === undefined) store.value = create()
      return store.value
    } },
  }
  const globals = { ObservedV2: value => value, Trace() {}, AttributeModifier: class {}, CommonAttribute: class {} }
  const motionCtx = { exports: {}, require: (name) => {
    if (name === '@kit.ArkUI') return arkui
    throw new Error(`Unexpected module ${name}`)
  } }
  vm.runInNewContext(ts.transpileModule(stateSource, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020, experimentalDecorators: true,
  } }).outputText, { ...globals, ...motionCtx })
  const motion = motionCtx.exports
  const reorderCtx = { setTimeout: fn => timers.push(fn), exports: {}, require: (name) => {
    if (name === '@kit.ArkUI') return arkui
    if (name === './MotionSettings') return motion
    throw new Error(`Unexpected module ${name}`)
  } }
  vm.runInNewContext(ts.transpileModule(reorderSource, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020, experimentalDecorators: true,
  } }).outputText, { ...globals, ...reorderCtx })
  return { ...reorderCtx.exports, settings: motion.connectMotionSettings() }
}

const { planReorder } = loadReorder()
const rect = (x, y) => ({ x, y })

test('r20 grid keeps the scale pivot through rest and a replacement releases dropped work', () => {
  const state = new (loadReorder().GalleryListReorderState)()
  const pose = (x, y, sx = 1, sy = 1) => ({ x, y, sx, sy, alpha: 1 })
  const id = 'scope:4417807'
  const image = state.imageModifierFor(id, 8)
  const node = { translate() {}, opacity() {}, borderRadius() {}, scale(value) { this.last = value } }
  // The fitted image in the recording changes from 607x342 to 397x224.
  // Dropping the pivot at spring dispatch shifts that image by (-105, -59) px.
  const step = { id, item: pose(0, -149), parts: new Map([
    ['image', pose(0, 0, 607 / 397, 866 / 568)], ['edge', pose(210, 298)],
  ]) }
  state.beginMotionPlan({ steps: new Map([[id, step]]) })
  image.applyNormalAttribute(node)
  const start = node.last
  node.last = undefined
  state.applyMotionPart(id, 'image', pose(0, 0))
  image.applyNormalAttribute(node)
  assert.equal(node.last.x, 1)
  assert.equal(node.last.centerX, start.centerX)
  assert.equal(node.last.centerY, start.centerY)
  assert.equal(Number.parseFloat(start.centerX), 0)
  assert.equal(Number.parseFloat(start.centerY), 0)
  assert.equal(state.edgeOffset(id, false), 210)
  state.beginMotionPlan({ steps: new Map() })
  assert.equal(state.edgeOffset(id, false), 0)
  assert.equal(state.movingCover(id), false)
})

test('a survivor that moved is planned with the delta from its old position', () => {
  const before = new Map([['a', rect(0, 0)], ['b', rect(0, 100)]])
  const after = new Map([['a', rect(0, 40)], ['b', rect(0, 100)]])
  const plan = planReorder(before, after)
  assert.equal(plan.moving.size, 1)
  assert.equal(plan.moving.get('a').y, -40)
  assert.equal(plan.moving.get('a').x, 0)
  assert.equal(plan.entering.length, 0)
})

test('an item whose position did not change is not animated', () => {
  const before = new Map([['a', rect(10, 20)]])
  const after = new Map([['a', rect(10, 20)]])
  const plan = planReorder(before, after)
  assert.equal(plan.moving.size, 0)
  assert.equal(plan.entering.length, 0)
})

test('a fresh id fades in at its landing spot, but a first page does not fade the whole screen', () => {
  const before = new Map([['a', rect(0, 0)]])
  const after = new Map([['a', rect(0, 0)], ['c', rect(0, 200)]])
  const plan = planReorder(before, after)
  assert.equal(plan.entering.length, 1)
  assert.equal(plan.entering[0], 'c')
  assert.equal(plan.moving.size, 0)

  // First page: no previous layout to move from, so nothing is flagged as entering.
  const firstPage = planReorder(new Map(), new Map([['a', rect(0, 0)], ['b', rect(0, 100)]]))
  assert.equal(firstPage.entering.length, 0)
  assert.equal(firstPage.moving.size, 0)
})

test('horizontal and vertical deltas both move, sub-vp noise is ignored', () => {
  const before = new Map([['a', rect(0, 0)], ['b', rect(0, 0)]])
  const after = new Map([['a', rect(120, 0)], ['b', rect(0, 0.1)]])
  const plan = planReorder(before, after)
  assert.equal(plan.moving.size, 1)
  assert.equal(plan.moving.get('a').x, -120)
  assert.equal(plan.moving.get('a').y, 0)
})

test('real feed clip changes four edges without a scale transform and restores its size', () => {
  const state = new (loadReorder().GalleryListReorderState)()
  const id = 'scope:4417807'
  const clip = state.feedImageModifierFor(id)
  const item = state.modifierFor(id, true)
  const hit = { translate(){}, opacity(){}, responseRegion(r){ this.region=r } }
  const node = { position(v) { this.origin=v }, width(v){ this.w=parseFloat(v) },
    height(v){this.h=parseFloat(v)}, opacity(){} }
  const pose = {x:0,y:0,sx:607/397,sy:342/568,alpha:1}
  state.beginMotionPlan({ steps: new Map([[id, {id, item:pose, parts:new Map([['image',pose]])}]]) })
  item.applyNormalAttribute(hit)
  assert.ok(Math.abs(parseFloat(hit.region.width) * 397 / 100 - 607) < 1e-6)
  assert.ok(Math.abs(parseFloat(hit.region.height) * 568 / 100 - 342) < 1e-6)
  clip.applyNormalAttribute(node)
  assert.equal(node.origin.x,0)
  assert.equal(node.origin.y,0)
  assert.ok(Math.abs(node.w * 397 / 100 - 607) < 1e-6)
  assert.ok(Math.abs(node.h * 568 / 100 - 342) < 1e-6)
  assert.ok(Math.abs(state.feedRatio(id,397/568) - 607/342) < 1e-6)
  state.finishMotionPlan()
  item.applyNormalAttribute(hit)
  assert.equal(hit.region.width,'100%')
  assert.equal(hit.region.height,'100%')
  assert.equal(state.feedImageModifierFor(id),clip)
  clip.applyNormalAttribute(node)
  assert.equal(node.w,100)
  assert.equal(node.h,100)
})

function batch(ids, dy) {
  return new Map(ids.flatMap(id => ['', ':cover', ':image', ':title'].map(part =>
    [String(id) + part, { x: 0, y: 500 + (id - 35) * 100 + dy, width: 80, height: 90 }])))
}

test('middle of feed ranks visible works together, with a single fade for the new work', () => {
  const { GalleryListReorderState } = loadReorder()
  const state = new GalleryListReorderState()
  const starts = []
  const ui = { animateTo({ delay }, apply) {
    const entering = state.poses.get('36')
    const before = entering.alpha
    apply()
    starts.push([delay, before, entering.alpha])
  } }
  const order = key => Number(key) || 0
  state.apply(ui, batch([31,35,37], 0), batch([31,35,36,37], 10), order,
    { x: 0, y: 500, width: 360, height: 320 })
  assert.deepEqual(starts, [[0,0,0], [22,0,1], [44,1,1]])
  assert.equal(state.poses.has('36:image'), false)
  assert.equal(state.poses.get('35:image').y, 0)
})

test('empty, overlapping and disabled publications do not orphan or prematurely release poses', () => {
  const timers = []
  const { GalleryListReorderState, settings } = loadReorder(timers)
  const state = new GalleryListReorderState()
  const run = (ids, dy) => state.apply({ animateTo: (_, apply) => apply() }, batch(ids, 0), batch(ids, dy), Number)
  run([35,36], 10)
  run([36,37], 20)
  run([36,37], 0)
  timers.shift()()
  assert.equal(state.poses.get('35:cover').active, false)
  assert.equal(state.poses.get('36:cover').active, true)
  timers.shift()()
  assert.ok([...state.poses.values()].every(p => !p.active))
  run([35], 20)
  state.clear()
  settings.layoutMotion = 'off'
  run([35], 10)
  assert.equal(state.poses.get('35').active, false)
  assert.equal(timers.length, 1)
  settings.layoutMotion = 'staggered'
  run([35], 30)
  timers.shift()()
  assert.equal(state.poses.get('35').active, true)
  timers.shift()()
  assert.equal(state.poses.get('35').active, false)
})
