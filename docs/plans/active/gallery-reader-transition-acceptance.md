# Gallery 与 Reader 转场验收契约

- **状态**：active，转场实现、复查和实机结论的阻断契约
- **适用范围**：列表卡片到 GalleryDetail、GalleryDetail 返回列表、缩略图到 Reader、Reader 返回缩略图
- **原则**：验收渲染结果，不验收实现意图。用一个新问题遮住旧问题仍然是失败。
- **执行入口复核**：2026-10-07。当前 Reader 的版本、命名接受、未验收条件和唯一下一项动作
  只取 NextN `docs/plans/active/shared-reader-replacement-work-order.md`。本文保留转场行为契约及
  日期证据，不另设执行队列。旧设备、旧“当前/下一步”、旧失败或通过结论均不能直接调度现在的操作。
- **历史失败结论（2026-08-30）**：`reopened / failed QA`。当时用户实测确认，从 GalleryDetail 进入 Reader
  后的返程全部退回系统动画。原因是未提交候选重新加入了“全屏恢复状态栏后必须观察到目标缩略图
  矩形变化”的等待条件；目标矩形本来保持不变，该条件等待满 60 帧后必然走系统 POP。该失败条件
  已从 NextE 和 NextN 的工作区清零。随后提出的第二个未提交候选又把状态栏恢复移到自定义返程
  完成之后，用户当场确认这是第三次复活已修回归；该候选作废，必须先恢复最后已提交时序，不能
  继续叠加替代实现。当时没有已接受的新候选；最新有效结论以唯一工作单的具体版本和路径为准。

## 详情阅读按钮往返

2026-12-24，Orca #20，NextE 本地 `c9b4929d` 上复查。旧候选 `6a225b6a` 的 Non-H 原录屏 `groupE_orig.mp4` 在 38.68 秒附近由胶囊拉成长块，加载提示与旧按钮标签同时出现在运动框内。`groupFinalRest_orig.mp4` 约 99.77–100.03 秒仍把页图缩成白色胶囊，随后才恢复「继续 P2」。旧测试证明打开了正确页码，不能证明交接正确。

对照 Koma `2d05372c0` 的 `ReadButtonTransition.ets`。过去图标和文字的快照独立按原尺寸绘制，胶囊展开时字形留在原尺寸。用户明确要求整颗按钮形变后，横竖两种布局的外框、图标和文字共用进度，字形尺寸按当前框变化，在阅读内容进入前渐隐。进场和正常返回分别读取屏幕四角，返回重测按钮和最新标签。中途反向沿用当前形状和正文透明度。保留缺失快照时的原回退。

201 竖屏的签名候选 `92f3cbc658d5401129c49576b96050e445dd2d56e49d16547cfb40042beccf83` 从真实 Non-H 作品 4427659 普通详情进入第 1/56 页。底部导轨、居中纵向分别验证光感和实心主色的开合及打开后立即返回。复核起手前静息、首动、完整运动、末动和恢复静息后，字形可见地随框变大和收小，近全窗保留圆角。光感返程的早期候选 `255909ec` 在 `atomic-vertical` 约 5.94 秒出现短暂字形模糊；最终包在原生材质恢复后继续绘制落点字形，等原生控件具备绘制机会再撤下。所录四组落稳帧的按钮底色局部像素亮度平均绝对差为 0–0.23/255。该数值用于对照静息，不代表中段流畅度。

合并前补测发现 `merge-first-open` 的自然加载中，进度条短暂叠在正在放大的图标上。最终签名包 `5081099407e3f7d63fc7bee9ee14d0722ae270e28b22e3ea3ab21f24ebc5d17a` 在起手时锁定是否处于加载中。加载时按钮图标与文字先退场，再显示阅读器加载反馈，改动只涉及透明度，几何和阅读器显示时机保持原进度。展开中返回沿用当次规则。

最终包的 201 实拍中，`merge-final-cold-vertical` 由真实 Non-H 4427438 打开第 1/153 页，按钮字形退出后才出现加载进度，原片 2.605 秒显示首图，随后正常返回；第二次展开到中途时退出，按钮沿当前形状收回。4427659 的「继续 P2」在两种布局和两种材质均从普通详情进入第 2/56 页并回到原按钮，关闭阅读器缩略图转场时走原生侧滑。主线 `6a225b6a` 与最终包的同作品竖排光感「继续 P2」静息布局框一致，转场前按钮局部亮度平均绝对差为 0.261/255。最终包的四组续读及一组首图加载片中，最初静息和最后落稳的对应局部差为 1.085–1.675/255。这里比较的是实际画面像素，范围仅限按钮附近。

原片、时间戳、静息对照、原速和慢放及早期失败片保存在 `.hvigor/outputs/device201__LMR-AL00/not-applicable/portrait-1276x2848/read-button-cd6c5845/`。201 测试后已恢复订阅、居中纵向、光感材质、阅读器缩略图转场开关、锁屏超时与测试作品原页位置。其他惯用手一侧、横屏、分屏、下载直读和详情缩略图直入沿用既有实现，本轮未单独实拍。

最终签名构建、804 个加载与已解码的往返姿态回放、9 项现有动效设置和详情默认行为测试通过。额外运行的阅读器脚本在主线和最终候选结果相同，均为 7 通过、3 失败；失败位于两项已有根入口源码断言，以及阅读位置测试的缺失模拟对象。

## 已采用连续缓存v3组合（2026-10-26）

- 用户已明确采用v3；Kit a9d7c641保e3f3cc1原生加载交接，E仅更新现有子模块，不改E宿主普通/缩略图转场。197 ALN-AL80竖屏1260×2720，签名Release38196282B/1.3.6code42明确覆盖。
- 普通下载标题直接进入4212986原13/19。165分页→连续及普通/三组8000快反向完整542帧已审，正文连续无整页短空；旧末段恢复输入未选中LTR，166实际15/19连续的失败保留，未按脚本注入宣布恢复。
- 167实际菜单确认后，168原LTR→远移7→原13→正常Back完整166帧已顺审，原5–10反馈保持至11原图显示，两个跳页也有原反馈。169原LTR勾选/13/19及原2下载回读。质量、SR/处理设置和原进度保留；不把暖缓存录像当FPS或自然异常验收。
- 原件沿NextN现有共同reader-loading-background-20261011/.../shared-mutual/adopted197-nexte-*；完整队列及精确同步/CI仍取Koma CURRENT_STATUS.md。本仓既有全CI预检已通过，不新建工作单或App标签。

## 模式切换与当前原生图片加载（2026-10-25）

- 仅加载修复v2，Kit e3f3cc1（与所测7334B补丁相同）；E签名Release38191754B/1.3.6/code42，197 ALN-AL80竖屏1260×2720。E075稳定57、E078首修仍有短空的失败保留。080同Neptunia11/19模式往返全202帧及原114/119/120已审，原图前反馈保持，随后退出；恢复原LTR13/19。
- 085从原下载封面到详情首缩略图，飞入→缓存原图→滑块恢复13→返回全144帧已审，原31/35/39和80/82另看。入场过渡低清预览随后成为清晰原图，本次未形成自然网络等待；跳13时保留反馈到原图。返回13不是原首缩略图，实际返程为系统回退，不声称这段为缩放返程。
- 086详情实读“继续 P13”、原2下载及桌面。未改转场开关、偏好、缓存或质量；共同职责见Kit Consumer contract。三宿主构建与E既有CI预检成功，精确同步/CI另记。原件沿本仓`continuous-reader-performance/.../mode-loading2197-nexte-*`；两级缓存v3未夹带。

## 上栏实际显示时序（2026-10-25）

