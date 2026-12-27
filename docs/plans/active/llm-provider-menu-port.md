# 移植 Koma 模型供应商配置菜单

- **status**: active（核心代码已移植，收尾与验收中）
- **created**: 2026-12-25
- **last reviewed**: 2026-12-25
- **source**: 用户要求把 Koma 最近重构的大模型配置菜单完整移植到 NextE，包含文案修正和 bug 修正。参考基线 Koma `982445ad5`，主提交 `e8cf44c9f feat(ai): 接入模型供应商管理、凭据检查和按需章节整理`；验收依据见 Koma `docs/plans/active/ai-capabilities.md` 的「供应商配置验收依据」两段。迁移前基础见本仓 `docs/plans/active/llm-source-profiles.md`。

## Goal And Non-Goals

- Goal: NextE 获得 Koma 新版「模型供应商」的完整连接管理能力：供应商预设与自定义连接、API Key 凭据检查、余额与用量、可用模型管理与逐模型测试、模型禁用、协议/端点解析（Chat Completions / Responses / Codex）、独立路由的模型选择页，以及对应的文案、图标与许可；评论翻译和漫画翻译按连接选择模型并在调用前执行禁用与能力约束。同时移植 Koma 的漫画翻译设置重写（多套配置、Koharu 自部署、MTU 改为官方 Web 服务、新协议与相应运行链路），并按 NextE 既有交互保留即时保存与连接自动保存。
- Non-goals:
  - 不移植 Koma 同提交的按需章节整理（`ChapterOrder*`、`chapter_order_*` 文案、作品详情入口、`ReaderChapterSequence` 阅读器改动、章节整理模型服务）。
  - 不照搬 Koma 的 SettingsPane 路由结构；沿用 NextE 现有 `IndexRouteCoordinator` + `Index.ets` + `NavPathStack` 的页面注册与设置入口位置。
  - 不移植 Koma 同提交的备份时间显示、`BackupService` / `BackupEncryptionService` 小改动及 `BackupManagementPage` 改动。
  - 不移植 Koma 的旧私用 MTU sidecar 补丁方案与部署脚本；MTU 直接按 Koma 最终状态改为官方 Web 服务接口。
  - 不移植 Koma 旧的 `MangaRenderingServiceSecretStore` / `MangaTranslatorUiSidecar*` 方案（按 Koma 最终提交删除/替换为官方 MTU 与 Koharu）。
  - 不新增 ko_KR / zh_Hant 语言；NextE 保持 `base` / `en_US` / `ja_JP` / `zh_CN` 四套资源。
  - 不整包搬运 Koma 专有组件（如 `KomaModalScaffold`、`KomaIconButton`、`KomaFormTextField`）；用 NextE 公共组件适配，必要时以保持默认外观的可选参数扩展 NextE 组件。
  - 不移植章节整理专属文案和 Koma 六语言中的其他语言值。

## Current Evidence

