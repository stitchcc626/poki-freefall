# nanoMuse → Poki 能力迁移 · ④ 实施与验证记录（Linux 沙箱接入 B1–B3）

> 日期：2026-12-17。环境：Windows + WSL（Ubuntu-22.04 注册名 / 24.04）+ simbox/x86sim 工具链 + 完整 Darwin SDK（Xcode 27.3）。
> 说明：本机无真机交互环境，**未在设备上运行**；验证到「交叉编译 + xcodebuild 链接成功 + 包内容检查」为止。

## 1. 产物清单

| 产物 | 位置 | 说明 |
| --- | --- | --- |
| iSH 头文件（62 个 .h） | `native/ish/include/ish/` | 由锁定提交 `3f6384c7` 的源码导出 |
| 静态库 | `native/ish/libs/{libish.a,libish_emu.a,libfakefs.a}` | arm64 Mach-O；libish 508,208 B / libish_emu（去重后重建）/ libfakefs 22,184 B |
| rootfs | `native/ish/resources/alpine-rootfs.zip` | 3,984,112 字节，523 个条目，`alpine-rootfs/data/` + `meta.db`（md5 `3d65d0d31f63c8f8073fe14fc064bc00`）；由锁定提交的 `fakefsify` 从 Alpine minirootfs 3.21.0 aarch64 生成 |
| VDSO | `native/ish/resources/libvdso.so.elf` | 3,072 字节 ELF aarch64 |
| RootfsPatch | `native/ish/resources/RootfsPatch.bundle/` | `manifest.plist` + `files/lib/{fetch-polyfill.js,wasm-polyfill.js}` |
| 本地补丁 | `native/ish/patches/0001-remove-duplicate-gadgets-from-bits.S.patch` | 见 §3.6 |
| ObjC 桥 | `native/ios-app/Poki/Linux/ISH/{ISHKernel.h,ISHKernel.m,ISHShellExecutor.h,ISHShellExecutor.m,CurrentRoot.h,CurrentRoot.m}` | 移植自 nanoMuse，删除 27 个 offload import 与 34 行 `*_offload_register()` 块 |
| Swift 层 | `native/ios-app/Poki/Linux/{LinuxRootfsManager,LinuxShellExecutor,PokiFsRouter,LinuxSandbox}.swift` | 新写 |
| 工具接线 | `Poki/Chat/Harness/Harness.swift`、`Poki/Chat/ChatModel.swift`、`Poki/Chat/PiLoop.swift` | `shell` 工具、说明段、拒答重试 |
| 工程接线 | `project-base.yml`、`Poki/Runtime/Poki-Bridging-Header.h` | 链接/资源/宏/头文件路径 |
| 许可 | `LICENSE`、`native/ish/LICENSE.iSH-GPL-3.0.md`、`native/ish/LICENSE.iSH-IOS` | GPLv3 兼容声明（iSH 为 GPLv3） |
| IPA（测试） | `D:\workspaces\deepseekworkspace\20261216_v1\output\Poki-external-3.0-2-linux.ipa` | 109,318,568 字节，SHA-256 `81680344d28268a7b46d68e6c0e3f5b1b789725c06a04ea4b6d12d15cd1298e9`，Info 3.0 (2)，arm64 无签名 |
| 契约 | `docs/nanomuse-port-contract.md` | 三个子任务的接口契约（原 `Poki/Linux/CONTRACT.md`，已移出源码树） |

## 2. 实现要点

### 2.1 ObjC 桥（Poki/Linux/ISH/）
- `ISHKernel.h/.m` 中 nanoMuse 的行业务 offload（FFmpeg、Photos、HealthKit…共 27 个）整套删除；`FsApplyOverlay()`/`CurrentRoot`、fork guard（`minis_fork_memory_guard`）、CPU governor、path translate hook、fakefs change hook、DNS（`refreshDns`/`configureDns`/`writeResolvConf`）、`sock_tmp_prefix`、TTY 驱动、`handleCommandOutputInternal` 均保留。
- `ISHShellExecutor` 原样移植（管道命令执行、reader 计数、过期 context 清理器、`killProcessGroup`、`finalizeTimedOutPid`）。
- 运行时 ObjC 类以 `ISHKernel.shared`（类属性）与 `ISHShellExecutor.executeExecutable(...)` 暴露给 Swift。
- 宿主目录仍用原字符串 `Library/MinisChat/dns`（nanoMuse 写法）；Poki 没有为此建目录的冲突（目录在 App 容器 Library 下）。

