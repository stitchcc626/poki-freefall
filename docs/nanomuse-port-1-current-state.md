# nanoMuse → Poki 能力迁移 · ① 现状调研（Batch 0）

> 交付日期：2026-12-17。范围：只读调研 + 本地克隆，未改任何构建产物。
> 本地源码副本：
> - nanoMuse：`D:\workspaces\deepseekworkspace\20261216_v4\nanoMuse`（`main` @ `85b5b789224bc308ec37446fdecffdcc2afab07e`，2026-12-12）
> - OpenMinis/ish-arm64：`D:\workspaces\deepseekworkspace\20261216_v4\ish-arm64`（先浅克隆 `feature-arm64@d0330953`，后切到 nanoMuse 子模块 pin `3f6384c70eefd1a370f121d3492a5f21f7767df9`，2026-08-23；`build_ish.sh`/`ISH_INTEGRATION.md` 注释里写的是 feature-arm64 分支）
> - 本项目 Poki：`D:\workspaces\deepseekworkspace\20261216_v1\upstream\poki`（`main` @ `a2d85b6`，版本 3.0 build 2）

> 说明：nanoMuse 的 iSH 是 git 子模块（`.gitmodules` 指向 `https://github.com/OpenMinis/ish-arm64.git`），浅克隆后 `android/deps/ish` 为空，已单独克隆该仓库；**实际构建以 nanoMuse 的 gitlink pin `3f6384c7` 为准**（`git ls-tree HEAD android/deps/ish`），本地分支 `nanomuse-pin`。

## 1. Poki 架构总览

- **形态**：iPhone 单 App，运行时全部在手机上（`docs/ios-core.md` 第 1 行：“Poki runs entirely on the iPhone. Nothing at runtime depends on a server of ours.”）。
- **外部链路**：MCP client ──HTTPS──▶ Cloudflare Worker relay（用户自己部署，不存数据）──WebSocket（手机拨出）──▶ Poki app。
- **App 内分层**（`docs/ios-core.md` 的表 + `native/ios-app` 工程）：
  - `PokiCore`（Swift 包）：MCP server、`look` / `do`、审批、`screen_history`、`skills` 等工具；HTTP 访问 runner。
  - `PokiLauncher`（Rust 静态库，`native/launcher`）：runner 启动与保活、签名/更新/下载（`docs/HANDOFF-standalone.md`）。
  - app shell（SwiftUI，`native/ios-app/Poki`）：setup、会话/聊天、语音、Live Activity、审批、设置、Debug 探针。
  - `PiLoop` / `Harness`（`Poki/Chat/PiLoop.swift`、`Poki/Chat/Harness/Harness.swift`）：聊天 agent 循环与任务提示词（基于 PiSwift）。
  - `FreefallKit`（本地 Swift 包）：命令流解析、逐行流水线、快慢分流、帧门控、**破甲**（`UnrestrictedPolicy.swift`）。
  - `PokiLoopback`：loopback 支持（`native/ios/PokiLoopback`）。
  - 语音：WebRTC（stasel/WebRTC 155.0.0）、实时语音、codex-voice（Rust 静态库，本机 IPA 用桩库降级，见 `docs/freefall-poki.md` §6.1）。
- **端内自动化**：`Poki/Native/InProcess.m` 在 Poki 自己的进程里开启 XCTest 自动化会话（`Poki/Runtime/InProcessWDA.swift` 提供给 PokiCore 的 WDA HTTP）；iOS 27 起默认走“Native services”（配对 accessibility / screenshot / HID 服务）；旧 Runner 路径保留（`native/ios-app/README.md`）。
- **桌面/周边**：`desktop/`（Rust workspace：core、cli、app、mac、bridge）、`src/*.mjs`（Node MCP 工具，package.json 的 `poki-mcp`）、`deploy/cf-relay`。
- **版本**：`native/ios-app/project-base.yml` 中 `MARKETING_VERSION: "3.0"`、`CURRENT_PROJECT_VERSION: "2"`（最新 IPA `Poki-external-3.0-2.ipa` 尺寸 111,604,789 字节，Build 说明见 `docs/releases/`）。`native/ios-app/VERSION` 写 `2.0`，落后于 project-base.yml。

## 2. 最低 iOS 版本

