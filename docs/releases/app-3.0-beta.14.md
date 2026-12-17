# PokiFreeFall 3.0 (build 14)

本次更新让 DSH 内嵌聊天的工具信息不再刷屏：默认只显示真人消息与 DSH 回复，工具调用折叠成一条摘要；同时包含 build 13 的附件上传与内部消息过滤。

- **工具调用折叠**：DSH 聊天默认只显示你与 DSH 的对话；所有工具调用折叠为一条「已调用 N 个工具」轻量胶囊，点开才显示工具名首行，不再平铺 run_code 源码与工具输出。
- **上传文件/图片**：DSH 聊天输入框左侧回形针可选「照片图库」或「文件」，支持附件条移除、发送与失败重试；图片自动压缩为图片内容块，其他文件经 DSH 文件上传服务换取 receipt 后随 prompt 发送（单文件 ≤5 MB、合计 ≤7 MB、最多 6 个）。
- **消息流更干净**：DSH 子代理完成通知、运行上下文、团队消息、待办提醒等合成 user 消息不再作为“你”的气泡出现；仅真人输入与 DSH 回复进入聊天流。
- **长会话可读性**：读取窗口扩到 500 条原始事件，仅保留最近少量工具调用/结果，真人提问不再被工具日志挤出。

## Assets

- `Poki-external-3.0-14.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 14`。
- `SHA256SUMS`：上述 IPA 的 SHA-256。