- 共同57c65de、E签名38194009B Release1.3.6/code42，197 ALN-AL80竖屏1260×2720。普通已完成下载标题直接进入Neptunia原13/19，未经过详情；069输入原预期写“详情”，以实际原片/布局为准，不补造Read按钮动作。
- 070全65编码帧/2联系表及原5/6/7、20/21/22已亲审：两次先见系统状态栏，上栏首帧就在最终位置，无下移；正常Back回原2项下载，071回桌面。原偏好与13/19保持，未清缓存、改缩放或入场动效。
- 原因与实现只维护在Kit Consumer contract：setter返回不是实际显示完成，适用窗口等原生area后提交。零区域真实窗口、在途快速取消、其他布局/Legacy和入场动效未由此接受。当前完整队列仍见Koma CURRENT_STATUS.md。
- 原件：本仓`.hvigor/outputs/continuous-reader-performance/device197__ALN-AL80/not-applicable/portrait-1260x2720/chrome-native197-nexte-*`；精确依赖采用提交与CI待收尾，未发新tag。

## 缩略图到原图交接（2026-10-24，4bf42eb具名验证）

- **失败保留**：E022第120帧仍是放大低清图且进度已退；原4a4659d的交接接受结论撤回。它只修复请求等待期，解码回调时entry仍把原图opacity设为0。旧录屏与CI保留，不能抵消该反例。
- **共同修复**：4bf42eb由现有entry的匹配页/slot/load和原图透明度决定隐藏期；解码后仍隐藏时保留加载反馈，原有reveal放行原图时一同退出。没有新宿主遮罩、延时或转场/样式/缓存改动；保留可读旧图及终止错误的既有分支。反例检查先失败，修改后相关43项及全536项通过。
- **197普通入口**：N38202032B/1.0.7code10与E38178566B/1.3.6code42均明确安装。E027实际Non-H4277955全151帧/5联系表；N032实际Non-H686734全269帧/8联系表，均按顺序亲审并另看原91/92：91低清预览+原加载面板，92清晰原图且面板退出，正常返回同缩略图。E022误判不再沿用；只接受这两个具名入口。
- **构建与边界**：N/E/K签名Release完成；K没有entry preview输入，仅构建不称K缩略图验收。E现有CI preflight通过。其他模式、Legacy和自然异常未由本轮接受。原件沿NextN `.hvigor/outputs/reader-loading-background-20261011/.../shared-mutual/thumbnail-reveal-*`，命令/原始PTS/全部解码帧保留，哈希关闭。
- **状态**：共同Kit及N/E精确提交同步待收尾；唯一未完成队列仍是Koma CURRENT_STATUS.md。N033已普通返回原Downloads、原686744仍2/2；034已正常返回E画廊与Koma原书架，原4212986未操作。

## 2026-10-24 缩略图加载反馈（旧4a记录，交接结论已撤回）

下列旧帧判定已被用户反例否决；当前结果见上方4bf具名验证。

- 当前用户报告N/E缩略图无指示器。3a7b56d以预览可见关闭加载，测试接受错误预期；共同4a4659d移除预览对请求生命周期的输入，保留原指示器、背景、解码身份、原图互斥、转场和系统栏。
- N/E/K签名Release构建成功。E38170923B/1.3.6/code42于197的020明确安装成功。旧E4277842/019真实等待无反馈；修复E4277864/022从普通Non-H列表→详情首缩略图→Reader→Back，全189帧/6联系表按序亲审，85–119有原面板，120起原图无覆盖，返回原缩略图正常；85/118/120原帧另审。
- 源manifest预期4277811，但列表重入已更新，实际打开4277864，以日志/原片为准并保留原回执。未清缓存、注入延时、改网络或偏好，原4212986未操作；023普通Back回画廊。N独立路径与恢复见共同工作单，不替代E结果。
- Kit全536项、E现有CI preflight及V1零文件检查通过；这些检查不替代上述原片。仅接受本入口加载、原图交接及返回，不外推Legacy、其他模式或异常。精确推送CI继续，唯一队列仍为Koma工作单。

## 2026-09-20 起的日期证据（不取代唯一工作单）

### 2026-10-04 模拟器首次未缓存图片交接（OPEN）

- 当前有限工作由 NextN 的 `shared-reader-replacement-work-order.md` Package5
  唯一 ACTIVE 行管理；仅使用已授权模拟器，保留旧版回退。
- 源码及录屏隔离出 root proxy 在等待阶段遮住共享加载提示、placeholder
  跨容器 zIndex 遮挡，以及共享 Stage 缺少已有 Native 过渡面板。候选恢复
  原层次及既有面板，不改变转场几何、导航、菜单、缓存、就绪门槛或时长。
- E6c07692b 的普通详情页未缓存 tile17 录屏257b8a63 已出现加载进度，
  解码后 Stage 消失，但170–174 存在整图短暂变暗，候选未通过验收。
  当前 E 在 OPEN_PROXY_HANDOFF 才挂载 placeholder；复用 NextN708f33260
  已有的 root-owned OPENING 提前挂载条件，避免交接动画中的冷挂载。
- E5684f474 录屏8fa557b7 的1–971覆盖未缓存25、缓存再入及转场中断；
  原始146→147无整图变暗，飞入及返程保留。但184–185正文上残留裸100%，
  187已消失，候选仍未通过。Native在当前Image解码时隐藏提示，共享送显ACK
  在下一帧才处理；只复用已有、匹配当前页/slot/两种请求编号的decoded target
  隐藏入场提示，保留准备反馈和资源释放ACK，不加状态或延时。
- 共同补丁14507f52仅取消两个fill节点的隐式上下树动画，保持进度运动。
  三消费者新包构建成功。Ed4ef1749未缓存36录屏d58caf80原始7–971已核对：
  飞入130–155、面板156–221和真实25%/100%保留缩略图；原始222首次正文
  已无进度条/标签/面板。缓存再入609–624及返程保留图片，793未到完整目标
  时从794开始返程，800/801缩回、813详情稳定。0–6为录制启动旧画面，排除；
  联系表222与原始像素不符，以原始像素为准。本次E路径接受，旧216独占原因、
  FPS与全面替换未证明。普通缩略图3/返回已恢复“继续 P3”。同源N/K已安装，
  重新加载/返回保留图片与进度；但无缩略图入口仍有一帧加载文字叠在正文上
  （N原始319，K原始93/273），下一帧消失。该路径保持OPEN，不以资源送显ACK
  同步化或各宿主新状态修补。提交本次缩略图交接切片后，继续既有有限章节/
  自动阅读验收；保留普通首帧、布局与F2独立缺口。

- 下列“最终候选”“DEVICE PASS”或类似措辞只能作为对应日期、旧实现／旧包的
  对比材料，**不是**当前 shared-reader 候选的整体验收。完整替换仍未接受；未知、
  未复核或仅有静态依据的路径一律不得记为通过。
- **F1 GRID：`path-pass / same-HAP Legacy comparator captured+reviewed`**。237 的同一签名 HAP、
  同一资料 `4200057`、同一 Grid 缩略图 index `1` 已分别以 Legacy（无 shared Want）与 Current Shared
  启动录制；资料每次均由当前页面语义与既有详情路由重新定位，未复用历史坐标。Legacy 工件为
  `.hvigor/outputs/device237__VDE-AL00/not-applicable/portrait-1320x2120/`
  `nexte-f1-legacy-same-source-20260920/recording/nexte_f1_legacy_same_source_grid_lifecycle_20260920.mp4`
  （SHA-256 `57a9ff02ca87c4d77aed7dcf51be64240b808f595862e63734c0d48e0da5c407`），Current Shared 工件为
  `.hvigor/outputs/device237__VDE-AL00/not-applicable/portrait-1320x2120/`
  `nexte-f1-current-shared-same-source-20260920/recording/nexte_f1_current_shared_same_source_grid_lifecycle_20260920.mp4`
  （SHA-256 `3c31f1708a7d7170d690e8825a4161354d2cba935376bab6da3733e2796a74a3`）。两段均覆盖缩略图进入、
  正常 Back 返回与同项再入；VFR 全解码后 Legacy 为 325 帧，入口／返程／再入运动区间分别为
  `0.948522–1.202211s`、`6.374100–6.576111s`、`10.695611–10.950189s`，Current Shared 为 207 帧，分别为
  `1.127211–1.377844s`、`6.556089–6.787211s`、`11.009311–11.268656s`。逐帧视觉复核确认两者在这一路径
  均保持连续的源缩略图几何／透明度交接，返程结构匹配，未见系统 POP 或全帧黑屏；因此只清除了 F1 的
  Legacy 对照边界，**不**改变本文的整体 `reopened / failed QA` 状态，也不替代 F2、自动翻页宿主实机或
  其他 Reader 路径的复核。
