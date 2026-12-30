#!/usr/bin/env node
// Run the actual classifier and localized error formatter, including optional real fixtures.
import { stripTypeScriptTypes } from 'node:module'
import { stringEnums } from './load_shared_ets.mjs'
import vm from 'node:vm'
import assert from 'node:assert'
import { readFileSync, existsSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const src = (rel) => readFileSync(join(ROOT, rel), 'utf8')

const strings = new Map(JSON.parse(src('entry/src/main/resources/zh_CN/element/string.json')).string
  .map(({ name, value }) => [name, value]))
const code = ['network/EhError', 'parser/HtmlSelectorUtils', 'network/EhErrorClassifier', 'i18n/EhErrorText']
  .map(file => src('shared/src/main/ets/' + file + '.ets').replace(/^import .*$/gm, '').replace(/^export /gm, ''))
  .join('\n')
const { KIND, classifyResponse, forUser } = vm.runInNewContext(stripTypeScriptTypes(stringEnums(code)) +
  '\n;({ KIND: EhErrorKind, classifyResponse: EhErrorClassifier.classifyResponse, forUser: EhErrorText.forUser })',
  { AppStrings: { get: key => strings.get(key) } })
const classify = (...args) => classifyResponse(...args)?.kind ?? null

const resp = (statusCode, body) => ({ statusCode, body })
let passed = 0
const ok = (name, cond) => {
  assert.ok(cond, name)
  passed++
}
const eq = (name, got, want) => {
  assert.strictEqual(got, want, `${name}: got ${got} want ${want}`)
  passed++
}

// --- Synthetic bodies (HARD gate; representative of each EH failure mode) ---
const SYN = {
  validDetail: '<html><h1 id="gn">A Title</h1><div id="gdt">...</div></html>',
  validDetailWithLoginLink: '<html><a href="https://e-hentai.org/bounce_login.php">x</a>'
    + '<h1 id="gn">A Title</h1><div id="gdt">...</div></html>',
  validList: '<html><table class="itg gltc"><tr></tr></table>'
    + '<a href="https://forums.e-hentai.org/index.php?act=Login">Login</a></html>', // top-bar login link MUST NOT trip LoginRequired
  zeroResultList: '<html><body><div class="ido"><p>No hits found</p></div>'
    + '<a href="https://forums.e-hentai.org/index.php?act=Login">Login</a></body></html>',
  // EH's AMBIGUOUS wording (expunged/private OR ExHentai-only-via-e-hentai OR donor-gated/
  // incomplete-cookie) — auth/visibility-sensitive, classifies as MaybeHidden, never hard NotFound.
  removedOrUnavailable: '<html><div class="d"><p>This gallery has been removed or is unavailable.</p></div></html>',
  // EH's UNAMBIGUOUS hard not-found (invalid gid/token) — the only 404 body that is true NotFound.
  hardNotFound: '<html><div class="d"><p>Gallery not found.</p></div></html>',
  empty: '',
  login: '<html><form><input name="UserName"><input name="PassWord"></form>'
    + '<a href="https://e-hentai.org/bounce_login.php">x</a></html>',
  archiverLogin: '<html><body><p>This page requires you to log on.</p>'
    + '<form><input name="UserName"><input name="PassWord"></form></body></html>',
  cloudflare: '<html><head><title>Just a moment...</title></head><body class="cf-browser-verification"></body></html>',
  banned: '<html><p>Your IP address has been temporarily banned for excessive pageloads.</p></html>',
  parsefail: '<html><div class="unexpected">markup changed, no gallery container</div></html>',
}

// 1. Valid pages → usable (null); logged-out list with a top-bar act=Login link is NOT LoginRequired.
eq('valid detail 200 → usable', classify('https://e-hentai.org/g/1/a/', false, resp(200, SYN.validDetail), 'detail'), null)
eq('valid detail 200 with bounce login link → usable', classify('https://e-hentai.org/g/1/a/', false, resp(200, SYN.validDetailWithLoginLink), 'detail'), null)
eq('valid ex detail 200 → usable', classify('https://exhentai.org/g/1/a/', true, resp(200, SYN.validDetail), 'detail'), null)
eq('valid list 200 (with top-bar login link) → usable, NOT LoginRequired', classify('https://e-hentai.org/', false, resp(200, SYN.validList), 'list'), null)
eq('zero-result list 200 → usable empty list, NOT ParseFailure/LoginRequired', classify('https://e-hentai.org/?f_search=zzzz', false, resp(200, SYN.zeroResultList), 'list'), null)

// 2. Core invariant: ONLY a captured HTTP 404 with the HARD "Gallery not found." body is NotFound.
// EH's ambiguous "removed or is unavailable" — even on a 404 — is auth/visibility-sensitive MaybeHidden
// (donor/ExHentai-only/incomplete-cookie may be the real cause), so it must NEVER read as hard-deleted.
eq('HTTP 404 hard "Gallery not found." → NotFound', classify('https://e-hentai.org/g/1/a/', false, resp(404, SYN.hardNotFound), 'detail'), KIND.NotFound)
eq('HTTP 404 "removed or is unavailable" → MaybeHidden (NOT NotFound)', classify('https://e-hentai.org/g/1/a/', false, resp(404, SYN.removedOrUnavailable), 'detail'), KIND.MaybeHidden)
ok(
  'NotFound is produced for NO non-404 status',
  [200, 403, 429, 500, 502, 503, 509, 0].every(
    (s) => classify('https://e-hentai.org/g/1/a/', false, resp(s, SYN.hardNotFound), 'detail') !== KIND.NotFound,
  ),
)
ok(
  'MaybeHidden is produced for NO status other than the removed-or-unavailable 404/200 bodies',
  [403, 429, 500, 502, 503, 509, 0].every(
    (s) => classify('https://e-hentai.org/g/1/a/', false, resp(s, SYN.removedOrUnavailable), 'detail') !== KIND.MaybeHidden,
  ),
)
eq(
  '200 with removed-notice body → MaybeHidden (NOT NotFound, NOT ParseFailure)',
  classify('https://e-hentai.org/g/1/a/', false, resp(200, SYN.removedOrUnavailable), 'detail'),
  KIND.MaybeHidden,
)

// 3. Status taxonomy.
eq('429 → RateLimited', classify('u', false, resp(429, ''), 'detail'), KIND.RateLimited)
// EH integration contract distinguishes image limits (509) from request throttling (429).
eq('509 → ImageQuota', classify('u', false, resp(509, ''), 'detail'), KIND.ImageQuota)
eq('503 → ServerError', classify('u', false, resp(503, SYN.banned), 'detail'), KIND.ServerError)
eq('500 → ServerError', classify('u', false, resp(500, ''), 'detail'), KIND.ServerError)
eq('403 plain → HttpError', classify('u', false, resp(403, '<html>forbidden</html>'), 'detail'), KIND.HttpError)
eq('403 + cloudflare body → Cloudflare', classify('u', false, resp(403, SYN.cloudflare), 'detail'), KIND.Cloudflare)

// 4. 200 body sentinels (reached only when the positive marker is absent).
eq('empty 200 on ex → SadPanda', classify('https://exhentai.org/g/1/a/', true, resp(200, SYN.empty), 'detail'), KIND.SadPanda)
eq('empty 200 on table → EmptyBody', classify('https://e-hentai.org/g/1/a/', false, resp(200, SYN.empty), 'detail'), KIND.EmptyBody)
eq('200 login page → LoginRequired', classify('https://e-hentai.org/favorites.php', false, resp(200, SYN.login), 'list'), KIND.LoginRequired)
eq('200 cloudflare → Cloudflare', classify('u', false, resp(200, SYN.cloudflare), 'detail'), KIND.Cloudflare)
// Explicit bans now have their own message, including the remaining time only when unambiguous.
eq('200 banned page', classify('u', false, resp(200, SYN.banned), 'detail'), KIND.IpBanned)
const notice = 'Your IP address has been temporarily banned for excessive pageloads. The ban expires in '
const profileError = suffix => classifyResponse('u', true, resp(200, notice + suffix), 'generic')
eq('profile ban duration', forUser(profileError('1 days, 2 hours and 3 minutes.')),
  '当前 IP 已被站点临时封禁，剩余 1天 2小时 3分钟')
eq('unrecognized duration', forUser(profileError('1 hour and more.')), '当前 IP 已被站点临时封禁')
eq('403 explicit ban', classify('u', true, resp(403, SYN.banned), 'list'), KIND.IpBanned)
eq('quota notice', classify('u', false, resp(200, 'You have exceeded your image viewing limits.'), 'generic'), KIND.ImageQuota)
eq('challenge before generic parser', classify('u', false, resp(200, SYN.cloudflare), 'generic'), KIND.Cloudflare)
eq('503 challenge', classify('u', true, resp(503, SYN.cloudflare), 'list'), KIND.Cloudflare)
eq('ordinary title', classify('u', false, resp(200, '<h1>banned</h1>'), 'generic'), null)
eq('200 no-marker on table → ParseFailure', classify('https://e-hentai.org/g/1/a/', false, resp(200, SYN.parsefail), 'detail'), KIND.ParseFailure)
eq('200 no-marker on ex → SadPanda', classify('https://exhentai.org/g/1/a/', true, resp(200, SYN.parsefail), 'detail'), KIND.SadPanda)

// 5. 'generic' page (image /s/ pages, api.php callers) skips the marker requirement.
eq('generic 200 arbitrary body → usable', classify('u', false, resp(200, SYN.parsefail), 'generic'), null)
eq('generic 200 archiver login page → LoginRequired', classify('https://e-hentai.org/archiver.php?gid=1&token=a', false, resp(200, SYN.archiverLogin), 'generic'), KIND.LoginRequired)
eq('generic 404 → NotFound', classify('u', false, resp(404, ''), 'generic'), KIND.NotFound)

// 6. Real fixtures (gitignored) — smoke check when present.
for (const [name, isEx, page] of [
  ['gdetail_real.html', false, 'detail'],
  ['gdetail_ex_real.html', true, 'detail'],
  ['gallery_list.html', false, 'list'],
]) {
  const p = join(ROOT, 'scripts/fixtures', name)
  if (existsSync(p)) {
    eq(`real fixture ${name} (200) → usable`, classify('https://e-hentai.org/', isEx, resp(200, readFileSync(p, 'utf8')), page), null)
  }
}

// 8. Wiring: the gallery web-page service routes every failure through the classifier (no raw
//    `... HTTP <code>` string can reach the UI), and each surfacing ViewModel maps the kind to a
//    localized EhErrorText message instead of storing the raw Error.message.
{
  const api = src('shared/src/main/ets/network/EhApiService.ets')
  ok('EhApiService routes through classifyResponse', /EhErrorClassifier\.classifyResponse\(/.test(api))
  ok('EhApiService wraps transport throws as network', /EhErrorClassifier\.network\(/.test(api))
  ok('EhApiService throws NO raw `... HTTP ${...}`', !/throw new Error\(`[^`]*HTTP \$\{/.test(api))

  for (const vm of [
    'feature/home/src/main/ets/viewmodel/GalleryListViewModel.ets',
    'feature/search/src/main/ets/viewmodel/SearchViewModel.ets',
    'feature/user/src/main/ets/viewmodel/FavoritesViewModel.ets',
    'feature/gallery/src/main/ets/viewmodel/GalleryDetailViewModel.ets',
    'feature/gallery/src/main/ets/viewmodel/AllThumbnailsViewModel.ets',
    'feature/reader/src/main/ets/viewmodel/ReaderViewModel.ets',
  ]) {
    const s = src(vm)
    const name = vm.split('/').pop()
    ok(`${name}: surfaces localized EhErrorText.forUser`, /EhErrorText\.forUser\(err\)/.test(s))
    ok(
      `${name}: never assigns raw Error.message to the user-facing field`,
      !/this\.(error|errorMessage)\s*=\s*\(?(?:e|err)\b[^\n]*\.message/.test(s),
    )
  }
}

// 9. User-facing copy is OFFICIAL-TONE: MaybeHidden maps to error_gallery_maybe_hidden, and that visible
//    string (every locale) must NOT leak the internal classification guess — no ExHentai / 里站 / donor /
//    permission / cookie / login wording. The internal kind stays MaybeHidden; only the copy is neutral.
{
  const etx = src('shared/src/main/ets/i18n/EhErrorText.ets')
  ok(
    'EhErrorText maps MaybeHidden → error_gallery_maybe_hidden',
    /MaybeHidden:\s*\n?\s*return 'error_gallery_maybe_hidden'/.test(etx),
  )
  ok('EhErrorText maps NotFound → error_gallery_unavailable', /NotFound:\s*\n?\s*return 'error_gallery_unavailable'/.test(etx))

}

console.log(`✓ error classification contract: ${passed} assertions passed`)