- NextE 现有入口：`feature/settings/src/main/ets/pages/EhSettingsPage.ets:287` 的 `LlmSourceManager` 行（`llm_sources_title` / `llm_sources_hint`）；`LlmSourceManagerPage.ets`（简表 + 「+」下拉菜单直接创建源后进入编辑）；`LlmSourceDetailPage.ets`（自动保存，能力开关围绕评论/漫画翻译）。
- NextE 数据层：`shared/src/main/ets/model/LlmSourceProfile.ets`（无 `providerPresetId` / `disabledModelIds`）；`shared/src/main/ets/settings/LlmSourceProfileRepository.ets`；`shared/src/main/ets/services/LlmSourceProfileCodec.ets` / `LlmSourceProfileContract.ets` / `LlmSourceSecretStore.ets` / `LlmSourceRuntimeResolver.ets` / `LlmSourceMigrationService.ets`。
- NextE 当前没有 Koma 新增的地址解析、模型路由、预设、探针传输、连接检查、检查记录、额度与额度缓存服务；`ComicTranslationModelCatalogService.ets`、`ComicResponsesPageAnalyzer.ets`、`ComicResponsesProtocol.ets`、`ComicResponsesTextTranslator.ets` 仍为旧版（`responsesUrl` 自动补 `/v1/responses`、仅 Responses、`input_text`，没有 Chat Completions 路径与预设观察）。
- NextE 业务页：`ComicTranslationSettingsPage.ets`、`CommentTranslationSettingsPage.ets` 的 LLM 绑定目前是「LLM 源 + 模型」两个下拉菜单，绑定变更立即 `LlmSourceProfileRepository.saveBinding`，没有翻译整体草稿保存。
- 组件能力对照：NextE 已有 `AppIconButton`、`AppModalScaffold`、`AppSearchField`、`SettingsTextField`（无密码态）、`ConciseListRow`（无 `wrapTitle`、`prefixBuilderParam`、`titlePreviewBuilder`、`trailingIcon` 等）、`GroupedListSection`（无 `title` / `actionLabel` / `action`）、`PullRefreshListScaffold`、`SectionHeader`、`PageState`（`CardEmptyState`）、`ListRowDivider`、`AppSheetOptions`；没有 `ModelProviderUsage` / `ModelProviderTime` / `AppDateTime` / 阻塞 loading 组件。原迁移父版本 `08e2ef80` 已有画廊搜索以 `ComponentContent` 挂载 `AppSearchField` 的 HDS 标题下搜索槽。当前抽取的 `AppSearchTitleState` 沿用该实现。画廊和供应商相关页共用搜索槽、输入材质、高度和侧孔避让，各路由保留提交、实时过滤、焦点及返回策略；`bindSheet` 先例见 `LocalBlockSettingsPage.ets`、`ImageBlockSettingsPage.ets`。
- 表单与分组对照：Koma 的连接、自部署账号和 Torii 表单用 40 vp 的 `KomaFormTextField`。NextE 沿用 `SettingsTextField` 的原生输入和 12/14 字号，这些调用显式使用紧凑高度，连接检查与密码框底边对齐。分组标题使用 `SectionHeader` 的 13 号 Medium、横向 8 vp、纵向 4 vp，余额刷新为可禁用的原生文字按钮。标题搜索沿用共享 40 vp 输入和 64 vp 标题槽。组间延续 NextE 普通设置列表的 6 vp，Koma 连接页外层为 16 vp；紧凑表单内部沿用 12 vp 字段间距。漫画设置的 MTU 字段走页内配置及即时保存，兼容路由当前仅注册，普通入口未引用。
- 删除连接承接移植前 NextE `08e2ef80` 的危险操作行及消费者引用确认，添加草稿不显示删除。Koma 连接页用全宽次操作按钮，漫画配置删除在两端均用列表行。
- 资源对照：NextE `entry/src/main/resources/{base,en_US,ja_JP,zh_CN}/element/string.json`，无 `ko_KR` / `zh_Hant`；没有 `docs/licenses/` 目录。Koma 本次新增约 90 个 `llm_*` key（另有 21 个 `chapter_order_*` 不在范围），15 个已有 key 改文案，另有 Koma 独有/NextE 独有各 77/17 个 `llm_*` key 分叉，必须按 key 合并而不能整文件覆盖。
- 持久化契约证据：`docs/plans/active/persistence-dataset-inventory.md` 第 142–174 行登记了现有 LLM 存储键及分类；`scripts/test_settings_backup_contract.mjs`、`scripts/test_persistence_inventory_contract.mjs`、`scripts/test_secret_safety_contract.mjs`、`scripts/test_app_storage_v2_key_contract.mjs` 是本次新增存储键必须同步的契约。
- 可复用工具：`shared/src/main/ets/constants/EhConstants.ets:50` 的 `USER_AGENT`；SHA-256 目前由 `shared/src/main/ets/backup/BackupChecksum.ets` 和同步服务内联使用，需要抽出小工具或复用同一实现；toast/alert 直接用 `UIContext` 的 `showToast` / `showAlertDialog`（`LlmSourceDetailPage.ets` 等已有先例）。
- 2026-12-25 中间验收证据：本地签名 Debug 构建成功；设备 ohosTest 全量 329 例中 327 通过。`bounds model catalog entries and drops invalid identifiers` 原按旧 512 上限断言失败，已随 Koma `ComicTranslationModelCatalogService` 的 2048 上限同步为 2049 边界；`measures endpoint-free OCR accuracy, direction, coverage, and latency` 失败属于既有 OCR 设备用例，与本次移植无关。此前设备 UI 探测发现的无模型 consumer binding 崩溃，已通过允许“已选源未选模型”的即时保存状态修复并由 `LlmSourceProfileRepository.test.ets` 覆盖。完整真机 UI 与真实供应商/Koharu/MTU 联调验收仍未完成。

## 已确认决策（用户 2026-12-25 回复）

1. **评论翻译页同步改造**：评论翻译页也改为「选择连接 / 选择模型 / 管理连接」入口，接入独立模型选择路由，并在选择与调用前执行禁用模型与协议能力拦截。
2. **翻译设置保持即时保存**：不引入 Koma 的翻译整页草稿/显式保存；连接、模型或参数选择后立即写回对应绑定本机配置（含多套漫画翻译配置、配置切换/重命名/删除等按即时保存实现）。切换或新建配置前须先保存当前配置，保存失败时留在当前配置并保留输入，便于重试。
3. **连接编辑页保持自动保存**：`LlmSourceDetailPage.ets` 沿用 NextE 现有离开/变更时自动保存行为，不改为显式保存按钮；但需保留新增的供应商切换、预设/自定义分支与校验规则。
4. **漫画翻译设置重写纳入范围**：移植 Koma 的多套翻译配置、Koharu 自部署、MTU 改为官方 Web 服务、新协议与对应运行链路、文案和文档；Koma 的章节整理、备份时间显示改动仍不移植。

