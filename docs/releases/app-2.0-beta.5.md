# PokiFreeFall 2.0 (build 5)

- 模型设置：决策/感知第三方 API 的模型改为从共享聊天连接拉取模型列表后选择（可搜索、可刷新）；服务不提供模型列表时仍可手动输入兜底。
- 更新：有新版本时可在 Settings › Signing & Updates 选择 “Update with 全能签”，无需登录 Apple 账户即可下载并校验未签名 IPA，通过系统分享面板交给全能签签名安装；原有 Apple 账户更新路径保留。
- 其余功能与 2.0 (4) 保持一致；版本仍为 2.0，build 由 4 升至 5。

## Assets

- `Poki-external-2.0-5.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 2.0`，`CFBundleVersion = 5`。
- `SHA256SUMS`：上述 IPA 的 SHA-256。

已安装旧版本的设备可在 Settings › Signing & Updates 检查到本更新并下载；无 Apple 账户时可选择使用全能签更新。
