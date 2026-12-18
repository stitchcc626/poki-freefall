# PokiFreeFall 3.0 (build 19)

修正常规 iOS 自动化不询问决策模型的问题：现在每次普通 `do` 动作批次发出前，先由 jev 决策模型判断是否适合当前屏幕与任务；并在 App 日志记录每次决策与失败原因。

- **决策门（普通自动化）**：`Computer.actNow` 在执行 UI 动作前询问已配置的决策模型（Account/OpenCode Go jev-1.14 或 Auxiliary API）：
  - 置信度 ≥ 0.6 明确通过 → 正常执行动作；
  - 置信度 ≥ 0.6 明确否定 → 不发送任何动作，返回最新屏幕让 Chat 模型重新规划；
  - 超时、报错、低置信 → 按 Chat 原计划继续（真正的回退）。
- **覆盖范围**：`do` 普通动作（launch/tap/type/swipe 等）走决策门；`run` 技能回放、`path`、`handoff`、等待类保持原有内部决策逻辑，避免重复请求。
- **真机日志**：`QuickFixes.decider` 包装记录每次真实判断（yes 概率/选项/置信度）或失败原因；决策模型未启用时保持原行为，零额外请求。
- **保留 build 18 修复**：OpenCode Go `zen/go` Base 归一化到 canonical `https://opencode.ai/inference/go/systemone/v1/systemone`；Decisions 启用开关/保存自动启用/一次性迁移；Decisions 页简化。
- **说明**：普通自动化在 build 18 的真机日志中没有 `[decisions]` 请求，是因为当时只有 Routines/Skill 回放与多步目标移动才调用决策模型；本版本将决策模型纳入常规自动化动作判断。

## Assets

- `Poki-external-3.0-19.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 19`。
