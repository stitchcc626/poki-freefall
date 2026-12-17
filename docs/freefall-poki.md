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

## 9. 2.0 正式版（PokiFreeFall）变更

> 本节覆盖前文的 0.1.0 / 默认关闭等旧值；前 1–8 节保留为 v1 交付记录。

### 9.1 应用标识、产品名与版本
- `native/ios-app/project-base.yml`：`POKI_BUNDLE_ID = nz.zheha.pokifreefall`、`POKI_APP_GROUP = group.nz.zheha.pokifreefall`、`POKI_DISPLAY_NAME = PokiFreeFall`、`MARKETING_VERSION = 2.0`、`CURRENT_PROJECT_VERSION = 2`；`bundleIdPrefix` 同步为 `nz.zheha.pokifreefall`。主 App、Widgets、Tunnel、PokiTests、PokiUITests 的 `PRODUCT_BUNDLE_IDENTIFIER` 均由该前缀派生，例如 `nz.zheha.pokifreefall.widgets`、`nz.zheha.pokifreefall.tests`。
- Info.plist 生成属性：主 App 与 Widgets 都设置 `CFBundleName = PokiFreeFall`、`CFBundleDisplayName = PokiFreeFall`，版本读 `MARKETING_VERSION = 2.0`、build `2`；Tunnel 显示名为 `PokiFreeFall Local Connection`。
- 设置页、关于页、首页标题、会话侧栏、权限提示、Widget/Live Activity/App Intents 文案均改为 `PokiFreeFall`。本地化覆盖 `Poki/InfoPlist.xcstrings`、`Shared/Localizable.xcstrings`、`Shared/Entry.xcstrings`、`Shared/LiveActivity.xcstrings`：所有 `Poki` 品牌值替换为 `PokiFreeFall`，并为仅有英文 key 的条目补齐 `en` 值（key 本身保持原样以避免破坏 `NSLocalizedString` 查找）。上游 LICENSE / THIRD_PARTY_NOTICES / 版权声明未改动。
- 版本显示：设置页关于区直接读 `Bundle.main` 的 `CFBundleShortVersionString` / `CFBundleVersion`；`native/ios-app/VERSION` 也更新为 `2.0`。

### 9.2 Bundle ID 变更与迁移策略
- 新 Bundle ID 是新的应用身份：iOS 为新 App 创建独立沙盒，旧 `nz.zheha.poki` 的 `UserDefaults`、App Group 容器、缓存与历史不会自动出现在新 App。
- App Group 改为 `group.nz.zheha.pokifreefall`；Keychain 默认服务名（`Keychain.defaultServiceName` / `ModelKeys.defaultService`）改为 `nz.zheha.pokifreefall`，`RelayIdentity` 与会话/通知标识的默认服务同步，避免新 App 读取旧身份下的密钥。
- 不提供自动迁移：新安装即全新状态。需要保留旧设置的用户可保留旧 App 并行使用，或在旧 App 内导出可用数据后在新 App 中手动重新配置（模型 API Key、审批方式、屏幕历史开关、破甲提示词等需重新填写）。旧 App 数据不被新 App 修改或删除。

### 9.3 破甲开关（默认开启）与可编辑提示词
- `Poki/Freefall/FreefallMode.swift`：`isUnrestricted` 以 `object(forKey:) as? Bool ?? true` 读取 `freefall.unrestricted.enabled`；未写入过即默认开启，手动关闭写入 `false` 并持久化。UI 两处 `@AppStorage` 默认值同步改为 `true`。
- 覆盖层注入仍由 `Harness.taskInstructions` 的两处 `FreefallMode.guarded(...)` 完成：系统提示与 Split View 提示。关闭时 `guarded` 原样返回，不含任何破甲内容；恢复开启即重新注入。该开关与审批拦截（`CoreConfig.bypassApprovals` / `SensitivityRules.disabled`）完全独立。
- 提示词持久化键 `freefall.unrestricted.prompt`：读取时缺省使用现有 `UnrestrictedMode.overlay`；`savePrompt(_:)` 原样保存（包括空串），升级/迁移不会覆盖该键；仅 `restoreDefaultPrompt()`（界面“Restore Default”）删除键以恢复默认文案。
- 空或仅空白内容：`promptOverlay` 返回 nil，`guarded` 不注入任何内容，但 `freefall.unrestricted.enabled` 状态保持不变。
- 编辑界面：`Poki/Chat/FreefallPromptEditor.swift` 多行 `TextEditor`，从 `effectivePrompt` 载入当前生效内容；Save 即写入并在下一次请求生效，Restore Default 恢复内置文案。入口：设置 › Approvals/Freefall × PokiFreeFall › Edit Unrestricted Prompt，以及输入框模型面板的同名入口。

### 9.4 决策模型 / 感知模型（共享聊天模型 API 配置，v2.1 重构）
- `Poki/Chat/ThirdPartyModels.swift`：
  - `ThirdPartyModelUse` = `.decision` / `.senses`；每用途配置 `ThirdPartyModelConfig` 仅保留 `model`（模型 ID）、`reasoning`（可选）、`decisionFormat`（仅决策：Chat Completions / System One / OpenAI Decisions）、`maxRetries` / `timeoutMs` / `maxTokens`。**不再保存 Base URL、API Key、API Style**；旧版配置 JSON 中多出的字段在解码时忽略，旧版每用途 Keychain 项在保存时删除。
  - `SharedChatConfig.current(in:)` 在每次请求时读取当前聊天模型连接：Custom Endpoint（含 OpenCode Go）取当前选中 custom provider 的**主地址**、主地址的 API Style 与该 provider 的 Keychain Key；内置 Provider 取当前 provider 的固定端点、协议与其 Key/登录凭证。聊天模型切换后，决策/感知自动跟随，不保留配置快照。
  - `ThirdPartyModels.ask(...)` 用共享连接构造 pi `Model`（Custom Provider 用 `ModelProvider.customModel` + 主端点 API；内置用 `provider.piModel`，OpenAI/DeepSeek/OpenRouter 对未列出的辅助模型 ID 回退到同端点 `customModel`），密钥由 `SharedChatConfig.credential`（Custom Keychain Key / `ModelCredential`）提供；`SimpleStreamOptions` 设置超时、重试、token 上限，调用 `completeSimple`。请求附加 `ClientIdentity`（User-Agent `PokiFreeFall/2.0`）与 `openCodeSessionHeaders`（针对 opencode.ai 自动写 `x-opencode-session`），适配 OpenCode Go 路由要求；错误写日志前把 Key 替换为 `…`。仅发送文本，不发送截图。
  - 决策 `ThirdPartyModels.decider`：`chatCompletions` 用 `PromptDecider`；`systemOne` / `openAIDecisions` 用 `PokiCore.SystemOneDecider`（`format: .systemOne` / `.openai`），端点与 token 都来自共享聊天连接。`QuickFixes.Choice` 与 `SensesInsightModel` 的 `.thirdParty` 分支不变。
