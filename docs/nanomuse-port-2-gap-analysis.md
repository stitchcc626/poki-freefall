# nanoMuse → Poki 能力迁移 · ② 差距分析（能力 → 原理 → 平台限制 → 落地方案 → 风险与工作量）

> 配套文档：① `nanomuse-port-1-current-state.md`（现状调研）、③ `nanomuse-port-3-sandbox-linux-design.md`（沙箱 Linux 详细设计）。
> 基准：nanoMuse `main@85b5b789`、OpenMinis/ish-arm64 `feature-arm64@d0330953`、Poki `main@a2d85b6`（3.0 build 2）。

## 1. nanoMuse iOS 能力清单（从源码/目录俯视）

| 组 | nanoMuse iOS 模块（`android/src/ios`） | 说明 |
| --- | --- | --- |
| 沙箱 Linux | `iSH/`（`ISHKernel`、`ISHShellExecutor`、`RootfsManager`、`Terminal/`）、`Agent/ISH/`（`ISHExecutionCoordinator`、`MinisFsRouter`、`ShellCommandRingBuffer`）、`Agent/NativeOffloads/`、`deps/`（ish、proot、lame、ffmpeg、rclone、build_*.sh、prepare_alpine_rootfs.sh） | 本次重点：iSH-ARM64 内核 + fakefs + Alpine aarch64 rootfs + shell 工具 + 终端 UI |
| Agent 循环 | `Agent/Chat/AIChatViewModel*.swift`、`Agent/Session/`、`Agent/Coding/` | 对话、工具调用、并发工具、SSE 流、预算、压缩、会话存储/分叉/锁 |
| 模型 | `Providers/`、`llm` 相关 | 自有 Key/云账号/多 provider、推理强度 |
| 浏览器 | `Agent/BrowserUse/` | 应用内 WebKit、标签池、JS 执行、Cookie 审计/备份 |
| 文件与同步 | `Agent/Sync/V2/SessionFileChangeTracker`、`Backup/`（含 `Remote/RcloneBridge`）、`NativeOffloads` | 变更追踪、备份/恢复、rclone 远端 |
| Skills / Memory / MCP | `Agent/Skills`、`Agent/Memory*`、`Agent/Session/MCPStore`、`MCPOAuthController` | Agent Skills 格式、记忆、远程 MCP + OAuth |
| 目标 / 提醒 / Feed / Sentinel / Triggers | `Agent/Goals`, `Agent/Reminders`, `Agent/Feed`, `Agent/Sentinel`, `Agent/Triggers` | 主动式能力 |
| 语音 / 通话 / 频道 / Hub | `Agent/Voice`, `Calls`, `Channels`, `Hub` | 实时语音、设备间、频道 |
| 后台与体验 | `Agent/Background/`（`BackgroundKeepAliveManager`、`CacheKeepAliveManager`、`AgentLiveActivityManager`）、`Agent/Intents/`、`NanoMuse/`（外壳/云客户端/设置） | 保活、Live Activity、快捷指令/App Intents |
| 其它 | `Avatar`、`Evaluation`、`Vault`、`Contacts`、`Crash`（`NanoMuseCrashEvidence`）、`Sync` | 非核心 |
| Android 侧 | `android/src/android` + proot 沙箱（`android/deps/proot`）、Alpine rootfs（`android/scripts/prepare_android_sandbox.sh`） | 与 iOS 的 iSH 不同路线，本次不采用 |

> 说明：iOS 端部分目录（Voice/Calls 等）本次只做了目录级抽样，未逐文件深读，不进入详细设计。

## 2. 差距分析表（核心 + 直接相关项）

