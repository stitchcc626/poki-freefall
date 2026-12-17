# DSH ↔ Poki 双向互联（3.0 build 10）

## 1. 前置调研
- 官方说明：DeepSeek Harness（`deepseek-ai/deepseek-harness`，"Everything is a Plugin"），Host 插件通过 package.json 的 `dsh.bundle.patch` 插入 Cordis 行；宿主提供 `sessionController`（list / events / prompt / cancel / create / rename）、`tools` 注册、`agents` 等能力。
- 同类方案：
  - `Richard-He-happy/dsh-ios-gateway`：反代 DSH Web GUI 给 iOS Safari/PWA，自动发现回环端口、注入 cookie、WebSocket 透传、移动端布局；借鉴其“插件随 DSH 生命周期启停”和 WS 透传思路。
  - `LkTheCatice/dsh-phone-bridge`：局域网 HTTP + 应用层加密桥，iPhone 遥控 DSH，含会话/工具/问答、配对串；借鉴配对 token、会话分组与安全注意事项（不做公网映射）。
  - `chaochenhao2/dsh-mobile`：DSH Host 插件（HTTP + SSE）+ SwiftUI App，`/api/health`、`/api/sessions`、`/api/session/:id`、`/prompt`、`/cancel`；借鉴接口分层与转录折叠（user/assistant/tool）。
  - `footfungus2/DSH-mobile`：局域网 REST 桥（`:8328`）+ iOS 客户端，会话、模型、附件；借鉴最小 REST 表面和本机监听说明。
  - `SuperJieLab/dsh-mobile`、`Huakira/dsh-plugin-pocket`：Tailscale / authenticated JSON/WebSocket 的移动桥，证明“插件监听 + 手机主动连接”是成熟路线。
- 本项目选择：原生 Poki App + 局域网 WebSocket + Token 鉴权（未选 Web 反代或 Tailscale 依赖），并补齐**双向对等**能力：手机可控制 DSH，DSH 也可通过 `poki_app` 工具控制手机。

## 2. 架构与协议
- DSH 插件 `poki-dsh-bridge`（零 npm 依赖）：`node:http` 起 `0.0.0.0:48765`，手写 RFC6455 WebSocket 服务；`GET /health` 探活；`/ws?token=` 鉴权；`ctx.get('sessionController')` 调真实 DSH 会话；注册 `poki_app` 与 `poki_bridge_status` 工具；`ctx.effect` 负责卸载清理。
- iOS 端 `Poki/Chat/Bridge/DSHBridge.swift` + `DSHBridgeView.swift`：`URLSessionWebSocketTask` 连接、hello/心跳/自动重连、请求关联、`app.*` 反向请求处理；右上角菜单「DSH 互联」提供配对、在线状态、DSH 会话列表/详情、发消息/停止、本机会话列表。
- 协议 v1 权威文档：插件包 `docs/protocol.md`（工作区 `bridge-protocol.md`）。统一信封 `{v,type,id,method,payload,replyTo,ok,error}`。
- App→DSH：`hello`、`ping`、`dsh.status`、`dsh.sessions.list`、`dsh.session.get`、`dsh.message.send`、`dsh.session.new`、`dsh.task.stop`、`dsh.session.rename`。
- DSH→App：`app.status`、`app.sessions.list`、`app.session.get`、`app.message.send`、`app.task.stop`、`app.mode.set`、`app.mode.get`、`app.ping`。
- 在线状态：App 收到 `hello_ack` / pong 即判定 DSH 在线，连接关闭/错误即离线并自动重连；DSH 在连接 hello 后标记 App 在线，45 秒无心跳超时断开并广播 `bridge.presence` 离线。

