# OpenCode Go 决策模型（System One）调研与修复（3.0 build 15）

## 1. 官方资料（2026-12-18 抓取）
- OpenCode Go 文档：https://opencode.ai/docs/console/go/ （Markdown: https://opencode.ai/docs/console/go.md）
- Console 模型文档：https://opencode.ai/docs/console/models/ （Markdown: https://opencode.ai/docs/console/models.md）
- Base URLs：https://opencode.ai/docs/console/harnesses/ （Markdown: https://opencode.ai/docs/console/harnesses.md）

官方要点：
- Go 计划的 Base URL 是 `https://opencode.ai/inference/go`（Pay-as-you-go 是 `https://opencode.ai/inference`）。
- 决策模型（Jev / Gemini Decision / GPT Luna Decision）是 System One 类型化决策接口，不是 Chat Completions：
  - System One：`POST https://opencode.ai/inference/go/systemone/v1/systemone`
  - OpenAI Decisions：`POST https://opencode.ai/inference/go/openai/v1/decisions`
  - 鉴权：`Authorization: Bearer $OPENCODE_API_KEY`，`Content-Type: application/json`。
- 请求：`{model, state, questions: {id: {type, instructions, criteria?}}}`；问题类型：yes/no=`noul`、多选=`choice`（criteria 为选项 id→含义）、评分=`score`。
- 返回 `answers`（noul 概率；choice 带 choice/confidence/probabilities）。
- Go 决策模型 ID：`jev-1.14`、`gemini-decision-1`、`gpt-6-luna-decision`（`gpt-6-luna` 是聊天模型，应走 Chat Completions）。

## 2. Poki 为什么没有调用到决策模型
排查 `Settings/AccountDecisions.swift`、`Chat/ThirdPartyModels.swift`、`FreefallKit/DecisionEndpoint.swift`、`QuickFixes/Repair/Computer` 后发现：
1. **Models › Decisions 的自定义供应商路径固定走 PromptDecider**：`AccountDecisions.decider(.custom, model:)` 对所有自定义供应商模型都返回 `PromptDecider`（Chat Completions）。即使用户在 Decisions 里选了 OpenCode Go 的 `jev-1.14`，请求也会被发到共享聊天端点，而不是 System One；失败后 QuickFixes 静默回退到主聊天/规划模型，看起来就是“决策模型没有被调用”。
2. **独立第三方 Decisions 配置默认 Chat Completions**：`ThirdPartyModelConfig.decisionFormat` 为 nil 时 `effectiveDecisionFormat` 回落到 `.chatCompletions`，只有手动把 Decision API 改成 System One 才会走 typed 端点。
3. **端点推导只对部分 Base 正确**：`DecisionEndpoint` 对 `…/inference/go` 与 `…/go/openai/v1` 可推导正确；但对 `…/inference/go/v1` 会得到 `…/go/v1/systemone`（错误），`…/inference/go/openai/v1` 的 OpenAI Decisions 可以，其他形态不统一。
4. **决策模型在自动化中的职责**：Poki 的决策模型（QuickFixes）是 System One 类型化选择，用于步骤检查、目标丢失/改名的修复和“是否仍是原操作”判断；它不会替代主规划模型生成多步计划。若 Decisions 设为 Off，`QuickFixes.decider` 为 nil，自然没有决策模型调用。

## 3. 本次修复（build 15）
- `DecisionEndpoint`：对 OpenCode 域名统一识别 `/inference` 前缀，`/inference/go`、`/inference/go/v1`、`/inference/go/openai/v1` 以及 paygo `/inference` 均正确映射 SystemOne 与 OpenAI Decisions 端点；新增 `suggestedFormat(model:sharedBaseURL:)`。
- `AccountDecisions.decider(.custom)`：OpenCode 的 `jev-*` / `*-decision` 模型自动构造 `SystemOneDecider`（SystemOne 端点、共享自定义供应商 Key、OpenCode 会话头、patience 8s）；其他模型仍走 PromptDecider。
- `ThirdPartyModels.decider`：未显式选择非 Chat 格式时，OpenCode 决策模型自动采用 `.systemOne`（即使旧配置保存了 chatCompletions）；日志记录命中的端点与格式。
- 决策优先顺序：保持 QuickFixes/Repair/Computer 先询问 `config.decider()`，只有决策模型报错、超时、无答案、置信度 < 0.6 或领先幅度 < 0.15 时，才由主规划/聊天模型继续判断。
- 设置页 Decision API 说明更新为官方端点并说明 OpenCode 决策模型自动路由。

## 4. 验证
- 官方端点无鉴权探测：`POST https://opencode.ai/inference/go/systemone/v1/systemone` 返回 HTTP 401（可达）。
- 宿主机 Swift 逻辑测试：`ENDPOINT_LOGIC_OK`（三类 Go Base 均得到官方 System One/OpenAI Decisions 端点；`suggestedFormat` 对 jev-1.14、gemini-decision-1 返回 systemOne，对 gpt-6.3-astra 返回 nil）。
- FreefallKit 测试 `DecisionEndpointTests` 新增 root/v1/openai-v1 Base 与 suggestedFormat 用例。
- 构建：[build 15 BUILD SUCCEEDED] IPA 118,404,937 B SHA-256 `cde66085…df23`；GitHub 487086016 / Gitee 1470059；真机使用 OpenCode Go Key 验证步骤：更新 build 15 → Settings › Models › Decisions 选择 OpenCode Go 的 `jev-1.14`（或第三方 Decisions 选 System One）→ 执行 iOS 自动化 → App 日志出现 `uses System One at https://opencode.ai/inference/go/systemone/v1/systemone`。
- 说明：真机端需要用户自己的 OpenCode Go Key；本机未保存该 Key，无法替用户发起计费决策请求。
