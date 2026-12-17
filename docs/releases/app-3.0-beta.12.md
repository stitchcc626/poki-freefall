# PokiFreeFall 3.0 (build 12)

本次更新把 DSH 互联页做成可直接聊天的界面，并重做聊天记录入口与首页聊天视觉。

- **DSH 互联页内嵌聊天**：选中会话即可直接对话（用户/DSH/工具气泡、输入框、发送中与失败重试、运行中停止、会话切换与新建）；系统提示词与系统事件不再出现在消息流中。
- **侧边栏统一记录**：远端 DSH 与「本机记录」分组展示，DSH 胶囊/在线点/运行点清晰区分，点击远端会话直接进入 DSH 聊天。
- **首页新增「远端 DSH」选项**：模式菜单（iOS 自动化 / 沙箱 / AI 决定 / 远端 DSH）选择远端 DSH 后，发出的消息直接进入 DSH 会话。
- **首页聊天视觉优化**：更舒适的气泡、行距与排版，工具/思考步骤折叠为次级卡片，任务卡头部不再与消息重叠。
- **效果图与 HTML 预览**：附带 4 张 AI 页面效果图与对应可交互 HTML 预览（dsh-chat / sidebar / home-mode / home-chat）。

## Assets

- `Poki-external-3.0-12.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 12`。
- `SHA256SUMS`：上述 IPA 的 SHA-256。