> 注：Koma 新漫画翻译设置的“草稿 + 显式保存”交互按决策 2 调整为 NextE 的即时保存；不影响其数据模型、路由、官方 MTU 协议、Koharu 与多套配置能力。

## 翻译生成与失败边界（2026-12-27 核对）

- 普通评论、画廊标题及漫画公开 Chat/Responses 的正式生成不发送固定输出上限。评论 Chat 默认沿用 0.3，显式思考深度请求省略 temperature 以兼容不接受自定义采样参数的思考模型。思考深度为空时省略，显式值按协议传递。普通评论公开生成沿用漫画生成的 120 秒读超时；内置在线翻译和实验性 Codex 继续采用各自原来的超时。正文、传输响应大小和本地缓存上限继续生效。
- 试用仍须确认，32 token 上限及单次请求不变。达到预算只说明本次短试用未完成。正式生成拒收 length、incomplete、failed、拒答及缺少终止标志的流，失败可手动重试，禁止切换 API 或缓存半截结果。
- 内置翻译回退沿用 [原提示方案计划](../completed/comment-title-translation-prompt-profiles.md)。无法解析绑定时使用独立的内置回退缓存，已发起的默认模型请求失败时可回退内置翻译，结果仍归本次请求域。显式思考深度的模型失败直接返回。任何失败均不重发到另一模型协议或保存生成片段。新请求域包含已确定的 API，漫画缓存和请求身份也包含 API 与思考深度，密钥变化只更新运行中的传输身份。

## 移植工作分解

### 1. 模型、预设与地址解析（纯逻辑，先行）

- 新增 `shared/src/main/ets/model/LlmProviderPresets.ets`：移植 10 个预设（openai、deepseek、glm-cn、zai、kimi、gemini、command-code、opencode-go、openrouter、siliconflow）及 `findLlmProviderPreset`，保留 GLM 与 Z.ai 分开、网关标记、baseUrl / responses / imageInput / modelCatalog 定义。
- 新增 `shared/src/main/ets/network/OpenAiEndpoint.ets`：移植 `OPENAI_DEFAULT_BASE_URL`、`COMMAND_CODE_BASE_URL`、`OPENCODE_GO_BASE_URL`、`OPENCODE_GO_MODELS_URL`、`useResponses`、`resolveOpenAiEndpoint`、`applyOpenAiSessionHeader`；自定义地址不补版本号，匹配协议的完整端点保留地址及查询参数，`/models` 可从完整 Chat/Responses 地址推导。
- 新增 `shared/src/main/ets/model/LlmModelRoutes.ets`：移植路由观测与提示（`bind` / `copyBinding` / `selected` / `restoreSelected` / `install` / `restore` / `observe` / `api` / `acceptsImage`），按供应商预设 + 目录声明判断模型协议和图片输入能力，`deepseek-v4-pro` 特例保留。
- 修改 `shared/src/main/ets/model/LlmSourceProfile.ets`：增加 `providerPresetId`、`disabledModelIds`、`modelDisabled()`；`copy()`、`requestIdentity()` 同步；`supportsMangaTranslation(profile, requireImageInput, model)` 改为按 `LlmModelRoutes` 判断协议与图片输入；Codex 分支保留。
- 修改 `shared/src/main/ets/services/LlmSourceProfileCodec.ets`、`LlmSourceProfileContract.ets`：编解码新增字段并向后兼容旧数据（缺省 `providerPresetId=''`、`disabledModelIds=[]`）；只有 `providerPresetId` 非空且预设地址与当前 `baseUrl` 一致时才回填预设能力，旧手填连接不按域名自动套预设；校验禁用模型 ID 无重复、ID 合法、预设地址必须与预设一致、Codex 不得带 `baseUrl` / `providerPresetId`。
- 评估 `requestIdentity()` 新增 `disabledModelIds` 对现有 profile 的影响：首次 upsert 可能提升 `sourceRevision`，需在实施时确认并记录为预期行为，避免误判为缺陷。

### 2. 持久化、缓存与备份边界