## 3. 安装与卸载
安装与卸载的完整步骤见插件 README（`poki-dsh-bridge/README.md`）：
- 官方：DSH `plugin_manager install_bundle`（本地目录）或 Plugins → Add plugin；卸载 `remove_bundle` 或插件管理页卸载。
- 本机 fallback（DSH 自带 pnpm 缺失时已实测）：profile node_modules 建 junction + profile `cordis.patch.yml` 追加 `id: poki-bridge` insert 行，保存即热加载；卸载删除该行与 junction。
- 配对信息：`~/.dsh/poki-bridge.json`（`host/port/token/updatedAt`）或工具 `poki_app action=pairing`；Windows 防火墙需放行 TCP 48765（本轮已加规则 `Poki DSH Bridge TCP 48765`）。

## 4. 验证记录
### 4.1 插件协议自测（node test/ws-test.mjs）
- 26 步全绿：导出/工具/配对文件、/health、未授权 401、pairing/status、离线快速失败、连接与 presence、hello、ping、dsh.status、会话列表排序、session.get 与 8KB 截断、session.get 错误、message.send、空 sessionId 新建、session.new、task.stop、rename、未知方法、poki_app 全部 action、原始帧鉴权/分片/ping-pong/close、未掩码/超大帧拒绝、断开离线、controller 缺失、dispose 清理。
### 4.2 真实 DSH 插件联调（电脑端真实 + Node 模拟 iPhone 端）
- 安装：本机 profile 热加载成功，`/health` 返回 `{ok:true,dshOnline:true}`；SDK 出现 `poki_app`、`poki_bridge_status`；`poki_bridge_status` 显示 `dshSessions:469`。
- 在线状态：模拟端 hello 后 `/health.appOnline=true`、`poki_bridge_status.appOnline=true`、`poki_app status` 返回 `deviceName: Mock iPhone`；断开后分别变为 false、`clients:0`，`poki_app sessions` 返回 `{ok:false,error:{code:'offline'}}`。
- 会话同步（手机→DSH）：模拟端 `dsh.sessions.list` 返回 200 个顶层会话；`dsh.session.get` 读到真实消息（5 条）；`dsh.session.new` 创建 `session-05afa329-...`。
- 交互（手机→DSH）：`dsh.message.send` 发送 `Bridge verification: reply with exactly PONG and nothing else.`，约 6 秒后 `dsh.session.get` 收到 assistant 文本 `PONG`。
- 控制（手机→DSH）：`dsh.task.stop` 返回 `{accepted:true}`。
- 会话同步（DSH→手机）：`poki_app action=sessions` 经模拟端返回 2 个模拟会话（含 `mock-session-1` `Mock Poki session`）；`action=read sessionId=mock-session-1` 返回 2 条消息。
- 交互（DSH→手机）：`poki_app action=send {sessionId:'mock-session-1',message:'Ping from DSH'}` 返回 accepted；模拟端日志记录收到 `app.message.send` 并生成 `ECHO_FROM_MOCK_APP: Ping from DSH`。
- 控制（DSH→手机）：`set_mode sandbox`→`get_mode sandbox`；`set_mode auto`→`get_mode auto`；`stop` 返回 accepted；模拟端日志逐条记录 `app.mode.set/get`、`app.task.stop`。
- 上述为“电脑端真实 DSH + 模拟 iPhone 端”的协议级联调；真实 iPhone 实测见下节。
### 4.3 真实 iPhone 真机验证（build 10 / build 11）
- 连接：真实 iPhone 更新到 3.0 build 10，经 WebTunnel 公网隧道连接本机 DSH（本地 48765）；`poki_bridge_status` 显示 `appOnline:true, clients:1, deviceName:"iPhone", appVersion:"3.0 (10)"`。App 端显示 DSH 在线（`hello_ack` 后状态为 online）。
- 会话同步 DSH→手机：`poki_app action=sessions` 返回真实手机 4 个会话（当前 `cb3de635…`「芜湖今日天气」等，含 current/kind/live/updatedAt）；`action=read sessionId=cb3de635…` 返回真实消息（assistant/user/tool）。
- 交互 DSH→手机：`poki_app action=send` 发送“只回复 DSH_BRIDGE_OK，不执行其他操作”，约 3 秒后 `action=read` 看到 assistant 回复 **DSH_BRIDGE_OK**。
- 控制 DSH→手机：`set_mode sandbox` → `get_mode sandbox` 生效；发送 `sleep 60` 任务后 `status.app.running=true`，`action=stop` 返回 accepted，随后 `running=false`，会话出现「已停止。」；最后恢复 `mode=auto`。
- 交互/同步 手机→DSH：用户在手机 DSH 互联中刷新并打开 DSH 会话、点「新建 DSH 会话」，发送 `PHONE_BRIDGE_OK` 并收到 DSH 回复（用户确认）。
- 协议级手机→DSH 控制（dsh.session.new、dsh.message.send 收到真实模型 `PONG`、dsh.task.stop）由 4.2 的真实 DSH + 模拟端覆盖，App 端调用同一方法。
- **build 11 改版**：新增底部导航第四项「DSH」（Chat / Console / Files / DSH）；页面重做为状态卡 + 分段切换 + 卡片会话列表 + 气泡详情；真实 iPhone 更新到 3.0 (11) 后用户确认页面显示正常且 DSH 在线；`poki_app status` 显示 `appVersion:"3.0 (11)", appOnline:true`。

