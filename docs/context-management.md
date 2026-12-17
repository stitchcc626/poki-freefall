# 上下文管理、Token 用量与思考强度（build9:context）

本文档对应共享任务 `task-4`：为 Chat 加入上下文占用估算、手工/自动压缩、按会话的 token 用量统计和思考强度设置，全部复用现有 PiSwift / 应用内类型，不修改 `ChatModel.swift`、`ChatView.swift`、`Harness.swift`、`ChatHeaderBar.swift`、`ChatMode.swift`、`Localizable.xcstrings`。

## 1. 文件清单

| 文件 | 作用 |
| --- | --- |
| `Poki/Chat/Context/ChatTokenUsage.swift` | `ChatTokenCounts`、`ChatSessionUsage`、`ChatMetricsStore`（按会话 token 用量，UserDefaults 持久化） |
| `Poki/Chat/Context/ChatContextEstimator.swift` | `ChatContextSnapshot`、`ChatContextEstimator`（PiSwiftAI 估算）、`ChatContextPolicy`（阈值/默认值） |
| `Poki/Chat/Context/ChatContextSettings.swift` | `ChatContextSettings`（自动压缩开关/阈值 UserDefaults key）、`ChatContextStore`（可观察的运行状态） |
| `Poki/Chat/Context/ChatContextCompactor.swift` | `ChatContextCompactionError`、`ChatCompactionSummary`、`ChatContextCompactionOutcome`、`ChatContextPlanner`、`ChatContextCompactor`（转录渲染 + `completeSimple` 摘要） |
| `Poki/Chat/Context/ChatThinkingStrength+Pi.swift` | 把 lead 的 `ChatThinkingStrength` 映射到 `PiSwiftAgent.ThinkingLevel` / `PiSwiftAI.ThinkingLevel?` |
| `Poki/Chat/Context/TokenUsageView.swift` | 可复用 SwiftUI 视图 `TokenUsageView` |
| `Poki/Chat/Context/ReasoningStrengthView.swift` | 可复用 SwiftUI 视图 `ReasoningStrengthView` |
| `Poki/Chat/Context/ContextManagementView.swift` | 可复用 SwiftUI 视图 `ContextManagementView` |
| `Poki/Chat/PiLoop.swift`（修改） | 记录用量、应用思考强度、自动/手动压缩、发布上下文快照 |
| `PokiTests/ContextManagementTests.swift` | 单元与集成测试（未在本机执行，见 §7） |

## 2. Token 用量（单位与含义）

所有数值单位为 token，来自 PiSwiftAI `Usage`：

- `input`：未命中提示缓存的输入 token；
- `output`：输出 token（含 provider 计入 output 的 reasoning/thinking token）；
- `cacheRead` / `cacheWrite`：命中缓存的读取 / 写入 token；
- `total`：provider 回报的总数；若 `Usage.totalTokens == 0` 则使用 `input + output + cacheRead + cacheWrite`；
- `reasoning`：`Usage.reasoning ?? 0`，是 `output` 的子集，仅在 provider 报告时非零。

`ChatMetricsStore`（`@MainActor @Observable`，`static let shared`）按 `sessionID` 记录：
- 每次 `PiLoop` 收到 `.messageEnd(.assistant(reply))`，若 `stopReason` 不是 `.error`/`.aborted` 就调用 `record(reply.usage, sessionID:)`；
- `ChatSessionUsage.cumulative`（会话累计）、`.latest`（最近一次响应）、`.requests`（计入的响应次数）；
- `usage(for:)`、`allSessions`（全部会话累计，`latest` 为 nil）、`mostRecentSessionID`、`reset(sessionID:)`、`resetAll()`；
- 持久化 key：`chat.metrics.sessions`（JSON），最多保留 64 个最近更新的会话；空 sessionID 记为 `default`；
- 全零 token 的响应的被忽略。

注意：一次任务里每个 assistant 响应（含中间工具调用轮）各记一次；`run()` 末尾合成的 finish_task 摘要消息（usage 全 0）不计入。

## 3. 思考强度