- **Jev 系列适配评估结论**：`jev-1.14` 属于 System One / Decisions API，不是 Chat Completions 模型，**必须额外适配层**，不能走普通文本 `PromptDecider`。现已复用 `PokiCore.SystemOneDecider` 完成适配：
  - `FreefallKit/Sources/FreefallKit/DecisionEndpoint.swift` 新增 `DecisionAPIFormat` 与 `DecisionEndpoint.url(for:sharedBaseURL:)`：OpenCode Go 共享聊天地址 `https://opencode.ai/inference/go/openai/v1` 派生 System One 端点 `https://opencode.ai/inference/go/systemone/v1/systemone`（把尾部 `/openai/v1` 替换为 `/systemone/v1/systemone`），OpenAI Decisions 端点为共享地址 + `/decisions`；普通 `/v1` 基地址的 System One 回退为 `/v1/systemone`。
  - 决策配置 UI 增加 `Decision API`（Chat Completions (prompt JSON) / System One (Jev) / OpenAI Decisions）；`jev-1.14` 选 System One 即可经共享聊天 Key 调用，无需单独填地址/Key。
- UI：`Poki/Chat/ThirdPartyModelSettingsView.swift` 顶部只读展示共享的 Chat Model / Base URL / API Style；输入项只有 `Model ID`、`Reasoning`（Automatic / On / Off），决策另有 `Decision API` 选择；按钮为 Save、Test Connection。**界面不再有 Base URL、API Key 输入项，也没有 Remove API Key**；入口仍在 Models 页“Third-Party API”区与 Screen History › Senses › Configure Third-Party API。
- 选择器：Models 页 Decisions 与 Senses 选择器、Senses 页 Insights Model 选择器都出现 `Third-Party API`（`ModelPick.thirdParty`）；配置不完整时 `decider` 为 nil、`SensesModel.available` 为 false。

### 9.5 2.0 验证
- `swiftc -parse`：所有改动 Swift 文件语法通过。
- Xcode 工程：`xcodebuild build -project native/ios-app/PokiExternal.xcodeproj -scheme Poki -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath build/app-external -jobs 6 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= ARCHS=arm64 ENABLE_DEBUG_DYLIB=NO` → `** BUILD SUCCEEDED **`（WSL simbox + Swift Build 引擎）。
- 产物：`output/PokiFreeFall-2.0-unsigned.ipa`（副本 `C:\Users\stitch\Downloads\PokiFreeFall-2.0-unsigned.ipa`），113,831,508 字节（v2.1 共享配置重构后重新打包）。
- `verify-ipa.sh` → `IPA_VERIFY_OK`；自写细项校验 `IPA_2_0_VERIFY_OK`：主 App `nz.zheha.pokifreefall` / display+name `PokiFreeFall` / 2.0 (2) / iOS 18.0 / App Group `group.nz.zheha.pokifreefall`；`PlugIns/PokiWidgets.appex` 为 `nz.zheha.pokifreefall.widgets` / `PokiFreeFall` / 2.0 (2)；`signature=none`；主二进制 `Poki` 228,708,344 字节，Mach-O 64-bit arm64，无 `.dylib`；含 `Freefall fast path`、`Freefall Unrestricted Mode`、`third-party`、`PokiFreeFall`、`unrestricted.prompt`、`ThirdPartyModel`、`FreefallPromptEditorView`、`DecisionEndpoint`、`SystemOneDecider`、`jev-1.14`、`openAIDecisions` 字符串。
- 破甲逻辑实测（WSL 编译真实 `FreefallMode.swift` + `UnrestrictedPolicy.swift` + `InstantCommands.swift` + `CommandStream.swift` 后运行）：默认开、默认覆盖层注入、关闭不注入、重新开启恢复、自定义提示词替换默认且保留基础提示、空白/仅空白不注入且开关保持开、恢复默认还原内置覆盖层——12 项全部 OK。
- `swift test --package-path native/ios/FreefallKit`：21 tests, 0 failures（新增 4 项决策端点派生测试：OpenCode Go System One、OpenCode Go OpenAI Decisions、OpenAI `/v1`、非法/空地址）。
- Jev 适配本地模拟服务验证（`scripts/run-jev-check.sh`，真实 `FreefallKit.DecisionEndpoint` + `PokiCore.SystemOneDecider` + `scripts/jev-mock-server.py`）：
  - System One：POST `/go/systemone/v1/systemone`，Bearer 共享测试 Key，body 含 `model: jev-1.14`、`state`、`questions.ready`；返回 `choice=yes confidence=0.93`。
  - OpenAI Decisions：POST `/go/openai/v1/decisions`，body 为 OpenAI Decisions 的 `input` + `questions[]` 格式；返回 `choice=yes confidence=0.9`。
  - 结果：`JEV_ADAPTER_OK`。
- 未验证项：真机安装/启动/桌面图标与设置 UI 的实际显示；真实第三方 Base URL/Key 的实际对话与感知请求（本机无凭据、无 iPhone 运行环境；需在安装后使用界面 Test Connection 及一次真实决策/感知任务确认）；提示词/开关跨进程重启的持久化在 Linux Foundation 的 `UserDefaults.standard` 不落盘，故该重启步骤仅由 iOS 标准 `UserDefaults` 写入/读取代码路径保证，未在真机执行。

## 10. GitHub 仓库统一更新源与 build 3 发布

- 仓库：`https://github.com/stitchcc626/poki-freefall`，默认分支 `main`，仓库已设为 public；远程 `origin` 指向该仓库。
- 更新实现：`desktop/core/src/release.rs` 的 `DEFAULT_REPO = "stitchcc626/poki-freefall"`，`repo()` 固定返回该仓库（不再读取 `POKI_RELEASE_REPO`）；`list()` 直接读取本仓库 GitHub Releases，不再读取 R2 `releases.poki.bot` 目录，也不再产生“回退 GitHub”提示；`config/release-source.json` 置空；`desktop/mac/.../Models.swift` 与 `desktop/Cargo.toml` 的仓库元数据同步。
- 版本：已交付的 2.0 (2) IPA 保持为 `output/PokiFreeFall-2.0-unsigned.ipa`（并备份为 `output/PokiFreeFall-2.0-build2-unsigned.ipa`）；仓库 `main` 的 `CURRENT_PROJECT_VERSION` 升为 3，构建产物为 `output/Poki-external-2.0-3.ipa`（版本 2.0、build 3、arm64 无签名、113,816,917 字节，SHA-256 `6228613d1d0d8c4e141b292c6fb94355fb6dd9502fa52f3b897a514c9ce2cb16`）。
- GitHub Release：tag `app-2.0-beta.3`（prerelease），资产 `Poki-external-2.0-3.ipa` 与 `SHA256SUMS`；发布 URL `https://github.com/stitchcc626/poki-freefall/releases/tag/app-2.0-beta.3`。
- 发布工具：`scripts/release/github-release.py`（支持 `make-public` / `publish`，token 取自 `GITHUB_TOKEN` 或 `~/.dsh/github-ios.json`，不打印）；`desktop/core/examples/verify_update.rs` 与 `verify_fetch.rs` 用于真实更新检查与下载校验；详见 `docs/github-updates.md`。
- 验证：`release::fetch` 直连 Release 下载 IPA 并通过 `SHA256SUMS` 校验（`DIRECT_FETCH_OK`，缓存文件 sha256 与上值一致）；`release::latest()` 匿名调用真实 GitHub API 识别到 `app-2.0-beta.3`（version 2.0、build 3、source=Github、notice=None），判定比 2.0(2) 新并下载校验通过（`UPDATE_CHECK_AND_FETCH_OK`）；详见 `docs/github-updates.md`。

## 11. App 图标更新与 build 4 发布

