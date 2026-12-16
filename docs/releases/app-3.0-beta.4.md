# PokiFreeFall 3.0 (build 4)

- 决策模型支持自定义供应商（含 OpenCode Go）：Models 页的「Decisions」选择器现在会列出各自定义供应商的模型；含 `decision` 或 `jev` 的模型（如 `jev-1.14`、`gpt-6-luna-decision`、`gemini-decision-1/2`）默认勾选并直接显示，其余模型可在「供应商 › Decisions」勾选后出现。
  - 根因修复：此前自定义供应商被整个排除在决策模型之外（`ProviderRef.uses` 只有 chat/voice，`AccountDecisions.canDecide(.custom)` 为 false，选择器只有 Third-Party API 那一个已配置模型，所以怎么刷新都只看到 `gpt-6-luna`）；现在新增自定义供应商决策的请求路径（用该供应商的主地址与 Key，走共享的 pi 模型调用），并在设置页文本中同步说明。
- 更新包的本地缓存：已下载并通过 `SHA256SUMS` 校验的 IPA 会在同目录保留校验和旁路文件（`<ipa>.sha256`）。之后再次切换（回退/更新到此版本）时，若旁路校验和与本地文件一致，直接复用缓存，**不再联网**取 `SHA256SUMS` 或重新下载；缓存位于 App 的 signer 目录 `cache/<tag>/`。
- 保留 build 3 的全部功能（iSH-ARM64 Linux 沙箱、`shell` 工具、破甲延续、GPLv3 许可说明）。

## Assets

- `Poki-external-3.0-4.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 4`。
- `SHA256SUMS`：上述 IPA 的 SHA-256。

已安装 3.0 (3) 的设备可在 Settings › Signing & Updates 检查到本更新并下载。
