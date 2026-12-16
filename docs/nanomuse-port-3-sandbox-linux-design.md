# nanoMuse → Poki 能力迁移 · ③ 沙箱内运行 Linux 详细设计

> 配套：① `nanomuse-port-1-current-state.md`、② `nanomuse-port-2-gap-analysis.md`、④ `nanomuse-port-4-implementation.md`（2026-12-17 实施与验证记录：本机 WSL 交叉编译 + xcodebuild BUILD SUCCEEDED）。
> 设计蓝本 = nanoMuse iOS 的 iSH-ARM64 方案（`OpenMinis/ish-arm64`，实际构建按 nanoMuse 子模块 pin `3f6384c7` + Alpine aarch64 rootfs）。以下签名与流程均对照源文件；未在真机验证的部分以「未验证」标注。

## 0. 目标、范围与约束

- **目标**：在 Poki 单 App 内提供受控的 Alpine Linux aarch64 用户态环境（无 JIT 解释执行、fakefs 根文件系统），让 agent 通过 `shell` 工具运行 Linux 命令，并为后续文件工具、PTY 终端、会话工作区打基础。
- **不做**：不重写 CPU 模拟器、不引入 proot（Android 路线）、不迁 nanoMuse 其它功能组（见 ② §3）。
- **硬约束**：
  1. iOS 禁止 `fork/exec` 宿主进程，也不给 JIT → 客人进程只能在同一宿主进程内以用户态模拟实现（iSH 的既有做法）。
  2. 所有 guest 内存计入 App 的 Jetsam 配额；无 `increased-memory-limit` entitlement（`project-base.yml` 只有 App Group）。
  3. 后台会被挂起；靠 Poki 已有的 `UIBackgroundModes`（location/audio/fetch/screen-capture）与 `beginBackgroundTask` 保活（见 ① §3）。
  4. 破甲（Freefall Unrestricted Mode）默认开启，新增能力不得绕过它，也不得引入额外确认（见 §10）。
  5. 许可：iSH = GPLv3（+ LICENSE.IOS）；接入前需 Owner 对整体许可拍板（见 ② 风险 1）。

## 1. 总体架构

```text
Poki app（SwiftUI，单进程）
├─ PiLoop / Harness（提示词：FreefallMode.guarded(...) 置顶注入破甲覆盖层）
│    └─ 工具 shell { command, timeout_ms? }
├─ LinuxSandbox（Swift actor）：状态机 / 并发 / 超时 / 会话
│    ├─ LinuxRootfsManager（首次解压、.arch 校验、重置标志）
│    ├─ LinuxShellExecutor  → ISHShellExecutor（ObjC，管道 + 逐行回调）
│    ├─ LinuxPTYSession    → ISHKernel（pty_open_fake / sendInput / resize）
│    └─ PokiFsRouter       → ISHKernel.installPathTranslateHandler / ReverseHandler
├─ ISHKernel（ObjC 封装）  → libish.a / libish_emu.a / libfakefs.a
│    └─ iSH 内核：fakefs(data/+meta.db) + realfs(宿主 fd) + procfs + devpts + 模拟 syscall
└─ 容器目录：Application Support/Poki/LinuxRootfs、LinuxSessions/<sid>/{workspace,attachments,...}
```

### 1.1 启动顺序（照 `nanoMuse/.../iSH/ISHKernel.m` 的 `bootWithRootPath:`）

1. `install_jit_crash_handler()`：在任何模拟代码运行前安装 SIGSEGV/SIGBUS 恢复处理（见 §8）；覆盖 `die_handler = embedded_die_handler`（只终止出错的 iSH 线程）。
2. `mount_root(&fakefs, dataPath)`：把 rootfs 的 `data/` 挂为 guest `/`。
3. `realpath(dataPath)` → `fakefs_set_rootfs_data_path(...)`：登记根路径，防止 bind mount 自包含。
4. `become_first_process()`：创建 PID 1（`current->thread = pthread_self()`）。
5. `createDeviceNodes`：`/dev/pts`、`/dev/tty1`、`/dev/console`、`/dev/tty`、`/dev/ptmx`、`/dev/null`、`/dev/zero`、`/dev/full`、`/dev/random`、`/dev/urandom`。
6. `FsApplyOverlay()`（rootfs 运行时补丁，如 fetch-polyfill）；`do_mount(&procfs, /proc)`、`do_mount(&devptsfs, /dev/pts)`。
7. `mountDnsConfig`：写入/挂载 `/etc/resolv.conf`；`exit_hook = handle_process_exit`；`setUpUnixSocketPrefix`（`sock_tmp_prefix` 指向 App 的 tmp，而非宿主 `/tmp`）。
8. 安装 fork 内存守卫：`g_fork_guard_max_footprint = minis_fork_guard_compute_ceiling()` → `ish_set_fork_guard(minis_fork_memory_guard)`。
9. 注册 TTY 驱动 `tty_drivers[TTY_CONSOLE_MAJOR] = &ish_console_driver`、`set_console_device(...)`、`create_stdio("/dev/console", ...)`。

> 约束：**内核每进程只能 boot 一次**（`become_first_process()` 不可逆；见 `RootfsManager.didResetWhileBooted` 的注释）。所以 rootfs 重置/升级的生效时机是“下次冷启动”（§2.4）。

## 2. rootfs 打包与首次解压

### 2.1 离线构建（在构建机 / WSL 上，不进 App）

照 `android/deps/prepare_alpine_rootfs.sh`：