- **初始 chrome／全屏：`path-pass`（限定当前 GRID 入场）**。稳定布局仅含阅读面、页码和增强状态；
  没有 Reader 顶栏或底部控制栏。该项不替代其他入口、设置改变或退场的复核。
- **F2 缓存／新处理页后翻页连续性：`unreviewed`**。尚未取得同条件旧实现录屏、PTS 或真实处理页
  的往返证据。
- **NextN `forceReload` 缓存维护：`source-audited / fixed-awaiting-verify`**。`d707a9ae` 已让共享资产
  取得 cache lease、在实际呈现后 `markPresented`、由资产释放时归还 lease；适配器仍将
  `forceReload` 传入既有缓存服务。需要以真实失败重试场景复验，不得只凭提交或测试关闭。
- **NextE 按页图片源：`source-audited / F2-runtime-pending`**。共享适配器以 page key 保存已解析的
  `EhGalleryImage`，并在重载后写回；`frame.asset` 在当前实现用于精确的请求／页定位，并非持久
  图片源。它与旧 VM 的跨页缓存语义尚缺 F2 的动态对照，不能标为等价通过。
- **自动翻页目标就绪：`source-audited / fixed-awaiting-verify`**。旧 NextN 仅等待当前可见面后直接
  请求下一页；旧 NextE 在移动前要求目标已解码或已有解析图片 URL；旧 Koma 在移动前要求目标已解码，
  或 canonical URI 非空且未失败（明确适用于 `preload=0`）。共享控制器仍是唯一的计时与导航所有者：
  NextN 使用当前面门槛，NextE/Koma 声明 source 门槛。`ReaderPage.bodySourceReady`／`bodySourceFailed`
  是独立的正文源事实，绝不复用 `thumbnail.available`：NextE 的 `sUrl` 只建立 preview，目标只有在
  `ImageResolveService.resolve()` 写回非空 `imageUrl` 后才就绪；Koma 只接受非占位的 canonical `imageUri`。
  目标不必先存在于 native render window；完整 dwell 到期后控制器发起一次共享的目标预热，源事实更新后
  才重新计满完整 dwell。失败会保持停等，直到新宿主源事实到达，或用户对该页的 ORIGINAL 重试实际呈现成功；
  后者明确写回 `bodySourceReady=true` 并清除 `bodySourceFailed`，返回后才开始新的完整 dwell。停止、关闭或
  导航（即使随后回到同一 index）都会取消该预热代次，迟到 resolve 不得写回。`preload=0` 也走该预热事件，
  双页目标要求所有 source part 就绪。当前 `reader-kit` 的自动翻页／paged-session／policy 选择集 61/61 通过，另有
  NextE `sUrl` 有值而 `imageUrl` 未解析的契约反例 1/1；NextE、NextN、Koma 三个 debug 签名构建亦已通过。
  这些仍只是静态集成依据，需要各宿主真实自动翻页复验，不得凭合同测试或构建关闭。
- **三宿主菜单、设置、动作与生命周期映射：`unreviewed`**。后续只补实际缺口，并为每项附上旧／新
  源码映射及匹配证据；不会建立一个没有实施价值的全新大矩阵。

## 2026-09-14 平板 Split 源卡片修复（DEVICE PASS，限定所报路径）
## 2026-09-21 标准非H测试内容（监督指令，后续设备链统一使用）

- **内容策略**：自本日起，后续所有设备链（含交接给验收任务的链）只使用本节登记的标准非H
  测试内容。历史已闭合的 H 内容证据（含 `4200057` 各链）不重开、不改写；旧 H 画廊断点一律作废，
  不续跑。非H判据以布局 dump 的文本元数据为准（标题／标签／分类，无成人标记），不以看图判断。
- **device237 标准画廊**：`e-hentai.org/g/4203217/ff4ccabae3/`（gid `4203217`，token
  `ff4ccabae3`）。标题 `[正八面体展開図 (somori)] RE:Dawn (Fate/Grand Order) [DL版]`；分类徽章
  `Non-H`；标签 `原作:Fate/Grand Order`、`角色:Archer`；日文、124 页、186.4 MiB、上传者 `useroo`、
  发布 `2026-09-21 08:08`。证据：`.hvigor/outputs/nexte-237-nonh-gallery-20260921/`
  `04-gallery-info-url/info.json`（URL 行 `[72,713][1236,755]`）与 `03-open-candidate-detail/detail.json`
  （分类徽章 `[1040,990][1202,1062]`）。
- **入口语义锚点（237）**：shared 首页顶栏「Non-H」分类页签 → 结果卡按标题文本定位（当前标准卡
  标题文本见上行）→ 详情页信息栏（含 `Non-H` 徽章，整栏可点）→ 「画廊信息」页 Gid/Token/链接行。
  Reader 直启统一走既有 readerLab want：`--pi readerLabWork 4203217 --ps readerLabChrome true
  --ps readerLabProgressReadWrite true`。坐标一律从当次新鲜 dump 推导，禁止复用历史坐标。
- **device197 标准画廊**：未定。须在 197 下一次租约内按同一文本元数据流程实测确定后回填本节，
  不得预先指派。

### 2026-09-21 全屏设置运行时证据（非H链，DEVICE PASS，限定本文所述路径）

- **链路**：标准非H画廊 `4203217`（见上节）+ 候选 `536212b5…`（host `831eb925`、reader-kit
  `c2c528d`），readerLab 直启参数
  `--ps readerLabWork 4203217 --ps readerLabUnit ff4ccabae3 --ps readerLabPage 0 --pb readerLabChrome
  true --pb readerLabProgressReadWrite true --pb readerLabPreferencesReadWrite true`。证据工件在
  `.hvigor/outputs/nexte-237-nonh-gallery-20260921/` 与
  `.hvigor/outputs/nexte-237-fullscreen-nonh-20260921/`（01–18 号 manifest + dump/截图）。
- **结论**：原值 全屏=开（run 09 dump Switch checked=true）；切为关后（run 10 Switch=false），
  chrome 隐藏时系统状态栏保持可见（run 12 dump：rkit chrome 节点全无、`status_bar_clock`/
  `battery` 节点仍在；同帧截图一致）——与 `NextEReaderLabPage.ets:864` 的
  `statusVisible = !fullscreen || visible` 相符。force-stop + 同参重直启后再次隐藏 chrome，
  状态栏仍可见（run 14 dump），重开后 sheet 内 Switch 仍为 false（run 16），持久化成立。
  恢复点击后（run 17）chrome 与系统状态栏节点同时消失，回到 原值=开 的行为签名；偏好已还原。
- **代码级事实（后续直启类链必须遵守）**：1) `readerLabWork` 只接受字符串 want 参数，`--pi` 会被
  `reader-kit ReaderLabLaunch.ets captureReaderLabWant` 静默丢弃（停留在首页；本日 run 01 与此前
  `nexte-237-fullscreen-setup-gate` 的「无 rkit 节点」即此因）；2) 宿主设置齿轮只有在
  `readerLabPreferencesReadWrite=true` 时才是 `rkit-host-settings`，否则同一位置回退为
  `rkit-runtime-settings` 运行时菜单，`全屏` 行不可达（`ReaderChrome.ets` 双态按钮）；3) 不带
  `readerLabUnit`+`readerLabPage` 时新画廊可能出现「页面目录加载失败」，应用内重试按钮不在本链
  允许动作内，改以补全参数的纠正分支解决；4) `bm dump`：bundle `com.erosteam.nexte`、
  versionName `1.3.4`，shared 首页 QuickBackText 显示「NextN」（label 发现项，不影响包身份）。
