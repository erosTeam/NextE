# NextE agent entry

This is the repository entrypoint. Durable cross-task rules live in
[始终生效规则](docs/agent-guides/always-loaded-rules.md); platform, product, device, build and
module detail lives in the guides routed below. The current user request is the only source of
scope or authorization.

## 每次开始

- 先读 [始终生效规则](docs/agent-guides/always-loaded-rules.md)，再进行计划、修改、验证、派工或汇报。
  其中不得擅改样式、当前任务和设备边界对所有任务生效。
- 用户最新明确要求优先；旧计划、摘要、记忆、租约和自动唤醒不产生新任务或授权。
- 查看当前源码、脚本、工作区与新鲜证据；计划、交接、产物和归档文档都不是当前事实。
- 修改已有行为前，用文件名和符号查询 [已拒绝方案](docs/agent-guides/rejected-approaches.md)；匹配的 `REJECTED` 条目禁止恢复，除非用户审阅失败证据后明确重新允许。

## 按工作读取

技能绑定是强制的：下表把每类工作钉死到具体技能与文档。压缩或从摘要恢复后，必须按表重读对应技能，
不得凭摘要里的操作模式跳过技能。

| 工作 | 必读 |
| --- | --- |
| HarmonyOS 源码、构建 | `harmony-mandatory-preflight` 和 `harmony-next` 技能，以及 [平台约束](docs/agent-guides/harmonyos-default.md) |
| 设备、截图、日志、UI 操作 | 另读 `harmony-run-device-diagnostics` 技能和 [设备协议](docs/device-lease.md) |
| 本地构建、签名、依赖、版本发布 | [本地开发](docs/agent-guides/local-development.md) |
| 产品语义、验收 | [产品规则](docs/agent-guides/product-work.md) |
| 共享 Reader | [共同职责](third_party/reader-kit/README.md#consumer-contract) |
| EH 集成、Cookie、远端写入 | [EH 契约](docs/eh-integration-contract.md) |
| 漫画翻译 | [漫画翻译设计](docs/manga-translation-design.md) |
| 架构、模块边界 | [架构](docs/architecture.md) |
| 规划、计划生命周期 | [路线图](docs/roadmap.md) / [计划生命周期](docs/plans/README.md) |

## 强制边界

强制边界各自只有一处权威：状态 V2 见 [HarmonyOS 指南](docs/agent-guides/harmonyos-default.md#状态管理-v2)，
设备选择与租约见 [设备协议](docs/device-lease.md)，提交/推送见
[始终生效规则](docs/agent-guides/always-loaded-rules.md#脚本与仓库) 与[本地开发](docs/agent-guides/local-development.md#基础检查)。

## Working boundaries

- Shared Reader changes also follow the common
  [consumer contract](third_party/reader-kit/README.md#consumer-contract).
  Use the current cross-host work order identified by the active task; per-app
  plans and historical receipts must not create a competing Reader queue.

- Preserve unrelated user changes. Commit/push rules are in the always-loaded rules.
- UI fixes stay narrow; custom controls/contracts for ordinary layout, copy or taste are in the
  [HarmonyOS guide](docs/agent-guides/harmonyos-default.md#原生-ui-与设计系统).
- Uncertain HarmonyOS APIs/runtime behavior: confirm via the HarmonyOS guide's API sources
  (`harmony-next` or official Huawei docs), not guesswork.
- The reference projects are `../eros_fe`, `../V2Next` and `../eros_n_ohos`; confirm current NextE behavior first.
- `docs/archive/` and `docs/plans/archive/` are historical evidence only and never create work or authorization.
