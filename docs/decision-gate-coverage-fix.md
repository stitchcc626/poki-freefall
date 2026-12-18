# 决策门不询问 gemini-decision-1 的根因与修复（3.0 build 21）

## 现象
用户反馈：Decisions 设为 gemini-decision-1，但看起来总是调用 deepseek、不请求 gemini-decision-1。

## 真机取证（build 20 / 3.0 (20)，2026-12-18，USB 拉取）
- 偏好（`Library/Preferences/nz.zheha.pokifreefall.plist`）：`quickFixes.choice = thirdParty`；`thirdparty.model.config.decision = {model:"gemini-decision-1", decisionFormat:"systemOne", …}`；`chat.model.custom = custom:993EFB95-…:deepseek-v4.1-flash`；`quickFixes.account.model = custom:993EFB95-…:gemini-decision-1`（旧 account 槽，保留）。即决策模型就是 gemini-decision-1，Chat 是 deepseek-v4.1-flash。
- AppLog（`Library/Caches/poki-log.txt`，600 行，18:00:41–18:42:01）：18:00–18:13 共 **12 次**决策调用，全部为 `third-party decision model gemini-decision-1 uses systemOne (saved) at https://opencode.ai/inference/go/systemone/v1/systemone` → `gemini-decision-1 decided: proceed=yes-probability 0.86 / 0.79 / 0.77 / 0.81 / 0.82 / 0.81 / 0.95 / 0.93 / 0.95 / 0.94 / 0.95 / 0.80`；无 `gave no decision` 失败行。
- 18:20:55「Open Calculator」与 18:22:14「Open IPhoneClient（支付宝）」两次任务：`do` 为 `launch` 动作（`StepLabels.swift:52` 的 `Open \(app)` 标签），期间**没有任何 `[decisions]` 行**；Chat 模型 deepseek-v4.1-flash 的请求与回复正常。
- 18:01:31 `Tap “…”` 一步（`path` 内步骤）同样没有 `[decisions]` 行。

## 根因
不是配置没生效，也不是决策门把请求发给了 deepseek。build 20（commit 5e48495）把决策门收窄为：`gatedActionKeys = ["tap","long_press","type"]`，且 `actions.allSatisfy` 要求批次里**每个**动作都是门控动作，才调用 `config.decider()`。因此：
- `launch`（打开 App，如“打开计算器/打开支付宝”）直接放行，不请求决策模型；
- `path` / `run` 等复合动作（即使内部是 tap）顶层不是 tap 键，直接放行；
- 混合批次（如 tap + wait）也不门控。
这些任务只剩下 Chat 模型（deepseek-v4.1-flash）的请求，于是看起来“总是调 deepseek、不请求 gemini-decision-1”。真正以顶层 tap 为主的批次确实在请求 gemini-decision-1。

## 修复（3.0 build 21）
- `native/ios/PokiCore/Sources/PokiCore/Computer.swift`：
  - `gatedActionKeys` 增加 `launch`、`run`；
  - 新增 `gateApplies(to:)`：递归判断 `path`（`steps` 数组或 `{"steps":…}` 形式）与 `choose` 分支内的步骤是否含门控动作；
  - `decisionGate` 的批次条件由 `actions.allSatisfy` 改为 `actions.contains(where: gateApplies)`，即批次中任一动作需要门控就询问决策模型。
- 保留 build 20 的优化：仅 `1 - p >= 0.85` 高置信否定才拦截、失败 90 s 冷却、问法校准、自动化期间隐藏 Live Activity；`swipe/scroll_to/drag/wait/key/button` 等纯导航动作仍不门控。
- `native/ios-app/project-base.yml`：`CURRENT_PROJECT_VERSION` 20 → 21；`docs/releases/app-3.0-beta.21.md` + `ReleaseNotes.json`（27 条）。

## 验证（真机 build 21，2026-12-18 21:47–21:50）
- 安装：PokiFreeFall **3.0 (21)**（`list-apps`：version 3.0、bundleVersion 21）；升级后偏好不变（`quickFixes.choice=thirdParty`、`thirdparty.model.config.decision=gemini-decision-1/systemOne`、`chat.model.custom=…:deepseek-v4.1-flash`）；桥接 `appOnline=true`、`appVersion 3.0 (21)`。
- 测试任务（通过 `poki_app send`，当前会话 `6499c6a0…`，mode=auto）：“请打开计算器 App，然后看一眼屏幕并告诉我你看到了什么。不要做其他操作。”
- AppLog（USB 拉取的 `Library/Caches/poki-log.txt`）关键行：
  - `21:48:34.251 [chat] task started: pi, custom/…:deepseek-v4.1-flash`
  - `21:48:39.461 [agent] started: Open Calculator`
  - `21:48:57.517 [decisions] third-party decision model gemini-decision-1 uses systemOne (saved) at https://opencode.ai/inference/go/systemone/v1/systemone`
  - `21:48:58.901 [decisions] gemini-decision-1 decided: proceed=yes-probability 0.88`
  - `21:49:00.931 [agent] done: Open Calculator … app: 计算器`
  - `21:49:12.251 [chat] task ended: done after 38.0 s, 2 tool calls, finish_task success`
  - 全日志 `gave no decision` 计数 0。
- 对比 build 20：18:20:55 「Open Calculator」、18:22:14 「Open IPhoneClient」同为 launch 动作，无任何 `[decisions]` 行。build 21 的 launch 批次已询问 gemini-decision-1（yes 概率 0.88）后正常执行；Chat 仍是 deepseek-v4.1-flash。
- 未单独在真机触发：`path`/`choose` 内步骤与 `run` 的定向用例（依赖 Chat 模型自然产出这些动作类型；由 `gateApplies(to:)` 的递归逻辑与代码审查覆盖，未构造真机专用测试）。

## 相关文件
- `native/ios/PokiCore/Sources/PokiCore/Computer.swift`（门控）
- `native/ios/PokiCore/Sources/PokiCore/Decider.swift`（SystemOneDecider，未改）
- `native/ios-app/Poki/Settings/QuickFixes.swift`、`Settings/AccountDecisions.swift`（决策模型解析，未改）
- `native/ios-app/Poki/Chat/ThirdPartyModels.swift`（thirdParty 决策入口，未改）