- **边界**：本节只覆盖上述直启路径的全屏设置读写与状态栏联动；缩略图入口、F2、其他设置项不在
  其内。237 租约已释放，屏幕超时覆盖已还原。


- 依据：用户在 NextN 报告瀑布流竖屏打开 A、横屏 Split 后 A 隐藏，选择 B 替换详情后 A 持续隐藏。
  源码对照确认 NextE 两种转场具有相同清理缺口，用户授权两项目修复并在103验证。
- 树与实现：真实 Home → WaterFlow → FlowItem → SourceSlot → 原卡片／EhThumbnail。SourceSlot
  订阅现有 NavStackHolder.isSplitMode；hidesSource 在物理 Split 的 OPEN 恢复源显示并保留竖屏返程上下文。
  现有 willShow(REPLACE) 按旧 gid + destinationId 清理活动及挂起槽，保留最近父级，不做全局 reset。
  卡片几何、背景、标题、滚动所有者、动画时序和 Reader 均保持原实现。
- 原生回归：显式选择 GallerySplitTransitionTrial；真实 Home 的两张卡片分别完成 coverExpand／seamless
  的竖屏打开、横屏 Split、旋回竖屏 Back、Split 直接 Back、B 替换、替换后竖屏 Back、再次打开 A 返回。
  实际 B 路由 gid、secondaryEntryGalleryGid、栈深和旧上下文清理断言通过。103 MLR-AL00 结果1/1，83.331s。
- 视觉验收：每模式六个完整页面截图及原生树均已复核，共12组；应用根竖屏[0,107][1600,2560]、
  横屏[0,107][2560,1600]。左侧 A 封面与文字在 Split 和 B 替换后均可见，返回和重新打开正常。
  连续录屏按顺序审查接触表006–032（原帧240–1535，PTS24.130067–149.875433s），另查23张原图。
  主代理独立复核原帧318/679/680/972/1032/1282/1352/1368，覆盖旋转、替换交接及返回；
  未发现本问题对应的持续源卡空洞。Split Back 后右侧空态不属于左侧源卡丢失。
- 构建：main 签名构建18.861s，ohosTest11.302s，V1 inventory 为0 file(s)，git diff --check通过。
  main SHA-256：09e402d606f65fc143382ab914dfda144ab88bb1193a6ea841771d870f233b11；
  ohosTest SHA-256：5bc02161165d2895a337909ad1417eb34142a00a2d2e0b88c6d4e776aab39022。
- 证据由协调任务保存在 NextN 的 .hvigor/outputs/gallery-split-fix-20260914/：
  matepadpro-lab103__MLR-AL00/not-applicable/mixed/nexte-native-01/、nexte-motion-01/ 与 nexte-frames/。
  目录保留完整 run-metadata、原始 manifest、截图、layout、录像、编码帧及PTS映射。
- 收尾：两项目均恢复测试前列表／转场／分栏设置和 preferred orientation；导出后移除临时录屏媒体。
  power-shell timeout -r 后回读 Timeout600000ms且无覆盖；103租约已释放并通知协作任务。
  所报 Home 瀑布流路径无待执行的实机动作。
  嵌套同 gid 不同 destination 的父级保留仅有身份匹配源码依据，本次未做该实机矩阵；
  本段不关闭上方历史 Reader 验收缺口。

## Reader 全屏返程负面约束

- GalleryDetail 和全部缩略图页的目标缩略图不会因为 Reader 显示或隐藏状态栏而被定义为“必须移动”。
- **禁止以观察到目标缩略图矩形变化作为自定义返程前置条件。** 该方案曾被 `b5ffd012` 删除；
  2026-08-30 再次引入后，用户实测确认它会让 GalleryDetail 返程等待超时并退回系统动画。
- `setSpecificSystemBarEnabled()` 的 Promise 返回不表示系统栏显示已经完成。不得在恢复请求与其后续
  布局提交之间测量返程落点，再用延时、旧 inset 或“坐标必须变化”猜测提交时机。
- **禁止把状态栏恢复移到自定义返程完成、所有权交接或 overlay POP 之后。** 当前已提交实现是在
  Reader 关闭准备阶段发起恢复；不得以规避测量竞态为由再次延后。旋转、折叠或窗口变化后仍应
  测量当前实时目标，不能缓存进入 Reader 时的旧几何。

## 阅读按钮更新时机硬禁令

- **禁止退出端更新**：不得在 Back、Reader 开始关闭、关闭动画、overlay pop、`aboutToDisappear()`
  或返回 GalleryDetail 后才把阅读按钮更新为本次会话的页码。
- **禁止点击端更新**：不得在点击阅读按钮、点击缩略图、发起 Reader 导航或 Reader 第一帧出现时
  立即把阅读按钮更新为目标页码。
- 两个端点都不是候选方案。当前固定触发点是：打开飞行到达全屏后，先挂载 Reader 内部占位层，
  等待一个渲染帧完成根代理到 Reader 的所有权交接，再发布实际起始页。大图是否解码完成不参与判定。
- 任一禁令被命中，静态检查、构建或其他转场画面即使通过，该候选仍直接判失败。

## 历史执行账本（2026-08-25 至 2026-08-30）

- **2026-08-30 作废候选 HAP SHA-256**：`2e6f775b4f95c912b46d964c29e30f35c1cb42b7d47f7c11c97f6505971c7c8b`。
  该候选把状态栏恢复移到返程完成后，属于已知回归，不得安装、验收或作为后续基线。
- **2026-08-25 旧候选 HAP SHA-256**：`39e6e1462e55e497985756d11ee3a9cbdf38ce31819f4289844b6c796e23ce0a`
- **设备**：`192.168.50.237:12345`。设备连接状态和租约每次恢复任务时必须重新确认，不能把本条当作持续授权或在线证明。
- **已完成静态门禁**：`git diff --check`、四套 string JSON 解析、V1 decorator inventory `0 file(s)`、
  read-progress contract `64 assertions passed`、read-progress RDB contract、签名构建 `BUILD SUCCESSFUL`。
- **review 修复**：Reader 在 `OPEN_PROXY_HANDOFF` 的单帧窗口内翻页时同步补发 presentation-settled
  信号，避免后续整个会话都失去进度发布资格；详情 POP 被取消时恢复完整圆角、内容和 chrome；
  封面回程重新挂载网络图时重新等待本次 `onComplete`，其间由点击快照覆盖，不能复用入场的
  ready 状态制造首帧空白。
- **独立设置**：`layout.readerThumbnailTransitionEnabled` 单独持久化，修改详情转场模式不再改写它；
  旧配置首次迁移时，两种自定义详情转场默认开启 Reader 转场，系统默认模式关闭。界面文案为
  “阅读器缩略图转场 / 在缩略图与阅读器之间使用缩放转场”，不再写冗余的“独立”。
- **精确最终候选 237 证据**：目录 `.hvigor/outputs/reader-transition-review-237-20260825/`。`12` 在
  `f12f…` 中先确认最终简洁文案、详情“一镜到底”和 Reader 开关开启；`14` 的连续帧与日志确认
  同一模式下右侧 P12 仍依次到达 `armed`、`open_proxy_handoff_started`、
  `open_content_handoff_started`、`open_finished`，稳定布局同时含 `12 / 89` 与“继续 P12”。review
  新增回程保护后的精确 `39e6…` 由 `15` 安装，`18` 从右侧瀑布流卡片开始一条连续采集流覆盖
  打开、稳定详情和正常回程；收缩帧的封面始终有内容，未见重新挂载造成的空封面。`19` 已把测试
  临时修改的详情模式恢复为“一镜到底”，并再次确认 Reader 开关仍开启。