## 5. 已知限制
- 明文 ws:// + token（仅可信局域网）；不支持附件/流式推送（App 通过轮询 session.get 刷新详情）；DSH→App 多连接时只发给首个已 hello 连接；dshVersion 可能为 unknown。

## 6. 插件 1.1.0 优化（2026-12-17 晚）

### 6.1 界面与体验
- 新增 DSH Web 客户端 `client.js`（`dsh.client` 声明，`settings.section` 注册）：「设置 → Poki 手机桥」面板。
- 面板内容：DSH 在线 / App 在线徽标，已连接设备数、手机名与 App 版本、DSH 会话数、请求/失败/运行时长；配对信息卡（监听地址、局域网地址下拉、Token 打码/显示/复制、复制地址、复制 ws 地址、轮换 Token、断开所有客户端、配对文件路径）；模型工具说明；最近活动（时间、方向、方法、耗时、详情/来源 IP）。
- 配对地址排序：优先 192.168/10/172.16 私网并偏向 Wi-Fi/以太网，YouTu/WSL 等虚拟网卡靠后；真机截图显示默认 `192.168.0.200:48765`。
- 插件元数据：locale 描述补全能力/使用/安全/限制；`docs/DETAIL.md` 改为规范的单图详情，`docs/DETAIL.zh.md` 与 `docs/preview.svg` 新增。

### 6.2 后端健壮性与可观测性
- 内存环形活动日志最近 80 条（连接/hello/断开/手机→DSH 方法/DSH→手机请求），记录耗时、结果码、来源 IP，不记录消息正文与 token；插件重载后清空。
- 统计：`stats`（startedAt、totalConnections、totalRequests、failedRequests、totalAppRequests、totalAppFailures、methods），`poki_bridge_status` 附带上报（connections/requests/failed/appRequests/appFailures/uptimeMs）。
- 限流：每连接每秒最多 120 个请求，超出返回 `{code:"busy"}`。
- 多设备：`pickAppConn` 在多个已 hello 且心跳未超时的连接中选择 `lastSeen` 最新者；断开后 `refreshStateFromClients` 切换到下一个；`hello` 记录设备名/版本、断开保留最后设备信息。
- Token 轮换：`rotateToken` 生成新 24 字节 base64url token、写回 `~/.dsh/poki-bridge.json`、断开所有客户端；旧 token 立即失效。`disconnectApps` 断开全部客户端（App 持有有效 token 时自动重连）。
- DSH 同源面板路由（经 `connection.requestRejection` 鉴权）：`GET /poki-bridge/status`、`/pairing`、`/activity`，`POST /poki-bridge/action`（`rotate-token`/`disconnect-apps`/`refresh`）。

