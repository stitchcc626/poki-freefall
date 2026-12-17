# PokiFreeFall 3.0 (build 7)

主界面按 nanoMuse 的壳层思路重做，并为 Linux 沙盒的命令行输出加上流式显示。

- **三标签浮胶囊底栏**：Chat / Console / Files。与 composer 同宽的玻璃胶囊，三个等宽槽位只有图标；选中项为反色图标 + 墨色胶囊指示器（matched geometry 动画，Reduce Motion 下不做位移）；写作（输入框获得键盘）时隐藏；宽屏/分栏继续沿用既有布局。
- **浮层头部**：左侧会话抽屉圆钮（`chat.threads`，打开既有会话抽屉），中间沿用 `PokiHead`（头像 / 名称 / 状态名菜单，保持 `PokiFlight` 的锚点不动），右侧 `•••` 菜单（`chat.more`）：新对话（执行中禁用）与 Outfits。头部没有自己的底色；iOS 26 起对话经系统软滚动边缘（`topBar`）从其下穿过。
- **Console 房间**：本会话的沙箱命令行流（只读）。标题 + 说明 + `cwd /var/poki/workspace` 标签；每条命令一张卡（`sandbox` 条目）；空态文案引导在对话里选择沙箱模式。
- **Files 房间**：会话沙箱工作区的只读列表（`PokiFsRouter` 的 host 目录）：目录/文件按名排序，目录可进入，文件可打开预览（文本、图片、其它显示信息）；只读，不写不删。
- **沙盒命令卡（会话内联 + Console 卡）**：头行状态点（运行中橙/脉冲、成功绿、失败红、超时橙、取消/中断灰）+ 命令（等宽、单行省略）+ 徽标（`Running · Ns` / `exit N · Ns` / `Cancelled` / `Timed Out` / `Interrupted`）；输出等宽并做 ANSI SGR 颜色/粗体/暗淡着色（纯 Foundation 解析器：`\r` 覆盖、`\b` 退格、`\t` 展开、丢弃其它 CSI/OSC 与控制字符）；输出区最多约 12 行高可滚动，运行中自动跟随底部，用户上滑暂停并出现“跳到最新”；chat 卡提供“在 Console 查看完整输出”与“复制”，Console 卡提供“查看详情”与“复制输出”，头行可点开详情。
- **命令详情 sheet**：`Sandbox Command` 标题、命令框、状态/耗时/cwd 元信息、完整 Output（可选文本）、截断说明、`Copy Command` / `Copy Output`、关闭按钮；自 `.sheet(item:)` 以 large detent 呈现。
- **流式内核**：新增 `SandboxCommand`（Codable/Equatable/Identifiable，状态 running/succeeded/failed/timedOut/cancelled/interrupted，输出上限 64 KB：超限保留头 32 KB + 尾 32 KB 并以 `\n…\n` 连接、UTF-8 标量边界）；`ChatEntry.Kind` 新增 `sandbox(SandboxCommand)`；`ChatModel.performCall` 的 `shell` 分支先插入 running 条目，再把 `LinuxSandbox.run(..., onLine:)` 的逐行输出经线程安全缓冲约 80ms 一批写回 entries（一次刷新 + 一次持久化），结束后按超时/退出码写入状态、exitCode、duration；`LinuxSandbox.shared.cancel(session:)` 由 `stop` 路径调用并把 running 条目立即标 cancelled（后台返回不覆盖 cancelled）；旧存档里的 running 在恢复时归一为 interrupted；`timeout_ms` 缺省修正为 300 000 ms（原 `?? 300` 被换算成 1 s），clamp 1...1800 s。
- **LinuxSandbox 取消加固**：新增按会话的 cancel epoch 与已取消命令 id 集合：在 `prepare()`/等槽期间收到 cancel 时不会再多启动命令；spawn 到 pid 上报窗口内已取消的命令会立即杀掉刚上报的 pid；`run` 结束时清理记录。函数签名与既有行为不变。
- **本地化**：新增 Shell/Sandbox 相关英文源键与 zh-Hans / zh-Hant 译文（Console、说明与空态文案、Running/Cancelled/Timed Out/Interrupted、Jump to latest、View full output in Console、Copy Output/Copy Command、Sandbox Command、Details、Duration、Output、Read-only、Preview、Copy Path、截断提示等）；既有键（Chat/Files/More/Copy/Close/Back/Preview）沿用。
- **保留**：build 6 的输入区模式按钮（iOS 自动化 / 沙箱）与双链路、破甲覆盖层、首页 HomeMotion / 飞行熊 / 会话抽屉、审批与提问卡、iOS 自动化工具链路。
- **单元测试/自测**：新增 `PokiTests/SandboxConsoleTests.swift`（XCTest：ANSIText 与 SandboxCommand 用例）；另在 Linux 上用 Swift 6.4.3 编译器把纯 Foundation 的 `SandboxCommand.swift` + `ANSIText.swift` 与独立断言 harness 编译运行，31 项断言全过（颜色/粗体/暗淡、`\r` 覆盖、退格、Tab、非 SGR CSI 与 OSC 丢弃、未知 SGR 忽略、亮色、中文保持；追加/finish/恢复/Codable 往返/头尾截断及截断后追加/中文截断）。
- **未实测项（无真机）**：真机上的壳层交互、安全区与软滚动边缘观感、键盘时标签栏隐藏、Files 预览各文件类型、取消竞态的实际时序；验证到 Xcode 构建、Linux 纯 Swift 自测与包内容/标记校验。

## Assets

- `Poki-external-3.0-7.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 7`。
- `SHA256SUMS`：上述 IPA 的 SHA-256。

已安装 3.0 (6) 的设备可在 Settings › Signing & Updates 检查到本更新并下载。
