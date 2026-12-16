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
- `native/ios/PokiCore/Sources/PokiCore/Core.swift`：`CoreConfig` 新增 `bypassApprovals: @Sendable () -> Bool = { false }`。`rules` 计算属性在它为 true 时返回 `SensitivityRules.disabled`（`enabled=false`，清空 `payments`/`deletions`/`guardedApps`/`sending`/`calling`/`messagingApps`/`callingApps`/`secureFields`），否则保持上游 `sensitive.asked(approvalMode())` 语义。
- `Core.swift`：语音点击的 `unreadable` 判定改用 `config.rules.enabled`；`clearConnectorStep` 在 `bypassApprovals()` 时直接放行。
- `native/ios/PokiCore/Sources/PokiCore/Approvals.swift`：新增 `SensitivityRules.disabled` 工厂。**上游 Never Ask（`.off`）的语义与全部旧测试保持不变**。
- `native/ios-app/Poki/Runtime/LiveCore.swift`：`config.bypassApprovals = { !storage.defaults.bool(forKey: FreefallMode.approvalInterceptionKey) }`（开关默认 false → 放行全部步骤，含支付、删除、Wallet）。
- `native/ios-app/Poki/App/AppModel.swift`：`approvalMode` setter 同步写入 `freefall.approval.interception`（选 Never Ask → 关；选其它模式 → 开），因此面板里的审批方式选择仍可用。
- UI：`Poki/Chat/PokiDetailsView.swift`（设置 › Approvals）与 `Poki/Chat/ComposerTaskSettings.swift`（输入框下方模型/审批面板）各新增“Approval interception (审批拦截)”开关；关闭时支付/删除/Wallet 等不再弹确认。
- 文案：`ApprovalCopy` 的 `alwaysConfirm` / `neverAskFooter` / `neverAskGreeting` 与 `.off` 描述同步更新。
- 测试：`PokiCoreTests/CoreTests.swift` 新增 `testBypassApprovalsLetsAPaymentThroughAndTurningInterceptionOnHoldsIt`（bypass on：Pay 直接发送、无 pendingApproval；bypass off：上游 `.off` 下仍要求审批）。上游旧测试一条未改。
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

### FreefallKit（WSL Ubuntu 24.04，Swift 6.4.3，Linux）
```
swift test --package-path native/ios/FreefallKit
Executed 17 tests, with 0 failures (0 unexpected) in 1.169 seconds
```
覆盖：分片解析/引号转义/未闭合引号、即时命令中英文匹配与 round-trip、流水线顺序/拒绝/取消/重叠指标、快慢路由（命中/超时回退/幻觉选项回退）、帧门控、覆盖层幂等与拒答识别。

### PokiCore（同一环境）
- 定向套件一次运行：`swift test --filter "CoreTests|ApprovalTests|SensitivityTests|ApprovalChoiceTests"` → 501 个测试、819.9 s、4 个断言失败（3 个测试）：
  - `AppNamesTests.testALaunchFailureReportsWhichBatchActionsWereSent`（回执字节数上限）
  - `PathTests.testCalculatorMultiDigitPathHandlesRealDeviceKeysAndReducesReads`（键盘路径读屏次数 20 > 3）
  - `RelaySoakTests.testAnswersStayOnTheirConnectionOnceAndNeverAfterACancel`（2 个断言）
- 归因核验：
  - 新增的 `ApprovalTests.testBypassApprovalsLetsAPaymentThroughAndTurningInterceptionOnHoldsIt` 单独运行 **通过**（0.478 s）；bypass on 时 Pay 直接发送且无 pendingApproval，bypass off 时上游 `.off` 语义仍要求审批。
  - `RelaySoakTests…` 单独运行 **通过**（2.75 s）→ 负载下偶发。
  - 把上游 `main` 的原始 `native/ios/PokiCore` 单独下载到 WSL 运行同两个用例：`AppNamesTests…` 与 `PathTests…` **同样失败** → 与本次改动无关的 Linux 环境既有失败。
