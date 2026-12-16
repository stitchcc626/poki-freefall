# GitHub 仓库与更新发布（PokiFreeFall）

## 仓库与分支
- 仓库：https://github.com/stitchcc626/poki-freefall （public，默认分支 `main`）
- 远程：`origin` = `https://github.com/stitchcc626/poki-freefall.git`；本地开发分支 `freefall-main` 跟踪 `origin/main`，提交通过 `git push origin HEAD:main` 推到默认分支。
- 更新实现只认此仓库：`desktop/core/src/release.rs` 中 `DEFAULT_REPO = "stitchcc626/poki-freefall"`，`repo()` 不再读取 `POKI_RELEASE_REPO` 覆盖；`list()` 直接调用 GitHub Releases API（`https://api.github.com/repos/stitchcc626/poki-freefall/releases`），不读取 R2 `releases.poki.bot` 目录。`config/release-source.json` 保持空值。

## 版本与 Release 约定
- 已交付基线：`output/PokiFreeFall-2.0-unsigned.ipa`（2.0 build 2，保留作为已安装基线；备份 `output/PokiFreeFall-2.0-build2-unsigned.ipa`）；`output/Poki-external-2.0-3.ipa`（2.0 build 3，Release `app-2.0-beta.3`）；`output/Poki-external-2.0-4.ipa`（2.0 build 4，Release `app-2.0-beta.4`）；`output/Poki-external-2.0-5.ipa`（2.0 build 5，Release `app-2.0-beta.5`）。
- 仓库 `main`：`native/ios-app/project-base.yml` 的 `MARKETING_VERSION = 2.0`、`CURRENT_PROJECT_VERSION = 6`。
- 最新更新：Git tag `app-2.0-beta.6`（prerelease）；GitHub Release 资产：
  - `Poki-external-2.0-6.ipa`（arm64 无签名，Bundle ID `nz.zheha.pokifreefall`，2.0 (6)：DeskDive 式链路提速（截图预算/相同画面去重/编码缓存）；完全汉化；jev 决策模型请求头与超时适配）
  - `SHA256SUMS`（`sha256sum` 格式，列出上述 IPA）
- 更新选择逻辑：`release::latest()` 读取 GitHub Releases，`Channel::Beta` 接受 `app-*` 的 Beta/Stable 标签；`Poki-external-2.0-6.ipa` 被解析为 version `2.0`、build `6`。App 的 `SelfSigner.isNewer` 对 2.0 (5)、(4)、(3)、(2) 返回 true。`Poki-signing.zip` 为可选资产，本次未提供，更新签名走默认 entitlements（app group 由签名流程按 IPA 的 .entitlements 请求）。

## 发布步骤（可重复）
1. 更新版本：修改 `native/ios-app/project-base.yml` 的 `CURRENT_PROJECT_VERSION`（以及需要时的 `MARKETING_VERSION`）。
2. 本地 WSL 构建并打包：`wsl-build.sh sync` → `assets` → `stubcodex` → `xcodegen` → `xcodegen2` → `fixcrlf` → `launcher`（若改动了 `desktop/core` 或 `native/launcher`）→ `build3` → `package4`（新 build 时按号调整打包步骤）；产物保留在 `output/`。
   - App 图标源：`docs/images/poki-app-icon.png`（1024×1024 RGB PNG），由 `scripts/make-assets-linux.py` 复制进 `AppIcon.appiconset`（同时生成应用内 `PokiIcon`）。
   - 注意：x86sim 的 Linux `actool` 27.2 在生成松散图标 PNG（`AppIcon60x60@2x.png`、`AppIcon76x76@2x~ipad.png`）时，`downsampleRGBA` 解预乘多乘了一次 255，输出会变青/白（旧版纯白图标即由此产生，应用图标在真机走 `Assets.car` 的 `CFBundleIconName=AppIcon` 路径不受影响）。本地构建后用 `scripts/make-loose-icons.py` 生成正确的 120/152 PNG 并覆盖 app 包内这两个文件，再执行打包（`package4`）。
3. 生成 `SHA256SUMS`（仅包含要发布的 IPA）：
   ```sh
   sha256sum Poki-external-2.0-4.ipa > SHA256SUMS
   ```