| 能力 | nanoMuse 的实现原理（源码依据） | iOS 平台限制 | 本项目（Poki）可落地的方案 | 风险与工作量 |
| --- | --- | --- | --- | --- |
| **A. 沙箱内运行 Linux（核心）** | 链接 `libish.a` + `libish_emu.a` + `libfakefs.a`（ARM64 guest 用 Asbestos 线程化代码解释器，无 JIT）；`ISHKernel.bootWithRootPath:` → `mount_root(&fakefs, data/)` → `become_first_process()` 成为 PID 1；`app/LinuxInterop.h` 暴露 `linux_start_session` 等 C 接口；ObjC 桥 `ISHKernel.h/.m`（`native/ios/iSH`） | 无 `fork/exec` 宿主进程（只能用户态模拟）；无 JIT 权限（解释执行，README 自述 3–30× 原生开销）；全部 guest 内存计入 App 的 Jetsam 配额（约 1.5–2 GB）；后台被挂起；Apple 审核对解释器类有额外审查（iSH 类应用上架需论证） | 引入 OpenMinis/ish-arm64 `feature-arm64`（GPLv3，需处理许可）；静态库打进 Poki；`ISHKernel` ObjC 封装 + Swift `LinuxSandbox` actor；首期只做非交互 `shell` 工具 | **高**；构建/链接 3–5 人日（不含排障），后续接入 4–6 人日；许可与审核需 Owner 拍板 |
| **B. 来宾 CPU 执行（无 JIT）** | `asbestos/guest-arm64/gen.c` 解码 → gadget 程序；`gadgets-aarch64/*.S`（TLB 内联查表、控制流、NEON/AES/SHA/CRC32）；`asbestos.c` 块缓存；`emu/arch/arm64/` FPU；48-bit 4 级页表（`kernel/memory.c`、`emu/tlb.*`） | 不能分配可执行内存、不能运行时生成机器码（无 JIT entitlement）；只能同架构 gadget 分发（aarch64 宿主） | 不重写：直接复用该 fork 的实现；保持 `-Dengine=asbestos -Dguest_arch=arm64` | 中；依赖 fork 质量；参考 README 自述性能/兼容数据 |
| **C. 用户态系统调用模拟** | `kernel/calls.c` `handle_interrupt(INT_SYSCALL)`：AArch64 `x8`=号、`x0–x5`=参、`x0`=返回；快路径 `fstat64(80)`/`read`/`write`；表 `kernel/arch/arm64/calls.c`（176 个非 stub 项）；未实现归 `syscall_stub` → `_ENOSYS` | kernel 无法用（无 KVM/无特权）；未实现 syscall（io_uring、部分 xattr、pivot_root 等）只能 ENOSYS；部分 procfs 内容为模拟 | 直接复用；在 `linux-boot` 冒烟测试中记录覆盖（`-Dlog=""` 发布构建）；遇到 ENOSYS 走降级路径 | 低（复用）；中（兼容性排查） |
| **D. rootfs 打包与首次解压** | `prepare_alpine_rootfs.sh`：下载 Alpine minirootfs 3.21.0 aarch64 → 本机构建 `fakefsify`（meson `-Dguest_arch=arm64`）转换 `alpine-rootfs/{data/, meta.db}` → 配置 `/etc/passwd`(root shell /bin/sh)、`/etc/profile`、`/etc/inittab`、`resolv.conf`、apk repositories → zip（排除 `*.db-shm/*.db-wal`）→ 作为 `alpine-rootfs.zip` 打进 Xcode resources；`RootfsManager.swift` 首次启动解压到 `Documents/alpine-rootfs`，写 `.arch`（`aarch64`）标记，`isInstalled` 校验 `data/` 与标记，失配时删除或 move-aside 后重装 | 解压大 zip 占用内存与磁盘；Documents 受 `UIFileSharingEnabled` 暴露；应用容器路径会随重签/重装变化；zip 计入二进包体 | 在构建机（WSL/Linux）跑 fakefsify 生成 zip；Poki 侧 `LinuxRootfsManager`：落在 `Application Support/Poki/LinuxRootfs`（不放 Documents），先校验可用磁盘空间与 zip 哈希，解到临时目录后原子 rename，写 `.arch`，排除 iCloud 备份；meta.db 损坏 → move-aside 重装 | 中；2–3 人日；rootfs 体量未实测 |
| **E. rootfs 重建/升级/重置** | `RootfsManager.didResetWhileBooted`：kernel 每进程只能 boot 一次（`become_first_process()` 不可逆），reset 后拒绝启动 shell 直到冷启动；`discardOldRootfs` 删除失败则 move-aside 并回收遗留目录 | 不能在运行中重挂 fakefs；只能“标记后待下次启动” | 设计 `rootfsVersion` 标记 + 启动时检查/重装；界面提供“重置 Linux 环境”，提示需重启 App；保留会话目录（workspace）不动 | 低；1 人日 |
| **F. 进程管理（非交互命令）** | `ISHShellExecutor.executeExecutable`（`/bin/sh`、`-c`、脚本文本经 stdin pipe、`lineCallback`、`completion`、`fsContext`）：宿主两级 `pipe()` 作为 guest stdout/stderr（`adhoc_fd_create(&realfs_fdops)` + `dup`）；stdin 传脚本（`cd /root` + `{ exec 0</dev/null; }` 子 shell 包裹，避免子进程继承管道挂起）；`become_new_init_child()` → `group->fs_context = fsContext` → `do_execve` → `task_start(current)`；退出走 `exit_hook` 通知 → 完成回调 | guest 进程 = 宿主线程（在 App 地址空间内）；线程数与内存受 Jetsam 约束；无宿主 `nice`/优先级 | `LinuxShellExecutor`（Swift actor 包 ObjC API）：async 返回 `(output, exitCode)`，流式逐行回调；并发上限（建议 2–3）；默认超时 300 s（nanoMuse 一致），超时 `killProcessGroup` + `finalizeTimedOutPid` 释放 reader 线程 | 中；2–3 人日 |
| **G. PTY / 交互式终端** | `ISHKernel.executeCommand:`：`become_new_init_child()` → `pty_open_fake(&ish_pty_driver)` → `create_stdio("/dev/pts/N", TTY_PSEUDO_SLAVE_MAJOR, N)` → `do_execve` + `task_start`；`sendInput:` 写 master；`setTerminalSize:rows:`；TTY 输出经 `ish_tty_write` 回调 Swift | 同上；PTY 仅用于 UI 会话，不宜泛滥 | 二期：`LinuxPTYSession`（create / write / resize / close），绑定到 SwiftUI 终端视图；一次只允许一个前台 PTY | 中；3–5 人日（含 UI） |
| **H. 终端 UI** | `iSH/Terminal/`：`ANSIParser.swift`、`TerminalEmulator.swift`、`TerminalBuffer.swift`、`TerminalCanvasView.swift`、`TerminalInputView.swift`、`TerminalKeyboardAccessory.swift` | Poki 的 UI 规则是“native SwiftUI only”；终端画布需要自定义绘制（Canvas/UIKit 桥） | 二期后：先用纯文本流式输出（无 ANSI），再评估 SwiftUI `Canvas` 终端；键盘附件（Tab/Esc/Ctrl）用标准 toolbar | 中；4–6 人日 |
| **I. 文件系统隔离与持久化（fakefs）** | `fs/fake.c` + `fs/fake-db.c`：`meta.db`（SQLite，`paths`/`stats` 表，stat 存 blob）记录元数据，`data/` 存内容；`mount_root(&fakefs, data/)`；`fakefs_bind_mount(linux, host, read_only)`（在 data/ 建符号链接，只读通过 0555 目录权限）；`fakefs_set_rootfs_data_path` 防自包含；`fakefs_bind_mount_resolve/translate_path` | App 只能访问自身容器（+ 用户授权的 security-scoped 外置目录）；fakefs 不是安全边界（guest 与 App 同进程）；APFS 大小写/长路径；`UIFileSharingEnabled` 下 Documents 对用户可见 | rootfs 在 Application Support；会话目录 `.../LinuxSessions/<sid>/{workspace,attachments,offloads,browser}`；全局 `/var/poki/{memory,skills,shared}`；外部文件夹走 `UIDocumentPicker` + 安全作用域书签 → 只读 bind mount；备份排除 rootfs | 中；3–4 人日 |
| **J. 会话级路径路由（fs_context）** | `Agent/ISH/MinisFsRouter.swift`：每会话分配 `u64` 令牌；`installPathTranslateHandler((guestPath, fsContext) -> hostPath?)` 与反向钩子；`/var/minis/{offloads,attachments,workspace,browser}` → `~/Library/.../minis/<sid>/<bucket>/...`；钩子内只做哈希查表（不能阻塞） | 回调在 iSH worker 线程热路径上；Swift 锁/ObjC 消息不宜重 | 设计 `PokiFsRouter`：`/var/poki/{workspace,attachments,offloads,browser}` 按 `fsContext` 路由到会话目录；保留 bind mount 做全局静态挂载；钩子用 C 侧固定表（避免每路径 ObjC 桥） | 中；2–3 人日 |
| **K. 文件变更事件** | `installFakefsChangeHandler`（批量）→ `SessionFileChangeTracker`（`Agent/Sync/V2`）；环形缓冲溢出计数 | 回调在私有串行队列、不可阻塞 | 首期不做；二期接入 Poki 会话文件索引/同步 | 低；1–2 人日 |
| **L. 内存守卫 & 后台 CPU 治理** | `ISHKernel.m`：`minis_fork_memory_guard`（`TASK_VM_INFO.phys_footprint` 对比按物理内存缩放的 ceiling；`os_proc_available_memory`；`dispatch_source` 压力源；超限时阻塞 guest fork，不返回 EAGAIN）；`ish_set_fork_guard`；`enableCPUThrottleWithDutyCycle:` / `beginBackgroundCPUGovernor`（4 Hz 采样 60 s 滑窗，GREEN/YELLOW/RED 三区比例限速） | iOS 无 memory cgroup；Jetsam 直接 SIGKILL 整个 App；后台 CPU 超时会被系统终止 | 原样移植 fork guard 与 governor；后台切换调用 `beginBackgroundCPUGovernor()` / `endBackgroundCPUGovernor()`（挂到 `PokiApp` 的 scenePhase 钩子）；额外：`UIApplication.didReceiveMemoryWarningNotification` 时取消重命令、清空缓存 | 中；2–3 人日（含真机调参） |
| **M. 异常与崩溃恢复** | `install_jit_crash_handler()`（SIGSEGV/SIGBUS 等 → 恢复到 trampoline/杀线程，见 README“Crash recovery”）；`embedded_die_handler` 防止 `die()` 把整个 App abort；`exit_hook`；`ISHShellExecutor` 的 `liveReaders`/`sweepStaleContexts`（60 s 扫、2 h 过期）/`finalizeTimedOutPid`；`RootfsManager.didResetWhileBooted`；continuation 双 resume 守卫 | 无法捕获的崩溃仍会杀 App；无后台存活保证 | 复用上述；App 侧：启动时校验 rootfs 与 kernel boot 状态；会话级命令日志（持久化最近命令与状态）用于冷启动后提示“上次命令因重启结束”；崩溃日志写入 Poki 的 AppLog | 中；2 人日 |
| **N. 工具接入 agent 循环（shell_execute）** | `AIChatViewModel+ConcurrentTools.swift`：`case "shell_execute"`（command、timeout → `ISHExecutionCoordinator.execute`，lineCallback 流式回传，pidCallback 更新可取消 PID）；`ShellCommandRingBuffer`（最近 10 条，`hasRunningCommand` 驱动 Live Activity/后台）；`AgentLiveActivityManager` 映射 “Shell” 文案 | 工具结果体积；并发命令安全；取消语义 | Poki 侧新增工具 `shell`（或 `shell_execute`）：`{command, timeout_ms?}` → `LinuxSandbox.run(session:command:timeout:)`；输出截断（如 64 KB 头 + 尾并注明）；`PiLoop` 流式回传；注册进 PokiCore 工具清单与提示词；**破甲**：提示词经 `FreefallMode.guarded()`，不新增确认 | 中；2–3 人日 |
| **O. 文件工具（file_read/file_write/文件列表）** | nanoMuse 的 `file_read`/`file_write` 等工具（`AIChatViewModel+ConcurrentTools.swift` 中可见），路径按会话沙箱解析 | 需要路径规范化（防 `..` 逃出沙箱：Android 侧 `SandboxPaths`；iOS 侧由 fakefs 根限定） | 二期：`file_read`/`file_write`/`file_list` 工具，路径限定 `/var/poki/workspace` 等挂载下；直接走宿主 FileManager 或 guest 路径都行 | 低；1–2 人日 |
| **P. 浏览器** | `Agent/BrowserUse/`（WKWebView 标签池、JS 执行、Cookie 审计） | 无 | Poki 已有 `PokiBrowser`（`Poki/Browser/`：PokiBrowser、PageReader、WebTools）→ **已覆盖，不迁** | 0 |
| **Q. Native Offloads（宿主代做系统能力）** | `Agent/NativeOffloads/*Offload.h` + `kernel/native_offload.c`（guest 经 socket 请宿主执行 HealthKit/Photos/Vision/Weather 等） | 无 | 不迁；Poki 自己有对应原生能力且无 guest 需求 | 低（不做） |
| **R. 后台保活 / Live Activity** | `BackgroundKeepAliveManager`、`CacheKeepAliveManager`、`AgentLiveActivityManager`（shell 命令状态 → Live Activity）、`Agent/Intents` | iOS 后台限制 | Poki 已有位置/音频/后台任务/Live Activity/BGTask；只需把 `shell` 运行状态接入 Live Activity 与后台断言 | 低；1 人日 |
| **S. 许可** | iSH：`GPLv3`（`LICENSE.md`）+ `LICENSE.IOS` 附加条款；nanoMuse：`GPL-3.0-or-later`；Poki 上游：`AGPL-3.0-only`，项目 `LICENSE` 按 Owner 指示标 MIT（见 `docs/freefall-poki.md` §3.5） | 链接 GPLv3 代码到 MIT/AGPL 混合工程需重新评估整体分发许可 | 由 Owner 决定：把 PokiFreeFall 整体调整为 GPLv3 兼容发布（AGPL 部分保持），或接受许可不一致的私用分发 | 高（需 Owner 拍板）；0 人日 |

