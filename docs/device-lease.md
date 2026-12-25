# 实机占用声明与 Agent 协作约束

## 没有默认设备：选择意图与完整 target 是两个条件

NextE 不设默认真机。用户当前指令必须先明确选择哪台设备，但选择不要求用户手写完整 HDC
target。以下两种形式都有效：

- 完整 target，例如 `192.168.50.237:12345`；
- 可按下方规则解析的短名，例如 `237`、设备标签或模拟器名称。

短名代表明确的设备选择意图。先用 `hdc list targets -v` 核对，未在线时按[短名解析规则](#短名解析规则)
主动重连。能唯一确定目标就回显并继续，不得要求用户重复提供 IP 和端口。

历史地址、脚本默认值、交接文档、旧 artifact、其他任务和 lease 记录不能参与当前解析，也不能
替代用户的设备选择。

lease 是 agent 间的协作锁，不是设备授权。获取 lease 不构成用户对任意设备操作的许可，
也不会扩大用户授权的操作范围。

## 连接 target 不是证据设备身份

HDC target/IP 只表示本轮如何连接设备，可能随网络和调试端口变化；它只能写入 manifest 的
`target` / `authorizedTarget` 和当次执行记录，不得单独用作长期设备名、证据目录名或跨轮比较依据。

每份设备视觉证据必须另外记录并按以下状态分组：

- 稳定设备别名和设备型号；
- 折叠状态：`folded`、`unfolded`、`half-folded` 或 `not-applicable`；无法确认时只能写
  `unknown`，该样本不得用于折叠状态间的几何结论；
- 窗口方向；
- 该状态下实际生效的窗口/显示像素宽高。

证据目录使用稳定身份和状态命名，例如
`<device-alias>__<model>/<fold-state>/<orientation>-<width>x<height>/<scenario>/<run-id>`；
不得使用 `237` 或完整 IP 代替设备身份。一次连续录屏包含旋转、折叠/展开或窗口尺寸变化时，
manifest 必须按动作顺序记录源状态和目标状态；目录中的状态段使用
`<source-state>_to_<target-state>`。HDC target 变化而稳定设备身份与状态未变时可以比较；稳定设备、
折叠状态、方向或实际尺寸不明或不一致时，不得进行跨样本像素坐标、缩放比例或落点结论。

## 实时选择设备，增量复用场景

设备连接状态与测试场景不是同一种状态：

- 每个连续设备操作阶段开始时实时解析 target 并确认 `Connected`；这是易漂移事实。解析结果在该
  阶段的有效 lease 内复用，不得在每条命令前重复枚举；lease 失效、连接中断或目标发生变化后再刷新。
- 已经证明的页面入口、测试数据、分辨率/方向、稳定节点、动作序列、最后有效检查点和验收条件属于
  当前场景；重复验证时继续复用，不得从首页重新发现或逐步截图计算。
- 执行重复 UI 动作、日志或 trace 前，先搜索当前任务产物和机器记忆中的已验证协议。存在 manifest
  时复用它；没有正式 manifest 但已有可靠产物时，也应复用其中已证明的入口、几何和动作，而不是
  从模型记忆重建。
- 用户纠正某个手势、截图或结论时，只废弃受影响的样本和派生结论。设备、入口和其他前置条件不会
  因此自动失效；按 `harmony-run-device-diagnostics` skill 在原场景上记录并验证增量。
- 默认只在建立前置状态和最终验收点采集必要证据。除非中间动作本身就是诊断对象，不要给每次普通
  导航点击都包一轮完整截图、布局树和日志采集。
- 重启或重新安装由用户目标决定；需要重启时使用已经证明的深链、稳定 selector 或动作序列恢复到
  最后有效检查点，不重新分析同一条入口路径。

## 短名解析规则

1. 先取得用户当前指令中明确选择的设备 selector；历史计划只能提供背景，不能创建授权。
2. 完整 target 可直接作为解析结果；连接前仍应核对实际状态。
3. 先在实时 `hdc list targets -v` 中精确匹配，区分已连接、离线和未列出。
4. `1` 到 `3` 位纯数字按 IPv4 最后一段匹配，例如 `237` 可匹配
   `192.168.50.237:12345`；不得做任意子串匹配。
5. 唯一匹配且已连接时直接继续。完整地址未连接、短名唯一匹配 TCP Offline，或按下一条能唯一
   还原地址时，主动重连。不能把在线列表零匹配当作需要用户提供地址的理由。
6. 数字短号未列出时，核对当前局域网和在线 TCP 目标。若可唯一确定同一 /24 网段与调试端口，
   用用户指定的末段补全地址，只重连 `<实时网段>.<指定末段>:<实时端口>`。
   不设默认网段或端口。不扫描、不试其他设备、不猜 USB 身份。
7. 回显完整 target，取得该 target 的租约，再执行下方重连步骤。未指定设备、按上述规则仍然
   零匹配或多匹配，或重连与有限排查后仍需用户处理时，才说明具体缺口并询问。

`hdc list targets -v` 只用于发现和解析，不改变设备状态，不需要 lease。它不能在用户未选择设备
时充当自动选设备机制。

## 执行环境：HDC 一律在沙盒外

所有 HDC 命令（list targets、tconn、install、aa、uitest、hilog、file recv 等）必须在沙盒外的宿主环境执行。沙盒的网络限制会让 HDC 报 Connect server failed、ping 超时或空输出，这都不是设备离线证据。报告设备离线或断开之前，必须先确认该命令已在沙盒外执行过；仅在沙盒内失败不得据此下结论。

## 工具

```bash
scripts/device-lease
scripts/device_lease.py
```

`scripts/device-lease` 故意没有默认 target；所有 lease 命令都必须显式提供解析后的完整目标：

```bash
scripts/device-lease --device "$TARGET" status
```

## 设备操作前的顺序

1. 取得用户指定的完整 target 或短名。
2. 使用 `hdc list targets -v` 和上方解析规则确定唯一目标。
3. 回显本轮将使用的完整 target；唯一匹配时无需等待用户再次确认。
4. 申请该 target 的 lease。
5. 未连接时先执行 `scripts/device-lease --device "$TARGET" run --lease "$LEASE_ID" -- hdc tconn "$TARGET"`，
   再查 `hdc list targets -v`。确认唯一目标为 Connected，并在租约内执行
   `scripts/device-lease --device "$TARGET" run --lease "$LEASE_ID" -- hdc -t "$TARGET" shell echo ok`
   读回 `ok` 后继续原任务。失败时只排查原目标的网络和传输，
   有依据再重试，不重置 HDC 服务。中途断线同样处理。
6. 只在用户已授权的范围内执行设备命令。
7. 完成或失败后释放 lease。

示例：

```bash
HDC=/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc
TARGET=<完整且已回显的target>

LEASE_ID=$(scripts/device-lease --device "$TARGET" acquire \
  --owner "codex:nexte-device-verify" \
  --project "NextE" \
  --ttl 30m \
  --reason "用户已授权的设备验证")

scripts/device-lease --device "$TARGET" run --lease "$LEASE_ID" -- \
  "$HDC" -t "$TARGET" shell echo ok

scripts/device-lease --device "$TARGET" release --lease "$LEASE_ID"
```

## 协议入口与租约的分工

状态操作和取证必须通过项目已有 `scripts/run-device-protocol --device <完整target>
--lease <有效lease> <项目manifest>` 执行；该入口先 dry-run，再在租约内执行协议。直接
租约包装的传输命令仅用于目标发现/重连、echo、启动完成读回和产物接收。
安装、启动、输入、唤醒/超时、截图/layout/日志不因已有 lease 就允许绕过 manifest。
一个已知用户操作链保持连续，原始输入 manifest 与证据同存于忽略产物目录；不按每次点击
追加受版本控制的运行记录。租约和示例地址均不构成目标选择或用户授权。

同一任务的设备操作复用一份源 manifest：普通导航、重试、用户纠正和压缩恢复都在原文件中更新
动作与当前检查点，不为每次点击或取证另建源文件。只有验证目的、前置状态和验收条件需要独立
复用时才拆出另一个场景；创建前先查当前任务已有文件。

`artifactDir` 固定为场景目录，`runId` 将当次证据写入 `<scenario>/<run-id>`。需要新建的是运行
证据目录，源 manifest 可以反复读取；runner 拒绝覆盖已有证据不代表必须复制一份输入文件。
runner 自动保存的 `protocol-manifest.json` / `recording-manifest.json` 是当次证据快照，不能拿它们
继续派生一串新输入。统计时区分源文件与运行快照，不把二者混算成独立场景。

源 manifest 和运行快照均留在忽略产物目录，不提交。清理重复 manifest 不授权按日期删除截图、
录像、trace 或其他历史证据；证据清理必须另有明确范围。

## 锁屏与系统 PIN 自动化

锁屏不是“设备不可用”。唤醒、滑开、输 PIN、超时写入与读回是一个连续恢复边界，必须写进同一份
manifest 交给 runner 完成，不拆成零散命令，也不在中间插入源码检查或重新发现。参考场景见
`docs/device-protocols/nexte-secure-unlock-237.json`。

- preflight 命名动作加 `"screenUnlock": {"swipe": [...]}`：swipe 是当前设备与方向已确认的
  中性区域滑动手势（不得落在通知、快捷操作或系统控件上）。runner 唤醒设备、必要时滑开锁屏、
  出现系统密码提示时输入 PIN，并读回解锁状态与生效的 AWAKE 超时。项目可用数值 `timeoutMs`
  覆盖超时；验收要求真实出现密码提示并输入时加 `"requirePin": true`。
- `screenUnlock` 必须配对 postflight 命名动作 `"restoreScreenTimeout": true`，恢复原 override
  或默认值并读回验证。
- 导航后的系统级再认证（如密码管理器提示）用 preflight 的
  `"systemPin": {"window": ..., "bundle": ...}`，window/bundle 先从真实系统提示确认。
- 密码保存在项目根 `.device-local/lockscreen.json`（Git 忽略，权限 0600），按设备别名索引
  `model` 与 `password`；`password` 用 JSON 字符串保留前导零，空串表示未配置。runner 只在
  确认系统密码提示后读取，用 `context.deviceAlias` 匹配文件条目、`context.deviceModel` 匹配
  实时型号，任一不符即失败；执行回执对密码输入整体脱敏，不落 PIN、位数、键位坐标。
- `scripts/run-device-protocol` 固定从项目根启动 runner，密码文件因此解析到本项目的
  `.device-local/lockscreen.json`；不得把密码写进 manifest、命令行、日志或提交。

## 哪些命令需要 lease

- `hdc tconn` / `hdc install` / 卸载 / 清应用数据；
- `aa start` / 停止应用 / 切换前台应用；
- `uitest` / `uinput` 点击、滑动、按键；
- 截图、录屏、依赖前台状态的布局或日志采集；
- 其他会改变设备、应用、账号或页面状态的命令。

本地文件、git 状态和构建不需要 lease。目标列表查询仅作发现；其余设备读取也按对应
协议与租约执行，不以“只读”绕过有状态或取证流程。

## 释放与抢占

```bash
scripts/device-lease --device "$TARGET" renew --lease "$LEASE_ID" --ttl 15m
scripts/device-lease --device "$TARGET" release --lease "$LEASE_ID"
```

`--force` 仅能在用户明确批准后使用。

## Agent 提示必带规则

```text
用户先选择设备。按 docs/device-lease.md 的短名解析规则核对实时目标。未在线时自行补全唯一
地址、回显、持租约重连并核验 Connected 和 echo，不因在线列表缺项直接询问。不得换设备。
所有设备控制使用 scripts/device-lease --device "$TARGET" 协调占用；lease 不扩大用户授权。
重复设备场景先使用 harmony-run-device-diagnostics skill，并复用当前任务已有 manifest、产物和
最后有效检查点；用户纠正只修改受影响的协议增量，不从首页重新发现，不为普通导航逐步全量取证。
```