- `shared/src/main/ets/constants/StorageKeys.ets` 新增本机缓存键（不使用 Koma 的 `koma_` 前缀），至少覆盖：连接检查记录（对应 `LlmCheckHistory`）、额度/用量快照（复用或扩展 `LLM_SOURCE_USAGE_CACHE`）、公开模型路由提示（`LlmModelRoutes` store）、所选模型协议提示（`selectedRoutes`）。
- 更新 `shared/src/main/ets/settings/LlmSourceProfileRepository.ets`（若需保存 selectedRoutes 或连接标识）；更新 `shared/src/main/ets/backup/BackupPreferencesAdapter.ets`、`LlmSourceSecretStore.ets` 及相关同步适配器，使新增缓存/记录**不随备份和同步**、不泄露凭据或账号原文；按现有 inventory 分类为 `volatile-cache` 或本机设备数据。
- 身份与隔离规则：额度缓存按连接 ID、预设、地址、密钥摘要隔离，改名复用，换 Key 清空；连接检查记录带凭据/能力身份与版本，旧版本记录不得当作新凭据结果；公开路由与检查/额度均为本地缓存，新草稿只在内存显示，保存后才写本地。
- 更新 `docs/plans/active/persistence-dataset-inventory.md` 以及 `scripts/test_persistence_inventory_contract.mjs`、`scripts/test_settings_backup_contract.mjs`、`scripts/test_secret_safety_contract.mjs`、`scripts/test_app_storage_v2_key_contract.mjs` 中受影响的登记/断言。
- 兼容历史迁移：`LlmSourceMigrationService.ets` 产出的旧 profile 保持自定义连接（`providerPresetId=''`），不自动套预设、不清空既有绑定；旧手填连接即使地址等于预设也保留编辑能力。

### 3. 协议、目录与运行时消费方

- 重写 `shared/src/main/ets/services/ComicTranslationModelCatalogService.ets` 为 Koma 新版行为：`fetchSource` 依据连接（含父页草稿）/预设/自定义获取目录；`fetchApi` 使用 `resolveOpenAiEndpoint`，支持带 Key/匿名请求（无 Key 不加 Authorization），解析并去重模型，调用 `LlmModelRoutes.observe`；Codex 目录分支保留；移除旧 `apiModelsUrl` 自动补版本号行为。
- 修改 `shared/src/main/ets/services/ComicResponsesPageAnalyzer.ets`、`ComicResponsesProtocol.ets`、`ComicResponsesTextTranslator.ets`：双协议（Chat Completions 与 Responses），按 `LlmModelRoutes.api(profile, model)` 选择请求体与端点；Chat 转换 `input_text` / `image_url`、`max_tokens` / `reasoning_effort`；`resolveOpenAiEndpoint` + `applyOpenAiSessionHeader` 替换旧 `responsesUrl`；Chat 响应解析 `extractChatJson`（大小限制、`choices[0]`、无 refusal、content 字符串、finish_reason 为空或 stop）；调用前校验 `LlmModelRoutes.acceptsImage`，不满足时给出与 Koma 一致的中文/英文提示；不支持的协议不自动重发其他协议。
- 修改 `shared/src/main/ets/services/LlmSourceRuntimeResolver.ets`：`resolveManga` / `resolveComment` 在返回运行时配置前校验模型禁用与对应协议/图片能力，确保禁用模型或切换地址/凭据后的旧配置被拦截；保留 `resolveCatalogSource` 的边界。
- 修改 `shared/src/main/ets/services/CommentTranslationService.ets`（及评论翻译运行链路）：评论与画廊标题共用自定义与预设的 Chat Completions / Responses，Codex 沿用独立 OAuth。通用 base 双开时按模型提示约束，未限定时沿用共享路由的 Responses 优先。完整端点仅使用其协议，开关、端点和模型提示冲突时不发请求。12 月 27 日用户要求取代原计划的 Chat/Codex 限制。
- Codex 登录、token 刷新、账号用量继续复用 NextE 现有 `ExperimentalCodexOAuthService.ets`、`ExperimentalCodexResponsesTextService.ets`、`ComicTranslationCodexUsageService.ets`、`ExperimentalCodexOAuthService` 相关页面逻辑；不重写 Codex 凭据流程。

### 4. 连接检查、额度、用量与测试记录

- 新增 `shared/src/main/ets/services/LlmProbeTransport.ets`：移植 `ProbeRequest` / `ProbeResponse`、`NetworkProbe`（合并同 `accountId` + URL + Authorization 的在途 GET）、请求选项（POST/GET、无缓存、connect 8s、read 20s、2 MiB 上限、禁止重定向、可取消）与 `probeHttpError` 映射。
- 新增 `shared/src/main/ets/services/LlmConnectionCheck.ets`：移植凭据检查（预设/自定义、`resolveOpenAiEndpoint`、预设无 Key 提示、账户端点、Gemini `x-goog-api-key` 头、GLM/Z.ai 正文错误码识别、目录带 Key/匿名 401 对照、DeepSeek/Kimi/OpenRouter 等账户校验、匿名公开列表只展示信息提示、无目录能力走手动测试）与逐模型短请求测试（Responses/Chat，用户确认后只发一次，`applyOpenAiSessionHeader`，结果映射）。
- 新增 `shared/src/main/ets/services/LlmCheckHistory.ets`：检查记录本机缓存，身份/版本校验与去重、上限、静默写失败处理；不纳入备份/同步。
- 新增 `shared/src/main/ets/services/LlmQuota.ets`：移植各预设凭据/额度接口路径、GLM/Z.ai HTTP 200 内错误码识别、余额与窗口解析、已用占比、重置时间字段归一；只对预设且地址完全匹配、OpenAI 兼容且有合法 Key 的连接查询。
- 新增 `shared/src/main/ets/services/LlmQuotaCache.ets`：按连接/凭据身份摘要隔离缓存、同身份在途合并、草稿不落盘、`saveConnection` / `discardDraft`；`identity` 使用 NextE 的 SHA-256 实现与 `providerPresetId`。
- 新增 `shared/src/main/ets/components/ModelProviderUsage.ets`、`ModelProviderTime.ets`、`shared/src/main/ets/i18n/AppDateTime.ets`：连接编辑页「余额与用量」展示（余额/额度/积分/百分比分行、进度条、重置相对时间、缓存/更新时间、右上角刷新、错误保留上次快照与时间、定时刷新当前时间）；时间格式遵循应用语言和系统 24 小时制。

