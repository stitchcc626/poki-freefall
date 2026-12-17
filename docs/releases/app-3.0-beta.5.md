# PokiFreeFall 3.0 (build 5)

- **修复启动闪退**：3.0 (3) / (4) 的构建缺少由资源脚本生成的启动屏与资源目录（`LaunchScreen.storyboardc`、`Assets.car`、启动图、Widget 的 `Assets.car` 未进入包内），启动时 `LaunchCurtain` 实例化 storyboard 抛出 NSException，主线程 SIGABRT（栈：`UIStoryboard(name:bundle:)` ← `LaunchCurtain.makeUIView`）。本次构建重新运行资源生成并编译进包。
- 包含 build 4 的全部功能：自定义供应商（含 OpenCode Go）可作为决策模型（`jev-1.14`、`gpt-6-luna-decision`、`gemini-decision-1/2` 等默认出现在 Decisions 选择器）；更新包本地缓存（已校验 IPA 复用时不联网）。
- 保留 build 3 的 iSH-ARM64 Linux 沙箱（`shell` 工具）与破甲延续、GPLv3 许可说明。

## Assets

- `Poki-external-3.0-5.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 5`。
- `SHA256SUMS`：上述 IPA 的 SHA-256。

已安装 3.0 (3) 的设备可在 Settings › Signing & Updates 检查到本更新并下载。
