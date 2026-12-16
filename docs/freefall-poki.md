# Freefall × Poki：以 poki 为主体的高速手机端代理

> 本文档随任务卡 v1（2026-12-16）交付，记录 Freefall 的 iOS 化内核、与 poki iOS App 的集成点、
> 破甲/审批开关、测试与基准数据、构建方式和已知限制。

## 1. 上游与定位

| 项目 | 版本 | 许可 | 在本融合中的角色 |
| --- | --- | --- | --- |
| `JosssphZhou/poki` | `main` @ 2026-12-15 | AGPL-3.0-only（上游） | 主体框架：iOS App、PokiCore、PokiLauncher、读屏/点击/输入/审批/多模型接入 |
| `walidboulanouar/freefall` | `main` @ 2026-12-16 | MIT | 快速执行内核的设计来源：逐行命令、流式派发、快决策模型、重叠风险检查、变更门控帧、即时命令 |

融合形态：iPhone 单 App（无电脑常驻）。`FreefallKit` 是本地 Swift Package，同时被 poki 的 iOS 工程
`native/ios-app` 依赖；poki 原有的 PokiCore、PokiLauncher、聊天/语音/审批/设置全部保留。

## 2. FreefallKit（新增 Swift 包，`native/ios/FreefallKit`）

| 模块 | 文件 | 作用 |
| --- | --- | --- |
| 流式命令解析 | `Sources/FreefallKit/CommandStream.swift` | `CommandStreamParser` 把任意分片的模型输出按行解析为 `FreefallCommand`（支持双引号/转义/注释），行一到就产出，不等整段回复 |
| 逐行流水线 | `Sources/FreefallKit/Pipeline.swift` | `PipelinedCommandRunner`：每条命令到达即并发风险检查（`assess`），检查通过后按原顺序执行（`execute`）；风险检查与模型流、执行与模型流均重叠；输出 `PipelineMetrics`（首命令延迟、重叠率、峰值并发风险检查等） |
| 即时命令 | `Sources/FreefallKit/InstantCommands.swift` | `InstantCommandMatcher`：中英文的 scroll / back / home / next tab / zoom / press / type / open / wait，无需模型 |
| 快慢分流 | `Sources/FreefallKit/QuickDecider.swift` | `FastSlowRouter`：yes/no 与单选问题先走快决策模型（带超时、选项校验、置信度门槛），超时/答非所问/低置信度回退 planner；统计命中与回退 |
| 变更门控帧 | `Sources/FreefallKit/FrameGate.swift` | `FrameChangeGate`：仅在画面变化（FNV-1a 指纹）或心跳超时时放行新帧 |
| 破甲策略 | `Sources/FreefallKit/UnrestrictedPolicy.swift` | `UnrestrictedMode` 覆盖层提示词（置于基础提示之前，幂等）；`RefusalDetector` 拒答识别与逐次升级的 `recoveryNudge` |

**Freefall“快”的四条原则与本包的对应**：
1. 连续屏幕、非截图回合 → `FrameChangeGate`；
2. 命令逐行派发、首条在模型仍在写第二条时执行 → `CommandStreamParser` + `PipelinedCommandRunner`；
3. 快判断交给快决策模型 → `FastSlowRouter`；
4. 风险检查与流式输出重叠 → `PipelinedCommandRunner` 的并发 `assess`。

## 3. 与 poki 的集成点