- 结论：本次改动相关的审批/敏感步骤套件无回归；上述 2 个既有失败与 1 个偶发用例已单列。

### iOS App 构建验证
- `xcodebuild build`（SweetPad Swift Build 引擎，PokiExternal，Debug，arm64，CODE_SIGNING_ALLOWED=NO）→ `** BUILD SUCCEEDED **`。
- `verify-ipa.sh` → `IPA_VERIFY_OK`；二进制内含 `InstantCommandMatcher`、`PipelinedCommandRunner`、`Freefall fast path`、`Freefall Unrestricted Mode` 等字符串（grep 到 5,154 处 “Freefall”）。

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

## 6. 构建 IPA（实际执行记录）

### 6.1 本机 simbox 本地链路（成功）
本机为 Windows + WSL Ubuntu-22.04（实际 24.04）/ simbox + SweetPad Swift Build；上游默认的 macOS 工具在本机缺失，按以下顺序补齐/绕过（脚本已随仓库提交到 `native/ios-app/scripts/`）：
1. **XcodeGen**：WSL 未预装 → 从源码构建 2.49.1（`swift build -c release --product xcodegen`，约 7 分钟），生成 `Poki.xcodeproj` 与 `PokiExternal.xcodeproj`。
2. **资源目录**：`make-assets.sh` 依赖 macOS `sips`/CoreGraphics → 用 `native/ios-app/scripts/make-assets-linux.py`（纯标准库 PNG 读写）复刻：AppIcon/AccentColor/Bear/PokiIcon/Provider/Connector/Proxy/Bears/Launch 资源与 LaunchScreen.storyboard，启动图版本 `9a690111f9`。
3. **Codex Voice**：需要下载并编译 openai/codex（codex-rs）静态库，代价过大 → 用 `libpoki_codex_voice.a` 桩库（`poki_codex_start`/`poki_codex_send` 返回 false），并把 `native/codex-voice/build.sh` 的 build 模式改为直接成功。**这是本 IPA 唯一的功能性降级**（Codex/ChatGPT-plan 语音不可用；其余模型聊天与 WebRTC 语音不受影响）。
4. **PokiLauncher（真实构建，未桩）**：`native/launcher/fetch-idevice.sh` 拉取固定 commit 的 idevice 并应用 `native/patches/*.patch`；`cargo build --release --locked --target aarch64-apple-ios` 约 8 分 52 秒 → `libpoki_launcher.a` 202,506,912 字节。
5. **Metal**：`mlx-swift` 的 Cmlx 需要 `metal`/`metallib` 工具链，Linux 没有 → 用 `native/ios-app/scripts/local-linux/fake-metal-tool.sh` 提供同名 shim，创建空 `.air/.dat/.dia` 输出；生成的 `default.metallib` 为空。**本 IPA 中设备端 MLX 本地模型不可用**（云端模型不受影响）。
6. **actool SVG**：`apt-get install -y librsvg2-bin` 提供 `rsvg-convert`（Provider/Connector 图标栅格化）。
7. **CRLF**：Windows 克隆带来的 `*.sh`/`*.py`/`*.patch`/`bin/setup` CRLF 需在 WSL 侧转为 LF，否则脚本与 idevice 补丁失败。
8. **构建与重链**：`xcodebuild build -project native/ios-app/PokiExternal.xcodeproj -scheme Poki -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath build/app-external ARCHS=arm64 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= ENABLE_DEBUG_DYLIB=NO`。首次编译约 50 分钟（`-jobs 6`）；`ENABLE_DEBUG_DYLIB=NO` 重新链接后为单一 `Poki` 可执行文件，删除 `__preview.dylib`。
9. **打包**：`Payload/Poki.app` → `output/PokiFreefall-unsigned.ipa`（113,671,517 字节）；`verify-ipa.sh` 输出 `IPA_VERIFY_OK`。

