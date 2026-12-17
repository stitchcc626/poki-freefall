# PokiFreeFall 3.0 (build 13)

本次更新为 DSH 内嵌聊天增加附件上传，并修复 DSH 消息流被内部系统消息/工具日志淹没的问题。

- **DSH 聊天支持上传图片/文件**：输入框左侧新增回形针菜单，可从照片图库选择图片或选择文件；图片自动压缩后作为图片内容块发送，其他文件经 DSH 文件上传服务换取 receipt 后随 prompt 发送；支持附件条移除、5 MB 单文件/7 MB 合计/6 个文件上限与错误提示。
- **修复系统/内部消息泄漏**：DSH 的子代理完成通知（subagent-settled）、运行上下文、团队消息、待办提醒等合成 user/message 不再作为“你”的气泡显示；仅真人输入与 DSH 回复进入聊天流。
- **长会话可读性**：DSH 会话读取窗口扩到 500 条原始事件，并只保留最近 12 条工具调用与 8 条工具结果，工具日志不再把真人提问挤出窗口；附件-only 消息显示为 `[附件]`。
- **插件 1.1.1**：`dsh.message.send` 支持 `files` 字段；单条消息帧上限提升到 10 MB；`scripts` 与 README 同步更新。

## Assets

- `Poki-external-3.0-13.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 13`。
- `SHA256SUMS`：上述 IPA 的 SHA-256。