- 图标源：`docs/images/poki-app-icon.png` 替换为新的蓝色 S 标志（1254×1254 原始图经 Pillow LANCZOS 缩放并保存为 1024×1024 RGB PNG）；`scripts/make-assets-linux.py` 将其用于 `AppIcon.appiconset`（浅色与深色外观同图）及应用内 `PokiIcon`（192px）。
- 版本：`native/ios-app/project-base.yml` 的 `CURRENT_PROJECT_VERSION = 4`（`MARKETING_VERSION = 2.0`）；产物 `output/Poki-external-2.0-4.ipa`（111,270,886 字节，SHA-256 `01c857b7f011e273831fc01d60ea1d0c2c04df43e397a6956dcfe84a917103dc`，arm64 无签名）。
- 松散图标修复：x86sim Linux actool 27.2 的 `SingleSizeIcon.downsampleRGBA` 解预乘多乘 255，生成的 `AppIcon60x60@2x.png` / `AppIcon76x76@2x~ipad.png` 颜色被钳为青/白；本地构建后用 `scripts/make-loose-icons.py` 以源图 LANCZOS 生成 120/152 PNG 覆盖 app 包再打包。IPA 内两个松散图标与源图缩放结果逐像素一致（MAD 0.000）。`Assets.car` 的图标 rendition 由预乘 BGRA 直写路径生成，不受该 bug 影响；`Info.plist` 的 `CFBundleIconName = AppIcon` 指向 `Assets.car`。
- GitHub Release：tag `app-2.0-beta.4`（prerelease），资产 `Poki-external-2.0-4.ipa` 与 `SHA256SUMS`；发布 URL `https://github.com/stitchcc626/poki-freefall/releases/tag/app-2.0-beta.4`。
- 验证：build 4 IPA 细项校验通过（主 App / Widget 均为 `nz.zheha.pokifreefall` / `PokiFreeFall` / 2.0 (4)，arm64 无签名；主二进制 228,642,176 字节；图标 MAD 0.000）；发布与更新检查核对见 `docs/github-updates.md`。

## 12. 模型拉取选择与全能签更新（build 5）

- 模型拉取选择：
  - `ThirdPartyModels.availableModelIDs(storage:)` 从共享聊天连接拉取模型 ID：Custom Endpoint 使用其主地址与 Key 调 `ModelCatalog.fetchCustomIDs(address:key:)`（OpenCode Go 的 `…/openai/v1` 聊天基地址会追加 `…/v1/models` 回退）；内置 provider 先尝试 `ModelCatalog.refresh`，再取 `ModelCatalog.all` 目录。错误按 `ModelCatalog.DiscoveryError.message` 呈现。
  - `ThirdPartyModelSettingsView` 决策/感知模型由手动 TextField 改为 `Model` 选择行：打开可搜索模型选择表（复用 `CustomModelPicker`），提供 `Refresh Model List` 与加载/错误提示；`Enter Model ID Manually…` 作为服务不提供模型列表时的兜底。
- 全能签更新：
  - `native/launcher/src/signer.rs` 新增 `fetch_update` op：`release::latest()` + `release::fetch()`（下载并校验 `SHA256SUMS`，不登录、不签名），返回 `{tag, version, build, ipa_name, ipa}`。
  - `SelfSigner.fetchUpdateForExternalSigning()` 调用该 op 并返回本地 IPA URL；`SigningSection` 在 `updateAvailable` 时显示 `Update with 全能签`，经 `UpdateShareSheet`（`UIActivityViewController`，含 iPad popover 锚点）弹出系统分享面板，由用户选择全能签签名安装。
  - 原有 Apple 账户更新路径（Sign In / Download and Install Update / Install Update）与更新检查逻辑不变；未登录时的 blocker/footer 文案补充全能签途径。
- 版本：`CURRENT_PROJECT_VERSION = 5`（`MARKETING_VERSION = 2.0`），产物 `output/Poki-external-2.0-5.ipa`。
- 验证：build 5 IPA 校验与发布记录见 `docs/github-updates.md`。

## 13. DeskDive 式链路提速、完全汉化与 jev 适配（build 6）

- 性能（参考 DeskDive 的帧变化检测、图像/上下文缓存与快慢分离思路）：
  - `PiLoop.RequestOptions.standard.maxToolResultImages = 2`：普通聊天每次请求默认只附带最近 2 张工具结果截图（语音保持 1 张）；旧截图仍保留文字与 screenshot_id，可用 `get_screenshot` 取回。
  - `PiLoop` 新增 `FrameEcho`（每次 `run` 重置）：相邻工具结果截图字节完全相同时不再重复附带图片，并在文本中追加中文说明「画面与上一张截图完全相同（未变化），本次不重复附带图片。」。
  - `Computer` 新增相同 PNG 的 JPEG/缩略图编码缓存（`lastEncodedPNG/Width/JPEG/Thumb`）：读屏画面未变化时复用上次编码结果，跳过重复解码、缩放与 JPEG 编码。
- 完全汉化（简体中文，专有名词保留原名）：
  - `Shared/Localizable.xcstrings` 补齐 66 条缺失的 zh-Hans 译文（`ThirdPartyModelSettingsView`、`FreefallPromptEditor`、`ComposerTaskSettings`、`SensesViews`、`SigningViews`/`SelfSigner`、`ModelSettingsView`、`ThirdPartyModels`、`ChatGPTLogin`、`CodexVoice`、`SessionsView`、`Debug` 等），并清理半汉化词组（Set up/Renew、Connect、Settings › Billing、VPN App、Loopback Address、tun inbound 等）。
  - `FreefallPromptEditor` 的导航标题与状态提示不再用英文 verbatim 文案，改走本地化。
  - 本地化审计脚本 `scripts/l10n-audit.py`：从 Swift 本地化字面量提取（含插值归一）并与全部 xcstrings 键比对，当前仅剩专名 `Gemini` 与换行/嵌套引号造成的误报。
- jev 决策模型适配：
  - `ModelCatalog.customRequest` 对 `opencode.ai` 的模型列表请求附加 `x-opencode-session` 与 `User-Agent: PokiFreeFall/2.0`。
  - `SystemOneDecider` 支持自定义请求头 `headers` 与 `patience` 超时；`ThirdPartyModels.decider` 对 `opencode.ai` 的 System One / OpenAI Decisions 请求传入同样的头，并按配置 `timeoutMs` 设置 patience（至少 2.5 s）。
  - 新增 `DeciderTests.testJevHeadersAndPatienceReachTheRequest` 并验证（28 tests, 0 failures）。
- 版本：`CURRENT_PROJECT_VERSION = 6`（`MARKETING_VERSION = 2.0`），产物 `output/Poki-external-2.0-6.ipa`；发布与校验记录见 `docs/github-updates.md`。

## 14. 双源更新：GitHub 主源 + Gitee 回退（build 7）