### 6.3 安装 / 卸载 / 体检脚本
- `scripts/install.ps1`：创建/校正 profile `node_modules\poki-dsh-bridge` junction（不覆盖真实目录），备份 `cordis.patch.yml`，去除旧的手工块并写入受管 `# >>> poki-dsh-bridge` insert 块（含 `managed-at` 时间戳以触发热重载）；重复执行幂等。
- `scripts/uninstall.ps1`：删除受管块并备份，仅移除 junction（不删除源目录）；`-DeletePairing` 可删除配对文件。
- `scripts/doctor.mjs`：检查 Node 版本、包文件、`dsh.client` 声明、配对文件/Token、`/health`（DSH 在线）、profile patch 与 junction；本次实跑 `DOCTOR_OK`。

### 6.4 验证
- 自动化：`node test/ws-test.mjs` → **ALL TESTS PASSED (28 steps)**；新增面板步骤覆盖 `/poki-bridge/status|pairing|activity`、401 鉴权、活动不含 token、`rotate-token` 后旧 token 被拒绝且新 token 可重连并写回配对文件；修正测试 mock 的 `ctx.effect` 以收集全部 disposer。
- 真实 DSH：profile patch 规范化后热加载，插件 `/health` 显示 `version:"1.1.0"`、`appOnline:true`、`clients:1`；设置面板在真实桌面 DSH 中打开并截图确认状态卡、配对卡（默认 192.168.0.200:48765）、模型工具、最近活动（手机→DSH `dsh.sessions.list`、hello iPhone · app 3.0 (11)、连接）。
- 真实 iPhone 回归（3.0 (11)，插件重载后自动重连）：`poki_app status` 在线、设备 iPhone；`sessions` 返回 5 个真实会话；`set_mode sandbox`/`get_mode`、`sleep 20` 运行中 `stop` 后 `running=false`、恢复 `auto`；空闲后发送短消息约 12 秒内收到 assistant 回复 `BRIDGE_V11_OK`。
- 说明：本次未执行 `rotate-token` 于真实配对环境（会断开真实 iPhone 并要求重新扫码/填 Token；已在自动化测试覆盖）；真实 DSH 面板点击「轮换 Token」「断开所有客户端」的 UI 按钮未逐一实际点击。
- 真实卸载/重装：`uninstall.ps1` 删除受管 insert 行与 junction 后，`http://127.0.0.1:48765/health` 连接失败（端口关闭）；`install.ps1` 重新创建 junction、写入受管块后 `/health` 返回 1.1.0 且 `appOnline:true, clients:1`（真实 iPhone 自动重连）；`doctor.mjs` 输出 `DOCTOR_OK`。

## 7. 3.0 build 12–14：DSH 内嵌聊天、内部消息过滤、附件上传与工具折叠

### 7.1 build 12（2026-12-18）
- DSH 标签改为内嵌聊天工作区：会话切换/新建、用户/DSH 气泡、发送中/已发送/失败重试、运行中停止、自动轮询；配对与本机会话移入设置页。
- 侧边栏统一记录：`远端 DSH` 分组（DSH 胶囊、在线/运行点、刷新、点击进入 DSH 聊天）与 `本机记录` 分组（保留按天分组的本地会话）；首页模式菜单新增 `远端 DSH`（`ChatMode.remoteDSH`），选中后发送的消息切到 DSH 标签并走 `sendFromHome`。
- 首页聊天视觉：`MessageBubble` 调整行距/内边距与送达状态，`TaskCard` 折叠态改为显式 VStack 修复头部与步骤重叠，`HomePage` 在对话出现时隐藏以防叠层；新增 `isSystemPromptLeak`/`sanitizedTaskTitle` 过滤系统提示词标签与异常任务标题。
- 真机：用户确认 build 12「基本正常」；随后反馈截图显示 DSH 消息流混入子代理完成通知（大蓝用户气泡）与大量工具输出，转入 7.2 修复。