## 3. 非核心能力的后续批次（与 Poki 重合度/优先级）

| nanoMuse 能力组 | 与 Poki 现有能力关系 | 建议批次 |
| --- | --- | --- |
| Skills / Routines（保存的动作流程） | Poki 已有 `skills` 工具与“保存为 skill”（`do` 的 `run`，`PokiCore/Actions.swift`、`Routines.swift`） | 不做/仅参考 nanoMuse 格式 |
| MCP 客户端（远程 MCP + OAuth） | Poki 通过 PiSwift `PiSwiftMCP` 已支持 connectors，PokiCore 自身是 MCP server | 暂不迁 |
| 多 provider 自有 Key | Poki 已支持（ChatGPT、Anthropic、OpenAI、Gemini、DeepSeek、OpenRouter、OpenCode Go、自定义） | 不迁 |
| 实时语音 / 通话 | Poki 已有 WebRTC 语音、codex-voice；nanoMuse 另有 Calls 通道 | 不迁 |
| 浏览器使用（BrowserUse） | Poki 已有内置浏览器与 WebTools | 不迁/按需补 |
| Memory / Goals / Reminders / Feed / Sentinel / Triggers | Poki 有 `screen_history`、routines、聊天记忆等；nanoMuse 是更完整的“主动式”子系统 | 后续评估（P3） |
| Agent 备份 / rclone 远端 / 同步 | Poki 更新走 GitHub/Gitee 自更新，无会话云同步 | 后续评估（P3） |
| Coding agents、Channels、Hub、Cloud 账号 | Poki 是单机直连模型 + 自建 relay，无云账号体系 | 不迁 |
| 终端的完整 VT 渲染/键盘附件 | 依赖 iSH 沙箱先落地 | 二期（见 H） |
| Agent Live Activity 的 shell 进度 | Poki 已有 Live Activity + TaskExecutionLog | 低优先级接入 |

