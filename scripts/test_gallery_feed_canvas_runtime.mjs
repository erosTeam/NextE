import assert from 'node:assert/strict'
import test from 'node:test'
import { readFileSync } from 'node:fs'
import vm from 'node:vm'
import { createRequire } from 'node:module'

const ts = createRequire(import.meta.url)(process.env.TYPESCRIPT_PATH ??
  (process.env.DEVECO_STUDIO_APP ?? '/Applications/DevEco-Studio.app') + '/Contents/tools/hvigor/hvigor/node_modules/typescript')

// Run the production non-DSL methods. ArkUI's frame clock and viewport are
// modeled separately from the cells, so a wrong content offset fails at t=0.
function module(name, deps = {}, end) {
  let src = readFileSync(new URL('../shared/src/main/ets/' + name + '.ets', import.meta.url), 'utf8')
  if (end) src = src.slice(0, src.indexOf(end))
  if (name.endsWith('Canvas')) src += '\n}'
  src = src.replace('export struct GalleryFeedCanvas','export class GalleryFeedCanvas')
    .replace(/@(ComponentV2|Computed|Local|Require|Param|Event|Trace|ObservedV2|Monitor\([^)]*\))/g,'')
  const env = { Color:{Transparent:0}, Curve:{EaseOut:2},exports:{}, setTimeout:deps.setTimeout, DataOperationType:{RELOAD:0,ADD:1,DELETE:2,CHANGE:3}, wrapBuilder:f=>f, detachedListCaption:()=>'list', detachedWaterfallCaption:()=>'waterfall', require:id=>deps[id.split('/').pop()]??{}, $r:x=>x, EffectEdge:{START:1,END:2} }
  vm.runInNewContext(ts.transpile(src,{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}),env)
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
function fixture(mode='grid') {
  const list = new ListModeState.ListModeState()
  const feed = new GalleryFeedCard.GalleryFeedLayout()
  const q=[], runtime={animated:true, y:0, held:0}
  const deps={...base,GalleryFeedPlane,GalleryColumns,GalleryFeedCard,GalleryFeedMotionRig,
    EhConstants:{categoryColor:()=>'#336699'},
    NavStackHolder:{connectNavStack:()=>({isPrimaryPaneGallerySelected:()=>false})},
    "@kit.BasicServicesKit":{systemDateTime:{TimeType:{ACTIVE:1},getUptime:()=>clock*1e6}},
    ListModeState:{...ListModeState,connectListMode:()=>list},
    GalleryListReorderState:{connectGalleryListReorder:()=>({
      hold:n=>{runtime.held=n;runtime.holds=(runtime.holds??0)+1},releaseHold:()=>runtime.held=0})},
    GalleryWaterfallCard:{WATERFALL_TAG_STRIP_HEIGHT:48},
    LayoutSafeAreaState:{connectLayoutSafeArea:()=>({topAvoidHeight:35,bottomAvoidHeight:18})},
    MotionSettings:{MotionPolicy:{curve:()=>1,animated:()=>runtime.animated,delayFor:i=>Math.min(i,10)*22},
      appMotion:()=>({response:.5,damping:.84,duration:x=>x})},
    '@kit.ArkUI':mockArkUi}
  const {GalleryFeedCanvas} = module('components/GalleryFeedCanvas',deps,'  build()')
  const c = new GalleryFeedCanvas()
  c.feed=feed
  c.active=true
  runtime.natural=()=>({width:0,height:0})
  runtime.disposed=0
  c.getUIContext=()=>({natural:runtime.natural,release:()=>runtime.disposed++,vp2px:n=>n*3.5,animateTo:(_,apply)=>apply(),postFrameCallback:f=>q.push(f),px2vp:n=>n/3.5,
    getMeasureUtils:()=>({measureTextSize:o=>({width:o.textContent?o.textContent.length*18:24,height:o.maxLines?114:48})}),
    getPromptAction:()=>({showToast(){}})})
  c.scroller={scrollTo:o=>runtime.y=o.yOffset,currentOffset:()=>({yOffset:runtime.y})}
  c.viewportWidth=1276/3.5
  c.viewportHeight=2848/3.5
  feed.mode=mode
  list.setWidthFor(mode,110)
  const works=Array.from({length:400},(_,i)=>({gid:String(i),imgWidth:400,imgHeight:300+i%4*70,
    title:()=>String(i),simpleTags:[1],favNote:''}))
  works[100].gid='4417407'
  works[103].gid='4417125'
  works[101].gid='4419176'
  feed.replace(works)
  c.aboutToAppear()
  c.relayout(false)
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
  list.fixedHeight=false;c.changed();settle()
  c.record(cell(id).measureKey,268)
  c.record(gridKey,66);c.record(key,66)
  await Promise.resolve()
  close(cell(id).box.height,268)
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
  // r26 selected Cover in the old clip as soon as the destination changed.
  for(const [from,factor] of [[grid,1.895],[list,2.47]]) {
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

test('r27 adaptive neighbour must not restart a live spring or starve its stable sibling',async()=>{
  const {c,feed,list,cell,runtime,step}=fixture('waterfall')
  list.fixedHeight=false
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
  close(cell('4419176').box.coverHeight,738/3.5)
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

test('r32 rev9 batches separate caption callbacks before advancing the same spring',async()=>{
  const {c,list,feed,step,settle}=fixture('waterfall')
  list.fixedHeight=false
  feed.mode='list'
  c.changed()
  const revision=c.revision
  let planes=0
  const make=c.makePlane.bind(c)
  c.makePlane=()=>{planes++;return make()}
  // rev9 had 8 retargets in one tick, then 5 more. Separate microtask
  // turns reproduce the delivery pattern, using recorded list heights.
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
    assert.equal(cell.incoming,'list')
    // If detached measurement is unavailable the actual incoming row
    // still reports its height, independently of the drawing width.
    Object.assign(caption,{available:cell.textWidth,target:cell.measureWidth,
      measurement:cell.measureKey,measured:(key,h)=>c.record(key,h),room:200,clearance:0})
    const displayed=caption.onMeasureSize({},[
      {measure:o=>{
        if(o.maxWidth===cell.textWidth)return {width:cell.textWidth,height:387/3.5}
        close(o.maxWidth,1192/3.5*2/3)
        return {width:o.maxWidth,height:heights[i%heights.length]/3.5}
      }}
    ],{})
    close(displayed.height,387/3.5)
    await Promise.resolve()
    await Promise.resolve()
    if(i===7 || i===12){
      step()
      if(i===7) rows.forEach((cell,j)=>close(cell.box.y-c.scrollY,old[j]))
    }
  }
  assert.equal(planes,2)
  assert.equal(c.revision,revision)
  rows.forEach((cell,i)=>close(c.plane.boxes.get(cell.id).height,Math.max(1192/10.5/.71,heights[i%heights.length]/3.5)))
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
  list.fixedHeight=false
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
  close(c.plane.boxes.get(id).height,738/3.5)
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

test('R124 settled cards return to the static layout a few per frame, and a scroll releases the rest at once',()=>{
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
  // A scroll while cards are still held returns all of them in the same task.
  feed.mode='waterfall';c.changed()
  for(let i=0;c.moving&&i<100;i++) step()
  assert.ok(held()>0,'cards are still held right after the final tick: '+held())
  runtime.y+=200
  c.scroll(0)
  assert.equal(held(),0,'scrolling releases every held card at once')
  settle()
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

test('adaptive list reserves the full caption before settling and during a fling',async()=>{
  const {c,feed,list,runtime,step,settle}=fixture('list')
  // 201 Non-H R134p, layout_cand_list: four consecutive measured captions.
  // 4426022 has a 154px title and 360px of chips in a 1192px wide card.
  const heights=new Map([['4426134',560],['4426116',648],['4426022',828],['4425755',648]])
  feed.replace([...heights.keys()].map(gid=>({gid,title:()=>'',simpleTags:[],favNote:''})))
  c.scrollY=runtime.y=0
  c.reloaded()
  runtime.natural=(input,bounds)=>{
    assert.equal(input.mode,'list')
    close(bounds.minSize.width,1192*2/3)
    return {width:bounds.minSize.width,height:heights.get(input.gallery.gid)}
  }
  const tall=()=>c.plane.boxes.get('4426022')
  const check=(height)=>{
    close(tall().height*3.5,height)
    close(tall().coverHeight*3.5,height)
    close((c.plane.boxes.get('4425755').y-tall().y)*3.5,height+28)
  }
  check(714)
  list.fixedHeight=false
  c.changed()
  const row=c.cells.find(v=>v.id==='4426022')
  assert.ok(row.rig.maxCoverH*3.5>=828-1e-6,'cover reserve at launch: '+row.rig.maxCoverH*3.5)
  step()
  check(828)
  settle()
  const writes=[]
  c.scroller.scrollTo=o=>writes.push(o.yOffset)
  c.scrolling=true
  for(const h of [648,828]){
    heights.set('4426022',h)
    c.recordLive(row.measureKey,h/3.5)
    await Promise.resolve()
    check(h)
    close(row.box.height*3.5,h)
  }
  c.scrollStopped()
  await Promise.resolve()
  check(828)
  assert.deepEqual(writes,[])
  // A page append can make the row visible before any live callback.
  const rows=[...feed.rows.values()]
  feed.replace([])
  c.reloaded()
  feed.replace(rows.slice(0,2))
  c.reloaded()
  c.scrolling=true
  feed.replace(rows)
  c.reloaded()
  check(828)
  close(c.plane.boxes.get('4426134').height*3.5,560)
  c.scrollStopped()
  assert.deepEqual(writes,[])
  // On 201 the live Row of a prefetched item reported the parent's
  // 560px ceiling, even with its footer 420px below the card (4429116).
  feed.replace([])
  c.reloaded()
  c.viewportHeight=1450/3.5
  heights.set('4429116',1008)
  feed.replace([...rows.slice(0,2),{...rows[2],gid:'4429116'},rows[3]])
  c.reloaded()
  settle()
  const prefetched=c.cells.find(v=>v.id==='4429116')
  assert.ok(prefetched.box.y>c.viewportHeight)
  c.scrolling=true
  c.recordLive(prefetched.measureKey,159.89268275669642)
  await Promise.resolve()
  close(prefetched.box.height*3.5,1008)
  close((c.plane.boxes.get('4425755').y-prefetched.box.y)*3.5,1036)
  // A delayed, pixel-rounded callback from the old parent must not shrink it.
  c.recordLive(prefetched.measureKey,559/3.5)
  await Promise.resolve()
  close(prefetched.box.height*3.5,1008)
  // Same id and same constrained height after the tag text changes.
  feed.rows.get('4429116').simpleTags=[{text:'LoveLive!Days'}]
  heights.set('4429116',828)
  c.recordLive(prefetched.measureKey,1008/3.5)
  await Promise.resolve()
  close(prefetched.box.height*3.5,828)
  assert.deepEqual(writes,[])
  c.scrollStopped()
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