复用 lead 的 `Poki/Chat/Shell/ThinkingStrength.swift` 中的 `ChatThinkingStrength`（`.off/.low/.medium/.high`，key `chat.thinkingStrength`，默认 `.medium`），没有新建枚举。

映射（`ChatThinkingStrength+Pi.swift`）：
- `piThinkingLevel`：`off/low/medium/high` → `PiSwiftAgent.ThinkingLevel` 同名 case；
- `piReasoning`：`off → nil`（PiSwiftAI.ThinkingLevel 没有 off），其余同名 case。

PiLoop 的应用方式：
- `RequestOptions` 新增 `usesChatThinkingStrength: Bool = false`；`RequestOptions.standard` 设为 `true`，因此 Chat 的 `modelLoop`（默认 `.standard`）自动跟随菜单设置，无需改 ChatModel；
- Voice 在 `VoiceLocalExecutor.requestOptions(for:)` 中自建 `RequestOptions(thinkingLevel:…, includeThoughts: false)`，该字段为 `false`，仍使用它按模型延迟/兼容性算出的固定档位；
- `PiLoop.init` 的 `AgentState.thinkingLevel` 取初始档位；每次模型请求前的 `prepareRequest` 返回 `AgentRequestUpdate(context:thinkingLevel:)`，`PiSwiftAgent` 将其写入 `config.reasoning`，`SimpleStreamOptions.reasoning` 随请求发送；因此任务运行中改菜单，下一轮请求即生效；
- 模型不支持或不接受某档时由 PiSwiftAI 的 `clampThinkingLevel` 收敛；`.off` 不发送 reasoning 字段。

## 4. 上下文估算与压缩

### 估算
`ChatContextEstimator.estimatedTokens(for:)` 把 `[AgentMessage]` 转成 `[PiSwiftAI.Message]` 后调用 `PiSwiftAI.estimateContextTokens`：优先使用最后一条有效 assistant 响应中 provider 回报的 usage，再估算其后的消息（约 2 字符/token，图片按固定块）；没有任何 usage 时对全部消息估算。`contextWindow` 取 `model.contextWindow`。`occupancy = estimatedTokens / contextWindow`，`occupancyPercent` 为四舍五入整数百分比。

这是估算值而非精确 tokenizer 结果，且不扣除 PiLoop 请求时对旧工具结果做的窗口化裁剪，用作自动压缩阈值时偏保守。

### 设置（UserDefaults）
- `chat.context.autoCompact`（Bool，默认 `false`）；
- `chat.context.autoCompactThreshold`（Double，默认 0.85，读取时夹到 0.50…0.95）。

### 自动压缩
`PiLoop.run` 在 `use(instructions)` 之后、发送本轮用户消息之前调用 `compactBeforeRunIfNeeded`：开关打开且 `estimatedTokens / contextWindow >= 阈值` 时执行 `compactContext()`；成功/失败通过可选的 `onCompaction` 回调（`ChatContextCompactionOutcome.compacted(summary)/.failed(message)`）报告，同时写入 `ChatContextStore`（`lastCompaction`/`lastError`）和 `AppLog` 的 `context` 分类；失败不阻断任务，任务按未压缩的上下文继续。

### 手动压缩
`try await loop.compactContext(keepRecentTurns:)`：
1. `agent.state.isStreaming` 为真时抛 `.busy`（不打断任务）；
2. `ChatContextPlanner.plan` 切分：保留开头连续 system 消息；若 owner 消息（`user`）数 > `keepRecentTurns`（默认 2），从倒数第 `keepRecentTurns` 条 owner 消息开始保留；否则（单轮长任务）保留最近 `keepRecentMessages`（默认 6）条消息，并向前/向后对齐到 `user` 或 `assistant` 边界，保证保留段不以孤立 `toolResult` 开头、不拆散 toolCall 与结果；无可压缩内容返回 nil → 抛 `.nothingToCompact`；
3. `ChatContextCompactor.transcript(from:)` 生成带角色标签的纯文本（每条默认裁剪到 4000 字符，总量 120000 字符，图片记 `[image]`，工具调用记 `[called tool NAME]`，思考内容不入摘要）；
4. 用当前 provider/model 调用 PiSwiftAI 的 `completeSimple(model:context:options:)`（`maxTokens = 2048`，reasoning 模型用 `.low`，`off` 模型不设 reasoning；自定义地址走 `CustomEndpointClient`；ChatGPT Codex 用 `ResponsesClient`；Gemini 不传 httpClient），失败信息用 API key 脱敏；错误类型：`.noCredentials`、`.requestFailed(reason)`、`.emptySummary`；
5. 仅在拿到非空摘要后才替换 `agent.messages`：开头 system 消息 + 摘要 + 保留段；保留段首条若是 owner 文本消息，摘要与它合并为一条（避免出现连续两条 user 消息）；
6. 返回 `ChatCompactionSummary`（被摘要条数、保留条数、摘要字符数、前后估算 token、时间）。

