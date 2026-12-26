import assert from 'node:assert/strict'
import test from 'node:test'
import { readFileSync } from 'node:fs'
import vm from 'node:vm'
import { createRequire } from 'node:module'

const ts = createRequire(import.meta.url)(process.env.TYPESCRIPT_PATH ??
  (process.env.DEVECO_STUDIO_APP ?? '/Applications/DevEco-Studio.app') + '/Contents/tools/hvigor/hvigor/node_modules/typescript')

// Run the production non-DSL methods. ArkUI's frame clock and viewport are
// modeled separately from the cells, so a wrong content offset fails at t=0.
function module(name, deps = {}, end, globals = {}) {
  let src = readFileSync(new URL('../shared/src/main/ets/' + name + '.ets', import.meta.url), 'utf8')
  if (end) src = src.slice(0, src.indexOf(end))
  if (name.endsWith('Canvas')) src += '\n}'
  if (end==='  onPlaceChildren(') src=src.replace('struct FeedCaption','export class FeedCaption').replace('@BuilderParam','')+'\n}'
  src = src.replace('export struct GalleryFeedCanvas','export class GalleryFeedCanvas')
    .replace(/@(ComponentV2|Computed|Local|Require|Param|Event|Trace|ObservedV2|Monitor\([^)]*\))/g,'')
  const env = { Color:{Transparent:0}, Curve:{EaseOut:2}, TextAlign:{Start:'start',End:'end',Center:'center'},exports:{}, setTimeout:deps.setTimeout, DataOperationType:{RELOAD:0,ADD:1,DELETE:2,CHANGE:3}, wrapBuilder:f=>f, detachedListCaption:()=>'list', detachedWaterfallCaption:()=>'waterfall', require:id=>deps[id.split('/').pop()]??{}, $r:x=>x, EffectEdge:{START:1,END:2} }
  vm.runInNewContext(ts.transpile(src,{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}),Object.assign(env,globals))
  return env.exports
}
const ThemeConstants = module('theme/ThemeConstants')
const ListModeState = module('state/ListModeState')
const base = {ThemeConstants,ListModeState}
const GalleryColumns = module('utils/GalleryColumns',base)
const GalleryFeedPlane = module('state/GalleryFeedPlane',{...base,GalleryColumns})
class MockAttributeUpdater {
  constructor(){this.attribute=undefined}
  initializeModifier(){}
  applyNormalAttribute(){}
}
class MockRectShape {
  constructor(opts){this.opts=opts;this.r=0}
  radius(r){this.r=r;return this}
}
const mockArkUi={
  BuilderNode:null,
  AttributeUpdater:MockAttributeUpdater,
  RectShape:MockRectShape,
  ColorMetrics:{resourceColor:c=>c==='#ffffff'?{red:255,green:255,blue:255,alpha:255}:{red:240,green:240,blue:240,alpha:255}},
  FrameCallback:class {},
  UIUtils:{applySync:f=>f(),flushUIUpdates(){}},
}
const GalleryFeedMotionRig = module('components/GalleryFeedMotionRig',{
  ...base,
  GalleryFeedPlane,
  GalleryCategoryCornerBadge:{CATEGORY_BADGE_TEXT_ANGLE:45},
  '@kit.ArkUI':mockArkUi,
})
// Detached native measurement is the boundary of this host test. Only
// build, measure, read and dispose are supported, never mount or layout.
class CaptionNode {
  constructor(ui){this.ui=ui}
  build(builder,input){this.input={...input,mode:builder()}}
  getFrameNode(){return this}
  measure(bounds){this.size=this.ui.natural(this.input,bounds)}
  getMeasuredSize(){return this.size}
  dispose(){this.ui.release()}
}
mockArkUi.BuilderNode = CaptionNode
const GalleryFeedCard = module('components/GalleryFeedCard',{...base,GalleryFeedPlane,GalleryFeedMotionRig,'@kit.ArkUI':mockArkUi},'@ComponentV2')
const close = (a,b) => assert.ok(Math.abs(a-b)<1e-6,a+' vs '+b)
function fixture(mode='grid',measureTitleRuns=GalleryFeedCard.measureTitleRuns) {
  const list = new ListModeState.ListModeState()
  const feed = new GalleryFeedCard.GalleryFeedLayout()
  const q=[], runtime={animated:true, y:0, held:0}
  const deps={...base,GalleryFeedPlane,GalleryColumns,GalleryFeedCard:{...GalleryFeedCard,measureTitleRuns},GalleryFeedMotionRig,
    EhConstants:{categoryColor:()=>'#336699',EhConstants:{categoryColor:()=>'#336699'}},
    NavStackHolder:{connectNavStack:()=>({isPrimaryPaneGallerySelected:()=>false})},
    "@kit.BasicServicesKit":{systemDateTime:{TimeType:{ACTIVE:1},getUptime:()=>clock*1e6}},
    ListModeState:{...ListModeState,connectListMode:()=>list},
    GalleryListReorderState:{connectGalleryListReorder:()=>({
      hold:n=>{runtime.held=n;runtime.holds=(runtime.holds??0)+1},releaseHold:()=>runtime.held=0})},
    GalleryWaterfallCard:{WATERFALL_TAG_STRIP_HEIGHT:48},
    LayoutSafeAreaState:{LayoutSafeAreaBridge:{publishGalleryContentWidth:()=>{}},connectLayoutSafeArea:()=>({topAvoidHeight:35,bottomAvoidHeight:18,keyboardHeight:0})},
    MotionSettings:{MotionPolicy:{curve:()=>1,animated:()=>runtime.animated,delayFor:i=>Math.min(i,10)*22},
      appMotion:()=>({response:.5,damping:.84,duration:x=>x})},
    '@kit.ArkUI':mockArkUi}
  const {GalleryFeedCanvas} = module('components/GalleryFeedCanvas',deps,'  build()',{ScrollState:{Idle:0}})
  const c = new GalleryFeedCanvas()
  c.feed=feed
  c.active=true
  runtime.natural=()=>({width:0,height:0})
  runtime.disposed=0
  c.getUIContext=()=>({natural:runtime.natural,release:()=>runtime.disposed++,vp2px:n=>n*3.5,animateTo:(_,apply)=>apply(),postFrameCallback:f=>q.push(f),px2vp:n=>n/3.5,
    getMeasureUtils:()=>({measureTextSize:o=>({width:o.textContent?o.textContent.length*18:24,height:o.maxLines?114:48})}),
    getPromptAction:()=>({showToast(){}})})
  c.scroller={scrollTo:o=>runtime.y=o.yOffset,currentOffset:()=>({yOffset:runtime.y})}
  feed.mode=mode
  list.setWidthFor(mode,110)
  const works=Array.from({length:400},(_,i)=>({gid:String(i),imgWidth:400,imgHeight:300+i%4*70,
    title:()=>String(i),simpleTags:[1],favNote:''}))
  works[100].gid='4417407'
  works[103].gid='4417125'
  works[101].gid='4419176'
  feed.replace(works)
  c.aboutToAppear()
  c.layout.mainWindowWidthPx=1276
  c.layout.mainWindowHeightPx=2848
  c.surfaceSized(1276/3.5,2848/3.5)
  assert.equal(c.moving,false)
  const box=c.plane.boxes.get('4417407')
  runtime.y=box.y+box.coverHeight/2-1587/3.5
  c.scroll(0)
  let clock=1000
  const step=(age=0)=>{clock+=16;for(const cb of q.splice(0))cb.onFrame((clock-age)*1e6)}
  const settle=()=>{for(let i=0;q.length&&i<100;i++) step();assert.equal(q.length,0);assert.equal(runtime.held,0)}
  const cell=id=>c.cells.find(row=>row.id===id)
  const snap=id=>{const b=c.livePose(id)??cell(id).box;return [b.x,b.y-runtime.y,b.coverWidth,b.coverHeight]}
  return {c,feed,list,cell,snap,step,settle,runtime,queue:q}
}

// The renderer owns the in-between frames. 201 showed that waiting for
// area change, or starting a second JS spring, misses the rotation itself.
test('the same visible work is ready in the window transaction before the surface callback',()=>{
  for(const mode of ['grid','waterfall','waterfallCompact','coverWall','simpleList','list']){
    const {c,cell,settle,runtime}=fixture(mode)
    settle()
    const {id,fraction}=c.center()
    const row=cell(id)
    const pose=()=>{
      const b=c.current().get(id)
      return [b.x,b.y+b.insetY+b.coverHeight*fraction-c.scrollY,b.width,b.height]
    }
    const portrait=pose(), w=c.viewportWidth,h=c.viewportHeight
    const context=c.getUIContext()
    let transactions=0
    c.getUIContext=()=>({...context,animateTo:(_,apply)=>{transactions++;apply()}})
    const turn=(width,height)=>{
      c.layout.mainWindowWidthPx=Math.round(width*3.5)
      c.layout.mainWindowHeightPx=Math.round(height*3.5)
      c.windowResized()
      close(c.viewportWidth,width)
      close(c.viewportHeight,height)
      assert.equal(cell(id),row)
      assert.equal(c.moving,false)
      assert.equal(transactions,0)
      close(runtime.y,c.scrollY)
      const before=c.revision
      c.surfaceSized(width,height)
      assert.equal(c.revision,before)
    }
    turn(h,w)
    close(pose()[1],portrait[1]*w/h)
    assert.notEqual(pose()[2],portrait[2])
    turn(w,h)
    settle()
    pose().forEach((n,i)=>close(n,portrait[i]))
  }
})

test('rotation hands a flying caption directly to its new layout without an intermediate rest surface',()=>{
  const {c,feed,list,step,settle}=fixture('coverWall')
  feed.mode='list'
  c.changed()
  for(let i=0;i<6;i++)step()
  const layers=c.cells.filter(x=>x.rig.active)
  assert.ok(layers.length>0)
  const writes=[],opacity=[]
  for(const cell of layers){
    const layer=cell.rig.captionSurface
    const attr={width(){},height(){},scale(){},translate(){},opacity:value=>opacity.push([cell.id,value]),clipShape:s=>writes.push([cell.id,s.opts.width])}
    layer.attribute=attr
    layer.initializeModifier(attr)
  }
  writes.length=opacity.length=0
  let duringLayout=null
  const applySync=mockArkUi.UIUtils.applySync
  mockArkUi.UIUtils.applySync=fn=>{
    fn()
    // Rest attributes must not be written to the old-layout nodes before
    // the V2 rebuild/layout transaction has returned.
    duringLayout=[writes.length,opacity.length]
  }
  try {
    c.surfaceSized(c.viewportHeight,c.viewportWidth)
  } finally {
    mockArkUi.UIUtils.applySync=applySync
  }
  assert.deepEqual(duringLayout,[0,0])
  assert.equal(c.pendingRest.length,0)
  assert.ok(writes.length>0)
  for(const [id,width] of writes){
    const target=c.plane.boxes.get(id)
    close(width,target.width-target.textX)
  }
  assert.ok(opacity.length>0)
  for(const [id,value] of opacity){
    assert.ok(c.cells.some(cell=>cell.id===id),`removed caption ${id} was repainted`)
    close(value,1)
  }
  settle()
})

test('a rotating row-to-wall flight gives its bound natural caption the wall exit before releasing it',()=>{
  for(const mode of ['list','simpleList']){
    const {c,feed,step,cell,runtime,settle}=fixture(mode)
    feed.mode='coverWall'
    c.changed()
    for(let i=0;i<12;i++)step()
    const id='4417407', item=cell(id), rig=item.rig
    const host=rig.staticCaption, width=rig.staticCaptionW, clip=rig.tagClip
    assert.equal(rig.naturalCaptionMode,mode)
    assert.ok(host.alpha>0.01 && host.alpha<0.99)
    const writes=[]
    host.attribute={translate:v=>writes.push([v.x,v.y]),opacity:v=>writes.push(v)}
    host.initializeModifier(host.attribute)
    writes.length=0
    const sync=mockArkUi.UIUtils.applySync
    let during
    mockArkUi.UIUtils.applySync=fn=>{
      fn()
      during=[host.renderAlpha(),host.baseX+host.renderX(),host.baseY+host.renderY(),writes.length]
    }
    try {
      c.surfaceSized(c.viewportHeight,c.viewportWidth)
    } finally { mockArkUi.UIUtils.applySync=sync }
    assert.equal(cell(id),item)
    assert.equal(c.moving,false)
    close(during[0],0)
    close(during[1],item.box.textX)
    close(during[2],item.box.textY)
    assert.equal(during[3],0)
    assert.deepEqual(writes,[[item.box.textX-host.baseX,item.box.textY-host.baseY],0])
    const retained=()=>{
      assert.equal(item.captionHost,host)
      assert.equal(item.captionClip,clip)
      assert.equal(item.naturalCaptionMode,mode)
      close(item.captionWidth,width)
      close(host.renderAlpha(),0)
      close(host.baseY+host.renderY(),item.box.textY)
    }
    retained()
    c.layout.bottomAvoidHeight+=12
    c.reloaded()
    c.surfaceSized(c.viewportWidth-8,c.viewportHeight)
    runtime.y+=0.1
    c.scroll(0)
    settle()
    retained()
    const end=writes.length
    if(mode==='list'){
      runtime.y+=80
      c.scroll(0)
      assert.equal(item.naturalCaptionMode,'')
    }
    feed.mode=mode==='list'?'grid':mode
    c.changed()
    assert.equal(cell(id),item)
    assert.notEqual(item.captionHost,host)
    assert.notEqual(item.captionClip,clip)
    settle()
    assert.equal(writes.length,end,'the next flight must not write to the released caption')
    close(item.captionHost.renderAlpha(),1)
  }
})

test('a retained wall exit cannot supply a detail heading, and the same work can supply it again',async()=>{
  const settings=module('state/GalleryDetailTransitionSettingsState')
  const deps={...base,GalleryDetailTransitionSettingsState:settings,'@kit.ArkUI':mockArkUi}
  const state=module('state/GalleryDetailTransitionState',deps,undefined,{FontWeight:{Normal:400,Medium:500}})
  const route=new state.GalleryDetailTransitionState()
  const pref=new settings.GalleryDetailTransitionSettingsState()
  const {GalleryDetailTransitionCoordinator:launcher}=module('navigation/GalleryDetailTransitionCoordinator',{
    ...deps,NavStackHolder:{connectNavStack:()=>({isSplitMode:false})},
    GalleryDetailTransitionSettingsState:{...settings,connectGalleryDetailTransitionSettings:()=>pref},
    GalleryDetailTransitionState:{...state,connectGalleryDetailTransition:()=>route},
    setTimeout:()=>0
  },undefined,{clearTimeout(){}})
  // A transparent ancestor does not invalidate an in-window Text rectangle.
  // Let both snapshots succeed, including the replacement that enables PREPARING.
  const ui={
    px2vp:n=>n,postFrameCallback:cb=>cb.onIdle(),
    getComponentSnapshot:()=>({get:async id=>({id,release:async()=>{}})}),
    getMeasureUtils:()=>({measureTextSize:()=>({height:20})}),
    getComponentUtils:()=>({getRectangleById:id=>id==='nexte-root-navigation'
      ? {windowOffset:{x:0,y:0},size:{width:800,height:360}}
      : {windowOffset:{x:20,y:40},size:{width:160,height:20}}})
  }
  const gid='4417407', gallery={gid,title:()=>'Same work',displayUploader:()=>'Author'}
  const open=async (mode,visible,key=mode)=>{
    const id=launcher.sourceId('home',key,gid), cover=launcher.sourceCoverId('home',key,gid)
    let opened=false
    await launcher.open(ui,id,gid,()=>{opened=true},cover,'cover','tabs',8,()=>true,gallery,mode)
    assert.ok(opened && route.eligible)
    assert.equal(route.sourceCoverComponentId,cover)
    assert.equal(route.mode,pref.mode)
    if(route.isCoverExpand()) assert.equal(route.coverSnapshot.id,cover)
    const h=route.heading
    assert.equal(h.ready,visible,mode+' heading ownership')
    assert.equal(h.omit,visible ? cover+'-heading' : '')
    assert.equal(!!h.uploader,mode==='list'||mode==='simpleList')
    for(const returning of [false,true]){
      h.begin(ui,route.targetCoverComponentId,returning)
      assert.equal(h.active,visible)
    }
    route.finishRouteContext()
  }
  for(const mode of ['grid','waterfall','waterfallCompact']) await open(mode,true)
  await open('simpleList',true,'history')
  for(const mode of ['list','simpleList']){
    const {c,feed,step,cell,settle}=fixture(mode)
    const item=cell(gid)
    await open(item.mode,true)
    feed.mode='coverWall'
    c.changed()
    for(let i=0;i<12;i++)step()
    c.surfaceSized(c.viewportHeight,c.viewportWidth)
    settle()
    assert.equal(cell(gid),item)
    assert.equal(item.naturalCaptionMode,mode)
    close(item.captionHost.renderAlpha(),0)
    await open(item.mode,false)
    feed.mode=mode
    c.changed()
    settle()
    assert.equal(cell(gid),item)
    await open(item.mode,true)
    pref.mode=settings.GalleryDetailTransitionMode.SEAMLESS
  }
})

test('active rotation handoff exposes one coherent rest pose from the updater state in the layout transaction',()=>{
  const {c,feed,list,step,settle}=fixture('coverWall')
  feed.mode='list'
  c.changed()
  for(let i=0;i<6;i++)step()
  const id=c.center().id
  const being=c.cells.find(x=>x.id===id&&x.rig.active)
  assert.ok(being,'the selected card is still flying before the window update')
  const before={capWidth:being.rig.captionSurface.clipSpec.width,coverWidth:being.rig.cover.w}
  let during=null
  const applySync=mockArkUi.UIUtils.applySync
  mockArkUi.UIUtils.applySync=fn=>{
    fn()
    const cap=being.rig.captionSurface, cover=being.rig.cover, text=being.rig.staticCaption
    during={
      active:being.rig.active,inMotion:being.inMotion,mode:being.box.mode,
      caption:{x:cap.renderX(),y:cap.renderY(),alpha:cap.renderAlpha(),
        clipW:cap.renderShape().opts.width,clipH:cap.renderShape().opts.height},
      cover:{x:cover.renderX(),y:cover.renderY(),w:cover.renderWidth(0),h:cover.renderHeight(0),
        clipW:cover.renderShape().opts.width,clipH:cover.renderShape().opts.height,
        alpha:cover.renderAlpha(),bg:cover.renderBackground(0)},
      text:{x:text.renderX(),y:text.renderY(),alpha:text.renderAlpha()}
    }
  }
  try { c.surfaceSized(c.viewportHeight,c.viewportWidth) }
  finally { mockArkUi.UIUtils.applySync=applySync }
  assert.equal(during.active,false)
  assert.equal(during.inMotion,false)
  assert.equal(during.mode,'list')
  const box=being.box
  const cap=being.rig.captionSurface
  assert.ok(Math.abs(during.caption.clipW-before.capWidth)>1,'handoff must project the new caption width')
  close(during.caption.clipW,cap.clipSpec.width)
  close(during.caption.clipH,cap.clipSpec.height)
  close(during.caption.x,0)
  close(during.caption.y,0)
  close(during.caption.alpha,1)
  assert.ok(Math.abs(during.cover.w-before.coverWidth)>1,'handoff must project the new cover size')
  close(during.cover.w,box.coverWidth)
  close(during.cover.h,box.coverHeight)
  close(during.cover.clipW,box.coverWidth)
  close(during.cover.clipH,box.coverHeight)
  close(during.cover.x,0)
  close(during.cover.y,0)
  close(during.cover.alpha,1)
  assert.equal(during.cover.bg,being.rig.cover.bg)
  close(during.text.x,0)
  close(during.text.y,0)
  close(during.text.alpha,1)
  settle()
})

test('native current cover boundary and projected child pose stay coherent inside an active rotation handoff',()=>{
  const {c,feed,list,step,settle}=fixture('coverWall')
  feed.mode='list'
  c.changed()
  for(let i=0;i<6;i++)step()
  const id=c.center().id
  const being=c.cells.find(x=>x.id===id&&x.rig.active)
  assert.ok(being)
  const writes=[]
  const nativeAttr=(name)=>({
    width:v=>writes.push([name,'width',v]),height:v=>writes.push([name,'height',v]),
    translate:v=>writes.push([name,'translate',v.x,v.y]),scale(){},rotate(){},opacity(){},
    zIndex(){},backgroundColor(){},
    borderRadius:r=>writes.push([name,'radius',r.topLeft,r.topRight,r.bottomLeft,r.bottomRight]),
    clipShape:s=>writes.push([name,'clip',s?.opts?.width,s?.opts?.height]),
  })
  being.rig.cover.attribute=nativeAttr('cover')
  being.rig.cover.initializeModifier(being.rig.cover.attribute)
  being.rig.thumbClip.attribute=nativeAttr('thumb')
  being.rig.thumbClip.initializeModifier(being.rig.thumbClip.attribute)
  writes.length=0
  let during=null
  const applySync=mockArkUi.UIUtils.applySync
  mockArkUi.UIUtils.applySync=fn=>{
    fn()
    const r=being.rig
    const image=r.image,cached=r.cachedImage,bg=r.coverBg,overlay=r.coverOverlay
    const badge=r.badge,count=r.coverCount,compact=r.compactOverlay
    during={
      cover:{w:r.cover.renderBoundaryWidth(0),h:r.cover.renderBoundaryHeight(0),
        radius:r.cover.renderBorderRadius()},
      thumb:{w:r.thumbClip.renderBoundaryWidth(0),h:r.thumbClip.renderBoundaryHeight(0),
        radius:r.thumbClip.renderRadius(0)},
      image:{w:image.renderWidth(0),h:image.renderHeight(0),x:image.renderX(),y:image.renderY(),
        sx:image.renderScaleX(),sy:image.renderScaleY()},
      cached:{w:cached.renderWidth(0),h:cached.renderHeight(0),x:cached.renderX(),y:cached.renderY(),
        sx:cached.renderScaleX(),sy:cached.renderScaleY()},
      bg:{x:bg.renderX(),y:bg.renderY(),sx:bg.renderScaleX(),sy:bg.renderScaleY(),alpha:bg.renderAlpha()},
      overlay:{x:overlay.renderX(),y:overlay.renderY()},
      badge:{x:badge.renderX(),y:badge.renderY(),alpha:badge.renderAlpha()},
      count:{x:count.renderX(),y:count.renderY(),alpha:count.renderAlpha()},
      compact:{w:compact.renderWidth(0),h:compact.renderHeight(0),x:compact.renderX(),y:compact.renderY(),
        sx:compact.renderScaleX(),sy:compact.renderScaleY(),alpha:compact.renderAlpha()},
    }
  }
  try { c.surfaceSized(c.viewportHeight,c.viewportWidth) }
  finally { mockArkUi.UIUtils.applySync=applySync }
  const box=being.box
  assert.equal(being.rig.cover.nativeBoundary,true)
  assert.equal(being.rig.thumbClip.nativeBoundary,true)
  close(during.cover.w,box.coverWidth)
  close(during.cover.h,box.coverHeight)
  const cc=GalleryFeedPlane.modeCoverCorners('list')
  close(during.cover.radius.topLeft,cc[0])
  close(during.cover.radius.topRight,cc[1])
  close(during.cover.radius.bottomLeft,cc[2])
  close(during.cover.radius.bottomRight,cc[3])
  close(during.thumb.w,box.coverWidth)
  close(during.thumb.h,box.coverHeight)
  close(during.thumb.radius,0)
  for(const [name,p] of [['image',during.image],['cached',during.cached]]){
    close(p.w,box.imageWidth,name+' width')
    close(p.h,box.imageHeight,name+' height')
    close(p.x,0,name+' x')
    close(p.y,0,name+' y')
    close(p.sx,1,name+' scaleX')
    close(p.sy,1,name+' scaleY')
  }
  close(during.bg.x,0);close(during.bg.y,0);close(during.bg.sx,1);close(during.bg.sy,1)
  close(during.bg.alpha,0,'list cover background fades out')
  close(during.overlay.x,0);close(during.overlay.y,0)
  close(during.badge.x,0);close(during.badge.y,0);close(during.badge.alpha,1)
  close(during.count.x,0);close(during.count.y,0);close(during.count.alpha,1)
  close(during.compact.w,box.coverWidth);close(during.compact.h,box.coverHeight)
  close(during.compact.x,0);close(during.compact.y,0)
  close(during.compact.sx,1);close(during.compact.sy,1);close(during.compact.alpha,1)
  const coverWrites=writes.filter(w=>w[0]==='cover')
  const thumbWrites=writes.filter(w=>w[0]==='thumb')
  assert.ok(coverWrites.some(w=>w[1]==='width'&&Math.abs(w[2]-box.coverWidth)<1e-6),'native cover boundary writes live rest width')
  assert.ok(coverWrites.some(w=>w[1]==='height'&&Math.abs(w[2]-box.coverHeight)<1e-6),'native cover boundary writes live rest height')
  assert.ok(coverWrites.some(w=>w[1]==='radius'),'native cover boundary writes borderRadius')
  assert.ok(!coverWrites.some(w=>w[1]==='clip'),'native cover must not keep a fixed RectShape clip')
  assert.ok(thumbWrites.some(w=>w[1]==='width'&&Math.abs(w[2]-box.coverWidth)<1e-6),'native thumb boundary writes live rest width')
  assert.ok(thumbWrites.some(w=>w[1]==='radius'),'native thumb boundary writes thumbRadius')
  assert.ok(!thumbWrites.some(w=>w[1]==='clip'),'native thumb must not keep a fixed RectShape clip')
  settle()
})

test('rotation handoff keeps the complete rest caption ink available while the merged nodes stay mounted',()=>{
  const {c,feed,list,step,settle}=fixture('coverWall')
  settle()
  const row=feed.rows.get('4417407')
  Object.assign(row,{postTime:'2026.01.02',category:'Non-H',fileCount:'12',
    ratingFallBack:4.5,rating:4.5,regular:1,favcat:[],translated:'中文',favNote:'note',
    displayUploader:()=> 'Author',simpleTags:[1,2]})
  feed.mode='list'
  c.changed()
  for(let i=0;i<6;i++)step()
  const cell=c.cells.find(x=>x.id==='4417407')
  assert.ok(cell && cell.rig.active)
  c.surfaceSized(c.viewportHeight,c.viewportWidth)
  assert.equal(cell.holdHeading,true)
  assert.equal(cell.inMotion,false)
  assert.equal(cell.box.mode,'list')
  const ink=cell.box.ink
  assert.ok(ink && ink.date && ink.rating && ink.author && ink.pages && ink.category)
  assert.ok(ink.tags && ink.tags.length>=2 && ink.note)
  assert.ok(ink.alpha>0)
  // A following layout pass in the same rotation hold builds fresh plane boxes;
  // the held merged nodes must still receive complete rest ink instead of geometry only.
  const firstBox=cell.box
  c.surfaceSized(c.viewportWidth-8,c.viewportHeight)
  assert.notEqual(cell.box,firstBox)
  assert.equal(cell.holdHeading,true)
  const nextInk=cell.box.ink
  assert.ok(nextInk && nextInk.date && nextInk.rating && nextInk.author && nextInk.pages && nextInk.category)
  assert.ok(nextInk.tags && nextInk.tags.length>=2 && nextInk.note)
})

