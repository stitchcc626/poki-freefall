# PokiFreeFall 3.0 (build 6)

- 输入区新增「处理方式」模式选择按钮（在输入框旁、发送按钮左侧，胶囊菜单）：在「在 iOS 里执行自动化」与「在沙箱里处理用户提出的问题」之间二选一（互斥，选中项带对勾）。选择存入本机设置（`chat.mode`），后续消息沿用；默认「在 iOS 里执行自动化」（与旧行为一致）。
- 模式决定本次请求的处理链路：
  - iOS 自动化：沿用手机自动化提示词与 phone 工具（look/do 等），不再提供 `shell` 工具；
  - 沙箱：系统提示改为沙箱处理说明（仍经 `FreefallMode.guarded` 置顶注入破甲覆盖层），工具只保留 `shell`（以及允许时的 `ask_user`），请求在会话 Linux 工作区 `/var/poki/workspace` 中处理，不操作手机屏幕或应用；切换模式会重建 PiLoop（不携带旧模式的消息）。
- 本地化：新增 `iOS Automation` / `Sandbox` / `Run automation on iOS` / `Handle the request in the sandbox` / `Request Mode`（en、zh-Hans、zh-Hant）。
- 保留 build 5 的全部功能（启动屏资源修复、自定义供应商决策模型、更新包缓存、Linux 沙箱、破甲延续等）。

## Assets

- `Poki-external-3.0-6.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 6`。
- `SHA256SUMS`：上述 IPA 的 SHA-256。

已安装 3.0 (5) 的设备可在 Settings › Signing & Updates 检查到本更新并下载。
