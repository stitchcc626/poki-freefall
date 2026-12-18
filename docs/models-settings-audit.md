# Settings › Models 设置审查与改动清单（3.0 build 16）

目标：不改变既有功能、默认行为与已保存配置的前提下，统一术语、补清默认值与生效值，使新用户仅凭页面即可判断当前模型、端点、格式。

## 1. 歧义 → 现状 → 调整 → 理由

| # | 歧义 | 现状 | 调整 | 理由 |
| --- | --- | --- | --- | --- |
| 1 | 同一用途多个叫法 | 用途叫 `Decisions` / `Senses`，设置页却叫 `Decision Model` / `Perception Model` / `Decision Model API` / `Perception Model API` | 统一为 `Decisions` / `Senses`；页面固定 `Decisions API` / `Senses API`；章节 `Decisions Model` / `Senses Model` | 一个概念只保留一个名字 |
| 2 | `Third-Party API` 指代混乱 | 既指复用 Chat 连接的两项辅助模型，又在选择器里作为与分组同名的伪选项；自定义供应商（OpenCode Go）也叫第三方 | 章节改为 `Auxiliary Models`；共享通道选项分组/选项为 `Auxiliary API` + 具体模型或 `Not configured`；补充说明“复用当前 Chat 模型连接” | 区分“辅助模型通道”和“供应商” |
| 3 | `Chat Model` 显示错对象 | Decisions/Senses API 页 `LabeledContent("Chat Model", value: connection.displayName)` 显示的其实是供应商名 | 拆为 `Chat provider`、`Chat model`（真实模型 ID）、`Chat Base URL`、`Chat API style` 四行 | 标签与实际值一致 |
| 4 | 格式默认值不透明、与行为矛盾 | 格式 Picker 默认选中 `Chat Completions (prompt JSON)`，但 OpenCode Go 决策模型实际被 build 15 自动改走 System One；旧配置也保存为 chatCompletions | 新增 `Automatic`（推荐）选项；OpenCode 决策模型自动 System One 并在 UI 隐藏矛盾的 Chat Completions 选项；旧配置显示归一化，保存时写回 nil，实际行为不变；共享 `DecisionEndpoint.effectiveFormat(saved:model:sharedBaseURL:)` 供后端/页面/日志共用 | 可推导的格式不再让用户手选；UI、请求与日志同源 |
| 5 | 看不到最终端点/生效值 | 页面只显示共享 Chat Base URL，不显示决策格式推导出的最终端点；日志有 SystemOne URL 却无页面入口 | Models 页新增 `Effective Now` 卡：Chat 模型/提供方/端点/API 风格 + Decisions 模型/提供方/生效格式（Automatic 或 Saved choice）/最终端点；Decisions API 页新增 `Effective Values`：模型、生效格式、生效端点、请求默认值（超时/重试/最大 token） | 自查问题可直接在页面回答 |
| 6 | 关闭/未配置语义不明 | In Use 仅显示 `Off`；伪选项 `Third-Party API` 未配置时无法分辨 | Off 显示为 `Off — Chat decides`；未配置显示 `Not configured — Chat decides`；Effective Now 同样说明“由 Chat 判断” | 避免误以为已启用决策模型 |
| 7 | In Use 选中值缺提供方 | 折叠标签默认只显示模型短名，仅在重名时附提供方 | 闭合标签统一 `模型 · 提供方/通道`；同名去重时不重复 | 仅看 In Use 即可知道模型与来源 |
| 8 | 辅助模型与当前 Chat 的关系不清 | 标题 `Third-Party API` + “decision/perception models reuse…” 未说明连接来源；Senses 页也叫 Third-Party API | 统一说明复用当前选中 Chat 模型的连接；改 Chat 模型会同步更新；Senses 设置页选项/链接改为 `Senses API` / `Configure Senses API` | 同一通道同一名称，消除重复叫法 |
| 9 | 文案与能力矛盾 | Add Provider 页写“Decisions work with the built-in providers”，但 build 4 起自定义端点也支持 Decisions；自定义能力行只写 `Chat and voice` | 文案改为“内置提供方、自定义端点与 Local 模型”；自定义能力行统一为 `Chat, voice and decisions` | 与真实能力一致 |
| 10 | 生效值/日志来源不清 | 日志只写部分端点，未标 automatic/saved；页面无说明 | 日志补充 prompt 路径、格式、automatic/saved；Effective Now/Values footer 说明“相同模型/格式/端点写入 App 日志，API Key 不显示” | 页面 ↔ 日志一致 |