| 层 | 声明 | 出处 |
| --- | --- | --- |
| App 目标（Poki / PokiWidgets / Tests / UITests） | **iOS 18.0** | `native/ios-app/project-base.yml` → `options.deploymentTarget.iOS: "18.0"` |
| `PokiCore` | iOS 17 / macOS 14 | `native/ios/PokiCore/Package.swift` |
| `FreefallKit` | iOS 17 / macOS 14 | `native/ios/FreefallKit/Package.swift` |
| 文档口径 | “Minimum iOS 18.0. iOS 17.6 is blocked only by PiSwift.” | `docs/HANDOFF-standalone.md` |
| nanoMuse 的 iSH 构建（对照） | `IOS_DEPLOYMENT_TARGET=14.0` | `nanoMuse/android/deps/build_ish.sh`、`build_lame.sh` |

## 3. 已使用的系统能力（含证据）

| 能力 | 现状 / 配置 | 证据 |
| --- | --- | --- |
| App 扩展 | `PokiWidgets`（主 App `dependencies: - target: PokiWidgets`，独立 Info.plist / entitlements；共享 App Group，用于 Live Activity / 小组件）。主工程内未见其它扩展；`PokiTunnel` 目录与 `project.yml`/`project-external.yml` 中 `PokiTunnel` 目标另列。 | `native/ios-app/project-base.yml`；`native/ios-app/Shared/PokiActivityAttributes.swift:176-179` |
| 后台模式 | `UIBackgroundModes: [location, audio, fetch, screen-capture]`；`BGTaskSchedulerPermittedIdentifiers: ["$(POKI_BUNDLE_ID).refresh"]`；注释说明：位置（蓝色定位胶囊）与静音音频用于保持 relay/launcher 常驻，App 不读取/不发送位置。 | `native/ios-app/project-base.yml`（Poki target → info.properties） |
| 后台任务 API | `UIApplication.shared.beginBackgroundTask(...)` 多处（AppModel、ChatModel、Debug 探针）；`BackgroundRefresh` 注册与调度（`PokiApp.swift:67`、`:457`）。 | `native/ios-app/Poki/App/AppModel.swift:49`、`Poki/App/PokiApp.swift` |
| App Group | `group.nz.zheha.pokifreefall`；App 与 PokiWidgets 的 entitlements 各一条 `com.apple.security.application-groups`；`UserDefaults(suiteName:)` 用于 Live Activity 共享；Info.plist `PokiAppGroup`。 | `project-base.yml`（`POKI_APP_GROUP`、`entitlements.properties`）、`Shared/PokiActivityAttributes.swift:176-179` |
| Keychain | 设置镜像 `SettingsVault`；pairing/setup 状态 `SetupState`；ChatGPT 登录；relay 身份 Ed25519 私钥 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`（`docs/ios-core.md`）。 | `Poki/App/SettingsVault.swift`、`Poki/App/SetupState.swift`、`Poki/Chat/ChatGPTLogin.swift`、`docs/ios-core.md` |
| Live Activities | `NSSupportsLiveActivities`、`NSSupportsLiveActivitiesFrequentUpdates`；`PokiActivityAttributes.swift`、`ActivityController.swift`、`ApprovalNotice.swift`。 | `project-base.yml` info.properties；`native/ios-app/Shared/` |
| 文件共享 / 文档类型 | `UIFileSharingEnabled: true`（Documents 对 Files 可见）；`CFBundleDocumentTypes` pairing 文件；`UTImportedTypeDeclarations` 的 `nz.zheha.poki.pairing`（`.mobiledevicepairing`）。 | `project-base.yml` |
| URL Scheme | `poki`（`CFBundleURLSchemes: [poki]`）。 | `project-base.yml` |
| 本地网络 / Bonjour | `NSLocalNetworkUsageDescription`；`NSBonjourServices`：`_remotepairing-pairable-host._tcp`、`_remotepairing-manual-pairing._tcp`、`_remotepairing._tcp`、`_poki._tcp`、`_poki-cli._tcp`；ATS 允许本地网络、`100.64.0.0/10`、`ts.net`。 | `project-base.yml` |
| 权限用途声明 | 定位（后台保活，不读取）、Face ID（Screen History 解锁）、相册（读写/添加）、相机（拍照/扫码）、麦克风（语音）、语音识别、屏幕捕获（音频）。 | `project-base.yml` |
| 内存相关 entitlement | **无**：App 与 Widgets 的 entitlements 只有 App Group 一项，没有 `com.apple.developer.kernel.increased-memory-limit`。 | `project-base.yml` → `entitlements` |
| 其它链接项 | 系统框架 `Security`、`SystemConfiguration`（`OTHER_LDFLAGS`）；`import SQLite3`（`Poki/History/HistoryStore.swift`）；XCTest 相关库从挂载的 DDI 动态加载（`LD_RUNPATH_SEARCH_PATHS` 含 `/System/Developer/usr/lib` 等）。 | `project-base.yml` settings；`HistoryStore.swift` |

## 4. 依赖管理方式

- **工程生成**：XcodeGen（`native/ios-app/project-base.yml`、`project-external.yml`、`project.yml` → `.xcodeproj`）。本机 WSL 用源码构建的 xcodegen 2.49.1（`docs/freefall-poki.md` §6.1）。
- **SPM 包**（`project-base.yml` → `packages`）：
  - `WebRTC`：`https://github.com/stasel/WebRTC.git` `exactVersion: 155.0.0`
  - `PiSwift`：`https://github.com/xibbon/PiSwift.git` `revision: 13f157d78ec2eb1ed95d5623518ec92f8aaf7ef0`（v1.6.0）→ 产品 `PiSwiftAgent` / `PiSwiftAI` / `PiSwiftMCP`
  - `MLXSwiftLM`：`https://github.com/ml-explore/mlx-swift-lm.git` `minorVersion: 3.32.3` → `MLXLLM`、`MLXLMCommon`
  - `SwiftTransformers`：`https://github.com/huggingface/swift-transformers.git` `from: 1.3.0` → `Tokenizers`
  - 本地包：`PokiCore`（`../ios/PokiCore`）、`FreefallKit`（`../ios/FreefallKit`）