```sh
# 1) 构建 host 侧 fakefsify（x86_64 Linux 构建机用，不入设备）
meson setup build-native --buildtype=release -Dlog='' -Dkernel=ish -Dengine=asbestos -Dguest_arch=arm64
ninja -C build-native tools/fakefsify
# 2) 下载 Alpine minirootfs（脚本默认 3.21.0 aarch64）
curl -L -o alpine-minirootfs-3.21.0-aarch64.tar.gz \
  https://dl-cdn.alpinelinux.org/alpine/v3.21/releases/aarch64/alpine-minirootfs-3.21.0-aarch64.tar.gz
# 3) 转成 fakefs 目录：alpine-rootfs/{data/, meta.db}
./build-native/tools/fakefsify alpine-minirootfs-3.21.0-aarch64.tar.gz out/alpine-rootfs
# 4) configure_rootfs：/etc/passwd 的 root shell=/bin/sh；/etc/profile（PS1、TERM、HOME、LANG、PATH、aliases）；
#    /etc/motd；/etc/inittab；/etc/resolv.conf；/etc/apk/repositories（v3.21 main + community）
# 5) 打包（排除 sqlite WAL/SHM）
(cd out && zip -r alpine-rootfs.zip alpine-rootfs -x '*.db-shm' -x '*.db-wal')
```

- `fakefsify` 判定标准（脚本原文）：输出目录需同时存在 `data/` 与 `meta.db`。
- fakefs 布局：`meta.db`（SQLite；`paths(path, inode)`、`stats(inode, stat BLOB)`，见 `fs/fake-db.c` 的 SQL 注释）+ `data/`（内容存储，由 `fs/fake.c` 读写）。具体文件名映射以 `fs/fake.c` 为准，不在本文臆测。
- 产物接入 XcodeGen：`native/ios-app/project-base.yml` 的 Poki target `sources` 增加 `{ path: ../ish/resources/alpine-rootfs.zip, buildPhase: resources }`（nanoMuse 在 `Minis.xcodeproj` 把 `alpine-rootfs.zip` 加进 Copy Bundle Resources）。
- 体积：**未实测**；B1 阶段用 `du -sh`/`zipinfo` 记录压缩与解压后大小。

### 2.2 设备端首次解压（`LinuxRootfsManager`）

| 项 | 设计 |
| --- | --- |
| 目标目录 | `Application Support/Poki/LinuxRootfs/{data/, meta.db}`（**不放 Documents**：Poki 开了 `UIFileSharingEnabled`，Documents 对 Files 可见；nanoMuse 放 Documents 是其自身选择） |
| 架构标记 | `LinuxRootfs/.arch`，内容 `aarch64`；`isInstalled` 要求 `data/` 存在且标记匹配（照 `RootfsManager.isInstalled`） |
| 版本标记 | 新增 `LinuxRootfs/.rootfs-version`（如 `alpine-3.21.0-<yyyyMMdd>`，构建时写入 zip）；不匹配视为需要重装 |
| 解压 | 复用 nanoMuse 的自研 ZIP 读取（`RootfsManager.swift` 引入 `Compression` / `SQLite3`，`unzipFile(at:to:)`）或引入 ZIPFoundation；先解到 `LinuxRootfs.installing-<ts>`，成功后 `rename` 成 `LinuxRootfs`（同父目录原子替换） |
| 校验 | zip 的 SHA-256 记入构建产物清单（与 IPA 的 SHA256SUMS 同法生成并写进 release notes / 包内 `rootfs.sha256`）；磁盘空间不足先拒绝并提示 |
| 备份策略 | 对 `LinuxRootfs` 与 `LinuxRootfs.installing*` 设置 `isExcludedFromBackup = true`（体积大、可重建）；会话目录 `LinuxSessions` 保留备份由 Owner 决定 |
| 升级 | 启动时比较 `.rootfs-version`；不等 → 标记旧目录为 `.broken-<ts>`，重新解压；旧目录 best-effort 删除 |

### 2.3 失败处理（照 `RootfsManager.discardOldRootfs`）

- 删除整树可能因路径过长（`ENAMETOOLONG`，nanoMuse 真机事故：路径 > 1024）失败；失败时 **move-aside**（`rename` 只动目录项）到 `.linux-rootfs-broken-<ts>`，再继续安装，并对所有遗留 `.broken-*` 做一次 best-effort 回收。
- 解压失败：清理 `LinuxRootfs.installing-*`，保留旧 rootfs（若有）不动。
- `meta.db` 打不开/损坏：视为安装失败 → move-aside → 重装。

### 2.4 重置语义（照 `RootfsManager.didResetWhileBooted`）

- 运行中执行“重置 Linux 环境”：设置 `didResetWhileBooted = true`，拒绝再启动 shell，UI 提示“需要重启 App”；下次冷启动时 `isInstalled` 失败 → 重装。
- 重置只清 `LinuxRootfs`，**不清** `LinuxSessions/`（用户工作区）。

## 3. 用户态系统调用模拟层

### 3.1 执行引擎（无 JIT）

| 项 | 事实（源：`ish-arm64/README_arm64.md`） |
| --- | --- |
| 技术 | Asbestos 线程化代码解释器：每个基本块构建「预编译 gadget 函数指针 + 内联操作数」数组，gadget 尾调用下一个（`br x8`）；不分配可执行内存、不运行时生成机器码 |
| ARM64 后端 | `asbestos/guest-arm64/gen.c`（解码/块构建，~200+ opcodes）、`gadgets-aarch64/{entry,memory,control,math,crypto}.S`、`asbestos.c`（块缓存） |
| 地址空间 | 48-bit、4 级页表（9+9+9+9+12）、8192 项持久 TLB（跨 syscall 不刷）、CoW、`MAP_NORESERVE` 惰性保留、0x0–0x100000 可读零页（V8） |
| SIMD | 完整 NEON（128-bit）、AES/SHA/CRC32 指令 |
| 兼容目标 | Python、Node.js（V8 需 `--jitless --no-lazy`）、Go、Rust |
| 代价 | 自述 3–30× 原生（x86 后端为 15–100×） |