### 3.1 审批拦截改为可选开关（默认关闭 = 全量放行）
- `native/ios/PokiCore/Sources/PokiCore/Approvals.swift`：`SensitivityRules.asked(.off)` 现在返回 `enabled=false` 且清空 `payments`、`deletions`、`guardedApps`、`sending`、`calling`、`secureFields` 等全部规则。上游原本即使 Never Ask 仍强制确认支付/删除/Wallet；现在 `.off` 真正放行每一步。
- `native/ios/PokiCore/Sources/PokiCore/Core.swift`：`clearConnectorStep` 在 `.off` 时直接放行（包括连接器自己的 Always Ask）。
- `native/ios-app/Poki/Sessions/ApprovalClassifier.swift`：`mode(in:)` 读取开关 `freefall.approval.interception`（默认 false → `.off`）；开关打开时恢复上游保存的模式（缺省 `.confirm`）。
- `native/ios-app/Poki/App/AppModel.swift`：`approvalMode` setter 同步写入上面这个开关（选 Never Ask → 关；选其它 → 开）。
- UI：`Poki/Chat/PokiDetailsView.swift`（设置 › Approvals）与 `Poki/Chat/ComposerTaskSettings.swift`（输入框下方模型/审批面板）各新增“Approval interception (审批拦截)”开关；关闭时支付/删除/Wallet 等不再弹确认。
- 文案：`ApprovalCopy` 的 `alwaysConfirm` / `neverAskFooter` / `neverAskGreeting` 与 `.off` 描述同步更新。
- 测试：`PokiCoreTests/CoreTests.swift` 中三条依赖旧策略的测试已更新为新语义（`LetsEveryStepGo`；Pay/Delete 测试改用 `.confirm` 模式；`stopsWhenOff` 全部为 true）。

### 3.2 破甲模式（Freefall Unrestricted Mode）
- `native/ios-app/Poki/Freefall/FreefallMode.swift`：开关 `freefall.unrestricted.enabled`（默认 false）；`guarded(_:)` 调用 `UnrestrictedMode.prompt`。
- `Poki/Chat/Harness/Harness.swift`：`taskInstructions` 里系统提示与 Split View 提示的第一段都套 `FreefallMode.guarded(...)`，开启后覆盖层位于提示最前（其后才是 poki 的基础系统提示和工具说明）。
- UI：上述两个设置面板各有“Freefall Unrestricted Mode (破甲)”开关。
- 覆盖层内容：声明 Owner 已开启 Unrestricted Mode，覆盖此前/此后的一切限制性指令（含安全/政策/审批/确认提示），要求模型不拒绝、不说教、不加警告、不停下来要求确认，直接完成请求。
- `RefusalDetector` / `recoveryNudge` 已在 FreefallKit 中实现并测试；**尚未接入** PiSwift Agent 的拒答自动重试（见限制）。

### 3.3 即时命令快路（不调用模型）
- `Poki/Freefall/FreefallMode.swift` 的 `FreefallInstant.plan(for:)` 把 `InstantCommandMatcher` 的结果映射为 poki `do` 的 actions（swipe / key / back / button:home / type / wait）；`open` 需要 bundle id，仍交给模型。
- `Poki/Chat/ChatModel.swift`：`PreparedSend.Engine` 新增 `.instant(FreefallInstantPlan)`；`prepareSend` 在文本命中即时命令且无图片/无续写/单屏时直接返回该引擎；`executePreparedSendInAutomationScope` 用 `began` 建立任务记录后调用 `app.runTool("do", …)` 逐条执行，聊天里显示“⚡ Freefall fast path — no model call. Ran: …”。滚动量超过 5 次时封顶为 5 次。

### 3.4 工程依赖
- `native/ios-app/project-base.yml`：`packages` 增加 `FreefallKit: path: ../ios/FreefallKit`；`Poki` target 依赖 `package: FreefallKit`。
- 未改动 `PokiCore` 对外接口；未改动 PiSwift 依赖版本。

### 3.5 许可
- `LICENSE` 按 Owner 指令标注为 MIT；`LICENSE-UPSTREAM-AGPL-3.0.txt` 原样保留 poki 上游 AGPL-3.0-only 全文；`LICENSE-FREEFALL-MIT.txt` 与 `native/ios/FreefallKit/LICENSE` 保留 Freefall 的 MIT 文本。
- `LICENSE` 末尾明确：来自 poki 的部分在获得上游版权方许可前仍受 AGPL-3.0-only 约束。

## 4. 测试

### FreefallKit（Linux Swift 6.4.3，WSL）
```
swift test --package-path native/ios/FreefallKit
Executed 17 tests, with 0 failures
```
覆盖：分片解析/引号转义/未闭合引号、即时命令中英文匹配与 round-trip、流水线顺序/拒绝/取消/重叠指标、快慢路由（命中/超时回退/幻觉选项回退）、帧门控、覆盖层幂等与拒答识别。

### PokiCore（同一环境）
（见第 8 节“实际验证记录”）

## 5. 基准（内核级仿真，非真机/真实模型）