- **Rust 静态库**：`native/launcher` → `libpoki_launcher.a`、`native/codex-voice` → `libpoki_codex_voice.a`；`preBuildScripts: Build Codex Voice` 调 `../codex-voice/build.sh build "$POKI_CODEX_RUST_TARGET"`；`OTHER_LDFLAGS: [-lpoki_launcher, -lpoki_codex_voice, -lc++, -framework, Security, -framework, SystemConfiguration]`；`LIBRARY_SEARCH_PATHS` 指向对应 `target/<triple>/release`。
- **Node / 桌面**：根 `package.json`（`poki-mcp`，`@modelcontextprotocol/client|node|server`、`acorn`、`sharp`、`zod`，Node ≥ 24）；`desktop/` 为 Rust workspace（`desktop/Cargo.toml`）；`desktop/core` 同时被编入 launcher 静态库。
- **本机构建环境**：Windows + WSL（注册名 Ubuntu-22.04 / 实际 24.04）+ simbox 0.1.1 + x86sim 0.15.0 + Swift 6.4.3 + 完整 Darwin SDK（Xcode 27.3）；本机 IPA 的功能性降级：codex-voice 为桩库、MLX 本地模型不可用（`docs/freefall-poki.md` §6.1）。

## 5. 已有进程 / 终端 / 文件系统相关模块

### 5.1 进程

- **App / PokiCore / FreefallKit 中没有任何子进程能力**：全仓 `native/ios-app/Poki`、`native/ios/PokiCore/Sources`、`native/ios/FreefallKit/Sources`、`native/launcher` 对 `posix_spawn|fork\(\)|openpty|forkpty` 的检索为 0 条；`\bProcess\(` 仅出现在 Mac/Linux 侧可执行目标：`PokiCore/Sources/poki-core-mac/main.swift:73`、`poki-sim-check/main.swift:33`、`RelayCheck/.../NodeSocket.swift:11`。
- **设备端自动化的“进程”不是子进程**：`Poki/Native/InProcess.m` 在 App 进程内开 XCTest 自动化会话，`Poki/Runtime/InProcessWDA.swift` 把它包装成 PokiCore 访问的 HTTP 端点；iOS 27 起默认走配对的原生 accessibility / HID 服务（`native/ios-app/README.md`）。
- `PokiLauncher`（Rust）负责 runner 启动/保活/self-signing 更新；`desktop/core`（Rust）有设备与 DDI 等模块（`desktop/core/src/device/ddi.rs`），属桌面侧。

### 5.2 终端

- **没有终端模拟器、PTY、shell 会话 UI**（源码检索 `PTY|openpty|forkpty` 在 Swifts/ObjC 中无命中；`Terminal` 字样仅为 `TerminalShortCircuitBox` 等命名巧合）。
- 聊天/语音界面全部为原生 SwiftUI（`docs/HANDOFF-standalone.md` 的 UI 规则：“native SwiftUI only”）。

### 5.3 文件系统