test('rotation uses real pane bounds and never keeps a keyboard focus or a stale flight',()=>{
  const {c,feed,runtime,step,settle}=fixture('grid')
  const w=c.viewportWidth,h=c.viewportHeight
  c.layout.keyboardHeight=180
  const y=runtime.y
  c.surfaceSized(w,h-180)
  close(runtime.y,y)
  assert.equal(c.resizeFocus,undefined)
  c.layout.keyboardHeight=0
  c.surfaceSized(w,h)
  close(runtime.y,y)
  assert.equal(c.resizeFocus,undefined)
  c.surfaceSized(w-72,h)
  c.layout.mainWindowWidthPx=2848
  c.layout.mainWindowHeightPx=1276
  c.windowResized()
  close(c.viewportWidth,w-72)
  c.surfaceSized(h-72,w)
  close(c.viewportWidth,h-72)
  feed.mode='waterfall'
  c.changed()
  step()
  assert.ok(c.moving)
  c.surfaceSized(w,h)
  settle()
  assert.ok(c.cells.every(cell=>!cell.rig.active))
  runtime.animated=false
  feed.mode='grid'
  c.changed()
  const context=c.getUIContext(), durations=[]
  c.getUIContext=()=>({...context,animateTo:({duration},apply)=>{durations.push(duration);apply()}})
  c.surfaceSized(h,w)
  assert.equal(c.moving,false)
  assert.equal(c.columns,6)
  runtime.y=0
  c.scroll(0)
  c.surfaceSized(w,h)
  close(c.scrollY,0)
  // Turning off app springs must not cancel the OS rotation itself.
  assert.deepEqual(durations,[])
})

test('split resize notifications, inset changes and scrolling keep the current work',()=>{
  for (const order of ['height-first','width-first','late-height']) {
    const {c,runtime,step,settle}=fixture('grid')
    settle()
    if(order==='late-height'){
      c.resize(500,800)
      settle()
      runtime.y+=250
      c.scroll(0)
    }
    const w=c.viewportWidth,h=c.viewportHeight
    const original=c.center()
    const screenY=a=>{
      const box=c.current().get(a.id)
      return box.y+box.insetY+box.coverHeight*a.fraction-c.scrollY
    }
    if(order==='height-first'){
      c.resize(w,w)
      assert.equal(c.moving,false)
      close(screenY(original),original.y*w/h)
    }else{
      c.resize(h,h)
      if(order==='late-height') settle()
      else { step();step() }
    }
    c.resize(h,w)

    const before=screenY(original)
    c.layout.topAvoidHeight+=12
    c.reloaded()
    close(screenY(original),before)
    settle()
    close(screenY(original),original.y*w/h)
    runtime.y+=3*w
    c.scroll(0)
    const scrolled=c.center()
    assert.notEqual(scrolled.id,original.id)
    if(order==='height-first'){
      c.resize(h,h)
      close(screenY(scrolled),scrolled.y*h/w)
    }
    c.resize(w,h)
    settle()
    close(screenY(scrolled),scrolled.y*h/w)
  }
})

// 201 home-six / search-six. CARD numbers are local to each recording.
// Replay the shared prefix in feed order, using portrait heights rounded to 0.1 vp.
function readingTurn(mode,extraTop,offsets){
  const run=fixture(mode)
  const {c,feed,list,runtime,settle}=run
  runtime.y=0
  c.scroll(0)
  list.setWidthFor(mode,mode==='coverWall'?120:166)
  const heights=[142.8,167.7,244.7,128.4,244.7,244.7,128.4,245.4,128.4,245.4,229.4,229.4,
    128.4,219,291.4,128.4,128.4,130.3,245.4,245.4,262,244.7,245.4,248.1,243.3,128.4,246.1]
  if(mode==='waterfallCompact'){
    // Compact uses unclamped ratios. The fourth height follows from the right lane sum.
    heights.splice(3,14,122,244.7,244.7,97.7,245.4,52.7,245.4,229.4,229.4,104.7,219,291.4,87.3,122)
  }
  if(mode==='waterfall'){
    // Favorites: measured first row and space to the next cover, excluding gap and inset.
    heights.splice(0,5,245.4,244.7,245.4,128.4,146.9)
    c.caption=row=>row.gid==='1'?128.6:110.6
  }
  const width=(c.viewportWidth-18)/2
  feed.replace(Array.from(feed.rows.values(),(row,i)=>i<heights.length?
    {...row,imgWidth:width,imgHeight:heights[i]}:row))
  c.topPadding=38+extraTop
  c.layout.topAvoidHeight=38
  c.reloaded()
  settle()
  const move=(y,state=1)=>{runtime.y=y;c.scroll(state)}
  const turn=land=>{
    c.layout.topAvoidHeight=land?0:38
    c.layout.mainWindowWidthPx=land?2848:1276
    c.layout.mainWindowHeightPx=land?1276:2848
    c.windowResized()
  }
  move(offsets[0])
  c.scrolling=true
  offsets.slice(1).forEach(y=>move(y))
  const original=c.center()
  turn(true)
  return {...run,original,move,back:()=>turn(false)}
}

for(const [scene,mode,extra,offsets,land,y,id,other] of [
  ['home','coverWall',0,[1855.1,1860.5,1861.9,1865.9,1869.9],426.2,430.5,'20','18'],
  ['search','coverWall',26,[2495.3,2499.3,2503.6,2507.6,2511.9],619.9,624.1,'26','24'],
  ['search','waterfallCompact',26,[1373.9,1378.2,1382.7,1386.7,1391],788.8,792.8,'16','13'],
  ['favorites','waterfall',0,[0,2.3,4.6,6.9,8.6,10,12,14.6],208.9,211.5,'0','2'],
]) test(scene+' '+mode+' reversal projects the same scrolling point through a gap or caption',()=>{
  const {c,original,move,back,settle}=readingTurn(mode,extra,offsets)
  assert.equal(original.id,id)
  assert.ok(Math.abs(c.scrollY-land)<0.2,c.scrollY)
  const box=c.current().get(id)
  const position=box.y+box.coverHeight*original.fraction-y
  if(mode==='waterfallCompact') assert.ok(box.y+box.coverHeight-y<c.viewportHeight/2)
  if(mode==='waterfall'){
    assert.equal(original.fraction,1)
    assert.ok(Math.abs(c.anchor.y-162.5)<0.2)
  }
  // Idle after publication may report the same rounded offset on the pixel grid.
  move(Math.round(c.scrollY*3.5)/3.5,0)
  assert.equal(c.resizeFocus?.id,id)
  close(c.resizeFocus.fraction,original.fraction)
  move(y)
  move(y,0)
  c.scrollStopped()
  settle()
  assert.equal(c.center().id,other)
  assert.equal(c.cells.length,c.plane.window(y,c.viewportHeight,c.viewportHeight).length)
  const ratio=position/c.viewportHeight
  back()
  assert.equal(c.anchor.id,id,'first return used '+c.anchor.id+' at '+c.scrollY)
  close(c.anchor.fraction,original.fraction)
  close(c.anchor.y,ratio*c.viewportHeight)
  assert.ok(c.scrollY>offsets.at(-1))
})

test('a gap and the next edge cannot transfer reading to a neighbour already beside the original',()=>{
  const {c,move,original}=readingTurn('waterfallCompact',26,[1373.9,1391])
  const first=c.current().get(original.id)
  const next=c.plane.boxes.get('18')
  assert.equal(first.x,next.x)
  const line=c.anchor.y
  const gap=next.y-first.y-first.height
  assert.ok(gap>0)
  move(next.y-line-gap/4)
  assert.equal(c.resizeFocus?.id,original.id)
  // Crossing the gap alone used to give an unrelated column the anchor (1128 vs 1409 vp).
  move(next.y-line+gap/4)
  assert.equal(c.resizeFocus?.id,original.id)
  move(first.y+first.coverHeight*original.fraction+1)
  assert.equal(c.resizeFocus,undefined)
})

test('a new scroll, a departed cover, top and replacement data end the old reading point',()=>{
  for(const change of ['new scroll','past cover','top','replacement']){
    const {c,feed,move,back,original}=readingTurn('coverWall',0,[1855.1,1869.9])
    if(change==='new scroll'){
      c.scrollStopped()
      c.scrolling=true
    }
    move(change==='top'?0:change==='past cover'?c.scrollY+100:430.5)
    if(change==='replacement'){
      feed.replace([...feed.rows.values()].map(row=>({...row})))
      c.reloaded()
    }
    c.scrollStopped()
    const fresh=c.center()
    assert.notEqual(fresh?.id,original.id,change)
    back()
    assert.equal(c.anchor?.id,fresh?.id,change)
    if(!fresh) close(c.scrollY,0)
  }
})

test('a clamped rotation without scrolling preserves the original reading fraction',()=>{
  const {c,move,back,original}=readingTurn('coverWall',0,[1,2])
  // With the tall pane still expanded, the reading point would require a negative offset.
  c.resize(800,2848/3.5)
  close(c.scrollY,0)
  move(0)
  c.scrollStopped()
  back()
  assert.equal(c.anchor.id,original.id)
  close(c.scrollY,2)
})

test('a clamped scroll carries only measured movement through split size callbacks',()=>{
  const {c,move,back,original}=readingTurn('coverWall',0,[1,2])
  c.resize(800,2848/3.5)
  close(c.scrollY,0)
  const h=c.viewportHeight
  move(2)
  move(5)
  c.scrollStopped()
  c.resize(800,1276/3.5)
  back()
  assert.equal(c.anchor.id,original.id)
  close(c.scrollY,2+5*c.viewportHeight/h)
})

test('rotating a fixed list preserves height in the preceding prefetch rows',()=>{
  const {c,list,runtime,settle}=fixture('list')
  runtime.natural=(input,bounds)=>({width:bounds.minSize.width,height:828})
  c.changed()
  settle()
  const w=c.viewportWidth,h=c.viewportHeight
  for(const [width,height] of [[h,w],[w,h]]){
    c.resize(width,height)
    settle()
    const previous=c.plane.window(c.scrollY-height,height)
    assert.ok(previous.length>1)
    for(const id of previous) close(c.plane.boxes.get(id).height,204)
  }
})

test('continuous resizing follows intermediate widths and a scrolling inset does not cancel inertia',()=>{
  const {c,runtime,settle}=fixture()
  settle()
  const w=c.viewportWidth,h=c.viewportHeight
  const start=c.center()
  for(let i=1;i<=72;i++){
    const width=w+(h-w)*i/72
    c.resize(width,h+(w-h)*i/72)
    close(c.viewportWidth,width)
    assert.ok(c.current().has(start.id))
    assert.equal(c.moving,false)
    if(i===24)assert.ok(c.columns>2 && c.columns<6)
  }
  c.scrolling=true
  const writes=[]
  c.scroller.scrollTo=p=>writes.push(p)
  c.layout.topAvoidHeight+=38
  c.reloaded()
  assert.deepEqual(writes,[])
  runtime.y+=140
  c.scroll(0)
  assert.equal(c.resizeFocus,undefined)
  assert.deepEqual(writes,[])
})

test('cancel restores the original width and work from the live pose without committing',()=>{
  for(const mode of ['grid','waterfall']) for(const scale of [1.01,1.4]) {
    const {c,list,snap,step,settle}=fixture(mode)
    const id='4417407', before=snap(id), raw=list.overrideWidthFor(mode)
    c.beginPinch(before[0]+before[2]/2,1587/3.5)
    c.updatePinch(scale);c.changed()
    for(let i=0;i<9;i++)step()
    const live=snap(id)
    assert.notEqual(list.overrideWidthFor(mode),raw)
    c.cancelPinch();c.changed()
    assert.deepEqual(snap(id),live)
    settle()
    assert.equal(list.overrideWidthFor(mode),raw)
    snap(id).forEach((v,i)=>close(v,before[i]))
  }
})

test('R96 measuring before the first callback does not advance the spring',()=>{
  const a=fixture('waterfall'),b=fixture('waterfall')
  for (const f of [a,b]) {
    f.c.beginPinch(95,1587/3.5)
    f.c.updatePinch(1.4)
    f.c.changed()
  }
  a.step(397)
  b.step()
  a.step()
  b.step()
  assert.deepEqual(a.snap('4417407'),b.snap('4417407'))
})

test('r25 spread and pinch preserve all four edges at commit and retain visible work across reversal',()=>{
  // r25 f1001/f1005: the same +119.67vp pose added to a changing lane
  // moved the bitmap out of bounds. The canvas must stay on the segment.
  assert.ok(185.286+119.67+397/3.5>1276/3.5)
  for(const mode of ['grid','waterfall']) {
    const {c,list,cell,snap,step,settle,runtime}=fixture(mode)
    const commits=[]
    c.reorder.feedCommit=(_,from,to,moving)=>commits.push([from,to,moving])
    const id='4417407',neighbor=cell('4417125'),initial=cell(id)
    const before=snap(id)
    assert.ok(neighbor && c.cells.length<50)
    c.beginPinch(before[0]+before[2]/2,1587/3.5)
    c.updatePinch(1.4)
    c.changed()
    assert.equal(c.columns,2)
    const end=c.plane.boxes.get(id)
    assert.ok(runtime.held>0)
    snap(id).forEach((n,i)=>close(n,before[i]))
    for(let i=0;i<22;i++){
      step()
      const [x,y,,h]=snap(id)
      assert.equal(cell(id),initial)
      assert.equal(cell('4417125'),neighbor)
      assert.ok(x>=Math.min(before[0],end.x)&&x<=Math.max(before[0],end.x))
      close(y+h/2,1587/3.5)
    }
    const live=snap(id)
    const liveNeighbour=snap('4417125')
    assert.ok(Math.abs(live[0]-before[0])>0.01 || Math.abs(live[2]-before[2])>0.01)
    c.beginPinch(before[0]+before[2]/2,1587/3.5)
    c.updatePinch(.7)
    c.changed()
    assert.equal(c.columns,3)
    step()
    snap(id).forEach((n,i)=>close(n,live[i]))
    step()
    assert.ok(Math.abs(snap(id)[2]-live[2])>0,"reverse must advance on the first positive tick")
    assert.notEqual(snap('4417125')[2],liveNeighbour[2], 'moving neighbour must immediately reverse')
    assert.deepEqual(commits,[[3,2,false],[2,3,true]])
    settle()
    assert.equal(cell(id),initial)
    snap(id).forEach((n,i)=>close(n,before[i]))
    runtime.animated=false
    list.setWidthFor(mode,154)
    c.changed()
    assert.equal(runtime.held,0)
    assert.equal(c.columns,2)
  }
})

test('r25 4419176 caption measurements cannot leak between grid, waterfall and list',async()=>{
  const {c,cell,feed,list,settle}=fixture()
  const id='4419176', initial=cell(id)
  const gridKey=initial.measureKey
  close(initial.box.height-initial.box.textY,231/3.5)
  feed.mode='waterfall';c.changed();settle()
  const key=cell(id).measureKey
  c.record(key,444/3.5);await Promise.resolve()
  close(cell(id).box.height-cell(id).box.textY,444/3.5)
  feed.mode='list';c.changed();settle()
  assert.equal(cell(id),initial)
  close(cell(id).box.height,204)
  c.record(cell(id).measureKey,268)
  c.record(gridKey,66);c.record(key,66)
  await Promise.resolve()
  close(cell(id).box.height,204)
  feed.mode='grid';c.changed();settle()
  close(cell(id).box.height-cell(id).box.textY,66)
  assert.equal(cell(id),initial)
})

test('r26 pool cover and captions use the same frame through both menu crossings',()=>{
  const {FeedPlane,feedInterpolate}=GalleryFeedPlane
  const source=4/3 // representative ratio inferred from 1.895x and 2.47x texture jumps
  const endpoint=mode=>new FeedPlane([{id:'4417807',source,ratio:1.35,caption:(mode==='list'?738:444)/3.5}],
    mode,1276/3.5,2,0,0).boxes.get('4417807')
  const grid=endpoint('grid'),fall=endpoint('waterfall'),list=endpoint('list')
  // Preserve the old adaptive endpoint as a historical counterexample.
  const legacyList = {...list, height:738/3.5, coverHeight:738/3.5}
  // r26 selected Cover in the old clip as soon as the destination changed.
  for(const [from,factor] of [[grid,1.895],[legacyList,2.47]]) {
    const prior=source*from.coverHeight/from.coverWidth
    assert.ok(Math.abs(prior-factor)<.02)
  }
  const text=readFileSync(new URL('../shared/src/main/ets/components/EhThumbnail.ets',import.meta.url),'utf8')
  const thumb=vm.runInNewContext(ts.transpile('class Thumb {'+text.slice(text.indexOf('  private hasSourceSize()'),
    text.indexOf('  private transitionForegroundOpacity()'))+'}\nnew Thumb()', {target:ts.ScriptTarget.ES2020}),
    {ImageFit:{Cover:2}})
  thumb.feedSlot=true
  for(const [a,b] of [[grid,fall],[fall,list],[list,fall]]) {
    for(let i=0;i<=60;i++) {
      const frame=feedInterpolate(a,b,i/60)
      thumb.feedBox=frame
      const painted=Math.max(thumb.coverRatioSurfaceWidth(),source*thumb.coverRatioSurfaceHeight())*thumb.feedZoom()
      close(painted,a.imageWidth+(b.imageWidth-a.imageWidth)*i/60)
      close(frame.imageWidth/frame.imageHeight,source)
      assert.ok(frame.textX>=frame.coverWidth || frame.textY>=frame.coverHeight)
      assert.ok(frame.width>frame.textX && frame.height>frame.textY)
    }
  }
})

test('r26 f688 stagger holds caption without displacing the anchor',()=>{
  const {c,cell,step}=fixture('waterfall')
  const before=cell('4417407')
  c.beginPinch(before.box.x+before.box.coverWidth/2,1587/3.5)
  c.updatePinch(1.4); c.changed(); step(); step()
  for(const item of c.cells) close(item.textWidth,item.box.width-item.box.textX)
  assert.ok(before.focused)
})

test('r27 retired adaptive reports cannot restart a fixed-list spring',async()=>{
  const {c,feed,list,cell,runtime,step}=fixture('waterfall')
  feed.mode='list';c.changed()
  const rev=c.revision
  const key=cell('4417407').measureKey
  const sibling=cell('4419176').measureKey
  c.record(sibling,738/3.5)
  await Promise.resolve()
  // 4419204 observed values from menu-measure group 2. Simulate the same
  // drifting adaptive minimum while 4419176 already has its final height.
  const values=[558.2550659179688,558.3696899414063,558.46337890625,558.4693603515625,558.4752807617188,558.481201171875]
  for(let i=0;i<90;i++){
    step()
    if(i===8) c.record(sibling,741/3.5)
    if(i===12) c.record(sibling,738/3.5)
    if(i%12===0 && i/12<values.length){
      c.record(key,values[i/12]/3.5)
    }
    await Promise.resolve()
  }
  console.log('adaptive replay revisions',rev,c.revision,'held',runtime.held)
  assert.equal(runtime.held,0)
  assert.equal(c.revision,rev+1)
  close(cell('4419176').box.coverHeight,204)
})

test('r28 waterfall natural height survives a short parent when the caption changes mode',async()=>{
  const src=readFileSync(new URL('../shared/src/main/ets/components/GalleryFeedCard.ets',import.meta.url),'utf8')
  const code=src.slice(src.indexOf('  onMeasureSize('),src.indexOf('  onPlaceChildren('))
  const caption=vm.runInNewContext(ts.transpile('class Caption { '+code+' }\nnew Caption()', {target:ts.ScriptTarget.ES2020}))
  for(const [natural,available] of [[387,340.37265],[387,288.35745],[444,319.99084]]){
    const parent={maxHeight:available/3.5}
    const child={measure:constraints=>({width:constraints.maxWidth,
      height:Math.min(natural/3.5,constraints.maxHeight??parent.maxHeight)})}
    let cached=0
    Object.assign(caption,{room:available/3.5,clearance:8,available:185,target:606.5/3.5,measurement:'waterfall',measured:(_,h)=>cached=h})
    const size=caption.onMeasureSize({},[child],parent)
    await Promise.resolve()
    close(cached*3.5,natural)
    close(size.height*3.5,natural)
    close(size.width,185)
  }
})

test('crossing works follow their own unmodified spring directly, including an interrupted return',()=>{
  const {c,feed,step}=fixture()
  // menu-measure.csv group 3, in source order. White 4419393 is above pink 4419204.
  const frames=(row,data)=>data.map(([x,y,h,ch])=>({
    x,y,width:(row?1192:606.5)/3.5,height:h/3.5,coverWidth:(row?1192/3:606.5)/3.5,coverHeight:ch/3.5,
    imageWidth:150,imageHeight:150,mode:row?'list':'waterfall',textX:row?1192/10.5:0,textY:row?0:ch/3.5+8
  }))
  const a=frames(true,[[12,-63.43,648,648],[12,129.71,738,738],[12,348.57,571,571],
    [12,519.71,559.62,559.62],[12,687.61,634.87,634.87]])
  const b=frames(false,[[185.286,-38.15,1162.39,873.36],[6,-24.73,1201.7,863.65],[185.286,299.96,1185.21,861.23],
    [6,324.62,927.71,611.35],[6,595.68,804.08,456.09]])
  c.scrollY=0
  c.cells=a.map((box,i)=>new GalleryFeedCard.FeedCell(String(i),box,'grid:'+i,feed.rows.get(String(i))))
  c.cells.forEach((cell,i)=>cell.focused=i===2)
  const play=(from,to,interrupted)=>{
    const targets=new Map(to.map((box,i)=>[String(i),box]))
    c.play({boxes:targets},c.current(),interrupted)
    for(let ms=0;ms<=176;ms+=16){
      step()
      c.cells.forEach((cell,i)=>{
        const box=c.livePose(cell.id)??cell.box
        // R69 frames 213–221: a moving neighbour must not pay the delay twice.
        // This reversal occurs after all five stagger slots have started.
        const age=Math.max(0,ms-(interrupted?0:i*22))
        const x=2*Math.PI*age/500,f=Math.sqrt(1-.84**2)
        const t=1-Math.exp(-.84*x)*(Math.cos(f*x)+.84*Math.sin(f*x)/f)
        for(const k of ['x','y','width','coverHeight','imageWidth']){
          close(box[k],from[i][k]+(to[i][k]-from[i][k])*t)
        }
      })
    }
  }
  play(a,b,false)
  const live=c.cells.map(cell=>c.livePose(cell.id)??cell.box)
  c.cancel()
  play(live,a,true)
})

test('r29 4419204 keeps both tag rows inside the card until the caption moves beside the cover',()=>{
  const {FeedPlane,feedInterpolate}=GalleryFeedPlane
  const width=1276/3.5
  const frame=mode=>new FeedPlane([{id:'4419204',source:606.5/611.353,ratio:606.5/611.353,
    caption:(mode==='list'?559.62439:387)/3.5}],mode,width,2,0,0).boxes.get('4419204')
  const wf=frame('waterfall'),list=frame('list')
  for(const [a,b] of [[wf,list],[list,wf]]){
    for(const px of [908.786,950.338,992.085,1001.367]){
      const t=(px/3.5-a.height)/(b.height-a.height)
      const live=feedInterpolate(a,b,t)
      assert.equal(live.mode,'waterfall')
      assert.ok(live.height-live.textY>=387/3.5-1e-6,'available px = '+(live.height-live.textY)*3.5)
      const reversed=feedInterpolate(live,a,0)
      assert.equal(reversed,live)
    }
  }
})


test('r29 wrapping waterfall borrows only the cover gap and reuses a known target',()=>{
  const src=readFileSync(new URL('../shared/src/main/ets/components/GalleryFeedCard.ets',import.meta.url),'utf8')
  const code=src.slice(src.indexOf('  onMeasureSize('),src.indexOf('  onPlaceChildren('))
  const caption=vm.runInNewContext(ts.transpile('class Caption { '+code+' }\nnew Caption()', {target:ts.ScriptTarget.ES2020}))
  let measures=0
  const child={measure:constraints=>{measures++;return {width:constraints.maxWidth,height:444/3.5}}}
  for(const [room,margin] of [[405.341,-2.7598],[412.712,-.6537],[405.277,-2.77791],[401.837,-3.76079],[444,8.28]]){
    Object.assign(caption,{room:room/3.5,clearance:8,targetKnown:true,target:173,available:142,
      measurement:'waterfall:row',measured:()=>{}})
    caption.onMeasureSize({},[child],{})
    assert.ok(caption.shift<=8 && caption.shift+margin>=0)
  }
  close(caption.shift,0)
  assert.equal(measures,5)
})

test('r32 rev9 batches separate waterfall caption callbacks before advancing the same spring',async()=>{
  const {c,list,feed,step,settle}=fixture('list')
  feed.mode='waterfall'
  c.changed()
  const revision=c.revision
  let planes=0
  const make=c.makePlane.bind(c)
  c.makePlane=()=>{planes++;return make()}
  // rev9 had 8 retargets in one tick, then 5 more. Separate microtask
  // turns reproduce the delivery pattern, keeping the recorded callback cadence.
  const heights=[648,626.029846,571,559.62439,671.23126,571]
  const rows=c.cells.slice(0,13)
  assert.equal(rows.length,13)
  const before=c.scrollY
  const old=rows.map(cell=>cell.box.y-before)
  const src=readFileSync(new URL('../shared/src/main/ets/components/GalleryFeedCard.ets',import.meta.url),'utf8')
  const code=src.slice(src.indexOf('  onMeasureSize('),src.indexOf('  onPlaceChildren('))
  const caption=vm.runInNewContext(ts.transpile('class Caption { '+code+' }\nnew Caption()', {target:ts.ScriptTarget.ES2020}))
  for(let i=0;i<13;i++){
    const cell=rows[i]
    assert.equal(cell.incoming,'waterfall')
    // If detached measurement is unavailable the actual incoming row
    // still reports its natural height, independently of the drawing width.
    Object.assign(caption,{available:cell.textWidth,target:cell.measureWidth,
      measurement:cell.measureKey,measured:(key,h)=>c.record(key,h),room:200,clearance:0})
    const displayed=caption.onMeasureSize({},[
      {measure:o=>{
        if(o.maxWidth===cell.textWidth)return {width:cell.textWidth,height:387/3.5}
        close(o.maxWidth,cell.measureWidth)
        return {width:o.maxWidth,height:heights[i%heights.length]/3.5}
      }}
    ],{})
    close(displayed.height,387/3.5)
    await Promise.resolve()
    await Promise.resolve()
    if(i===7 || i===12){
      step()
      if(i===7) {
        assert.notEqual(c.scrollY,before)
        assert.ok(rows.some(cell=>cell.rig.active))
        rows.forEach((cell,j)=>{
          close(cell.box.y-c.scrollY,old[j])
          if(cell.rig.active) {
            close(cell.rig.liveBox.y-c.scrollY,old[j])
            close(cell.rig.host.ty-c.scrollY,old[j])
          }
        })
      }
    }
  }
  assert.equal(planes,2)
  assert.equal(c.revision,revision)
  rows.forEach((cell,i)=>close(c.plane.boxes.get(cell.id).height,c.plane.boxes.get(cell.id).textY+heights[i%heights.length]/3.5))
  settle()
})

