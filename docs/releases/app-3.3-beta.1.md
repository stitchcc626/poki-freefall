# PokiFreeFall 3.3 (build 1)

迭代 2–6：桥接协议加固、iOS 并发与安全、UI 性能与本地化、发布工程化、打磨与文档。

## 新增与修复

- **DSH 桥接更稳更安全**：回复校验来自目标连接（防跨连接伪造）、卡片按 rev 合并并处理关闭事件、写路径背压、续帧合并限额、未握手连接超时与连接上限、全局限流；8 个大请求的内存占用从 24.3 MB 降到 0.12 MB。
- **iOS 并发与安全**：取消与超时真正生效（取消后约 1 ms 返回，50 ms 超时 0.051 s 返回）；决策端点用数值网段判断「本地」，`http://10.evil.com` 不再被当成内网；JSON 非有限数不再静默变 null；DSH 令牌迁移到 Keychain、改用 Authorization 头、默认 wss（局域网明文需显式 ws:// 并提示）。
- **UI 性能与本地化**：DSH Markdown 解析带缓存、附件先查大小再读、图片解码移出主线程、切换标签不丢草稿、输入框可一键清空；本地化三语（英/简中/繁中）100% 覆盖。
- **打磨**：Deadline 取消竞态与残留定时器、RelayCheck 等待队列与子进程、命令流引号解析与缓冲上限、限流统计口径、上传文件名清洗等。

## Assets

- `Poki-external-3.3-1.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.3`，`CFBundleVersion = 1`。