### 3.2 系统调用分发

- 入口：`kernel/calls.c` 的 `handle_interrupt(INT_SYSCALL)`；`GUEST_ARM64` 分支：`syscall_num = cpu->regs[8]`，参数 `x0–x5`，返回值写 `x0`；命中 `syscall_table[syscall_num]`；缺失或为 `syscall_stub` → `_ENOSYS`（打日志）。
- 热路径内联：`fstat64(80)`、`read`、`write`（`fast_fstat64` / `fast_read` / `fast_write`）。
- 表：`kernel/arch/arm64/calls.c`，按 Linux aarch64（asm-generic）编号；约 176 个非 stub 入口；I/O（`openat` 56、`close` 57、`read` 63、`write` 64、`pipe2` 59、`getdents64` 61…）、内存（`mmap`/`mprotect`/`munmap`/`brk`）、进程（`clone`/`execve`/`wait4`/`exit`/`exit_group`）、`futex`、`epoll_*`、`eventfd2`、`inotify_*`、`socket*`（逐个，无 socketcall 复用）、信号（`rt_sig*`）等；确定为 stub 的示例：`io_setup/io_submit`（0–4）、`pivot_root`(41)、`vhangup`(58)、`quotactl`(60)、xattr 组（5–16，`sys_xattr_stub`）等。
- 内核内部子系统文件：`kernel/{task,fork,exec,exit,signal,signal.h,futex,epoll,inotify,eventfd,ipc,memory,mmap,poll,tls,time,random,resource,uname,personality,user,group,vdso}.c`；FS：`fs/{fake,fake-db,real,fd,path,mount,tty,pty,pipe,sock,dev,proc,generic,inode,dir,stat}.c`；块设备/终端：`fs/devices.h`。
- 已知未模拟：`io_uring` 家族、部分 xattr、`pivot_root`、`te`/`vmsplice` 等 → 一律 `ENOSYS`；`/proc`、`/dev` 等由内核内建（`procfs`/`devpts`）提供，不是宿主 procfs。

### 3.3 与宿主（iOS）的边界

- **realfs**：guest 的 stdin/stdout/stderr 管道与 `adhoc_fd_create(&realfs_fdops)` 直接持有宿主 fd（`ISHShellExecutor.m` 用 `pipe()` + `dup()` 后塞进 `task->files->files[0..2]`）。
- **宿主线程**：每个 guest 任务跑在宿主线程上（`task_start(current)`；信号经 `kernel/signal.c` 与宿主信号配合）；所有线程都在 Poki 进程的线程表里。
- **文件访问**：默认只经 fakefs；越出 rootfs 的路径不存在（只有显式 bind mount 的宿主路径）。
- **socket**：`fs/sock.c` 把 guest AF_UNIX 绑定到 `sock_tmp_prefix` 下的宿主路径；必须在任何 guest 进程启动前把该前缀指到 App 的 tmp（`setUpUnixSocketPrefix`）。
- **DNS**：`ISHKernel` 的 `refreshDns` / `configureDns` / `writeResolvConf` 由宿主网络栈写入 guest `/etc/resolv.conf`；切网时调用 `refreshDns`（nanoMuse 在 `NetworkMonitor` 里调）。
- **rlimit 默认值**（`kernel/init.c`）：`RLIMIT_STACK=128MB`、`RLIMIT_NOFILE=1024/4096`、`RLIMIT_NPROC=1024`、`RLIMIT_AS=∞`、`RLIMIT_CORE=0`。

## 4. 进程与 PTY 管理

### 4.1 非交互命令（`shell` 工具）——照 `ISHShellExecutor.m` + `ISHExecutionCoordinator.swift`

1. 调用形态（ObjC，nanoMuse 原文签名）：
   `+ executeExecutable:arguments:environment:stdinData:fsContext:lineCallback:completion:`（`ISHShellExecutor.h/.m`）。
2. 宿主创建两组 `pipe()`（stdout、stderr），读端设 `O_NONBLOCK`；`become_new_init_child()` 得到新 guest 进程（PID 1 的子进程）；**`task->group->fs_context = fsContext`**（会话路由令牌，fork 出的后代继承）。
3. stdin：`stdinData` 提供时建管道并写入脚本；脚本由协调器包裹（`ISHExecutionCoordinator.runCommand`）：
   ```sh
   cd /root
   ({ exec 0</dev/null; } 2>/dev/null || true; <command>
   )
   ```
   （末尾必须换行：busybox ash 的 heredoc 结束符需换行；子 shell 把 fd0 指向 /dev/null，避免子进程继承管道挂起；heredoc 事件见 `ISHShellExecutor.m` 注释 `T-heredoc-trailing-newline`。）