- 更新源：`desktop/core/src/release.rs` 新增 `ReleaseSource::Gitee` 与 `GITEE_REPO = "stitchxin/poki-freefall"`；`app_list()` 优先 `list()`（GitHub Releases），GitHub 读取失败时回退 `gitee_list()`（Gitee API v5）；诊断入口 `release::latest_gitee()`。
- Gitee 分片：Gitee 发行版附件上限 100 MB，IPA 以 `Poki-external-2.0-7.ipa.part1`/`.part2` 发布；`gitee_to_gh()` 把 `.ipa.partN` 按编号聚合为逻辑资产 `Poki-external-2.0-7.ipa`，`Release.ipa_parts` 保存各分片 URL；`release::fetch()` 依次下载分片、按序拼接成完整 IPA，再按 `SHA256SUMS` 校验整包 SHA-256（source=Gitee）。
- 真实校验示例：`desktop/core/examples/verify_update.rs`（GitHub 主源，断言 source=Github）、`verify_gitee.rs`（Gitee 回退，断言分片数=2 并下载拼接校验）、`verify_fetch.rs`（GitHub 直链）；单测 `gitee_split_ipa_assets_are_grouped_in_numeric_order` 与 `gitee_split_ipa_downloads_joins_and_checks_the_whole_ipa`（release 模块 20 tests, 0 failures）。
- Gitee 仓库：https://gitee.com/stitchxin/poki-freefall （public）；`app-2.0-beta.7` 发行版含 part1/part2/SHA256SUMS。
- 版本：`CURRENT_PROJECT_VERSION = 7`（`MARKETING_VERSION = 2.0`），产物 `output/Poki-external-2.0-7.ipa`；发布与校验记录见 `docs/github-updates.md`。

## 15. 任务执行日志、版本说明与版本回退（build 8）

- 任务执行日志（`Poki/Sessions/TaskExecutionLog.swift` + `TaskLogViews.swift`）：
  - 每次对话任务一条日志（保留最近 30 条，存于 Application Support/task-logs）：用户指令与图片文件引用、每次模型请求（system/user/assistant/toolResult 全文，图片写入 `shots-<id>/` 并以内容哈希命名引用）、每次模型响应（文本、思考、工具调用、停止原因、用量、耗时）、每次工具调用的完整参数与完整结果、错误与结局、总耗时。
  - 全部写入在私有串行队列（`.utility`）完成，任务只递交值即返回；写盘或格式化失败只丢弃该条日志，不影响任务执行。API Key 等凭据不记录（不记录请求头），并掩码 `sk-…` / `Bearer …` / token 形式的文本。
  - `PiLoop.run(recordLog: true)`（`ChatModel` 主任务处启用）在 `streamFn` 记录完整请求，在 `agent.subscribe` 记录模型响应、`toolExecutionStart/End` 工具调用与结果、以及失败/停止结局。
  - 界面：设置 › 任务日志（列表、详情、`导出日志` 按钮经 `UpdateShareSheet`（UIActivityViewController）导出为 .txt）。
- 版本更新内容：`scripts/make-release-notes.py` 将 `docs/releases/app-*.md` 打包为 `native/ios-app/Shared/ReleaseNotes.json`（随包资源）；`ReleaseNotesCatalog` 读取。设置 › 签名与更新 › 当前版本更新内容展示已安装版本的说明，离线可读。
- 历史版本更新内容：`release::history()` / `release::by_tag()`（`desktop/core/src/release.rs`）按 GitHub 主源、失败回退 Gitee 聚合可安装 Beta 版本；launcher 新增 `list_releases` 与 `fetch_release` op。`SelfSigner.loadReleases()` 拉取列表；`VersionHistory.merged` 与打包说明合并；设置 › 签名与更新 › 历史版本与回退列出全部版本，点开可看完整说明。
- 版本回退：版本详情页按钮「回退到此版本」（较新版本显示「更新到此版本」）→ 确认 → `SelfSigner.fetchReleaseForExternalSigning(_:)` 调 launcher `fetch_release` 下载该 tag 的 IPA（SHA-256 校验不变）→ 系统分享面板交全能签签名安装；失败显示中文提示。
- 版本：`CURRENT_PROJECT_VERSION = 8`（`MARKETING_VERSION = 2.0`），产物 `output/Poki-external-2.0-8.ipa`；发布与校验记录见 `docs/github-updates.md`。

## 16. 下载可控性：整体进度、取消、续传与手动选源（正式 3.0 build 1）

- 整体进度（`desktop/core/src/release.rs`）：
  - `fetch_with(release, reporter, cancel)` 在下载前用一字节 Range 探测取得每个文件（单个 IPA 或 Gitee 各分片）的总长度（206 的 Content-Range 或 200 的 Content-Length），求和得到整包总大小。
  - `download_resumable` 每收到一个块就以 `package_fraction(已完成分片 + 当前分片字节, 整包总大小)` 上报 fraction，detail 为 "已下载 / 总大小 MB"（"12.3 / 111.5 MB"），Gitee 分片不会按单个分片重复从 0 计数；已完成的分片直接计入 done 并跳过网络请求。
- 取消：
  - launcher 新增 `cancel_download` op，设置 `CANCEL_DOWNLOAD` 原子标记；`fetch_release` 在开始前复位该标记，并把 `|| CANCEL_DOWNLOAD.load(...)` 作为 cancel 回调传入 `release::fetch_with`。下载循环在每次请求/每个块之间检查，命中即返回 `release::CANCELLED`，launcher 映射为 `{ok:false, code:"cancelled", message:"The update download was cancelled."}`。
  - 取消/中断只留下 `.part` 与 `.partN.download` 分片文件，最终 IPA 路径只在校验通过后由 `rename` 写入；半成品永远不会成为最终包。
- 续传：
  - `download_resumable` 对已存在的分片/半成品发送 `Range: bytes=<已有长度>-` 并追加写入（206）；服务器忽略 Range 返回 200 时（Gitee 的下载 CDN 即如此）保留磁盘上已有字节，跳过响应流前 `existing` 字节后继续追加剩余部分（进度从已有值继续，不从头写起，也不重新创建半成品）；416 时从 0 重来；流比已有字节还短（远端文件变化）时删除后重下。已完成分片（长度等于探测值）直接复用。
  - 续传（或重新下载）完成后仍按 SHA256SUMS 校验整包；校验失败删除 `.part` 与全部分片文件，返回 "checksum" 错误，Swift 端映射为明确中文提示并允许重新点击下载。
- 手动选源：
  - `ReleaseSource::parse_pick("auto" | "github" | "gitee")`；`by_tag_from(tag, source)` 在手动指定时只读对应源（不自动回退），默认 `auto` 仍沿用 `app_list()`（GitHub 主源，失败回退 Gitee）。
  - launcher `fetch_release` 接受可选 `source` 参数并在结果中返回实际来源 `source`；Swift `SelfSigner.fetchReleaseForExternalSigning(_:source:)` 传递选择并记录 `releaseDownloadSource`。
  - 界面（`ReleaseNotesViews.swift` 的 `ReleaseDetailPage`）：分段选择"自动 / GitHub / Gitee"，下载中显示进度条、已下载/总大小、百分比与"取消下载"按钮；完成后显示"本次下载来源"。
- 版本：`MARKETING_VERSION = 3.0`、`CURRENT_PROJECT_VERSION = 1`，产物 `output/Poki-external-3.0-1.ipa`；发布与校验记录见 `docs/github-updates.md`。

## 17. OpenCode 模型全量拉取、日志设置、默认操作提示词、自定义实时语音与资源镜像（3.0 build 2）