- **作废的阅读进度候选**：Reader 在点击/路由初始化时无条件发布，以及 GalleryDetail 在 Reader closing
  生命周期才同步，分别命中点击端和退出端禁令。GalleryDetail 现在可直接读取响应式进度，但 Reader
  写入端必须经过 `presentationSettledFor(gid)`；不得把门禁移回调用方或关闭生命周期。
- **本轮 237 Reader 证据**：目录 `.hvigor/outputs/reader-transition-handoff-237-20260825/`。`03` 从右下
  第 18 页打开，飞行完成后大图仍未解码时已经显示 Reader 黑色背景、加载进度、页码与控件，并成功
  切到 P17；旧 P18 占位立即退出，P17 继续显示自己的加载状态。`04` 的 100 张连续帧覆盖 P17 正常
  回程；日志顺序为 `close_finished` → `close_handoff_ready`，落点联排未见代理移除后的空白/明暗闪帧。
  `06` 的源布局为“继续 P17”，日志在 `open_flight_finished_waiting` 后才发布 P1，退出前的完整布局树
  同时含 Reader `1 / 26` 与底层按钮“阅读”。`08` 点击右侧 P3 后立即 Back，只出现
  `open_reverse_requested/open_reverse_finished`，没有进度发布；源与最终布局均保持“阅读”。
- **上一阅读进度候选证据**：目录 `.hvigor/outputs/reader-progress-live-237-20260825/`。`03b` 建立“继续
  P8”基线；`04` 在 Reader 尚未退出时同一完整布局树同时包含 `1 / 70` 与底层按钮“阅读”，`05`
  退出后仍为“阅读”；`06` 在未退出时同时包含 `5 / 70` 与“继续 P5”，`07` 退出后仍为“继续 P5”；
  `08a` 建立“继续 P4”基线，`08b` 实际翻到 P3 后未退出时同时包含 `3 / 70` 与“继续 P3”，`09a`
  退出后仍为“继续 P3”。`10/11` 复核 P3 正常回程；`11` 的 80 张连续帧及右下按钮裁剪联排显示，
  按钮第一次暴露时已经是“继续 P3”，随后尺寸、位置和文案保持稳定，没有退出时二次跳变。
- **作废样本**：`03` 的点击坐标落在固定标题栏覆盖区，没有打开 Reader；`08` 的手势实际从 P5
  到 P4，与清单预期 P6 不符。两者都未用于通过结论；后者由 `08a/08b/09a` 以实测方向重建。
- **结构修复**：删除列表到详情源卡片和源封面位置的两个纯色 `Blank` 遮罩；源卡片快照改为排除封面区域的四片裁剪；源卡片内容和详情内容通过独立透明度交接，背景层不参与该透明度。详情封面离屏的回程不再等待隐藏源卡片恢复，而是在收缩过程中将点击时封面快照按真实落点淡入。
- **上一候选转场实机证据**：普通瀑布流入场 `20-current-normal-open/`、`22-current-normal-open-repeat/`；正常回程 `21-current-normal-close/`、`23-current-normal-close-repeat/`；详情封面离屏回程 `17-offscreen-cover-fade-return/`、`19-offscreen-cover-fade-return-repeat/`，其前置离屏画面和布局分别为 `16-offscreen-fade-pre-return/`、`18-offscreen-fade-repeat-pre/`；打开中途 Back 逆向 `24-current-open-interrupt-reverse/`、`25-current-open-interrupt-reverse-repeat/`。紧凑瀑布流首轮 `26-compact-open/`、`27-compact-close/`，第二轮 `59-compact-open-repeat/`、`60-compact-close-repeat/`；网格首轮 `28-grid-open/`、`29-grid-close/`，第二轮 `61-grid-open-repeat/`、`62-grid-close-repeat/`；普通列表 `Contain` 封面首轮 `30-list-contain-open/`、`31-list-contain-close/`，错峰三采集器第二轮 `36-list-contain-open-staggered/`、`37-list-contain-close-staggered/`；普通列表满封面裁剪样本首轮 `32-list-cropped-open/`、`33-list-cropped-close/`，第二轮 `63-list-cropped-open-repeat/`、`64-list-cropped-close-repeat/`；简洁列表首轮 `34-simple-open/`、`35-simple-close/`，第二轮 `65-simple-open-repeat/`、`66-simple-close-repeat/`。目录位于 `.hvigor/outputs/gallery-source-placeholder-237-20260824/`，仅作当前候选的对比证据。
- **上一候选 Reader 实机证据**：第 3 页正常入场 `38-reader-page3-open/`、正常回程 `39-reader-page3-close/`、打开中途 Back 逆向 `40-reader-page3-open-interrupt/`；从第 3 页翻到第 4 页后回程 `41-reader-page4-close-after-turn/`；在全预览页面直接打开此前未进入 Reader 的第 60 页 `42-reader-page60-uncached-open/`，以及返回第 60 页缩略图 `43-reader-page60-close/`；第 60 页重复正常入场 `44-reader-page60-open-repeat/`、重复正常回程 `45-reader-page60-close-repeat/`、重复打开中途 Back 逆向 `46-reader-page60-open-interrupt-repeat/`。这些目录仅作当前候选的对比证据。
- **首页以外入口证据**：收藏瀑布流右上卡片正常入场 `47-favorites-waterfall-open/`、正常回程 `48-favorites-waterfall-close/`，右下卡片重复入场 `55-favorites-waterfall-open-repeat/`、重复回程 `56-favorites-waterfall-close-repeat/`；搜索结果唯一卡片正常入场 `49-search-results-open/`、正常回程 `50-search-results-close/`，重复入场 `57-search-results-open-repeat/`、重复回程 `58-search-results-close-repeat/`；从“设置 → 历史”进入的浏览历史列表下方卡片正常入场 `51-viewed-history-open/`、正常回程 `52-viewed-history-close/`，另一列表项重复入场 `53-viewed-history-open-repeat/`、重复回程 `54-viewed-history-close-repeat/`。`entry-matrix/` 保留每个入口的稳定源页面截图和布局树，防止把首页日期筛选、搜索历史或其他相似页面误当作浏览历史。
- **上一候选证据支持的窄结论**：上一 HAP 的普通瀑布流重复样本中，未观察到原封面位置的固定白色占位、静止源封面与飞行封面并存、落点处真实列表封面与飞行封面并存。两次离屏回程均未从旧详情封面位置发起飞行，且列表封面已在详情表面仍在收缩的采样帧出现。两次打开中途 Back 在命令完成后均从当时展开状态逆向，没有落到稳定详情端点或切成系统横向返回动画。紧凑瀑布流、网格、普通列表满封面裁剪样本和简洁列表的两轮入场/回程均存在封面飞行与卡片延展，采样中未见白块、双封面、背景中途消失或落点后内容弹出。
- **普通列表 `Contain` 复核结论**：单采集器的 `30/31` 只能显示交接前后差异，不能证明硬切。`36` 的入场 `t≈+0.48s` 可见侧边模糊背景处于部分透明态；`37` 的回程 `t≈+0.49s`、`+0.69s`、`+0.74s` 可见背景由低透明度连续恢复。当前证据排除了“只有末帧突然出现/消失”，但仍需用户正常速度观感与重复样本，不能把它升级为整体通过。
- **Reader 首轮复核结论**：`38/39` 显示第 3 页正常入场和回程只让图片代理在缩略图与 Reader 图像间移动，Reader 黑色背景没有跟随图片缩回；当前采样未见源缩略图和飞行图并存。`40` 中 Back 在图片仍在展开时注入，命令完成后的同一图片代理从当前几何状态逆向，没有先落到稳定 Reader 端点或切换系统横向返回动画。`41` 的 Reader 起始页码为 `4/66`，返回图像为第 4 页内容并落到第 4 页缩略图，而不是最初进入的第 3 页。
- **Reader 大图交接复核结论**：`42` 使用全预览页面中此前未进入 Reader 的第 60 页；它只能证明“未提前打开 Reader 的较后页”，不能冒充网络限速或严格冷缓存实验。该样本中，约 `t≈+0.78s` 时 Reader 深色背景和页码已经出现，图片代理/缩略内容仍在交接；约 `t≈+1.14s` 起大图内容占据 Reader，后续仍能观察到更高细节稳定。因此当前样本没有复现“等待大图完成后才出现背景和控件”。`43/45` 两次回程均为 Reader 背景先退出、只有当前第 60 页图像收缩回第 60 页缩略图；落点阶段的固定裁剪未观察到两份第 60 页图像或背景落点后闪没。`44` 重复入场未见源缩略图与飞行图并存；`46` 再次在展开过程中注入 Back，命令完成后的同一代理从当时几何状态逆向返回，没有切换系统横向返回动画。
- **首页以外入口复核结论**：`47/48/55/56`、`49/50/57/58`、`51/52/53/54` 都显示卡片容器从真实源卡片范围延展/收缩，封面从真实源封面位置飞行；当前采样未见原封面位置纯色占位、静止源封面与飞行封面并存、详情封面与飞行封面并存，也未见回程把整个详情背景带回源卡片。收藏第二轮使用右下项，浏览历史两轮使用不同列表项；回程均落到所选项的实时位置。当前证据支持这三个入口的正常往返，但不替代最终跨路径反证复查。
- **旧候选对比证据**：`14-offscreen-cover-return/` 明确显示离屏回程第 3–5 个过渡采样仍为空封面槽，第 6 个采样才恢复列表封面；`11-open-interrupt-reverse/`、`12-open-interrupt-reverse-repeat/` 只属于上一候选，不能替当前 HAP 证明中断正确。
- **最终反证复查**：结构上逐项确认列表源组件在转场代理接管期间使用 `Visibility.Hidden` 保持布局但不绘制；根层卡片快照排除封面矩形，只留下四片卡片剩余内容；封面代理与详情真实封面按阶段交接；离屏回程不使用进入时的旧封面坐标。Reader 打开期间源缩略图和同页真实大图按阶段隐藏，背景独立于图片代理呈现；Reader 关闭只收缩图片代理，目标缩略图在交接前保持隐藏；翻页会更新当前索引和目标；关闭完成由 Overlay 生命周期统一 `reset()`，四类 `PixelMap` 都在重置时释放。未发现用于掩盖重复元素的新增纯色遮罩。
- **证据完整性复查**：`20` 至 `66` 的适用目录均有精确目标 `192.168.50.237:12345`、成功的输入记录、成功的全部截图和稳定布局抓取；每个连续采样都至少有一张在主动作前已经完成的帧和一张主动作后才开始的帧。新增 `59` 至 `66` 均保留三采集器原始帧、全画面联排和固定源区域联排。再次逐帧查看普通瀑布流、离屏回程、普通列表模糊背景、Reader 第 60 页正常回程与中断逆向、浏览历史回程，以及新增四种布局的两轮样本，没有找到违反已知四元组的画面。
- **最终静态门禁**：`git diff --check` 退出码 `0`；V1 decorator inventory 为 `0 file(s)`；
  read-progress contract `64 assertions passed`；read-progress RDB contract 通过；签名构建成功；当前
  HAP SHA-256 为 `39e6e1462e55e497985756d11ee3a9cbdf38ce31819f4289844b6c796e23ce0a`。