### 5. UI 公共组件与页面

- 公共组件适配（默认行为/外观不变）：
  - 扩展 `SettingsTextField.ets` 支持密码输入/显示切换（或新增保持现有样式的最小封装），用于 API Key/其他敏感输入；
  - 按 Koma 需要的 `ConciseListRow` 能力（`wrapTitle`、`prefixBuilderParam`、`prefixPaddingLeft`、`titlePreviewBuilder`、`trailingIcon` / `trailingIconAction` 等）以可选参数扩展或在新页面用 NextE 既有行组件组合，不改变现有页面默认渲染；
  - `PageState`/`CardEmptyState` 适配空态与重试动作；`AppSearchField` 适配模型页标题下常驻搜索框（参考 `SystemSymbolBrowserPage.ets`）；`AppIconButton` 适配凭据检查/模型测试的进度与结果图标；阻塞 loading 复用 NextE 现有弹层模式或新增最小封装；确认 toast/alert 统一用 `UIContext`。
  - 供应商选择器使用已有 `bindSheet` / `AppModalScaffold` 先例实现可搜索的单层半模态（`AppSearchField` 在标题内），不新增自制菜单；选择后关闭、取消不改草稿。
- 重写 `feature/settings/src/main/ets/pages/LlmSourceManagerPage.ets`：模型供应商连接列表（预设图标、已保存连接名；无连接空态；加号直达「添加连接」；点击已保存项进入「编辑连接」）；不显示旧「OpenAI-compatible API / Codex OAuth 实验」下拉菜单。
- 重写 `feature/settings/src/main/ets/pages/LlmSourceDetailPage.ets`：添加/编辑连接页（供应商行 + 预设/自定义/Codex 分支；名称留空用预设名；预设隐藏地址与协议/能力开关，自定义显示地址与 Chat Completions/Responses/图片输入/模型目录开关；Key 输入与右侧凭据检查图标；Codex 登录/账号用量；可用模型入口；余额与用量；删除连接；保持现有自动保存交互，在离开/变更时落盘并通过隔离规则丢弃过期检查结果）。
  - 凭据检查只在原图标显示进度与结果，详情与重查按需打开；不请求生成；修改参数/退出隔离过期结果；检查互不阻塞、同一项防重复。
  - 删除前确认；被引用时列出消费者并提示；删除后消费者显示未配置，不静默替换。
  - 保存前使用连接草稿获取/校验目录；改名保留 Key；切换供应商清空旧 Key 与模型查询结果、保留模型禁用记录；旧手填连接保留编辑能力。