test('retained cards skip offscreen writes but crossing and reserved captions stay live',()=>{
  const {c,feed,step,runtime}=fixture()
  const ref=c.cells[0].box
  const box=(y,coverHeight,extra,mode='grid')=>({...ref,y,coverHeight,height:coverHeight+extra,mode})
  // The lower edge of the third card is -10 at both ends but +15
  // halfway, when the taller description still owns its entire slot.
  const start=[box(-500,100,70),box(-300,100,70),box(-180,100,70)]
  const end=[box(-400,100,70),box(900,100,70),box(-180,50,120,'waterfall')]
  c.scrollY=0
  c.viewportHeight=800
  c.cells=start.map((box,i)=>new GalleryFeedCard.FeedCell(String(i),box,'grid:'+i,feed.rows.get(String(i))))
  c.moving=true
  c.plane={boxes:new Map(end.map((b,i)=>[String(i),b])),window:()=>[]}
  c.play(c.plane,c.current(),false)
  let crossed=false,reserved=false
  for(let i=0;i<15;i++){
    step()
    assert.equal(c.cells[0].box,start[0])
    const [,middle,edge]=c.cells
    const mb=c.livePose(middle.id), eb=c.livePose(edge.id)
    crossed ||= mb.y>0 && mb.y<800
    reserved ||= eb.y+eb.height>0
  }
  assert.ok(crossed && reserved)
  const expected=c.current().get('0')
  assert.notEqual(expected.y,start[0].y)
  runtime.y=-450
  c.scroll(0)
  close((c.livePose('0')??c.cells[0].box).y,expected.y)
})

test('r35 f1377 only the current caption receives a visible placement',()=>{
  const src=readFileSync(new URL('../shared/src/main/ets/components/GalleryFeedCard.ets',import.meta.url),'utf8')
  const code=src.slice(src.indexOf('  onPlaceChildren('),src.indexOf('  build()',src.indexOf('  onPlaceChildren(')))
  const caption=vm.runInNewContext(ts.transpile('class Caption { '+code+' }\nnew Caption()', {target:ts.ScriptTarget.ES2020}))
  const placed=[]
  caption.shift=0
  caption.onPlaceChildren({},['waterfall','list'].map(mode=>({layout:()=>placed.push(mode)})),{})
  assert.deepEqual(placed,['waterfall'])

  const {c,feed,list,runtime,step,settle,cell}=fixture('waterfall')
  const id='4419176',card=cell(id),old=card.box
  const seen=[]
  runtime.natural=(input,bounds)=>{
    seen.push([input.gallery.gid,input.mode,bounds.minSize.width,bounds.maxSize.width,bounds.maxSize.height])
    if(input.gallery.gid==='4417407')throw Error('native measure failed')
    return {width:bounds.minSize.width,height:input.mode==='list'?738:444}
  }
  feed.mode='list';c.changed()
  assert.ok(seen.length>0)
  assert.equal(runtime.disposed,seen.length)
  assert.ok(!c.measured.has(cell('4417407').measureKey))
  const [,mode,min,max,h]=seen.find(r=>r[0]===id)
  assert.equal(mode,'list');close(min,1192*2/3);close(max,min);assert.equal(h,Infinity)
  step()
  assert.equal(card.mode,'waterfall')
  close(card.box.coverWidth,old.coverWidth)
  close(c.plane.boxes.get(id).height,204)
  settle()
  feed.mode='waterfall';c.changed();settle()
  close(card.box.height-card.box.textY,444/3.5)
  const count=seen.filter(r=>r[0]===id).length
  feed.mode='list';c.changed();step();step()
  feed.mode='waterfall';c.changed();settle()
  assert.equal(cell(id),card)
  assert.equal(seen.filter(r=>r[0]===id).length,count)
  assert.equal(runtime.disposed,seen.length)
})

test('retained favorite and pushed search share no subscription or population motion',()=>{
  const {GalleryCoverPrefetchDataSource: Source}=module('utils/GalleryCoverPrefetchDataSource',{
    BasicDataSource:module('utils/BasicDataSource'),
    '@kit.ArkUI':{FrameCallback:class {},BasicPrefetcher:class {}}
  })
  const {c,feed,cell,step,settle}=fixture()
  const fav=new Source(), search=new Source()
  const other=new GalleryFeedCard.GalleryFeedLayout()
  const rows=[...feed.rows.values()]
  fav.setData(rows.slice())
  search.setData(rows.slice())
  feed.bind(fav,'fav','grid')
  other.bind(search,'search','grid')
  c.reloaded()
  const id='4417407', original=cell(id), revision=feed.revision
  assert.notEqual(fav.keyForData(rows[100]),search.keyForData(rows[100]))
  feed.bind(fav,'fav','waterfall')
  assert.equal(feed.revision,revision)
  let settled=0
  c.onLayoutSettled=()=>settled++
  c.changed();step();step()
  assert.ok(feed.moving && !other.moving)
  fav.removeDataAt(99)
  fav.replaceDataAt(99,{...rows[100],favNote:'updated'})
  c.reloaded();settle()
  assert.equal(settled,1)
  assert.equal(feed.moving,false)
  assert.equal(cell(id),original)
  assert.equal(feed.rows.get(id).favNote,'updated')
  assert.equal(other.rows.get(id).favNote,'')
  assert.ok(other.rows.has('99') && !feed.rows.has('99'))
  fav.prependData([rows[99]])
  c.reloaded()
  close(feed.position(100),c.plane.boxes.get(id).y)
  // R68 lost the visible window when a menu choice detached it. Simple
  // rows are also a menu choice. Keep native detach/rebind coverage outside it.
  other.bind(search,'search','thumbnailGrid')
  search.appendData([{...rows[0],gid:'new',renderKey:()=> 'native'}])
  assert.equal(other.rows.size,0)
  assert.equal(search.keyForData(search.getData(400)),'native')
  other.bind(search,'search','list')
  assert.equal(other.rows.size,401)
  feed.detach(fav)
  fav.setData(rows)
  assert.equal(feed.rows.size,0)
})

test('filter replacement prepares the retained card before scroll commit ends, without a native readback',()=>{
  const {c,feed,cell,runtime,snap}=fixture('grid')
  const rows=Array.from(feed.rows.values())
  const id='4417407', node=cell(id), old=snap(id), y=runtime.y
  let version=0
  c.populationVersion=()=>version
  c.scope='filter'
  const events=[]
  c.reorder.prepare=(_,from,to)=>{
    const a=from.get('filter:'+id), b=to.get('filter:'+id)
    assert.equal(cell(id),node)
    assert.equal(c.updating,true)
    close(a.x,old[0]);close(a.y,old[1])
    close(b.x,node.box.x);close(b.y,node.box.y-c.scrollY)
    assert.notEqual(a.x,b.x)
    events.push('prepare')
    return ()=>{assert.equal(c.updating,false);events.push('start')}
  }
  version++
  feed.replace(rows.slice(4))
  c.reloaded()
  assert.notEqual(y,runtime.y)
  assert.deepEqual(events,['prepare','start'])
  c.reloaded()
  runtime.animated=false
  version++
  feed.replace(rows)
  c.reloaded()
  assert.equal(events.length,2)
})

test('R59 retained item attributes consume the inverse pose before the spring writes identity',()=>{
  const {c,feed,cell,step,snap}=fixture('grid')
  const timers=[], delays=[], exits=[]
  const {GalleryListReorderState}=module('state/GalleryListReorderState',{
    setTimeout:f=>timers.push(f),
    '@kit.ArkUI':{curves:{springMotion:()=>1}},
    MotionSettings:{connectMotionSettings:()=>({layoutMotion:'staggered'}),appMotion:()=>({duration:v=>v}),
      MotionPolicy:{delayFor:i=>i*22,totalWindowMs:()=>1120}}
  })
  c.reorder=new GalleryListReorderState()
  c.scope='fav'
  const ui=c.getUIContext()
  ui.animateTo=(options,apply)=>{if(options.curve===2)exits.push([options.delay,options.duration]);else if(options.curve)delays.push(options.delay);apply()}
  c.getUIContext=()=>ui
  const rows=[...feed.rows.values()], id=rows[100].gid, retained=cell(id), old=snap(id)
  const mod=c.reorder.modifierFor('fav:'+id)
  const read=m=>{
    const value={x:0,alpha:1}
    m.applyNormalAttribute({translate:t=>value.x=t.x,opacity:a=>value.alpha=a})
    return value
  }
  c.populationVersion=()=>1
  const other=rows[101]
  rows[101]=rows[100]
  rows[100]=other
  rows[102]={...rows[102],gid:'new'}
  feed.replace(rows)
  c.reloaded()
  assert.equal(cell(id),retained)
  assert.notEqual(old[0],snap(id)[0])
  step() // A frame without an attribute pass cannot acknowledge the start.
  assert.deepEqual(delays,[])
  const fresh=c.reorder.modifierFor('fav:new')
  close(read(mod).x,old[0]-snap(id)[0])
  close(read(c.reorder.modifierFor('fav:'+other.gid)).x,snap(id)[0]-old[0])
  assert.equal(read(fresh).alpha,0)
  step()
  assert.deepEqual(delays,[0,22,44])
  assert.deepEqual(exits,[[0,90]])
  assert.equal(read(mod).x,0)
  assert.equal(read(fresh).alpha,1)
  timers.shift()()
  assert.equal(mod.state.active,false)
})


test('all six menu choices keep the visible work and its painted cover across both edges',()=>{
  const {c,feed,cell,snap,step,settle,runtime}=fixture('waterfall')
  runtime.y=0
  c.scroll(0)
  const first=cell('0')
  for (const extra of ['waterfallCompact','coverWall','simpleList','grid','list']) {
    for(const mode of [extra,'waterfall']) {
      const before=snap('0')
      feed.mode=mode
      c.changed()
      assert.equal(cell('0'),first)
      assert.deepEqual(snap('0'),before)
      step();step();step()
      assert.equal(cell('0'),first)
      settle()
      assert.equal(cell('0'),first)
      const box=first.box
      assert.equal(box.mode,mode)
      if(mode==='simpleList') {
        assert.equal(box.coverWidth,72)
        assert.equal(box.coverHeight,102)
        close(cell('1').box.y-box.y,box.height)
      } else if(mode==='coverWall'||mode==='waterfallCompact') {
        close(box.height,box.coverHeight)
        assert.equal(first.measureKey,'')
      }
    }
  }
})

test('R69/R73/R76 replacements retire old works without scanning or translating new artwork',()=>{
  // f84 leaves one survivor. f287/288 have no visible old or new card.
  for (const [survivors, mode] of [[0,'grid'],[1,'grid'],[1,'waterfall']]) {
    const {c,feed,step,runtime}=fixture(mode)
    const {GalleryListReorderState}=module('state/GalleryListReorderState',{
      setTimeout:()=>{},'@kit.ArkUI':{curves:{springMotion:()=>1}},
      MotionSettings:{connectMotionSettings:()=>({layoutMotion:'staggered'}),appMotion:()=>({duration:v=>v}),
        MotionPolicy:{delayFor:i=>i*22,totalWindowMs:()=>1120}}
    })
    c.reorder=new GalleryListReorderState()
    c.scope='favorites'
    runtime.y=0
    c.scroll(0)
    const starts=[], finishes=[], ui=c.getUIContext()
    ui.animateTo=(opt,apply)=>{starts.push(opt.delay);if(opt.onFinish)finishes.push(opt.onFinish);apply()}
    c.getUIContext=()=>ui
    const rows=[...feed.rows.values()]
    const old=c.cells.filter(cell=>cell.box.y<c.viewportHeight)
    const next=rows.map(row=>({...row,gid:'new'+row.gid}))
    if(survivors) next[1]=rows[mode==='waterfall'?5:0]
    if(mode==='waterfall') next[1]={...rows[1],gid:next[1].gid}
    // R74 posted 19–22: this departure still exists in the prefetch
    // window below the screen. It has no visible destination.
    const cached=c.cells.find(cell=>cell.box.y>=c.viewportHeight)
    const displaced=old[old.length-1]
    const origin=displaced.box
    assert.ok(cached)
    next[rows.findIndex(row=>row.gid===cached.id)]=displaced.row
    let version=1
    c.populationVersion=()=>version
    feed.replace(next)
    c.reloaded()
    step()
    assert.equal(starts.length,0)
    const painted=c.renderCells()
    assert.equal(new Set(painted.map(x=>x.id)).size,painted.length)
    for(const item of old) {
      assert.ok(painted.includes(item))
      assert.equal(item.leaving,!c.cells.includes(item))
    }
    // Capture the same modifier used by each real cell.
    const paint=item=>{
      const result={height:item.box.height,clip:false,alpha:1,x:0,y:0}
      c.reorder.modifierFor('favorites:'+item.id).applyNormalAttribute({
        translate:p=>Object.assign(result,p),opacity:a=>result.alpha=a,height:h=>result.height=h,clip:b=>result.clip=b
      })
      return result
    }
    const receipts=c.cells.map(paint)
    // R76 frames 12–16 were required by the former zero-height clip test.
    // Newly inserted cards own their full natural rect at both ends.
    assert.equal(receipts.filter(r=>r.alpha===1).length,survivors)
    for (const [i,r] of receipts.entries()) {
      assert.equal(r.height,c.cells[i].box.height)
      assert.equal(r.clip,false)
      if (!old.includes(c.cells[i])) assert.deepEqual([r.alpha,r.x,r.y],[0,0,0])
    }
    assert.ok(c.leaving.every(item=>paint(item).alpha===1))
    step()
    assert.ok(c.leaving.every(item=>paint(item).alpha===0))
    assert.equal(finishes.length,1)
    assert.ok(c.cells.every(item=>paint(item).height===item.box.height))
    assert.ok(Math.max(...starts)>0)
    assert.ok(c.leaving.includes(displaced))
    assert.equal(displaced.box,origin)
    finishes[0]()
    assert.ok(c.cells.includes(displaced))
    assert.ok(displaced.box.y>=c.viewportHeight)
    assert.equal(c.renderCells().length,c.cells.length)
    version++
    feed.replace(rows)
    c.reloaded()
    assert.ok(c.leaving.length>0 && c.leaving.every(cell=>!c.cells.includes(cell)))
    // Switching owner cancels an outstanding publication without retaining its ink.
    c.populationScope=()=>'other'
    version++
    feed.replace(next)
    c.reloaded()
    assert.equal(c.leaving.length,0)
    // Removing all works has no incoming modifier to start the exit.
    version++
    feed.replace([])
    c.reloaded()
    assert.ok(c.leaving.length>0 && c.cells.length===0)
    step()
    assert.equal(finishes.length,2)
    assert.ok(c.leaving.every(item=>paint(item).alpha===0))
    finishes[1]()
    assert.equal(c.renderCells().length,0)
    c.foreground()
  }
})

test('a recycled layout item keeps its actual side even if its target is in the other half',()=>{
  const box={x:0,y:0,width:100,height:100,insetX:0,insetY:0,coverWidth:100,coverHeight:100}
  const rows=new Map([['a',{...box,y:710}],['b',box],['c',{...box,y:80}]])
  const plane={boxes:rows,window:()=>[...rows.keys()]}
  const from=GalleryFeedPlane.feedOrigins(new Map([['b',box]]),plane,0,0,900,new Map([['a',0],['b',1],['c',2]]))
  assert.equal(from.get('a').y,-100)
  assert.equal(from.get('b').y,0)
  assert.equal(from.get('c').y,900)
})

test('R123 shared render rig never mutates @Trace cell.box during active ticks and preserves R120/R122 corners',()=>{
  const {FeedCardRig,computeCoverCorners}=GalleryFeedMotionRig
  const {FeedPlane,feedInterpolate}=GalleryFeedPlane
  const {c,feed,cell,step,settle,runtime}=fixture('waterfall')
  runtime.y=0
  c.scroll(0)
  const target=cell('0')
  feed.mode='simpleList'
  c.changed()
  const frozenBox=target.box
  const initialEpoch=target.rigEpoch
  for(let i=0;i<15;i++){
    step()
    assert.equal(target.box,frozenBox,'cell.box must not mutate per frame during flight')
    assert.equal(target.rig.active,true)
    assert.equal(target.rigEpoch,initialEpoch)
  }
  const midLive=c.livePose('0')
  assert.notEqual(midLive.coverWidth,frozenBox.coverWidth,'render rig pose must advance every frame')
  // Pure reversal reuses mounted rig nodes without bumping rigEpoch
  feed.mode='waterfall'
  c.changed()
  step()
  assert.equal(target.rigEpoch,initialEpoch,'reversal must reuse existing rig shape without rebuild')
  assert.equal(target.box,frozenBox,'reversal start must not churn @Trace cell.box')
  settle()
  assert.equal(target.rig.active,false)
  assert.equal(target.inMotion,false)
  assert.equal(target.box.mode,'waterfall')

  // Verify exact R120 (list<->waterfall) & R122 (simple<->waterfall) corner continuity
  const {feedInk}=GalleryFeedPlane
  const wf=new FeedPlane([{id:'1',source:0.7,ratio:0.7,caption:80}],'waterfall',364,2,0,0).boxes.get('1')
  const ls=new FeedPlane([{id:'1',source:0.7,ratio:0.7,caption:180}],'list',364,1,0,0).boxes.get('1')
  const sm=new FeedPlane([{id:'1',source:0.7,ratio:0.7,caption:0}],'simpleList',364,1,0,0).boxes.get('1')
  wf.ink=feedInk(wf,14,40);ls.ink=feedInk(ls,14,40);sm.ink=feedInk(sm,14,40)
  const TC=ThemeConstants.ThemeConstants
  const wfToList=feedInterpolate(wf,ls,0.5)
  const lc=computeCoverCorners(wfToList.ink,false,'waterfall')
  close(lc.topLeft,(TC.RADIUS_MD+TC.RADIUS_CARD)*0.5)
  close(lc.topRight,TC.RADIUS_CARD*0.5)
  close(lc.bottomLeft,TC.RADIUS_MD*0.5)
  close(lc.bottomRight,0)
  const wfToSimple=feedInterpolate(wf,sm,0.5)
  const sc=computeCoverCorners(wfToSimple.ink,false,'waterfall')
  close(sc.topLeft,(TC.RADIUS_CARD+TC.THUMB_RADIUS)*0.5)
  close(sc.topRight,(TC.RADIUS_CARD+TC.THUMB_RADIUS)*0.5)
  close(sc.bottomLeft,TC.THUMB_RADIUS*0.5)
  close(sc.bottomRight,TC.THUMB_RADIUS*0.5)
  const rig=new FeedCardRig()
  const attached={bg:null,clip:null,tx:0,ty:0,alpha:1,w:0,h:0}
  rig.cover.attribute={
    width:w=>{attached.w=w},height:h=>{attached.h=h},
    translate:p=>{attached.tx=p.x;attached.ty=p.y},
    scale:()=>{},rotate:()=>{},opacity:a=>{attached.alpha=a},zIndex:()=>{},
    backgroundColor:col=>{attached.bg=col},
    clipShape:s=>{attached.clip=s},
  }
  rig.arm(wfToSimple,sm,false,'#ffffff',{card:{r:255,g:255,b:255,a:1}},{categoryWidth:30,categoryHeight:12,pagesWidth:24,pagesHeight:12})
  rig.cover.initializeModifier(rig.cover.attribute)
  assert.equal(attached.bg,'#80ffffff','simple<->waterfall cover backing must blend transparently')
  assert.deepEqual(Array.from(attached.clip.r),[sc.topLeft,sc.topRight,sc.bottomRight,sc.bottomLeft])
  close(attached.w,rig.maxCoverW,'R130: cover attribute receives atomic maxCoverW')
  close(attached.h,rig.maxCoverH,'R130: cover attribute receives atomic maxCoverH')
})

test('R123 mid-flight reversal keeps cached measurements and avoids rebuilds',()=>{
  const {c,feed,step,settle,runtime}=fixture('waterfall')
  runtime.y=0
  c.scroll(0)
  feed.mode='simpleList';c.changed();step();step()
  const cachedWidthEntries=c.textWidthCache.size
  assert.ok(cachedWidthEntries>0)
  feed.mode='waterfall';c.changed();step()
  assert.equal(c.textWidthCache.size,cachedWidthEntries,'reversal must reuse cached text metrics')
  settle()
})

test('R123 cross-mode early finisher keeps travelling rig state until all staggered cards settle',()=>{
  const {c,feed,step,settle,runtime}=fixture('waterfall')
  runtime.y=0
  c.scroll(0)
  feed.mode='simpleList';c.changed()
  for(let i=0;i<42;i++){
    step()
    if(!c.moving) break
    const early=c.cells.find(cell=>cell.rig.active&&cell.rig.rigMode==='waterfall'&&cell.rig.liveBox?.mode==='simpleList')
    assert.equal(early,undefined,'early finished cross-mode card must not drop travelling state before settle')
  }
  settle()
})

test('R124 fast reversal resets deferred pre-scroll rigs, pre-arms visible rigs, and uses Text updaters',()=>{
  const {c,feed,step,settle,runtime,queue,cell}=fixture('simpleList')
  runtime.y=900
  c.scroll(0)
  // Step 6: simpleList -> waterfall, advance 4 frames so cards are mid-flight before reversing.
  feed.mode='waterfall';c.changed();step();step();step();step()
  assert.ok(c.cells.some(cell=>cell.rig.active),'visible cells must be pre-armed immediately inside publish')
  const rigSample=c.cells.find(cell=>cell.rig.active).rig
  assert.equal(rigSample.hasStar,false,'an unrated waterfall end never owns the single star')
  assert.equal(rigSample.date.constructor.name,'FeedTextUpdater')
  assert.equal(rigSample.value.constructor.name,'FeedTextUpdater')
  assert.equal(rigSample.author.constructor.name,'FeedTextUpdater')
  for(const u of rigSample.titleRuns) assert.equal(u.constructor.name,'FeedTextUpdater')
  for(const u of rigSample.tags) assert.equal(u.constructor.name,'FeedTextUpdater')
  // Step 7: rapid reversal back to simpleList with scroll shift.
  const painted=c.current()
  const oldY=c.scrollY
  feed.mode='simpleList';c.changed()
  // No offscreen deferred card may stay stranded with rig.active=true at a pre-scroll coordinate.
  for(const cell of c.cells){
    const outside=GalleryFeedPlane.feedOutside(cell.box,c.plane.boxes.get(cell.id),c.scrollY,c.scrollY+c.viewportHeight)
    if(!cell.focused&&outside){
      assert.equal(cell.rig.active,false,'deferred offscreen card must not retain stale rig.active after reversal')
    }
  }
  // Reversing mid-flight starts from the pose each card was painted at, never
  // from a stale pre-scroll box, and every frame keeps interpolating.
  const live=c.cells.filter(cell=>cell.rig.active)
  assert.ok(live.length>0)
  const shift=c.scrollY-oldY
  for(const cell of live){
    const was=painted.get(cell.id)
    close(cell.rig.liveBox.x,was.x)
    close(cell.rig.liveBox.width,was.width)
    close(cell.rig.liveBox.coverHeight,was.coverHeight)
    close(cell.rig.liveBox.y-was.y,shift,'the new origin is the painted pose plus the scroll shift')
  }
  assert.equal(runtime.holds,1,'a reversal must not queue a second stagger batch')
  step()
  // The first callback only stamps the clock; every later frame keeps interpolating.
  for(let frame=0;frame<4;frame++){
    const prior=new Map(c.cells.filter(cell=>cell.rig.active).map(cell=>[cell.id,cell.rig.liveBox]))
    step()
    const advancing=c.cells.some(cell=>{
      const prev=prior.get(cell.id)
      return cell.rig.active&&prev&&cell.rig.liveBox&&(cell.rig.liveBox.x!==prev.x||cell.rig.liveBox.y!==prev.y||
        cell.rig.liveBox.width!==prev.width)
    })
    assert.ok(advancing,'frame '+(frame+1)+' after the reversal must keep moving visible cards')
  }
  for(let i=0;c.moving&&i<100;i++) step()
  assert.equal(c.moving,false)
  // Back in the starting mode every prefetched card was already retained.
  settle()
  for(const id of c.plane.window(c.scrollY,c.viewportHeight,c.viewportHeight)) assert.ok(cell(id),'retained '+id)
  assert.equal(c.cells.filter(cell=>cell.inMotion).length,0)
})

test('rotation mounts visible cards immediately and waits for scroll to refill the reserve',()=>{
  const {c,feed,runtime,step,settle}=fixture('simpleList')
  const visible=()=>new Set(c.plane.window(c.scrollY,c.viewportHeight))
  const mounted=()=>new Map(c.cells.map(cell=>[cell.id,cell]))
  const checkPublication=before=>{
    const onScreen=visible()
    const after=mounted()
    for(const id of onScreen) assert.ok(after.has(id),id+' must mount immediately')
    for(const [id,cell] of after){
      if(before.has(id)) assert.equal(cell,before.get(id))
      else assert.ok(onScreen.has(id),id+' must wait outside the viewport')
    }
  }
  assert.ok(c.cells.some(cell=>!visible().has(cell.id)),'normal layout has a reserve')
  for(const resize of [
    c=>c.surfaceSized(c.viewportWidth,c.viewportHeight+400),
    c=>{c.layout.bottomAvoidHeight+=12;c.reloaded()},
  ]){
    const area=fixture('simpleList')
    resize(area.c)
    area.settle()
    assert.equal(area.c.cells.length,area.c.plane.window(area.c.scrollY,
      area.c.viewportHeight,area.c.viewportHeight).length,'height or insets alone must refill the reserve')
  }
  for(const switchLayout of [
    ({c,feed})=>{feed.mode='waterfall';c.changed()},
    ({c,list})=>{list.setWidthFor('coverWall',72);c.changed()},
  ]){
    const area=fixture('coverWall')
    area.c.surfaceSized(area.c.viewportHeight,area.c.viewportWidth)
    switchLayout(area)
    area.settle()
    assert.equal(area.c.cells.length,area.c.plane.window(area.c.scrollY,
      area.c.viewportHeight,area.c.viewportHeight).length,'a new layout must refill without scrolling')
  }
  feed.mode='coverWall'
  c.changed()
  step()
  assert.ok(c.moving)
  const w=c.viewportWidth,h=c.viewportHeight
  let before=mounted()
  c.surfaceSized(h,w)
  checkPublication(before)
  before=mounted()
  c.layout.bottomAvoidHeight+=12
  c.reloaded()
  checkPublication(before)
  before=mounted()
  c.surfaceSized(w,h)
  checkPublication(before)
  settle()
  checkPublication(before)

  before=mounted()
  c.scroll(0)
  runtime.y+=0.2
  c.scroll(0)
  settle()
  checkPublication(before)

  // Normalize floating-point noise so each callback is exactly one physical pixel.
  const context=c.getUIContext()
  c.getUIContext=()=>({...context,vp2px:vp=>Math.round(context.vp2px(vp)*1e8)/1e8})
  runtime.y-=0.2
  c.scroll(0)
  const beforeMicroScroll=mounted()
  for(let i=0;i<2;i++){
    runtime.y+=context.px2vp(1)
    c.scroll(0)
    if(i===0) checkPublication(beforeMicroScroll)
  }
  settle()
  assert.equal(c.cells.length,c.plane.window(c.scrollY,c.viewportHeight,c.viewportHeight).length,
    'two one-pixel callbacks restore the reserve')

  c.surfaceSized(h,w)
  c.surfaceSized(w,h)
  const prior=mounted()
  runtime.y+=c.viewportHeight*2
  c.scroll(0)
  const onScreen=visible()
  for(const id of onScreen) assert.ok(mounted().has(id))
  const newReserve=c.cells.filter(cell=>!onScreen.has(cell.id)&&!prior.has(cell.id))
  assert.ok(newReserve.length<=2)
  settle()
  assert.equal(c.cells.length,c.plane.window(c.scrollY,c.viewportHeight,c.viewportHeight).length)

  c.surfaceSized(h,w)
  runtime.y=0
  c.scroll(0)
  settle()
  assert.equal(c.scrollY,0)
  assert.equal(c.cells.length,c.plane.window(0,c.viewportHeight,c.viewportHeight).length)
  c.surfaceSized(w,h)
  // A fresh population can prefetch normally, even if it arrives after resize.
  feed.replace([...feed.rows.values()])
  c.reloaded()
  settle()
  assert.equal(c.cells.length,c.plane.window(c.scrollY,c.viewportHeight,c.viewportHeight).length)
})

