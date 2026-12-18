# GitHub 仓库与更新发布（PokiFreeFall）

## 最新发布（2026-12-18：3.1 build 1）
- 最新版本：**PokiFreeFall 3.1 (build 1)**，tag `app-3.1-beta.1`（prerelease）。
- 该 tag 对应 `main` 提交 `7ac110b`；当前版本号只在 `native/ios-app/project-base.yml` 记录，本文不再重复。
- GitHub Release `488129343`：`Poki-external-3.1-1.ipa`（118,897,085 B，SHA-256 `5a3a9132c1168c49c6c9bb34f7bc26db6030a48731a7c150bc3a6fe73473c7b5`）+ `SHA256SUMS`。
- Gitee Release `1475855`：`Poki-external-3.1-1.ipa.part1`（60,000,000 B）、`.part2`（58,897,085 B）、`SHA256SUMS`；两片拼接与 GitHub IPA 逐字节一致。
- 主要变更：DSH 互联页面 UI 改版（build 22）、手机 DSH 界面显示 DSH 卡片（插件 `cards` 事件 → `kind:card` 消息 + App「DSH 卡片」样式）、决策门覆盖修复（build 21）。
- 真机：3.1 (1) 已安装；DSH 页面显示测试卡片为「DSH 卡片」；`poki_bridge_status` 显示 `appVersion 3.1 (1)`、`appOnline true`、`clients 1`。
- 验证：GitHub 匿名下载 IPA SHA-256 一致；Gitee 匿名下载 part1+part2 拼接 SHA-256 一致（`GITEE_DOWNLOAD_SHA_OK`）。

## 仓库与分支
- 仓库：https://github.com/stitchcc626/poki-freefall （public，默认分支 `main`）
- 远程：`origin` = `https://github.com/stitchcc626/poki-freefall.git`；本地开发分支 `freefall-main` 跟踪 `origin/main`，提交通过 `git push origin HEAD:main` 推到默认分支。
- 更新实现以 GitHub 为主源、Gitee 为回退源：`desktop/core/src/release.rs` 中 `DEFAULT_REPO = "stitchcc626/poki-freefall"`（`repo()`，不读取 `POKI_RELEASE_REPO`）、`GITEE_REPO = "stitchxin/poki-freefall"`；`list()` 读 GitHub Releases API（`https://api.github.com/repos/stitchcc626/poki-freefall/releases`），`gitee_list()` 读 Gitee API（`https://gitee.com/api/v5/repos/stitchxin/poki-freefall/releases`），`app_list()` 先 GitHub、出错才回退 Gitee；不读取 R2 `releases.poki.bot` 目录。`config/release-source.json` 保持空值。
- Gitee 镜像：https://gitee.com/stitchxin/poki-freefall （public，默认分支 `main`，同步推送 `main` 与版本标签）。Gitee 发行版附件上限 100 MB，IPA 在 Gitee 侧以 `Poki-external-<version>-<build>.ipa.part1`、`.part2` 分片发布；客户端回退 Gitee 时自动下载全部分片、按序拼接并用同一 `SHA256SUMS` 校验完整 IPA。

## 版本与 Release 约定
- 已交付基线：`output/PokiFreeFall-2.0-unsigned.ipa`（2.0 build 2，保留作为已安装基线；备份 `output/PokiFreeFall-2.0-build2-unsigned.ipa`）；`output/Poki-external-2.0-3.ipa`（2.0 build 3，Release `app-2.0-beta.3`）；`output/Poki-external-2.0-4.ipa`（2.0 build 4，Release `app-2.0-beta.4`）；`output/Poki-external-2.0-5.ipa`（2.0 build 5，Release `app-2.0-beta.5`）；`output/Poki-external-2.0-6.ipa`（2.0 build 6，Release `app-2.0-beta.6`）；`output/Poki-external-2.0-7.ipa`（2.0 build 7，Release `app-2.0-beta.7`）。
- 仓库 `main` 的版本唯一来源是 `native/ios-app/project-base.yml` 的 `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`（此处曾写死 3.0 / 2，已过期并删除）；IPA 名、tag 与说明标题由 `scripts/release.py` 从它派生。
- 最新更新：Git tag `app-3.0-beta.2`（prerelease）；GitHub Release 资产：
  - `Poki-external-3.0-2.ipa`（arm64 无签名，Bundle ID `nz.zheha.pokifreefall`，3.0 (2)：OpenCode 多来源模型合并；任务日志开关与粒度；默认 iPhone 操作提示词；自定义供应商实时语音；DDI 与快捷指令项目内镜像）
  - `SHA256SUMS`（`sha256sum` 格式，列出上述 IPA）
- Gitee Release `app-3.0-beta.2`（同一 tag）：`Poki-external-3.0-2.ipa.part1`、`Poki-external-3.0-2.ipa.part2`、`SHA256SUMS`；part1+part2 拼接与 GitHub 完整 IPA 逐字节一致。
- 更新选择逻辑：`release::latest()` → `app_list()` 先读 GitHub Releases，GitHub 失败时回退 Gitee（`release.source` 标为 `Github` 或 `Gitee`）；`Channel::Beta` 接受 `app-*` 的 Beta/Stable 标签；`Poki-external-2.0-8.ipa` 被解析为 version `2.0`、build `8`。Gitee 分片在解析时合成逻辑资产 `Poki-external-2.0-8.ipa` 并带 `ipa_parts`，`release::fetch` 下载各分片、拼接后按 `SHA256SUMS` 校验整包。App 的 `SelfSigner.isNewer` 对 2.0 (7)、(6)、(5)、(4)、(3)、(2) 返回 true。`Poki-signing.zip` 为可选资产，未提供时签名走默认 entitlements（app group 由签名流程按 IPA 的 .entitlements 请求）。
- 版本历史与回退（build 8）：`release::history()` 返回全部可安装 Beta 版本（最新在前，含 release notes），`release::by_tag(tag)` 返回指定 tag；launcher op `list_releases` / `fetch_release`；`SelfSigner.loadReleases()` 与 `fetchReleaseForExternalSigning(_:)`；界面见 `ReleaseNotesViews.swift`。`fetch_release` 复用 `release::fetch` 的 SHA256SUMS 校验与 Gitee 分片拼接。
- 下载可控性（3.0 build 1，仅 fetch_release 流程）：`release::fetch_with(release, reporter, cancel)` 可取消（`release::CANCELLED` → launcher code `cancelled`），取消后仅保留 `.part`/`.partN.download`，最终 IPA 只在校验通过后 rename 写入；再次发起同版本用 HTTP Range 续传（已完成分片直接复用），结束后仍按 SHA256SUMS 校验，校验失败删除损坏文件并提示重新下载；进度按整包大小计算（探测各分片总长度求和），分片不重复计数；`fetch_release` 新增可选 `source`（auto/github/gitee，手动源不回退），结果返回实际 `source`；launcher 新增 `cancel_download`。界面：`ReleaseDetailPage` 的下载源分段选择、进度条+已下载/总大小+百分比、取消下载按钮、本次下载来源。

## 发布步骤（可重复）
1. 更新版本：修改 `native/ios-app/project-base.yml` 的 `CURRENT_PROJECT_VERSION`（以及需要时的 `MARKETING_VERSION`）。
2. 本地 WSL 构建并打包：`wsl-build.sh sync` → `assets` → `stubcodex` → `xcodegen` → `xcodegen2` → `fixcrlf` → `launcher`（若改动了 `desktop/core` 或 `native/launcher`）→ `build3`；旧 `packageN` 分支只用于复现历史 build，新版本产物由 `scripts/release.py` 归档到 `output/<version>-<build>/`。
   - App 图标源：`docs/images/poki-app-icon.png`（1024×1024 RGB PNG），由 `scripts/make-assets-linux.py` 复制进 `AppIcon.appiconset`（同时生成应用内 `PokiIcon`）。
   - 注意：x86sim 的 Linux `actool` 27.2 在生成松散图标 PNG（`AppIcon60x60@2x.png`、`AppIcon76x76@2x~ipad.png`）时，`downsampleRGBA` 解预乘多乘了一次 255，输出会变青/白（旧版纯白图标即由此产生，应用图标在真机走 `Assets.car` 的 `CFBundleIconName=AppIcon` 路径不受影响）。本地构建后用 `scripts/make-loose-icons.py` 生成正确的 120/152 PNG 并覆盖 app 包内这两个文件，再执行打包（旧 `packageN` 分支）。
3. 生成每版本产物（IPA 名、`SHA256SUMS`、Gitee 分片与 `release-manifest.json`）：
   ```sh
   python scripts/release.py --version <version> --build <build> --dry-run   # 先看 manifest
   python scripts/release.py --version <version> --build <build>
   ```
   产物在 `output/<version>-<build>/`（IPA、`SHA256SUMS`、`gitee-split/`、`release-manifest.json`），不再覆盖全局 `output/SHA256SUMS`。
4. 提交：`git add -A && git commit -m "..."`。
5. 推送 main 与 tag（幂等：先 fetch，tag 已指向同一提交则跳过，push 带重试，绝不 force）：
   ```sh
   python scripts/release.py --stage push --push
   ```
