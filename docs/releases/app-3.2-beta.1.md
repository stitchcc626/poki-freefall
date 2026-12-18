# PokiFreeFall 3.2 (build 1)

迭代 1（质量门与凭据）：来自 2026-12-19 全项目审计的 6 条 P1 修复。

## 新增与修复

- **DSH 长会话更稳**：消息 identity 改用稳定的 seq（不再用数组下标），会话每 1.7 秒刷新时不再整列表重建；工具组展开状态保持，新消息胶囊与滚动按差值判断，切会话不误报。
- **运行中也能发消息**：DSH 任务运行中，发送按钮与停止按钮并存，Enter 直接发送（按 DSH 的排队语义进入队列）。
- **PokiCore 测试套件修复**：决策门（proceed）与修正问题分别计数，测试不再因「被询问两次」误报；测试中的强解包改为可读的断言失败。全套 507 个用例跑完无崩溃。
- **打包脚本会真的失败**：IPA 内缺少 LaunchScreen/Assets.car/alpine-rootfs 等资源，或 Info.plist 版本与文件名不符时，脚本以非零退出。
- **验证脚本会真的失败**：GitHub 下载的 SHA-256 与 Release 的 SHA256SUMS 不符时以非零退出；期望值不再硬编码。
- **Gitee 脚本令牌治理**：令牌改由 GITEE_TOKEN 环境变量提供，API 使用 Authorization 头，不再出现在命令行参数、URL 查询串与日志中。

## Assets

- `Poki-external-3.2-1.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.2`，`CFBundleVersion = 1`。