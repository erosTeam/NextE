import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import vm from 'node:vm'
import { createRequire } from 'node:module'
import { fileURLToPath } from 'node:url'

const require = createRequire(import.meta.url)
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript')
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const sourcePath = path.join(root, 'feature/reader/src/main/ets/lab/NextEReaderCropSource.ets')
const source = fs.readFileSync(sourcePath, 'utf8')
const calls = []
const context = { exports: {}, require: name => {
  if (name === 'shared') return {
    DiagnosticLogger: { info() {} },
    ReaderPageCropService: { async detectFile(filePath, strength) {
    calls.push({ filePath, strength })
    return { left: .1, top: .2, right: .3, bottom: .4 }
  } } }
  if (name === '@reader-kit/core') return { ReaderImageCropBounds: class {
    constructor(left, top, right, bottom) { Object.assign(this, { left, top, right, bottom }) }
  } }
  return {}
} }
vm.runInNewContext(ts.transpileModule(source, { compilerOptions: {
  module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020,
} }).outputText, context)

let strength = 'strong'
const content = fs.readFileSync(path.join(root, 'third_party/reader-kit/reader-core/src/main/ets/ReaderContent.ets'), 'utf8')
const core = {}
vm.runInNewContext(ts.transpileModule(content, { compilerOptions: {
  module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020,
} }).outputText, { exports: core })
const policy = new context.exports.NextEReaderCropPolicy()
policy.strength = () => strength
const readerPage = new core.ReaderPage(new core.ReaderUnitKey('test', 'gallery', 'unit'), 'page', 0)
const crop = new context.exports.NextEReaderCropSource('/cache/page.webp', 'reader-test', policy, readerPage)
assert.deepEqual({ ...(await crop.read()) }, { left: .1, top: .2, right: .3, bottom: .4 })
strength = 'conservative'
await crop.read()
assert.equal(calls.length, 2)
assert.equal(calls[0].strength, 'strong')
assert.equal(calls[1].strength, 'conservative')
assert.equal(calls[0].filePath, '/cache/page.webp')

const page = fs.readFileSync(path.join(root,
  'feature/reader/src/main/ets/lab/NextEReaderLabPage.ets'), 'utf8')
const modeSource = fs.readFileSync(path.join(root, 'shared/src/main/ets/state/ReadModeState.ets'), 'utf8')
const modeContext = { exports: {}, require: () => ({}), ObservedV2: value => value, Trace() {} }
vm.runInNewContext(ts.transpileModule(modeSource, { compilerOptions: {
  module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020, experimentalDecorators: true,
} }).outputText, modeContext)
const { ReadMode, isContinuousReadMode } = modeContext.exports
const pageTree = ts.createSourceFile('reader.ts', page.replace(/\bstruct /g, 'class '), ts.ScriptTarget.Latest, true)
const pageClass = pageTree.statements.find(node => ts.isClassDeclaration(node) && node.name?.text === 'NextEReaderLabPage')
const policySource = fs.readFileSync(path.join(root,
  'third_party/reader-kit/reader-ui/src/main/ets/ReaderCropPolicy.ets'), 'utf8')
const methods = ['cropStrength', 'initialCropBorders', 'manualCropMode', 'currentCropPolicy']
  .map(name => pageClass.members.find(member => member.name?.text === name).getText(pageTree))
const strengthContext = { exports: {}, isContinuousReadMode, ReadMode }
vm.runInNewContext(ts.transpileModule(`${policySource}\nexport class Reader { ${methods.join('\n')} }`, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
}).outputText, strengthContext)
const reader = new strengthContext.exports.Reader()
reader.request = { preferencesReadWrite: true }
reader.manualCropRevision = 0
reader.readMode = { cropBordersPaged: true, cropBordersContinuous: true,
  cropStrengthContinuous: 'strong', cropStrengthPaged: 'conservative' }
// The two horizontal continuous choices share the established continuous crop settings.
for (const mode of [ReadMode.VERTICAL, ReadMode.HORIZONTAL_CONTINUOUS_LTR, ReadMode.HORIZONTAL_CONTINUOUS_RTL]) {
  reader.readMode.mode = mode
  assert.equal(reader.cropStrength(), 'strong')
}
reader.readMode.mode = ReadMode.LTR
assert.equal(reader.cropStrength(), 'conservative')

// Changing strength alone must refresh a retained page even when its mode does not change.
for (const [mode, setting] of [[ReadMode.LTR, 'cropStrengthPaged'], [ReadMode.VERTICAL, 'cropStrengthContinuous']]) {
  reader.readMode.mode = mode
  const before = reader.currentCropPolicy().sourceRevision
  reader.readMode[setting] = 'standard'
  assert.notEqual(reader.currentCropPolicy().sourceRevision, before, setting)
}

// Exercise the actual host wiring for local, enhanced and translated assets, including manual overrides.
await import('./test_reader_runtime_preferences.mjs')

// Execute the shared owner rather than retaining a second host copy of its regression cases.
const { execFileSync } = await import('node:child_process')
execFileSync(process.execPath, ['--test', path.join(root,
  'third_party/reader-kit/tests/reader-file-crop-service.test.cjs')], { stdio: 'inherit' })

console.log('NextE shared-reader crop strength bridge passed')