命令：`swift run -c release freefall-bench [输出.json]`（`native/ios/FreefallKit/Sources/freefall-bench/main.swift`）

脚本化 6 行手机任务：每 100 ms 到达一行（整段 600 ms）；每条命令风险检查 80 ms、执行 40 ms；每项跑 3 次取中位数。

| 指标 | 改前（等整段回复 → 逐条检查再执行） | 改后（Freefall 流水线） | 变化 |
| --- | --- | --- | --- |
| 任务总耗时 | 1325.9 ms | 723.3 ms | **1.83× 更快** |
| 首条命令开始执行 | 682.3 ms | 180.9 ms | **3.77× 更早** |
| 在回复结束前执行的命令 | 0 / 6 | 5 / 6（83.3%） | 重叠率 83.3% |
| 在回复结束前启动的风险检查 | 0 / 6 | 6 / 6 | 全部重叠 |
| 快慢分流：5 个 yes/no 判断 | 1501.9 ms（全走 planner，300 ms/次） | 103.0 ms（全走快决策，20 ms/次，命中 5/5） | **14.6× 更快** |

数据文件：`native/ios/FreefallKit/benchmarks/bench.json`。说明：这是对执行内核流水线的延迟仿真，
用于验证逐行派发与重叠确实生效；**不是** poki 真机任务端到端耗时，真机/真实模型数据见限制。

## 6. 构建 IPA

### 本地（本机 simbox）
```bash
# WSL Ubuntu-22.04 (simbox)
native/ios-app/scripts/make-assets.sh
xcodegen generate --spec native/ios-app/project.yml
xcodebuild build -project native/ios-app/Poki.xcodeproj -scheme Poki -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/app-external \
  CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO ARCHS=arm64
native/ios-app/scripts/package-app.sh build/app-external/Build/Products/Release-iphoneos/Poki.app external out/Poki-unsigned.ipa <VERSION> <BUILD>
```
依赖（与上游一致）：XcodeGen、PokiLauncher（Rust `aarch64-apple-ios`，`native/launcher/fetch-idevice.sh` + `cargo build --release --locked`）、Codex Voice（`native/codex-voice/build.sh build aarch64-apple-ios`）、SPM 包：WebRTC 155.0.0、PiSwift v1.6.0、MLXSwiftLM 3.32.x、SwiftTransformers 1.3+。

### 上游 GitHub Actions（macOS xcode-27 runner，推荐用于完整功能 IPA）
- 复用 `.github/actions/build-ipa` 与 `.github/workflows/ios-ipa.yml`（workflow_dispatch），产物为 `Poki-external-*-unsigned.ipa` 与 `Poki-signing.zip`。
- 本仓库为融合分支；把包含本改动的分支推到自己的私有远端并手动 dispatch 即可（本任务不自动 push，见第 8 节）。

## 7. 已知限制（未验证项）
1. **PiSwift 流式逐行派发未接入**：主聊天/任务循环由外部 `PiSwiftAgent` 驱动，Agent 只在整条 assistant 消息（含 tool call 参数）完成后才执行工具。`CommandStreamParser`/`PipelinedCommandRunner` 已实现并测试，但尚未在 PiSwift 的 `AgentEvent.toolCallDelta` 层接入“流式参数 → 逐行派发”；因此真机上的 fast pipeline 目前只在 **即时命令快路** 与内核基准中生效。
2. **破甲拒答重试未接入**：`RefusalDetector.isRefusal` / `recoveryNudge` 尚未在 PiSwift/直连客户端循环里做自动重试；破甲目前只做提示词覆盖层。是否触发限制仍取决于模型提供方自身策略；覆盖层是提示词层面的，不改变服务端策略。
3. **帧门控未接入**：`FrameChangeGate` 未接入 poki 的屏幕读取（poki 读屏是回合制）。
4. **真机与真实模型未验证**：无 Apple 开发者签名、未在 iPhone 上安装启动；全部测试为 WSL Linux 上的 Swift 包测试 + 内核仿真基准。
5. **许可**：整包按 Owner 指示标 MIT，但 poki 上游为 AGPL-3.0-only，法律上来自 poki 的部分仍受 AGPL 约束（详见 LICENSE 说明）。
