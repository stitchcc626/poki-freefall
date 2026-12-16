# PokiFreeFall 2.0 (build 3)

- 更新检查与更新包下载统一改为本仓库 GitHub Releases：`https://github.com/stitchcc626/poki-freefall/releases`。
- 决策模型与感知模型共享当前聊天模型的 Base URL、API Key、API Style；仅保留各自模型 ID 与 Reasoning；决策支持 Chat Completions / System One / OpenAI Decisions（如 `jev-1.14`）。
- 破甲默认开启，提示词可编辑；版本仍为 2.0，build 由 2 升至 3。

## Assets

- `Poki-external-2.0-3.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 2.0`，`CFBundleVersion = 3`。
- `SHA256SUMS`：上述 IPA 的 SHA-256。

已安装 2.0 (2) 的设备可在 Settings › Signing & Updates 检查到本更新并下载。

