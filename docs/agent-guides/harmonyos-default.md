# HarmonyOS / ArkTS / ArkUI 约束

本文件只负责平台和 UI 实现约束。产品语义与验收流程见 [Product work](product-work.md)，本地构建
与工具见 [Local development](local-development.md)。

## ArkTS 受限语法

- 不使用 `any` / `unknown`；`catch` 省略类型标注。
- 不使用参数、声明或赋值解构；移植 model 时逐字段读取和赋值。
- 对象展开 `{...o}` 禁止；model 用显式 `copy()` / `merge()`。
- 不使用动态字段访问 `obj['field']`、`for..in`、索引签名、映射/条件/交叉类型、`infer`、
  `as const`、`globalThis`、`Function.bind/call/apply`。
- 不使用函数表达式或嵌套函数；使用箭头函数。独立函数和静态方法中不使用 `this`。
- 对象字面量必须能推断为明确 class/interface；数据结构预先声明类型。
- `var` 禁止；import 位于文件顶部；对象字段“缺失”用可空类型和 `null` 表达。
- `Record<K,V>` 索引结果按 `V | undefined` 处理；enum 成员只用同类型编译期常量初始化。

## 状态管理 V2

这里是 V2 的**唯一权威**。`entry/`、`feature/`、`shared/` 只使用 `@ComponentV2`、`@ObservedV2`、
`@Trace`、`@Local`、`@Param`、`@Monitor` 和项目 state holder；不得新增或恢复 V1 decorator、适配器、
allowlist、临时桥接或时间戳/随机 key 强制重渲染的 workaround。若改动看似必须用 V1，停下并带
源码/构建证据提出 V2 设计。跨组件信号使用明确所有权的状态 holder 或单写者命令总线，不把 UI
生命周期当数据仓库。

