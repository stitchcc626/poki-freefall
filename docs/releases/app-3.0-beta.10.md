# PokiFreeFall 3.0 (build 10)

本次更新新增 **DSH 双向互联**：通过本机电脑的 DeepSeek Harness（dsh）插件 `poki-dsh-bridge`，把 iPhone 上的 Poki 与电脑端 dsh 连接起来，实现双向在线状态、会话同步、消息交互与核心控制。

- **DSH 互联客户端**：右上角菜单新增「DSH 互联」；填写电脑地址、端口与 Token 后通过局域网 WebSocket 主动连接 DSH，自动重连与心跳。
- **在线状态**：手机端显示 DSH 在线/离线/连接中；电脑端通过 `poki_bridge_status` 与 `poki_app action=status` 感知手机 App 在线状态与设备信息。
- **会话同步**：手机端可列出并打开电脑 DSH 的会话与消息；电脑端可通过 `poki_app` 列出、读取手机端 Poki 会话。
- **交互**：手机端向 DSH 会话发送消息（或新建 DSH 会话）并读取回复；电脑端向手机端会话发送消息并读取回应。
- **控制**：手机端可停止 DSH 正在运行的任务；电脑端可停止手机端任务、切换 iOS 自动化/沙盒/AI 自主决定模式、切换手机端会话。
- **插件化交付**：DSH 插件包 `poki-dsh-bridge` 含 `package.json`、`cordis.patch.yml`、WebSocket 服务、JSON 协议、`poki_app`/`poki_bridge_status` 工具、安装与卸载说明；卸载后端口与定时器随插件上下文释放。
- **前置调研**：参考了 `dsh-ios-gateway`、`dsh-phone-bridge`、`dsh-mobile`、`dsh-plugin-pocket` 等方案，采用原生 App + 局域网 WebSocket + Token 鉴权路线，并补齐反向控制与在线状态。

## Assets

- `Poki-external-3.0-10.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 10`。
- `SHA256SUMS`：上述 IPA 的 SHA-256。
