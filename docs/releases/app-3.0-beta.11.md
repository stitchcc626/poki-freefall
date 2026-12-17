# PokiFreeFall 3.0 (build 11)

本次更新把 DSH 双向互联升级为独立的底部导航页面，并重新设计了页面与交互。

- **底部导航新增 DSH 页面**：Chat / Console / Files 之后新增 DSH 标签；右上角菜单「DSH 互联」也会直接切到该标签。
- **连接状态卡**：在线/连接中/离线状态、设备与最后活跃时间、DSH/手机/客户端统计、一键连接/断开、可展开的地址/端口/Token 设置。
- **会话体验**：卡片式 DSH 会话列表（运行中优先）、刷新与新建会话；微信式气泡会话详情（用户/DSH/工具消息）、实时刷新、底部输入与运行中停止按钮。
- **本机会话**：手机端 Poki 会话卡片列表，可直接切换（DSH 可通过 poki_app 工具反向控制）。
- **保留**：DSH 插件 `poki-dsh-bridge` 的局域网 WebSocket 协议、在线状态、双向会话同步、消息交互与核心控制能力。

## Assets

- `Poki-external-3.0-11.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 11`。
- `SHA256SUMS`：上述 IPA 的 SHA-256。