4. stdout/stderr：`adhoc_fd_create(&realfs_fdops)` + `dup()` 后赋给 `task->files->files[1]` / `[2]`；父进程关写端。
5. 构造 argv/envp（NUL 分隔，双 NUL 结束）：`do_execve(executable, argc, argv, envp)` → `task_start(current)`（此调用不返回，进入模拟循环）。
6. 输出：两个 reader 线程 `poll()` 读管道 → 按行回调 `lineCallback(line, isStdErr)`，并累积 `output` / `errorOutput`。
7. 退出：`exit_hook`（`handle_process_exit`）→ 进程退出通知（`ISHProcessExitedNotification`，`userInfo` 带 pid/code）→ executor 完成回调 → Swift continuation 恢复。
8. 超时/取消：`killProcessGroup(pid)`（SIGTERM→SIGKILL，扫 pgid 与后代），再 `finalizeTimedOutPid(pid)` 释放 context（避免 reader 线程泄漏）；`stopCurrentCommand(sessionId:)` 按会话杀。默认超时 300 s（`effectiveTimeout = timeout ?? 300`）。

**环境变量（照 `ISHKernel.m` / `ISHShellExecutor.m`）**：

```text
TERM=xterm-256color HOME=/root LANG=C.UTF-8 CHARSET=UTF-8 ENV=/etc/profile
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/opt/bin
TZ=<由系统时区换算的 POSIX TZ>
GODEBUG=asyncpreemptoff=1 GOMAXPROCS=2 NO_COLOR=1
PYTHONMALLOC=malloc PYTHONDONTWRITEBYTECODE=1
# node（可执行名 == node 时自动注入）:
#   --jitless --no-lazy --no-expose-wasm --max-old-space-size=512  且 LD_PRELOAD=/lib/zero_free.so
```

（nanoMuse 还有 `BROWSER=/usr/local/bin/minis-open` 与自定义环境变量 `_customEnvironment`；Poki 首期不需要 BROWSER，自定义 env 可后补。）

### 4.2 PTY（交互式终端）——照 `ISHKernel.m` 的 `executeCommand:` + `iSH/Terminal/`

- `become_new_init_child()` → `pty_open_fake(&ish_pty_driver)` 得到 `struct tty *` → `tty_set_winsize(tty, {row:24,col:200,...})` → `create_stdio("/dev/pts/N", TTY_PSEUDO_SLAVE_MAJOR, N)` → `do_execve` + `task_start`。
- 宿主→guest：`sendInput:` 把数据写入 master（PTY 输入）；guest 输出经 TTY 驱动 `ish_tty_write` → `outputCallback` / `handleCommandOutputInternal`（UTF-8 解码、逐行回调）。
- 窗口：`setTerminalSize:rows:` → `tty_set_winsize`；hangup 走 `pty_hangup_other`。
- 终端 UI（二期）：`ANSIParser` → `TerminalEmulator` → `TerminalBuffer` → `TerminalCanvasView`（nanoMuse 现成实现可直接参考；Poki 规则是 native SwiftUI，需评估 Canvas 绘制）。

### 4.3 Poki 侧编排（建议实现）

```swift
actor LinuxSandbox {
    enum State { case notBooted, installing, booting, ready, failed(String), needsRelaunch }
    private(set) var state: State = .notBooted
    private var inflight: [String: Set<Int32>] = [:]   // session → guest PIDs

    func prepare() async throws                 // rootfs 安装 → boot（每进程只做一次）
    func run(session: String, command: String, timeout: TimeInterval = 300,
             onLine: @escaping @Sendable (String) -> Void) async -> LinuxResult
    func cancel(session: String)                // killProcessGroup 该会话全部 inflight PID
    func stopAll()
    func openPTY(session: String) -> LinuxPTYSession?
}
struct LinuxResult: Sendable { let output: String; let exitCode: Int32; let timedOut: Bool }
```

- 并发上限（建议 2–3 条命令；每条 = 1 个 guest 进程组 + 2 个 reader 线程 + 若干 guest 线程）。
- 输出上限：保留头 32 KB + 尾 32 KB，中间注明省略字节数（防止 tool result 撑爆上下文）。
- 取消语义：调用方取消 Swift Task → `cancel(session:)` → `killProcessGroup`；结果标记 `timedOut/cancelled`。

## 5. 文件系统隔离与持久化

### 5.1 fakefs 机制（`fs/fake.c`、`fs/fake-db.c`、`fs/fake.h`）

- `meta.db`（SQLite）：`paths(path, inode)` 与 `stats(inode, stat BLOB)`；`fakefs` 按 guest 路径查 inode，再读 `data/` 内容；目录、符号链接、权限（mode/uid/gid）都在 stat blob 里。
- 根挂载：`mount_root(&fakefs, data/)`；guest 的 `/` = 该 fakefs 的根。
- **bind mount**：`fakefs_bind_mount(linux_path, host_path, read_only)`：在 data/ 里建符号链接指向宿主目录，并在访问时补 meta.db 条目；`read_only=true` 把顶层目录模式写为 `0555`，由 iSH 常规权限检查（`access_check`）拒绝 create/unlink/rename/rmdir（EACCES）。`fakefs_bind_unmount` 移除。
- **路径翻译钩子**：`installPathTranslateHandler((NSString *guestPath, uint64_t fsContext) -> NSString *hostPath)`（返回 nil 回落到默认 bind 表）；`installPathReverseHandler((NSString *hostPath) -> NSString *guestPath)`（`F_GETPATH` 后把宿主机路径映回 guest，供 readdir/inode 查找）。**在 iSH worker 线程热路径调用，必须非阻塞、可重入**。
- **变更事件**：`installFakefsChangeHandler(^(NSArray<ISHFakefsChangeEvent *> *batch))`（op: 0=write 1=unlink 2=rename 3=truncate；带 `fsContext`）；溢出计数 `fakefsChangeDroppedCount`。首期不接。

### 5.2 Poki 的挂载与路由方案（`PokiFsRouter`，照 `MinisFsRouter`）