### 7.2 消息流过滤（插件 1.1.0 热修，2026-12-18）
- 根因：DSH `user/message` 带 `source`，真人输入为 `kind: 'user'`；子代理完成通知为 `subagent-settled`，运行时上下文/团队消息/待办提醒/代理消息等也是合成 user 消息；旧日志无 source 时还可能用固定前缀帧。
- 插件 `convertRecords` 仅保留 `source.kind === 'user'`（或 source 缺失且不是已知合成帧）的 user 消息；`assistant` 与 `tool` 不变。附件-only 用户消息显示为 `[附件]`。
- 长会话：`dsh.session.get` 读取最多 500 条原始事件，并只保留最近 12 条 `tool-call` 与 8 条 `tool-result` 后再按 `maxMessages` 裁剪，避免工具事件把真人提问挤出窗口。
- 验证：真实当前会话 probe 在 120 条窗口从「user 0 / tool 103 / assistant 17」变为「user 3 / tool 20 / assistant 97」，`SYNTHETIC_USER_LEAKS 0`；用户确认 DSH 聊天流「基本正常」，剩余诉求为上传文件与工具代码暴露过多。

### 7.3 build 13（附件上传，2026-12-18）
- 协议扩展（向后兼容）：`dsh.message.send` 增加可选 `files: [{name, mediaType, data(base64)}]`；`text` 可为空。图片（`image/png|jpeg|webp|gif`）作为 DSH prompt 的 `image` 内容块；其他文件由插件调用真实 DSH `ctx.fileUploads.uploadStream({sessionId, name, data})` 换 `receiptId`，作为 `file` 内容块与文本一起进入同一 prompt。单文件 ≤5 MB、最多 6 个、单帧 ≤10 MB。
- iOS：DSHBridge 增加 `DSHAttachment` 与 `sendToDsh(_:sessionId:files:)`（有附件时超时 45s）；DSHBridgeView 增加回形针菜单（照片图库/文件）、附件条、错误条、发送/失败重试、单文件/合计/数量限额；照片压缩为 JPEG（最长边 1600、质量 0.72）。
- 自动化：`node test/ws-test.mjs` → ALL TESTS PASSED (29 steps)，新增 mock `fileUploads` 用例验证文本文件上传 receipt、图片 base64 内容块、仅附件消息、空/非法输入拒绝。
- 真实 DSH 上传链路：通过桥 WebSocket 新建会话，上传仅含暗号的 `secret.txt` 并让 DSH 读取回复；DSH 实际调用工具读到文件，assistant 回复 `MANGO-7319`，`UPLOAD_CHAIN OK`。
- 发布：build 13 IPA 118,378,651 B，SHA-256 `2515aecab6dd85ac47b30c8c34c5426218c5cbdd9065d0b565090a9b72f0a281`；GitHub Release 486734016 / Gitee 1469761；Gitee 清理 `app-3.0-beta.7` 旧附件。

### 7.4 build 14（工具折叠，2026-12-18）
- 用户反馈回形针菜单可打开，但「暴露工具很多代码不好看不友好」。DSHBridgeView 将工具消息从默认对话流移出：默认只显示 user/assistant；所有工具折叠为一条「已调用 N 个工具」胶囊，点开仅显示最近工具的压缩名称（截断首行、去掉参数/代码主体），不展示 run_code 全文。
- build 14：xcodebuild BUILD SUCCEEDED；IPA `Poki-external-3.0-14.ipa` 118,398,985 B，SHA-256 `545d0c767ec87866d2e46e2610513e0a1106d18ec73d24217efbc51a689122c8`；Info 3.0 (14)，ReleaseNotes 20 条；GitHub Release 486892315（IPA+SHA 上传成功）；Gitee Release 1469955 创建后曾因 API SSL EOF 缺附件；后续删除最旧 `app-3.0-beta.8` 附件（116,481,263 B，配额 929,947,840→813,466,577 B）后补传 part1 60,000,000 B、part2 58,398,985 B、SHA256SUMS 91 B（占用回到 931,865,653 B）；实际下载拼接校验大小 118,398,985 B、SHA-256 与本地 IPA 一致（GITEE_DOWNLOAD_SHA_OK）。真机验证：用户更新到 3.0 (14) 后确认工具折叠正常、回形针上传文件/图片正常，DSH 收到并回复（上传了 `photo-1797528841-1.jpg` 等）。