### 2.2 Swift 层（Poki/Linux/）
- `LinuxRootfsManager`：首次把 bundle 的 `alpine-rootfs.zip` 解到 `Application Support/Poki/LinuxRootfs.installing-<ts>`，校验 `data/` + `meta.db` 后同父目录 rename 成 `LinuxRootfs`，写 `.arch=aarch64`、`.rootfs-version=alpine-3.21.0-1`；旧目录删除失败时 move-aside 到 `.linux-rootfs-broken-<ts>`；排除 iCloud 备份；自研 ZIP 读取（`Compression`）。
- `LinuxShellExecutor`：async 包装 `ISHShellExecutor.executeExecutable`，单次 resume 守卫、超时 `killProcessGroup` + `finalizeTimedOutPid`、逐行回调、stderr 合并、非 0 退出码附注。脚本前缀：`mkdir -p /var/poki; cd /var/poki/workspace || cd /root`（与提示词一致），子 shell 把 fd0 指向 `/dev/null`。
- `PokiFsRouter`：每会话 `fs_context`（u64，从 1 起、幂等），`installPathTranslateHandler` / `installPathReverseHandler` 把 `/var/poki/{workspace,attachments,offloads,browser}` 路由到 `Application Support/Poki/LinuxSessions/<sid>/<bucket>/`；钩子内只查表不阻塞。
- `LinuxSandbox`（actor）：`prepare()`（install → `ISHKernel.boot(withRootPath:)` → 装 router 钩子）、`run(session:command:timeout:onLine:)`、`cancel(session:)`、`stopAll()`；并发上限 3，输出头 32KB+尾 32KB 截断；`didResetWhileBooted` 时抛 `.needsRelaunch`。

### 2.3 工具与破甲
- `Harness`：`toolSpecs` 非 split-view 分支增加 `shell`（`command: string` 必填，`timeout_ms: integer`），`taskInstructions` 追加 `linuxShellInstructions`（未再套 `FreefallMode.guarded`，覆盖层仍只由 `Harness.swift:292/300` 的 guarded 段置顶注入）。
- `ChatModel.performCall`：`case "shell"` → `await LinuxSandbox.shared.run(session: sessionID, command:timeout:)` → `PokiCore.ToolAnswer(isError: exitCode != 0 || timedOut)`。split-view 分支的默认拒绝（前置 switch）保持，即分屏下 `shell` 不可用。
- `PiLoop`：新增 `RefusalRecovery`，**仅在最终文本**且 `FreefallMode.isUnrestricted`、`RefusalDetector.isRefusal`、无工具调用时拦截（不调用 `onText`），以 `RefusalDetector.recoveryNudge(attempt:)`（attempt 1→3）作为新 user 消息重试；第 4 次照常显示；`maxTurns > 1` 的循环才启用（一次性辅助循环不受影响）；重试因 gate/异常未产生文本时回补暂存的拒答文本。
- 未新增任何审批/确认/白名单；`freefall.approval.interception` 默认关闭 → `SensitivityRules.disabled` 的现状不变。

### 2.4 工程接线（project-base.yml）
- `Poki` target sources 增加 `../ish/resources/{alpine-rootfs.zip,libvdso.so.elf,RootfsPatch.bundle}`（`buildPhase: resources`）。
- `HEADER_SEARCH_PATHS` 增加 `$(SRCROOT)/../ish/include` 与 `$(SRCROOT)/../ish/include/ish`（iSH 头既用 `ish/...` 也用 `fs/...` 形式互相引用）。
- `OTHER_CFLAGS = -DISH_INTERNAL=1 -DGUEST_ARM64=1 -DENGINE_ASBESTOS=1 -DKERNEL_ISH=1`（对应 nanoMuse 的 `GCC_PREPROCESSOR_DEFINITIONS`）。
- `OTHER_LDFLAGS` 增加 `-Wl,-force_load,.../libish.a`、`.../libish_emu.a`、`.../libfakefs.a`、`-lsqlite3`、`-lresolv`；`LIBRARY_SEARCH_PATHS` 增加 `$(SRCROOT)/../ish/libs`。
- 桥接头 `Poki/Runtime/Poki-Bridging-Header.h` 增加 `#import "../Linux/ISH/ISHKernel.h"` 与 `ISHShellExecutor.h`；`PokiTests` 的 HEADER_SEARCH_PATHS 同步加 ish 路径。