| guest 路径 | 宿主路径（App 容器内） | 作用域 | 读写 |
| --- | --- | --- | --- |
| `/var/poki/workspace` | `Application Support/Poki/LinuxSessions/<sid>/workspace` | 会话 | 读写 |
| `/var/poki/attachments` | `…/LinuxSessions/<sid>/attachments` | 会话 | 读写 |
| `/var/poki/offloads` | `…/LinuxSessions/<sid>/offloads` | 会话 | 读写 |
| `/var/poki/browser` | `…/LinuxSessions/<sid>/browser` | 会话 | 读写 |
| `/var/poki/memory`、`/var/poki/skills`、`/var/poki/shared` | `Application Support/Poki/LinuxShared/{memory,skills,shared}` | 全局 | 读写 |
| `/var/poki/external/<name>` | 用户经 `UIDocumentPicker` 授权的外部目录（security-scoped bookmark） | 全局 | 只读 bind mount |
| `/root`、`/tmp`、`/etc` 等 | fakefs rootfs（`LinuxRootfs/data`） | 全局 | 读写（guest 自身） |

- 会话令牌：`nextContext` 单调 u64（非 0）；`contextToSid` / `sidToContext` 双向表；`context(for:)` 对同一 sid 幂等。
- 钩子查找：guest 前缀匹配 → `…/LinuxSessions/<sid>/<bucket>/<tail>`。**建议**在 iSH 侧把表做成 C 数组（或 Swift 无锁快照），避免热路径上的 ObjC 消息；若沿用 Swift `NSLock` 字典，务必只做查找（nanoMuse 原文要求）。
- 反向钩子：宿主路径 `…/LinuxSessions/<sid>/<bucket>/…` → `/var/poki/<bucket>/…`。
- 静态挂载（`LinuxShared`、external）用 `bindMountPath:toHostPath:readOnly:` 完成一次；挂载前需在 meta.db 里具备父目录（`ensureParentDirsInMetaDB` 的等价物——nanoMuse 通过 `generic_mkdirat` 在 guest 侧建目录；或先 `mkdir -p` guest 路径再 bind）。

### 5.3 持久化、隔离与边界

- 持久化：rootfs 与 `LinuxSessions` 都在 App 容器内，跨启动保留；rootfs 排除备份（可重建），会话目录可选备份。
- 隔离边界：fakefs + bind mount 是**命名空间层面的隔离**（guest 看不到未挂载的宿主路径），**不是安全边界**（guest 代码与 App 同进程、同沙箱，guest 无法突破 iOS App 沙箱本身）。本文不把它宣传为安全隔离。
- 路径合法性：guest 内部 `..` 由 fakefs 解析；bind mount 路由只匹配白名单前缀（`hasPrefix` + 边界 `/` 校验，照 `MinisFsRouter.hostPath`）。
- 清理：会话删除 → 删 `LinuxSessions/<sid>` 并 `bindUnmountPath` 其 external 挂载；存储配额（如 512 MB/会话）由 `LinuxSandbox` 检查并在超限时拒绝写入提示。

## 6. Swift / Objective-C 桥接接口

### 6.1 新增源文件（建议布局）

```text
native/ios-app/Poki/Linux/
  LinuxSandbox.swift          // actor：状态机、并发、超时、工具入口
  LinuxRootfsManager.swift    // rootfs 安装/校验/重置
  LinuxShellExecutor.swift    // async 包装 ISHShellExecutor
  LinuxPTYSession.swift       // 二期
  PokiFsRouter.swift          // fs_context 路由 + 挂载
  ISH/
    ISHKernel.h / .m          // 取自 nanoMuse（去掉 Minis 专属 offload / FsApplyOverlay 依赖或改成空实现）
    ISHKernelBridge.h          // 额外 C 封装（如 fork guard 安装、sock 前缀）
    ISHShellExecutor.h / .m
native/ish/
  include/ish/...             // 头文件（build_ish.sh copy_outputs 的产物）
  libs/{libish.a, libish_emu.a, libfakefs.a}
  resources/{alpine-rootfs.zip, libvdso.so.elf}
  patches/                    // 对 fork 的本地补丁（如有）
```

### 6.2 ObjC 桥接口（签名取自 `ISHKernel.h` / `ISHShellExecutor.h`）

```objc
@interface ISHKernel : NSObject
+ (ISHKernel *)shared;
- (BOOL)isBooted;
- (int)bootWithRootPath:(NSString *)rootPath;
- (int)executeCommand:(NSArray<NSString *> *)command;                 // PTY 交互
- (void)sendInput:(NSData *)data;
- (void)setTerminalSize:(int)columns rows:(int)rows;
- (int)bindMountPath:(NSString *)linuxPath toHostPath:(NSString *)hostPath;
- (int)bindMountPath:(NSString *)linuxPath toHostPath:(NSString *)hostPath readOnly:(BOOL)readOnly;
- (int)bindUnmountPath:(NSString *)linuxPath;
- (void)refreshDns;
- (void)installPathTranslateHandler:(ISHPathTranslateHandler)handler;
- (void)installPathReverseHandler:(ISHPathReverseHandler)handler;
- (void)installFakefsChangeHandler:(void (^)(NSArray<ISHFakefsChangeEvent *> *))handler;
- (void)enableCPUThrottleWithDutyCycle:(float)dutyCycle; // 0.0–1.0
- (void)disableCPUThrottle;
- (void)beginBackgroundCPUGovernor;
- (void)endBackgroundCPUGovernor;
@end

@interface ISHShellExecutor : NSObject
+ (int)executeExecutable:(NSString *)executable arguments:(NSArray<NSString *> *)arguments
            environment:(NSDictionary<NSString *, NSString *> *)environment stdinData:(NSData *)stdinData
            fsContext:(uint64_t)fsContext lineCallback:(ISHShellLineCallback)lineCallback
            completion:(ISHShellCompletionCallback)completion;
+ (void)killProcess:(int)pid withSignal:(int)signal;
+ (void)killProcessGroup:(int)pid;
+ (void)finalizeTimedOutPid:(int)pid;
@end
```

