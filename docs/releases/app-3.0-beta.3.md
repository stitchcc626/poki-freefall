# PokiFreeFall 3.0 (build 3)

- 内置 Linux 沙箱：移植 nanoMuse 的 iSH-ARM64（OpenMinis/ish-arm64，锁定提交 3f6384c7）用户态 Linux 环境与 Alpine 3.21 aarch64 rootfs（bundle 内 `alpine-rootfs.zip`，首次启动解压到 `Application Support/Poki/LinuxRootfs`，带 `.arch` / `.rootfs-version` 校验与失败 move-aside 重装）。
- 新工具 `shell`：`{command, timeout_ms}`，在会话 Linux 工作区 `/var/poki/workspace` 运行；默认超时 300 秒、上限 1800 秒；stderr 合并进输出并按 64 KB（头 32 KB + 尾 32 KB）截断；并发上限 3；超时或取消按进程组终止；非零退出码与超时按错误返回。
- 会话文件路由：`/var/poki/{workspace,attachments,offloads,browser}` 通过 iSH fakefs 的 `fs_context` 路径钩子映射到 `Application Support/Poki/LinuxSessions/<sid>/`；`/var/poki` 基础目录在首条命令时创建。
- 内存与性能：保留 nanoMuse 的 fork 内存守卫（按设备 RAM 与 `phys_footprint` 缩放）、后台 CPU governor 与 CPU 节流。
- 破甲延续：Linux shell 说明并入 `FreefallMode.guarded(...)` 的系统提示（Unrestricted Mode 覆盖层仍位于最前）；不新增确认或白名单；`PiLoop` 接入 `RefusalDetector` / `recoveryNudge`（最多 3 次重试，仅针对最终文本、仅 `maxTurns > 1` 的循环）。
- 许可：引入 iSH-ARM64（GPLv3 + LICENSE.IOS）；含 iSH 的二进制整体按 GPLv3 分发；上游 AGPL-3.0-only 声明保留（见 `LICENSE` 与 `native/ish/LICENSE.iSH-*`）。
- 保留 build 2 的全部功能（OpenCode 全量模型、任务日志设置、默认操作提示词、自定义实时语音、项目镜像）。

## Assets

- `Poki-external-3.0-3.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 3`。
- `SHA256SUMS`：上述 IPA 的 SHA-256。

已安装 3.0 (2) 的设备可在 Settings › Signing & Updates 检查到本更新并下载。