## 3. 构建问题与修复（按出现顺序）

1. **卡在 codex-voice 真编译**：`sync` 恢复未打桩的 `native/codex-voice/build.sh` 后预构建脚本开始编 codex-rs。修复：每次 sync 后执行 `wsl-build.sh stubcodex`（本机 IPA 既有的桩库降级）。
2. **`PokiFsRouter.swift:98`：`cannot call value of non-function type 'ISHKernel'`**：ObjC 类属性 `shared` 在 Swift 侧是 `ISHKernel.shared` 不是 `shared()`。已改 3 个文件（LinuxRootfsManager / LinuxSandbox / PokiFsRouter）。
3. **`fs/tty.h` not found（ISHShellExecutor.m / ISHKernel.m / CurrentRoot.m 扫描依赖时）**：iSH 头内部用 `"fs/..."`、`"emu/..."` 引用。修复：HEADER_SEARCH_PATHS 加 `ish/include/ish`。
4. **`emu/arch/x86/cpu.h` not found**：`emu/cpu.h` 用 `GUEST_ARM64` 选架构，ObjC 编译缺该宏。修复：`OTHER_CFLAGS` 加 `-DGUEST_ARM64=1`（及 ISH_INTERNAL/ENGINE_ASBESTOS/KERNEL_ISH）。
5. **链接：`res_9_ninit/nclose/getservers` 未定义**：ISHKernel.m 的 DNS 代码调用 Darwin 解析器符号。修复：`OTHER_LDFLAGS` 加 `-lresolv`（SDK 有 `libresolv.tbd`）。
6. **链接：`gadget_sxtw/uxtb/uxth/rev32` 重复定义**：锁定提交里 `math.S` 与 `bits.S` 都有同名 gadget；`gen.c` 对 one-source gadget 会再发一个打包操作数字（`rd | rn<<8 | sf<<24`），`math.S` 版本读取该操作数，`bits.S` 版本不读，属过时副本（`sxtw` 两份相同）。修复：本地补丁从 `bits.S` 删除这 4 段（`native/ish/patches/0001-…patch`），只重建 `libish_emu.a`（注意：重建必须带 `PATH=/home/simbox/ios-shim/bin:$PATH`，否则系统 clang 会把 `.S` 当 x86 汇编而失败）。
7. **执行器 `cd` 与提示词不一致**：提示词说从 `/var/poki/workspace` 开始，初版脚本是 `cd /root`。已改脚本为 `mkdir -p /var/poki; cd /var/poki/workspace 2>/dev/null || cd /root`。

## 4. 验证记录（实测）

- 锁定来源：nanoMuse `git ls-tree HEAD android/deps/ish` = `3f6384c70eefd1a370f121d3492a5f21f7767df9`（2026-08-23）。用该提交 + 现成 libapps/libarchive 子模块检出，在 WSL 以 meson 交叉编译（`-Dkernel=ish -Dengine=asbestos -Dguest_arch=arm64 -Dlog='' -Dlog_handler=nslog`）得到 `libish.a` / `libish_emu.a` / `libfakefs.a` 与 `vdso/arm64/libvdso.so.elf`。
- 架构校验：`file` → `Mach-O 64-bit arm64 object`（lib 成员）与 `ELF 64-bit LSB shared object, ARM aarch64`（VDSO）。
- rootfs：`fakefsify`（锁定提交，本机 native 构建）把缓存的 `alpine-minirootfs-3.21.0-aarch64.tar.gz` 转成 fakefs 并配置 `/etc/profile`、apk 源、`resolv.conf`、`inittab`、root shell；zip 523 条目，含 `alpine-rootfs/data/` 与 `alpine-rootfs/meta.db`。
- `xcodebuild build -project native/ios-app/PokiExternal.xcodeproj -scheme Poki -configuration Debug -destination 'generic/platform=iOS' … CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ENABLE_DEBUG_DYLIB=NO` → **BUILD SUCCEEDED**（第 5 次尝试；`BUILD_EXIT=0`）。
- 产物：`Poki.app/Poki` 230,782,904 字节（arm64 Mach-O）；包内 `alpine-rootfs.zip` 3,984,112 B、`libvdso.so.elf` 3,072 B、`RootfsPatch.bundle`（manifest + 2 个 js）；二进制字符串计数：`ISHKernel` 119、`ISHShellExecutor` 62、`/var/poki/workspace` 4、`alpine-rootfs.zip` 3、`linuxShellInstructions` 7、`Freefall Unrestricted Mode` 2；符号含 `+[ISHKernel shared]`、`-[ISHKernel bootWithRootPath:]`、`-[ISHKernel configureDns]` 等。
- IPA：`output/Poki-external-3.0-2-linux.ipa` 109,318,568 字节，SHA-256 `81680344d28268a7b46d68e6c0e3f5b1b789725c06a04ea4b6d12d15cd1298e9`；`Info.plist`：3.0 / 2 / `nz.zheha.pokifreefall`；无签名（`CODE_SIGNING_ALLOWED=NO`）。
- 需注意：本次构建沿用了本机既有降级——codex-voice 为桩库、MLX 本地模型不可用（与 3.0-2 IPA 一致）；x86Sim 对 App Intents 元数据给出既有警告（App Shortcuts 不注册），不影响构建。

