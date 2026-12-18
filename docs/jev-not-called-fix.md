# jev-1.14“配置了却未调用”诊断与修复（3.0 build 18）

## 1. 截图与探测证据
用户截图中的配置：Chat 提供方 `opencodego`、Chat 模型 `deepseek-v4.1-flash`、Chat Base URL `https://opencode.ai/zen/go/v1`、Chat API 风格 `Responses`；Decisions API 页模型 `jev-1.14`，生效格式 `System One (Jev)`，生效端点显示为 `https://opencode.ai/zen/go/v1/systemo…`。

2026-12-18 无鉴权探测：
| 请求 | 结果 | 说明 |
| --- | --- | --- |
| `GET https://opencode.ai/zen/go/v1/models` | 200 | 模型列表可读；含 `jev-1.14`，其 `api.systemone.base_url` 为 `https://opencode.ai/inference/go/systemone/v1` |
| `POST https://opencode.ai/inference/go/systemone/v1/systemone` | 401 `OpenCode Go requires an API key` | 官方 canonical System One 端点 |
| `POST https://opencode.ai/zen/go/v1/systemone` | 401 `OpenCode Go requires an API key` | 截图推导的地址是有效别名（并非 404） |
| `POST https://opencode.ai/zen/go/systemone/v1/systemone` | 405 `Allow: GET, HEAD` | 该拼法不是 POST 端点 |
| `POST https://opencode.ai/zen/go/v1/foobar` | 404 | 对照组，说明 401 是真实鉴权路由 |
| `POST https://opencode.ai/zen/go/v1/chat/completions` | 400 `MissingSessionID`（缺 x-opencode-session） | OpenCode Chat 请求需要会话头 |

结论：截图的端点并非无效（是 `/zen/go` 旧别名），但官方模型元数据与文档的 canonical 端点是 `/inference/go/systemone/v1/systemone`；build 18 统一映射到 canonical。

## 2. jev 未被调用的主因
1. `QuickFixes.choice` 默认 `.none`（Off）；只有 `Settings › Models › Decisions` 选择器选中某个模型（`.thirdParty` / `.account` / local）才会被 `QuickFixes.decider` 调用。
2. `Decisions API` 页只保存 `thirdparty.model.config.decision` 的模型 ID/格式，不会修改 `QuickFixes.choice`。因此只在该页填了 `jev-1.14` 并保存，模型不会被任何自动化调用，界面仍处于 Off。
3. 附带问题：`ThirdPartyModels.save` 曾强制把 nil 写成 `chatCompletions`；`test()` 用 `effectiveDecisionFormat` 判断是否 System One，可能把 jev 当 Chat 模型测试；OpenCode headers 缺 `x-opencode-client`。

## 3. 修复
- **端点归一化**（FreefallKit `DecisionEndpoint`）：识别 `/inference` 与 `/zen` 两类 OpenCode 根；`/zen/go`、`/zen/go/v1`、`/zen/go/openai/v1`、`/inference/go` 等全部映射到 `https://opencode.ai/inference/go/systemone/v1/systemone`；paygo `/zen`、`/inference` 映射到 `https://opencode.ai/inference/systemone/v1/systemone`；OpenAI Decisions 统一 `…/inference/go/openai/v1/decisions`。
- **启用开关**（`ThirdPartyModelSettingsView`）：Decisions 页顶部新增「用于 Decisions」开关与状态说明。开关打开时先保存当前模型再设为 `.thirdParty`；关闭则 `.none`。
- **保存即启用**：在 Decisions 页保存有效模型时，若当前 Decisions 为 Off 或正在使用本页模型，则自动设为 `.thirdParty`；若当前使用其他决策模型，则保留并不静默抢占，页面会显示提示。
- **启动一次性迁移**（`QuickFixes.migrateThirdPartyActivationIfNeeded`，由 `LiveCore.init` 调用）：若存在有效 Decisions API 配置且当前 choice==none，自动启用 `.thirdParty` 并写日志；迁移标记 `quickFixes.thirdPartyActivationMigrated` 防止以后覆盖用户手动关闭。
- **Test/存储一致性**：`save` 保留 nil=Automatic；`test()` 改用 `DecisionEndpoint.effectiveFormat` 判断 SystemOne/OpenAI Decisions；日志记录实际格式、automatic/saved 与端点。
- **请求头**：OpenCode SystemOne 请求统一带 `x-opencode-session`、`x-opencode-client`、`User-Agent: PokiFreeFall/2.0`。
- **页面继续简化**：Decisions 页首屏只有开关 + 模型 + 状态句；模型刷新、手动 ID、Reasoning、Decision API format、共享 Chat 连接、生效格式/端点、请求默认值全部进默认折叠的「高级设置」；页面标题改为 Decisions/Senses；Models 高级区入口改为 `Decisions Settings` / `Senses Settings`。

## 4. 更新后验证步骤（build 18）
1. 安装 3.0 (18)，启动一次；已有 jev-1.14 Decisions API 配置会自动启用（日志 `activated saved Decisions API model jev-1.14`）。
2. `Settings › Models` 首屏 Decisions 应显示 `jev-1.14 · Auxiliary API`（或进入 Decisions 设置确认「用于 Decisions」为开）。
3. 进入 Decisions 设置：只有开关、模型、状态句；状态句应显示“已启用：需要快速判断时先调用 jev-1.14…”。
4. 展开高级设置可看到 Effective endpoint = `https://opencode.ai/inference/go/systemone/v1/systemone`。
5. 运行需要快速判断的 iOS 自动化（目标改名/移动、步骤完成判断）；App 日志应出现 `third-party decision model jev-1.14 uses systemOne (...) at https://opencode.ai/inference/go/systemone/v1/systemone`。若出现 `gave no decision`，日志会带 provider 返回原因（401/429/超时等），便于区分 Key/额度/网络。
6. 仅当决策模型报错、超时、无答案、置信度 <0.6 或领先幅度 <0.15 时，才回退 Chat 模型继续判断。

## 5. 验证
- 宿主机 `JEV_ENDPOINT_CHECK_OK`：12 组 OpenCode Base 变体（含 `/zen/go/v1`）均映射到 canonical 端点；`effectiveFormat` 对 jev 返回 System One · Automatic。
- `swiftc -parse` 全部改动文件通过；FreefallKit `DecisionEndpointTests` 新增 zen Base 用例。
- 发布：GitHub Release 487367830（IPA + SHA256SUMS）；Gitee Release 1471753（part1/part2/SHA256SUMS，清理 `app-3.0-beta.12` 旧附件腾配额）；代码 commit `923e611`。
- build 18 `BUILD SUCCEEDED`；IPA `Poki-external-3.0-18.ipa` 118,521,930 B，SHA-256 `11872df9061e8b2c25e5867807e71217b75e355fbfab00e9399df2f942379c23`，版本 3.0 (18)，ReleaseNotes 24 条；包内「用于 Decisions」「已启用：需要快速判断时先调用」「Decisions Settings」「高级设置」「x-opencode-client」「thirdPartyActivationMigrated」标记均存在。