## 2. 保留与兼容
- 不删除既有配置项、不使用新的存储键、不改默认路由行为；旧的 `decisionFormat = chatCompletions` 仍按 build 15 的自动 System One 行为执行。
- 仅当用户在 Decisions API 页点击 Save 时，才会把被 OpenCode 决策模型自动覆盖的旧 chatCompletions 归一化保存为 nil（Automatic），实际请求路由不变；不打开/保存则不改配置。
- 保留 Local / 内置提供方 / 自定义端点 / 账号 Decisions、Senses 的所有选择；仅调整分组、标签、说明、默认展示与格式推荐。

## 3. 自查：新用户不查文档能否判断当前模型、端点、格式？
| 问题 | 页面答案（Settings › Models → Effective Now / Decisions API） |
| --- | --- |
| 当前 Chat 模型与提供方 | `Chat model` + `Chat provider`（如 OpenCode Go · jev/gpt-…）；端点 `Chat endpoint`，风格 `Chat API style` |
| 当前 Decisions 用哪个模型 | `Decisions model` 显示 `模型 · 提供方`；关闭/未配置明确显示由 Chat 判断 |
| 当前格式 | `Decisions format` 显示 `System One (Jev) · Automatic` 等；Decisions API 页 `Decision API format` Picker 顶部为 Automatic |
| 当前端点 | `Decisions endpoint` 显示最终 URL（如 `https://opencode.ai/inference/go/systemone/v1/systemone`）或同 Chat 连接/Chat Base URL |
| 请求默认值 | Decisions API 页 `Request defaults`：超时秒数 · 重试次数 · 最大 token |

结论：可以。新用户在 Models 页即可读出 Chat 模型/端点、Decisions 模型/格式/端点；若 Off/Not configured 也会明确说明回退到 Chat。

## 4. 改动文件
- `native/ios/FreefallKit/Sources/FreefallKit/DecisionEndpoint.swift`：新增 `EffectiveFormat` 与 `effectiveFormat(saved:model:sharedBaseURL:)`。
- `native/ios/FreefallKit/Tests/FreefallKitTests/DecisionEndpointTests.swift`：新增自动/保存格式解析用例。
- `native/ios-app/Poki/Chat/ThirdPartyModels.swift`：标题/格式文案 helper、decider 共用 effectiveFormat、日志记录 prompt/typed 与 automatic/saved。
- `native/ios-app/Poki/Settings/AccountDecisions.swift`：custom/openai/generic 分支共用解析并记录与页面一致的日志。
- `native/ios-app/Poki/Chat/ModelRoutingSummary.swift`（新）：Chat/Decisions 生效值摘要，与请求路径同源。
- `native/ios-app/Poki/Chat/ModelUses.swift`：Auxiliary API 分组/选项、Not configured、关闭文案、闭合标签带提供方。
- `native/ios-app/Poki/Chat/ModelSettingsView.swift`：Effective Now 卡、Auxiliary Models 分组与链接副标题、In Use 说明、Add Provider 文案/能力行修正。
- `native/ios-app/Poki/Chat/ThirdPartyModelSettingsView.swift`：Shared Chat Connection / Effective Values / Automatic 格式、隐藏矛盾选项、生效端点与请求默认值、页面标题与保存文案。
- `native/ios-app/Poki/History/SensesViews.swift`：Senses API 术语与 footer。
- `native/ios-app/Shared/Localizable.xcstrings`：新增 46 键并更新旧键中文/繁体（总计 3429）。
- `native/ios-app/project-base.yml`、`docs/releases/app-3.0-beta.16.md`、`ReleaseNotes.json`：build 16。

## 5. 验证
- `swiftc -parse` 全部改动文件通过。
- `DecisionEndpoint` 路径与 `effectiveFormat` 宿主机逻辑测试通过（`ENDPOINT_LOGIC_OK` / `EFFECTIVE_FORMAT_OK`）；FreefallKit `DecisionEndpointTests` 新增用例。
- build 16 `BUILD SUCCEEDED`，IPA `Poki-external-3.0-16.ipa` 118,487,522 B，SHA-256 `77cd3bfb0f969997f7988b3b85e17c27eebba31b9cc9296b0aef4f0a924de261`，Info 3.0 (16)，ReleaseNotes 22 条；GitHub Release 487329335、Gitee Release 1471478（清理 app-3.0-beta.10 旧附件腾配额）。
- 自查答案见 §3；日志样例：`custom provider OpenCode Go / jev-1.14 uses systemOne (automatic) at https://opencode.ai/inference/go/systemone/v1/systemone`。