`agent.messages` 是模型的完整持久记录（`PiLoop.messages`），压缩会真实替换旧消息；失败时记录不变。

## 5. 集成 API 清单（供 lead）

- 用量：`ChatMetricsStore.shared`（`@MainActor @Observable`）已由 `PiLoop` 自动写入，无需 ChatModel 改动；需要按会话展示时把 `PiLoop.sessionID` 传给视图：
  `TokenUsageView(sessionID: String? = nil, store: ChatMetricsStore? = nil)`（nil 显示最近更新的会话）。
- 思考强度：`ReasoningStrengthView(onChange: ((ChatThinkingStrength) -> Void)? = nil)`，自身绑定 `@AppStorage(ChatThinkingStrength.key)`；Chat 的 `PiLoop` 默认 `.standard` 已自动应用，无需额外调用。
- 上下文面板：`ContextManagementView(store: ChatContextStore? = nil, onCompact: (() -> Void)? = nil)`；lead 在右上角菜单/sheet 中传入例如：
  `ContextManagementView { Task { try? await loop.compactContext() } }`；`loop` 为 `ChatModel` 当前的 `PiLoop`。
- `PiLoop` 新增/变更：
  - `func contextSnapshot() -> ChatContextSnapshot`（只读估算）
  - `@discardableResult func compactContext(keepRecentTurns: Int = ChatContextPolicy.defaultKeepRecentTurns) async throws -> ChatCompactionSummary`
  - `func run(..., onCompaction: (@MainActor (ChatContextCompactionOutcome) -> Void)? = nil, onText: ...)`（默认 nil，现有调用不变）
  - `RequestOptions.usesChatThinkingStrength`（默认 false；`.standard` 为 true）
- 设置项（可在设置页用 `@AppStorage` 绑定）：`ChatContextSettings.autoCompactKey` / `thresholdKey`；`ChatThinkingStrength.key`。
- 若需手动刷新面板数据：`ChatContextStore.shared.update(snapshot: loop.contextSnapshot())`（PiLoop 在开始时、每个 assistant 响应后、run 结束时也会自动发布）。

## 6. 新增本地化 key（英文 key；由 lead 写入 Localizable.xcstrings）

见交付报告；本文件末尾附同表。

## 7. 验证与已知限制

- 已用 WSL 中的 `swift-frontend -parse` 对全部新增/修改文件（含 `ThinkingStrength.swift`、`ContextManagementTests.swift`）做语法解析：全部 exit=0。
- 未执行完整 `xcodebuild`/测试运行（本子会话未做整工程构建）；类型检查、运行时行为由 lead 集成后构建验证。
- 自动压缩在辅助 PiLoop（会话命名、审批分类、Senses、split-view 规划等同样使用 `.standard` 的短暂循环）上也会做阈值检查：这些循环上下文远小于阈值，实际不会触发；它们结束时会刷新 `ChatContextStore.shared` 的当前快照（下次 Chat 请求/结束时会被覆盖）。
- 上下文估算是 PiSwiftAI 的近似值而非精确 token 计数；压缩请求本身的 token 不计入 `ChatMetricsStore`。
- 压缩依赖摘要请求成功；无凭据、空摘要、网络/模型错误均抛明确错误且不改动对话。
