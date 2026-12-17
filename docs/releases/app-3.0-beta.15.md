# PokiFreeFall 3.0 (build 15)

本次更新修复 OpenCode Go 决策模型未被调用的问题，并让 iOS 自动化优先使用决策模型、仅在无法有效判断时回退普通模型。

- **决策模型走官方 System One 端点**：OpenCode Go 的 `jev-1.14`、`gemini-decision-1`、`gpt-6-luna-decision` 现在在 Models › Decisions 与第三方 Decisions 两条配置路径都自动使用 `https://opencode.ai/inference/go/systemone/v1/systemone`（OpenAI Decisions 为 `…/go/openai/v1/decisions`），不再被发到 Chat Completions 聊天端点后静默失败。
- **端点推导兼容**：共享聊天 Base URL 为 `…/inference/go`、`…/inference/go/v1`、`…/inference/go/openai/v1` 或 `…/inference` 时，均正确推导 System One 与 OpenAI Decisions 端点；终端 Base 走原有规则。
- **决策优先、失败才回退**：iOS 自动化中的目标丢失/改名/屏幕判断优先询问已选决策模型（QuickFixes/Repair/Computer）；只有决策模型报错、超时、置信度/领先幅度不足或无有效答案时，才回到主规划/聊天模型继续判断。
- **可诊断性**：决策调用会在 App 日志记录实际命中的端点与格式（不含密钥）；设置页 Decision API 说明同步更新。

## 验证
- 官方文档：OpenCode Go 文档确认 Go Base URL 与 SystemOne / OpenAI Decisions 端点，Jev 支持 noul/choice/score。
- 单元测试：DecisionEndpoint 新增 `/inference/go`、`/go/v1`、`/go/openai/v1` 与 `suggestedFormat` 用例。
- 宿主机逻辑自测：三种 Base 映射与格式自动选择 `ENDPOINT_LOGIC_OK`；官方 SystemOne 端点未鉴权探测返回 HTTP 401（可达）。
- 真机：需在手机更新到 3.0 (15) 后，于 Settings › Models › Decisions 确认选中 OpenCode Go 的 `jev-1.14`（或第三方 Decisions 选 System One），执行 iOS 自动化并查看应用日志出现 `uses System One at https://opencode.ai/inference/go/systemone/v1/systemone`。

## Assets

- `Poki-external-3.0-15.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 15`。