任何 ArkTS/UI/状态改动运行 `node scripts/test_v1_decorator_inventory_contract.mjs`，结果必须是
`0 file(s)`。该门禁结果只是检查证据（见 [始终生效规则](always-loaded-rules.md#修改与证据)）。

## API 与模块边界

- 不确定的 ArkTS/ArkUI/NDK/DevEco API 先用 `harmony-next` skill 或华为官方文档确认；核对 API
  Level、设备支持、import、权限、`module.json5` 和依赖声明。
- `shared` 不依赖 feature/entry；feature 之间不互相 import；跨 feature 编排由 `entry` 负责。
- EH 重解析放 TaskPool，worker 只接收可序列化数据。图片下载流式落盘，不经 WebView/base64 或
  长期整图内存缓冲。

## 原生 UI 与设计系统

- 优先使用系统/HDS 控件和项目已有组件。未得到用户针对当前需求的明确授权，不新增自绘控件、
  仿原生控件、额外命中层或自绘轨道；原生能力不足时先给出源码/文档证据和可选方案。
- **禁止为 HDS 标题栏自制或替换任何菜单。** `HdsNavigation` / `HdsNavDestination` 标题栏的菜单、
  溢出菜单和“更多”入口必须继续由 HDS 原生标题栏持有；不得用隐藏锚点、代理节点、`bindMenu`、
  自绘弹层、自定义“更多”按钮或应用侧菜单复制其菜单项，也不得为了规避平台缺陷改变直接项与
  溢出项的分配。遇到 HDS 菜单透明、材质异常或 API 行为变化时，只能先调查官方 API、SDK、系统
  版本和设备证据；在用户对替代交互给出明确授权之前，保持原生 HDS 菜单实现不变。
- 尺寸、颜色、字号和圆角使用 `ThemeConstants` / `EhSemanticColors` / 系统资源；新增颜色同时覆盖
  明暗主题。用户可见字符串进入 base、zh_CN、en_US、ja_JP 四套资源。
- 修复功能问题时不顺手改变颜色、字体、间距、布局、文案、导航或交互模型。
- 设置项按用户心智归类，根设置页只放分类入口；半模态、设置页、管理页和选择列表先查项目内
  同类实现，再决定是否需要局部扩展。
- 带搜索的模型目录沿用画廊的原生 HDS 标题与搜索槽。列表覆盖完整视口，标题和搜索只在首个
  可滚动留白中避让一次，底部安全区随列表滚动。搜索槽接入见
  [PullRefreshListScaffold](../../shared/src/main/ets/components/PullRefreshListScaffold.ets)。
- `ConciseListRow` 的标题与说明使用整段文字内边距，普通标题与带行内操作的标题共用该规则。
  前置图标、图片或声明承担对齐的自定义前缀已经提供左侧空间。依据 [Koma 公共行修复](https://github.com/honjow/Koma/commit/0068297cb)。
- 公共半模态列表保留原生标题避让。滚动时列表项可以继续绘制到 HDS 标题下方的渐变区，回顶后首行恢复清晰。
- 系统沉浸材质半模态里的公共分组卡片沿用 Koma 的 50% 不透明度，仅作用于卡片填充。浅色和深色分别使用 NextE 自己的卡片底色。页面内联 builder 若跨组件边界则显式传入半模态场景，旧系统、普通页面和显式指定的底色使用原色。依据 [Koma 半模态卡片](https://github.com/honjow/Koma/commit/d97125d6) 与 [阅读分组场景](https://github.com/honjow/Koma/commit/8e6d8b72)。
- 一个 ArkUI 触发节点只拥有一个 `bindMenu` 或 `bindSheet`；弹层必须绑定到实际触发按钮，不用
  脱离触发节点的代理容器。
- 原生菜单默认保留系统背板，不得在 `Menu` 容器或菜单选项中自作主张设置背景色、背景图或额外背景层；
  不透明背景会遮挡系统效果。只有用户明确允许改变菜单外观时才可覆盖。现有系统材质配置不因此变更。
- 原生动画由状态变化驱动；复杂子树可用 `renderGroup(true)`。动画期间避免频繁改变 width、
  height、padding、margin 等布局属性。
- 画廊居中阅读和收藏按钮换侧时，先在原侧完整移出，再从新侧移入。V2 的 `@Monitor` 内启动
  `animateTo` 时需同步刷新动画状态（云收藏上传者异步补齐也遵循此规则，加载时不留空行，备注和标签随名字出现平滑下移），换侧的屏外位置也须在入场前生效；原因和 API 用法见
  [状态管理同步刷新动效场景](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/arkts-new-applysync-flushupdates-flushuiupdates)。

## 内容与交互状态

- 内容页以“最后一次可展示内容 + 独立加载状态”建模。刷新、筛选、分页和重载不得先无条件清空
  可见数据；terminal empty 只在请求完成且结果确认为空时出现。
- 有 seed/cache 时先展示，再后台补全。分页或刷新失败保留旧内容并给出 inline error/toast/retry。
- 输入、键盘、滚动、弹层和手势必须有单一所有者；不要叠加多套命中层、滚动容器或键盘避让。
- 可拖动的横纵列表、网格和滚动区（含胶囊、筛选、标签与缩略图）统一使用 `.edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })`，短内容也可回弹。浮层定位保留带符号的实际位移，越界和回弹不改变选择或触发操作。瀑布流标签沿用 SELF_FIRST，滑到边缘后继续拖动可交给外层分页切分类。松手回弹本身不得改选。半模态列表上拉时仅在可展开的中档向外层交接，满档在原生渐变标题下回弹，下拉仍可交给弹窗。保留半模态与次级网格、瀑布流的渐变模糊。连续阅读正文由跨章边界接管，紧凑弹窗内仅为防键盘溢出而自适应高度的表单除外。
- 使用 `PullRefresh` 的列表保留下拉刷新及有动作的上拉。手指拉动和刷新指示器收回期间，同一边缘由刷新容器移动内容。普通甩动和没有上拉动作的末尾由列表原生弹簧回弹，短列表也适用。依据 [ArkUI 滚动组件的边缘效果](https://developer.huawei.com/consumer/cn/doc/harmonyOS-references/ts-container-scrollable-common/)。
- 滚动末尾为系统安全区、悬浮控件或视觉间距保留的空间属于滚动内容。更换滚动所有者时，不得把
  末尾 `Blank`、spacer 或 content inset 机械改成父容器固定 padding，从而永久缩小可视区域。
  系统半模态已经处理的键盘或安全区也不得在内层重复占用；局部 inset 必须对应当前容器仍然存在的
  实际遮挡，而不是直接复用全窗口 avoid-area 数值。
- 首页分类使用胶囊且显示列表键时，列表键与未选中的分类胶囊共用原生光感材质和旧系统底色。
  分类由原生横向 List 在溢出处渐隐，末端留白随内容滚动，确保最后一项能完整显示。列表键固定在 List
  外，继续进入「标签管理」。下划线、安全模式隐藏列表键的场景及排行和收藏不启用渐隐。
  依据 [Koma 现代书架分类栏](https://github.com/honjow/Koma/commit/dbd8ed1f3) 和
  [ArkUI List 渐隐](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/ts-container-scrollable-common)。
- 横屏摄像头避让由实际内容视口消费 `LayoutSafeAreaState.sidePadding`。在施加横向边距前读取窗口坐标，按
  孔位与当前子栏、标题槽或操作栏的交集避让，扣除该容器已有的系统栏及浮动底栏留白。背景、系统栏和原生
  菜单沿用原容器。详见 [ContentCutout](../../shared/src/main/ets/utils/ContentCutout.ets)。
- 主画廊和两个缩略图网格的窗口重排在系统布局事务内同步发布。按作品或实际页码保留节点与阅读锚点。
  应用布局动效开关只控制应用自己的手势和菜单动效。坐标和滚动补偿分别由当前画布及其原生滚动容器持有。
  换位时保留实卡自然交叉，依据[产品规则](product-work.md#实现)。主画廊以原重排实现为准。
  独立缩略图按行内中间页与行内位置取锚，旋转中按原生实测滚动折算视口比例。内嵌预览只在父列表此前实测满窗高、
  新尺寸先于父容器回调到达时用新窗高补齐；局部视口继续用实测边界。父列表补偿以本次测量对应的偏移为基准。
  Grid 先报新宽度时，原生 List 仍可能按旧内容高度夹限；新网格高度首次实测后，按同一阅读点补偿一次，期间用户滚动则取消。
  详情跨内部双栏阈值时按实际页码、行内比例和视口比例交接。元数据区和右栏各自拥有滚动位置。
  双栏返回已实测的同宽紧凑网格时，元数据 Scroll 首次布局同时接收真实页图和阅读点对应的初始位置。
  原生 List 插入整个预览时会先按元数据位置绘制，事后校正会在转屏中闪出页首。缺少匹配测量时沿用原路径。
  两边都能展示的首批页图由详情路由持有，挂到当前滚动宿主，避免换栏重新加载。超出紧凑预览范围的页码保留给右栏。
- 评论输入栏的系统材质放在独立的 `Navigation` 标题栏背景层中，跟随输入区域同次布局，避免展开和收起时
  残留旧轮廓。整个输入栏保留原有外阴影和深色描边，让收起态在纯色背景上仍有层次。设备不支持系统材质时
  使用原有模糊背景。输入、焦点和键盘避让继续由评论页持有。
  材质挂载范围见
  [ArkUI systemMaterial](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/ts-universal-attributes-image-effect#systemmaterial)。
- Reader 图片手势、缩放、清晰度和缓存改动必须保留已确认行为，并用真实交互序列验证；构建和
  源码形状不能替代手势证据。
- 阅读方向由 NextE 本地设置保存。共享 Reader 的横向连续左右两个选项沿用连续模式的裁切和点按偏好，
  双页开关独立保留。
  两种横向连续使用带终止线的方向箭头，分页沿用带方框的方向箭头。入场 Toast 在阅读页接管展示后提示实际
  生效的模式，每次打开显示一次。
- Reader 的拼接双页在任一原图尺寸未知时保持视口等分，尺寸齐备后才按真实比例拼接；
  未知尺寸不使用假定图片比例，避免加载期间改变两页的占位宽度。
- Reader 裁切读取 `PixelMap.readPixelsToBuffer` 时，导出数据不含行对齐填充；RGBA_8888 按
  `width * 4` 解释每行，不得套用底层 `ImageInfo.stride`。否则 DMA 对齐图（含系统超分输出）会被
  误判为缓冲区不足而恢复白边。依据：[ImageKit PixelMap](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/arkts-apis-image-pixelmap#readpixelstobuffer7)。

## 平台验证

- 检查清单见 [本地开发的基础检查](local-development.md#基础检查)；新增 ArkTS/UI/状态改动先跑 V1
  inventory。
- HDC/hilog 命令保持可复现：`hilog -x` 与 `hilog -z` 不组合；远端 shell 过滤符正确转义。
- UI 验收标准和状态标签遵循 [Product work](product-work.md)，设备控制遵循
  [Device lease](../device-lease.md)。