test('menu warms neighboring same-side paths without changing origins, reversal or scroll',()=>{
  const go=(area,mode)=>{
    area.feed.mode=mode
    area.c.changed()
  }
  const start=()=>{
    const area=fixture('simpleList')
    area.runtime.y=0
    area.c.scroll(0)
    area.c.surfaceSized(area.c.viewportHeight,area.c.viewportWidth)
    return area
  }
  const warm=start()
  const cold=start()
  cold.c.changed=()=>cold.c.relayout(true,cold.c.center())
  const rangeUpdates=area=>{
    const ranges=[]
    area.c.onScrollIndex=(first,last)=>ranges.push([first,last])
    return ranges
  }
  const warmRanges=rangeUpdates(warm),coldRanges=rangeUpdates(cold)
  go(warm,'coverWall')
  go(cold,'coverWall')
  assert.ok(warm.c.warmCells.length>0)
  const logical=area=>JSON.stringify([...area.c.current()])
  assert.equal(logical(warm),logical(cold))
  assert.deepEqual(warm.c.center(),cold.c.center())
  assert.equal(warm.runtime.held,cold.runtime.held)
  const rendered=Array.from(warm.c.renderCells(),cell=>warm.c.indices.get(cell.id))
  assert.deepEqual(rendered,[...new Set(rendered)].sort((a,b)=>a-b))
  assert.deepEqual(warmRanges,coldRanges)
  const visible=warm.c.plane.window(warm.c.scrollY,warm.c.viewportHeight).map(id=>warm.c.indices.get(id))
  const first=Math.min(...visible),last=Math.max(...visible)
  for(const cell of warm.c.warmCells){
    const index=warm.c.indices.get(cell.id)
    assert.ok((index<first&&index>=first-warm.c.columns)||(index>last&&index<=last+warm.c.columns))
    assert.ok(GalleryFeedPlane.feedOutside(cell.box,warm.c.plane.boxes.get(cell.id),
      warm.c.scrollY,warm.c.scrollY+warm.c.viewportHeight))
    assert.ok(warm.c.renderCells().includes(cell))
  }
  const warmed=warm.c.warmCells[0]
  warm.step()
  cold.step()
  go(warm,'simpleList')
  go(cold,'simpleList')
  assert.equal(logical(warm),logical(cold))
  assert.equal(warm.runtime.held,cold.runtime.held)
  const scrolling=start()
  go(scrolling,'coverWall')
  scrolling.step()
  const card=scrolling.c.warmCells.find(cell=>cell.id===warmed.id)
  assert.ok(card)
  scrolling.runtime.y=scrolling.c.plane.boxes.get(card.id).y
  scrolling.c.scroll(0)
  assert.equal(scrolling.cell(card.id),card)
  assert.ok(!scrolling.c.warmCells.includes(card))
  assert.ok(scrolling.c.moving)
  const refreshed=start()
  go(refreshed,'coverWall')
  const cached=refreshed.c.warmCells[0]
  const replacement={...cached.row}
  refreshed.feed.replace([...refreshed.feed.rows.values()].map(row=>row===cached.row?replacement:row))
  refreshed.c.reloaded()
  refreshed.runtime.y=refreshed.c.plane.boxes.get(cached.id).y
  refreshed.c.scroll(0)
  assert.equal(refreshed.cell(cached.id),cached,'same key must retain the original cell')
  assert.equal(cached.row,replacement)

  const detached=start()
  go(detached,'coverWall')
  const retired=detached.c.warmCells[0]
  assert.ok(retired)
  detached.c.aboutToDisappear()
  assert.ok(!detached.c.renderCells().includes(retired))
  detached.c.aboutToAppear()
  detached.c.surfaceSized(detached.c.viewportWidth+1,detached.c.viewportHeight)
  detached.runtime.y=detached.c.plane.boxes.get(retired.id).y
  detached.c.scroll(0)
  assert.ok(detached.cell(retired.id))
  assert.notEqual(detached.cell(retired.id),retired)

  for(const area of [warm,cold]){
    let loads=0
    area.c.canStartBottomRefresh=()=>true
    area.c.onLoad=()=>loads++
    area.runtime.y=area.c.plane.height-area.c.viewportHeight
    area.c.scroll(0)
    assert.equal(loads,1,'real scroll into the final visible range reports pagination')
  }
  warm.settle()
  cold.settle()
  assert.deepEqual(warmRanges,coldRanges)
})

test('R124 the prefetch window returns a few cards per frame after a flight',()=>{
  const {c,feed,step,settle,runtime,queue,cell}=fixture('list')
  runtime.y=300
  c.scroll(0)
  const before=c.cells.length
  feed.mode='waterfall';c.changed()
  for(let i=0;c.moving&&i<100;i++) step()
  assert.equal(c.moving,false)
  const target=c.plane.window(c.scrollY,c.viewportHeight,c.viewportHeight).length
  assert.ok(target>before,'the taller document needs more prefetched cards')
  for(let i=0;queue.length&&i<80;i++) step()
  assert.equal(c.cells.length,target,'the prefetch window is complete once the settle frames ran')
  // A wider prefetch window is filled by the same bounded batches.
  const wide=c.plane.window(c.scrollY,c.viewportHeight,c.viewportHeight*5).length
  assert.ok(wide-target>16,'a wider window needs several batches: '+(wide-target))
  c.window(undefined,c.viewportHeight*5,false,false,8)
  const first=c.cells.length
  assert.ok(first-target>0&&first-target<=8,'the first batch is bounded')
  const seen=[first]
  for(let i=0;queue.length&&i<80;i++){
    step()
    seen.push(c.cells.length)
  }
  assert.equal(c.cells.length,wide)
  const steps=seen.map((n,i)=>n-(seen[i-1]??target))
  assert.ok(steps.length>2,'the wider window is restored over several frames: '+steps)
  assert.ok(steps.every(n=>n>0&&n<=8),'at most 8 new cards mount per frame: '+steps)
  assert.equal(c.cells.filter(cell=>cell.inMotion||cell.rig.active).length,0)
  settle()
})

test('R124 settled cards return to static layout a few per frame even while scrolling',()=>{
  const {feedSameSlot}=GalleryFeedPlane
  const {c,feed,step,settle,runtime}=fixture('waterfall')
  const held=()=>c.cells.filter(x=>x.rig.active||x.inMotion).length
  feed.mode='simpleList';c.changed()
  for(let i=0;c.moving&&i<100;i++) step()
  assert.equal(c.moving,false)
  // The final tick keeps every card at its painted final pose and releases only a few.
  const remaining=held()
  assert.ok(remaining>3,'the flight window keeps several held cards after the final tick: '+remaining)
  const seen=[remaining]
  for(let i=0;held()&&i<60;i++){step();seen.push(held())}
  assert.equal(held(),0)
  const drops=seen.map((n,i)=>n-seen[i+1]).filter(n=>!Number.isNaN(n))
  assert.ok(drops.length>=2,'the static layout returns over several frames: '+seen)
  assert.ok(drops.every(n=>n>0&&n<=3),'at most three cards are released per frame: '+drops)
  assert.ok(c.cells.every(x=>x.box===c.plane.boxes.get(x.id)||feedSameSlot(x.box,c.plane.boxes.get(x.id))),'every released card rests at its plane slot')
  settle()
  // #859: draining the tail from onDidScroll exposed the old columns for a frame.
  // Keep the original reason for draining it: no stale card after scrolling.
  feed.mode='waterfall';c.changed()
  for(let i=0;c.moving&&i<100;i++) step()
  assert.ok(held()>0,'cards are still held right after the final tick: '+held())
  const pending=c.settling.slice()
  runtime.y+=200
  c.scroll(0)
  close(c.scrollY,runtime.y)
  assert.deepEqual(Array.from(c.settling,x=>x.id),Array.from(pending,x=>x.id))
  for(const id of c.plane.window(runtime.y,c.viewportHeight)){
    const pose=c.livePose(id),end=c.plane.boxes.get(id)
    assert.ok(Math.abs(pose.x-end.x)<.01&&Math.abs(pose.y-end.y)<.01)
  }
  settle()
  assert.equal(held(),0)
})

test('a fling can cross both ends of the retained window between settle frames',()=>{
  const {c,runtime,step,settle,cell}=fixture('waterfall')
  settle()
  c.beginPinch(182.29,358);c.updatePinch(1.2381);c.changed()
  for(let i=0;c.moving&&i<100;i++)step()
  const pending=c.settling.slice(),base=runtime.y
  const held=pending.filter(card=>card.rig.active)
  const deferred=pending.find(card=>!card.rig.active&&card.box.y!==c.plane.boxes.get(card.id).y)
  assert.ok(deferred&&held.length)
  const oldBases=held.map(card=>[card.rig.host.baseX,card.rig.host.baseY])
  const ranges=[],scrolls=[]
  c.range=''
  let pages=0
  c.onScrollIndex=(a,b)=>ranges.push([a,b])
  c.onDidScroll=y=>scrolls.push(y)
  c.canStartBottomRefresh=()=>true
  c.onLoad=()=>pages++
  const end=c.plane.boxes.get(deferred.id)
  const reverse=end.y+end.coverHeight/2-c.viewportHeight/2
  const bottom=c.plane.height-c.viewportHeight
  for(const y of [base+5,bottom,reverse,base+c.viewportHeight]){
    runtime.y=y;c.scroll(2)
    close(c.scrollY,y);close(scrolls.at(-1),y)
    assert.equal(c.settling.length,pending.length)
    for(const card of pending)assert.equal(cell(card.id),card)
    assert.deepEqual(held.map(card=>[card.rig.host.baseX,card.rig.host.baseY]),oldBases)
    const visible=c.plane.window(y,c.viewportHeight)
    const indices=visible.map(id=>c.indices.get(id))
    assert.deepEqual(ranges.at(-1),[Math.min(...indices),Math.max(...indices)])
    if(y===reverse)assert.ok(visible.includes(deferred.id))
    for(const id of visible){
      const pose=c.livePose(id),target=c.plane.boxes.get(id)
      assert.ok(cell(id)&&pose)
      // Mixed ink keeps its established last sample until the layout handoff.
      // Fresh and deferred static cards must already be at the exact slot.
      const card=cell(id)
      assert.equal(c.cellRigActive(card),held.includes(card))
      const expected=held.includes(card)&&(card.box.ink||target.ink)?
        GalleryFeedPlane.feedInterpolate(card.box,target,1-1e-6):target
      for(const k of ['x','y','coverWidth','coverHeight']){
        close(pose[k],expected[k])
        close(card.rig.liveBox[k],expected[k])
      }
    }
    const focus=c.center()
    assert.ok(visible.includes(focus.id))
    for(const card of pending){
      const pose=c.livePose(card.id)
      if(pose.y<y+c.viewportHeight&&pose.y+pose.height>y)assert.ok(visible.includes(card.id))
    }
  }
  assert.equal(pages,1)
  assert.equal(scrolls.length,4)
  step()
  assert.equal(c.settling.length,pending.length-3)
  settle()
  // FeedPlane enumerates lanes, Canvas publishes in data order.
  assert.deepEqual(Array.from(c.cells,card=>card.id),
    Array.from(c.plane.window(runtime.y,c.viewportHeight,c.viewportHeight)).sort((a,b)=>c.indices.get(a)-c.indices.get(b)))
})

test('failed synchronous publication preserves the untouched tail and propagates the error',()=>{
  const {c,step,settle}=fixture('waterfall')
  settle()
  c.beginPinch(182.29,358);c.updatePinch(1.2381);c.changed()
  for(let i=0;c.moving&&i<100;i++)step()
  const pending=c.settling.slice()
  const release=c.releaseCell.bind(c),error=new Error('interrupted publication')
  let count=0
  c.releaseCell=(...args)=>{if(count++===1)throw error;release(...args)}
  try{assert.throws(()=>step(),e=>e===error)}finally{c.releaseCell=release}
  assert.equal(c.settling.length,pending.length-1)
  assert.equal(c.settling[0],pending[1])
  assert.ok(!pending[0].inMotion)
  c.surfaceSized(c.viewportWidth-8,c.viewportHeight)
  settle()
  assert.ok(pending.every(card=>!card.inMotion&&!card.rig.active))
})

test('settled cards hand off the whole pose, even without a static modifier callback',()=>{
  for(const action of ['batch','fling','resize','menu']){
    const {c,feed,runtime,step,settle}=fixture('waterfall')
    settle()
    if(action==='menu'){feed.mode='coverWall';c.changed()}
    else{c.beginPinch(182.29,358);c.updatePinch(1.2381);c.changed()}
    // Offstage inMotion cards consume batch slots too, even without a rig.
    const cards=c.cells.filter(card=>card.inMotion||card.rig.active)
    const published=new Set(),batches=[],early=[]
    const hosts=cards.filter(card=>c.cellRigActive(card)).map(card=>{
      const rig=card.rig
      const host={}
      for(const name of ['host','cover','captionSurface','staticCaption']){
        const sink=new Proxy({}, {get:(_,prop)=>value=>{
          if(!rig.active&&!published.has(card))early.push([card.id,name,prop])
          if(!rig.active&&prop==='translate')host[name]=[value.x,value.y]
        }})
        rig[name].attribute=sink
        rig[name].initializeModifier(sink)
      }
      return host
    })
    const sync=mockArkUi.UIUtils.applySync
    mockArkUi.UIUtils.applySync=publish=>{
      publish()
      const group=cards.filter(card=>!card.inMotion&&!published.has(card))
      if(group.length)batches.push(group.length)
      for(const card of group)published.add(card)
    }
    try{
      for(let i=0;c.moving&&i<100;i++)step()
      assert.ok(hosts.length>0&&!c.moving&&c.settling.length)
      if(action==='fling'){
        runtime.y+=5
        c.scroll(2)
        close(c.scrollY,runtime.y)
        assert.equal(batches.length,1)
        settle()
      }else if(action==='resize')c.surfaceSized(c.viewportWidth-8,c.viewportHeight)
      else settle()
      assert.deepEqual(early.slice(0,1),[],action+' wrote to the old layout')
      assert.equal(published.size,cards.length)
      assert.equal(batches.length,action==='resize'?2:Math.ceil(cards.length/3))
      for(const host of hosts){
        for(const key of ['host','cover','captionSurface','staticCaption'])
          assert.deepEqual(host[key],[0,0],action+' left a stale '+key)
      }
    }finally{mockArkUi.UIUtils.applySync=sync}
    settle()
  }
})

test('R124 pre-arms inside the publish transaction for a scrolled mode switch',()=>{
  const {c,feed,step,settle,runtime}=fixture('waterfall')
  runtime.y=900
  c.scroll(0)
  const armed=new Map()
  const arm=c.armCellRig.bind(c)
  c.armCellRig=(cell,...rest)=>{
    arm(cell,...rest)
    armed.set(cell.id,(armed.get(cell.id)??0)+1)
  }
  // A card armed before publish() ends is built once, directly in rig mode.
  let built=0
  const window=c.window.bind(c)
  c.window=(...args)=>{
    const out=window(...args)
    built++
    return out
  }
  const publish=c.armWindow.bind(c)
  c.armWindow=(...args)=>{
    assert.equal(built,1,'rigs are armed after the window is built, before publish() returns')
    publish(...args)
  }
  feed.mode='list';c.changed()
  assert.equal(built,1)
  assert.ok(c.cells.some(cell=>cell.rig.active),'visible cards are armed before the first frame')
  for(const count of armed.values()) assert.equal(count,1,'each card is armed exactly once')
  assert.notEqual(runtime.y,900,'the switch moved the scroll origin')
  settle()
})

test('R124 isListFlight moves staticCaption with ink.metaX/metaY and gates the single star on a rated waterfall end',()=>{
  const listBox={x:12,y:100,width:366,height:140,insetX:0,insetY:0,coverWidth:96,coverHeight:140,imageWidth:96,imageHeight:140,mode:'list',textX:96,textY:0}
  listBox.ink={...GalleryFeedPlane.feedInk(listBox,0,0),surfaceHeight:140,tags:[{x:104,y:60,size:10,alpha:1}],note:{x:104,y:40,size:10,alpha:1},rating:{x:104,y:110,size:16,alpha:1},category:{x:104,y:125,size:10,alpha:1}}
  const wfBox={x:6,y:200,width:180,height:300,insetX:0,insetY:0,coverWidth:180,coverHeight:220,imageWidth:180,imageHeight:220,mode:'waterfall',textX:0,textY:228}
  wfBox.ink={...GalleryFeedPlane.feedInk(wfBox,0,0),surfaceHeight:72,tags:[{x:8,y:260,size:10,alpha:0.5}],note:{x:8,y:248,size:10,alpha:0.5}}
  const metrics={categoryWidth:36,categoryHeight:14,pagesWidth:24,pagesHeight:12}
  const rig=new GalleryFeedMotionRig.FeedCardRig()
  rig.arm(listBox,wfBox,false,'#222',{},metrics,false)
  const mid=GalleryFeedPlane.feedInterpolate(listBox,wfBox,0.5)
  rig.apply(mid)
  assert.ok(Math.abs(rig.staticCaption.tx-mid.ink.metaX)<1e-3,'staticCaption.tx must track ink.metaX in listFlight')
  const gap=Math.max(0,mid.textY-mid.coverHeight-mid.insetY)
  assert.ok(Math.abs(rig.staticCaption.ty-mid.ink.metaY)<1e-3,'R127: staticCaption.ty must anchor at real content origin ink.metaY (no -gap jump)')
  assert.ok(Math.abs(rig.captionSurface.ty-(mid.ink.metaY-gap))<1e-3,'R127: captionSurface extends upward by gap independently')
  assert.equal(rig.staticCaption.alpha,1,'staticCaption opacity must stay 1 in listFlight')
  // The waterfall end shows no star for this work: the row cluster fades in, the single glyph never paints.
  assert.equal(rig.hasStar,false)
  assert.equal(rig.ratingRegular.alpha,0)
  close(rig.ratingRow.alpha,mid.ink.simple+mid.ink.list)
  // A rated waterfall end hands its single star over to the row cluster.
  const rated={...wfBox,ink:{...wfBox.ink,rating:{x:8,y:222,size:12,alpha:1},value:{x:24,y:222,size:10,alpha:1}}}
  const star=new GalleryFeedMotionRig.FeedCardRig()
  star.arm(listBox,rated,false,'#222',{},metrics,false,true)
  const half=GalleryFeedPlane.feedInterpolate(listBox,rated,0.5)
  star.apply(half)
  assert.equal(star.hasStar,true)
  close(star.ratingRegular.alpha,half.ink.regular*half.ink.rating.alpha)
  close(star.ratingRow.alpha,half.ink.simple+half.ink.list)
  star.apply(GalleryFeedPlane.feedInterpolate(listBox,rated,1-1e-9))
  close(star.ratingRegular.alpha,1)
  close(star.ratingRow.alpha,0)
})

test('R124 pinch shrink centers coverOverlay inside the clipped cover and sizes staticCaption to the target width',()=>{
  const twoCol={x:6,y:100,width:180,height:300,insetX:0,insetY:0,coverWidth:180,coverHeight:220,imageWidth:180,imageHeight:220,mode:'waterfall',textX:0,textY:228}
  const threeCol={x:4,y:100,width:116,height:210,insetX:0,insetY:0,coverWidth:116,coverHeight:142,imageWidth:116,imageHeight:142,mode:'waterfall',textX:0,textY:150}
  twoCol.ink=GalleryFeedPlane.feedInk(twoCol,0,0)
  threeCol.ink=GalleryFeedPlane.feedInk(threeCol,0,0)
  const metrics={categoryWidth:36,categoryHeight:14,pagesWidth:24,pagesHeight:12}
  const rig=new GalleryFeedMotionRig.FeedCardRig()
  const changed=rig.arm(twoCol,threeCol,false,'#222',{},metrics,false)
  assert.equal(changed,true)
  assert.equal(rig.baseMetaW,twoCol.ink.metaWidth,'backing surface retains max extent')
  assert.equal(rig.staticCaptionW,threeCol.ink.metaWidth,'staticCaption lays out at target 3-col width so right-aligned text cannot bleed onto neighbor')
  rig.apply(threeCol)
  close(rig.coverOverlay.tx,(threeCol.coverWidth-twoCol.coverWidth)/2)
  close(rig.coverOverlay.ty,(threeCol.coverHeight-twoCol.coverHeight)/2)
  // Reversing back to 2-col reuses the mounted rig without rebuilding and grows staticCaptionW.
  const revChanged=rig.arm(threeCol,twoCol,false,'#222',{},metrics,true)
  assert.equal(revChanged,false)
  assert.equal(rig.staticCaptionW,twoCol.ink.metaWidth)
  rig.apply(twoCol)
  close(rig.coverOverlay.tx,0)
  close(rig.coverOverlay.ty,0)
  rig.reset()
  close(rig.coverOverlay.tx,0)
  close(rig.coverOverlay.ty,0)
})

test('201 #831/#837 tagged waterfall uses its moving inner width and one native title slot in both directions',()=>{
  const {feedInk,feedInterpolate}=GalleryFeedPlane
  const {c}=fixture('waterfall')
  const {SPACE_SM:pad,SPACE_XS:gap}=ThemeConstants.ThemeConstants
  const {FeedCaption}=module('components/GalleryFeedCard',{...base,GalleryFeedPlane,GalleryFeedMotionRig,
    GalleryListReorderState:{connectGalleryListReorder:()=>({})}},'  onPlaceChildren(')
  // Recorded cover boxes and intermediate widths. The line boxes are controlled
  // inputs: #831 still has two lines when the destination already fits one.
  const box=(w,h,lines)=>{
    const b={x:0,y:0,width:w,height:h+145,coverWidth:w,coverHeight:h,imageWidth:w,imageHeight:h,
      insetX:0,insetY:0,textX:0,textY:h+pad,mode:'waterfall'}
    const ink=b.ink=feedInk(b,14,0)
    ink.line=18
    ink.runHeight=lines*ink.line
    ink.runs=[{value:'Yamato level',x:0,y:0,alpha:1},
      {value:'3199',x:lines===1?90:0,y:(lines-1)*ink.line,alpha:1}]
    ink.tags=[0,1].map(i=>({x:ink.x,y:ink.y+lines*ink.line+gap+i*26,size:12,alpha:1}))
    return b
  }
  for(const lines of [2,3]){
    const narrow=box(113.5,lines===2?160.3:84.1,lines)
    const wide=box(173.3,lines===2?244.8:128.4,lines===2?1:3)
    const cell=new GalleryFeedCard.FeedCell('9',narrow,'',{gid:'9'})
    const rig=cell.rig
    c.armCellRig(cell,narrow,wide,undefined,false)
    const caption=new FeedCaption()
    caption.measurement=''
    caption.available=rig.staticCaptionW
    caption.flow=rig.flowingTags?rig.tagClip:undefined
    const bases=rig.titleRuns.map(u=>u.baseY-rig.fieldBaseMetaY)
    const attr={},writes={}
    for(const name of ['width','height','constraintSize','translate','scale','opacity','zIndex','clipShape']){
      attr[name]=v=>{writes[name]=v}
    }
    for(const u of [rig.tagClip,rig.title]){
      u.attribute=attr
      u.initializeModifier(attr)
    }
    const check=pose=>{
      rig.apply(pose)
      const ink=pose.ink
      const actual=caption.onMeasureSize({},[{measure:o=>({width:o.maxWidth,height:120})}],{})
      close(actual.width-2*pad,ink.width)
      close(writes.width,actual.width)
      for(const [i,span] of ink.runs.entries()) {
        close(bases[i]+(rig.titleRuns[i].ty-rig.titleRuns[i].baseY-rig.titleRuns[i].originY),ink.y+span.y-ink.metaY)
      }
      const last=Math.max(...ink.runs.map(run=>run.y+ink.line))
      close(writes.constraintSize?.minHeight??(lines===2?1:3)*ink.line,last)
      close(writes.constraintSize.maxHeight,last)
      assert.equal(rig.title.alpha,0)
      assert.equal(rig.tags.some(tag=>tag.hasTx),false,'the native strip cannot be translated again per chip')
      close(rig.tagClip.clipSpec.width,pose.width-pad)
    }
    // Canvas arms and finishes just inside the flight, then hands off to static layout.
    check(cell.flightBox)
    for(const w of [114.7,122.5,127.4,141.8]) check(feedInterpolate(narrow,wide,(w-narrow.width)/(wide.width-narrow.width)))
    check(feedInterpolate(narrow,wide,1-1e-6))
    const mid=feedInterpolate(narrow,wide,.4)
    c.armCellRig(cell,mid,narrow,undefined,true)
    check(feedInterpolate(mid,narrow,.5))
    c.releaseCell(cell,narrow)
    assert.equal(rig.tagClip.hasSize,false)
    assert.equal(writes.constraintSize.minHeight,undefined,'release restores natural title height')
  }
})

function titleMeasurement(TitleNode){
  const state=module('state/GalleryDetailTransitionState',{'@kit.ArkGraphics2D':{
    text:{RectWidthStyle:{TIGHT:0},RectHeightStyle:{TIGHT:0}}}},'// Full, unellipsized')
  const {measureTitleRuns}=module('components/GalleryFeedCard',{...base,GalleryFeedPlane,GalleryFeedMotionRig,
    GalleryDetailTransitionState:state,'@kit.ArkUI':{...mockArkUi,BuilderNode:TitleNode}},'@ComponentV2',
    {TextController:class {getLayoutManager(){return this.layout}}})
  return measureTitleRuns
}

