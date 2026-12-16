# PokiFreeFall 2.0 (build 7)

- 更新源：以 GitHub 为主源；GitHub 无法读取时自动回退到 Gitee 镜像（`stitchxin/poki-freefall`，适合国内网络）。原有 GitHub 更新与下载通道保持不变。
- Gitee 分片兼容：Gitee 发行版附件单文件上限 100 MB，因此 Gitee 侧 IPA 按 60 MB 分成 `Poki-external-2.0-7.ipa.part1`、`Poki-external-2.0-7.ipa.part2` 两个附件；客户端回退到 Gitee 时自动下载全部分片、按序拼接，并用同一份 `SHA256SUMS` 校验完整 IPA 的 SHA-256。
- 保留 build 6 的全部能力：DeskDive 式性能优化（截图预算/相同画面去重/编码缓存）、完整简体中文化、jev 决策模型请求头与超时适配。
- 版本仍为 2.0，build 由 6 升至 7。

## Assets

GitHub（完整 IPA）：
- `Poki-external-2.0-7.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 2.0`，`CFBundleVersion = 7`，111,360,211 字节。
- `SHA256SUMS`：上述 IPA 的 SHA-256（`8fef7657f0d1bc44cf9cf5d772ef31fce15ca5cbfdc580a98755aaf2532f9dd6`）。

Gitee（同一发行版 `app-2.0-beta.7`，为绕开 100 MB 单附件上限而分片）：
- `Poki-external-2.0-7.ipa.part1`（60,000,000 字节）与 `Poki-external-2.0-7.ipa.part2`（51,360,211 字节）；两者按序拼接与 GitHub 完整 IPA 逐字节一致。
- `SHA256SUMS`：仍列完整 IPA 文件名与同一 SHA-256。

已安装旧版本的设备可在 Settings › Signing & Updates 检查到本更新并下载。