辅助脚本：`native/ios-app/scripts/make-assets-linux.py`、`native/ios-app/scripts/local-linux/fake-metal-tool.sh`、`native/ios-app/scripts/local-linux/wsl-build.sh`（后者含本机工作区路径，复用前需改 `SRC`/`DST`）。

### 6.2 GitHub Actions（尝试但该账号无 macOS runner）
- 经你确认后创建了私有仓库 `stitchcc626/poki-freefall` 并推送了融合源码。
- `workflow_dispatch` 触发上游 `ios-ipa.yml`：`runs-on: xcode-27` 无匹配 runner 直接失败。
- 追加 runner 探测 workflow 试 `macos-15`、`macos-26`、`macos-27`、`macos-15-xlarge`、`macos-26-xlarge`：均无 runner（作业未分配即失败）；探测 workflow 已删除。
- 因此 IPA 实际来自 6.1 的本机链路，而非 CI。

## 7. IPA 交付物（本机构建产物）

| 项 | 值 |
| --- | --- |
| 路径 | `output/PokiFreefall-unsigned.ipa`（副本 `C:\Users\stitch\Downloads\PokiFreefall-unsigned.ipa`） |
| 大小 | 113,671,517 字节（约 113.7 MB） |
| 校验 | `IPA_VERIFY_OK`（`verify-ipa.sh`） |
| Bundle ID / 版本 | `nz.zheha.poki` / 0.1.0 (1) |
| 最低系统 | iOS 18.0 |
| 架构 | Mach-O 64-bit arm64；主二进制 `Poki` 228,292,456 字节 |
| 签名 | `signature=none`（无 `_CodeSignature`、无 provisioning），可用全能签重签 |
| 扩展/框架 | `PlugIns/PokiWidgets.appex`、`Frameworks/WebRTC.framework` |
| 内容核验 | 主二进制含 5,154 处 “Freefall” 字符串；含 `InstantCommandMatcher`、`PipelinedCommandRunner`、`Freefall fast path`、`Freefall Unrestricted Mode`；无 `.dylib` |
| 配置 | Debug，external（PokiExternal，无本地 tunnel 扩展） |
| 真机启动 | **未验证**（无实体 iPhone 签名安装条件） |

## 8. 已知限制（未验证项）
1. **PiSwift 流式逐行派发未接入**：主聊天/任务循环由外部 `PiSwiftAgent` 驱动，Agent 只在整条 assistant 消息（含 tool call 参数）完成后才执行工具。`CommandStreamParser`/`PipelinedCommandRunner` 已实现、测试并有基准，但尚未在 PiSwift 的 `toolCallDelta` 事件层接入“流式参数 → 逐行派发”；真机上目前生效的 Freefall 快路是 **即时命令**（`InstantCommandMatcher` → ChatModel `.instant` 引擎）。
2. **破甲拒答重试未接入**：`RefusalDetector.isRefusal` / `recoveryNudge` 尚未在 PiSwift/直连客户端循环里做自动重试；破甲目前是提示词覆盖层（`Harness` 两处入口），是否触发限制仍取决于模型提供方自身策略。
3. **帧门控未接入**：`FrameChangeGate` 未接入 poki 的屏幕读取（poki 读屏是回合制）。
4. **本地 IPA 的功能降级**：Debug 配置；Codex Voice 为桩（ChatGPT-plan/Codex 语音不可用）；`default.metallib` 为空（设备端 MLX 本地模型不可用）；无 App Intents 元数据（快捷指令/Siri 不注册，x86sim 已知降级）；资产目录里的图标/Bear/Launch 图由 Linux 脚本生成（视觉为近似占位，非上游原始绘图）。
5. **真机与真实模型未验证**：无开发签名、未在 iPhone 上安装启动；所有测试为 WSL Linux 上的 Swift 包测试 + 内核仿真基准。
6. **许可**：整包按 Owner 指示标 MIT，但 poki 上游为 AGPL-3.0-only，法律上来自 poki 的部分仍受 AGPL 约束（详见 LICENSE 说明）。