test('menu waterfall titles cross the cover in card coordinates, including a live reversal',()=>{
  // Same-width landscape work with tags. Model only native line and glyph metrics.
  class TitleNode {
    build(_,input){
      const n=input.ink.lines, stride=n===2?4:5
      input.controller.layout={getLineCount:()=>n,getLineMetrics:i=>({startIndex:i*stride,left:0,width:70,height:56}),
        getGlyphPositionAtCoordinate:()=>({position:n*stride-1}),
        getRectsForRange:({start})=>[{rect:{left:(start%stride)*10}}]}
    }
    getFrameNode(){return {measure(){},layout(){}}}
    dispose(){}
  }
  const measureTitleRuns=titleMeasurement(TitleNode)
  for(const from of ['waterfall','waterfallCompact'])for(const value of ['Hi','abcdefghijklmnop']){
    const {c,feed,list,cell,step,settle,runtime}=fixture(from,measureTitleRuns)
    const to=from==='waterfall'?'waterfallCompact':'waterfall',id='4417407'
    list.setWidthFor(to,110)
    feed.rows.get(id).title=()=>value
    const ui=c.getUIContext(),m=ui.getMeasureUtils()
    c.getUIContext=()=>({...ui,getMeasureUtils:()=>({measureTextSize:o=>o.textContent===value?
      {width:80,height:56*(value.length>2&&o.constraintWidth?(o.maxLines??4):1)}:m.measureTextSize(o)})})
    const target=cell(id),rig=target.rig
    const check=ink=>{
      assert.equal(cell(id),target)
      const runs=value==='Hi'?[]:['abcd','e','fg','hij','klmn','…']
      assert.deepEqual(Array.from(rig.titleRunTexts),runs)
      const fields=runs.length?rig.titleRuns:[rig.title]
      fields.forEach((field,i)=>{
        const span=ink.runs?.[i]
        assert.ok(field.zIdx>rig.cover.zIdx)
        close(field.tx-field.originX,ink.x+(span?.x??0))
        close(field.ty-field.originY,ink.y+(span?.y??0))
        close(field.alpha,i===3||i===4?1-ink.compact:1)
      })
      assert.equal(target.cardTitle,true,from+' → '+to+' '+value)
      close(rig.compactOverlay.alpha,ink.compact)
    }
    feed.mode=to;c.changed()
    check(target.flightBox.ink)
    for(let i=0;i<22;i++)step()
    const mid=rig.liveBox.ink
    assert.ok(mid.compact>0&&mid.compact<1)
    check(mid)
    feed.mode=from;c.changed()
    close(rig.liveBox.ink.y,mid.y)
    check(target.flightBox.ink)
    for(let i=0;i<5;i++)step()
    check(rig.liveBox.ink)
    settle()
    assert.equal(target.cardTitle,false)
    assert.equal(target.mode,from)
    runtime.animated=false
    feed.mode=to;c.changed()
    assert.equal(target.cardTitle,false)
    assert.equal(target.mode,to)
  }
})

test('201 #565/#669 waterfall tag rows follow measured line boxes, including a reversal during truncation',()=>{
  const {feedInk,feedInterpolate}=GalleryFeedPlane
  const {c}=fixture('waterfall')
  // Only the layout service is modelled. Production creates the missing
  // segments, pairs and caches them, arms the cell and writes its Text slot.
  const line=16, value='abcdefghijkl'
  const ui={vp2px:x=>x,px2vp:x=>x,getMeasureUtils:()=>({
    measureTextSize:o=>({height:o.constraintWidth?line*4:line})})}
  const layouts=new Map()
  class TitleNode {
    build(_,input){input.controller.layout=layouts.get(input.ink.width)}
    getFrameNode(){return {measure(){},layout(){}}}
    dispose(){}
  }
  const measureTitleRuns=titleMeasurement(TitleNode)
  const box=(width,lines)=>{
    const height=width*1.414
    const b={mode:'waterfall',x:0,y:0,width,height:height+150,coverWidth:width,coverHeight:height,
      imageWidth:width,imageHeight:height,textX:0,textY:height+8,insetX:0,insetY:0}
    const ink=b.ink=feedInk(b,14,0)
    ink.line=line
    ink.tags=[{x:ink.x,y:ink.y+lines*line+4,size:12,alpha:1}]
    layouts.set(ink.width,{getLineCount:()=>lines,getLineMetrics:i=>({startIndex:i*3,left:0,width:70,height:line}),
      getGlyphPositionAtCoordinate:()=>({position:9}),getRectsForRange:()=>[{rect:{left:0}}]})
    return b
  }
  for(const [a,b] of [[2,3],[3,2],[1,3],[3,1],[2,2]]){
    const cache=new Map()
    const from=()=>box(a<=b?173.3:113.5,a),to=()=>box(a<=b?113.5:173.3,b)
    const first=from(),last=to()
    measureTitleRuns(ui,value,first.ink,last.ink,cache,'36')
    assert.equal(cache.size,1)
    for(const [t,rows] of [[0,a],[1,b]]){
      const ink=feedInterpolate(first,last,t).ink
      close(Math.max(...ink.runs.filter(r=>r.alpha===1).map(r=>r.y+ink.line)),rows*line)
    }
    const cell=new GalleryFeedCard.FeedCell('36',first,'',{gid:'36'})
    const rig=cell.rig
    c.armCellRig(cell,first,last,undefined,false)
    let slot
    const attr={constraintSize:v=>slot=v,translate(){},scale(){},opacity(){},zIndex(){}}
    rig.title.attribute=attr
    rig.title.initializeModifier(attr)
    const check=(pose,rows)=>{
      rig.apply(pose)
      close(slot.minHeight,rows*line)
      close(slot.maxHeight,rows*line)
    }
    check(cell.flightBox,a+(b-a)*1e-6)
    for(const t of [1e-9,.25,.5,.75,1-1e-6]) check(feedInterpolate(first,last,t),a+(b-a)*t)
    const live=feedInterpolate(first,last,.4),dest=from()
    measureTitleRuns(ui,value,live.ink,dest.ink)
    const owner=rig.title
    c.armCellRig(cell,live,dest,undefined,true)
    assert.equal(rig.title,owner)
    for(const t of [1e-6,.5,1-1e-6]) check(feedInterpolate(live,dest,t),a+(b-a)*.4*(1-t))
    c.releaseCell(cell,dest)
    assert.equal(slot.minHeight,undefined)
    assert.equal(slot.maxHeight,undefined)
    const warm=from(),end=to()
    measureTitleRuns(ui,value,warm.ink,end.ink,cache,'36')
    c.armCellRig(cell,warm,end,undefined,false)
    rig.title.attribute=attr
    rig.title.initializeModifier(attr)
    check(feedInterpolate(warm,end,.25),a+(b-a)*.25)
  }
})

test('waterfall tag flight keeps chips natural and clips the whole tag area at the live caption boundary',()=>{
  const {FeedPlane,feedInk,feedInterpolate}=GalleryFeedPlane
  const {FeedCardRig}=GalleryFeedMotionRig
  const metrics={categoryWidth:36,categoryHeight:14,pagesWidth:24,pagesHeight:12}
  const work=[{id:'1',source:0.5,ratio:0.5,caption:110}]
  const two=new FeedPlane(work,'waterfall',420,2,0,0).boxes.get('1')
  const three=new FeedPlane(work,'waterfall',420,3,0,0).boxes.get('1')
  const ti=feedInk(two,0,0),hi=feedInk(three,0,0)
  two.ink={...ti,surfaceHeight:96,tags:[
    {x:ti.x,y:two.textY+34,size:12,alpha:1},
    {x:ti.x+86,y:two.textY+34,size:12,alpha:1},
    {x:ti.x,y:two.textY+54,size:12,alpha:1}]}
  three.ink={...hi,surfaceHeight:118,tags:[
    {x:hi.x,y:three.textY+34,size:12,alpha:1},
    {x:hi.x+74,y:three.textY+34,size:12,alpha:1},
    {x:hi.x,y:three.textY+54,size:12,alpha:1}]}
  const rig=new FeedCardRig()
  rig.arm(two,three,false,'#ffffff',{},metrics)
  close(rig.tagClip.clipSpec.width,two.ink.x-two.ink.metaX+two.ink.width)
  close(rig.tagClip.clipSpec.height,two.ink.surfaceHeight)
  assert.equal(rig.tags[0].hasMaxW,false)
  const mid=feedInterpolate(two,three,0.5)
  rig.apply(mid)
  assert.equal(rig.tags[0].hasMaxW,false,'flight chips must not carry a per-chip maxWidth')
  assert.equal(rig.tags[1].hasMaxW,false)
  assert.equal(rig.tagClip.hasClip,true,'the whole tag area owns the live clip')
  close(rig.tagClip.clipSpec.width,mid.ink.x-mid.ink.metaX+mid.ink.width)
  close(rig.tagClip.clipSpec.height,mid.ink.surfaceHeight)
  assert.deepEqual([rig.tagClip.clipSpec.topLeft,rig.tagClip.clipSpec.topRight,
    rig.tagClip.clipSpec.bottomLeft,rig.tagClip.clipSpec.bottomRight],[0,0,0,0])
  close(rig.tagClip.renderWidth(0),mid.ink.metaWidth)
  assert.equal(rig.tags[0].hasTx||rig.tags[1].hasTx,false,'native rows keep their own origins')
  const back=feedInterpolate(mid,two,0.5)
  rig.apply(back)
  close(rig.tagClip.clipSpec.width,back.ink.x-back.ink.metaX+back.ink.width)
  close(rig.tagClip.clipSpec.height,back.ink.surfaceHeight)
  assert.equal(rig.tags[0].hasMaxW,false)
  rig.reset(two)
  assert.equal(rig.tagClip.hasClip,false,'reset clears the flight-only tag clip')

  const list=new FeedPlane([{id:'1',source:0.5,ratio:0.5,caption:180}],'list',420,1,0,0).boxes.get('1')
  const li=feedInk(list,0,0)
  list.ink={...li,surfaceHeight:list.height,tags:[
    {x:li.x,y:list.textY+40,size:12,alpha:1},
    {x:li.x+86,y:list.textY+40,size:12,alpha:1}]}
  const rig2=new FeedCardRig()
  rig2.arm(two,list,false,'#ffffff',{},metrics)
  const across=feedInterpolate(two,list,0.5)
  rig2.apply(across)
  close(rig2.tagClip.clipSpec.width,across.ink.x-across.ink.metaX+across.ink.width)
  close(rig2.tagClip.clipSpec.height,across.ink.surfaceHeight)
  assert.equal(rig2.tags[0].hasMaxW,false)
  close(rig2.tags[0].tx,across.ink.tags[0].x-across.ink.metaX)
  close(rig2.tags[1].tx,across.ink.tags[1].x-across.ink.metaX)
  assert.ok(rig2.tagClip.clipSpec.width<rig2.baseMetaW,'clip follows the live caption boundary, not the reserved peak width')
})

test('real caption tag updaters rebase on the retained static layout and refresh when rearmed',()=>{
  const {FeedPlane,feedInk,feedInterpolate}=GalleryFeedPlane
  const {FeedCardRig}=GalleryFeedMotionRig
  const metrics={categoryWidth:36,categoryHeight:14,pagesWidth:24,pagesHeight:12}
  const work=[{id:'1',source:0.5,ratio:0.5,caption:110}]
  const two=new FeedPlane(work,'waterfall',420,2,0,0).boxes.get('1')
  const three=new FeedPlane(work,'waterfall',420,3,0,0).boxes.get('1')
  const ti=feedInk(two,0,0),hi=feedInk(three,0,0)
  two.ink={...ti,surfaceHeight:96,tags:[
    {x:ti.x,y:two.textY+34,size:12,alpha:1},
    {x:ti.x+86,y:two.textY+34,size:12,alpha:1}]}
  three.ink={...hi,surfaceHeight:118,tags:[
    {x:hi.x,y:three.textY+54,size:12,alpha:1},
    {x:hi.x+74,y:three.textY+54,size:12,alpha:1}]}
  // Mixed grid -> waterfall still has two field owners even though its
  // interpolated mode already says waterfall. Only a pure resize uses flow.
  const grid=new FeedPlane(work,'grid',420,3,0,0).boxes.get('1')
  grid.ink=feedInk(grid,0,0)
  const mixed=feedInterpolate(grid,two,.8)
  const returning=feedInterpolate(mixed,three,.5)
  const rig=new FeedCardRig()
  rig.arm(mixed,three,false,'#ffffff',{},metrics)
  assert.equal(rig.tagLayoutMode,'waterfall')
  const writes=[]
  const attr={
    translate:v=>writes.push([v.x,v.y]),
    opacity(){},scale(){},rotate(){},fontColor(){},fontWeight(){},lineHeight(){},width(){},
    constraintSize(){},textAlign(){},zIndex(){},
  }
  const firstUpdater=rig.tags[0]
  firstUpdater.attribute=attr
  firstUpdater.initializeModifier(attr)
  close(firstUpdater.baseX,three.ink.tags[0].x-three.ink.metaX)
  close(firstUpdater.baseY,three.ink.tags[0].y-three.ink.metaY)
  const initial=writes.at(-1)
  close(initial[0],(mixed.ink.tags[0].x-mixed.ink.metaX)-(three.ink.tags[0].x-three.ink.metaX))
  close(initial[1],(mixed.ink.tags[0].y-mixed.ink.metaY)-(three.ink.tags[0].y-three.ink.metaY))
  writes.length=0
  const mid=returning
  rig.apply(mid)
  close(writes.at(-1)[0],(mid.ink.tags[0].x-mid.ink.metaX)-(three.ink.tags[0].x-three.ink.metaX))
  // Fast reversal reuses the same mounted updaters but rebases them when the
  // retained static caption grows to the new target width.
  rig.arm(returning,two,false,'#ffffff',{},metrics,true)
  assert.equal(rig.tags[0],firstUpdater,'in-place reversal must keep the mounted tag updater')
  close(firstUpdater.baseX,two.ink.tags[0].x-two.ink.metaX)
  rig.apply(returning)
  close(writes.at(-1)[0],(returning.ink.tags[0].x-returning.ink.metaX)-(two.ink.tags[0].x-two.ink.metaX))
  // A shape-changing rearm refreshes the binding instead of leaving a keyed
  // node on the previous updater object.
  const oldUpdater=rig.tags[0]
  const oldTx=oldUpdater.tx
  rig.arm(mixed,three,false,'#ffffff',{},metrics,false)
  assert.notEqual(rig.tags[0],oldUpdater,'new flight must bind fresh tag updaters')
  rig.apply(mid)
  assert.equal(oldUpdater.tx,oldTx,'detached updater must receive no new frame values')
  close(rig.tags[0].baseX,three.ink.tags[0].x-three.ink.metaX)
  rig.tagClip.setClipRect({width:10,height:10,topLeft:0,topRight:0,bottomLeft:0,bottomRight:0})
  rig.reset(two)
  assert.equal(rig.tagLayoutMode,'')
  assert.equal(rig.tagClip.hasClip,false)
  assert.equal(rig.tags[0].hasTx,false)
  assert.equal(rig.tags[0].baseX,0)
})

test('real caption title/date/author/footer updaters follow live ink from the retained layout base and reset cleanly',()=>{
  const {FeedPlane,feedInk,feedInterpolate}=GalleryFeedPlane
  const {FeedCardRig}=GalleryFeedMotionRig
  const metrics={categoryWidth:36,categoryHeight:14,pagesWidth:24,pagesHeight:12}
  const list=new FeedPlane([{id:'1',source:0.5,ratio:0.5,caption:140}],'list',420,1,0,0).boxes.get('1')
  const wf=new FeedPlane([{id:'1',source:0.5,ratio:0.5,caption:120}],'waterfall',420,2,0,0).boxes.get('1')
  const li=feedInk(list,0,0),wi=feedInk(wf,0,0)
  list.ink={...li,date:{x:li.x+60,y:li.y+70,size:12,alpha:1},author:{x:li.x,y:li.y+30,size:12,alpha:1},
    pages:{x:li.x+100,y:li.y+80,size:12,alpha:1}}
  wf.ink={...wi,date:{x:wi.x+40,y:wi.y+18,size:12,alpha:1},
    pages:{x:wi.x+90,y:wi.y+70,size:12,alpha:1}}
  const rig=new FeedCardRig()
  rig.arm(list,wf,false,'#ffffff',{},metrics)
  const writes={title:[],date:[],author:[],pages:[]}
  const attach=(name,updater)=>{
    const attr={translate:v=>writes[name].push(['translate',v.x,v.y]),scale(){},rotate(){},opacity(){},zIndex(){},
      fontColor(){},fontWeight(){},lineHeight(){},width(){},constraintSize(){},textAlign(){}}
    updater.attribute=attr
    updater.initializeModifier(attr)
  }
  attach('title',rig.title);attach('date',rig.date);attach('author',rig.author);attach('pages',rig.pages)
  const mid=feedInterpolate(list,wf,0.5)
  rig.apply(mid)
  // The real component retains its endpoint flow base inside the moving
  // wrapper; each write lands on the live ink minus that base, not on the
  // absolute card coordinate again.
  const expected=(inkField,baseField)=>[
    (inkField.x-mid.ink.metaX)-(baseField.x-wf.ink.metaX),
    (inkField.y-mid.ink.metaY)-(baseField.y-wf.ink.metaY),
  ]
  const check=(name,inkField,baseField)=>{
    const last=writes[name].filter(w=>w[0]==='translate').at(-1)
    const want=expected(inkField,baseField)
    close(last[1],want[0]);close(last[2],want[1])
  }
  check('title',{x:mid.ink.x,y:mid.ink.y},{x:wf.ink.x,y:wf.ink.y})
  check('date',mid.ink.date,wf.ink.date)
  check('author',mid.ink.author,list.ink.author)
  check('pages',mid.ink.pages,wf.ink.pages)
  rig.reset(wf)
  for(const name of ['title','date','author','pages']){
    const last=writes[name].at(-1)
    assert.deepEqual([last[0],last[1],last[2]],['translate',0,0],name+' must reset to its flow layout')
  }
  assert.equal(rig.date.originX,0)
  assert.equal(rig.date.originY,0)
})

test('rotation hold keeps the real caption route and natural height available without another event',()=>{
  const {c,feed,step,cell}=fixture('waterfall')
  const row=feed.rows.get('4417407')
  row.simpleTags=[1,2]
  c.beginPinch(95,1587/3.5)
  c.updatePinch(1.4)
  c.changed()
  for(let i=0;i<6;i++)step()
  const target=cell('4417407')
  assert.ok(target && target.rig.active)
  c.surfaceSized(c.viewportHeight,c.viewportWidth)
  assert.equal(target.holdHeading,true)
  assert.equal(target.inMotion,false)
  assert.equal(target.rig.active,false)
  assert.equal(target.rig.tagLayoutMode,'')
  assert.equal(target.rig.tagClip.hasClip,false)
  assert.equal(GalleryFeedCard.feedShowsStaticCaption(false,target.rig.tagLayoutMode,target.mode,false),true)
  assert.equal(GalleryFeedCard.feedCaptionMode(false,target.rig.tagLayoutMode,target.mode),target.mode)
  const measurement=GalleryFeedCard.feedCaptionMeasurementKey(false,target.measureKey,target.mode)
  assert.ok(measurement.length>0,'the real caption must still report its natural height after rotation handoff')
  const firstBox=target.box
  c.surfaceSized(c.viewportWidth-8,c.viewportHeight)
  assert.equal(target.holdHeading,true,'a split window update keeps the handoff state')
  assert.notEqual(target.box,firstBox)
  assert.ok(GalleryFeedCard.feedCaptionMeasurementKey(false,target.measureKey,target.mode).length>0)
  c.changed()
  assert.equal(target.holdHeading,false,'ordinary changed clears the stale hold')
  assert.equal(c.rotationHold,false)
})

test('first scroll and settle after rotation handoff release the hold without dropping the same cell',()=>{
  for(const action of ['scroll','settle']){
    const {c,feed,step,cell,runtime}=fixture('waterfall')
    const row=feed.rows.get('4417407')
    row.simpleTags=[1,2]
    c.beginPinch(95,1587/3.5)
    c.updatePinch(1.4)
    c.changed()
    for(let i=0;i<6;i++)step()
    const target=cell('4417407')
    c.surfaceSized(c.viewportHeight,c.viewportWidth)
    assert.equal(target.holdHeading,true)
    if(action==='scroll'){
      runtime.y+=80
      c.scroll(0)
    } else {
      c.settleStep()
    }
    assert.equal(target.holdHeading,false,action+' must clear the hold')
    assert.equal(c.rotationHold,false)
    assert.ok(c.cells.every(item=>!item.holdHeading))
    assert.equal(cell('4417407'),target)
  }
})

test('rotation hold leaves the real interactive caption active and compact flights mount one tag source',()=>{
  for(const mode of ['list','simpleList']){
    const {c,feed,step,cell}=fixture('waterfall')
    const row=feed.rows.get('4417407')
    Object.assign(row,{postTime:'2026.01.02',category:'Non-H',fileCount:'12',
      ratingFallBack:4.5,rating:4.5,regular:1,favcat:[],translated:'中文',favNote:'note',
      displayUploader:()=> 'Author',simpleTags:[1,2]})
    feed.mode=mode
    c.changed()
    for(let i=0;i<6;i++)step()
    const target=cell('4417407')
    assert.ok(target && target.rig.active)
    c.surfaceSized(c.viewportHeight,c.viewportWidth)
    assert.equal(target.holdHeading,true)
    assert.equal(target.inMotion,false)
    assert.equal(target.rig.active,false)
    const moving=GalleryFeedCard.feedHeadingMoving(
      target.rigEpoch>=0 && target.inMotion && target.rig.active,
      target.flightBox?.travelling===true,target.box.travelling===true,target.holdHeading)
    assert.equal(moving,false,mode+' hold must show its real caption fields and handlers')
    assert.equal(GalleryFeedCard.feedCaptionMode(false,target.rig.tagLayoutMode,target.mode),target.mode)
    assert.equal(GalleryFeedCard.feedShowsStaticCaption(false,target.rig.tagLayoutMode,target.mode,
      target.mode==='simpleList'),target.mode!=='simpleList')
  }
  assert.equal(GalleryFeedCard.feedHeadingMoving(true,true,false,false),true,
    'active flight still uses its moving caption')

  const {FeedPlane,feedInk}=GalleryFeedPlane
  const {FeedCardRig}=GalleryFeedMotionRig
  const metrics={categoryWidth:36,categoryHeight:14,pagesWidth:24,pagesHeight:12}
  const wf=new FeedPlane([{id:'1',source:0.5,ratio:0.5,caption:90}],'waterfall',420,2,0,0).boxes.get('1')
  const compact=new FeedPlane([{id:'1',source:0.5,ratio:1.4,caption:0}],'waterfallCompact',420,2,0,0).boxes.get('1')
  const grid=new FeedPlane([{id:'1',source:0.5,ratio:0.5,caption:66}],'grid',420,2,0,0).boxes.get('1')
  wf.ink={...feedInk(wf,0,0),tags:[{x:8,y:70,size:10,alpha:1}]}
  compact.ink=feedInk(compact,0,0)
  grid.ink=feedInk(grid,0,0)
  const toCompact=new FeedCardRig()
  toCompact.arm(wf,compact,false,'#ffffff',{},metrics)
  assert.equal(toCompact.rigMode,'waterfallCompact')
  assert.equal(toCompact.tagLayoutMode,'waterfall')
  assert.equal(GalleryFeedCard.feedCaptionMode(true,toCompact.tagLayoutMode,toCompact.rigMode),'waterfall')
  assert.equal(GalleryFeedCard.feedShowsStaticCaption(true,toCompact.tagLayoutMode,toCompact.rigMode,false),true)
  assert.equal(GalleryFeedCard.feedHidesCompactTags(true,true,toCompact.tagLayoutMode),true,
    'waterfall to compact must keep only the real waterfall tags mounted')
  const toWaterfall=new FeedCardRig()
  toWaterfall.arm(compact,wf,false,'#ffffff',{},metrics)
  assert.equal(toWaterfall.tagLayoutMode,'waterfall')
  assert.equal(GalleryFeedCard.feedHidesCompactTags(true,true,toWaterfall.tagLayoutMode),true)
  const gridToCompact=new FeedCardRig()
  gridToCompact.arm(grid,compact,false,'#ffffff',{},metrics)
  assert.equal(gridToCompact.tagLayoutMode,'grid')
  assert.equal(GalleryFeedCard.feedHidesCompactTags(true,true,gridToCompact.tagLayoutMode),false,
    'grid to compact keeps compact tags because grid has no real tag caption')
  assert.equal(GalleryFeedCard.feedHidesCompactTags(false,false,'waterfall'),false,
    'rest compact overlays keep their own tags')
})

test('captionSurface stays the single backing at the live frame width, corners and opacity',()=>{
  const {FeedPlane,feedInk,feedInterpolate,modeCaptionCorners}=GalleryFeedPlane
  const {FeedCardRig}=GalleryFeedMotionRig
  const TC=ThemeConstants.ThemeConstants
  const metrics={categoryWidth:36,categoryHeight:14,pagesWidth:24,pagesHeight:12}
  // Grid -> compact waterfall is a real flight, not a rest compact card: the
  // caption plate must shrink/fade with the live ink rather than exposing
  // the reserved peak box or keeping the static compact's zero opacity.
  const grid=new FeedPlane([{id:'1',source:0.4,ratio:0.4,caption:66}],'grid',364,2,0,0).boxes.get('1')
  const compact=new FeedPlane([{id:'1',source:0.4,ratio:0.4,caption:0}],'waterfallCompact',364,2,0,0).boxes.get('1')
  grid.ink=feedInk(grid,14,40)
  compact.ink=feedInk(compact,0,0)
  const rig=new FeedCardRig()
  rig.arm(grid,compact,false,'#ffffff',{},metrics)
  const mid=feedInterpolate(grid,compact,0.5)
  rig.apply(mid)
  assert.equal(rig.captionSurface.hasClip,true,'compact flight must drive captionSurface clip')
  close(rig.captionSurface.clipSpec.width,mid.ink.metaWidth,'live caption width, not baseMetaW')
  const midCorners=mid.ink.captionCorners??modeCaptionCorners('waterfallCompact')
  close(rig.captionSurface.clipSpec.topLeft,midCorners[0])
  close(rig.captionSurface.clipSpec.topRight,midCorners[1])
  close(rig.captionSurface.clipSpec.bottomLeft,midCorners[2])
  close(rig.captionSurface.clipSpec.bottomRight,midCorners[3])
  close(rig.captionSurface.alpha,mid.ink.tile,'plate fades with the live compact progress')
  assert.ok(rig.captionSurface.alpha<1&&rig.captionSurface.alpha>0)
  // Rotation handoff rests the same surface at the real list row: the right
  // pair keeps its rounded corners instead of a straight inner plate.
  const list=new FeedPlane([{id:'1',source:0.4,ratio:0.4,caption:180}],'list',364,1,0,0).boxes.get('1')
  list.ink=feedInk(list,14,40)
  rig.applyRest(list,false,'#ffffff')
  close(rig.captionSurface.clipSpec.width,list.ink.metaWidth)
  assert.deepEqual(Array.from([rig.captionSurface.clipSpec.topLeft,rig.captionSurface.clipSpec.topRight,
    rig.captionSurface.clipSpec.bottomLeft,rig.captionSurface.clipSpec.bottomRight]),
    [0,TC.RADIUS_MD,0,TC.RADIUS_MD],'list caption plate keeps its right rounded corners')
  close(rig.captionSurface.alpha,1)
})