## 4. 分批实施路线（估算，未经实施验证）

| 批次 | 内容 | 验收（建议） | 估算 |
| --- | --- | --- | --- |
| **B0（本次）** | 克隆 nanoMuse + iSH fork；现状调研、差距分析、沙箱详细设计 | 三份文档 + 本地源码副本 | 已完成 |
| **B1** | 在 WSL simbox 工具链交叉编译 iSH 三个静态库 + 头文件；写 `xcodegen`/`project-base.yml` 链接配置；`ISHKernel` ObjC 封装（`/tmp` 最小启动：mount fakefs + become PID 1） | 模拟器/真机 Debug：能 boot 并 `echo hi`（先不打包 rootfs，测试用临时目录） | 3–5 人日 |
| **B2** | `fakefsify` 生成 Alpine rootfs zip；`LinuxRootfsManager` 首次解压/校验/重置；完整 boot（设备节点、proc、devpts、DNS、socket 前缀、fork guard）；**`shell` 工具**接入 PiLoop + 破甲 overlay | 真机：`shell` 工具 `uname -a`、`ls /`、`apk --version` 成功；任务日志可见；审批不拦截 | 4–6 人日 |
| **B3** | 流式输出、超时/取消/进程组 kill、并发上限、`fs_context` 会话路由、bind mounts（workspace/attachments/global）、文件工具 | 并发两条命令互不干扰；超时能杀干净；会话目录读写可见 | 4–6 人日 |
| **B4** | PTY 会话 + SwiftUI 终端（先用流式文本，后 Canvas/ANSI） | 可交互 `sh`，能 resize、Ctrl-C、Tab | 4–8 人日 |
| **B5** | 后台 CPU governor / 内存压力策略 / Live Activity shell 状态 / 实测调参（网络、CPU、Jetsam、冷启动） | 后台 10 分钟内命令不被杀；内存峰值有数据 | 3–5 人日 |
| **B6+** | 文件变更追踪、备份、Memory/Goals 等按需 | 逐项立项 | 视需求 |