- 新增「可用模型」独立路由页（如 `LlmSourceModelsPage.ets`）：从标题下常驻搜索框输入；下拉刷新保留旧列表；模型行开关只改父页连接草稿；逐模型测试需用户确认一次计费短请求，取消不发请求；显示检查结果与禁用状态；支持在无目录/目录失败时手动输入模型 ID 进行禁用/恢复；无结果空态区分失败/不支持/无模型并提供重试；一次会话临时目录，改 Key/地址/目录能力/供应商时清空；系统返回出栈。
- 新增「选择模型」独立路由页（如 `LlmModelPickerPage.ets`）：供翻译设置页使用；复用模型列表与搜索，按连接草稿取目录；只允许选择 `LlmModelRoutes.api` 可用且符合功能要求的模型（禁用、只支持其他接口、要求图片等给出提示并过滤/拦截），支持手动输入模型 ID（受同样约束）；选择后立即写回翻译配置并返回（即时保存），返回保留父页滚动位置。
- 两个模型页的目录搜索保留包含匹配。筛选只列真实的目录模型，点「使用输入的 ID」才展开手动行。已有精确可见行时省略该动作，目录外的已禁用 ID 可在手动分组恢复。合计可见行包含目录和手动分组，只要还有行可操作，刷新失败或空目录就不能盖住它。手动行使用完整 ID 作为列表标识，重新输入时退出本次手动操作。禁用、协议和图片要求继续使用原有校验。
- 路由注册：更新 `entry/src/main/ets/model/IndexRouteCoordinator.ets`、`entry/src/main/ets/pages/Index.ets` 的页面映射/`NavPathStack` 参数；确认系统返回与路由出栈、父页状态保留。参数传递方式需在实现时验证 NavPathStack 页面返回时的状态保留（必要时由父页持有草稿对象传入模型页回写）。
- 业务设置页接入：
  - `ComicTranslationSettingsPage.ets`：模型绑定区改为「选择连接」「选择模型」「管理连接」三项，始终显示；连接/模型行显示当前连接名、模型与绑定问题提示（未选连接/禁用/协议或图片不支持/无模型等）；切换连接清空原模型并即时保存；选择模型进入独立路由，返回即写回；管理连接进入 `LlmSourceManagerPage`；图片辅助开关切换后按新 `supportsMangaTranslation(profile, true, apiModel)` 校验并保留提示；选定模型的协议与图片限制随本机配置保存/失效。
  - `CommentTranslationSettingsPage.ets`：按同样三入口适配评论翻译模型选择（`supportsCommentTranslation` 及协议/禁用过滤），切换连接清空原模型并进入独立模型选择路由。
  - `EhSettingsPage.ets`：入口文案改为 Koma 新版「模型供应商」/「管理 API 和 Codex 连接」，保留 NextE 现有分组层级与样式。
- 所有页面遵循 NextE V2 状态契约，不引入 V1 装饰器或桥接。

### 6. 漫画翻译设置重写（Koma `0a5faa274` + `34897d31e` + `08a253ea3`）

- 数据层：新增多套漫画翻译配置（配置增删改、切换、名称、校验、语言列表、reasoning 选项、Torii 字体选项、凭据加密保存与 revision/identity）；`ComicVisualProviderSettings` 增加 `koharu` 路由及 `KoharuServerEndpoint`；保留旧配置迁移读取；NextE 继续使用既有加密存储与备份边界，不携带 Koma 专有 `KomaTranslationSettings` 路径、六语言或章节整理逻辑。
- 运行链路：`ComicTranslationRuntimeService` 按新 route 分支（local / self_hosted 官方 MTU / koharu / torii），删除旧 `MangaTranslatorUiSidecar*` 与 `MangaRenderingServiceSecretStore` 方案。
- 官方 MTU：移植 `MangaTranslatorUiWholePageBackend` 与 `MangaTranslatorUiSessionService` 的官方接口（`/openapi.json`、`/auth/login`、`/config?mode=authenticated`、`/translate/with-form/image`、PNG 校验与身份/revision 校验），地址和账号来自设置；服务端选择默认翻译器/模型；去掉检测/修复配置选择字段及旧部署脚本。
- Koharu：移植 `KoharuWholePageRenderBackend` 与 `KoharuServerEndpoint`（服务根地址、Bearer 令牌、openapi 连接检查、PNG/JPEG/WebP 试译、目标语言）。
- 设置页重写：`ComicTranslationSettingsPage.ets` 按 Koma 最终结构迁移配置选择/新增/重命名/删除、路由与语言、本地检测模型、模型绑定三入口、MTU（URL/用户名/密码/检查连接）、Koharu（URL/令牌/检查连接）、Torii、多模态与评估、指南/帮助入口；按用户决策 2 采用即时保存而非整页草稿。移除或改造 NextE `MangaRenderingServiceSettingsPage.ets` 的旧检测/修复配置界面，改为官方 MTU 的地址与账号设置。
- 清理与测试：删除/替换旧 sidecar 测试与 fixture，新增官方 MTU、Koharu、多配置与旧配置迁移测试。

### 6. 文案、图标与许可

- 按 key 合并 Koma 新版 `string.json` 到 NextE 四语言（`base` / `en_US` / `ja_JP` / `zh_CN`）：
  - 新增 Koma 本次 `llm_*` 相关 key（约 90 个，排除 `chapter_order_*`）用于预设名、连接编辑、供应商选择、检查/结果、额度、模型可用/测试、搜索与错误提示；
  - 按 Koma 修正 15 个共有 key 的值（如 `llm_sources_title` → 模型供应商、`llm_sources_hint`、`llm_source_add`/`llm_source_delete`/`llm_source_delete_confirm`/`llm_source_delete_referenced`/`llm_source_detail_title`/`llm_source_name`/`llm_source_support_manga`、`llm_sources_empty`、`llm_binding_source`、`llm_source_codex_logout_confirm`、`comic_translation_multimodal_assist_notice`、`comic_translation_multimodal_source_unsupported` 等），逐项确认 NextE 现有独有文案是否应保留；
  - 保留 NextE 独有 17 个 `llm_*` key（评论翻译、多套配置等）；检查被 Koma 删除/改名的 key 在 NextE 的引用，不静默删除仍在用的 key；
  - 评论翻译页若采用新三入口，补充/复用相应文案 key，并核对 NextE 现有 `llm_binding_*` 文案与新流程的语义。