test('R127 rest cover policies match origin/main 0ca09528 with 1e-3 epsilon and zero-size safety',()=>{
  const {feedModeUsesLetterbox,feedModeIsContain,feedBoxIsContain,modeCoverCorners,modeThumbRadius,modeDetailSourceRadius,FeedPlane}=GalleryFeedPlane
  // WATERFALL_COMPACT: unclamped ratio, always contain=true, NEVER letterboxBackground
  assert.equal(feedModeUsesLetterbox('waterfallCompact'),false)
  assert.equal(feedModeIsContain('waterfallCompact',0.3,100,333),true)
  assert.equal(feedModeIsContain('waterfallCompact',0.7,100,143),true)
  assert.equal(feedModeIsContain('waterfallCompact',2.0,100,50),true)
  for(const m of ['list','simpleList','grid','coverWall','waterfall']){
    assert.equal(feedModeUsesLetterbox(m),true,m+' uses letterboxBackground')
  }
  // r === 0 (missing dimensions) must ALWAYS be Cover, never Infinity >= 2.2
  for(const m of ['list','simpleList','grid','coverWall','waterfall','waterfallCompact']){
    assert.equal(feedModeIsContain(m,0,100,140),false,m+' missing size must be Cover')
  }
  // WATERFALL & COVER_WALL: extreme tall < 0.5 is Contain, extreme wide > 1.35 crops (Cover)
  for(const m of ['waterfall','coverWall']){
    assert.equal(feedModeIsContain(m,0.49,100,200),true)
    assert.equal(feedModeIsContain(m,0.5,100,200),false)
    assert.equal(feedModeIsContain(m,1.8,100,74),false)
  }
  // GRID & SIMPLE_LIST: 1/r <= 0.8 or >= 2.2
  for(const m of ['grid','simpleList']){
    assert.equal(feedModeIsContain(m,1.25,100,140),true)
    assert.equal(feedModeIsContain(m,0.45,100,140),true)
    assert.equal(feedModeIsContain(m,0.7,100,140),false)
  }
  // LIST: slot delta > 0.28 or < -0.2
  assert.equal(feedModeIsContain('list',0.7,140,200),false)
  assert.equal(feedModeIsContain('list',1.1,140,200),true)
  assert.equal(feedModeIsContain('list',0.4,140,200),true)
  // Floating-point tolerance: w/r*r === w - 1e-14 must NOT trigger Contain
  const r=0.713, w=180, h=w/r
  const fpBox={imageWidth:w-1e-12,imageHeight:h-1e-12,coverWidth:w,coverHeight:h}
  assert.equal(feedBoxIsContain(fpBox),false,'1e-12 underflow must not falsely trigger Contain')
  assert.equal(feedBoxIsContain({...fpBox,imageWidth:w-0.5}),true,'real gap must still be Contain')
  // Exact rest radii & detail source radii (cross-realm vm Array -> Array.from)
  assert.deepEqual(Array.from(modeCoverCorners('list')),[22,0,22,0])
  assert.deepEqual(Array.from(modeCoverCorners('simpleList')),[8,8,8,8])
  assert.deepEqual(Array.from(modeCoverCorners('grid')),[16,16,0,0])
  assert.deepEqual(Array.from(modeCoverCorners('coverWall')),[16,16,16,16])
  assert.deepEqual(Array.from(modeCoverCorners('waterfall')),[24,24,0,0])
  assert.deepEqual(Array.from(modeCoverCorners('waterfallCompact')),[24,24,24,24])
  assert.equal(modeThumbRadius('list'),0)
  assert.equal(modeThumbRadius('simpleList'),8)
  assert.equal(modeThumbRadius('grid'),8)
  assert.equal(modeThumbRadius('coverWall'),16)
  assert.equal(modeThumbRadius('waterfall'),8)
  assert.equal(modeThumbRadius('waterfallCompact'),8)
  assert.equal(modeDetailSourceRadius('list'),22)
  assert.equal(modeDetailSourceRadius('simpleList'),8)
  assert.equal(modeDetailSourceRadius('grid'),16)
  assert.equal(modeDetailSourceRadius('coverWall'),16)
  assert.equal(modeDetailSourceRadius('waterfall'),24)
  assert.equal(modeDetailSourceRadius('waterfallCompact'),24)
  // FeedPlane respects WATERFALL_COMPACT full ratio & missing dimensions
  const compactPlane=new FeedPlane([{id:'a',source:0.35,ratio:0.35,caption:0},{id:'b',source:0,ratio:0.7,caption:0}],'waterfallCompact',364,2,0,0)
  close(compactPlane.boxes.get('a').coverWidth/compactPlane.boxes.get('a').coverHeight,0.35)
  assert.equal(feedBoxIsContain(compactPlane.boxes.get('b')),false)
})

test('R127 all 30 directed 6x6 cross-layout pairs interpolate all 4 cover corners and thumbRadius continuously',()=>{
  const {FeedPlane,feedInk,feedInterpolate,modeCoverCorners,modeThumbRadius,modeCaptionCorners}=GalleryFeedPlane
  const {computeCoverCorners,computeCaptionCorners}=GalleryFeedMotionRig
  const modes=['list','simpleList','grid','coverWall','waterfall','waterfallCompact']
  const makeBox=mode=>{
    const p=new FeedPlane([{id:'1',source:0.7,ratio:0.7,caption:mode==='list'?204:80}],mode,364,mode==='list'||mode==='simpleList'?1:2,0,0)
    const b=p.boxes.get('1')
    b.ink=feedInk(b,14,40)
    return b
  }
  let pairs=0
  for(const from of modes){
    for(const to of modes){
      if(from===to) continue
      pairs++
      const a=makeBox(from), b=makeBox(to)
      const fc=modeCoverCorners(from), tc=modeCoverCorners(to)
      const fcc=modeCaptionCorners(from), tcc=modeCaptionCorners(to)
      const ftr=modeThumbRadius(from), ttr=modeThumbRadius(to)
      const start=feedInterpolate(a,b,1e-6)
      const mid=feedInterpolate(a,b,0.5)
      const end=feedInterpolate(a,b,1-1e-6)
      assert.ok(start.ink&&mid.ink&&end.ink,`${from}->${to} must produce ink`)
      const sc=computeCoverCorners(start.ink,from==='grid',from)
      const mc=computeCoverCorners(mid.ink,to==='grid',to)
      const ec=computeCoverCorners(end.ink,to==='grid',to)
      const scc=computeCaptionCorners(start.ink,from)
      const ecc=computeCaptionCorners(end.ink,to)
      for(const [i,k] of ['topLeft','topRight','bottomLeft','bottomRight'].entries()){
        assert.ok(Math.abs(sc[k]-fc[i])<1e-3,`${from}->${to} frame0 ${k}: ${sc[k]} vs ${fc[i]}`)
        assert.ok(Math.abs(mc[k]-(fc[i]+tc[i])/2)<1e-3,`${from}->${to} mid ${k}: ${mc[k]} vs ${(fc[i]+tc[i])/2}`)
        assert.ok(Math.abs(ec[k]-tc[i])<1e-3,`${from}->${to} frame1 ${k}: ${ec[k]} vs ${tc[i]}`)
        assert.ok(Math.abs(scc[k]-fcc[i])<1e-3,`${from}->${to} cap frame0 ${k}`)
        assert.ok(Math.abs(ecc[k]-tcc[i])<1e-3,`${from}->${to} cap frame1 ${k}`)
      }
      assert.ok(Math.abs(start.ink.thumbRadius-ftr)<1e-3,`${from}->${to} frame0 thumbRadius`)
      assert.ok(Math.abs(mid.ink.thumbRadius-(ftr+ttr)/2)<1e-3,`${from}->${to} mid thumbRadius`)
      assert.ok(Math.abs(end.ink.thumbRadius-ttr)<1e-3,`${from}->${to} frame1 thumbRadius`)
    }
  }
  assert.equal(pairs,30)
})

test('R127 same-mode pinch column changes keep mixInk active, fields continuous, zero caption settle drop, and coverBg synchronized',()=>{
  const {FeedPlane,feedInk,feedInterpolate}=GalleryFeedPlane
  const {FeedCardRig}=GalleryFeedMotionRig
  for(const mode of ['waterfall','grid','waterfallCompact','coverWall']){
    const two=new FeedPlane([{id:'1',source:0.4,ratio:mode==='waterfallCompact'?0.4:0.5,caption:mode==='grid'?66:mode==='waterfall'?110:0}],mode,364,2,0,0).boxes.get('1')
    const three=new FeedPlane([{id:'1',source:0.4,ratio:mode==='waterfallCompact'?0.4:0.5,caption:mode==='grid'?66:mode==='waterfall'?120:0}],mode,364,3,0,0).boxes.get('1')
    two.ink={...feedInk(two,14,36),date:{x:100,y:two.textY,size:12,alpha:1},rating:{x:8,y:two.textY,size:12,alpha:1}}
    three.ink={...feedInk(three,14,48),date:{x:60,y:three.textY,size:12,alpha:1},rating:{x:8,y:three.textY,size:12,alpha:1}}
    const mid=feedInterpolate(two,three,0.5)
    assert.ok(mid.ink,`${mode} same-mode pinch must keep mixInk active`)
    assert.equal(mid.travelling,true)
    const rig=new FeedCardRig()
    rig.arm(two,three,false,'#222',{}, {categoryWidth:36,categoryHeight:14,pagesWidth:24,pagesHeight:12})
    rig.apply(mid)
    if(mode==='waterfall'||mode==='grid'){
      close(rig.staticCaption.ty,mid.ink.metaY,'R127: staticCaption must have 0vp vertical offset')
    }
    if(mode!=='coverWall'){
      close(rig.date.tx,80)
    }
    close(rig.coverBg.tx,(mid.coverWidth-two.coverWidth)/2)
    close(rig.coverBg.sx,mid.coverWidth/two.coverWidth)
    if(mode==='waterfallCompact'){
      assert.equal(rig.coverBg.alpha,0,'compact waterfall never paints letterbox background')
      // R134 fix: size the overlay to the current cover rect each frame (no scaleX, no fixed
      // layout width) and compensate Cover()'s TopEnd right-alignment via translate, so the
      // caption reflows at the real cover width and the scrim follows the cover bottom/edges.
      assert.ok(rig.hasCompactOverlay,'R134: compact overlay stays mounted while rig is active')
      assert.equal(rig.compactOverlay.hasSize,true,'R134: compact overlay size follows current cover')
      close(rig.compactOverlay.w,mid.coverWidth,'R134: compact overlay width equals current cover width')
      close(rig.compactOverlay.h,mid.coverHeight,'R134: compact overlay height equals current cover height')
      close(rig.maxCoverW - rig.compactOverlay.w + rig.compactOverlay.tx,0,'R134: compact overlay left edge anchored at 0')
      close(rig.compactOverlay.ty,0,'R134: compact overlay top aligned to cover clip')
      close(rig.compactOverlay.sx,1,'R134: compact overlay never applies horizontal scaleX')
      close(rig.compactOverlay.sy,1,'R134: compact overlay never applies vertical scaleY')
    } else {
      assert.equal(rig.coverBg.alpha,1,'extreme tall non-compact cover keeps letterbox visible')
    }
    // Reset keeps permanent clipShape intact on cover, thumbClip, captionSurface
    rig.reset(three)
    assert.equal(rig.cover.hasClip,true)
    assert.equal(rig.thumbClip.hasClip,true)
    assert.equal(rig.captionSurface.hasClip,true)
    close(rig.cover.clipSpec.width,three.coverWidth)
    close(rig.cover.clipSpec.height,three.coverHeight)
  }
})

test('waterfall date constraint and End alignment follow the live interpolated slot and clear on reuse',()=>{
  const {FeedPlane,feedInk,feedInterpolate}=GalleryFeedPlane
  const {FeedCardRig}=GalleryFeedMotionRig
  const metrics={categoryWidth:36,categoryHeight:14,pagesWidth:24,pagesHeight:12}
  const two=new FeedPlane([{id:'1',source:0.4,ratio:0.5,caption:110}],'waterfall',420,2,0,0).boxes.get('1')
  const three=new FeedPlane([{id:'1',source:0.4,ratio:0.5,caption:120}],'waterfall',420,3,0,0).boxes.get('1')
  const twoBase=feedInk(two,0,0),threeBase=feedInk(three,0,0)
  const twoRight=twoBase.x+twoBase.width,threeRight=threeBase.x+threeBase.width
  two.ink={...twoBase,date:{x:twoRight-120,y:two.textY,size:12,alpha:1,maxWidth:120}}
  three.ink={...threeBase,date:{x:threeRight-110,y:three.textY,size:12,alpha:1,maxWidth:110}}
  // Detached start uses the content-width box ending at the card right edge;
  // live end uses the rating-to-edge slot ending at the same kind of edge.
  close(two.ink.date.x+two.ink.date.maxWidth,two.ink.x+two.ink.width)
  close(three.ink.date.x+three.ink.date.maxWidth,three.ink.x+three.ink.width)
  const mixedStart=feedInterpolate(two,three,1e-6)
  const mid=feedInterpolate(two,three,0.5)
  close(mid.ink.date.x+mid.ink.date.maxWidth,
    (two.ink.date.x+two.ink.date.maxWidth+three.ink.date.x+three.ink.date.maxWidth)/2)
  const rig=new FeedCardRig()
  const writes=[]
  const attr={
    translate(){},scale(){},rotate(){},opacity(){},zIndex(){},
    fontColor(){},fontWeight(){},lineHeight(){},width(){},
    constraintSize:v=>writes.push(['constraint',v.minWidth,v.maxWidth]),
    textAlign:v=>writes.push(['align',v]),
  }
  rig.arm(mixedStart,three,false,'#ffffff',{},metrics)
  rig.date.attribute=attr
  rig.date.initializeModifier(attr)
  const lastRange=()=>[...writes].reverse().find(w=>w[0]==='constraint')
  const lastAlign=()=>[...writes].reverse().find(w=>w[0]==='align')
  assert.ok(lastRange()&&lastAlign(),'frame 0 must write both bounds and alignment')
  close(lastRange()[1],mixedStart.ink.date.maxWidth)
  close(lastRange()[2],mixedStart.ink.date.maxWidth)
  assert.equal(lastAlign()[1],'end')
  writes.length=0
  rig.apply(mid)
  assert.ok(lastRange()&&lastAlign(),'mid frame must write both bounds and alignment')
  close(lastRange()[1],mid.ink.date.maxWidth,'mid frame keeps minWidth in sync, not just maxWidth')
  close(lastRange()[2],mid.ink.date.maxWidth)
  assert.equal(lastAlign()[1],'end')
  writes.length=0
  rig.date.applyNormalAttribute(attr)
  assert.ok(lastRange()&&lastAlign(),'normal attribute reapply must preserve the live range')
  close(lastRange()[1],mid.ink.date.maxWidth)
  assert.equal(lastAlign()[1],'end')
  rig.reset(three)
  assert.equal(rig.date.hasRange,false)
  assert.equal(rig.date.hasAlign,false)
  assert.equal(rig.date.hasMaxW,false)

  // Reusing the same date updater for a non-waterfall flight must explicitly
  // switch back to the unconstrained Start pose, not retain minWidth/End.
  const grid=new FeedPlane([{id:'1',source:0.4,ratio:0.5,caption:66}],'grid',420,2,0,0).boxes.get('1')
  const list=new FeedPlane([{id:'1',source:0.4,ratio:0.5,caption:180}],'list',420,1,0,0).boxes.get('1')
  grid.ink={...feedInk(grid,0,0),date:{x:grid.textX+8,y:grid.textY+40,size:12,alpha:1}}
  list.ink={...feedInk(list,0,0),date:{x:list.textX+8,y:list.textY+20,size:12,alpha:1}}
  writes.length=0
  rig.arm(grid,list,false,'#ffffff',{},metrics)
  rig.date.attribute=attr
  rig.date.initializeModifier(attr)
  rig.apply(feedInterpolate(grid,list,0.5))
  assert.ok(lastRange()&&lastAlign())
  assert.equal(lastRange()[1],0,'non-waterfall minWidth clears the old slot')
  assert.equal(lastRange()[2],10000,'non-waterfall maxWidth matches the prior grid/list pose')
  assert.equal(lastAlign()[1],'start','non-waterfall alignment clears End')
})

test('R135 coverWall caption fields stay attached to the moving card instead of jumping to their future row',()=>{
  const {FeedPlane,feedInk,feedInterpolate}=GalleryFeedPlane
  const near=(a,b)=>assert.ok(Math.abs(a-b)<1e-3,a+' vs '+b)
  const wall=new FeedPlane([{id:'1',source:0.7,ratio:0.7,caption:0}],'coverWall',364,2,0,0).boxes.get('1')
  const list=new FeedPlane([{id:'1',source:0.7,ratio:0.7,caption:204}],'list',364,1,0,0).boxes.get('1')
  wall.ink=feedInk(wall,14,40)
  list.ink={
    ...feedInk(list,14,40),
    date:{x:250,y:40,size:12,alpha:1},
    rating:{x:180,y:70,size:16,alpha:1},
    author:{x:180,y:96,size:12,alpha:1},
    category:{x:180,y:118,size:12,alpha:1},
  }
  for(const mode of ['list','simpleList']){
    const row=mode==='list'?list:
      new FeedPlane([{id:'1',source:0.7,ratio:0.7,caption:0}],mode,364,1,0,0).boxes.get('1')
    row.ink=row.ink??feedInk(row,14,40)
    const rig=new GalleryFeedMotionRig.FeedCardRig()
    const metrics={categoryWidth:36,categoryHeight:14,pagesWidth:24,pagesHeight:12}
    rig.arm(wall,row,false,'#fff',{},metrics)
    assert.equal(rig.naturalCaptionMode,mode)
    near(rig.staticCaption.alpha,0)
    near(rig.staticCaption.baseY,wall.ink.metaY)
    const part=feedInterpolate(wall,row,0.4)
    rig.apply(part)
    near(rig.staticCaption.alpha,0.4)
    near(rig.staticCaption.baseY+rig.staticCaption.renderY(),part.ink.metaY)
    const wrapper=rig.staticCaption
    const date=rig.date
    rig.arm(part,wall,false,'#fff',{},metrics,true)
    assert.equal(rig.staticCaption,wrapper)
    assert.equal(rig.date,date)
    assert.equal(rig.naturalCaptionMode,mode)
    near(rig.staticCaptionW,row.ink.metaWidth)
    near(rig.staticCaption.alpha,0.4)
    near(rig.staticCaption.baseY+rig.staticCaption.renderY(),part.ink.metaY)
    near(rig.date.alpha,1)
    rig.apply(feedInterpolate(part,wall,1))
    near(rig.staticCaption.alpha,0)
    rig.reset(row)
    assert.equal(rig.naturalCaptionMode,'')
    near(rig.staticCaption.alpha,1)
  }
  const first=feedInterpolate(wall,list,1e-6).ink
  const mid=feedInterpolate(wall,list,0.5).ink
  const last=feedInterpolate(wall,list,1-1e-6).ink
  const wm=wall.ink
  const lm=list.ink
  const dx=lm.x-lm.metaX
  const dy=lm.y-lm.metaY
  const fdx=lm.date.x-lm.metaX
  const fdy=lm.date.y-lm.metaY
  near(first.x,wm.metaX+dx)
  near(first.y,wm.metaY+dy)
  near(first.date.x,wm.metaX+fdx)
  near(first.date.y,wm.metaY+fdy)
  assert.ok(first.alpha<1e-3&&first.date.alpha<1e-3)
  near(mid.x,(wm.metaX+dx+lm.x)/2)
  near(mid.date.x,(wm.metaX+fdx+lm.date.x)/2)
  near(mid.date.y,(wm.metaY+fdy+lm.date.y)/2)
  near(last.x,lm.x)
  near(last.date.x,lm.date.x)
  near(last.date.y,lm.date.y)
  assert.ok(last.alpha>0.999&&last.date.alpha>0.999)
  // Keep per-field offsets stable relative to the shared meta origin at every step.
  for(const ink of [first,mid,last]){
    near(ink.date.x-ink.metaX,lm.date.x-lm.metaX)
    near(ink.date.y-ink.metaY,lm.date.y-lm.metaY)
    near(ink.rating.x-ink.metaX,lm.rating.x-lm.metaX)
    near(ink.author.x-ink.metaX,lm.author.x-lm.metaX)
    assert.ok(ink.tags===undefined)
  }
  const back0=feedInterpolate(list,wall,1e-6).ink
  const backMid=feedInterpolate(list,wall,0.5).ink
  const back1=feedInterpolate(list,wall,1-1e-6).ink
  near(back0.x,lm.x)
  near(backMid.x,(lm.x+wm.metaX+dx)/2)
  near(back1.x,wm.metaX+dx)
  near(back1.date.x,wm.metaX+fdx)
  near(back1.date.y,wm.metaY+fdy)
  assert.ok(back0.alpha>0.999&&back0.date.alpha>0.999)
  assert.ok(back1.alpha<1e-3&&back1.date.alpha<1e-3)
  // Canvas measureInk sets the real list surfaceHeight from the measured caption
  // (max with coverHeight). The empty wall end has no surfaceHeight; its generic
  // fallback is box.height - metaY (0 for the wall box), never the visible end's
  // terminal height. Verify the shared interpolation at real high/short rows,
  // both directions and from an interrupted mid-flight pose.
  for(const captionHeight of [120,480]){
    const hWall=new FeedPlane([{id:'1',source:0.7,ratio:0.7,caption:0}],'coverWall',364,2,0,0).boxes.get('1')
    const hList=new FeedPlane([{id:'1',source:0.7,ratio:0.7,caption:captionHeight}],'list',364,1,0,0).boxes.get('1')
    hWall.ink=feedInk(hWall,14,40)
    hList.ink={...feedInk(hList,14,40),surfaceHeight:Math.max(captionHeight,hList.coverHeight)}
    const H=hList.ink.surfaceHeight
    const wallMeta=hWall.ink.metaY
    const listMeta=hList.ink.metaY
    const f0=feedInterpolate(hWall,hList,1e-6).ink
    const fm=feedInterpolate(hWall,hList,0.5).ink
    const f1=feedInterpolate(hWall,hList,1-1e-6).ink
    const nearH=(a,b,msg)=>assert.ok(Math.abs(a-b)<0.05,msg+' '+a+' vs '+b)
    nearH(f0.surfaceHeight,H*1e-6,'short/tall forward first surfaceHeight starts at empty wall baseline')
    nearH(fm.surfaceHeight,H*0.5,'forward mid surfaceHeight follows row height')
    nearH(f1.surfaceHeight,H*(1-1e-6),'forward last surfaceHeight reaches list terminal')
    assert.ok(f0.surfaceHeight<1,'forward first frame does not use terminal caption plate')
    nearH(f0.metaY,wallMeta,'forward first metaY anchored at wall')
    nearH(fm.metaY,(wallMeta+listMeta)/2,'forward mid metaY')
    nearH(f1.metaY,listMeta,'forward last metaY')
    const b0=feedInterpolate(hList,hWall,1e-6).ink
    const bm=feedInterpolate(hList,hWall,0.5).ink
    const b1=feedInterpolate(hList,hWall,1-1e-6).ink
    nearH(b0.surfaceHeight,H,'reverse first surfaceHeight stays at list terminal')
    nearH(bm.surfaceHeight,H*0.5,'reverse mid surfaceHeight')
    nearH(b1.surfaceHeight,H*1e-6,'reverse last surfaceHeight returns to empty wall baseline')
    assert.ok(b1.surfaceHeight<1,'reverse last frame does not keep terminal caption plate')
    // Interrupting mid-flight must start from the currently painted height, not reset.
    const midBox=feedInterpolate(hWall,hList,0.4)
    const toWall=feedInterpolate(midBox,hWall,0.5).ink
    const toList=feedInterpolate(midBox,hList,0.5).ink
    nearH(toWall.surfaceHeight,H*0.2,'interrupted reverse starts from painted 0.4H and moves toward wall')
    nearH(toList.surfaceHeight,H*0.7,'interrupted continuation starts from painted 0.4H toward list')
    assert.ok(toWall.surfaceHeight>0.1&&toWall.surfaceHeight<H,'reverse interruption retains partial background')
    assert.ok(toList.surfaceHeight>H*0.4&&toList.surfaceHeight<H,'list interruption retains partial background')
  }
})

test('grid to waterfall single-sided value follows flight opacity while parent-faded star and tags do not double fade',()=>{
  const {FeedPlane,feedInk,feedInterpolate}=GalleryFeedPlane
  const {FeedCardRig}=GalleryFeedMotionRig
  const metrics={categoryWidth:36,categoryHeight:14,pagesWidth:24,pagesHeight:12}
  const grid=new FeedPlane([{id:'1',source:0.5,ratio:0.5,caption:66}],'grid',420,2,0,0).boxes.get('1')
  const wf=new FeedPlane([{id:'1',source:0.5,ratio:0.5,caption:110}],'waterfall',420,2,0,0).boxes.get('1')
  const gi=feedInk(grid,0,0),wi=feedInk(wf,0,0)
  grid.ink={...gi,date:{x:gi.x+8,y:gi.y,size:12,alpha:1}}
  wf.ink={...wi,date:{x:wi.x+8,y:wi.y,size:12,alpha:1},
    rating:{x:wi.x,y:wi.y+14,size:12,alpha:1},
    value:{x:wi.x+18,y:wi.y+14,size:12,alpha:1},
    tags:[{x:wi.x,y:wi.y+30,size:10,alpha:1}],
    note:{x:wi.x,y:wi.y+44,size:10,alpha:1}}
  const rig=new FeedCardRig()
  rig.arm(grid,wf,false,'#ffffff',{},metrics)
  const first=feedInterpolate(grid,wf,1e-6)
  rig.apply(first)
  assert.ok(rig.value.alpha<1e-3,'first frame value is not already opaque: '+rig.value.alpha)
  close(rig.value.alpha,1e-6)
  close(rig.tags[0].alpha,1e-6)
  close(rig.note.alpha,1e-6)
  const mid=feedInterpolate(grid,wf,0.5)
  rig.apply(mid)
  close(rig.value.alpha,0.5,'mid value follows the shared flight progress')
  close(rig.ratingRegular.alpha,mid.ink.regular,'star fades once through regular, not regular * mixed alpha')
  close(rig.tags[0].alpha,mid.ink.regular,'tags fade once on the real caption node')
  close(rig.note.alpha,mid.ink.regular,'note fades once on the real caption node')
  close(rig.staticCaption.alpha,1,'real caption wrapper does not multiply node opacity')
  const back=feedInterpolate(mid,grid,0.5)
  rig.apply(back)
  close(rig.value.alpha,0.25,'in-flight reverse value continues from the painted alpha')
  close(rig.ratingRegular.alpha,back.ink.regular,'reverse star still fades once through regular')
  close(rig.tags[0].alpha,back.ink.regular)
  close(rig.note.alpha,back.ink.regular)
  close(rig.staticCaption.alpha,1)
  const end=feedInterpolate(mid,grid,1-1e-6)
  rig.apply(end)
  assert.ok(rig.value.alpha<1e-3,'reverse value reaches zero before rest instead of popping: '+rig.value.alpha)
  assert.ok(rig.ratingRegular.alpha<1e-3)
  rig.apply(feedInterpolate(grid,wf,1-1e-6))
  assert.ok(rig.value.alpha>0.999,'forward value reaches opaque at the waterfall end')
})