6. 发布 Release（tag、标题与文件名以 `release-manifest.json` 为准）：
   - GitHub：上传 `Poki-external-<version>-<build>.ipa` 与 `SHA256SUMS`（说明用 `docs/releases/app-<version>-beta.<build>.md`，标记 prerelease）。
   - Gitee：上传 `gitee-split/` 下的全部分片与 `SHA256SUMS`。
   - 发布后把 Release 与 asset 的 id、大小写回 manifest：`python scripts/release.py --query-remote`（只读 API，需要 `GITHUB_TOKEN` / `GITEE_TOKEN`）。
7. 验证更新检查与下载（真实 `release.rs` 逻辑）：在 WSL 运行 `desktop/core/examples/verify_update.rs`（`cargo run -p poki-setup-core --no-default-features --example verify_update`）。

## 私有仓库鉴权说明
- 当前仓库已设为 public，App 的 GitHub API 更新检查与 Release 资产下载不需要 token。
- 若改回 private，匿名 `api.github.com` 和 `github.com/.../releases/download/...` 会被拒绝；需要给更新器增加鉴权（fine-grained PAT，通过设置/Keychain 提供）或使用自建下载网关。不要将长期 PAT 硬编码进 IPA。

## 运行时行为
- 安装的旧版本打开 Settings › Signing & Updates 时，`SelfSigner` 调用 launcher 的 `check_update` → `poki-setup-core::release::latest()`：先读 GitHub `stitchcc626/poki-freefall` 的 Releases，GitHub 不可用时回退 Gitee `stitchxin/poki-freefall`，选出 `app-2.0-beta.8`（2.0 build 8）。
- 准备更新时 `prepare(update)` 调 `release::fetch`，下载 IPA 与可选 `Poki-signing.zip`，用 Release 的 `SHA256SUMS` 校验后再签名；来源为 Gitee 时自动下载并拼接分片后再做同一校验。
- 无 Apple 账户时可用“Update with 全能签”：`fetchUpdateForExternalSigning()` → launcher `fetch_update` → `release::latest()` + `release::fetch()` 下载并校验未签名 IPA，返回本地路径后经系统分享面板（`UIActivityViewController`）交给全能签签名安装；不修改签名状态、不要求登录。

## 验证记录（2026-12-18，3.0 build 20 — 自动化性能优化）

- 真机基线（build 19，197.3 s，25 次调用）：Chat 26 轮=157.7 s（80%）；决策门 21 次、8 次误拦（5 次 swipe/scroll/drag）导致额外约 48 s；末次点击被 Live Activity 抢占中止。
- 优化：只门控 tap/long_press/type；仅 ≥0.85 置信否定才拦截；决策失败冷却 90 s；提问措辞校准；自动化任务自动隐藏 Live Activity；Swipe/Scroll/Drag/Launch/Button/Wait 直接放行。
- 真机 build 20 复测（同任务，decision-1）：等时 193.7 s 对比：23 轮/151.1 s 模型（vs 26 轮/157.7 s）、16 次决策（vs 21）、拦截 0（vs 8）、Live Activity 干扰 0（vs 有）。
- 长跑 409.6 s：任务仍未完成（51 轮/309 s 模型、39 决策、7 拦截、0 Live Activity），只读截图显示京东「可用券 0 / 不可用券 4」——当前账号无法满足 0 元条件，已手动中断。
- 结论：决策门与 Live Activity 优化生效；Chat 模型 ~6 s/轮仍是主要成本；由于外部无券，未获得最终完成时间，等时对比已量化改善。
- 安装：build 20 真机已安装（3.0 (20)，pymobiledevice3 streaming install 已签名 IPA）；GitHub 487415919 / Gitee 1472155；IPA 118,554,670 B SHA-256 9a4b7a76…13d7d；commit 5e48495。

## 验证记录（2026-12-18，真机联调 + 3.0 build 19 决策门）

- 已安装真机 build 19（3.0 (19)）；配置 quickFixes.choice=account、custom opencodego / jev-1.14。
- build 18 普通 do 不经过 decider（仅 Routines/Repair/stillMeant）；build 19 在 Computer.actNow 增加决策门与 QuickFixes LoggingDecider。
- 真机日志 12:33: jev-1.14 实际请求 https://opencode.ai/inference/go/systemone/v1/systemone，返回 403 This model is not available in your country；决策门回退 Chat，任务成功（15.2 s）。
- 真机切换 decision-1（gemini-decision-1）后 12:36–12:37：决策门真实工作（两次拦下 0.40/0.29，不放行动作；按 Home p=0.93 通过；打开计算器 p=0.64 通过），任务成功（38 s，6 次工具调用）。
- 结论：代码/端点/启用链路已通；jev 被 OpenCode 区域限制 403 拒答。当前手机 Decisions 已切到可用的 gemini-decision-1。若要 jev，需在 OpenCode 侧解决区域/工作区隐私限制。
- 产物：IPA 118,556,870 B SHA-256 375d3340…5785e9；GitHub Release 487389174 / Gitee Release 1472002；commit c95912c；文档 docs/jev-not-called-fix.md。

## 验证记录（2026-12-18，3.0 build 18 — jev 决策模型启用链路与 zen/go 端点修复）

- 用户截图：Chat Base URL https://opencode.ai/zen/go/v1，Decisions API 配置 jev-1.14，页面推导 …/zen/go/v1/systemone。
- 探测证据：GET /zen/go/v1/models 200，jev-1.14 api.systemone.base_url=https://opencode.ai/inference/go/systemone/v1；POST /zen/go/v1/systemone 401（有效别名）；POST /zen/go/systemone/v1/systemone 405；随机路径 404；/inference/go/systemone/v1/systemone 401。
- 主因：QuickFixes.choice 默认 none，仅 Models › Decisions 选中才启用；Decisions API 保存不设 choice；save 强写 chatCompletions、test 用 effectiveDecisionFormat 可能误走 Chat。
- 修复：DecisionEndpoint 将 /zen 与 /inference Base 归一化到 canonical /inference/go/systemone/v1/systemone（paygo /inference/systemone/v1/systemone）并测试 12 组变体；Decisions 页加「用于 Decisions」开关、保存自动启用、启动一次性迁移 quickFixes.thirdPartyActivationMigrated；Test 按 effectiveFormat 检查；headers 加 x-opencode-client；Decisions 页默认只留开关+模型+状态句，技术细节进折叠高级设置；链接改 Decisions/Senses Settings。
- 验证：swiftc -parse 通过；JEV_ENDPOINT_CHECK_OK；build 18 BUILD SUCCEEDED；IPA 118,521,930 B SHA-256 11872df9…379c23；包内新标记全部存在；GitHub Release 487367830 / Gitee Release 1471753；code commit 923e611；真实 iPhone 端需用户更新 3.0 (18) 后确认自动启用日志与 jev 调用。

## 验证记录（2026-12-18，3.0 build 17 — Settings › Models 二次简化）

- 反馈：模型配置页仍过复杂。build 16 首屏同时有常用选择器、Effective Now 技术值、Auxiliary Models 链接、Local 推荐与 Providers，信息过载。
- 调整：Models 页收敛为「常用（仅 Chat + Decisions 两个选择器）」+「高级（默认折叠 DisclosureGroup）」。高级区保留原全部能力：Voice/Senses 选择器、Chat/Decisions 技术生效值、Decisions API / Senses API、Local 推荐、全部提供商与 Add Provider、原有 accessibilityIdentifier 与跳转/sheet。
- 文档：docs/models-settings-simplification.md（结构调整、前后对照、能力映射、自查、验证）。
- 兼容：未改存储键、默认路由/回退、格式自动选择或任何高级区选项。
- 验证：swiftc -parse 通过；build 17 BUILD SUCCEEDED；IPA 118,491,885 B SHA-256 329d5c6d…c8420f；包内旧术语 Third-Party API / Perception Model 计数为 0，新标记入包。GitHub Release 487351609 / Gitee Release 1471639；commit 58ee4e0。

## 验证记录（2026-12-18，3.0 build 16 — Settings › Models 设置审查与优化）

- 审计与改动清单：docs/models-settings-audit.md（10 组歧义→现状→调整→理由、自查表、兼容说明）。
- 改动：术语统一（Auxiliary Models/API、Decisions、Senses）；Models 页新增 Effective Now；Decisions API 页拆清 Chat provider/model/Base URL/API style，新增 Effective Values（模型/格式/端点/请求默认值）与 Automatic（推荐）格式；OpenCode 决策模型隐藏矛盾 Chat Completions 选项；In Use 选中值带提供方；Off→Off — Chat decides、Not configured；AddProvider 文案与能力行纠错；Senses 页统一 Senses API。
- 共享解析：FreefallKit DecisionEndpoint.effectiveFormat(saved:model:sharedBaseURL:) 供请求、页面、日志共用；日志补 prompt/typed 与 automatic/saved。
- 验证：swiftc -parse 全通过；宿主机断言 ENDPOINT_LOGIC_OK / EFFECTIVE_FORMAT_OK；build 16 BUILD SUCCEEDED；IPA 118,487,522 B SHA-256 77cd3bfb…e261；GitHub 487329335 / Gitee 1471478。旧配置与新默认行为兼容。

## 验证记录（2026-12-18，3.0 build 15 — OpenCode Go 决策模型 System One 路由修复）