## 5. 关键风险（汇总）

1. **许可**：iSH = GPLv3（+ 附加条款），Poki 上游 AGPL-3.0-only，当前 LICENSE 标 MIT。二进制分发前必须由 Owner 决定整体许可。
2. **构建**：`build_ish.sh` 假定 macOS `xcrun`；WSL 侧要用 x86sim clang + 完整 Darwin SDK 重写交叉配置（meson cross file，`-arch arm64 -isysroot ... -miphoneos-version-min=18.0`），并处理 host `fakefsify` 的 Linux 构建与 `libarchive` 依赖。未验证。
3. **内存/性能**：所有 guest 进程在 App 地址空间内；无 JIT → 解释执行开销；Node/Go 大二进制风险高；需 fork guard 与并发上限兜底，并在真机实测。
4. **后台**：iOS 挂起后 guest 线程冻结；命令超时按 wall-clock 计算需在恢复后正确结算；定位/静音音频保活是 Poki 现有手段，非新权限。
5. **审核**：类 iSH 的“用户态 Linux 沙箱”上架需说明（无 JIT；rootfs 来自 bundle 但 `apk add` 会从网络装包；评估 App Review 对解释执行与下载代码政策的态度），由 Owner 决定发布渠道（自签/TestFlight）。
6. **数据**：`UIFileSharingEnabled` 下不要把 rootfs 放 Documents；rootfs 需排除备份；重置只能下次冷启动生效。
7. **可取消性/线程泄漏**：nanoMuse 源码里大量注释记录了并发/超时/线程泄漏事故（`ISHShellExecutor` 的 reader 计数、stale context sweeper、continuation 双 resume），移植时这些防线要原样保留。