test('R127 static contracts prevent clipShape/padding/letterbox/pinch regressions',()=>{
  const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8')
  const rigSrc=read('shared/src/main/ets/components/GalleryFeedMotionRig.ets')
  const cardSrc=read('shared/src/main/ets/components/GalleryFeedCard.ets')
  const thumbSrc=read('shared/src/main/ets/components/EhThumbnail.ets')
  const previewSrc=read('feature/gallery/src/main/ets/components/GalleryPreviewGrid.ets')
  const allThumbSrc=read('feature/gallery/src/main/ets/pages/GalleryAllThumbnailsPage.ets')
  const gridScaf=read('shared/src/main/ets/components/PullRefreshGridScaffold.ets')
  const wfScaf=read('shared/src/main/ets/components/PullRefreshWaterFlowScaffold.ets')
  const dlHeader=read('feature/download/src/main/ets/components/DownloadTaskGroupHeader.ets')
  // Permanent clipShape: reset(true) keeps clip on cover/thumbClip/captionSurface
  assert.ok(rigSrc.includes('this.cover.reset(true)'))
  assert.ok(rigSrc.includes('this.thumbClip.reset(true)'))
  assert.ok(rigSrc.includes('this.captionSurface.reset(true)'))
  assert.ok(!cardSrc.includes('this.rigActive ? 0 : this.captionGap()'))
  assert.ok(!cardSrc.includes('letterboxBackground: true'))
  assert.ok(!cardSrc.includes("ohos_id_color_sub_background"))
  assert.ok(!rigSrc.includes('movingEdge'))
  // EhThumbnail feedBgUpdater & radius: 0 in coverBackgroundLayer
  assert.ok(thumbSrc.includes('feedBgUpdater'))
  assert.ok(thumbSrc.includes('radius: this.feedSlot ? 0 : this.radius'))
  // Standalone cards preserve clip(true)
  for(const c of ['GalleryCard.ets','GalleryGridCard.ets','GalleryCoverWallCard.ets']){
    assert.ok(read('shared/src/main/ets/components/'+c).includes('.clip(true)'),c+' must preserve .clip(true)')
  }
  // Thumbnail grids wired with continuous motion + onActionCancel
  assert.ok(previewSrc.includes('ThumbnailGridMotionController') && previewSrc.includes('.onActionCancel('))
  assert.ok(allThumbSrc.includes('ThumbnailGridMotionController') && allThumbSrc.includes('.onActionCancel('))
  assert.ok(gridScaf.includes('.onActionCancel(') && wfScaf.includes('.onActionCancel('))
  assert.ok(dlHeader.includes('appMotion().duration(300)') && dlHeader.includes('MotionPolicy.animated()'))
})

test('R129 fixes: zero-flash thumbnails, permanent image updaters, attached corner badge, no T1 flash or date overlap',()=>{
  const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8')
  const thumbTile=read('shared/src/main/ets/components/PreviewThumbTile.ets')
  const thumbMotion=read('shared/src/main/ets/state/ThumbnailGridMotion.ets')
  const previewSrc=read('feature/gallery/src/main/ets/components/GalleryPreviewGrid.ets')
  const allThumbSrc=read('feature/gallery/src/main/ets/pages/GalleryAllThumbnailsPage.ets')
  const ehThumb=read('shared/src/main/ets/components/EhThumbnail.ets')
  const cardSrc=read('shared/src/main/ets/components/GalleryFeedCard.ets')
  const simpleSrc=read('shared/src/main/ets/components/GallerySimpleCard.ets')
  const rigSrc=read('shared/src/main/ets/components/GalleryFeedMotionRig.ets')

  // P0: PreviewThumbTile explicitWidth + GalleryPreviewGrid & GalleryAllThumbnails fixed-base absolute Stack
  assert.ok(thumbTile.includes('@Param explicitWidth: number = 0'))
  assert.ok(thumbMotion.includes('playFromRestToTarget(') && thumbMotion.includes('seedIdentity('))
  assert.ok(previewSrc.includes('playFromRestToTarget(') && previewSrc.includes('layoutCols') && previewSrc.includes('motionEpoch') && previewSrc.includes('explicitWidth:') && !previewSrc.includes('GridItem()'))
  assert.ok(allThumbSrc.includes('playFromRestToTarget(') && allThumbSrc.includes('layoutCols') && allThumbSrc.includes('motionEpoch') && allThumbSrc.includes('explicitWidth:') && !allThumbSrc.includes('GridItem()') && !allThumbSrc.includes('LazyForEach('))

  // P1: Permanent updaters in EhThumbnail & GalleryFeedCard (no conditional undefined mount, no competing scale)
  assert.ok(!ehThumb.includes('this.feedSlot && this.feedRigActive ? this.feedImageUpdater : undefined'))
  assert.ok(!ehThumb.includes('this.feedSlot && this.feedRigActive ? this.feedOverlayUpdater : undefined'))
  assert.ok(!ehThumb.includes('scale(this.feedSlot && this.feedRigActive ? undefined :'))
  assert.ok(!cardSrc.includes('feedImageUpdater: this.rigActive ? this.cell.rig.image : undefined'))
  assert.ok(!cardSrc.includes('feedCachedImageUpdater: this.rigActive ? this.cell.rig.cachedImage : undefined'))
  assert.ok(!cardSrc.includes('feedOverlayUpdater: this.rigActive ? this.cell.rig.coverOverlay : undefined'))
  assert.ok(!cardSrc.includes('@Computed\n  get headingMoving()'))
  assert.ok(!cardSrc.includes('this.rigActive ? this.cell.rig.compactOverlay : undefined'))
  assert.ok(!cardSrc.includes('this.rigActive ? this.cell.rig.badge : undefined'))
  assert.ok(!cardSrc.includes('this.rigActive ? this.cell.rig.coverCount : undefined'))
  assert.ok(!cardSrc.includes('this.rigActive ? this.cell.rig.staticCaption : undefined'))

  // P1: Corner badge keeps translated text attached; row language never rotates 45 deg
  assert.ok(!cardSrc.includes("? '' : this.gallery.translated"))
  assert.ok(!rigSrc.includes('this.language.setRotate(CATEGORY_BADGE_TEXT_ANGLE'))
  assert.ok(rigSrc.includes('this.language.setRotate(0)'))

  // P1/P2: GallerySimpleCard hides all moving footer fields; WF->GRID keeps waterfall mounted
  for(const k of [':favorite',':language',':pages',':category']){
    const idx=simpleSrc.indexOf(k)
    assert.ok(idx>0 && simpleSrc.slice(idx,idx+160).includes('this.headingMoving ? Visibility.Hidden : Visibility.Visible'),
      'GallerySimpleCard must hide '+k+' while headingMoving')
  }
  const {FeedCardRig}=GalleryFeedMotionRig
  const {FeedPlane,feedInk}=GalleryFeedPlane
  const wf=new FeedPlane([{id:'w',source:0.7,ratio:0.7,caption:60}],'waterfall',360,2,0,0).boxes.get('w')
  const grid=new FeedPlane([{id:'w',source:0.7,ratio:0.7,caption:40}],'grid',360,2,0,0).boxes.get('w')
  const simple=new FeedPlane([{id:'w',source:0.7,ratio:0.7,caption:0}],'simpleList',360,1,0,0).boxes.get('w')
  wf.ink={...feedInk(wf,14,36),date:{x:100,y:wf.textY,size:12,alpha:1,maxWidth:54},rating:{x:8,y:wf.textY,size:12,alpha:1}}
  grid.ink={...feedInk(grid,14,36),date:{x:8,y:grid.textY+40,size:12,alpha:1}}
  simple.ink={...feedInk(simple,14,36),category:{x:100,y:simple.textY+70,size:10,alpha:1},
    author:{x:100,y:simple.textY+20,size:10,alpha:1},pages:{x:200,y:simple.textY+50,size:10,alpha:1}}

  const rigWfGrid=new FeedCardRig()
  rigWfGrid.arm(wf,grid,false,'#222',{},{categoryWidth:36,categoryHeight:14,pagesWidth:24,pagesHeight:12})
  assert.equal(rigWfGrid.rigMode,'waterfall','WF->GRID keeps waterfall mounted for flicker-free reversal')

  // Destination-only fields (category/author/pages in WF->SIMPLE) must initialize at opacity 0
  const rigWfSimple=new FeedCardRig()
  rigWfSimple.arm(wf,simple,false,'#222',{},{categoryWidth:36,categoryHeight:14,pagesWidth:24,pagesHeight:12})
  assert.equal(rigWfSimple.category.alpha,0,'destination-only category must start hidden')
  assert.equal(rigWfSimple.author.alpha,0,'destination-only author must start hidden')
  assert.equal(rigWfSimple.pages.alpha,0,'destination-only pages must start hidden')
  assert.equal(rigWfSimple.language.angle,0)

  // R130: applyRest drives exact image/cover dimensions via setSize with scale(1,1)
  const zoomBox={...wf,imageWidth:200,imageHeight:300,coverWidth:160,coverHeight:200}
  rigWfSimple.applyRest(zoomBox,false,'#222')
  close(rigWfSimple.cover.w,160,'applyRest sets cover width via setSize')
  close(rigWfSimple.cover.h,200,'applyRest sets cover height via setSize')
  close(rigWfSimple.image.w,200,'applyRest sets image width via setSize')
  close(rigWfSimple.image.h,300,'applyRest sets image height via setSize')
  close(rigWfSimple.image.sx,1,'applyRest keeps image scale at 1 under setSize model')
  close(rigWfSimple.cachedImage.w,200,'applyRest sets cachedImage width via setSize')
  close(rigWfSimple.cachedImage.h,300,'applyRest sets cachedImage height via setSize')
  close(rigWfSimple.cachedImage.sx,1,'applyRest keeps cachedImage scale at 1 under setSize model')
})

test('R130 atomic frame sync: setSize on cover/image, live alpha bindings, and Grid cachedCount(12, true)',()=>{
  const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8')
  const ehThumb=read('shared/src/main/ets/components/EhThumbnail.ets')
  const cardSrc=read('shared/src/main/ets/components/GalleryFeedCard.ets')
  const rigSrc=read('shared/src/main/ets/components/GalleryFeedMotionRig.ets')
  const gridScaf=read('shared/src/main/ets/components/PullRefreshGridScaffold.ets')
  const previewSrc=read('feature/gallery/src/main/ets/components/GalleryPreviewGrid.ets')
  const allThumbSrc=read('feature/gallery/src/main/ets/pages/GalleryAllThumbnailsPage.ets')

  // 1. FeedCommonUpdater owns width/height atomically on cover/image/cachedImage
  assert.ok(rigSrc.includes('setSize(width: number, height: number): void'))
  assert.ok(rigSrc.includes('this.cover.setSize(this.maxCoverW, this.maxCoverH)'))
  assert.ok(rigSrc.includes('this.image.setSize(this.baseImgW, this.baseImgH)'))
  assert.ok(rigSrc.includes('this.cachedImage.setSize(this.baseImgW, this.baseImgH)'))
  // EhThumbnail feedSlot branch has zero declarative width/height/scale competition
  const feedSlotIdx=ehThumb.indexOf('if (this.feedSlot) {')
  assert.ok(feedSlotIdx>0)
  const feedSlotSlice=ehThumb.slice(feedSlotIdx,ehThumb.indexOf('} else {',feedSlotIdx))
  assert.ok(!feedSlotSlice.includes('.width('),'feedSlot image stack must not bind declarative .width(')
  assert.ok(!feedSlotSlice.includes('.height('),'feedSlot image stack must not bind declarative .height(')
  assert.ok(!feedSlotSlice.includes('.scale('),'feedSlot image stack must not bind declarative .scale(')
  const cachedIdx=ehThumb.indexOf('cachedCoverRatioLayer()')
  const cachedFeedSlice=ehThumb.slice(cachedIdx,ehThumb.indexOf('} else {',cachedIdx))
  assert.ok(!cachedFeedSlice.includes('.width('),'feedSlot cachedImage must not bind declarative .width(')
  assert.ok(!cachedFeedSlice.includes('.height('),'feedSlot cachedImage must not bind declarative .height(')
  // GalleryFeedCard Cover Stack removes declarative width/height flipping
  const coverStart=cardSrc.indexOf('private Cover()')
  const coverEnd=cardSrc.indexOf('private movingFooter()',coverStart)
  const coverSlice=cardSrc.slice(coverStart,coverEnd)
  assert.ok(!coverSlice.includes('this.rigActive ? this.cell.rig.maxCoverW'))
  assert.ok(!coverSlice.includes('this.rigActive ? this.cell.rig.maxCoverH'))

  // 2. No hardcoded .opacity(0) on MovingTitleRig / MovingFooterRig / MovingFieldsRig
  assert.ok(!cardSrc.includes('.opacity(0)'), 'GalleryFeedCard must bind updater.alpha instead of hardcoded .opacity(0)')
  assert.ok(cardSrc.includes('.opacity(index < 0 ? this.cell.rig.title.alpha : this.cell.rig.titleRuns[index].alpha)'))

  // 3. Thumbnail grid atomic motionEpoch + fixed layoutCols base + Grid cachedCount(12, true)
  assert.ok(previewSrc.includes('this.layoutCols = baseCols') && previewSrc.includes('this.motionEpoch = nextEpoch'))
  assert.ok(allThumbSrc.includes('this.layoutCols = baseCols') && allThumbSrc.includes('this.motionEpoch = nextEpoch'))
  assert.ok(allThumbSrc.includes('THUMB_WINDOW_BUFFER_ROWS: number = 2'))
  assert.ok(allThumbSrc.includes('this.flightTargetCols = cols'))
  assert.ok(!allThumbSrc.includes('armForNextBuild('), 'GalleryAllThumbnailsPage must not use LazyForEach/Grid armForNextBuild')
  assert.ok(!allThumbSrc.includes('scrollToIndex('), 'Scroll-based GalleryAllThumbnailsPage must use scrollTo, not scrollToIndex')
  assert.ok(gridScaf.includes('this.pinchModeKey === ListMode.THUMBNAIL_GRID ? 12 : 0'))

  // R132: EhSpriteThumbnail always pins native ContentSlot EhImageKnifeImage to '100%' x '100%'
  const spriteSrc=read('shared/src/main/ets/components/EhSpriteThumbnail.ets')
  const knifeCalls=[...spriteSrc.matchAll(/EhImageKnifeImage\(\{[\s\S]*?\}\)/g)].map(m=>m[0])
  assert.equal(knifeCalls.length,6,'EhSpriteThumbnail should have 6 EhImageKnifeImage sites')
  for(const call of knifeCalls){
    assert.ok(call.includes("widthValue: '100%'") && call.includes("heightValue: '100%'"),
      'EhSpriteThumbnail EhImageKnifeImage must use 100% x 100% host Stack to avoid 1-frame ContentSlot lag')
  }
  assert.ok(!spriteSrc.includes('widthValue: this.sheetRenderWidth()'))
  assert.ok(!spriteSrc.includes('heightValue: this.sheetRenderHeight()'))
  assert.ok(!spriteSrc.includes('widthValue: this.boxWidth()'))
  assert.ok(!spriteSrc.includes('heightValue: this.boxHeight()'))
})

test('R133 buildRectShape uses clockwise [tl, tr, br, bl] order for ArkUI runtime',()=>{
  const rigSrc=readFileSync(new URL('../shared/src/main/ets/components/GalleryFeedMotionRig.ets',import.meta.url),'utf8')
  assert.ok(rigSrc.includes('shape.radius([tl, tr, br, bl])'),
    'buildRectShape must pass clockwise [tl, tr, br, bl] to RectShape.radius')
  assert.ok(!rigSrc.includes('shape.radius([tl, tr, bl, br])'),
    'buildRectShape must not pass SDK-comment [tl, tr, bl, br] order')

  const {FeedCardRig}=GalleryFeedMotionRig
  const TC=ThemeConstants.ThemeConstants
  const {feedInk,FeedPlane,modeCoverCorners,modeCaptionCorners}=GalleryFeedPlane
  const assertClip=(mode,coverExpected,captionExpected)=>{
    const isList=mode==='list'
    const box=new FeedPlane([{id:'1',source:0.7,ratio:0.7,caption:isList?180:80}],mode,364,mode==='grid'||mode==='waterfall'?2:1,0,0).boxes.get('1')
    box.ink=feedInk(box,14,40)
    const rig=new FeedCardRig()
    let coverClip=null
    let capClip=null
    rig.cover.attribute={
      width:()=>{},height:()=>{},translate:()=>{},scale:()=>{},rotate:()=>{},opacity:()=>{},backgroundColor:()=>{},zIndex:()=>{},
      clipShape:s=>{coverClip=s},
    }
    rig.captionSurface.attribute={
      width:()=>{},height:()=>{},translate:()=>{},scale:()=>{},rotate:()=>{},opacity:()=>{},backgroundColor:()=>{},zIndex:()=>{},
      clipShape:s=>{capClip=s},
    }
    rig.applyRest(box,isList,{card:{r:255,g:255,b:255,a:1}},'#ffffff',{categoryWidth:30,categoryHeight:12,pagesWidth:24,pagesHeight:12})
    rig.cover.initializeModifier(rig.cover.attribute)
    rig.captionSurface.initializeModifier(rig.captionSurface.attribute)
    assert.deepEqual(Array.from(coverClip.r),coverExpected,mode+' cover RectShape.radius clockwise order')
    if(captionExpected){
      assert.deepEqual(Array.from(capClip.r),captionExpected,mode+' caption RectShape.radius clockwise order')
    }
  }
  assert.deepEqual(Array.from(modeCoverCorners('list')),[TC.RADIUS_MD,0,TC.RADIUS_MD,0])
  assert.deepEqual(Array.from(modeCaptionCorners('list')),[0,TC.RADIUS_MD,0,TC.RADIUS_MD])
  assertClip('list',[TC.RADIUS_MD,0,0,TC.RADIUS_MD],[0,TC.RADIUS_MD,TC.RADIUS_MD,0])
  assertClip('grid',[TC.GALLERY_GRID_CARD_RADIUS,TC.GALLERY_GRID_CARD_RADIUS,0,0],[0,0,TC.GALLERY_GRID_CARD_RADIUS,TC.GALLERY_GRID_CARD_RADIUS])
  assertClip('waterfall',[TC.RADIUS_CARD,TC.RADIUS_CARD,0,0],[0,0,TC.RADIUS_CARD,TC.RADIUS_CARD])
})

test('R134 cover zIndex stays above sibling text during flight and resets to 0 at rest',()=>{
  const {FeedCardRig,FeedCommonUpdater}=GalleryFeedMotionRig
  const {feedInk,FeedPlane,feedInterpolate}=GalleryFeedPlane
  // 1. Direct FeedCommonUpdater.setZIndex push, dedupe, flush, and reset semantics
  const zLog=[]
  const u=new FeedCommonUpdater()
  const mockAttr={
    width:()=>{},height:()=>{},translate:()=>{},scale:()=>{},rotate:()=>{},opacity:()=>{},backgroundColor:()=>{},
    clipShape:()=>{},zIndex:z=>{zLog.push(z)},
  }
  u.attribute=mockAttr
  u.initializeModifier(mockAttr)
  u.setZIndex(2)
  assert.equal(u.hasZ,true)
  assert.equal(u.zIdx,2)
  u.setZIndex(2)
  assert.deepEqual(zLog,[2],'identical setZIndex must dedupe')
  u.reset(true)
  assert.equal(u.hasZ,false)
  assert.equal(u.zIdx,0)
  assert.deepEqual(zLog,[2,0],'reset must restore attr.zIndex(0) when attached')

  // 2. FeedCardRig raises cover zIndex on arm/apply and restores 0 on applyRest/reset
  const wf=new FeedPlane([{id:'1',source:0.7,ratio:0.7,caption:80}],'waterfall',364,2,0,0).boxes.get('1')
  const sm=new FeedPlane([{id:'1',source:0.7,ratio:0.7,caption:0}],'simpleList',364,1,0,0).boxes.get('1')
  wf.ink=feedInk(wf,14,40);sm.ink=feedInk(sm,14,40)
  const mid=feedInterpolate(sm,wf,0.5)
  mid.travelling=true
  const rig=new FeedCardRig()
  const coverZ=[]
  rig.cover.attribute={
    width:()=>{},height:()=>{},translate:()=>{},scale:()=>{},rotate:()=>{},opacity:()=>{},backgroundColor:()=>{},
    clipShape:()=>{},zIndex:z=>{coverZ.push(z)},
  }
  rig.cover.initializeModifier(rig.cover.attribute)
  rig.arm(sm,wf,false,'#ffffff',{card:{r:255,g:255,b:255,a:1}},{categoryWidth:30,categoryHeight:12,pagesWidth:24,pagesHeight:12})
  assert.equal(rig.cover.zIdx,2,'arm must set cover.zIdx === 2 on frame 0')
  assert.equal(coverZ[coverZ.length-1],2)
  rig.apply(mid)
  assert.equal(rig.cover.zIdx,2,'mid-flight apply must keep cover.zIdx === 2')
  rig.applyRest(wf,false,'#ffffff')
  assert.equal(rig.cover.zIdx,0,'applyRest must restore cover.zIdx === 0')
  assert.equal(coverZ[coverZ.length-1],0)
  rig.arm(sm,wf,false,'#ffffff',{card:{r:255,g:255,b:255,a:1}},{categoryWidth:30,categoryHeight:12,pagesWidth:24,pagesHeight:12})
  assert.equal(rig.cover.zIdx,2)
  rig.reset()
  assert.equal(rig.cover.zIdx,0,'reset must clear cover.zIdx to 0')
  assert.equal(coverZ[coverZ.length-1],0)

  // 3. No declarative .zIndex( on GalleryFeedCard conflicting with FeedCommonUpdater
  const cardSrc=readFileSync(new URL('../shared/src/main/ets/components/GalleryFeedCard.ets',import.meta.url),'utf8')
  assert.ok(!cardSrc.includes('.zIndex('),'GalleryFeedCard must not compete with FeedCommonUpdater.setZIndex')
})

test('R134 thumbnail grid split pose matches settled rest layout exactly at target and keeps radius constant',()=>{
  const ThumbnailGridMotion=module('state/ThumbnailGridMotion',{
    ...base,
    MotionSettings:{appMotion:()=>({response:0.3,damping:0.8,duration:d=>d}),MotionPolicy:{animated:()=>true,delayFor:()=>0}},
    '@kit.BasicServicesKit':{systemDateTime:{TimeType:{ACTIVE:0},getUptime:()=>0}},
    '@kit.ArkUI':mockArkUi,
  })
  const {computeThumbnailTilePose,THUMBNAIL_TILE_ASPECT}=ThumbnailGridMotion
  const TC=ThemeConstants.ThemeConstants
  const baseRect={x:12,y:20,width:100,height:100*THUMBNAIL_TILE_ASPECT+16}
  const targets=[
    {x:12,y:20,width:154,height:154*THUMBNAIL_TILE_ASPECT+16},
    {x:200,y:120,width:72,height:72*THUMBNAIL_TILE_ASPECT+16},
    {x:40,y:0,width:100,height:100*THUMBNAIL_TILE_ASPECT+16},
  ]
  for(const target of targets){
    for(const t of [0,0.25,0.5,0.75,1]){
      const live={
        x:baseRect.x+(target.x-baseRect.x)*t,
        y:baseRect.y+(target.y-baseRect.y)*t,
        width:baseRect.width+(target.width-baseRect.width)*t,
        height:baseRect.height+(target.height-baseRect.height)*t,
      }
      const pose=computeThumbnailTilePose(baseRect,live)
      const frameW=baseRect.width*pose.scale
      const frameH=baseRect.width*THUMBNAIL_TILE_ASPECT*pose.scale
      assert.ok(Math.abs(baseRect.x+pose.moveX-live.x)<1e-6,'tile left tracks live x')
      assert.ok(Math.abs(baseRect.y+pose.moveY-live.y)<1e-6,'tile top tracks live y')
      assert.ok(Math.abs(frameW-live.width)<1e-6,'image frame visual width matches live width')
      assert.ok(Math.abs(frameH-live.width*THUMBNAIL_TILE_ASPECT)<1e-6,'image frame keeps 1.4 aspect under uniform scale')
      const labelCenterX=baseRect.x+baseRect.width/2+pose.moveX+pose.labelX
      assert.ok(Math.abs(labelCenterX-(live.x+live.width/2))<1e-6,'label centered at live width')
      const labelTop=baseRect.y+baseRect.width*THUMBNAIL_TILE_ASPECT+4+pose.moveY+pose.labelY
      assert.ok(Math.abs(labelTop-(live.y+live.width*THUMBNAIL_TILE_ASPECT+4))<1e-6,'label sits below live frame')
      assert.ok(Math.abs(pose.radius*pose.scale-TC.THUMB_RADIUS)<1e-6,'visible radius stays THUMB_RADIUS')
    }
  }
})

test('a caption or gutter under the focus cannot move an unchanged plane',()=>{
  const {c}=fixture('waterfall')
  const box=c.plane.boxes.get('4417407')
  for(const x of [box.x+box.width/2,box.x+box.width+2]){
    const y=box.y+box.coverHeight+14-c.scrollY
    const anchor=GalleryFeedPlane.feedAnchor(c.current(),c.scrollY,x,y)
    close(c.plane.offset(anchor,c.scrollY,c.viewportHeight),c.scrollY)
  }
})

test('old disabled fixed-height preference remains stored and leaves list at 204vp', async () => {
  const {c, list, runtime, settle} = fixture('list')
  const oldKey = 'layout.fixedHeightOfListItems'
  const preferences = new Map([[oldKey, false], ['mode', 'list']])
  const reads = []
  const writes = []
  const {ListModeSettings} = module('settings/ListModeSettings', {
    ListModeState: {...ListModeState, connectListMode: () => list},
    StorageKeys: {StorageKeys: {STORE_SETTINGS: 'settings', LIST_MODE: 'mode', LIST_ITEM_FIXED_HEIGHT: oldKey}},
    TestLayoutIsolation: {TestLayoutIsolation: {getString: () => undefined, getNumber: () => undefined}},
    '@kit.ArkData': {preferences: {getPreferences: async () => ({
      getSync(key, fallback) { reads.push(key); return preferences.get(key) ?? fallback },
      putSync(key, value) { writes.push(key); preferences.set(key, value) },
    })}},
  })
  await ListModeSettings.restore({})
  assert.ok(!reads.includes(oldKey))
  assert.deepEqual(writes, [])
  assert.equal(preferences.get(oldKey), false)
  runtime.natural = (_input, bounds) => ({width: bounds.minSize.width, height: 1008})
  c.resize(712, 650)
  settle()
  assert.equal(c.columns, 2)
  for (const cell of c.cells) {
    close(cell.box.height, 204)
    close(cell.box.coverHeight, 204)
  }
})