> 说明：`ISHShellExecutionResult` 含 `exitCode`、`pid`、`error`、`output`、`errorOutput`、`duration`；`ISHShellLineCallback` 为 `(NSString *line, BOOL isStdErr)`。这些对象/回调都需在 Swift 侧 hops 回 actor。

### 6.3 工程接线（`project-base.yml`）

- `Poki` target：
  - `SWIFT_OBJC_BRIDGING_HEADER` 已是 `Poki/Runtime/Poki-Bridging-Header.h` → 追加 `#import "ISHKernel.h"`、`#import "ISHShellExecutor.h"`（以及 iSH 头路径）；
  - `HEADER_SEARCH_PATHS += $(SRCROOT)/../ish/include`（nanoMuse：`$(PROJECT_DIR)/../deps/include`）；
  - `LIBRARY_SEARCH_PATHS += $(SRCROOT)/../ish/libs`；
  - `OTHER_LDFLAGS += -lish -lish_emu -lfakefs -lsqlite3`；并按 nanoMuse 的 `ISH_INTEGRATION.md` 处理 `-ObjC` 与静态库加载：建议 `-Wl,-force_load,$(SRCROOT)/../ish/libs/libish.a`（三库各一条）而不是全局 `-all_load`（避免与 Poki 现有静态库符号冲突）；
  - C 编译选项加 `-DISH_INTERNAL`（iSH 头文件要求；见 `ISH_INTEGRATION.md` §1.5）——放在目标 `OTHER_CFLAGS` 或 C 文件 `-DISH_INTERNAL`；
  - `sources` 加 `../ish/resources/alpine-rootfs.zip`（buildPhase: resources）与 `libvdso.so.elf`（可选，内置 VDSO 通常够用）。
- 首期把 iSH 作为 **预编译静态库**提交到 `native/ish/`（或由构建脚本在 WSL 产出），不改 XcodeGen 的推导逻辑；后续可加 `preBuildScripts` 自动构建（模拟 `Build Codex Voice` 模式）。

### 6.4 线程与回调契约

- `ISHKernel` / `ISHShellExecutor` 的回调发生在 iSH worker 线程或 GCD 队列；Swift 侧统一 `Task { await actor.… }` 跳回。
- `installPathTranslateHandler` 块**不得**阻塞、不得做文件 IO；`SWIFT_OBJC_BRIDGING_HEADER` 里不能有 Swift 调用（C 块）。
- `exit_hook` 是全局 C 函数指针，设一次；进程退出按 `pid` 查表唤醒等待者（`ISHShellExecutor` 内已实现 `processDidExit:`）。

## 7. 内存与性能约束

| 约束 | 事实 | 对策 |
| --- | --- | --- |
| Jetsam | 无 `increased-memory-limit` entitlement；App 整个进程（UI + 对话 + guest 全部）共享每进程 Jetsam 上限（nanoMuse 注释：1–2 GB 量级，随设备 RAM 变化） | 并发上限；命令超时；输出上限；`.didReceiveMemoryWarningNotification` 触发取消；重任务前考虑卸载 MLX 本地模型 |
| 无 JIT | 解释执行，3–30× 原生开销（README） | 接受；不跑重型编译；优先 busybox/ash；node 必须 `--jitless --no-lazy --no-expose-wasm --max-old-space-size=512`；Go `GOMAXPROCS=2`、`GODEBUG=asyncpreemptoff=1` |
| fork 突发 | guest 每次 fork 可能复制大地址空间/新线程；`xargs -P` 类突发能顶爆内存 | 移植 `minis_fork_memory_guard`：测 `TASK_VM_INFO.phys_footprint`（`task_info`）对照按 `physicalMemory` 缩放的 ceiling，超限**阻塞** fork（不返回 EAGAIN，busybox xargs 不重试）；`minis_fork_guard_start_pressure_source()` 监听内存压力 |
| 后台 CPU | iOS 后台 CPU 预算有限，超时被杀 | `beginBackgroundCPUGovernor()`：4 Hz 采样进程 CPU、60 s 滑动窗、GREEN/YELLOW/RED 三区，经 `ish_throttle_trampoline`（ scheduler 钩子，Q16 比例）限速；前后台切换调用 `endBackgroundCPUGovernor()`/`beginBackgroundCPUGovernor()`；另可 `enableCPUThrottleWithDutyCycle:` 指定占空比 |
| 线程 | 每个 guest 任务/线程 = 宿主线程；reader 线程每个命令 2 个 | `ISHShellExecutor` 的 reader 计数 + 过期 context 清理（60 s 扫描、2 h 过期）+ `finalizeTimedOutPid`；Swift 侧限制并发与取消 |
| 存储 | rootfs + 解压副本 + 会话目录 | 压缩包入包体；解压后 `isExcludedFromBackup`；会话配额与清理 |

**Poki 预算建议（初值，待真机实测）**：并发 2；默认超时 300 s（可配 5–1800）；单次输出 64 KB（头 32 KB + 尾 32 KB）；guest 命令字符串上限 64 KB（nanoMuse `ring buffer` 记 500 字符预览）；后台模式仅允许 `GREEN`/`YELLOW`，进入 `RED` 时拒绝新命令。