4. 提交并推送：`git add -A && git commit -m "..." && git push origin HEAD:main`。
5. 打标签并推送：`git tag -a app-2.0-beta.4 <commit> -m "PokiFreeFall 2.0 (build 4)" && git push origin refs/tags/app-2.0-beta.4`。
6. 发布 Release（脚本从 `GITHUB_TOKEN` 或 `~/.dsh/github-ios.json` 读取 token，不打印）：
   ```sh
   python scripts/release/github-release.py publish \
     --owner stitchcc626 --repo poki-freefall \
     --tag app-2.0-beta.4 --title "PokiFreeFall 2.0 (build 4)" \
     --notes-file docs/releases/app-2.0-beta.4.md --prerelease \
     --asset ../../output/Poki-external-2.0-4.ipa --sums ../../output/SHA256SUMS
   ```
   仓库若仍为 private：`python scripts/release/github-release.py make-public --owner stitchcc626 --repo poki-freefall`。
7. 验证更新检查与下载（真实 `release.rs` 逻辑）：在 WSL 运行 `desktop/core/examples/verify_update.rs`（`cargo run -p poki-setup-core --no-default-features --example verify_update`）。

## 私有仓库鉴权说明
- 当前仓库已设为 public，App 的 GitHub API 更新检查与 Release 资产下载不需要 token。
- 若改回 private，匿名 `api.github.com` 和 `github.com/.../releases/download/...` 会被拒绝；需要给更新器增加鉴权（fine-grained PAT，通过设置/Keychain 提供）或使用自建下载网关。不要将长期 PAT 硬编码进 IPA。

## 运行时行为
- 安装的旧版本打开 Settings › Signing & Updates 时，`SelfSigner` 调用 launcher 的 `check_update` → `poki-setup-core::release::latest()`，从 `stitchcc626/poki-freefall` 的 Releases 选出 `app-2.0-beta.6`（2.0 build 6）。
- 准备更新时 `prepare(update)` 调 `release::fetch`，下载 IPA 与可选 `Poki-signing.zip`，用 Release 的 `SHA256SUMS` 校验后再签名。
- 无 Apple 账户时可用“Update with 全能签”：`fetchUpdateForExternalSigning()` → launcher `fetch_update` → `release::latest()` + `release::fetch()` 下载并校验未签名 IPA，返回本地路径后经系统分享面板（`UIActivityViewController`）交给全能签签名安装；不修改签名状态、不要求登录。

## 验证记录（2026-12-16）