- 移植 11 个供应商 SVG 图标（`llm_openai`、`llm_deepseek`、`llm_glm_cn`、`llm_zai`、`llm_kimi`、`llm_gemini`、`llm_command_code`、`llm_opencode_go`、`llm_openrouter`、`llm_siliconflow`、`llm_codex`）的 base/dark 版本到 NextE `entry/src/main/resources/{base,dark}/media/`；创建 `docs/licenses/LobeHub-Icons.txt` 记录图标许可来源。
- 运行 `scripts/check_i18n_duplicates.py` 等既有 i18n 检查。

### 7. 文档同步

- 更新 `docs/manga-translation-design.md`：新增协议选择、地址解析、模型禁用、连接/模型选择与持久化边界。
- 更新 `docs/plans/active/persistence-dataset-inventory.md` 新存储键。
- 在本计划中记录与旧 `docs/plans/active/llm-source-profiles.md` 的关系（旧计划已完成基础，本计划覆盖新版菜单、交互与漫画翻译设置重写；不重复旧账本）。
- 完成时按 plan lifecycle 移动计划状态。

### 8. 验收与验证

- 先跑静态/契约：`node scripts/test_v1_decorator_inventory_contract.mjs`（结果必须 `0 file(s)`）、`test_persistence_inventory_contract.mjs`、`test_settings_backup_contract.mjs`、`test_secret_safety_contract.mjs`、`test_app_storage_v2_key_contract.mjs`、i18n 检查、本地构建。
- 移植/新增纯逻辑测试：端点解析（不补版本号、完整端点/查询参数、OpenAI 预设 `/v1`）、预设解析、模型路由观测与 `api`/`acceptsImage`、模型禁用与 `supportsMangaTranslation`、连接检查与错误码识别、额度解析与隔离/缓存、探针传输与产物上限、Codex 用量；参考 Koma `scripts/test_reader_translation_settings.cjs` 新增用例，但只保留真实执行的关键逻辑与边界。
- 真机/普通用户路径验收（每项按 Koma 验收依据逐条核对，保留旧反例）：
  - 设置→服务/翻译入口的「模型供应商」；加号直达添加连接；点击已保存项进入编辑；
  - 供应商行打开可搜索单层半模态，选择生效、取消不改草稿；
  - 预设隐藏地址与协议编辑项；自定义显示地址与协议；切换供应商清空 Key/查询结果并保留禁用记录；改名保留 Key；旧手填连接可编辑；
  - 只填 Key 可保存；名称留空用预设名；同一供应商可多条；删除被引用连接显示消费者确认，消费者变未配置；
  - Key 图标凭据检查：未填 Key 直接提示；进度/结果只在原图标；详情按需打开；不请求生成；改动/退出隔离旧结果；
  - 可用模型独立路由：进入/返回保留草稿和滚动位置，搜索常驻，下拉刷新保留旧列表，失败/不支持/无模型/重试，模型开关只改草稿保存后生效，手动 ID 可禁用/恢复，逐模型测试需确认、取消不发请求；
  - 漫画翻译（及评论翻译）：「选择连接」「选择模型」「管理连接」始终显示；选择连接/模型即时写回；切换连接清空模型；禁用/协议/图片限制过滤与调用前拦截；图辅助校验提示；
  - 漫画翻译设置重写：多套配置增删改/切换与即时保存；local/self_hosted（官方 MTU）/koharu/torii 路由切换；官方 MTU 登录、配置读取、上传译图、超分还原与错误提示；Koharu 连接检查与试译；旧配置迁移兼容；
  - 余额与用量：缓存优先、后台刷新、右上刷新、失败保留快照与时间、按连接与凭据隔离、改名复用、换 Key 清空、草稿不落盘；DeepSeek/Kimi/GLM、Z.ai/OpenCode Go、Command Code、OpenRouter、Gemini、OpenAI/SiliconFlow/自定义、Codex 分别核对；
  - 迁移兼容、备份/同步不包含新增缓存与路由提示、V2 契约、构建与设备验证；未验证项如实记录。
- 设备操作遵守 `docs/device-lease.md` 与 `harmony-run-device-diagnostics` 技能，HDC 在沙盒外执行。

## 主要风险