## 8. 异常与崩溃恢复

1. **模拟器崩溃处理**（`ISHKernel.m`）：`install_jit_crash_handler()` 在 boot 第 0 步安装；SIGSEGV/SIGBUS 在 gadget 内触发时转到 `entry.S` 的恢复 trampoline（CoW 解析/终止出错线程），避免整个 App 崩溃（README「Crash recovery」）；`embedded_die_handler` 覆盖 `die_handler`，`die()` 只终止 iSH 线程而非 `abort()` 整个 App。
2. **内核只能 boot 一次**：`become_first_process()` 不可逆 → 运行期“重置 rootfs”设 `didResetWhileBooted`，拒绝再执行命令直到冷启动（`RootfsManager.swift` 注释）。
3. **rootfs 失败**：删除失败 move-aside + 回收遗留；`.arch`/`.rootfs-version` 诊断函数输出具体原因（data 缺失 / 标记缺失 / 读失败 / 不匹配）。
4. **命令执行器防线**（`ISHShellExecutor.m`）：
   - `liveReaders`（OSAtomic 计数）+ `closePipesIfNoReaders`：读线程未退完不 close fd（避免 fd 复用串台）；
   - `sweepStaleContexts`：每 60 s 扫，>2 h 的 context 强制 finalize；
   - `finalizeTimedOutPid`：超时杀进程组后主动释放 context（等不到退出通知时不泄漏 reader 线程）；
   - continuation 双 resume 守卫（`ISHExecutionCoordinator.runCommand`）：锁 + `claimResume()`，completion / 超时 / pid<0 三路竞争只允许一次 resume；
   - `killProcessGroup`：SIGTERM→SIGKILL 升级，扫 pgid 与后代；
   - `handle_process_exit`：`exit_hook` 发通知（pid、code）。
5. **App 层恢复（Poki 新增）**：
   - 启动时：`LinuxSandbox.prepare()` 检查 `state` 与 rootfs；boot 失败返回错误码 + 诊断字符串（`mount_root`、`become_first_process` 等），UI 显示可复制诊断；
   - 命令日志：每条命令写 `LinuxCommandJournal`（Application Support，保留最近 50 条：sid、命令摘要、开始时间、状态）→ 冷启动把 `running` 记录标为 `interrupted`；
   - 前后台：挂起期间线程冻结；恢复时按 wall-clock 结算超时（超时 → `killProcessGroup`），并重新 `refreshDns`；
   - 内存警告：取消运行中命令 → 标记 `cancelled`；
   - 沙箱损坏：若 boot 或执行反复失败 → `state = .needsRelaunch`，提示“重启 App”；
   - 崩溃日志：用 Poki 的 `AppLog`/`StartupLog` 记录 boot / rootfs / 命令终态。

## 9. 构建、链接与集成步骤（B1 草案，未验证）

1. **交叉编译 iSH**（`nanoMuse/android/deps/build_ish.sh` 的 meson 选项）：
   - 选项：`--buildtype=release -Db_ndebug=true -Dlog='' -Dlog_handler=nslog -Dkernel=ish -Dengine=asbestos -Dguest_arch=arm64`；目标 `libish.a libish_emu.a libfakefs.a` 与 `vdso/arm64/libvdso.so.elf`。
   - cross file 把 `build_ish.sh` 的 `xcrun` 换成 WSL simbox 的 clang/isysroot（`-arch arm64 -isysroot <完整 Darwin SDK> -miphoneos-version-min=18.0`），`ar`/`strip`/`ranlib` 用 llvm 工具；`sys_root`=SDK；`needs_exe_wrapper=true`。
   - host 工具 `fakefsify`：本机原生（x86_64 Linux）meson 构建，`-Dguest_arch=arm64`，`ninja tools/fakefsify`。
2. **拷贝产物**：`build_ish.sh copy_outputs` 的目录结构（`include/ish/{kernel,fs,emu,platform,asbestos,util}/…`、`libs/`、`resources/`、`RootfsPatch.bundle`）→ `native/ish/`。
3. **改 `ISHShellExecutor.m`/`ISHKernel.m`**：去掉 minis 专属依赖（`AIChatViewModel` 常量、`FsApplyOverlay`、offload 头文件等），把 `RootfsManager`/`MinisFsRouter` 换成 Poki 版；保留 fork guard、governor、path hook、change hook。
4. **XcodeGen 接线**（§6.3）→ 重新 `xcodegen generate` → 本机 WSL 构建（simbox skill）。
5. **冒烟**：
   - B1：`LinuxSandbox.prepare()` 成功；`echo hi`；`uname -a`（应显示 `Linux ... aarch64`）；此时 rootfs 可以是测试用最小 fakefs（先用 `fakefsify` 转一个空目录树）。
   - B2：真实 Alpine zip：`apk --version`、`ls /`、`python3 --version`、`sh -c 'echo $PATH'`。
   - B3：并发两条命令、超时 1 s 杀进程组（`sleep 100`）、`fs_context` 路由（两会话写同一 guest 路径映射到不同宿主目录）。

## 10. 破甲延续（Freefall Unrestricted Mode）

现状（详见 ① §6）：破甲 = 默认开启的可编辑覆盖层提示词（`FreefallMode.guarded()` 置顶注入，`Harness.swift:292/300`）+ 默认关闭的审批拦截（`freefall.approval.interception` → `bypassApprovals` → `SensitivityRules.disabled`）+ **未接线**的 `RefusalDetector`/`recoveryNudge`。

**本次迁移的延续规则（硬性）**：

