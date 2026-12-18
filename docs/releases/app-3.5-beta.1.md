# PokiFreeFall 3.5 (build 1)

迭代 2–7：桥接协议加固、iOS 并发与安全、UI 性能与本地化、发布工程化、打磨与文档、冗余清理。

## 新增与修复

- **DSH 桥接**：回复校验目标连接（防跨连接伪造）、卡片按 rev 合并并处理关闭、写路径背压、续帧合并限额、握手超时与连接上限、全局限流；文档与实现同步。8 个大请求内存 24.3 MB → 0.12 MB。
- **iOS 并发与安全**：取消/超时真正生效（约 1 ms / 0.051 s）；本地地址用数值网段判断；JSON 非有限数不再静默变 null；令牌迁移 Keychain、Authorization 头、默认 wss。
- **UI 性能与本地化**：Markdown 解析缓存、附件读前限量、图片解码移出主线程、草稿跨标签保留、输入框清除；三语本地化收口并清理未使用 key。
- **打磨**：Deadline 取消竞态、RelayCheck 等待队列、命令流引号解析与缓冲上限、限流统计、上传文件名清洗等；删除 274 行死代码。
- **体积**：Release 构建启用 strip，IPA 预计减小约 13.5 MB。

## Assets

- `Poki-external-3.5-1.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.5`，`CFBundleVersion = 1`。