- **持久化/备份/同步边界**：检查记录、额度缓存、公开路由提示、所选模型协议提示都不能进入备份/同步或导出凭据；需要 inventory 与契约测试同步更新。
- **组件参数与样式约束**：NextE 的公共组件与 Koma 存在参数差异，扩展必须保持默认外观与现有页面行为不变，不能借适配改变现有样式。
- **评论翻译是 NextE 独有消费者**：Koma 没有对应页面与测试，需额外设计并验证其过滤与禁用行为。
- **保存模式差异**：按用户决策保持翻译即时保存与连接自动保存，不照搬 Koma 的整页草稿/显式保存交互；模型选择页返回仍须保留父页状态。
- **旧数据与 revision**：新增 `disabledModelIds` 进入 `requestIdentity()` 可能导致旧 profile 首次保存时 `sourceRevision` 提升；需记录并验证无副作用。
- **文案与资源分叉**：NextE 4 语言、Koma 6 语言，且两仓 key 集合有分叉；必须按 key 合并，不能整份覆盖，并检查被删/改名 key 的引用。
- **Koma 缓存命名与实现细节**：`koma_*` store 名与 Koma 专有文件路径需改成 NextE 命名；图标许可文件需补建。

## Completion

- [x] 用户已确认决策 1–4（2026-12-25）。
- [x] 完成核心阶段 1–7 的代码移植、文案/图标/许可合并、持久化/备份边界登记及文档更新（含 Koharu 整页后端与官方 MTU 整页后端接入）。
- [x] 完成多套漫画翻译配置的独立增删改/切换（`ComicTranslationConfigurations` + `StorageKeys.COMIC_TRANSLATION_CONFIGURATIONS` / `ACTIVE_CONFIGURATION_ID` / `CONFIGURATION_SECRETS` 加密分存 + 即时保存同步到既有活跃键）。
- [x] 通过 V1 装饰器检查、持久化清单契约、备份边界契约、密钥安全契约、四语言 i18n 检查、纯逻辑运行时测试（`6/6` + 既有翻译运行时测试）及本地 `build_hvigor_signed.sh debug` 签名 HAP 构建。
- [x] 修复保存失败后仍切换或新建漫画翻译配置。本地分别模拟常规设置、MTU 地址、MTU 账号和配置同步保存失败，修复前都会继续切换或新建，修复后都保留当前配置和输入并提示。正常切换和新建及签名 Debug HAP 构建通过。
- [x] 接手复核修正 `test_app_storage_v2_key_contract.mjs` 对合法双参数默认构造器调用的误判：本机 SDK `@ohos.arkui.StateManagement.d.ts` 的 API 12 声明允许省略显式键，使用类型名。保持 `NextEReaderLabContextProbe` 的状态身份不变。继续扫描发现 `ReaderDisplayState` 的进程内键含冒号，按既有 `68a4494d` 有效别名约束改为下划线；磁盘偏好 store/key 保持不变。键检查通过（78 个键），V1 inventory 为 `0 file(s)`。
- [x] 已在设备 `237` 上完成真机 UI 交互验收（本地 mock 供应商 `192.168.50.133:18091`，字段为空或 mock 的流程以普通用户路径执行；未改动既有「翻译 API」、Codex、默认漫画翻译配置与评论翻译配置）。
- [ ] 真实供应商凭据、Koharu、官方 MTU 的在线联调及登录/上传/译图/超分链路尚未验证（当前没有可用测试账号或服务）。
- [ ] 完成后按用户指示移入 `docs/plans/completed/`。

## 2026-12-26 设备 237 验证记录

- 静态/契约：`test_v1_decorator_inventory_contract.mjs` 为 `0 file(s)`；持久化清单、设置备份边界、密钥安全、AppStorageV2（78 键）、四语言 i18n 一致性通过；`test_llm_provider_menu_runtime.mjs` 11/11 通过；`test_reader_translation_provider_runtime.mjs` 通过。
- 供应商列表与连接：设置→EH→「模型供应商」可进入；自定义连接名称/URL/Key 可编辑，返回即自动保存，重开后字段与 Key 保留；凭据检查在原图标位置显示结果且不触发生成；可用模型从 mock 拉取、搜索过滤、手动模型 ID 禁用/恢复、禁用状态保存后重开生效、逐模型测试确认弹窗取消不发请求/确认后发送 `POST /v1/chat/completions` 并显示成功标记；供应商半模态可搜索、取消不改草稿，OpenAI 预设隐藏地址与协议编辑项、只填 Key 保存并使用预设名。
- 消费者：新建/切换/删除多套漫画翻译配置；漫画翻译「选择连接」「选择模型」「管理连接」始终显示，选择即时写回，切换连接清空模型；图片辅助开启且无支持图片模型时显示校验提示并阻断模型选择；删除被引用连接时确认文案提示「漫画翻译」正在使用，删除后消费者变为未配置、模型清空。评论翻译保留既有「翻译 API」连接与 `deepseek-v4-flash` 模型配置。
- 未验证：真实供应商的余额/用量与真实 API、Koharu 检查/试译、官方 MTU 登录/配置读取/上传译图/超分还原、真实多套配置迁移场景；待有可用服务/账号后补验。
