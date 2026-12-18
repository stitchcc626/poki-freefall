# PokiFreeFall 3.0 (build 18)

修复 jev-1.14 决策模型“配置了但始终没被调用”的启用链路，修正 OpenCode Go `zen/go` Base 的端点归一化，并简化 Decisions 设置页。

- **端点修正**：OpenCode Go 的 `/zen/go` Base（如 `https://opencode.ai/zen/go/v1`）统一归一化到官方模型元数据给出的 `https://opencode.ai/inference/go/systemone/v1/systemone`（OpenAI Decisions 为 `…/inference/go/openai/v1/decisions`）；`/inference/go` 各形态保持兼容。
- **启用开关**：Decisions 页默认只显示「用于 Decisions」开关、模型与一句状态说明；保存有效模型或打开开关即把该模型设为当前决策模型。关闭开关则回到由 Chat 模型判断。
- **旧配置自动启用**：一次性迁移：若已保存有效 Decisions API 模型但当前未选择任何决策模型（Off），更新后启动时自动启用并写入日志（仅一次，不会覆盖之后的手动关闭）。
- **Test Connection 修复**：按真实的 effectiveFormat 走 System One/OpenAI Decisions 检测，不再因配置保存为 Automatic 而误用 Chat 测试；保存保留 Automatic（nil），不再强写 chatCompletions。
- **Decisions 页进一步简化**：共享 Chat 连接、生效格式/端点、请求默认值、模型的刷新/手动输入、Reasoning、格式选择全部收进默认折叠的「高级设置」；页面标题改为 Decisions / Senses，Models 高级区链接改为「Decisions Settings / Senses Settings」。
- **请求头**：OpenCode 请求统一附带 `x-opencode-session` 与 `x-opencode-client`。

## 诊断结论
- 截图 Base URL 为 `https://opencode.ai/zen/go/v1`，旧逻辑推导 `…/zen/go/v1/systemone`（无鉴权探测返回 401，为有效别名）；但 `/zen/go/v1/models` 中 jev-1.14 的 `api.systemone.base_url` 明确为 `https://opencode.ai/inference/go/systemone/v1`，现统一映射到 canonical `/inference/go/systemone/v1/systemone`。
- jev 未调用的主因：`QuickFixes.choice` 默认为 Off，仅 Models › Decisions 选择器选中才生效；Decisions API 页保存模型并不会启用它。现由开关/保存自动启用/一次性迁移解决。

## Assets

- `Poki-external-3.0-18.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 18`。