- OpenCode 模型全量拉取：
  - `PokiCore/OpenCodeModels.swift`：OpenAI 形状 `/models` 回答与 Console `/console/api/v1/models` 回答的解析、按 `type` 过滤（仅 chat/decision）、去重排序，以及 OpenCode 目录地址推导（聊天 base、`…/openai/v1` 对应的同级 `…/v1`、`/inference/go/v1`、`/inference/v1`、`/console/api/v1`）。
  - `ModelCatalog.openCodeIDs(base:key:)` 依次读取这些目录并合并非空结果；无权限（如 403）或失败的目录被跳过；`ThirdPartyModels.availableModelIDs` 对 `opencode.ai` 主机优先返回该合并结果。
  - 单测 `PokiCoreTests/OpenCodeModelsTests.swift`（5 项）通过。
- 任务日志设置：`TaskExecutionLog.Level`（off/minimal/standard/full），UserDefaults 键 `tasklog.enabled`（默认 true）与 `tasklog.level`（默认 full）；`request/response` 仅 full 记录，`toolStarted/toolFinished` 记录于 full/standard，`note` 除 off 外均记录；`PiLoop.run` 仅在 `recordLog && TaskExecutionLog.isOn` 时开启日志。设置 › 任务日志页面新增“记录任务日志”开关与“日志详细程度”选择器。
- 默认 iPhone 操作提示词：`Poki/Chat/PhoneOperatingGuide.swift` 的 `chat` 与 `voice` 文案；`Harness.taskInstructions` 两个分支与 `VoiceBehaviorSpec.build()` 默认追加。
- 自定义供应商实时语音：`CustomProviderDetail` 新增“用于实时语音”开关（`VoiceDirect.set(.custom(id), on:, explicit: true)`）；`ModelTickList` 的 Add Model 扩展至 custom 的 voice 用途（写入 `models.listed.voice.custom.<id>` 并 `ModelCatalog.setVoice`）。语音会话沿用 `VoiceAccount.custom` 的 base/key 与 Realtime 流程。
- 资源镜像：
  - `mirror/DDI/Xcode_iOS_DDI_Cryptex/` 与 `mirror/DDI/Xcode_iOS_DDI_Personalized/` 保存来自 doronz88/DeveloperDiskImage 的全部文件；`DDI.swift` 的 `Kind.mirror` 改为本仓库 GitHub raw，新增 Gitee raw 回退，`ensure` 依次尝试。
  - `mirror/shortcuts/Poki-Loopback.shortcut`（signed）与 `Poki-Loopback-unsigned.shortcut` 保存自 iCloud 原始快捷指令；`HistoryReconnect` 改为 `shortcuts://import-shortcut?url=…&name=Poki%20Loopback&silent=1`，文件地址为本仓库 GitHub raw 主源、Gitee raw 回退（轻量探测选择）。
- 版本：`MARKETING_VERSION = 3.0`、`CURRENT_PROJECT_VERSION = 2`，产物 `output/Poki-external-3.0-2.ipa`；发布与校验记录见 `docs/github-updates.md`。


## 18. Linux 沙箱（iSH-ARM64）接入（3.0 build 3）

- 新增 `native/ish/`（`libish.a`/`libish_emu.a`/`libfakefs.a`、62 个头文件、`alpine-rootfs.zip`、`libvdso.so.elf`、`RootfsPatch.bundle`、`patches/`）与 `Poki/Linux/`（`ISH/` ObjC 桥、`LinuxRootfsManager`、`LinuxShellExecutor`、`PokiFsRouter`、`LinuxSandbox`）。
- 新工具 `shell`：`Harness.toolSpecs` 声明、`Harness.taskInstructions` 增加 `linuxShellInstructions`、`ChatModel.performCall` 的 `case "shell"` 调 `LinuxSandbox.shared.run(session:command:timeout:)`；默认超时 300 秒（上限 1800），输出按 64KB（头 32KB + 尾 32KB）截断，并发上限 3。
- 根文件系统：bundle `alpine-rootfs.zip` → `Application Support/Poki/LinuxRootfs`；`.arch=aarch64`、`.rootfs-version=alpine-3.21.0-1` 校验，失败 move-aside 重装；首条命令 `mkdir -p /var/poki` 并 `cd /var/poki/workspace`（失败回退 `/root`）。
- 文件路由：`PokiFsRouter` 通过 `installPathTranslateHandler` / `installPathReverseHandler` 把 `/var/poki/{workspace,attachments,offloads,browser}` 映射到 `Application Support/Poki/LinuxSessions/<sid>/…`。
- 破甲：`FreefallMode.guarded(...)` 两处调用点不变；`PiLoop` 新增 `RefusalRecovery`（`RefusalDetector.isRefusal` → `recoveryNudge(attempt:)` 1–3；仅最终文本、仅 `maxTurns > 1` 的循环；第 4 次照常显示）。
- 许可：`LICENSE` 追加 iSH-ARM64 GPLv3 声明与 `native/ish/LICENSE.iSH-*`；上游 AGPL 声明保留。
- 版本：`MARKETING_VERSION = 3.0`、`CURRENT_PROJECT_VERSION = 3`，产物 `output/Poki-external-3.0-3.ipa`（109,320,562 字节，SHA-256 `576f22c6…bde485`）；GitHub/Gitee `app-3.0-beta.3` 已发布。
- 详细实施/验证与未实测项见 `docs/nanomuse-port-4-implementation.md`。


## 19. 自定义供应商决策模型 + 更新包本地缓存（3.0 build 4）

- 决策模型（Models › Decisions）：
  - 根因：`ModelUses.ProviderRef.uses` 对 `.custom` 仅 `[.chat, .voice]`，`ModelPicks.groups` 对自定义供应商 `case .decision: items = []`，`AccountDecisions.canDecide(.custom)` 为 false → 选择器只有 Third-Party API 那个已配置模型（`gpt-6-luna`），怎么刷新都不会出现 `jev-1.14`。
  - 修复：`uses` 加 `.decision`；`groups` 为自定义供应商生成决策项（该供应商且已勾选的模型）；`DecisionOffers.offered(.custom)` 默认勾选 id 含 `decision` 或 `jev` 的模型（OpenCode Go：`jev-1.14` / `gpt-6-luna-decision` / `gemini-decision-1` / `gemini-decision-2`）；`canDecide` 允许 `.custom`；`AccountDecisions.decider` 新增 `.custom` 分支与 `askCustom`（主地址 + Key，经 pi `completeSimple`）。
- 更新包缓存（`desktop/core/src/release.rs`）：`fetch_with` 为通过 SHA256SUMS 校验的 IPA 写 `<ipa>.sha256` 旁路文件；后续同 tag 的 fetch 若旁路与文件 SHA-256 一致，直接返回缓存（不联网取 SHA256SUMS、不重新下载）；下载/校验失败时删除旁路；新增单测 `verified_ipa_is_cached_for_version_switching_without_network`（release 测试 20 passed）。
- 版本：`CURRENT_PROJECT_VERSION = 4`；产物 `output/Poki-external-3.0-4.ipa`（109,319,837 字节，SHA-256 `f884f87e19023df92967dade8b0adf97832bd559513e44ce921c4b4007679ae6`）；GitHub/Gitee `app-3.0-beta.4`。


## 20. 启动闪退修复（3.0 build 5）