- 官方资料（抓取于 2026-12-18）：OpenCode Go 文档 https://opencode.ai/docs/console/go/ 与 Console 模型文档 https://opencode.ai/docs/console/models/ 明确 Go Base 为 `https://opencode.ai/inference/go`，决策模型走 `https://opencode.ai/inference/go/systemone/v1/systemone`（OpenAI Decisions 为 `.../go/openai/v1/decisions`）；决策模型 ID `jev-1.14`、`gemini-decision-1`、`gpt-6-luna-decision`；问题类型 `noul`/`choice`/`score`。
- 根因：Models › Decisions 的自定义供应商路径在 `AccountDecisions.decider(.custom, model:)` 固定使用 PromptDecider（Chat Completions），jev 被发到聊天端点后失败并回退主模型；独立第三方 Decisions 的格式缺省 chatCompletions；`DecisionEndpoint` 对 `/inference/go/v1` 推导错误；QuickFixes 决策模型仅用于自动化检查/修复卡点，设置为 Off 时本就不会调用。
- 修复：`DecisionEndpoint` 统一 OpenCode 的 `/inference` 前缀推导（`/go`、`/go/v1`、`/go/openai/v1`、paygo `/inference`），新增 `suggestedFormat`；`AccountDecisions` 对 OpenCode jev/*-decision 自动构造 `SystemOneDecider`；`ThirdPartyModels.decider` 对 OpenCode 决策模型自动使用 SystemOne 并记录日志。决策优先/失败回退保持 QuickFixes 优先，失败/低置信/超时才回到主规划模型。
- 验证：官方端点无鉴权探测 HTTP 401；宿主机 Swift 逻辑自测 `ENDPOINT_LOGIC_OK`；FreefallKit `DecisionEndpointTests` 新增用例；build 15 xcodebuild **BUILD SUCCEEDED**，IPA `Poki-external-3.0-15.ipa` 118,404,937 B，SHA-256 `cde6608527e99db314382d6ccb9cf5c80ffd1d2743d7fc3d60d934bdd5b9df23`，Info 3.0 (15)，ReleaseNotes 21 条；GitHub Release 487086016；Gitee Release 1470059（清理 app-3.0-beta.9 三附件后上传 part1/part2/SHA256SUMS）。真机需用户用 OpenCode Go Key 更新到 3.0 (15) 后确认。

## 验证记录（2026-12-18，3.0 build 12–14 — DSH 内嵌聊天 / 侧边栏 / 首页远端 DSH / 上传与工具折叠）

- **build 12**（commit `8c0dc66`）：DSH 标签改为内嵌聊天（会话切换/新建、乐观发送与重试、停止、轮询、设置 sheet）；侧边栏分「远端 DSH」「本机记录」；ChatMode 新增 remoteDSH 并接入首页发送；消息气泡/TaskCard 排版修复。构建成功，IPA `Poki-external-3.0-12.ipa` 118,307,576 B，SHA-256 `513b416f…c99b4`；GitHub 486595283 / Gitee 1469437。真机用户确认基本正常，反馈大蓝色子代理通知与工具代码刷屏。
- **插件 1.1.0 消息流过滤**：DSH `user/message` 按 `source.kind` 过滤合成消息（subagent-settled/runtime-context/team-message/todo-reminder/agent-message 等），只保留真人 `kind:'user'`；`dsh.session.get` 读 500 条并仅保留最近 12 条 tool-call / 8 条 tool-result。真实会话 probe：user 3 / assistant 97 / tool 20，SYNTHETIC_USER_LEAKS 0；ws-test 28→29 步。
- **build 13**（commit `61ed9d6`）：DSH 聊天支持附件上传（PhotosPicker + fileImporter，照片压缩 JPEG、单文件 5MB/合计 7MB/最多 6 个）；插件 `dsh.message.send.files`：图片走 image 块，其他文件经 `ctx.fileUploads.uploadStream` 换 receiptId 后走 file 块；单帧上限 10MB。真实 DSH 上传链路测试：上传含暗号的 secret.txt，DSH 读取后回复 MANGO-7319（UPLOAD_CHAIN OK）。IPA `Poki-external-3.0-13.ipa` 118,378,651 B，SHA-256 `2515aeca…0a281`；GitHub 486734016 / Gitee 1469761。用户真机确认回形针菜单可用，但工具卡片仍刷屏。
- **build 14**（commit `fda990c`）：DSH 聊天默认只显示用户与 DSH 回复，工具折叠为「已调用 N 个工具」胶囊，展开仅显示工具名首行；打包 IPA `Poki-external-3.0-14.ipa` 118,398,985 B，SHA-256 `545d0c767ec87866d2e46e2610513e0a1106d18ec73d24217efbc51a689122c8`，Info 3.0 (14)，ReleaseNotes 20 条；GitHub Release 486892315（资产完整）；Gitee 1469955（清理 app-3.0-beta.8 三附件 116,481,263 B 腾配额后补传 part1/part2/SHA256SUMS；下载拼接 SHA-256 545d0c76…122c8 校验一致）。真机用户确认：工具折叠和上传都正常，DSH 收到并回复。
- **预览交付**：`ui-preview/` 含 4 个可交互 HTML（dsh-chat/sidebar/home-mode/home-chat）、index 画廊、4 张 AI 生成效果图（1024×1536，gpt-image-2.6-flare）与 NOTES/README；全部本地资源、无外链。

## 验证记录（2026-12-17，3.0 build 11 — DSH 底部标签页与页面改版）

- 提交 `5c38ed8`；tag `app-3.0-beta.11`；IPA `Poki-external-3.0-11.ipa` 118,183,079 B，SHA-256 `c98d99ccaccdf34a24e63ada2733e95eda36e4043c585e183e2ce3dd8f479453`。
- 改动：`ChatShellTab` 新增 `.dsh`（第四项，Chat/Console/Files/DSH，符号 personalhotspot）；`ChatView` 的 `shellContent` 在 DSH 标签内嵌 `DSHBridgeView(embedded:true)`，右上角菜单「DSH 互联」切到该标签；会话变化不再把 DSH 标签踢回 Chat。
- 页面改版：状态卡（在线/连接中/离线、设备、统计、连接/断开、可展开地址/端口/Token）、分段切换（DSH 会话/手机端会话）、卡片式会话列表（运行中优先、刷新/新建）、气泡式会话详情（用户/DSH/工具消息、2 秒轮询、输入框与运行中停止按钮）、本机会话卡片与切换。
- 构建：WSL simbox xcodebuild **BUILD SUCCEEDED**；Info.plist 3.0 (11)；ReleaseNotes.json 17 条首条 `app-3.0-beta.11`；二进制含 personalhotspot(2)、dsh.sessions.refresh、chat.more.dshbridge、DSH Bridge、dsh.bridge.host、Message DSH 等标记。
- 发布：GitHub Release `app-3.0-beta.11`（id 486414275）；Gitee Release `app-3.0-beta.11`（id 1468870，part1 60,000,000 + part2 58,183,079 + SHA256SUMS）。Gitee  quota 清理：删除 `app-3.0-beta.5` 的 3 个旧附件（115,957,344 B）。
- 真机：用户更新到 3.0 (11) 并确认底部 DSH 标签页显示正常、DSH 在线；`poki_app status` 显示 `appVersion:"3.0 (11)", appOnline:true`。

## 验证记录（2026-12-17，3.0 build 10 — DSH ↔ Poki 双向互联）

- 提交 `b39f758`；tag `app-3.0-beta.10`；IPA `Poki-external-3.0-10.ipa` 117,951,183 B，SHA-256 `28391c563a094024e93e1a2f515b02fcb60b1459c05eb323bbad12ef37207e05`。
- 改动：新增 iOS `Poki/Chat/Bridge/DSHBridge.swift` + `DSHBridgeView.swift`（URLSessionWebSocketTask、hello/心跳/重连、请求关联、app.* 反向处理、DSH 会话列表/详情/发送/停止/新建、本机会话列表）；菜单新增「DSH 互联」；本地化 27 键；`project-base.yml` 版本 10。
- DSH 插件（工作区 `20261217_v1/poki-dsh-bridge`）：零依赖 Node HTTP/WS（RFC6455 手写帧）、Token 鉴权、`poki_app`/`poki_bridge_status` 工具、sessionController 会话控制、app.* 转发；`node test/ws-test.mjs` 26 步全绿；本机 profile 手动 junction+patch 热加载成功（官方 plugin_manager 因内置 pnpm 缺失失败，README 已补手动安装/卸载兜底）。
- 真实 DSH + Node 模拟 iPhone：在线状态、会话列出/读取（真实 5 条消息）、新建会话、发送 prompt 收到真实模型回复 `PONG`、task.stop accepted；DSH→App 的 status/sessions/read/send/set_mode/get_mode/stop 全部成功，断开后 appOnline=false 且转发返回 offline。
- 真实 iPhone（build 10，经 WebTunnel 连接）：`poki_bridge_status` 显示 iPhone 3.0 (10) 在线；`poki_app` sessions 返回 4 个真实手机会话，read 读取真实消息；发送测试消息后收到 `DSH_BRIDGE_OK`；`set_mode sandbox` 生效、`sleep 60` 任务 running=true 后 stop 生效（出现「已停止。」），恢复 auto；用户在手机端 DSH 页面看到 DSH 会话并发送 `PHONE_BRIDGE_OK` 收到 DSH 回复。
- 发布：GitHub Release `app-3.0-beta.10`（id 486354972）；Gitee Release `app-3.0-beta.10`（id 1468633，part1 60,000,000 + part2 57,951,183 + SHA256SUMS）。Gitee 配额清理：删除 `app-3.0-beta.2`、`app-3.0-beta.3`、`app-3.0-beta.4` 旧附件（合计约 330 MB）。

## 验证记录（2026-12-17，3.0 build 9 — 权限最大化 / AI 自主决定 / 菜单扩展 / 技能插件 / 上下文 / 文件区）

### 3.0 build 9
- 代码提交：`d06d995`（main = freefall-main），tag `app-3.0-beta.9`；GitHub 与 Gitee main/tag 均已推送。
- 功能：
  - iOS 能力最大化：`Poki/Capabilities/`（15 项权限审计/申请 + 8 项需 profile 授权能力清单 + BGProcessingTask）；`project-base.yml` 增加 `processing` 后台模式与 `.processing` 任务标识、`LSSupportsOpeningDocumentsInPlace`、9 条用途说明、50 个查询 scheme。
  - AI 自主决定模式：`ChatMode.auto`；`ChatModel` 同时提供手机工具与 `shell`，`Harness.autoModeInstructions` 允许按步骤自由切换。
  - 右上角菜单：沙盒终端、沙盒浏览器、对话文件管理、上下文管理（自动压缩开关/阈值 + 立即压缩）、Token 用量、思考强度（`ChatThinkingStrength`）、技能与插件、设备能力、清空本次对话。
  - 技能/插件：`Poki/Skills/`（SKILL.md 解析、安装/创建/启停/删除、按任务匹配注入）与 `Poki/Plugins/`（dsh 形态 package.json 兼容、JavaScriptCore 运行时、host.log/storage/notify、ToolSpec 接入 `ChatModel.modelLoop`/`performCall`）。
  - 上下文：PiLoop 统计 token 用量并接入思考强度、自动/手动摘要压缩；`ChatMetricsStore` / `ChatContextStore` / `ChatContextCompactor`。
  - 文件区 v2：iPhone Documents 与沙盒 `/var/poki/workspace` 双源，按类型分类，浏览/新建/导入/重命名/删除/移动/复制/编辑/预览/分享/跨源复制。
  - nanoMuse 评估报告：`docs/nanomuse-essence-evaluation.md`（15 项候选，P0 建议 3 项，仅报告未实施）。
- 本地化：Localizable.xcstrings 3306 键（新增 AI Decides、菜单、终端/浏览器、权限、上下文、文件、技能插件文案，en/zh-Hans/zh-Hant）；InfoPlist.xcstrings 19 键。
- 验证：
  - `swiftc -parse` 全量改动/新增 Swift（168+ 文件）通过；
  - xcodebuild（WSL simbox 工具链，`PokiExternal` Debug, arm64, 无签名）：**BUILD SUCCEEDED**；
  - Rust `release::tests`：**20 passed, 0 failed**；
  - 文件区纯逻辑 harness：77/77 断言通过；SkillPluginTests（17 个 XCTest）与 ContextManagementTests 仅语法解析，因本机无 XCTest 宿主未运行；
  - 打包 `Poki-external-3.0-9.ipa`：117,754,244 字节，SHA-256 `b8ac0a24566025cd32ca5d18146862ea02b7fb7a21c3d4388b8a6d64c1b63e51`；Info.plist 3.0 (9)；包内 LaunchScreen.storyboardc/Assets.car/Widget Assets.car/alpine-rootfs.zip/libvdso.so.elf 齐全；ReleaseNotes.json 15 条首条 `app-3.0-beta.9`；二进制含 chat.more.terminal/context/skills/capabilities、AI Decides、Context Management、Skills & Plugins、Device Capabilities、files.room 等标记。
  - GitHub Release：`app-3.0-beta.9`（id 486281046），资产 IPA + SHA256SUMS；Gitee Release：`app-3.0-beta.9`（id 1468354），part1 60,000,000 + part2 57,754,244 + SHA256SUMS。
  - 匿名校验：GitHub 匿名下载完整 IPA 117,754,244 B，SHA-256 `b8ac0a24…b63e51` MATCH；Gitee 匿名下载 `SHA256SUMS` 与 GitHub 内容一致，附件列表大小 part1 60,000,000 + part2 57,754,244 = 117,754,244。Gitee 全量匿名重下因 `foruda.gitee.com` 限速约 60 KB/s 且不支持 Range，本轮窗口内未完成（待补测）。
  - Gitee 配额（1 GB）：为上传 build 9，沿用清理最旧 3.0 附件的策略，删除 `app-3.0-beta.2` 与 `app-3.0-beta.3` 的 6 个旧附件（共 220,925,531 字节）；其余旧版本附件未动。
- 未实测（无真机）：新菜单面板在真机上的布局/交互、权限弹窗与 BGProcessingTask 实际调度、JavaScriptCore 插件在真机上的桥接、读取/写入文件到真实 Documents 与沙盒路径。

## 验证记录（2026-12-17，3.0 build 8 — 命令释义行 + 点击打开命令框）

### 3.0 build 8（沙盒命令改为可读释义行，点击释义才进命令框）
- 代码推送：`main` = `435896a`（`feat(sandbox): readable command explanations with tap-to-open command box (3.0 build 8)`），tag `app-3.0-beta.8` → `435896a`；GitHub 与 Gitee main/tag 均已推送（docs 提交紧随其后）。
- 新文件：`Poki/Chat/Sandbox/SandboxCommandExplanation.swift`（纯 Foundation 释义规则 `SandboxCommandExplainer`：analyze.py / work.py / pip / ls / cat / mkdir / grep / curl / git / node / bash / echo / rm / cp / mv / chmod / unzip / pwd / cd / 兜底；`task:` 行提取、空白折叠与截断；Icon→SF Symbol）、`SandboxCommandExplanation+Localized.swift`（`AppLocalization` + `LocalizedStringResource(stringLiteral:)` 本地化入口）、`PokiTests/SandboxCommandExplanationTests.swift`。
- 修改：`SandboxCommandCard.swift` 重写为「命令释义行」按钮（状态点 + 30pt 图标块 + 标题/说明/结果 + 状态徽标 `Running · Ns` / `Done · Xs` / `Failed · exit N` / `Timed Out` / `Cancelled` / `Interrupted` + `›`；不再显示 `$ 命令行` 与输出；整行点击 `showDetail`；保留 `SandboxOutputText`、`SandboxStatusLook`（新增 `statusText`、badge 改可读文案）、`StatusDot` 供命令框复用）；`SandboxCommandDetail.swift` 标题改 `Command Box`、新增释义头部（标题/说明/结果）、状态 chip 用 `statusText`；`ConsoleRoom.swift` 追加脚注 “Commands are listed as plain descriptions; tap any description to open the command box with the raw command and output.”；`ChatView.swift` 去掉已无用的 `showConsole` 参数/call（`ChatTranscript` 同步）；`Shared/Localizable.xcstrings` 新增 55 键 × en/zh-Hans/zh-Hant（含 `Command Box`、释义标题/说明/结果、`Handling in the sandbox: %@`、`Run Python script %@`、`List Separator` 等）；`Shared/ReleaseNotes.json`（14 条，首条 `app-3.0-beta.8`）；`project-base.yml`（CURRENT_PROJECT_VERSION = 8）。
- 构建：`sync → assets → stubcodex → xcodegen → xcodegen2 → build3` → `/tmp/app-build.log` 末尾 `** BUILD SUCCEEDED **`（注意：构建途中修改 `scripts/wsl-build.sh` 插入 package30b8 导致外层 bash EOF 退出码 1，产物已成功生成；随后 `bash -n` 通过并正常打包）。
- 包内校验（`Poki-external-3.0-8.ipa`）：`LaunchScreen.storyboardc`、`Assets.car`、Widget `Assets.car`、`alpine-rootfs.zip`、`libvdso.so.elf` 均在；Info.plist `3.0 (8)` + `nz.zheha.pokifreefall`；`ReleaseNotes.json` 14 条首条 `app-3.0-beta.8`；二进制标记 `Command Box`(1)、`Run data analysis script analyze.py`(1)、`Handling in the sandbox: %@`(1)、`chat.more`(1)、`shell.tab.`(2)、`chat.mode`(3)。
- 测试：新增 `PokiTests/SandboxCommandExplanationTests.swift`（analyze/work（含 task 行与结果可见性）/pip/常见动词/未知兜底/clip/task 行；`swiftc -parse` 0 error；本机无 XCTest 宿主未运行）；独立 Swift 自测（WSL Linux Swift 6.4.3 编译真实 `SandboxCommand.swift` + `SandboxCommandExplanation.swift` + harness）：39 项断言 ALL_OK（含 `%@` 模板中文格式化）。
- GitHub Release：`app-3.0-beta.8` prerelease（id 486171142），资产 `Poki-external-3.0-8.ipa`（116,481,173 字节）+ `SHA256SUMS`。
- Gitee Release：`app-3.0-beta.8`（id 1467965），part1 60,000,000 + part2 56,481,173 + `SHA256SUMS`。
- Gitee 配额处置（用户确认 clean-oldest-3x）：上传 part2 时 Gitee 返回 400「验证失败：文件大小已超出仓库附件配额：1 GB」（10 个发行版附件合计 1,073,119,292 B ≈ 1.0 GB）；经用户选择，删除 `app-3.0-beta.1` 的 3 个附件（part1 60,000,000 + part2 51,558,961 + SHA256SUMS 90，attach id 4190183/4190184/4190185，均 204），并在 3.0-beta.1 发行版正文补注“附件已清理，请到 GitHub Releases 下载”；随后补传 part2+SHA256SUMS 均 201。其余版本（2.0-*、3.0-beta.2–7）附件未动。
- SHA-256（双源一致，匿名校验）：`3307f6ff15fc72961e71ab53e03acd609c5e0ae8d2ed0e24fc589dfd4f01890d`（GH_SUMS / GH_IPA / GITEE_JOIN 均 MATCH）。
- 未实测项（无真机）：真机释义行换行/动态字体/触感、命令框 sheet 布局与滚动、运行中徽标计时动画；未运行 XCTest 宿主。

## 验证记录（2026-12-17，3.0 build 7 — 主界面新壳层 + Linux 沙盒命令行流式输出）

### 3.0 build 7（nanoMuse 式壳层：Chat / Console / Files + 沙盒命令流式卡，多智能体协同实现）
- 多智能体协同：3 名子智能体并行实现——`sandbox-core`（SandboxCommand + ChatModel 流式/停止/恢复 + LinuxSandbox 取消加固）、`sandbox-ui`（ANSIText + 命令卡/详情/ConsoleRoom/FilesRoom + SandboxConsoleTests）、`shell-chrome`（ChatShellTab / ShellTabBar / ChatHeaderBar）；主智能体定接口契约（implementation-contract.md）、改 `ChatView` 集成（`shellContent`、浮层头部、底栏、Console/Files 层、`.sandbox` 行、详情 sheet）、补本地化、构建与发版。
- 代码推送：`main` = `0c595e1`（`feat(shell): Muse-style Chat/Console/Files shell with streaming sandbox command cards (3.0 build 7)`），tag `app-3.0-beta.7` → `0c595e1`；GitHub 与 Gitee 的 main/tag 均已推送。
- 新文件：`Poki/Chat/Sandbox/{SandboxCommand,ANSIText,SandboxCommandCard,SandboxCommandDetail,ConsoleRoom,FilesRoom}.swift`、`Poki/Chat/Shell/{ChatShellTab,ShellTabBar,ChatHeaderBar}.swift`、`PokiTests/SandboxConsoleTests.swift`。
- 修改：`ChatModel.swift`（`ChatEntry.Kind.sandbox(SandboxCommand)`；`performCall` 的 `shell` 插入 running 条目 + `onLine` 经 `SandboxLineBuffer` 约 80ms 一批写回 entries；`stop` 调 `LinuxSandbox.cancel(session:)` 并立即标 cancelled（后台返回不覆盖）；`applyRestoredSession` 对 `.sandbox` 调 `normalizeForRestore()`（running → interrupted）；`timeout_ms` 缺省修正为 300_000 ms）；`ChatView.swift`（`shellContent` 壳层、`ChatHeaderBar` 替换 ChatTopBar、`ShellTabBar` 在 composer 下方且 `writing` 时隐藏、Console/Files 房间层、ChatTranscript 的 `.sandbox` 行、`.sheet(item:)` 详情、切换会话回 Chat）；`PokiDetailsView.swift`（搜索索引 `searchableText` 与 `author` 补 `.sandbox`）；`LinuxSandbox.swift`（cancel epoch + cancelledIDs 关闭 prepare/等槽与 spawn→pid 窗口竞态）；`Shared/Localizable.xcstrings`（新增 21 键 × en/zh-Hans/zh-Hant）；`Shared/ReleaseNotes.json`；`project-base.yml`（CURRENT_PROJECT_VERSION = 7）。
- 构建：`sync → assets → stubcodex → xcodegen → xcodegen2 → build3` → BUILD SUCCEEDED（首次应用源码即通过；补 2 个文案键重建再次通过）。
- 包内校验（`Poki-external-3.0-7.ipa`）：`LaunchScreen.storyboardc`、`Assets.car`、Widget `Assets.car`、`alpine-rootfs.zip`、`libvdso.so.elf` 均在；Info.plist `3.0 (7)` + `nz.zheha.pokifreefall`；`ReleaseNotes.json` 13 条、首条 `app-3.0-beta.7`；二进制含 `chat.more`(1)、`shell.tab.`(2)、`Sandbox Command`(1)、`View full output in Console`(1)、`Jump to latest`(1)、`chat.mode`(3)。
- 测试：新增 `PokiTests/SandboxConsoleTests.swift`（ANSIText + SandboxCommand 用例；`swiftc -parse` 0 error，本机工具链无 XCTest 宿主未运行）；独立 Swift 自测（WSL Linux Swift 6.4.3 编译真实 `SandboxCommand.swift` + `ANSIText.swift` + harness）31 项断言全过（ALL_OK：颜色/粗体/暗淡、`\r` 覆盖、退格、Tab、非 SGR CSI/OSC 丢弃、未知 SGR 忽略、亮色、中文；追加/finish/恢复/Codable 往返/头尾 32KB 截断/截断后追加/中文截断与边界）。
- GitHub Release：`app-3.0-beta.7` prerelease（id 486103369），资产 `Poki-external-3.0-7.ipa`（116,482,254 字节）+ `SHA256SUMS`。
- Gitee Release：`app-3.0-beta.7`，part1 60,000,000 + part2 56,482,254 + `SHA256SUMS`。
- SHA-256（双源一致，匿名校验）：`0ee64fd2262a7daffdc52fdf087466b49c77504b759b09dad1fd1c5708115a96`（GH_SUMS / GH_IPA / GITEE_JOIN 均 MATCH）。
- 未实测项（无真机）：真机壳层观感、安全区与 iOS 26 软滚动边缘、键盘弹出/收起时底栏隐藏、Files 预览各文件类型、停止取消竞态的实际时序；未运行 XCTest 宿主。
- 与设计稿的取舍：头部中栏沿用 `PokiHead`（保住 Bear 飞行动画锚点与名称菜单）；右侧 `•••` 菜单为新对话 + Outfits（复用既有键）；底栏在 composer 之下、`writing` 时隐藏；内容滚过头部依赖 iOS 26 `safeAreaBar`/软滚动边缘（旧系统为安全区 inset）。

## 验证记录（2026-12-17，3.0 build 6 — 输入区模式选择：iOS 自动化 / 沙箱处理）

### 3.0 build 6（输入区「处理方式」模式按钮 + 按模式分流）
- 代码推送：`main` = `c8add72`（`feat(composer): request mode selector - iOS automation or Linux sandbox handling (3.0 build 6)`）；tag `app-3.0-beta.6` 指向 `c8add72`；GitHub 与 Gitee 均已推送 main 与 tag。
- 输入区：`ComposerInputView` 在发送按钮左侧增加胶囊 `Menu` 按钮（`composer.mode`），两个互斥选项「在 iOS 里执行自动化」/「在沙箱里处理用户提出的问题」（选中项带对勾）；选择经 `@AppStorage` 持久化（UserDefaults 键 `chat.mode`），默认 `automation`（与旧行为一致）；文案入 `Localizable.xcstrings`（en/zh-Hans/zh-Hant：iOS Automation / Sandbox / Run automation on iOS / Handle the request in the sandbox / Request Mode）。
- 分流：`prepareSend` 在发送时读取 `ChatMode.current` 写入 `PreparedSend.mode`：
  - automation：现有提示词（`Harness.taskInstructions(..., includeShell: false)`）与 phone 工具（`Harness.toolSpecs(..., includeShell: false)`），Freefall 快路径与 direct 引擎仅在 automation 生效；
  - sandbox：`Harness.sandboxTaskInstructions()`（经 `FreefallMode.guarded` 注入破甲覆盖层）+ `Harness.sandboxToolSpecs(asking:)`（仅 `shell`，可选 `ask_user`），不加载 connectors，不规划 Split View；`modelLoop(..., mode:)` 在模式变化时重建 PiLoop 且不携带旧消息。
- 构建：`sync → assets → stubcodex → xcodegen → xcodegen2 → build3` → BUILD SUCCEEDED；IPA 主 App/Widget 均 3.0 (6)；`LaunchScreen.storyboardc`、`Assets.car`、Widget `Assets.car`、`alpine-rootfs.zip`、`libvdso.so.elf` 均在；二进制含 `chat.mode`(3)、`sandboxToolSpecs`(2)、`sandboxTaskInstructions`(2)、`Run automation on iOS`(1)、`Handle the request in the sandbox`(1)。
- GitHub Release：`app-3.0-beta.6`，prerelease；资产 `Poki-external-3.0-6.ipa`（115,983,615 字节）+ `SHA256SUMS`（90 字节）。
- Gitee Release：`part1` 60,000,000 字节、`part2` 55,983,615 字节、`SHA256SUMS`。
- SHA-256（双源一致，匿名校验）：`68bf74f82e764da5caf9a4274b8d35b60a3daa08b440af234e527d6240e3d20f`。
- 未实测项（无真机）：模式按钮的真机交互、两种模式的实际运行结果；仅验证到构建、包内容与下载哈希。

## 验证记录（2026-12-17，3.0 build 5 — 启动闪退修复）

### 3.0 build 5（补回构建漏掉的启动屏/资源目录；含 build 4 全部功能）
- 崩溃报告（`Poki-2026-12-17-074057.ips`）：Poki 3.0 (3)、iPhone OS 27.2 (24B119)；`EXC_CRASH / SIGABRT`，ASI `abort() called`；主线程栈：`__pthread_kill → abort → __abort_message → demangling_terminate_handler → _objc_terminate → __cxa_throw → objc_exception_throw → +[UIStoryboard storyboardWithName:bundle:] → LaunchCurtain.makeUIView`；启动到崩溃约 0.31 秒。
- 根因：3.0 (3)/(4) 构建只跑了 `sync` 没跑 `assets`。`make-assets-linux.py` 生成的 `Poki/LaunchScreen.storyboard`、`Poki/Assets.xcassets`、`PokiWidgets/Assets.xcassets`、`LaunchImages` 不在 git 里，`sync` 的 `rsync --delete` 把它们从 WSL 构建树删掉 → 包内缺 `LaunchScreen.storyboardc`、`Assets.car`、`LaunchBackdrop/Wordmark/Bear` 图（对照 3.0-2 包确认）→ `LaunchCurtain` 的 `UIStoryboard(name:"LaunchScreen")` 抛 NSException → SIGABRT。
- 修复：构建链改为 `sync → assets → stubcodex → xcodegen → xcodegen2 → build3`；`assets` 输出 `launch version 9a690111f9`。3.0 (5) 包内已验证：`LaunchScreen.storyboardc/Info.plist`、`UIViewController-launch.nib`、`launch-view-root.nib`、`Assets.car`（4,672,853 字节）、`LaunchBackdrop.png`、`LaunchBear@2x.png`、`LaunchWordmark@3x.png`、`LaunchWordmarkDark@3x.png`、`PlugIns/PokiWidgets.appex/Assets.car`（1,690,366 字节）均在。
- 代码推送：`main` = `00161f6`（`fix(build): restore generated launch screen and asset catalog; ship 3.0 build 5 ...`）；tag `app-3.0-beta.5` 指向 `00161f6`；GitHub 与 Gitee 均已推送 main 与 tag。
- 构建：xcodebuild **BUILD SUCCEEDED**；IPA 主 App 与 Widget 均 3.0 (5)，无签名，主二进制 230,911,936 字节；`ReleaseNotes.json` 11 个版本，最新 `app-3.0-beta.5`；`alpine-rootfs.zip` 与 `libvdso.so.elf` 仍在包内。
- GitHub Release：`app-3.0-beta.5`，prerelease；资产 `Poki-external-3.0-5.ipa`（115,957,254 字节）与 `SHA256SUMS`（90 字节）。
- Gitee Release：`app-3.0-beta.5`，prerelease；资产 `part1`（60,000,000 字节）、`part2`（55,957,254 字节）、`SHA256SUMS`。
- SHA-256（双源一致，匿名校验）：`44c4133051ff90d50e666d8d1904f79a70db53a0392e4d20eeabfd11c83f7653`。
- 技能：`~/.dsh/skills/simbox-ios-build/SKILL.md` 与 `~/.dsh/skills/poki-freefall-release/SKILL.md` 的构建链补上 `assets` 步骤与本次教训。
- 未实测项（无真机）：build 5 在真机上启动是否完全恢复（包内容已核对）、其余见前。

## 验证记录（2026-12-17，3.0 build 4 — 自定义供应商决策模型 + 更新包本地缓存）

### 3.0 build 4（Decisions 列出自定义供应商模型 + 已验证 IPA 缓存复用）
- 代码推送：`main` = `e7c65a7`（`feat(models,updates): decision models for custom providers, cached verified update IPAs (3.0 build 4)`）；tag `app-3.0-beta.4` 指向 `e7c65a7`；GitHub 与 Gitee 均已推送 main 与 tag。
- 决策模型根因：`ModelUses.ProviderRef.uses` 对 `.custom` 只有 `[.chat, .voice]`；`ModelPicks.groups` 对自定义供应商 `case .decision: items = []`；`AccountDecisions.canDecide(.custom)` 为 false。于是 Models › Decisions 只显示 Third-Party API 的一个已配置项（`gpt-6-luna`），而聊天列表（`ModelCatalog.all(.custom)`）含 OpenCode Go 合并目录中的 `jev-1.14` 等。线上实测：`https://opencode.ai/zen/go/v1/models` 与 `https://opencode.ai/inference/go/v1/models` 均返回 37 个（30 chat / 4 decision / 3 embedding）；decision = `jev-1.14`、`gemini-decision-1`、`gpt-6-luna-decision`、`gemini-decision-2`。
- 决策模型修复：`uses` 加 `.decision`；`groups` 为自定义供应商生成决策项（`AccountDecisions.models(.custom)` 中属于该供应商且已勾选的模型）；`DecisionOffers.offered(.custom)` 默认勾选 id 含 `decision` 或 `jev` 的自定义模型；`canDecide` 允许 `.custom`；`AccountDecisions.decider` 新增 `.custom` 分支与 `askCustom`（该供应商主地址 + Key，经 pi `completeSimple`）。
- 更新包缓存：`desktop/core/src/release.rs` `fetch_with` 为通过 SHA256SUMS 的 IPA 同目录写 `<ipa>.sha256` 旁路；后续同 tag 的 fetch 若旁路与文件 SHA-256 一致，直接返回缓存（不联网取 SHA256SUMS、不重下 IPA）；文件缺失/不匹配时删除旁路重下；新增测试 `verified_ipa_is_cached_for_version_switching_without_network`。`cargo test -p poki-setup-core --no-default-features release::tests` → 20 passed, 0 failed。
- 构建：launcher 重建（`libpoki_launcher.a`，1m01s）；xcodebuild → **BUILD SUCCEEDED**；IPA 主 App 与 Widget 均 3.0 (4)，无签名，主二进制 230,803,032 字节；包内 `alpine-rootfs.zip`、`libvdso.so.elf` 仍在；二进制含 `jev-1.14` 4 处、`askCustom` 8 处、`checksum_sidecar` 2 处；`ReleaseNotes.json` 10 个版本，最新 `app-3.0-beta.4`。
- GitHub Release（匿名 API）：`app-3.0-beta.4`，`prerelease=true`；资产 `Poki-external-3.0-4.ipa`（109,319,837 字节）与 `SHA256SUMS`（90 字节）。
- Gitee Release（匿名 API）：`app-3.0-beta.4`，`prerelease=true`；资产 `Poki-external-3.0-4.ipa.part1`（60,000,000 字节）、`part2`（49,319,837 字节）、`SHA256SUMS`。
- 未实测项（无真机环境）：自定义供应商决策模型在真机上的实际请求（OpenAI 兼容端点对 PromptDecider 文本 JSON 的回答质量）、切换版本命中本地缓存的实际 UI 路径；其余见前。

## 验证记录（2026-12-17，3.0 build 3 — 内置 Linux 沙箱）

### 3.0 build 3（iSH-ARM64 Alpine 沙箱 + shell 工具 + 拒答重试 + GPLv3 许可说明）
- 代码推送：`main` = `847cc81`（`feat(linux): embed iSH-ARM64 Alpine sandbox with shell tool, refusal recovery and GPLv3 notice (3.0 build 3)`）；tag `app-3.0-beta.3` 指向 `847cc81`；GitHub 与 Gitee 均已推送 main 与 tag。
- GitHub Release（匿名 API）：`app-3.0-beta.3`，`draft=false`，`prerelease=true`，资产 `Poki-external-3.0-3.ipa`（109,320,562 字节）与 `SHA256SUMS`（90 字节）。
- Gitee Release（匿名 API）：`app-3.0-beta.3`，`prerelease=true`；资产 `Poki-external-3.0-3.ipa.part1`（60,000,000 字节）、`part2`（49,320,562 字节）、`SHA256SUMS`；分片拼接与 GitHub 完整 IPA 逐字节一致。
- IPA 校验：主 App `nz.zheha.pokifreefall` / 3.0 (3)、Widget `nz.zheha.pokifreefall.widgets` / 3.0 (3)、无签名；主二进制 230,782,904 字节（arm64 Mach-O）；`ReleaseNotes.json` 9 个版本，最新 `app-3.0-beta.3`；包内 `alpine-rootfs.zip`（3,984,112 字节；523 条目，含 `alpine-rootfs/data/` 与 `meta.db`）、`libvdso.so.elf`（3,072 字节，aarch64 ELF）、`RootfsPatch.bundle`；二进制含 `ISHKernel` 119、`ISHShellExecutor` 62、`/var/poki/workspace` 4、`linuxShellInstructions` 7、`Freefall Unrestricted Mode` 2 等标记；符号含 `+[ISHKernel shared]`、`-[ISHKernel bootWithRootPath:]`。
- iSH 源码：按 nanoMuse 子模块 pin `3f6384c7` 在 WSL 交叉编译 `libish.a`（508,208 字节）/ `libish_emu.a`（去重 gadgets 后重建，md5 `f4b8538368311377c666ec87a46802db`）/ `libfakefs.a`（22,184 字节），均 arm64 Mach-O；`bits.S` 4 个重复 gadget 本地补丁（`native/ish/patches/0001-remove-duplicate-gadgets-from-bits.S.patch`）。
- 匿名双源下载校验（`verify_release_30b3.py`）：GitHub 完整 IPA 与 Gitee part1+part2 拼接均为 109,320,562 字节、SHA-256 `576f22c613a1e2ee8f161bc1f63b0b966a25d0825489348c60902a5356bde485`；`SHA256SUMS` 内容一致。
- 未实测项（无真机交互环境）：沙箱 kernel boot（fakefs 挂载/PID 1/设备节点/procfs/devpts/DNS/fork guard）、rootfs 首次解压、`shell` 工具执行与 `/var/poki/workspace` 路由、并发/超时/取消、PiLoop 拒答重试的实际运行；仅验证到编译、链接、包内容与匿名下载哈希。本机既有降级：codex-voice 桩库、MLX 本地模型不可用。
- 构建与实现记录：`docs/nanomuse-port-4-implementation.md`。

## 验证记录（2026-12-17，3.0 build 2）

### 3.0 build 2（OpenCode 全量模型 + 日志设置 + 默认操作提示词 + 自定义实时语音 + 资源镜像）
- 代码推送：`main` = `57ba289`（`feat(models,logs,voice,assets): OpenCode full model merge, task log levels, default iPhone guide, custom live voice, project mirrors (3.0 build 2)`）；tag `app-3.0-beta.2` 指向 `57ba289`；GitHub 与 Gitee 均已推送 main 与 tag。
- GitHub Release（匿名 API）：`app-3.0-beta.2`，`draft=false`，`prerelease=true`，资产 `Poki-external-3.0-2.ipa`（111,604,789 字节）与 `SHA256SUMS`（90 字节）。
- Gitee Release（匿名 API）：`app-3.0-beta.2`，`prerelease=true`；资产 `Poki-external-3.0-2.ipa.part1`（60,000,000 字节）、`part2`（51,604,789 字节）、`SHA256SUMS`；分片拼接与 GitHub 完整 IPA 逐字节一致。
- IPA 校验（`verify-build30b2-ipa.py` → `BUILD30B2_IPA_VERIFY_OK`）：主 App `nz.zheha.pokifreefall` / `PokiFreeFall` / 3.0 (2)；Widget 3.0 (2)；无签名；主二进制 229,843,680 字节；图标 MAD 0.000；`Assets.car` 与 `ReleaseNotes.json`（8 个版本，含 `app-3.0-beta.2` 说明）均在；`zh-Hans` 2988 键（新增 Record Task Logs / Use for Live Voice / Full (model requests and responses) 等）；二进制含 `opencode.ai/console/api/v1`、`opencode.ai/inference/go/v1`、`Fast, accurate iPhone operation`、`Use for Live Voice`、`raw.githubusercontent.com/stitchcc626/poki-freefall/main/mirror/DDI` 等标记。
- Swift 单测（WSL swift test）：`OpenCodeModelsTests` 5 passed（目录地址推导、Console/Models 解析与过滤、合并去重）；`DDITests` 4 passed（镜像地址后缀、下载校验、Cryptex/Personalized 切换、URLSession transport）。
- 镜像可访问性：推送后匿名 `curl` 验证 GitHub raw（200，快捷指令 23,401 字节 / DDI BuildManifest 804,097 字节）与 Gitee raw（-L 后 200，大小同上）。
- 匿名双源下载校验（`verify-release-build30b2.py`）：GitHub 完整 IPA 与 Gitee part1+part2 拼接均为 111,604,789 字节、SHA-256 `fa0c62386f37b5a76b7abd7cc641598e3ce8ba32ff77102c5d3e35b1f67d0100`；`ANON_DUAL_SOURCE_OK`。
- 真实客户端示例（WSL examples，断言已更新到 build 2）：`verify_update` → `RELEASE tag=app-3.0-beta.2 version=3.0 build=2 source=Github`、`NEWER_THAN_3_0_1=true`、`UPDATE_CHECK_AND_FETCH_OK`；`verify_gitee` → `parts=2`、`GITEE_FALLBACK_FETCH_OK`；`verify_fetch` → `DIRECT_FETCH_OK`；`LIVE_POKI_CLIENT_VERIFY_OK`。
- 未实测项（无真机交互环境）：真机上的日志开关/粒度切换界面、自定义供应商 Live Voice 会话、`shortcuts://import-shortcut` 的真实导入面板、提示词注入后的真机任务速度与准确率变化；已由构建、单测、raw 镜像访问校验、匿名双源下载与真实 release 逻辑示例覆盖。

## 验证记录（2026-12-17，3.0 build 1）

### 3.0 build 1（下载整体进度 / 取消 / 续传 / 手动选源）
- 代码推送：`main` 功能提交 `eff67d8`（`feat(updates): overall download progress, cancel, resume and manual source pick (3.0 build 1)`）与续传修正 `eaf15bd`（`fix(updates): resume from on-disk bytes when the host ignores Range (3.0 build 1)`）；tag `app-3.0-beta.1` 指向 `eaf15bd`；GitHub 与 Gitee 均已推送 main 与 tag。
- GitHub Release（匿名 API）：`app-3.0-beta.1`，`draft=false`，`prerelease=true`，资产 `Poki-external-3.0-1.ipa`（111,558,961 字节）与 `SHA256SUMS`（90 字节）。
- Gitee Release（匿名 API）：`app-3.0-beta.1`，`prerelease=true`；资产 `Poki-external-3.0-1.ipa.part1`（60,000,000 字节）、`Poki-external-3.0-1.ipa.part2`（51,558,961 字节）、`SHA256SUMS`；分片按序拼接与 GitHub 完整 IPA 逐字节一致。
- IPA 校验（`verify-build30-ipa.py` → `BUILD30_IPA_VERIFY_OK`）：主 App `nz.zheha.pokifreefall` / `PokiFreeFall` / 3.0 (1)；Widget 3.0 (1)；无签名；图标 MAD 0.000；`Assets.car` 与 `ReleaseNotes.json`（7 个版本，含 `app-3.0-beta.1` 说明）均在；`zh-Hans` 2979 键（新增 Download Source/Cancel Download/Download Progress 等）；主二进制含 `fetch_update`、`list_releases`、`fetch_release`、`cancel_download`、`task-logs` 等标记。
- release 单测：`cargo test -p poki-setup-core --no-default-features release::tests` 19 passed, 0 failed（新增 `manual_source_pick_and_overall_package_progress_are_explicit`、`cancelled_fetch_keeps_partials_and_the_next_call_resumes_and_verifies`、`checksum_mismatch_removes_partial_files_so_a_retry_starts_clean`）。
- 真实网络下载控制验证（`desktop/core/examples/verify_download_control.rs`，手动 Gitee 源）：`PICKED tag=app-3.0-beta.1 version=3.0 build=1 source=Gitee parts=2`；下载到整体进度 8% 时取消 → `CANCELLED at overall_fraction=0.080 final_ipa_exists=false`，保留 `Poki-external-3.0-1.ipa.part1.download`；再次下载 → `RESUMED from_overall_fraction=0.080 highest=1.000`，结束后 SHA-256 校验通过（`VERIFIED sha256=ba82bfe6…3726`），`DOWNLOAD_CONTROL_VERIFY_OK`。（Gitee CDN 忽略 Range 返回 200：客户端保留磁盘已有字节并跳过响应流前 N 字节后继续追加，进度与半成品均从断点延续。）
- 匿名双源下载校验（`verify-release-build30.py`）：GitHub 完整 IPA 与 Gitee part1+part2 拼接后均为 111,558,961 字节、SHA-256 `ba82bfe6818fa8590da40291fc127658bd2ee52458623e6e23099aaf70cc3726`；`ANON_DUAL_SOURCE_OK`。
- 真实客户端示例（WSL examples）：`verify_update` → `RELEASE tag=app-3.0-beta.1 version=3.0 build=1 source=Github`、`NEWER_THAN_2_0_8=true`、`UPDATE_CHECK_AND_FETCH_OK`；`verify_gitee` → `parts=2`、`GITEE_FALLBACK_FETCH_OK`；`verify_fetch` → `DIRECT_FETCH_OK`；`LIVE_POKI_CLIENT_VERIFY_OK`。
- 未实测项（无真机交互环境）：真机版本详情页的进度条/百分比渲染、取消按钮点击、源选择分段控件与分享面板实际呈现；已由构建、单测、真实 release 逻辑示例（含真实取消与续传）与 IPA 内嵌代码/资源断言覆盖。

## 验证记录（2026-12-17）

### build 8（任务执行日志 + 版本更新内容 + 历史版本 + 版本回退）
- 代码推送：`main` = `90290a3`（`feat(logs,releases): task execution logs, release notes, version history and rollback (build 8)`）；tag `app-2.0-beta.8` 指向 `90290a3`；GitHub（stitchcc626/poki-freefall）与 Gitee（stitchxin/poki-freefall）均已推送 main 与 tag，仓库 public。
- GitHub Release（匿名 API）：`app-2.0-beta.8`，`draft=false`，`prerelease=true`，资产 `Poki-external-2.0-8.ipa`（111,530,999 字节，state=uploaded）与 `SHA256SUMS`（90 字节，state=uploaded）。
- Gitee Release（匿名 API）：`app-2.0-beta.8`，`prerelease=true`；资产 `Poki-external-2.0-8.ipa.part1`（60,000,000 字节）、`Poki-external-2.0-8.ipa.part2`（51,530,999 字节）、`SHA256SUMS`（90 字节）；分片按序拼接与 GitHub 完整 IPA 逐字节一致。
- build 8 IPA 校验（`verify-build8-ipa.py` → `BUILD8_IPA_VERIFY_OK`）：主 App `nz.zheha.pokifreefall` / `PokiFreeFall` / 2.0 (8) / iOS 18.0 / `group.nz.zheha.pokifreefall`；Widget `nz.zheha.pokifreefall.widgets` / `PokiFreeFall` / 2.0 (8)；未签名；主二进制 229,579,912 字节，含 `fetch_update`、`list_releases`、`fetch_release`、`task-logs`、`task-execution-log`、`x-opencode-session`、Gitee API/仓库与分片标记，不含 `releases.poki.bot`。
- 图标与资源：两张松散图标与源图缩放逐像素一致（MAD 0.000）；主 App 与 Widget 的 `Assets.car` 均在包内；内嵌 `ReleaseNotes.json`（含 app-2.0-beta.3 … app-2.0-beta.8 共 6 个版本说明，build 8 说明含「任务执行日志」）；`zh-Hans.lproj/Localizable.strings` 2969 键，新增文案断言（Task Logs/Export Log/Current Version Notes/Version History & Rollback/Roll Back to This Version 等）通过。
- 匿名双源下载校验（`verify-release-build8.py`，无凭据）：GitHub IPA HTTP 200，111,530,999 字节（41.0 s），SHA-256 `d1b3bed380fdc0a444416ad17e3aede13c6c2d174fcf4eadd95e005d547cbc80`；Gitee `part1` + `part2` HTTP 200，拼接后 111,530,999 字节（59.2 s），SHA-256 相同；两端 `SHA256SUMS` 一致，`SHA_MATCH_LOCAL/GH/GITEE True`，`ANON_DUAL_SOURCE_OK`。
- 真实客户端示例（WSL 运行编译后的 examples，更新断言到 build 8）：
  - `verify_update`（GitHub 主源）：`RELEASE tag=app-2.0-beta.8 version=2.0 build=8 prerelease=true source=Github ipa_name=Poki-external-2.0-8.ipa`；`NEWER_THAN_2_0_7=true`；`DOWNLOADED … bytes=111530999 sha256=d1b3bed380fdc0a444416ad17e3aede13c6c2d174fcf4eadd95e005d547cbc80 signing=None`；`UPDATE_CHECK_AND_FETCH_OK`。
  - `verify_gitee`（Gitee 回退分片）：`GITEE_RELEASE tag=app-2.0-beta.8 version=2.0 build=8 source=Gitee ipa_name=Poki-external-2.0-8.ipa parts=2`；`GITEE_DOWNLOADED … bytes=111530999 sha256=d1b3bed3…cbc80 signing=None`；`GITEE_FALLBACK_FETCH_OK`；总结果 `LIVE_POKI_CLIENT_VERIFY_OK`。
- release 单测：WSL `cargo test -p poki-setup-core --no-default-features release::tests` 16 passed, 0 failed（含新增 `history_lists_installable_betas_newest_first_with_notes`）。
- 本地化审计：`l10n-audit.py` 只命中队列标签字符串（非文案），新增界面文案全部在 xcstrings 中。
- 未实测项（无真机交互环境）：真机上的任务日志页列表/详情/分享导出、版本说明页与回退按钮的实际点击与分享面板呈现、真机回退下载耗时；已由构建、单测、IPA 内嵌代码/资源断言、匿名双源下载与真实 release 逻辑示例覆盖。

## 验证记录（2026-12-16）

### build 7（GitHub 主源 + Gitee 回退 + Gitee 分片拼接）
- 代码推送：`main` = `f0b881b9be86b7c2d5776a3033bddcb158920ff4`（`feat(updates): GitHub primary with Gitee fallback and split-asset reassembly (build 7)`）；tag `app-2.0-beta.7` 指向 `f0b881b`（annotated tag 对象 `6998b74d…`）。
- 仓库可见性：GitHub `stitchcc626/poki-freefall` public（`private: false`，`default_branch: main`）；Gitee 镜像 `stitchxin/poki-freefall` public（`private: false`，`default_branch: main`），`main` 与 `app-2.0-beta.7` 标签已推送。
- GitHub Release（匿名 API）：`app-2.0-beta.7`，`draft=false`，`prerelease=true`，资产 `Poki-external-2.0-7.ipa`（111,360,211 字节，state=uploaded）与 `SHA256SUMS`（90 字节，state=uploaded）。
- Gitee Release（匿名 API）：`app-2.0-beta.7`，`prerelease=true`；资产 `Poki-external-2.0-7.ipa.part1`（60,000,000 字节）、`Poki-external-2.0-7.ipa.part2`（51,360,211 字节）、`SHA256SUMS`（90 字节）；分片按序拼接与 GitHub 完整 IPA 逐字节一致。
- build 7 IPA 校验：主 App `nz.zheha.pokifreefall` / `PokiFreeFall` / 2.0 (7) / iOS 18.0 / `group.nz.zheha.pokifreefall`；Widget `nz.zheha.pokifreefall.widgets` / `PokiFreeFall` / 2.0 (7)；无签名；主二进制 229,034,520 字节，含 `fetch_update`、帧去重中文提示、`x-opencode-session`、Gitee API 与仓库标记（`gitee.com/api/v5/repos/`、`stitchxin/poki-freefall`）及分片提示文本，不含 `releases.poki.bot`。
- 图标与资源：AppIcon 两张松散图标与源图缩放逐像素一致（MAD 0.000）；主 App `Assets.car`（4,672,869 字节）与 Widget `Assets.car`（1,690,366 字节）均在包内；`zh-Hans.lproj/Localizable.strings` 2940 键，重点翻译断言通过。
- 匿名双源下载校验（`verify-release-build7.py`，无任何凭据）：GitHub `Poki-external-2.0-7.ipa` HTTP 200，111,360,211 字节（95.7 s），SHA-256 `8fef7657…f9dd6`；Gitee `part1`（60,000,000 字节）+ `part2`（51,360,211 字节）HTTP 200，拼接后 111,360,211 字节（111.9 s），SHA-256 同为 `8fef7657…f9dd6`；两端 `SHA256SUMS` 一致，`SHA_MATCH_LOCAL/GH/GITEE True`，`ANON_DUAL_SOURCE_OK`。
- 真实客户端更新示例（WSL 运行编译后的 examples，独立缓存目录）：
  - `verify_update`（GitHub 主源）：`RELEASE tag=app-2.0-beta.7 version=2.0 build=7 prerelease=true source=Github ipa_name=Poki-external-2.0-7.ipa …`；`NEWER_THAN_2_0_6=true`；`DOWNLOADED … bytes=111360211 sha256=8fef7657…f9dd6 signing=None`；`UPDATE_CHECK_AND_FETCH_OK`。
  - `verify_gitee`（Gitee 回退分片）：`GITEE_RELEASE tag=app-2.0-beta.7 version=2.0 build=7 source=Gitee ipa_name=Poki-external-2.0-7.ipa parts=2 …`；`GITEE_DOWNLOADED … bytes=111360211 sha256=8fef7657…f9dd6 signing=None`；`GITEE_FALLBACK_FETCH_OK`；总结果 `LIVE_POKI_CLIENT_VERIFY_OK`。
- 未实测项（无真机交互环境）：真机 Settings 界面点击检查更新与全能签分享面板、真机在 GitHub 不可达网络下回退时延；已由真实 release 逻辑示例、匿名双源下载校验与 IPA 内嵌代码/资源断言覆盖。
- `PokiCore`/release 单测：WSL `cargo test -p poki-setup-core --no-default-features --lib release` 20 passed, 0 failed（含 `gitee_release_maps_to_installable_source`、`gitee_split_ipa_assets_are_grouped_in_numeric_order`、`gitee_split_ipa_downloads_joins_and_checks_the_whole_ipa`）；三个 release 校验示例编译通过。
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

## 验证记录（2026-12-18，3.1 build 1 — DSH 卡片显示 + UI 改版）

- 真机：build 22 覆盖安装后 appVersion `3.0 (22)`，DSH 页 UI 改版生效（状态胶囊/两行标题/切换/绝对时间/工具分组/新消息胶囊/状态行/停止钮）；随后 3.1 (1) 安装成功，`poki_bridge_status` 显示 `appVersion: 3.1 (1)`、`appOnline: true`、`clients: 1`、`dshSessions: 485`。
- 卡片修复：`poki-dsh-bridge` 的 `convertRecords` 处理 `plugin:dsh-deep-ptc-mode/cards` 的 `show`/`phase` 事件（任务卡、提问卡、结果卡、任务变更卡、深度睡眠确认），同 id 原地合并状态与回答；`node test/ws-test.mjs` → **ALL TESTS PASSED (30 steps)**；插件热重载后真实会话 `dsh.session.get` 返回 4 条 `kind:"card"` 消息。
- 真机卡片验收：通过 `ui_card` 发送测试卡片 `dsh-card-31-test`，DSH 页面显示 `DSH 卡片 23:53` 与蓝边卡片正文（目标版本 3.1 (1)、卡片类型 ui_card 等）；见 `docs/dsh-ui/verification/card-display-3.1.md`。
- 构建：WSL xcodebuild `BUILD SUCCEEDED`；产物 `output/Poki-external-3.1-1.ipa`（118,897,085 B，SHA-256 `5a3a9132c1168c49c6c9bb34f7bc26db6030a48731a7c150bc3a6fe73473c7b5`）；Info `3.1 (1)`；ReleaseNotes 29 条最新 `app-3.1-beta.1`。
- 推送：GitHub `main` commit `7ac110b`、tag `app-3.1-beta.1`；Gitee `main`/tag 同步到同一提交。
- Release：GitHub `488129343`（IPA + SHA256SUMS）；Gitee `1475855`（part1/part2/SHA256SUMS）。
- 匿名下载校验：GitHub 下载 IPA SHA-256 = 本地（`GITHUB_DOWNLOAD_SHA_OK`）；Gitee 下载两片拼接 118,897,085 B SHA-256 = 本地（`GITEE_DOWNLOAD_SHA_OK`）。
