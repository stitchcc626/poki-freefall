# GitHub 仓库与更新发布（PokiFreeFall）

## 仓库与分支
- 仓库：https://github.com/stitchcc626/poki-freefall （public，默认分支 `main`）
- 远程：`origin` = `https://github.com/stitchcc626/poki-freefall.git`；本地开发分支 `freefall-main` 跟踪 `origin/main`，提交通过 `git push origin HEAD:main` 推到默认分支。
- 更新实现只认此仓库：`desktop/core/src/release.rs` 中 `DEFAULT_REPO = "stitchcc626/poki-freefall"`，`repo()` 不再读取 `POKI_RELEASE_REPO` 覆盖；`list()` 直接调用 GitHub Releases API（`https://api.github.com/repos/stitchcc626/poki-freefall/releases`），不读取 R2 `releases.poki.bot` 目录。`config/release-source.json` 保持空值。

## 版本与 Release 约定
- 当前交付版：`output/PokiFreeFall-2.0-unsigned.ipa`（2.0 build 2，保留作为已安装基线；备份 `output/PokiFreeFall-2.0-build2-unsigned.ipa`）。
- 仓库 `main`：`native/ios-app/project-base.yml` 的 `MARKETING_VERSION = 2.0`、`CURRENT_PROJECT_VERSION = 3`。
- 首个更新：Git tag `app-2.0-beta.3`（prerelease）；GitHub Release 资产：
  - `Poki-external-2.0-3.ipa`（arm64 无签名，Bundle ID `nz.zheha.pokifreefall`，2.0 (3)）
  - `SHA256SUMS`（`sha256sum` 格式，列出上述 IPA）
- 更新选择逻辑：`release::latest()` 读取 GitHub Releases，`Channel::Beta` 接受 `app-*` 的 Beta/Stable 标签；`Poki-external-2.0-3.ipa` 被解析为 version `2.0`、build `3`。App 的 `SelfSigner.isNewer` 对 2.0 (2) 返回 true。`Poki-signing.zip` 为可选资产，本次未提供，更新签名走默认 entitlements（app group 由签名流程按 IPA 的 .entitlements 请求）。

## 发布步骤（可重复）
1. 更新版本：修改 `native/ios-app/project-base.yml` 的 `CURRENT_PROJECT_VERSION`（以及需要时的 `MARKETING_VERSION`）。
2. 本地 WSL 构建并打包：`wsl-build.sh sync` → `assets` → `stubcodex` → `xcodegen` → `xcodegen2` → `fixcrlf` → `launcher`（若改动了 `desktop/core` 或 `native/launcher`）→ `build3` → `package3`；产物保留在 `output/`。
3. 生成 `SHA256SUMS`（仅包含要发布的 IPA）：
   ```sh
   sha256sum Poki-external-2.0-3.ipa > SHA256SUMS
   ```
4. 提交并推送：`git add -A && git commit -m "..." && git push origin HEAD:main`。
5. 打标签并推送：`git tag -a app-2.0-beta.3 <commit> -m "PokiFreeFall 2.0 (build 3)" && git push origin refs/tags/app-2.0-beta.3`。
6. 发布 Release（脚本从 `GITHUB_TOKEN` 或 `~/.dsh/github-ios.json` 读取 token，不打印）：
   ```sh
   python scripts/release/github-release.py publish \
     --owner stitchcc626 --repo poki-freefall \
     --tag app-2.0-beta.3 --title "PokiFreeFall 2.0 (build 3)" \
     --notes-file docs/releases/app-2.0-beta.3.md --prerelease \
     --asset ../../output/Poki-external-2.0-3.ipa --sums ../../output/SHA256SUMS
   ```
   仓库若仍为 private：`python scripts/release/github-release.py make-public --owner stitchcc626 --repo poki-freefall`。
7. 验证更新检查与下载（真实 `release.rs` 逻辑）：在 WSL 运行 `desktop/core/examples/verify_update.rs`（`cargo run -p poki-setup-core --no-default-features --example verify_update`）。

## 私有仓库鉴权说明
- 当前仓库已设为 public，App 的 GitHub API 更新检查与 Release 资产下载不需要 token。
- 若改回 private，匿名 `api.github.com` 和 `github.com/.../releases/download/...` 会被拒绝；需要给更新器增加鉴权（fine-grained PAT，通过设置/Keychain 提供）或使用自建下载网关。不要将长期 PAT 硬编码进 IPA。

## 运行时行为
- 安装的 2.0 (2) 打开 Settings › Signing & Updates 时，`SelfSigner` 调用 launcher 的 `check_update` → `poki-setup-core::release::latest()`，从 `stitchcc626/poki-freefall` 的 Releases 选出 `app-2.0-beta.3`（2.0 build 3）。
- 准备更新时 `prepare(update)` 调 `release::fetch`，下载 IPA 与可选 `Poki-signing.zip`，用 Release 的 `SHA256SUMS` 校验后再签名。