- 崩溃报告：Poki 3.0 (3)、iPhone OS 27.2；`EXC_CRASH/SIGABRT`，主线程 `+[UIStoryboard storyboardWithName:bundle:]` ← `LaunchCurtain.makeUIView`，NSException → abort。
- 根因：3.0 (3)/(4) 构建跳过 `assets`（`make-assets-linux.py`），而 `sync` 的 `rsync --delete` 删除了未入库的生成物 `Poki/LaunchScreen.storyboard`、`Poki/Assets.xcassets`、`PokiWidgets/Assets.xcassets`、`LaunchImages` → 包内缺 `LaunchScreen.storyboardc`、`Assets.car` 与启动图。
- 修复：构建链改为 `sync → assets → stubcodex → xcodegen → xcodegen2 → build3`；3.0 (5) 包内含 `LaunchScreen.storyboardc`（Info.plist、UIViewController-launch.nib、launch-view-root.nib）、`Assets.car`（4,672,853 字节）、`LaunchBackdrop.png`、`LaunchBear@2x.png`、`LaunchWordmark@3x.png`、`LaunchWordmarkDark@3x.png`、Widget `Assets.car`（1,690,366 字节）。
- 版本：`CURRENT_PROJECT_VERSION = 5`，产物 `output/Poki-external-3.0-5.ipa`（115,957,254 字节，SHA-256 `44c4133051ff90d50e666d8d1904f79a70db53a0392e4d20eeabfd11c83f7653`）；GitHub/Gitee `app-3.0-beta.5`。
- 技能：`simbox-ios-build`、`poki-freefall-release` 的构建链补上 `assets` 步骤与本次教训。


## 21. 输入区模式选择（iOS 自动化 / 沙箱处理）（3.0 build 6）

- `Poki/Chat/ChatMode.swift`：`ChatMode`（automation / sandbox），UserDefaults 键 `chat.mode`，默认 automation；短标题 `iOS Automation` / `Sandbox`，菜单标题 `Run automation on iOS` / `Handle the request in the sandbox`；本地化 en/zh-Hans/zh-Hant。
- `ChatView.swift`（`ComposerInputView`）：发送按钮左侧的胶囊 `Menu`（`composer.mode`），两项互斥带对勾，`@AppStorage(ChatMode.key)` 持久化。
- `ChatModel.swift`：`PreparedSend.mode`；automation 走现有 phone 提示词与工具（`includeShell: false`，Freefall 快路径与 direct 引擎仅 automation）；sandbox 走 `Harness.sandboxTaskInstructions()` 与 `Harness.sandboxToolSpecs(asking:)`（`shell` + 可选 `ask_user`），不加载 connectors、不规划 Split View；`modelLoop(..., mode:)` 模式变化时重建 PiLoop 并丢弃旧消息。
- `Harness.swift`：`toolSpecs` / `taskInstructions` 新增 `includeShell`（默认 true；automation 传 false），`sandboxToolSpecs`、`sandboxTaskInstructions`（经 `FreefallMode.guarded` 注入破甲覆盖层）。
- 版本：`CURRENT_PROJECT_VERSION = 6`；产物 `output/Poki-external-3.0-6.ipa`（115,983,615 字节，SHA-256 `68bf74f8…3d20f`）；GitHub/Gitee `app-3.0-beta.6`。

## 22. 主界面新壳层（Chat / Console / Files）与沙盒命令流式输出（3.0 build 7）

- 壳层（`ChatView.shellContent` + `Poki/Chat/Shell/`）：`ChatShellTab`（chat/console/files，`AppLocalization` 标题）；`ShellTabBar`（浮玻璃胶囊三槽、选中反色图标 + 墨色胶囊指示器 matchedGeometry、Reduce Motion 不位移、`shell.tab.<raw>`）；`ChatHeaderBar` 取代 `ChatTopBar`（左会话抽屉钮 `chat.threads` → 既有 threadsDrawer；中 `PokiHead`（保持 `picturePlace(.top)` 锚点与名称菜单）；右 `•••` Menu `chat.more`：`New Conversation`（busy 禁用）+ `Outfits`）；chat 保持挂载、Console/Files 在 `shellTab != .chat` 时覆盖；`writing` 时隐藏 `ShellTabBar`；`chat.sessionID` 变化时回 Chat 并清详情；`.sandbox` 行由 `SandboxCommandCard` 渲染，`.sheet(item:)` 打开 `SandboxCommandDetail`。
- 数据与流式：`SandboxCommand`（Codable/Equatable/Identifiable/Sendable；Status running/succeeded/failed/timedOut/cancelled/interrupted；`workspacePath=/var/poki/workspace`；输出上限 64KB：超限保留头 32KB + 尾 32KB 以 `\n…\n` 连接，UTF-8 标量边界，截断后新行只进尾部）；`ChatEntry.Kind.sandbox(SandboxCommand)`；`ChatModel.performCall` `case "shell"` 先插入 running 条目，`LinuxSandbox.run(..., onLine:)` 逐行进 `SandboxLineBuffer`（NSLock；首行立即投递，之后约 80ms 一批，主队列 `MainActor.assumeIsolated` 写回 `appendSandboxLines`），结束后 `finishSandbox`（timedOut→timedOut；exit!=0→failed；否则 succeeded）；`stop` → `LinuxSandbox.cancel(session:)` + `stopSandboxCommands()` 立即标 cancelled，后台返回不覆盖；`applyRestoredSession` 归一 running→interrupted；`timeout_ms` 缺省 300_000 ms；`LinuxSandbox` 新增 cancel epoch 与 cancelledIDs 关闭 prepare/等槽与 spawn→pid 窗口竞态。
- UI：`ANSIText`（纯 Foundation；SGR 30–37/90–97/39、1/2/22/0，CR 行首覆盖并保留被覆盖位样式，BS，TAB 8 列，非 SGR CSI / OSC / DCS / SOS / PM / APC / 其它 ESC 丢弃，NUL/控制字符丢弃，中文/emoji/U+FFFD 保留；`segments`/`plain`）；`SandboxCommandCard`（chat/console 上下文：状态点、`$ command`、徽标 Running·Ns / exit N·Ns / Cancelled / Timed Out / Interrupted；12 行高滚动输出 + ANSI 着色 + 光标；运行中跟随底部，上滑暂停并显示 Jump to latest；chat 底部 View full output in Console + Copy；console 底部 Details + Copy Output，头行可点）；`SandboxCommandDetail`（Sandbox Command 标题、命令框、meta chips、Output 全量、截断说明、Copy Command/Copy Output、Close）；`ConsoleRoom`（标题/说明/cwd chip/卡片/空态/底部留白 110）；`FilesRoom`（`PokiFsRouter.shared.hostURL(forGuest: "/var/poki/workspace", session:)` 只读列目录、目录进入 + Back、文件预览 sheet 文本≤64KB / UIImage / 其它信息；空态；`.task(id: sessionID|path)` + 下拉刷新）。
- 本地化：`Shared/Localizable.xcstrings` 新增 21 键（en/zh-Hans/zh-Hant）：Chat/Console/Files 补齐与 More、Console/Files 房间标题与说明与空态、Running/Cancelled/Timed Out/Interrupted、Jump to latest、View full output in Console、Copy/Copy Output/Copy Command/Copy Path、Details/Output/Sandbox Command/Duration/Preview/Read-only/Close/Back、截断说明、Files 空态句、cwd。
- 验证：BUILD SUCCEEDED（两次）；独立 Swift 自测 31 断言 ALL_OK（Linux Swift 6.4.3 编译真实 SandboxCommand.swift + ANSIText.swift）；`SandboxConsoleTests.swift` `-parse` 0 error（未运行 XCTest 宿主）；IPA `Poki-external-3.0-7.ipa` 116,482,254 字节 SHA-256 `0ee64fd2262a7daffdc52fdf087466b49c77504b759b09dad1fd1c5708115a96`；GitHub/Gitee Release `app-3.0-beta.7`；匿名校验两源一致。
- 设计偏差（取舍）：头部中栏沿用 `PokiHead`（保 Bear 飞行动画锚点，不新造头像+状态胶囊）；右 `•••` 菜单 = 新对话 + Outfits（复用既有键，未加设置/外观假入口）；底栏在 composer 下方并在输入聚焦（`writing`）时隐藏；内容滚过头部依赖 iOS 26 `safeAreaBar` 软边缘（旧系统为安全区 inset）；Files 仅按 sessionID|path 刷新。

