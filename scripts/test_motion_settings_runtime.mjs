import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import vm from 'node:vm'
import { fileURLToPath } from 'node:url'
import { createRequire } from 'node:module'

// Exercises the pure motion math shared by every list surface: Koma's three speed profiles, the
// separate duration/delay scaling (delay uses staggerFactor only), the rank-10 stagger cap, the
// total entrance window, and the off/synchronized/staggered delay rule. No DOM/ArkUI runtime is
// needed beyond a stubbed AppStorageV2; the values here are the ones the real component reads.
const require = createRequire(import.meta.url)
const studio = process.env.DEVECO_STUDIO_APP ?? '/Applications/DevEco-Studio.app'
const ts = require(process.env.TYPESCRIPT_PATH ?? path.join(studio, 'Contents/tools/hvigor/hvigor/node_modules/typescript'))
const root = fileURLToPath(new URL('../', import.meta.url))

function loadMotion() {
  const filename = path.resolve(root, 'shared/src/main/ets/state/MotionSettings.ets')
  const source = fs.readFileSync(filename, 'utf8')
  const store = { value: undefined }
  const ctx = {
    exports: {},
    ObservedV2: value => value,
    Trace() {},
    require: (name) => {
      if (name === '@kit.ArkUI') {
        return {
          curves: { springMotion: (response, damping) => ({ response, damping }) },
          AppStorageV2: { connect: (_type, _key, create) => {
            if (store.value === undefined) store.value = create()
            return store.value
          } },
        }
      }
      throw new Error(`Unexpected module ${name}`)
    },
  }
  vm.runInNewContext(
    ts.transpileModule(source, { compilerOptions: {
      module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020, experimentalDecorators: true,
    } }).outputText,
    ctx,
    { filename },
  )
  return { exports: ctx.exports, state: store }
}

const { exports: motion, state: store } = loadMotion()
// Seed the reactive holder the same way the app does on first read.
motion.connectMotionSettings()

test('Koma speed profiles: duration scales by durationFactor, delay only by staggerFactor', () => {
  const settings = store.value
  const factors = { elegant: [1.28, 1.18], balanced: [1, 1], fast: [0.72, 0.68] }
  for (const [speed, [durationFactor, staggerFactor]] of Object.entries(factors)) {
    settings.speed = speed
    const profile = motion.appMotion()
    assert.equal(profile.duration(1000), Math.round(1000 * durationFactor), `${speed} duration`)
    assert.equal(profile.delay(1000), Math.round(1000 * staggerFactor), `${speed} delay`)
    const both = Math.round(1000 * durationFactor * staggerFactor)
    if (both !== Math.round(1000 * staggerFactor)) {
      // delay must not inherit durationFactor (only distinguishable when durationFactor != 1).
      assert.notEqual(profile.delay(1000), both, `${speed} delay must not multiply durationFactor`)
    }
  }
  settings.speed = 'balanced'
  assert.equal(motion.appMotion().duration(1000), 1000)
})

test('stagger step is Koma rank*22ms and clamps at rank 10', () => {
  const settings = store.value
  settings.speed = motion.AnimationSpeed.BALANCED
  settings.layoutMotion = 'staggered'
  assert.equal(motion.MotionPolicy.delayFor(0), 0)
  assert.equal(motion.MotionPolicy.delayFor(3), 66)
  const capped = motion.MotionPolicy.delayFor(10)
  assert.equal(capped, 220)
  assert.equal(motion.MotionPolicy.delayFor(40), capped, 'rank beyond 10 clamps to the same delay')
  assert.equal(motion.MOTION_STAGGER_STEP_MS, 22)
  assert.equal(motion.MOTION_STAGGER_MAX_RANK, 10)
})

test('reorder protection window = duration(900) + last staggered delay (Koma beginAppMotion shape)', () => {
  const settings = store.value
  settings.speed = motion.AnimationSpeed.BALANCED
  settings.layoutMotion = 'staggered'
  // Corrected semantics: the window's base is Koma's reorder duration(900), not an entrance 300.
  // In Koma LibraryGridMotion.play() beginAppMotion gets profile.duration(900) + profile.delay(last*22).
  const last = 10
  assert.equal(motion.MotionPolicy.totalWindowMs(11), 900 + last * 22)
  assert.equal(motion.MotionPolicy.totalWindowMs(1), 900)
  assert.equal(motion.MotionPolicy.duration(), 900)
  settings.layoutMotion = 'synchronized'
  assert.equal(motion.MotionPolicy.totalWindowMs(11), 900)
})

test('synchronized starts together and off removes animation', () => {
  const settings = store.value
  settings.speed = motion.AnimationSpeed.BALANCED
  settings.layoutMotion = 'synchronized'
  assert.equal(motion.MotionPolicy.delayFor(5), 0, 'synchronized has no stagger delay')
  assert.equal(motion.MotionPolicy.animated(), true)
  settings.layoutMotion = 'off'
  assert.equal(motion.MotionPolicy.animated(), false, 'off removes the entrance animation')
})

test('normalization keeps existing choices and falls back on unknown values', () => {
  assert.equal(motion.normalizedLayoutMotion('synchronized'), 'synchronized')
  assert.equal(motion.normalizedLayoutMotion('off'), 'off')
  assert.equal(motion.normalizedLayoutMotion('bogus'), 'staggered')
  assert.equal(motion.normalizedAnimationSpeed('fast'), 'fast')
  assert.equal(motion.normalizedAnimationSpeed('nope'), 'balanced')
})
