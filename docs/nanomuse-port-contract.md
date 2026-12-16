# Poki Linux 沙箱接入 · 子任务契约（Batch 1–3）

目标：把 nanoMuse 的 iSH-ARM64 Linux 沙箱接入 Poki。产物目录：`D:\workspaces\deepseekworkspace\20261216_v1\upstream\poki`。
参考源码：`D:\workspaces\deepseekworkspace\20261216_v4\nanoMuse\android\src\ios\`（iSH/、Agent/ISH/、Agent/Chat/）。
静态库/头文件/资源已在 `native/ish/`（libs、include/ish、resources/alpine-rootfs.zip、libvdso.so.elf、RootfsPatch.bundle）。

## 文件归属（写作用域，勿越界）

| 子任务 | 可写文件 |
| --- | --- |
| bridge-objc | `native/ios-app/Poki/Linux/ISH/*` |
| swift-layer | `native/ios-app/Poki/Linux/*.swift` |
| tool-wiring | `native/ios-app/Poki/Chat/Harness/Harness.swift`、`Poki/Chat/ChatModel.swift`、`Poki/Chat/PiLoop.swift` |
| lead | `Poki/Runtime/Poki-Bridging-Header.h`、`native/ios-app/project-base.yml`、其余 |

## ObjC 桥接口（`Poki/Linux/ISH/`，bridge-objc 产出，swift-layer 依赖）

从 nanoMuse 原样移植并做最小化修改：
- `ISHKernel.h`（API 不变）
- `ISHKernel.m`：删除 27 个 Minis offload `#import "...Offload.h"` 与 `*_offload_register();` 调用（约 655–686 行的整块），其余保留（含 `FsApplyOverlay()`、fork guard、CPU governor、path hook、fakefs change hook、DNS、socket prefix、`handleCommandOutputInternal`）。`#import "CurrentRoot.h"` 保留。
- `ISHShellExecutor.h/.m`（原样）
- `CurrentRoot.h/.m`（原样；依赖 `RootfsPatch.bundle`，已随资源加入）

swift-layer 可直接使用的 ObjC API（经 bridging header 可见）：
- `ISHKernel.shared()`：`isBooted`、`boot(withRootPath:)`（返回 Int，0 成功）、`executeCommand:`（PTY）、`sendInput:`、`setTerminalSize:rows:`、`bindMountPath:toHostPath:readOnly:`、`bindUnmountPath:`、`refreshDns`、`installPathTranslateHandler:`（block `(String, UInt64) -> String?`）、`installPathReverseHandler:`（`(String) -> String?`）、`enableCPUThrottle(withDutyCycle:)`、`disableCPUThrottle`、`beginBackgroundCPUGovernor`、`endBackgroundCPUGovernor`、`outputCallback`。
- `ISHShellExecutor`：`executeExecutable:arguments:environment:stdinData:fsContext:lineCallback:completion:`（类方法，返回 guest pid，负数为错误）、`killProcess:withSignal:`、`killProcessGroup:`、`finalizeTimedOutPid:`。
- `ISHShellExecutionResult`：`exitCode`、`pid`、`error`、`output`、`errorOutput`、`duration`。
- 注意 Swift 对 `executeExecutable` 的选择器名映射（`executeExecutable(_:arguments:environment:stdinData:fsContext:lineCallback:completion:)`）以 ObjC 头为准；可在桥接头 import 后用 Xcode 编译确认。

## Swift 层（`Poki/Linux/*.swift`，swift-layer 产出，tool-wiring 依赖）

文件与公开 API：
- `LinuxRootfsManager.swift`：`LinuxRootfsManager.shared`
  - `rootfsPath` = Application Support/Poki/LinuxRootfs；`dataPath` = rootfsPath/data；
  - `isInstalled: Bool`（data/、meta.db、`.arch`==aarch64、`.rootfs-version`==常量的判断）；
  - `installIfNeeded() throws`：bundle `alpine-rootfs.zip` → 解压到 `LinuxRootfs.installing-<ts>` → 原子 rename → 写 `.arch`、`.rootfs-version`；旧目录先 move-aside 到 `.linux-rootfs-broken-<ts>`（删除失败时）；置 `isExcludedFromBackup`；
  - `reset(keepUserData: Bool) throws`；`didResetWhileBooted: Bool`（kernel 已 boot 时置位）；
  - 内含自研 ZIP 读取（参考 nanoMuse `RootfsManager.swift` 的 `ZIPArchive` + `unzipFile`，`Compression` 框架，deflate 用 `compression_decode_buffer`，stored 直接写）；
  - 日志用 `NSLog("[PokiLinux] ...")`。
- `LinuxShellExecutor.swift`：async 封装 `ISHShellExecutor`（脚本包裹规则同 nanoMuse `ISHExecutionCoordinator`：`cd /root\n({ exec 0</dev/null; } 2>/dev/null || true; <cmd>\n)\n`，末尾换行），带：单次 resume 守卫（`claimResume`）、超时 `killProcessGroup` + `finalizeTimedOutPid`、逐行 `onLine` 回调、stderr 合并进 output、非 0 退出码追加 `(exit code: N)`。
- `PokiFsRouter.swift`：会话 `fs_context` 分配（u64，非 0）、`install()` 安装 forward/reverse path-translate 钩子；guest 路径 `/var/poki/{workspace,attachments,offloads,browser}` → `Application Support/Poki/LinuxSessions/<sid>/<bucket>/...`；钩子只做查表（非阻塞）。可参考 `nanomuse/.../Agent/ISH/MinisFsRouter.swift`。
- `LinuxSandbox.swift`：`actor LinuxSandbox`
  - `static let shared = LinuxSandbox()`
  - `func prepare() async throws`（幂等：installIfNeeded → 若 !isBooted 则 `ISHKernel.shared().boot(withRootPath: rootfsPath.path)` → `PokiFsRouter.shared.install()`；失败抛 `LinuxSandboxError.bootFailed(Int)`；若 `LinuxRootfsManager.shared.didResetWhileBooted` 抛 `.needsRelaunch`）
  - `struct LinuxCommandResult: Sendable { let output: String; let exitCode: Int32; let timedOut: Bool }`
  - `func run(session: String, command: String, timeout: TimeInterval = 300, onLine: (@Sendable (String) -> Void)? = nil) async -> LinuxCommandResult`（自动 `try? await prepare()`，失败返回错误文本结果）
  - `func cancel(session: String)`、`func stopAll()`（`ISHShellExecutor.killProcessGroup` 遍历该会话 inflight pid）
  - 并发控制：同一时刻最多 3 条命令（信号量/队列）；输出上限 64KB（头 32KB + 尾 32KB，中间标注省略字节数）。
  - 会话初始目录：`/var/poki/workspace` 等由 router 路由。
- 命名：除上述公开符号外，内部 helper 自由。禁止改 `Poki/Chat/*`、`project-base.yml`、桥接头。

## 工具接线（tool-wiring 产出）

- `Harness.swift`：
  - `toolSpecs(...)` 非 split-view 分支追加 `ToolSpec(name: "shell", description: <英文说明>, schema: object(["command": ["type": "string"], "timeout_ms": ["type": "integer"]], ["command"]))`。split-view 分支不加。
  - `taskInstructions(...)` 非 split-view 分支追加一段英文 Linux shell 说明（位于 `PhoneOperatingGuide.chat` 之后即可；提示词最前已由 `FreefallMode.guarded(...)` 注入破甲覆盖层，勿对追加段再调 guarded）。
- `ChatModel.swift`：`performCall(_:)` 的 `switch call.name` 中新增 `case "shell":` → 解析 `args["command"]`（缺省返回错误 ToolAnswer）、`args["timeout_ms"]`（夹在 1…1800 秒，默认 300）→ `await LinuxSandbox.shared.run(session: sessionID, command: cmd, timeout: t)` → 返回 `PokiCore.ToolAnswer(text: result.output, jpeg: nil, isError: result.exitCode != 0 || result.timedOut)`。注意 `performCall` 前部的 split-view 分支默认会拒绝非白名单工具（这符合预期：split view 下 `shell` 拒绝）。
- `PiLoop.swift`：若能在不改动主流程语义的前提下把 `RefusalDetector` 接上（模型最终文本被 `RefusalDetector.isRefusal` 判为拒答且 `FreefallMode.isUnrestricted` 时，以 `RefusalDetector.recoveryNudge(attempt:)` 作为 user 消息重试，最多 3 次），则实现；否则明确报告“未接线”，不强行改。
- 不要新增确认框/审批/白名单；不要动 `FreefallMode.guarded` 的两处调用点。

## 约定
- 工程是 Swift 5 语言模式（SWIFT_VERSION 5.0）、iOS 18.0 deployment、UIKit/SwiftUI app；不引入第三方依赖。
- 只写可写作用域内的文件；其他文件只读。
- 结束时报告：写了哪些文件、公开 API、未决问题。
