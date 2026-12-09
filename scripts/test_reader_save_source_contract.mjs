#!/usr/bin/env node
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'

const root = process.cwd()
const read = (relative) => fs.readFileSync(path.join(root, relative), 'utf8')

const sharedSave = read('third_party/reader-kit/reader-core/src/main/ets/ReaderImageSave.ets')
assert.match(sharedSave, /snapshot\.phase !== 'ready' \|\| snapshot\.kind !== 'original' \|\| unit === null/)
assert.match(sharedSave, /asset\.kind !== 'original' \|\| asset\.phase !== 'displayed' \|\| asset\.saveUri\.length === 0/)
assert.match(sharedSave, /new ReaderImageSaveItem\(index, page\.key, frame\.slotId, asset\.assetRequestId, asset\.saveUri\)/)

const adapter = read('feature/reader/src/main/ets/lab/NextEReaderLabAdapter.ets')
assert.match(adapter, /asset\.saveUri = this\.url/)

const enhanced = read('feature/reader/src/main/ets/lab/NextEReaderSuperResolutionProvider.ets')
const translated = read('feature/reader/src/main/ets/lab/NextEReaderTranslationProvider.ets')
assert.match(enhanced, /new ReaderAsset\(`file:\/\/\$\{this\.path\}`/)
assert.match(translated, /new ReaderAsset\(`file:\/\/\$\{this\.path\}`/)
assert.match(enhanced, /asset\.saveUri = this\.saveUri/)
assert.match(translated, /asset\.saveUri = this\.saveUri/)
assert.match(enhanced, /saveUriForPage\(page\)/)
assert.match(translated, /saveUriForPage\(page\)/)

const host = read('feature/reader/src/main/ets/lab/NextEReaderLabPage.ets')
assert.match(host, /new ReaderSystemImageSaveHost\(context, async \(uri: string, path: string\): Promise<void> => \{\s*await adapter\.saveImageFile\(this\.request\.work, uri, path\)/)

console.log('PASS NextE reader saves the displayed page source and retains displayed-frame cancellation')