### build 6（DeskDive 式提速 + 完全汉化 + jev 适配）
- 代码推送：`main` = `e9e24f0e9dd8dab42a71ddc6b79d657bf6771f64`（`perf(i18n,jev): frame/screenshot caching, full zh-Hans, Jev headers (build 6)`）；tag `app-2.0-beta.6` 指向 `e9e24f0`（annotated tag 对象 `df37c187…`）。
- 仓库可见性：public（匿名 API `private: false`，`default_branch: main`）。
- Release 核对（匿名 API）：`app-2.0-beta.6`，`draft=false`，`prerelease=true`，资产 `Poki-external-2.0-6.ipa`（111,335,188 字节）与 `SHA256SUMS`（90 字节），状态均为 uploaded。
- build 6 IPA 校验：主 App `nz.zheha.pokifreefall` / `PokiFreeFall` / 2.0 (6) / iOS 18.0 / `group.nz.zheha.pokifreefall`；Widget `nz.zheha.pokifreefall.widgets` / `PokiFreeFall` / 2.0 (6)；无签名；主二进制 228,927,384 字节，含 `stitchcc626/poki-freefall`、`fetch_update`、帧去重中文提示「画面与上一张截图完全相同（未变化），本次不重复附带图片。」与 `x-opencode-session`，不含 `releases.poki.bot`。
- 图标校验：IPA 内 `AppIcon60x60@2x.png`、`AppIcon76x76@2x~ipad.png` 与源图缩放逐像素一致（MAD 0.000）。
- 完全汉化校验：IPA 内 `zh-Hans.lproj/Localizable.strings` 共 2940 键；`Perception Model→感知模型`、`Shared with Chat Model→与聊天模型共享`、`Decision API→决策 API`、`Enter Model ID Manually…→手动填写模型 ID…`、`Update with 全能签→使用全能签更新` 等断言通过。本地化审计（Swift 字面量含插值归一）仅剩专名 `Gemini` 与换行/嵌套引号造成的提取误报。
- `PokiCore` 单测（WSL `swift test --filter DeciderTests`）：28 tests, 0 failures（含新增 `testJevHeadersAndPatienceReachTheRequest`）。
- 匿名下载验证：`SHA256SUMS` HTTP 200（90 字节）；`Poki-external-2.0-6.ipa` HTTP 200，111,335,188 字节，SHA-256 `8bd9cd949e4de07a7c6a039b6c971de0aa07a4fa8bd29c9acad045b400e8782e`，与 `SHA256SUMS` 一致（`ANON_DOWNLOAD_OK`）。
- 真实 `release::latest()` / `release::fetch`（`desktop/core/examples/verify_update.rs`，匿名 GitHub API）：`RELEASE tag=app-2.0-beta.6 version=2.0 build=6 prerelease=true source=Github ipa_name=Poki-external-2.0-6.ipa notice=None`；`NEWER_THAN_2_0_5=true`；`DOWNLOADED ipa=…/cache/app-2.0-beta.6/Poki-external-2.0-6.ipa bytes=111335188 sha256=8bd9cd949e4de07a7c6a039b6c971de0aa07a4fa8bd29c9acad045b400e8782e signing=None`；`UPDATE_CHECK_AND_FETCH_OK`。
- 示例断言已更新为 build 6（`verify_update.rs` / `verify_fetch.rs`）。
- 未实测项（无真机环境）：真机界面上截图预算/同画面去重/简中显示与 jev 实际请求的头与超时表现；已由构建、内嵌资源断言、`DeciderTests` 与匿名 Release 下载校验覆盖。
### build 5（模型拉取选择 + 全能签更新）
- 代码推送：`main` = `d5648cf39d7eee96cd3a7490d9c75df1d7450cf0`（`feat(models,updates): fetch model lists and add 全能签 update path (build 5)`）；tag `app-2.0-beta.5` 指向 `d5648cf`（annotated tag 对象 `9f9a9ea5…`）。
- 仓库可见性：public（匿名 API `private: false`，`default_branch: main`）。
- Release 核对（匿名 API）：`app-2.0-beta.5`，`draft=false`，`prerelease=true`，资产 `Poki-external-2.0-5.ipa`（111,307,860 字节）与 `SHA256SUMS`（90 字节），状态均为 uploaded。
- build 5 IPA 校验：主 App `nz.zheha.pokifreefall` / `PokiFreeFall` / 2.0 (5) / iOS 18.0 / `group.nz.zheha.pokifreefall`；Widget `nz.zheha.pokifreefall.widgets` / `PokiFreeFall` / 2.0 (5)；无签名；主二进制 228,804,824 字节，含 `stitchcc626/poki-freefall`、`fetch_update` op 与 `全能签` 文案，不含 `releases.poki.bot`。
- 图标校验：IPA 内 `AppIcon60x60@2x.png`（120×120）、`AppIcon76x76@2x~ipad.png`（152×152）与源图 LANCZOS 缩放逐像素一致（MAD 0.000）。
- 匿名下载验证：`SHA256SUMS` HTTP 200（90 字节）；`Poki-external-2.0-5.ipa` HTTP 200，111,307,860 字节，SHA-256 `9b0168fa198f60b34ee93a1a42a9c5015eb400ebd5db09d41a78fd3856750103`，与 `SHA256SUMS` 一致（`ANON_DOWNLOAD_OK`）。
- 真实 `release::latest()` / `release::fetch`（`desktop/core/examples/verify_update.rs`，匿名 GitHub API）：`RELEASE tag=app-2.0-beta.5 version=2.0 build=5 prerelease=true source=Github ipa_name=Poki-external-2.0-5.ipa notice=None`；`NEWER_THAN_2_0_4=true`；`DOWNLOADED ipa=…/cache/app-2.0-beta.5/Poki-external-2.0-5.ipa bytes=111307860 sha256=9b0168fa198f60b34ee93a1a42a9c5015eb400ebd5db09d41a78fd3856750103 signing=None`；`UPDATE_CHECK_AND_FETCH_OK`。
- 示例断言已更新为 build 5（`verify_update.rs` / `verify_fetch.rs`）。
- 未实测项（无真机环境）：第三方模型设置页的拉取/选择/刷新交互与“Update with 全能签”分享面板在 iPhone 上的实际呈现；launcher `fetch_update` op 已编译进主二进制并经真实 release 下载逻辑验证。
### build 4（App 图标更新）
- 代码推送：`main` = `87760dbc0c29ac0569dca6ab43aa1bbb4d6b1453`（`feat(icon): replace PokiFreeFall app icon and release build 4`）；tag `app-2.0-beta.4` 指向 `87760db`（annotated tag 对象 `093e7141…`）。
- 仓库可见性：public（匿名 API `private: false`，`default_branch: main`）。
- Release 核对（匿名 API）：`app-2.0-beta.4`，`draft=false`，`prerelease=true`，资产 `Poki-external-2.0-4.ipa`（111,270,886 字节）与 `SHA256SUMS`（90 字节），状态均为 uploaded。
- build 4 IPA 校验：主 App `nz.zheha.pokifreefall` / `PokiFreeFall` / 2.0 (4) / iOS 18.0 / `group.nz.zheha.pokifreefall`；Widget `nz.zheha.pokifreefall.widgets` / `PokiFreeFall` / 2.0 (4)；无签名；主二进制 228,642,176 字节，含 `stitchcc626/poki-freefall`，不含 `releases.poki.bot`。
- 图标校验：源 `docs/images/poki-app-icon.png` 为 1024×1024 RGB（新蓝色 S 标志）；IPA 内 `AppIcon60x60@2x.png`（120×120）、`AppIcon76x76@2x~ipad.png`（152×152）与源图 LANCZOS 缩放逐像素一致（MAD 0.000）；`Info.plist` `CFBundleIconName=AppIcon`，`Assets.car` 含 AppIcon/icon-1024.png 条目。
- 匿名下载验证：`SHA256SUMS` HTTP 200（90 字节）；`Poki-external-2.0-4.ipa` HTTP 200，111,270,886 字节，SHA-256 `01c857b7f011e273831fc01d60ea1d0c2c04df43e397a6956dcfe84a917103dc`，与 `SHA256SUMS` 一致（`ANON_DOWNLOAD_OK`）。
- 真实 `release::latest()` / `release::fetch`（`desktop/core/examples/verify_update.rs`，匿名 GitHub API）：`RELEASE tag=app-2.0-beta.4 version=2.0 build=4 prerelease=true source=Github ipa_name=Poki-external-2.0-4.ipa notice=None`；`NEWER_THAN_2_0_3=true`；`DOWNLOADED ipa=…/cache/app-2.0-beta.4/Poki-external-2.0-4.ipa bytes=111270886 sha256=01c857b7f011e273831fc01d60ea1d0c2c04df43e397a6956dcfe84a917103dc signing=None`；`UPDATE_CHECK_AND_FETCH_OK`。
- 示例断言已更新为 build 4（`verify_update.rs` / `verify_fetch.rs`）。