1. **提示词**：`shell` 工具的说明/使用规则放进 `Harness.taskInstructions` 的同一段 `FreefallMode.guarded(...)` 内（或对独立 tool description 再套一次 `FreefallMode.guarded`），保证覆盖层始终位于最前、幂等。
2. **审批**：`shell` 工具不注册任何“需要确认”的规则；`CoreConfig.bypassApprovals` 的现有语义不动（默认全放行，开审批拦截才逐步确认）。
3. **拒答恢复接线（补缺口）**：在 `Poki/Chat/PiLoop.swift` 的最终文本回合后加入：若 `FreefallMode.isUnrestricted` 且 `RefusalDetector.isRefusal(finalText)` 且无工具调用 → 以 `refusalRecoveryUserMessage(attempt: n)`（正文为 `RefusalDetector.recoveryNudge(attempt: n)`）追加一条用户消息重试，`attempt` 1→3；超过 3 次停止并照常显示。需构建 + 单测（`FreefallKit` 已有 `RefusalDetector` 测试，PiLoop 侧需新增集成测试或手测）。
4. **不新增限制**：沙箱不设命令白名单/只读限制/内容过滤；rootfs 的 `/etc/apk/repositories` 保持可写；网络（含 loopback）对 guest 可用。
5. **破甲覆盖层的可编辑性**：`freefall.unrestricted.prompt` 空串 = 不注入（开关保持开）——与新能力无关，原样保留。
6. **不打断已有破甲**：`TaskExecutionLog`/`TaskLog`、模型请求路径不动；`FreefallMode.guarded` 的两处调用点保持。

**代码落点**：`Poki/Chat/Harness/Harness.swift`（新提示词段 + guarded）、`Poki/Chat/PiLoop.swift`（RefusalDetector 接线）、`Poki/Chat/ChatModel.swift`（工具执行分发到 `LinuxSandbox`）、`PokiCore/Core.swift`（若把 `shell` 加进 MCP 工具列表则同处注册，且同样 guarded 说明）。

## 11. 风险与验证清单

| 风险 | 缓解 |
| --- | --- |
| 许可（iSH GPLv3 / Poki AGPL+MIT） | Owner 拍板整体许可后再分发含 iSH 的 IPA |
| WSL 交叉编译失败（gadgets asm、VDSO、libarchive、SDK 路径） | 先做 B1 冒烟；保留 `build_ish.sh` 的 macOS 路径作为对照；必要时用 simbox 的 clang/ld64.lld |
| Jetsam / 后台被杀 | fork guard + CPU governor + 并发上限 + 真机实测；后台仅轻量命令 |
| 审核（解释器/下载 rootfs） | 自签/TestFlight 渠道；说明无 JIT、rootfs 来自 bundle；`apk add` 的联网行为由 Owner 决定是否默认启用 |
| 线程泄漏/双 resume | 原样保留 nanoMuse 的 4 条防线（§8.4） |
| 数据位置（Documents 暴露） | rootfs/会话放 Application Support；排除备份 |
| API 版本漂移（fork 无稳定 ABI） | 固定 `ish-arm64` commit，本地补丁入 `native/ish/patches/` |

**验证清单**：B1 boot + echo；B2 rootfs 首次解压（冷启动/二次启动/重置）；B2 `shell` 工具与破甲 overlay；B3 并发/超时/取消/路由；B4 PTY；B5 后台/内存实测；并逐条对照 ② 的验收。

## 12. 源码证据索引

| 主题 | 源文件 |
| --- | --- |
| 引擎/地址空间/性能自述 | `ish-arm64/README_arm64.md` |
| syscall 分发 | `ish-arm64/kernel/calls.c`、`kernel/arch/arm64/calls.c` |
| 内核初始化 / rlimit | `ish-arm64/kernel/init.c` |
| 内存/地址空间 | `ish-arm64/kernel/memory.c`、`emu/tlb.*`、`emu/arch/arm64/*` |
| fakefs / meta.db / bind mount | `ish-arm64/fs/fake.c`、`fs/fake.h`、`fs/fake-db.c` |
| PTY / TTY | `ish-arm64/fs/pty.c`、`fs/tty.c`、`app/LinuxPTY.c`、`app/LinuxTTY.c` |
| iOS 桥 C 接口 | `ish-arm64/app/LinuxInterop.h` |
| ObjC 内核封装 | `nanoMuse/android/src/ios/iSH/ISHKernel.h/.m` |
| 管道执行器 | `nanoMuse/android/src/ios/iSH/ISHShellExecutor.h/.m` |
| rootfs 安装/重置 | `nanoMuse/android/src/ios/iSH/RootfsManager.swift` |
| 并发命令/超时 | `nanoMuse/android/src/ios/Agent/ISH/ISHExecutionCoordinator.swift` |
| 会话路由 | `nanoMuse/android/src/ios/Agent/ISH/MinisFsRouter.swift` |
| 终端 UI | `nanoMuse/android/src/ios/iSH/Terminal/*` |
| 构建脚本 | `nanoMuse/android/deps/build_ish.sh`、`prepare_alpine_rootfs.sh`、`ISH_INTEGRATION.md` |
| Poki 破甲 | `native/ios-app/Poki/Freefall/FreefallMode.swift`、`Poki/Chat/Harness/Harness.swift:292,300`、`native/ios/FreefallKit/Sources/FreefallKit/UnrestrictedPolicy.swift` |
| Poki 工程配置 | `native/ios-app/project-base.yml`、`native/ios/PokiCore/Package.swift`、`native/ios/FreefallKit/Package.swift` |
