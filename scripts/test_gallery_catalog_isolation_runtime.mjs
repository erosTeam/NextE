import test from 'node:test'
import assert from 'node:assert/strict'
import vm from 'node:vm'
import { createRequire } from 'node:module'
import { readFileSync } from 'node:fs'

const ts = createRequire(import.meta.url)(process.env.TYPESCRIPT_PATH ??
  (process.env.DEVECO_STUDIO_APP ?? '/Applications/DevEco-Studio.app') + '/Contents/tools/hvigor/hvigor/node_modules/typescript')

// A fresh VM graph represents each process. Count effects at storage and
// transport boundaries, including delayed callbacks after a failed trial.
function processGraph() {
  const effects = [], history = {items:[]}, fav = {}, filter = {selectedCats:3}
  const store = {getSync:(_,fallback)=>fallback,putSync:k=>effects.push(k),flushSync:()=>{}}
  const deps = {
    '@kit.ArkData':{preferences:{getPreferences:async()=>{effects.push('open');return store}}},
    StorageKeys:{StorageKeys:{FAVORITES_FAVCAT:'category',SEARCH_FILTER:'filter'}},
    SearchHistoryState:{connectSearchHistory:()=>history},FavSelectionState:{connectFavSelection:()=>fav},
    SearchFilterState:{connectSearchFilter:()=>filter},
    SyncScheduler:{SyncScheduler:{requestAfterLocalWrite:()=>effects.push('sync')}},
    SearchHistoryRepository:{SearchHistoryRepository:new Proxy({},{get:()=>async()=>effects.push('rdb')})},
    DiagnosticLogger:{DiagnosticLogger:{warn:()=>effects.push('failure')}},
    EhCookieStore:{EhCookieStore:{getInstance:()=>{effects.push('identity');throw Error()}}},
    '@ohos/axios':{default:()=>effects.push('network')}
  }
  for(const path of ['settings/TestLayoutIsolation','settings/SubtabSelectionSettings','settings/SearchHistorySettings',
    'settings/SearchFilterSettings','settings/FavcatListSettings','network/EhApiService','network/EhHttpClient']){
    const source=readFileSync(new URL('../shared/src/main/ets/'+path+'.ets',import.meta.url),'utf8')
    const env={exports:{},setTimeout,clearTimeout,ObservedV2:v=>v,Trace:()=>{},require:id=>deps[id]??deps[id.split('/').pop()]??{}}
    vm.runInNewContext(ts.transpile(source,{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}),env)
    deps[path.split('/').pop()]=env.exports
  }
  return Object.assign({effects,history,fav},...Object.values(deps))
}

test('catalog actions and late flush stay in memory on error, next normal process persists',async()=>{
  const graph=processGraph()
  const {TestLayoutIsolation:gate,SearchHistorySettings:history,SearchFilterSettings:filter,
    SubtabSelectionSettings:tabs,EhHttpClient,EhApiService}=graph
  filter.persist({}) // already queued when the trial barrier goes up
  gate.enableCatalog((cat,order)=>{if(!cat) throw Error('fixture failed');return {cat,order}})
  assert.throws(()=>gate.enableCatalog(()=>{}),/fresh/)
  await history.restore({})
  await history.add({},'test')
  assert.equal(graph.history.items[0],'test')
  await tabs.setFavoritesFavcat({},'3',true)
  assert.equal(graph.fav.selectedFavcat,'3')
  await graph.FavcatListSettings.persist({},[])
  const api=EhApiService.getInstance()
  assert.deepEqual(await api.getFavoritesList({favcat:'3',order:'fs_p'}),{cat:'3',order:'fs_p'})
  await assert.rejects(api.getGalleryList({}),/fixture failed/)
  await assert.rejects(EhHttpClient.getInstance().getTextOnce('fixture?inline_set=fs_p'),/blocks EH/)
  await assert.rejects(EhHttpClient.getInstance().postJson('fixture',''),/blocks EH/)
  filter.persist({})
  await filter.flush({})
  await history.remove({},'test')
  await history.clear({})
  await history.migrateLegacyPreferences({})
  await new Promise(resolve=>setTimeout(resolve,300))
  assert.equal(gate.catalogEnabled(),true)
  assert.deepEqual(graph.effects,[])
  const normal=processGraph()
  assert.equal(normal.TestLayoutIsolation.isEnabled(),false)
  await normal.SubtabSelectionSettings.setFavoritesFavcat({},'3',true)
  await normal.SearchHistorySettings.add({},'test')
  await normal.SearchFilterSettings.flush({})
  assert.deepEqual(normal.effects,['open','category','rdb','sync','open','filter'])
})