- **下一恢复入口**：当前 HAP 还需复跑受影响的完整布局/入口矩阵；如再修改生产代码，立即退回未验收
  并更新 HAP 哈希。旧候选视觉证据只能用于对比。

执行账本只记录已经取得的证据和明确缺口。每轮候选变化后必须更新 HAP 哈希、证据目录和窄结论；旧候选证据只能用于对比，不能替新候选背书。

## 证据要求

- 记录精确 HAP 哈希、当前在线且已租用的设备目标、布局模式、入口页面和点击项。
- 使用拉长后的动画，从稳定源画面开始，连续覆盖完整入场直到稳定目标画面；回程同样完整覆盖。
- 联排必须严格按采集时间排序，同时生成全画面联排和“被点击卡片/缩略图原坐标”的固定裁剪联排。
- 状态日志、输入命令成功、动画回调、布局树和稳定态截图都不能单独证明转场画面正确，只能作为辅助证据。
- 每次修复都必须同时回归本契约中相邻的既有约束。新症状消失但旧约束回退，结论仍为失败。
- 每条宣称通过的路径至少重复两次；优先使用右侧或下侧可见项，使位移轨迹明显。保留联排所用原始帧。
- 每个缺陷先固定为四元组：**具体路径、时间区间、屏幕固定区域、禁止出现的画面**。验证必须逐项观察这个四元组，不能用别的页面、别的坐标或稳定态代替。
- 代码中为某个问题专门新增的层、遮罩、占位或状态，必须成为优先反证对象；不能因为它是修复手段就默认其画面合理。
- 每次修改必须分别回答“旧缺陷是否真的消失”和“修复手段是否制造了新缺陷”。两者使用同一组完整联排判断，不能只检查预期改善的阶段。
- 联排帧率不是替代观察对象的理由。动画已经拉长时，只要原始帧严格按时间排序且覆盖完整过程，就应先检查用户指出的路径和固定区域。

## 列表卡片打开 GalleryDetail

- 第一张转场帧与稳定列表连续，不能先切成详情或白屏。
- 被点击卡片保留布局槽位，但原封面坐标在任何一帧都不能出现白色、黑色或其他纯色占位矩形。
- 每一帧只能有一个可见封面所有者：不能同时出现静止源封面和飞行封面，也不能同时出现飞行封面和详情真实封面。
- 飞行从真实绘制的源封面边界和裁剪状态开始。裁剪封面不能先被拉伸到目标位置，再跳成完整比例。
- 扩展容器从整张源卡片范围开始，不是从封面范围开始；背景从第一张扩展帧就存在，中途不能突兀消失。
- 容器圆角从真实卡片圆角开始并连续变化到满屏；详情封面等所有内部元素全程受容器圆角裁剪，不能越界后再跳圆角。
- 源标题、元数据和标签交接时不能立即换成详情文案、重叠、直角闪圆角或在落点后才弹出。
- 详情内容始终使用稳定后的最终布局；容器扩展时封面、标题、卡片和控件不能重排。
- 飞行封面交给详情真实封面时不能重复、空一帧、改变裁剪或闪烁。

## GalleryDetail 返回列表卡片

- 详情封面可见时，回程从它当前真实绘制位置开始并连续飞回真实列表封面位置，不能只在落点出现。
- 详情滚动导致封面移位或离屏时，不能从进入详情时的旧位置发起封面动画。允许整页收缩，列表封面在落点淡入。
- 详情背景不能作为一个整体被带回缩略图后才闪没，列表背景也不能等动画结束才出现。
- 源标题、元数据和标签需要足够早地恢复以避免落点后弹出，同时不能和详情副本重叠。
- 回程卡片全程保持正确圆角；文字和标签不能先以直角出现，复位后再闪成圆角。
- 真实列表卡片在转场表示完成交接前必须隐藏，任何一帧都不能与转场卡片/封面叠加。
- 即使源目标比例相同，落点和真实组件交接也不能闪烁。

## 中断与所有权

- 打开过程中按 Back，必须从当前几何状态逆向播放同一转场，不能切换系统默认动画，也不能从端点重启。
- 逆向过程中封面、卡片剩余内容、背景和控件仍遵守单一所有者约束。
- 回程被取消时，必须无跳变、无残留遮罩地恢复完整详情状态。

## 布局与入口回归矩阵