## 5. 未验证 / 已知限制

- **未在真机运行**：kernel boot（`mount_root` / `become_first_process` / device nodes / procfs / devpts / DNS / fork guard）、`shell` 工具执行、`/var/poki/workspace` 路由、rootfs 首次解压，均未在设备上实测；本次只验证到编译、链接与包内容。
- `PiLoop` 拒答重试、`Harness` 新工具/提示词、`LinuxSandbox` 的并发/超时逻辑未跑单元测试或真机测试；仅通过编译。
- `reset(keepUserData:)` 备份的 guest `/root` 拷回后不重建 meta.db 行（子代理报告已注明）；未实测。
- 首次解压（约 4 MB zip）在 actor 执行器线程同步进行，可能短暂占用一个协作线程。
- iSH 源码 `bits.S` 的 4 个重复 gadget 为本地补丁；若后续升级 iSH pin，需确认上游是否已修复并保留/撤回该补丁。
- `Library/MinisChat/dns` 宿主目录名与 `BROWSER=/usr/local/bin/minis-open` 环境变量仍是 nanoMuse 字符串（Poki 无对应脚本；`/usr/local/bin/minis-open` 不存在时 `shell` 里调用 `$BROWSER` 会失败，属低风险）。
- 许可：iSH 为 GPLv3（+LICENSE.IOS），已加入 `native/ish/LICENSE.iSH-*` 与 `LICENSE` 附录说明；分发含 iSH 的二进制需整体遵守 GPLv3（上游 AGPL 声明保留）。

## 6. 复现命令（WSL）

```bash
# 1) iSH 源码（已在本机 /home/simbox/projects/ish-pinned，锁定提交 3f6384c7）
#    交叉编译（带 shim PATH）:
export PATH=/home/simbox/ios-shim/bin:$PATH
meson setup build-ios --cross-file build-ios/ios-cross.txt --buildtype=release -Db_ndebug=true -Dlog='' -Dlog_handler=nslog -Dkernel=ish -Dengine=asbestos -Dguest_arch=arm64
ninja -C build-ios libish.a libish_emu.a libfakefs.a vdso/arm64/libvdso.so.elf
# 2) rootfs: build-native/tools/fakefsify <alpine-minirootfs-3.21.0-aarch64.tar.gz> out/alpine-rootfs && zip -qr alpine-rootfs.zip alpine-rootfs -x '*.db-shm' -x '*.db-wal'
# 3) 工程同步 + 生成 + 构建:
bash /mnt/d/workspaces/deepseekworkspace/20261216_v1/scripts/wsl-build.sh sync
bash /mnt/d/workspaces/deepseekworkspace/20261216_v1/scripts/wsl-build.sh stubcodex
bash /mnt/d/workspaces/deepseekworkspace/20261216_v1/scripts/wsl-build.sh xcodegen && bash .../wsl-build.sh xcodegen2
bash /mnt/d/workspaces/deepseekworkspace/20261216_v1/scripts/wsl-build.sh build3   # → BUILD SUCCEEDED
bash /mnt/d/workspaces/deepseekworkspace/20261216_v4/package_linux_ipa.sh       # → output/Poki-external-3.0-2-linux.ipa
```