### build 3（历史记录）
- 代码推送：`main` = `adb701b2c891fae3742bdb12d6ea64c923638030`（首个变更提交 `c182c2dc4f9e5d8fa1c519807b885b49860ded34`）；tag `app-2.0-beta.3` 指向 `c182c2d`。
- 仓库可见性：public（`GET /repos/stitchcc626/poki-freefall` → `private: false`）。
- Release 核对（带凭据 API，仅用于发布核对）：`app-2.0-beta.3`，`draft=false`，`prerelease=true`，资产 `Poki-external-2.0-3.ipa`（113,816,917 字节）与 `SHA256SUMS`（90 字节）。
- build 3 IPA 校验：主 App `nz.zheha.pokifreefall` / `PokiFreeFall` / 2.0 (3) / iOS 18.0 / `group.nz.zheha.pokifreefall`；Widget `nz.zheha.pokifreefall.widgets` / `PokiFreeFall` / 2.0 (3)；无签名；主二进制 228,642,176 字节，含 `stitchcc626/poki-freefall`，不含 `releases.poki.bot`。
- `poki-setup-core` release 模块单测：12 passed, 0 failed（含 GitHub checksum 校验与频道排序）。
- 直接下载验证（真实 `release::fetch`，`desktop/core/examples/verify_fetch.rs`）：从 `https://github.com/stitchcc626/poki-freefall/releases/download/app-2.0-beta.3/Poki-external-2.0-3.ipa` 下载并通过 `SHA256SUMS` 校验，缓存 IPA 113,816,917 字节，SHA-256 `6228613d1d0d8c4e141b292c6fb94355fb6dd9502fa52f3b897a514c9ce2cb16`，输出 `DIRECT_FETCH_OK`。
- `release::latest()` 真实 GitHub API 识别验证（匿名，共享出口 IP 限流重置后重跑，`desktop/core/examples/verify_update.rs`）：`RELEASE tag=app-2.0-beta.3 version=2.0 build=3 prerelease=true source=Github ipa_name=Poki-external-2.0-3.ipa notice=None`；`NEWER_THAN_2_0_2=true`；`DOWNLOADED ipa=…/cache/app-2.0-beta.3/Poki-external-2.0-3.ipa bytes=113816917 sha256=6228613d1d0d8c4e141b292c6fb94355fb6dd9502fa52f3b897a514c9ce2cb16 signing=None`；`UPDATE_CHECK_AND_FETCH_OK`。
- 匿名公开访问复核：Release 页面 `HTTP 200`；`SHA256SUMS` 资产 `HTTP 206`（Range 请求）；未携带任何 GitHub 凭据。