- 普通瀑布流。
- 紧凑瀑布流。
- 网格。
- 普通列表，包括含 `Contain` 封面和背景渐变/模糊的卡片。
- 简洁列表。
- 满封面裁剪卡片与非满封面卡片。
- 启用自定义转场的首页、收藏、搜索和浏览历史入口。

每个适用单元都要检查入场、正常回程和真实列表卡片交接。矩阵整体至少包含一个 `Contain` 封面和一个裁剪/满封面样本。

## 缩略图打开 Reader

- Reader 背景和控件不能等待大图解码；慢速或未缓存大图不能让界面长时间只有缩略图而没有 Reader 背景和控件。
- 打开飞行结束后，根层飞行代理必须先与 Reader 内部占位层重叠一个渲染帧，再退出根层；Reader
  内部占位只位于图片/加载区域之下，不能覆盖顶部栏、底部栏、页码、加载提示或翻页手势。
- 大图加载提示必须绘制在模糊缩略图占位之上，并显示当前页的解析、下载或解码状态；不能让用户面对
  一张静止模糊图却无法判断是否仍在加载。
- 大图未完成时必须可以翻到上一页/下一页。翻页后点击时的旧缩略图占位必须立即退出，由新页自己的
  加载状态接管；不能继续盖住新页直到旧页解码。
- 入场和回程每一帧只能有一个图片所有者；真实缩略图与真实 Reader 图片只在飞行层拥有画面期间隐藏。
- Reader 背景不能跟图片一起缩回缩略图，也不能落点后才闪没。
- 打开过程中按 Back，必须逆向当前飞行状态，不能使用系统默认动画。
- Reader 翻页后返回，目标必须是当前页缩略图，而不是最初打开的页。
- 当前页大图已经显示后，回程代理不得重新挂载任何加载提示或加载动画；即使大图固有尺寸回报滞后，
  也必须继续使用当前图像快照或已经渲染完成的目标缩略图快照。
- 自定义回程只有在至少一张上述已渲染快照可用时才能开始；两张快照都不可用时必须放弃自定义回程，
  不得为了维持动画重新创建图片加载组件。
- 缩略图原坐标不能在整个转场期间留下白色占位。
- 正常回程到达缩略图边界时，必须先在仍不透明的落点代理下恢复真实缩略图，经过一个渲染帧后再
  移除 Reader 与代理；代理先消失、真实缩略图后补绘造成的末帧闪烁直接判失败。

## Reader 与详情阅读进度

- **缺陷四元组**：GalleryDetail → 从任意缩略图或阅读按钮进入 Reader；从点击开始、Reader 稳定覆盖、
  到关闭完成；详情页阅读按钮的页码状态；禁止点击端立即更新，也禁止关闭端或退出后才更新。
- Reader 初始化完成后必须在上述所有权交接帧发布实际起始页，包括 `0 -> 0` 不触发索引 Monitor
  的 P1；不要求用户先翻页，也不得在 Reader 初始化/点击端提前发布。
- 持久化进度与 GalleryDetail 按钮的可见更新时机是两个不同职责。Reader 后续每次稳定翻页仍需持久化
  当前页，但按钮不得因此在点击端可见跳变，也不得把显示同步职责推迟到关闭生命周期。
- GalleryDetail 按钮只能在 Reader 已稳定覆盖 GalleryDetail 后、关闭开始前的中间时段接收本次会话
  页码；关闭前与退出后的按钮页码必须一致，退出过程不能发生二次跳变。

## 强制复查顺序

1. 图层审计：逐阶段列出源快照、真实组件、转场代理、目标容器、遮罩和背景。任何仅用于遮住重复元素的纯色覆盖层，默认视为缺陷，除非完整视觉证据能推翻。
2. 静态门禁：`git diff --check`、V2 decorator inventory、签名构建。
3. 场景确认：注入点击前必须取得稳定源页面截图和布局证据，确认入口、布局与点击项正确。
4. 完整入场联排，加原封面坐标固定裁剪联排。
5. 完整正常回程联排，加落点固定裁剪联排。
6. 打开中途逆向、详情滚动后的回程。
7. 依据改前因果与影响范围判定受影响的入口、布局及中断行；直接或间接依赖变更、有新反例的行才重开。
   证据依赖仍相同的冻结行沿用，不无条件重复当前路径或整套矩阵。未命中行保留未验收及实际前提，
   禁止改变缓存、添加延时或扫描输入时长来制造命中。
8. 最终反证复查：主动寻找任何违反既有约束的帧。证据缺失或含糊时不得宣布通过。


## 2026-10-03 — native mode control reuse — menu accepted, replacement OPEN

Current clean kitbd392c0 lost the old kit1afe5e7 host modeControl port and
ReadingModeMenu when NextNf34b0732 selected a48e119. The current NextN
same-state ordinary source38 capture proves the bottom control opens a mixed
RuntimeMenu; earlier capability mapping is not menu parity. This slice restores
only the existing host mode port and reuses each app's exact native button/menu
between its Legacy and Shared backends. No core/pager/rail/image/loading/entry
change. N/E four absolute directions retain independent double-page preference;
Koma retains its four page modes. Source candidate and three-consumer builds
precede finite same-state emulator menu/live-update/return acceptance. Full
replacement remains OPEN; no physical target or defaults changed.

Current kitbcac6b8 and signed HAP
`a98574c813a8264ce97b3c62af59d36035829845133569c72b10b782f285ef00`
were installed with install-r. The ordinary Non-H Detail4203217 -> Read1
shared gate and same-HAP process-local Legacy1 reference both show exactly
four native direction labels/icons/LTR check, same1320x2232 viewport. Shared
RTL selection updates its button, check and reverse slider without re-entry;
LTR was restored before return to Detail1. Raw evidence is under the existing
`.hvigor/outputs/emulator-reader-20261003/` mode-control gates and binding.
Native controls remain host-owned; no navigation/pager/loading/image/rail change.
The preference method preserves all non-mode fields for independent spread
ON/OFF and skips unchanged writes. Current vertical/continuous motion and
physical-device FPS are not accepted by these menu/state observations. The
shared continuous/paged black-body counterexample found in NextN/Koma remains
OPEN in the single cross-host work order. No new full replacement claim.

### Shared navigation and thumbnail checkpoint — 2026-10-03

Common kit1ef28d39863868b17b6f51ecb48f2c7aad1ccb3e retains animated
rail following, repairs native interaction stamps through their own page
commits/echoes, and removes the redundant arbitrary-chrome animation owner.
Current Native NextN Slider/thumbnail call turnToReaderPage(target,false);
NextE Slider/jumpToThumb call jumpToPage(index), default animated=false;
Koma rail/onSeekPage use setPage(index,false). Adjacent turns retain their
existing separate animation path. Shared now directly invokes existing
seekSource for both chrome callbacks. No new interface/app branch, host
menu, entry, geometry, cache or default change.

Historical NextE HAP437116df112b6ab06f5185c4a47dd9a4fcafa289412d86eebe4bfd2d926ff1bf
compiled with that clean pin and was installed by install-r.
Ordinary production Read source1/124 -> direct Slider63 -> six alternating40000 body swipes63/64 -> restore1 -> Back Detail1. Movie79515540891d2eaa296c8a73dd087679b11ed42075559a631c3952ae6611149f; ordered frames0-431 reviewed through settled Detail. Current root63 com.erosteam.nexte [0,117][1320,2232]. Bounded logical navigation accepted; loading/visual continuity FAILED: image63 and100% overlay coexist231-232; source1 return black+100%345-347 then image348. Prior short-drag routeee03710 did not leave source1 and remains rejected for cross-page evidence; the fresh gate proved Slider geometry unchanged and no moving preview, not a product cause.