test('fling maintains native ownership through caption batches and a page append',async()=>{
  const {c,runtime,feed,settle}=fixture('waterfall')
  const writes=[]
  c.scroller.scrollTo=o=>{writes.push(o.yOffset);runtime.y=o.yOffset}
  c.scrolling=true
  for(let i=0;i<8;i++){
    runtime.y+=246
    c.scroll(2)
    for(const cell of c.cells) c.record(cell.measureKey,112+Number(cell.id)%24)
    await Promise.resolve()
    if(i===4){
      feed.replace([...feed.rows.values(),{...feed.rows.get('1'),gid:'401'}])
      c.reloaded()
    }
  }
  assert.deepEqual(writes,[])
  c.scrollStopped()
  await Promise.resolve()
  settle()
  assert.equal(c.pendingMeasure,false)
  for(const id of c.plane.window(runtime.y,c.viewportHeight)){
    const box=c.plane.boxes.get(id)
    close(box.height-box.textY,112+Number(id)%24)
  }
})

test('fast scrolling during a pinch does not keep restarting its clock or starve range updates',()=>{
  const {c,runtime,step,settle}=fixture('waterfall')
  const ranges=[]
  c.onScrollIndex=(first,last)=>ranges.push([first,last])
  c.beginPinch(165,400)
  c.updatePinch(1.6);c.changed()
  assert.ok(c.moving)
  step()
  const original=new Set(c.cells.map(cell=>cell.id))
  const beyond=Math.max(...c.cells.map(cell=>c.plane.boxes.get(cell.id).y+c.plane.boxes.get(cell.id).height))
  for(let i=0;i<80;i++){
    runtime.y=i===1?beyond:runtime.y+65
    c.scroll(2)
    if(i===1){
      assert.ok(ranges.length,'cover prefetch follows the fling before the spring ends')
      const entering=c.plane.window(runtime.y,c.viewportHeight).filter(id=>!original.has(id))
      assert.ok(entering.length)
      for(const id of entering) close(c.livePose(id).y,c.plane.boxes.get(id).y)
    }
    step()
  }
  assert.equal(c.moving,false)
  assert.ok(ranges.length)
  settle()
})

test('reversing after a fling releases distant cards without losing either visible endpoint',()=>{
  const {c,runtime,step,settle}=fixture('waterfallCompact')
  for(let i=0;i<60;i++){
    const visible=c.plane.window(c.scrollY,c.viewportHeight)
    const retained=c.cells.filter(cell=>visible.includes(cell.id))
    c.beginPinch(170,360)
    c.updatePinch(c.columns < 3 ? 0.64 : 1.6)
    c.changed()
    for(const cell of retained) assert.ok(c.cells.includes(cell))
    step()
    runtime.y=Math.min(c.plane.height-c.viewportHeight,runtime.y+700)
    c.scroll(2)
    for(const id of c.plane.window(runtime.y,c.viewportHeight)) assert.ok(c.livePose(id))
    step()
  }
  settle()
})

test('deferred rig reset flushes neutral render attributes instead of dropping them',()=>{
  const calls=[]
  const attr={
    width(){},height(){},
    translate:v=>calls.push(['translate',v.x,v.y]),
    scale:v=>calls.push(['scale',v.x,v.y]),
    rotate:v=>calls.push(['rotate',v.angle]),
    opacity:v=>calls.push(['opacity',v]),
    zIndex:v=>calls.push(['z',v]),
    backgroundColor(){},
    clipShape:v=>calls.push(['clip',v]),
  }
  const cu=new GalleryFeedMotionRig.FeedCommonUpdater()
  cu.attribute=attr
  cu.initializeModifier(attr)
  cu.setTranslate(12,34)
  cu.setScale(2,1.5)
  cu.setRotate(10)
  cu.setOpacity(0.4)
  cu.setZIndex(3)
  cu.setClipRect({width:10,height:10,topLeft:0,topRight:0,bottomLeft:0,bottomRight:0})
  calls.length=0
  cu.setDeferred(true)
  cu.reset(false)
  cu.setDeferred(false)
  cu.flushNow()
  const by={}
  for(const c of calls) by[c[0]]=c
  assert.deepEqual(by.translate,['translate',0,0])
  assert.deepEqual(by.scale,['scale',1,1])
  assert.deepEqual(by.rotate,['rotate',0])
  assert.deepEqual(by.opacity,['opacity',1])
  assert.deepEqual(by.z,['z',0])
  assert.deepEqual(by.clip,['clip',undefined])

  const tcall=[]
  const tattr={
    translate:v=>tcall.push(['translate',v.x,v.y]),
    scale:v=>tcall.push(['scale',v.x,v.y]),
    rotate:v=>tcall.push(['rotate',v.angle]),
    opacity:v=>tcall.push(['opacity',v]),
    zIndex:v=>tcall.push(['z',v]),
    fontColor(){},fontWeight(){},lineHeight(){},width(){},
  }
  const tu=new GalleryFeedMotionRig.FeedTextUpdater()
  tu.attribute=tattr
  tu.initializeModifier(tattr)
  tu.setTranslate(8,9)
  tu.setScale(1.2,1.2)
  tu.setRotate(6)
  tu.setOpacity(0.3)
  tu.setZIndex(2)
  tcall.length=0
  tu.setDeferred(true)
  tu.reset()
  tu.setDeferred(false)
  tu.flushNow()
  const tby={}
  for(const c of tcall) tby[c[0]]=c
  assert.deepEqual(tby.translate,['translate',0,0])
  assert.deepEqual(tby.scale,['scale',1,1])
  assert.deepEqual(tby.rotate,['rotate',0])
  assert.deepEqual(tby.opacity,['opacity',1])
  assert.deepEqual(tby.z,['z',0])
})

test('inactive reorder leaves ordinary attributes alone and resets the Canvas rig host',()=>{
  const {GalleryListReorderState}=module('state/GalleryListReorderState',{
    setTimeout:()=>{},
    '@kit.ArkUI':{curves:{springMotion:()=>1}},
    MotionSettings:{connectMotionSettings:()=>({layoutMotion:'staggered'}),appMotion:()=>({duration:v=>v}),
      MotionPolicy:{delayFor:i=>i*22,totalWindowMs:()=>1120}}
  })
  const reorder=new GalleryListReorderState()
  const pose={x:12,y:34,alpha:0.5}
  const node={
    translate:v=>{pose.x=v.x;pose.y=v.y},
    opacity:a=>pose.alpha=a,
    responseRegion(){assert.fail('item modifier must preserve the existing touch region')},
  }
  reorder.modifierFor('ordinary:1').applyNormalAttribute(node)
  assert.deepEqual(pose,{x:12,y:34,alpha:0.5})

  const item=reorder.modifierFor('canvas:1')
  let receipts=0
  item.onApplied=()=>receipts++
  const canvas=reorder.canvasItemModifierFor('canvas:1')
  assert.equal(canvas,item)
  canvas.applyNormalAttribute(node)
  assert.deepEqual(pose,{x:0,y:0,alpha:1})
  assert.equal(receipts,0)
  reorder.poseFor('canvas:1').active=true
  canvas.applyNormalAttribute(node)
  assert.equal(receipts,1)
})

test('rotation handoff flushes flying hosts back to identity and keeps reorder out of zero-duration transactions',()=>{
  const {c}=fixture('list')
  const box=c.plane.boxes.get('4417407')
  const writes=[]
  const attr={
    width(){},height(){},
    translate:v=>writes.push(['translate',v.x,v.y]),
    scale(){},rotate(){},
    opacity:v=>writes.push(['opacity',v]),
    zIndex(){},backgroundColor(){},
    clipShape:v=>writes.push(['clip',v?.opts?.width,v?.opts?.height]),
  }
  const rig=new GalleryFeedMotionRig.FeedCardRig()
  rig.host.attribute=attr; rig.host.initializeModifier(attr)
  rig.captionSurface.attribute=attr; rig.captionSurface.initializeModifier(attr)
  rig.host.setBase(4,10); rig.host.setTranslate(30,50)
  rig.captionSurface.setClipRect({width:5,height:5,topLeft:0,topRight:0,bottomLeft:0,bottomRight:0})
  rig.captionSurface.setOpacity(0.4)
  writes.length=0
  rig.deferAttributeWrites(true)
  rig.reset(box)
  assert.deepEqual(writes,[],'deferred reset must not write the old layout')
  rig.deferAttributeWrites(false)
  rig.flushDeferredAttributes()
  assert.ok(writes.some(w=>w[0]==='translate' && w[1]===0 && w[2]===0))
  assert.ok(writes.some(w=>w[0]==='opacity' && w[1]===1))
  assert.ok(writes.some(w=>w[0]==='clip' && w[1]>0))

  // Release the real Canvas cell on a system handoff to a captionless wall.
  const cell=c.cells.find(cell=>cell.id==='4417407')
  const wallBox={...box,mode:'coverWall'}
  const fieldWrites=[]
  const fieldNode={...attr,translate:v=>fieldWrites.push(['translate',v.x,v.y]),
    opacity:v=>fieldWrites.push(['opacity',v])}
  rig.arm(box,wallBox,false,'#ffffff',{}, {})
  const outgoing=[rig.title,rig.date,rig.staticCaption]
  for(const field of outgoing){
    field.attribute=fieldNode
    field.initializeModifier(fieldNode)
    field.setTranslate(18,29)
    field.setOpacity(0.924)
  }
  fieldWrites.length=0
  cell.rig=rig
  cell.holdHeading=true
  c.releaseCell(cell,wallBox,true)
  rig.flushDeferredAttributes()
  assert.deepEqual(fieldWrites,[])
  for(const field of outgoing) assert.equal(field.alpha,0.924)
  assert.notEqual(rig.title,outgoing[0])
  assert.notEqual(rig.date,outgoing[1])
  const freshRig=new GalleryFeedMotionRig.FeedCardRig()
  freshRig.arm(wallBox,box,false,'#ffffff',{}, {})
  rig.arm(wallBox,box,false,'#ffffff',{}, {})
  for(const key of ['title','date']){
    assert.equal(rig[key].alpha,freshRig[key].alpha)
    assert.equal(rig[key].baseX,freshRig[key].baseX)
    assert.equal(rig[key].baseY,freshRig[key].baseY)
  }
  assert.deepEqual(fieldWrites,[],'reverse flight must not write through retired caption nodes')

  const fixture2=fixture('grid')
  const c2=fixture2.c, feed2=fixture2.feed
  let version=0
  c2.populationVersion=()=>version
  let prepared=0
  c2.reorder.prepare=()=>{prepared++;return ()=>{}}
  c2.reorder.restoreDeparture=()=>{}
  const context=c2.getUIContext()
  const durations=[]
  c2.getUIContext=()=>({...context,animateTo:({duration},apply)=>{durations.push(duration);apply()}})
  const rows=[...feed2.rows.values()]
  const a=rows[100], b=rows[101]
  rows[100]=b; rows[101]=a
  feed2.replace(rows)
  version=1
  const w2=c2.viewportWidth,h2=c2.viewportHeight
  c2.surfaceSized(h2,w2)
  assert.ok(prepared>0)
  assert.deepEqual(durations,[])
})

test('real field rig keeps split title runs and cross-mode single-sided fields continuous through reversal',()=>{
  const {FeedPlane,feedInk,feedInterpolate}=GalleryFeedPlane
  const {FeedCardRig}=GalleryFeedMotionRig
  const metrics={categoryWidth:36,categoryHeight:14,pagesWidth:24,pagesHeight:12}
  const grid=new FeedPlane([{id:'1',source:0.5,ratio:0.5,caption:66}],'grid',420,2,0,0).boxes.get('1')
  const wf=new FeedPlane([{id:'1',source:0.5,ratio:0.5,caption:110}],'waterfall',420,2,0,0).boxes.get('1')
  grid.ink={...feedInk(grid,0,0),runs:[{value:'Alpha',x:0,y:0,alpha:1},{value:'Beta',x:18,y:0,alpha:1}]}
  wf.ink={...feedInk(wf,0,0),runs:[{value:'Alpha',x:0,y:0,alpha:1},{value:'Beta',x:24,y:0,alpha:1}]}
  const rig=new FeedCardRig()
  rig.arm(grid,wf,false,'#ffffff',{},metrics)
  assert.deepEqual(rig.titleRunTexts,['Alpha','Beta'])
  assert.equal(rig.titleRuns.length,2)
  close(rig.titleRuns[0].baseX,wf.ink.x+wf.ink.runs[0].x)
  const writes=[]
  const attr={
    translate:p=>writes.push(['translate',p.x,p.y]),scale:p=>writes.push(['scale',p.x,p.y]),
    opacity:a=>writes.push(['opacity',a]),fontColor(){},fontWeight(){},lineHeight(){},width(){},
    constraintSize(){},textAlign(){},zIndex(){},
  }
  rig.titleRuns[0].attribute=attr
  rig.titleRuns[0].initializeModifier(attr)
  writes.length=0
  const mid=feedInterpolate(grid,wf,0.5)
  mid.ink.runs=[{value:'Alpha',x:0,y:0,alpha:1},{value:'Beta',x:21,y:0,alpha:1}]
  rig.apply(mid)
  assert.equal(rig.title.alpha,0,'single layout title hides only while real split title runs are visible')
  assert.ok(rig.titleRuns[0].alpha>0.99)
  const expected=(mid.x+mid.ink.runs[0].x)-rig.titleRuns[0].baseX-(mid.ink.metaX-rig.fieldBaseMetaX)
  close(writes.filter(w=>w[0]==='translate').at(-1)[1],expected)
  rig.arm(mid,grid,false,'#ffffff',{},metrics)
  assert.deepEqual(rig.titleRunTexts,['Alpha','Beta'],'a reversal keeps the split run text identity')
  rig.apply(feedInterpolate(mid,grid,0.5))
  assert.equal(rig.title.alpha,0,'reverse split runs also own the visible title')

  const list=new FeedPlane([{id:'2',source:0.5,ratio:1,caption:140}],'list',420,1,0,0).boxes.get('2')
  const simple=new FeedPlane([{id:'2',source:0.5,ratio:1,caption:0}],'simpleList',420,1,0,0).boxes.get('2')
  const li=feedInk(list,0,0),si=feedInk(simple,0,0)
  list.ink={...li,date:{x:li.x+8,y:li.y,size:12,alpha:1},
    author:{x:li.x,y:li.y+24,size:12,alpha:1},
    note:{x:li.x,y:li.y+40,size:12,alpha:1},
    tags:[{x:li.x,y:li.y+56,size:12,alpha:1}],
    rating:{x:li.x,y:li.y+74,size:16,alpha:1},
    favorite:{x:li.x+150,y:li.y+74,size:12,alpha:1},
    category:{x:li.x,y:li.y+92,size:12,alpha:1}}
  simple.ink={...si,date:{x:si.x+8,y:si.y,size:12,alpha:1},
    author:{x:si.x,y:si.y+20,size:12,alpha:1},
    rating:{x:si.x,y:si.y+42,size:12,alpha:1},
    value:{x:si.x+70,y:si.y+42,size:12,alpha:1},
    favorite:{x:si.x+150,y:si.y+42,size:12,alpha:1},
    language:{x:si.x+170,y:si.y+42,size:12,alpha:1},
    pages:{x:si.x+210,y:si.y+42,size:12,alpha:1},
    category:{x:si.x,y:si.y+62,size:12,alpha:1}}
  // The retained SimpleCard already moves with its caption wrapper. A wall
  // supplies no natural layout for its title, uploader, rating or date.
  const wallTarget=new FeedPlane([{id:'2',source:0.5,ratio:1,caption:0}],'coverWall',420,3,0,0).boxes.get('2')
  wallTarget.ink=feedInk(wallTarget,0,0)
  const retained=new FeedCardRig()
  retained.arm(feedInterpolate(simple,wallTarget,1e-6),wallTarget,false,'#ffffff',{},metrics)
  for(const progress of [1e-6,0.12,0.5]){
    retained.apply(feedInterpolate(simple,wallTarget,progress))
    for(const key of ['ratingRow','author','date','value','title']){
      const field=retained[key]
      assert.ok(Math.abs(field.tx-field.baseX-field.originX)<1e-4 &&
        Math.abs(field.ty-field.baseY-field.originY)<1e-4,
        key+' drifted inside the retained simple caption at '+progress+' '+JSON.stringify([field.tx,field.baseX,field.originX,field.ty,field.baseY,field.originY,retained.rigMode,si.metaX,si.metaY]))
    }
  }
  const cross=new FeedCardRig()
  cross.arm(list,simple,false,'#ffffff',{},metrics)
  assert.equal(cross.hasNote,true)
  assert.equal(cross.hasTags,true)
  assert.equal(cross.hasAuthor,true)
  assert.equal(cross.hasValue,true)
  assert.equal(cross.hasPages,true)
  assert.equal(cross.hasFavorite,true)
  assert.equal(cross.hasRatingRow,true)
  const half=feedInterpolate(list,simple,0.5)
  cross.apply(half)
  assert.ok(cross.note.alpha>0&&cross.note.alpha<1,'one-sided note fades across the cross-mode flight')
  assert.ok(cross.value.alpha>0&&cross.value.alpha<1,'one-sided destination value fades in')
  assert.ok(cross.tags[0].alpha>0,'one-sided source tags stay mounted and fade')
  cross.arm(half,list,false,'#ffffff',{},metrics)
  assert.equal(cross.hasValue,true,'mid-flight reversal keeps the one-sided value identity')
  assert.equal(cross.hasPages,true)
  cross.apply(feedInterpolate(half,list,0.5))
  assert.ok(cross.value.alpha>0,'reversal keeps the destination value node on its own path')
})

test('rig extra field ownership matches every real caption component and fills waterfall-grid omissions once',()=>{
  const {FeedPlane,feedInk}=GalleryFeedPlane
  const {FeedCardRig}=GalleryFeedMotionRig
  const {feedRigNeedsExtra,feedRigNeedsCategoryExtra}=GalleryFeedCard
  const fields=['title','tags','note','star','value','ratingRow','author','favorite','language','pages','category']
  const expected={
    list:['star','value'],
    simpleList:['tags','note','star'],
    waterfall:['ratingRow','author','favorite','language','pages','category'],
    grid:['tags','note','star','value','ratingRow','author','favorite','language','pages','category'],
  }
  for(const [owner,owned] of Object.entries(expected)){
    for(const field of fields){
      assert.equal(feedRigNeedsExtra(owner,field),owned.includes(field),
        owner+' extra ownership for '+field)
    }
  }
  assert.equal(feedRigNeedsExtra('coverWall','note'),false)
  assert.equal(feedRigNeedsCategoryExtra('grid','',''),false)
  assert.equal(feedRigNeedsCategoryExtra('grid','today',''),true)
  assert.equal(feedRigNeedsCategoryExtra('grid','','12'),true)
  assert.equal(feedRigNeedsCategoryExtra('waterfall','today',''),true)
  assert.equal(feedRigNeedsCategoryExtra('waterfall','',''),false)
  assert.equal(feedRigNeedsCategoryExtra('list','today','12'),false)

  const metrics={categoryWidth:36,categoryHeight:14,pagesWidth:24,pagesHeight:12}
  const rawGrid=()=>{
    const b=new FeedPlane([{id:'x',source:0.5,ratio:0.5,caption:66}],'grid',420,2,0,0).boxes.get('x')
    const i=feedInk(b,0,0)
    b.ink={...i,date:{x:i.x+8,y:i.y,size:12,alpha:1}}
    return b
  }
  const wfNoTags=()=>{
    const b=new FeedPlane([{id:'x',source:0.5,ratio:0.5,caption:110}],'waterfall',420,2,0,0).boxes.get('x')
    const i=feedInk(b,0,0)
    b.ink={...i,regular:1,
      note:{x:i.x,y:i.y+30,size:12,alpha:1},
      rating:{x:i.x,y:i.y+54,size:12,alpha:1},
      value:{x:i.x+20,y:i.y+54,size:12,alpha:1}}
    return b
  }
  const listNoTags=()=>{
    const b=new FeedPlane([{id:'x',source:0.5,ratio:1,caption:140}],'list',420,1,0,0).boxes.get('x')
    const i=feedInk(b,0,0)
    b.ink={...i,note:{x:i.x,y:i.y+30,size:12,alpha:1}}
    return b
  }
  const rigA=new FeedCardRig()
  rigA.arm(wfNoTags(),rawGrid(),false,'#ffffff',{},metrics)
  assert.equal(rigA.tagLayoutMode,'grid','tagless waterfall to grid uses the grid component as owner')
  assert.equal(rigA.hasNote,true)
  assert.equal(rigA.hasStar,true)
  assert.equal(feedRigNeedsExtra(rigA.tagLayoutMode,'note'),true,'grid owner must render the waterfall note')
  assert.equal(feedRigNeedsExtra(rigA.tagLayoutMode,'star'),true,'grid owner must render the waterfall single star')

  const rigB=new FeedCardRig()
  rigB.arm(listNoTags(),rawGrid(),false,'#ffffff',{},metrics)
  assert.equal(rigB.tagLayoutMode,'grid','tagless list to grid uses the grid component as owner')
  assert.equal(rigB.hasNote,true)
  assert.equal(feedRigNeedsExtra(rigB.tagLayoutMode,'note'),true,'grid owner must render the list note')

  const rigC=new FeedCardRig()
  rigC.arm(rawGrid(),wfNoTags(),false,'#ffffff',{},metrics)
  assert.equal(rigC.tagLayoutMode,'waterfall')
  assert.equal(rigC.hasNote,true)
  assert.equal(rigC.hasStar,true)
  assert.equal(feedRigNeedsExtra(rigC.tagLayoutMode,'note'),false,'waterfall native note stays single')
  assert.equal(feedRigNeedsExtra(rigC.tagLayoutMode,'star'),false,'waterfall native star stays single')

  const tagged=new FeedPlane([{id:'x',source:0.5,ratio:0.5,caption:110}],'waterfall',420,2,0,0).boxes.get('x')
  const ti=feedInk(tagged,0,0)
  tagged.ink={...ti,tags:[{x:ti.x,y:ti.y+30,size:12,alpha:1}]}
  const rigD=new FeedCardRig()
  rigD.arm(tagged,rawGrid(),false,'#ffffff',{},metrics)
  assert.equal(rigD.tagLayoutMode,'waterfall','waterfall tags keep the real waterfall owner')
  assert.equal(rigD.hasTags,true)
  assert.equal(feedRigNeedsExtra(rigD.tagLayoutMode,'tags'),false,'tagged waterfall keeps one native tag owner')
})

test('banner grids split at pane thresholds and keep fixed rows and a partial tail', () => {
  const { FeedPlane, feedRowColumnCount } = GalleryFeedPlane
  for (const [width, columns] of [[364, 1], [671.99, 1], [672, 2], [1600 / 2.375, 2], [999.99, 2], [1000, 3], [2560 / 2.375, 3]]) {
    assert.equal(feedRowColumnCount(width), columns)
    for (const mode of ['list', 'simpleList']) {
      const works = [204, 250, 170, 310, 180].map((caption, index) =>
        ({ id: String(index), source: 0.7, ratio: 0.7, caption }))
      const plane = new FeedPlane(works, mode, width, columns, 20, 10)
      const boxes = [...plane.boxes.values()]
      const gap = mode === 'list' ? 8 : 0
      const cardWidth = (width - 24 - (columns - 1) * 8) / columns
      let y = 20 + gap
      for (let start = 0; start < boxes.length; start += columns) {
        const row = boxes.slice(start, start + columns)
        row.forEach((box, lane) => {
          close(box.x, 12 + lane * (cardWidth + 8))
          close(box.y, y)
          close(box.width, cardWidth)
          close(box.height, mode === 'list' ? 204 : 118.5)
          if (mode === 'list') close(box.coverHeight, 204)
        })
        y += Math.max(...row.map(box => box.height)) + gap
      }
      close(plane.footer, y)
      const paged = new FeedPlane([...works, { ...works[0], id: 'next' }], mode, width, columns, 20, 10)
      for (const id of plane.order) assert.deepEqual(paged.boxes.get(id), plane.boxes.get(id))
      if (mode === 'list' && columns === 2) {
        assert.deepEqual([...plane.window(boxes[0].y + 200, 3)].sort(), ['0', '1'])
        assert.deepEqual([...plane.window(boxes[0].y + 204, 4)], [])
      }
    }
  }
})


test('banner rotation keeps the reading work and split pane uses its measured width', () => {
  for (const mode of ['list', 'simpleList']) {
    const { c, settle } = fixture(mode)
    settle()
    const original = c.center()
    const w = c.viewportWidth
    const h = c.viewportHeight
    const cell = c.cells.find(cell => cell.id === original.id)
    for (const [width, height, count] of [[h, w, 2], [w, h, 1]]) {
      c.surfaceSized(width, height)
      settle()
      assert.equal(c.columns, count)
      assert.equal(c.cells.find(row => row.id === original.id), cell)
      const box = c.plane.boxes.get(original.id)
      close(box.y + box.insetY + box.coverHeight * original.fraction - c.scrollY, original.y * height / h)
    }
    c.surfaceSized(671, 650)
    c.layout.mainWindowWidthPx = 3720
    c.windowResized()
    assert.equal(c.columns, 1)
    c.surfaceSized(672, 650)
    assert.equal(c.columns, 2)
    c.beginPinch(200, 200)
    c.updatePinch(2)
    assert.equal(c.columns, 2)
  }
})

test('scrolling into new fixed banner rows keeps the menu flight and native offset', () => {
  const {c, feed, list, runtime, step, settle} = fixture('waterfall')
  c.resize(712, 650)
  settle()
  const tall = '300'
  const short = '301'
  runtime.natural = (input, bounds) => ({width: bounds.minSize.width,
    height: input.gallery.gid === tall ? 1050 : 700})
  const ticks = []
  c.reorder.feedTick = (_scope, _at, _revision, elapsed) => ticks.push(elapsed)
  feed.mode = 'list'
  c.changed()
  step()
  step()
  assert.equal(c.moving, true)
  const lastElapsed = ticks.at(-1)
  const revision = c.revision
  const animate = c.retarget
  const initialCount = c.cells.length
  assert.ok(!c.cells.some(cell => cell.id === tall || cell.id === short))
  const initialTop = c.plane.boxes.get(tall).y
  c.scrolling = true
  runtime.y = initialTop - 40
  let scrollWrites = 0
  c.scroller.scrollTo = () => { scrollWrites++ }
  c.scroll(0)
  assert.equal(c.moving, true)
  assert.equal(c.revision, revision)
  assert.equal(c.retarget, animate)
  assert.equal(scrollWrites, 0)
  const first = c.cells.find(cell => cell.id === tall)
  const second = c.cells.find(cell => cell.id === short)
  const next = c.cells.find(cell => cell.id === '302')
  assert.ok(first && second && next)
  assert.ok(c.cells.length < initialCount + 40)
  assert.equal(first.inMotion, false)
  close(first.box.height, 204)
  close(second.box.height, 204)
  close(first.box.y, second.box.y)
  close(next.box.y, first.box.y + 204 + 8)
  step()
  close(ticks.at(-1) - lastElapsed, 16)
  assert.equal(c.revision, revision)
  assert.equal(scrollWrites, 0)
  assert.equal(c.cells.find(cell => cell.id === tall), first)
  close(first.box.height, 204)
})