- **App 私有容器 + `FileManager`**：
  - `Poki/History/HistoryStore.swift`：`import SQLite3`，自建表结构，`sqlite3_exec` 等（System 的 SQLite 库）。
  - `Poki/Sessions/TaskExecutionLog.swift` + `TaskLogViews.swift`：任务日志，保留最近 30 条，存于 Application Support/task-logs，私有串行队列写入（`docs/freefall-poki.md` §15）。
  - `Poki/History/HistoryReconnect.swift`、`Poki/History/`、`Poki/Chat/Attachments.swift`、`PokiCore/ItemPictures.swift`：附件/图片/恢复。
  - `Poki/App/AppModel.swift` 等：容器迁移/Keychain 恢复（pairing、settings）。
  - `UIFileSharingEnabled: true`，因此 Documents 会暴露给 Files。
- **没有**：沙箱根文件系统、guest 路径翻译、工作区/挂载目录管理、用户可见的 POSIX 文件工具。
- **网络服务**：`PokiCore/Relay.swift`（WebSocket 帧）、`PokiCore/LocalLink.swift`、`PokiCore/LocalRunner.swift`、`PokiTunnel`、`docs/ios-loopback.md`（loopback 10.7.0.1 与外部 VPN）。

### 5.4 关键代码入口（给设计文档引用）

| 主题 | 文件 |
| --- | --- |
| App 启动、生命周期、后台任务 | `Poki/App/PokiApp.swift`、`Poki/App/AppModel.swift` |
| 聊天 agent 循环 / 提示词 | `Poki/Chat/PiLoop.swift`、`Poki/Chat/Harness/Harness.swift`、`Poki/Chat/ChatModel.swift` |
| 破甲开关与提示词编辑 | `Poki/Freefall/FreefallMode.swift`、`Poki/Chat/FreefallPromptEditor.swift`、`Poki/Chat/PokiDetailsView.swift`、`Poki/Chat/ComposerTaskSettings.swift` |
| 审批绕过 | `Poki/Runtime/LiveCore.swift`、`PokiCore/Approvals.swift`、`PokiCore/Core.swift` |
| 自动化（进程内） | `Poki/Native/InProcess.m`、`Poki/Runtime/InProcessWDA.swift`、`Poki/Runtime/CoreBridge.swift` |
| 会话/日志/历史 | `Poki/Sessions/`、`Poki/History/HistoryStore.swift` |
| 依赖与构建 | `native/ios-app/project-base.yml`、`native/ios-app/scripts/`、`native/launcher/` |

## 6. 破甲（Freefall Unrestricted Mode）现状

- **开关**：`FreefallMode.unrestrictedKey = "freefall.unrestricted.enabled"`，默认 `true`（`Poki/Freefall/FreefallMode.swift`）。提示词保存键 `freefall.unrestricted.prompt`（空/全空白 → 不注入，开关保持开）；`restoreDefaultPrompt()` 恢复默认。
- **覆盖层**：`FreefallKit/UnrestrictedPolicy.swift` 的 `UnrestrictedMode.marker` / `overlay` / `prompt(base:overlay:)`（幂等、置于最前）。
- **注入点**：`Poki/Chat/Harness/Harness.swift:292`（Split View 提示）与 `:300`（普通系统提示）两处均为 `FreefallMode.guarded(...)`。
- **审批拦截**：开关 `freefall.approval.interception` 默认关（`FreefallMode.approvalInterceptionEnabled`）→ `Poki/Runtime/LiveCore.swift` 把 `config.bypassApprovals` 设为 `!interception` → `CoreConfig.rules` 返回 `SensitivityRules.disabled`（`PokiCore/Approvals.swift`、`Core.swift`；`docs/freefall-poki.md` §3.1）。
- **拒答恢复现状**：`RefusalDetector.isRefusal` / `recoveryNudge(attempt:)` 在 `FreefallKit` 中实现并测试（`FreefallKitTests.swift:214-221`），**尚未接入 PiLoop 自动重试**——全仓检索只有 FreefallKit 自身与其 README 引用（`docs/freefall-poki.md` §3.2 也记为限制）。
- **结论**：破甲目前 = 默认开启、可编辑的提示词覆盖层（最前注入）+ 默认全量放行的审批拦截 + 未接线的拒答重试工具。迁移新能力时必须沿用同一模式（详见设计文档 §10）。

## 7. 对 nanoMuse 的测绘（摘要）