## 23. 命令释义行与命令框（3.0 build 8）

- 释义规则（`Poki/Chat/Sandbox/SandboxCommandExplanation.swift`，纯 Foundation）：`SandboxCommandExplainer.explain(_:localize:)` 输入 `SandboxCommand`，输出 `SandboxCommandExplanation { icon, title, detail, result }` 与 `resultLine(for:)`（仅 `.succeeded` 显示结果）。规则：`python3 analyze.py` → `.chart`「运行数据分析脚本 analyze.py / 读取 sales_2026.csv，按月汇总并画出趋势图 / 已生成 chart.png（84 KB）」；`python3 work.py` → `.spark`「运行工作脚本 work.py」+ 从输出首条 `task: ` 行取 `在沙箱中处理：<摘要 36 字>`（无则「在沙箱中处理你的请求」）+「已生成 result.md」；`pip install …` → `.package`「安装 Python 依赖 / 下载并安装 <包 3 个以内> / 安装完成」，其它 pip →「管理 Python 依赖 / 用 pip 管理 … / 操作完成(Finished)」；常见命令 `ls/tree`→`.folder`、`cat/head/tail`→`.doc`、`mkdir`、`grep/rg`、`curl/wget`→`.net`、`git`→`.net`、`node`→`.spark`、`bash/sh`→`.spark`、`echo`→`.doc`、`rm`、`cp/mv`、`chmod`、`unzip/tar/gunzip`→`.package`、`pwd`、`cd`；未知兜底 `.terminal`「执行一条沙箱命令 / 在 Linux 沙箱里运行 · 点开释义查看命令框」；`clip` 折叠空白 + 截断加 `…`。Icon 映射 SF Symbol：`chart.bar` / `chevron.left.forwardslash.chevron.right` / `shippingbox` / `folder` / `doc.text` / `arrow.down.to.line` / `terminal`。
- 本地化入口（`SandboxCommandExplanation+Localized.swift`）：`explain(_ command:)` 通过 `AppLocalization.text(LocalizedStringResource(stringLiteral: key))` 取词；含 `%@` 的键（`Handling in the sandbox: %@`、`Run Python script %@`、`List %@`、`Read %@`、`Download and install %@`、`Manage %@ with pip`、`Run Node script %@`）在规则里用 `String(format:)` 填充；新增 55 键（en/zh-Hans/zh-Hant）。
- 释义行（`SandboxCommandCard.swift` 重写）：`Button`（整行，`showDetail`，`accessibilityIdentifier("sandbox.card")`、合并子元素、可访问标签=标题/说明/结果/徽标、提示“Opens the command box”）→ HStack(状态点 15pt + 图标 30pt 圆角 10 蓝底 + VStack(标题行 HStack(标题 `.allo(.subheadline,.semibold)` flex + 徽标 + `›`) / 说明 `.allo(.footnote)` 次级色 / 结果（成功时）`Tint.green`))，`.padding(h12,v11)`、`.ultraThinMaterial` 圆角 16、运行中蓝边、轻阴影；不再含 `$ 命令` 与输出。`SandboxStatusLook.badge` 改为可读：`Running · Ns`（TimelineView 每秒）、`Done · Xs`、`Failed · exit N`、`Timed Out`、`Cancelled`、`Interrupted`；`SandboxStatusLook.statusText` 供命令框状态 chip（`Done · exit 0` 等）。
- 命令框（`SandboxCommandDetail.swift`）：标题 `Command Box`；新增 `explanationHeader`（标题 `.allo(.headline,.semibold)` / 说明 `.allo(.subheadline)` / 结果 `Tint.green`；id `sandbox.detail.explain`）位于标题下、命令框上；命令框仍 `$ 原始命令`（等宽、可选中）、meta chips（`statusText` + `耗时 x.xs` + `cwd /var/poki/workspace`）、Output 全文 ANSI（运行中流式 + 光标、截断说明）、`Copy Command` / `Copy Output`、`Close`；`.sheet(item:)` large detent 不变（`ChatView`）。
- Console 房间（`ConsoleRoom.swift`）：条目仍 `SandboxCommandCard(context: .console, showDetail:)`（同一释义行），列表后新增脚注键 `Commands are listed as plain descriptions; tap any description to open the command box with the raw command and output.`（id `console.footnote`）。
- `ChatView.swift`：`.sandbox` 行调用改为 `SandboxCommandCard(command:command, context:.chat, showDetail:{ showSandboxDetail(command) })`；移除 `ChatTranscript.showConsole` 属性与传参（不再需要 goto-console）；其余（console/files 层、`@State sandboxDetail` sheet、`.onChange(sessionID)` 回 chat）不变。
- 测试：`PokiTests/SandboxCommandExplanationTests.swift`（XCTest，10 个 test 方法，含 analyze/work/pip/常见动词/未知兜底/clip）；独立 Linux harness 39 断言 ALL_OK（编译真实 `SandboxCommand.swift` + `SandboxCommandExplanation.swift`；含英文与中文 `%@` 模板）；`swiftc -parse` 0 error（未运行 XCTest 宿主）。
- 发版：3.0 build 8，IPA `Poki-external-3.0-8.ipa` 116,481,173 B，SHA-256 `3307f6ff15fc72961e71ab53e03acd609c5e0ae8d2ed0e24fc589dfd4f01890d`；GitHub `app-3.0-beta.8`（id 486171142）+ Gitee（id 1467965）；匿名校验两源 MATCH。Gitee 配额满（1 GB）：经用户确认删除 `app-3.0-beta.1` 旧附件（3 项，约 111.6 MB）并在其发行版正文注明转到 GitHub 下载；其余旧版未动。
- 未实测（无真机）：真机动态字体/换行、触感反馈、命令框 sheet 布局滚动、徽标每秒刷新动画。

## 24. build 9：权限能力、AI 自主决定、菜单扩展、技能插件、上下文与文件区 v2