Current manifests, layout, screen, original movie/PTS and binding are retained
under the NextN controller ignored artifact root `.hvigor/outputs/emulator-reader-20261003/`
(`direct-seek-nexte-corrected-live` and `host-recording/`).
Initial abbreviated fetch failed and the old-pin build remains excluded.
Full replacement remains OPEN in the single cross-host work order; existing
entry/menu/default ownership is unchanged.

The final2026-10-04 common pin is370064c95a5f8f6245afad16117726f33b1d5be7,
which prepares the bounded current-epoch native animation target before page
commit. No host-specific branch, selection/progress change or cache-depth
change. Temporary observation logs removed; failed microtask/cached-drawing
candidates remain withdrawn. Final signed Debug HAP
ed607902a6335b44e903f016bada28a4aff99e8bdd44a0cd2d116ac28f0f8780 is installed.
Ordinary Read1→fast gestures2→3→2→1→Back→reentry1→Back retains Detail1.
Movie862671040a023bea0f133822d6e52d9332ebe4147b87efb0c183990f61c1f1ea,
all ordered0-587/17sheets and raw90/205/339 reviewed. Current terminal
layout/screen proves com.erosteam.nexte [0,117][1320,2232], same Read action.
Logical route accepted only; image+progress bar90/339 and incoming black205
remain OPEN. Source preparation was separately observed in the preceding
diagnostic artifact; it is not a no-black/FPS/Native parity conclusion. The
single work order now traces the shared image/presentation/loading handoff,
without changing native menus, entry ownership, defaults or host cache policy.

## Current embedded Debug root-owner correction (2026-10-07)

The bounded consistency work order remains in NextN
`docs/plans/active/shared-reader-replacement-work-order.md`. Current E
source0b526d3f/HAP56692845 full Debug thumbnail movie d54b59d7
(original0–574, all16 sheets, raw73/109/235/236) is failed QA:
source spinner72–90, internal zoom94–107, white icons109 and black return235–236.
Same DetailP3/root1320x2232 and current close-layout success do not accept it.

Before edit, the source map identifies Debug's awaited second snapshot and
ReaderSurface entryPreview, while ordinary entry uses synchronous openClaimed
and ReaderRootEntryHandoff. The Debug navigation is opaque and drawn above
the root return proxy, with an independent140ms opacity animation. Remove
that duplicate E preview path; reuse the existing root handoff and its
overlayOpacity, drawing the proxy after either reader navigation. No root
size, radius, eligibility, shared source or return measurement changes.
Fallback reuses the existing destinationShown gate. Keep the parent Window
lease, initial hidden intent, background-cancels guard and system-area/color
restoration before measuring the current return target. No native pending
cancel/fallback acceptance inferred.

The exact three source files and required existing V1 inventory were reviewed;
current d7cdffba signed build succeeded. The non-owned destination now reads
parent SystemBarStyle; owned ordinary style is unchanged. Fallback reuses
ordinary startOpening/destinationShown without copied intent or an extra writer.
Initial728/0960cf47 is retained FAILED QA: root intentionally hides source, but
old finishSourceEntryPending re-authorized after departure and closed. Remove
only that redundant check; sole root authorization remains before departure,
with source identity/epoch/environment guards retained. Ordinary N embedded
content has no child destination color writer and is unaffected.

Current Ed7cdffba/e4a626f5 full original0–574/all16 reviewed (stale0–3 excluded): source4–107/root108+/proxy130–132/original133; icons189 before tools192/hide243; retained body279–281/reverse282–300/same DetailP3 from301. Both actual chrome events and hidden close_layout_ready=true precede restored colors. Current entry cancelled during moving; no current reason log, so only named cancelled-entry handoff accepted, not normal-finished geometry. Current same-HAP no-thumbnail0c1c5719 full0–668/all19 (stale0–2 excluded): source3–74/loading75–136/original137, icons202/tools206/hide279/body324–325/same DetailP3 from326; current07:07 ready14.995 before restored14.997. This accepts only explicit Debug loading/body/chrome/current-root return, not ordinary animation/FPS/unhit branches. Actual source/root/ContinueP3 retained; original timeout30000 read back07:12:51. No further pause tuning, frozen replay or new capability queue. Exact scoped checkpoint and existing-row disposition follow.

## 2026-12-03 Koma 列表转场回移

- 依据为 Koma #359 的进退场节奏、#407 的普通网格封面边界，以及 `dd4ec615`、`75a75277` 中标题栏和底栏的取景调整。NextE 沿用已保存的模式与分屏导航。入场与返场使用异步快照，返回几何发生变化时重新测量该路线的可见来源。
- 候选签名包 SHA-256 为 `dcd823a3eb864fc8cc11cf511889b1b0399a6a4f84a384a33c99aece7ed49443`，基于 `fef8a367` 工作区。200 HOP-AL10 外屏竖屏 1264×1848，同一 Non-H 网格条目分别完成封面展开和一镜到底。封面展开从标题点击，转场来源节点 [16,382][416,953]，同一网格项为 [16,382][416,1145]。原速录屏逐帧覆盖进入、详情和回到原网格，两种模式都回到原封面位置。
- 本轮原速录像未覆盖旋转、窗口调整后重取快照、进场中途返回和二级搜索的返场。运行证据位于 `.hvigor/outputs/device200__HOP-AL10/folded/portrait-1264x1848/favorites-motion-20261203/`。

## 2026-12-03 画廊详情封面背景

- 200 HOP-AL10 外屏竖屏 1264×1848，首装候选的卡片已透底但封面背景未绘制。调整背景容器和渐变颜色表达后重装，签名包 SHA-256 为 `dd73f3c3ae8b90acee3a926a5c9ec2ebc7ae1ca3de180250a59d76fc10c7964a`。
- 从 Non-H 普通列表打开 `4374752`。浅色和深色截图都能看到封面背景和标题卡透底。浅色原速录像覆盖封面展开进退场、顶部下拉、向上滚出背景及回顶恢复。新版背景未覆盖一镜到底和分屏。证据位于 `.hvigor/outputs/device200__HOP-AL10/folded/portrait-1264x1848/gallery-detail-backdrop-20261203/`。
- 已恢复跟随系统主题和原 120 秒息屏设置。修正包保留在设备上，前台停在该画廊详情。
- 用户指出上述版本的背景轮廓太清楚、卡片透底不明显。最终候选按 Koma `ea42d388` 改为按实际 Cover 倍率换算半径，在封面位图上做 CPU 模糊并缓存，动图走实时模糊。NextE 使用 12 vp 的显示半径，浅色卡片透底 40%，深色约 35%。
- 最终包 SHA-256 为 `d5baabb0b64d5670252c6d2acc595f67850194610ccda54f2b2f1d5c587400e2`。200 外屏同一条目读到 `detail_backdrop_prepared | width=250 height=349 radiusPx=6.53`。明暗截图和封面展开、滚动、回顶的实机录屏位于 `.hvigor/outputs/device200__HOP-AL10/folded/portrait-1264x1848/gallery-detail-koma-preblur-20261203/`，本次覆盖静态封面。
- 按后续反馈把浅色和深色详情卡片底色都调到约 55% 透明度。200 外屏同一画廊核对浅色截图，深色原速录屏覆盖普通列表进入、顶部下拉、滚动、回顶及返回，交付整屏慢放动图。候选包 SHA-256 为 `ad189e46122b9e2b5ce587e8de74d2cf40d5ce931df3b7879db65de055aa15bc`。证据位于 `.hvigor/outputs/device200__HOP-AL10/folded/portrait-1264x1848/gallery-detail-card-opacity-20261203/`。
- 提交前把深色封面背景透明度从 50% 降到 45%，详情卡片使用已确认的 55%。200 外屏同一画廊深色截图对应签名包 `ff6bf69370d40444ce1c303502e3cfc809cbb558ec0332a6c74c59dc42ea1075`，证据位于 `.hvigor/outputs/device200__HOP-AL10/folded/portrait-1264x1848/gallery-detail-dark-backdrop-tune-20261203/`。