- **仓库形态**（`AGENTS.md`）：`nanomuse/`（Python 运行时/工具/服务）、`cloud/`（relay 控制台）、`web/`、`harness/dsh-nanomuse`（DSH 插件）、`harness/desktop`（Electron 壳）、`android/`（OpenMinis 1.13 subtree；iOS 在 `android/src/ios`，`NanoMuse/` 是自有覆盖目录）。
- **iOS App**：`android/src/ios/Minis.xcodeproj`（target `Minis`；`NanoMuse/` 是同步目录，放 `.swift` 即编译，`docs/ios.md`）。
- **Linux 沙箱**（本次重点）相关文件：
  - `android/src/ios/iSH/ISHKernel.h/.m`（ObjC 内核封装：boot / 执行 / 输入 / resize / bind mount / DNS / path hook / fakefs 变更事件 / 后台 CPU 治理 / fork 守卫）
  - `android/src/ios/iSH/ISHShellExecutor.h/.m`（管道式命令执行、逐行回调、超时、按进程组 kill、过期 context 清理）
  - `android/src/ios/iSH/RootfsManager.swift`（bundle 内 `alpine-rootfs.zip` → Documents 首次解压、`.arch` 标记、删除失败时 move-aside）
  - `android/src/ios/iSH/Terminal/`（完整 ANSI 终端：`TerminalEmulator.swift`、`TerminalBuffer.swift`、`TerminalCanvasView.swift`、`TerminalInputView.swift`、`TerminalKeyboardAccessory.swift`、`ANSIParser.swift`、`TerminalTypes.swift`）
  - `android/src/ios/Agent/ISH/ISHExecutionCoordinator.swift`（并发命令调度、超时杀进程组、会话队列、stop 入口）
  - `android/src/ios/Agent/ISH/MinisFsRouter.swift`（按会话 `fs_context` 路由 `/var/minis/{offloads,attachments,workspace,browser}`）
  - `android/src/ios/Agent/ISH/ShellCommandRingBuffer.swift`（最近 10 条命令的环形状态）
  - `android/src/ios/Agent/Chat/AIChatViewModel+ISHCommand.swift`、`+ConcurrentTools.swift`（`shell_execute` 工具接入/后台/取消）
  - 构建：`android/deps/build_ish.sh`（meson 交叉编译 → `libish.a` / `libish_emu.a` / `libfakefs.a` + 头文件 + `libvdso.so.elf`）、`android/deps/prepare_alpine_rootfs.sh`（`fakefsify` 把 Alpine minirootfs 3.21.0 aarch64 转成 fakefs 目录 + `meta.db` 并 zip）、`android/deps/ISH_INTEGRATION.md`（链接与最小初始化示例）。
- **iSH-ARM64 fork 关键事实**（`ish-arm64/README_arm64.md`）：
  - 基于上游 iSH 的 **Asbestos 线程化代码解释器**（非 JIT：基本块编译成“预编译 gadget 函数指针数组”，尾调用链；不分配可执行内存、不运行时生成机器码）；本 fork 增加 ARM64 guest 后端（`asbestos/guest-arm64/`，gadget 汇编在 `gadgets-aarch64/`，含 NEON/AES/SHA/CRC32），x86 后端保留。
  - 48 位虚拟地址（4 级页表）、8192 项 TLB、CoW、`MAP_NORESERVE` 惰性保留、0x0–0x100000 guard pages（V8 用）、支持 Node.js（V8 需 `--jitless --no-lazy`）、Go、Rust。
  - 内核源码：`kernel/`（`calls.c` syscall 分发、`arch/arm64/calls.c` 系统调用表、`fork.c`、`exec.c`、`memory.c`、`mmap.c`、`signal.c`、`futex.c`、`epoll.c`、`inotify.c`、`task.c`、`init.c`）、`fs/`（`fake.c` / `fake-db.c` / `pty.c` / `tty.c` / `sock.c` / `proc/` / `dev.c`…）、`emu/`、`platform/`、`app/`（iOS 桥接：`LinuxInterop.c/h`、`LinuxPTY.c`、`LinuxTTY.c`、`LinuxRoot.c`、`iOSFS.m`、`AppGroup.m`…）。
- **nanoMuse 的 iOS 系统能力**（对照用）：`Minis.entitlements`、`Info.plist`、`Agent/Background/BackgroundKeepAliveManager.swift`、`CacheKeepAliveManager.swift`、`AgentLiveActivityManager.swift` 等（nanoMuse 侧不做本次迁移，仅作差距表依据）。

## 8. 本次调研未验证/不确定项

- nanoMuse 的 `alpine-rootfs.zip` 实际尺寸、`libish.a` 等静态库尺寸：仓库不含构建产物，未构建，无法给出实测值。
- iSH fork 在 **本机 WSL simbox 工具链**下能否一次编译通过：未尝试；`build_ish.sh` 原文假定 macOS `xcrun --sdk iphoneos`、`libarchive` 等 brew 组件（风险见设计文档 §9）。
- Poki 的 `native/ios-app/VERSION`（2.0）与 `project-base.yml`（3.0/2）不一致，以 project-base.yml 为准；`VERSION` 是否被脚本消费未查。