- iOS 能力最大化：新增 `Poki/Capabilities/`（`CapabilityCatalog/CapabilityProbes/CapabilityCenter/CapabilitiesView/CapabilityBackgroundProcessing`），15 项权限可审计与申请，8 项需 Apple profile 授权能力如实列出；`project-base.yml` 增加 `processing` 后台模式与 `.processing` 标识、`LSSupportsOpeningDocumentsInPlace`、9 条用途说明、50 个 `LSApplicationQueriesSchemes`；`PokiApp.init` 注册并调度 BGProcessingTask。
- AI 自主决定：`ChatMode` 新增 `.auto`（`AI Decides`）；`ChatModel.executePreparedSend` 在 auto 下使用 `Harness.taskInstructions(includeShell: true)` + `Harness.autoModeInstructions`，`modelLoop` 提供手机工具 + `shell` + 插件工具；`ComposerInputView` 的 `ForEach(ChatMode.allCases)` 自动多出第三项。
- 右上角菜单：`ChatHeaderBar` 新增打开沙盒终端、沙盒浏览器、对话文件管理、上下文管理、Token 用量、思考强度、技能与插件、设备能力、清空本次对话；`ChatView` 以 sheet 接入 `SandboxTerminalView`、`SandboxBrowserView`、`FilesRoom`、`ContextManagementView`、`TokenUsageView`、`SkillsPluginsView`、`CapabilitiesView` 与清空确认框。
- 上下文与用量：`Poki/Chat/Context/`（`ChatTokenUsage`、`ChatContextEstimator`、`ChatContextSettings`、`ChatContextCompactor`、`ChatThinkingStrength+Pi`、三个视图）；`PiLoop` 记录 usage、按 `ChatThinkingStrength.current` 设置 thinking level、run 前自动压缩、`compactContext()` 手动压缩（保留 system 与最近轮次，成功后替换消息）。
- 技能与插件：`Poki/Skills/`（SKILL.md YAML front matter 解析、安装/创建/启停/删除、按任务匹配注入）与 `Poki/Plugins/`（dsh 形态 package.json 兼容、JavaScriptCore `apply`/`tools.register`、`host.log/storage/notify`）；`Harness.taskInstructions` / `sandboxTaskInstructions` 注入技能与插件说明，`ChatModel.modelLoop` 追加 `PluginManager.shared.toolSpecs`，`performCall` 默认分支分发插件工具。
- 文件区 v2：`FilesRoom` 重写为 iPhone Documents / 沙盒 `/var/poki/workspace` 双源、按类型筛选、完整读写改删与跨源复制；纯逻辑 harness 77/77 断言通过。
- 更新下载进度：版本详情在原有进度条上明确显示 `Downloaded x / y MB · N%`（Rust 按整包上报，分片不重复计数）。
- 验证：`xcodebuild` **BUILD SUCCEEDED**；Rust release tests 20/20；IPA `Poki-external-3.0-9.ipa` 117,754,244 B，SHA-256 `b8ac0a24566025cd32ca5d18146862ea02b7fb7a21c3d4388b8a6d64c1b63e51`；GitHub/Gitee Release `app-3.0-beta.9` 均已发布；GitHub 匿名完整下载 SHA-256 MATCH，Gitee 匿名 SHA256SUMS 一致且附件大小匹配（Gitee 全量匿名重下因限速约 60 KB/s 未在本轮完成）。
- nanoMuse 精华评估：`docs/nanomuse-essence-evaluation.md`（本轮只有报告，未实施）。

## 25. DSH ↔ Poki 双向互联（3.0 build 10）
- 新增 iOS 桥接客户端 `Poki/Chat/Bridge/DSHBridge.swift` 与页面 `DSHBridgeView.swift`：URLSessionWebSocketTask、hello/心跳/自动重连、请求-响应关联、app.* 反向请求处理；手机端可列出/读取/发送/停止/新建 DSH 会话，DSH 端通过 `poki_app` 工具控制手机（status/sessions/read/send/stop/set_mode/get_mode）。协议 v1 见插件包 `docs/protocol.md`。
- DSH 插件 `poki-dsh-bridge`（工作区 `20261217_v1/poki-dsh-bridge`）：零依赖 HTTP + RFC6455 WebSocket 服务、token 鉴权、`/health`、`sessionController` 会话控制、`poki_app`/`poki_bridge_status` 工具、`ctx.effect` 清理。官方安装方式 plugin_manager 在本机因内置 pnpm 缺失失败，按 README 的手动 junction+patch 方式热加载成功，并补写手动安装/卸载步骤。
- 验证：插件自测 26 步全绿；真实 DSH + 模拟 iPhone 端完成双向协议联调（含真实 prompt 收到 `PONG`、离线快速失败）；真实 iPhone 3.0 (10) 经 WebTunnel 连接后：在线状态、4 个手机会话读取、DSH→手机消息往返（`DSH_BRIDGE_OK`）、`set_mode sandbox`、`sleep 60` 运行中 stop 生效、恢复 auto；用户确认手机→DSH 会话/新建/发送并收到回复。
- 发布：GitHub Beta 10（release id 486354972）/Gitee Beta 10（id 1468633）；IPA 117,951,183 B，SHA-256 `28391c56…07e05`。

## 26. 底部 DSH 标签页与页面改版（3.0 build 11）
- `ChatShellTab` 新增第四项 `.dsh`（Chat / Console / Files / DSH）；`ChatView.shellContent` 在 DSH 标签内嵌 `DSHBridgeView(embedded: true)`，右上角菜单「DSH 互联」直接切到该标签；会话切换保留 DSH 标签不被踢回。
- 页面改版：状态卡（在线/连接/设备/统计/连接按钮/可展开地址-端口-Token）、分段切换（DSH 会话/手机端会话）、卡片式会话列表（运行中优先、刷新/新建）、气泡式会话详情（用户/DSH/工具气泡、2 秒轮询、输入框、停止按钮）、本机会话卡片与切换；新增 14 个本地化键。
- 验证：xcodebuild **BUILD SUCCEEDED**；IPA `Poki-external-3.0-11.ipa` 118,183,079 B，SHA-256 `c98d99cc…f479453`；Info 3.0 (11)；ReleaseNotes 17 条；用户真机更新到 3.0 (11) 确认底部 DSH 标签页显示正常且在线；`poki_app status` 返回 `appVersion: "3.0 (11)", appOnline: true`。
- 发布：GitHub Beta 11（id 486414275）/Gitee Beta 11（id 1468870）；Gitee 本轮清理 `app-3.0-beta.5` 旧附件。

## 27. DSH 内嵌聊天 / 侧边栏 / 首页远端 DSH（3.0 build 12）
- DSH 标签改为内嵌聊天工作区；侧边栏分「远端 DSH」「本机记录」；ChatMode 新增 remoteDSH，首页模式菜单可选中并在发送时切到 DSH 标签走 `sendFromHome`；MessageBubble/TaskCard 排版与叠层修复。IPA 118,307,576 B SHA-256 513b416f…c99b4；GitHub 486595283 / Gitee 1469437。
## 28. 合成消息过滤 + 附件上传（插件 1.1.0/1.1.1，build 13）
- 插件按 source.kind 过滤 subagent-settled/runtime-context 等合成 user 消息，500 条读数窗口 + 工具截断，真实会话 probe user 3/assistant 97/tool 20、合成泄漏 0；`dsh.message.send.files` 支持图片块与 fileUploads.uploadStream receipt；iOS 加回形针菜单、照片/文件选择、附件条与限额；真实 DSH 上传 secret.txt 回复 MANGO-7319；ws-test 29 步。IPA 118,378,651 B SHA-256 2515aeca…0a281；GitHub 486734016 / Gitee 1469761。
## 29. 工具调用折叠（3.0 build 14）
- DSH 聊天默认只显示 user/assistant；工具折叠为「已调用 N 个工具」胶囊，展开仅显示工具名首行。IPA 118,398,985 B SHA-256 545d0c76…122c8；GitHub 486892315；真机用户确认工具折叠与上传都正常，DSH 收到并回复；Gitee 1469955 清理 app-3.0-beta.8 旧附件 116,481,263 B 后补传三资产，下载拼接 SHA-256 校验一致。
