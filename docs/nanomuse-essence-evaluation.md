# nanoMuse 精华功能评估 —— 建议加入 Poki 的功能清单（3.0 build 9）

> 任务：task-5（build9:nanomuse）。性质：只调研与报告，不改应用代码；本文与仓库 `docs/nanomuse-essence-evaluation.md` 为同一份内容的两个副本。
> 日期：2026-12-17。
> nanoMuse 源码：`D:\workspaces\deepseekworkspace\20261216_v4\nanoMuse`（main @ `85b5b789`，2026-12-12；下文路径均相对该目录）。
> Poki 基线：`D:\workspaces\deepseekworkspace\20261216_v1\upstream\poki\native\ios-app`（`project-base.yml`：MARKETING_VERSION 3.0、CURRENT_PROJECT_VERSION 8）+ `native/ios/PokiCore/Sources/PokiCore`。
> 读法提醒：build 9 的其他子智能体正在并行修改 `ChatModel.swift / ChatView.swift / Harness.swift / ChatHeaderBar.swift / ChatMode.swift / Localizable.xcstrings` 并新增 `Poki/Chat/Shell/{SandboxBrowserView,SandboxTerminalView,ThinkingStrength}.swift`（见 `git status`）。本报告的「Poki 现状」以 build 8 代码为准，涉及这些文件处已按「可能被 build 9 其他子任务覆盖」标注。

---

## 0. 结论摘要

nanoMuse 的「精华」可以按它 README 的七句自述来拆：**会做事**（Linux shell、浏览器、MCP/skills、Hands）、**先问再做**（审批、凭证不进模型、登录/CAPTCHA 交还给人）、**跨设备**（@设备、审批回流）、**持续运行**（Goals、Routines、Feed）、**记得你**（可读可改的 Markdown 人格/记忆文档）、**住进聊天软件**（Feishu/钉钉/企微/Telegram 频道）、**有自己的样子**（头像工作室与动作片段）。

逐项对照 Poki（build 8 + 正在进行的 build 9）：

- **已覆盖**：设备自动化与屏幕（`PokiCore/Computer.swift`、`Native/InProcess.m`）、浏览器与接管（`Poki/Browser/`）、Linux shell 沙箱（`Poki/Linux/`，build 8 已接入）、审批规则 + 模型审批分类器（`PokiCore/Approvals.swift`、`Poki/Sessions/ApprovalClassifier.swift`）、长期记忆页 + 使用习惯（`Poki/Connect/MemoryLibrary.swift`、`Poki/History/SensesMemories.swift`）、语音、Live Activity、MacForward（配对的 Mac MCP）、iMessage/Telegram 渠道（`docs/imessage-gateway.md`）、自有面孔（`Poki/Bear/`）。
- **build 9 已在做、本报告不重复立项**：权限/能力最大化（任务 1）、SKILL.md 技能库 + JSC 宿主（任务 2，覆盖 nanoMuse 的 skills 渐进披露 / 通道阶梯 / 斜杠调用）、FilesRoom（任务 3）、上下文用量/压缩/思考强度（任务 4，覆盖 ContextBudget 类思路）、auto 模式与七项菜单/终端·浏览器 sheet（lead）。
- **仍缺的精华（本报告候选）**：安全纵深（凭据保险库、污点+出站、拒绝理由沉淀）、记忆质量（人格/规则文档、记忆整理、语义召回）、「持续跟进」（承诺跟进、目标、公开源关注、每日 Feed、触发器、主动性档位）、人机接力闭环（浏览器 hand_over）、产品打磨（提示词瘦身、回复反馈）。

**本轮（build 9）建议只加 3 个低耦合小项（P0）**：A1 审批拒绝理由沉淀为记忆、A2 承诺跟进、A3 记忆整理。其余列为后续（P1/P2）。不建议项（nudges、头像工作室、Hands、账号/云同步/频道、主题色等）见 §4.3。

---

## 1. 评估口径

- **优先级**：P0 = 建议本轮加入（小、稳、与其他子任务低冲突）；P1 = 后续优先（价值高，但需要新子系统或跨若干共享文件）；P2 = 后续观察（价值中等、依赖前置能力、或受 iOS 限制要裁剪）。
- **工作量**：单人、熟悉代码库、含最小自测的人日经验估算；不含真机调试与本地化。
- **源码依据**：格式 `文件:行号`，均指上文 nanoMuse 克隆的当前快照；Poki 侧同样给到 `file:line`。
- **Poki 现状判定**：对 `native/ios-app/Poki` 与 `native/ios/PokiCore/Sources` 全量关键词检索 + 关键文件通读；未做运行时验证。

---

## 2. 候选功能总表

| 编号 | 候选功能 | 一句话 | 优先级 | 估时 |
|---|---|---|---|---|
| A1 | 审批拒绝理由沉淀为记忆 | 拒绝时附一句理由，同类请求下次带来，越用越准 | P0 | 0.5–1 人日 |
| A2 | 承诺跟进（commitments / waiting-for） | 从聊天抓「明天前要…」「在等回复」，到期本地问一句 | P0 | 1–2 人日 |
| A3 | 记忆整理（Tidy up） | 模型提议、代码把关的合并/去重/淘汰，可撤销 | P0 | 1–1.5 人日 |
| B1 | 凭据保险库 + 占位符 + 输出脱敏 | 密码进 Keychain，模型只见 `{{vault:NAME}}` | P1 | 2–3 人日 |
| B2 | 人格/规则文档（SOUL/USER/IDENTITY/AGENTS.md） | 用户可读可改的长期文档注入系统提示，带注入清洗 | P1 | 1.5–2 人日 |
| B3 | 污点跟踪 + 出站白名单 | 读过私密数据后，发往非白名单主机要人确认 | P1 | 2–3 人日 |
| B4 | 公开源关注（public watches） | 盯 RSS/GitHub/论文变化，只提「值得说」的一条 | P1 | 2–4 人日 |
| B5 | 目标（Goals） | 跨会话目标、步骤、到期与检查节奏、计划变更提案 | P1 | 3–5 人日 |
| B6 | 浏览器 hand_over 闭环 | 模型主动把登录/CAPTCHA 页面交给用户，Done 后重观察继续 | P1 | 1–2 人日 |
| C1 | 触发器（Triggers） | 事件驱动（webhook / Shortcuts / 设备上线）而非定时 | P2 | 2–3 人日 |
| C2 | 每日 Feed / 准备 | 用目标、记忆、日程提前备好提纲/草稿/清单 | P2 | 4–6 人日 |
| C3 | 语义记忆召回（embeddings） | 关键词 + 向量融合，中文近义也能召回 | P2 | 2–3 人日 |
| C4 | 主动性档位 + 安静时段 | Off/Low/Default/High 决定后台频率与开口时机 | P2 | 0.5–1 人日 |
| C5 | 提示词瘦身（Prompt Diet） | 压缩工具描述与系统提示，降首字延迟 | P2（归入 context 任务） | 0.5–1 人日 |
| C6 | 回复反馈（赞/踩 + 停止原因） | 最新回复下赞踩，停止后问一句原因，只回传代码 | P2 | 1 人日 |

---

## 3. 候选功能详述

### P0 · 建议本轮加入

#### A1. 审批拒绝理由沉淀为记忆（Approval notes）

- **源码依据**：`nanomuse/docs/sentinel.md:117-123`（拒绝可附一句理由；运行期把理由存为 Memory → Approval notes，之后的同类请求把它带回来；自动跳过的审批不产生理由）；`nanomuse/sentinel/gate.py:244-273`（`prior_approval_reason()` 取历史理由，`remember_decline()` 写入）。
- **它能做什么**：用户拒绝一次敏感操作时可以附一句原因（「别用卡付款」「这个联系人不要发」）。该理由进入记忆的独立分类；下一次遇到同工具、同目标的请求，理由作为上下文出现在审批请求/分类器提示里，供模型和机主参考；理由可在记忆页删除。
- **Poki 当前是否已有**：**否**。Poki 有逐次审批与模型分类器（`Poki/Sessions/ApprovalClassifier.swift:1-36` 说明路由；`:209` 起组装分类器 prompt；`Poki/App/AppModel.swift:2331` 只记录「auto-classifier allowed/refused」；`PokiCore/Approvals.swift:7-45` 是基于关键词的 `SensitivityRules`），但拒绝理由不落盘、不在下一次同类审批时复用；审批卡片是 Allow / Don't Allow（`Poki/Chat/TaskCard.swift:614`、`Poki/Activity/ApprovalNotice.swift:54`）。
- **价值**：中。直接减少「同一类事反复打扰」并让模型逐渐理解机主边界；纯增量，不动现有审批语义。
- **风险**：低。旧理由可能与新语境不符 → 只作上下文提示、不作硬规则；理由文本进提示需限长并清洗注入行。
- **工作量**：0.5–1 人日（新文件 `Poki/Sessions/ApprovalNotes.swift`：存 ≤ 8 条、按关键词/目标取最近 2 条；写入点接在拒绝路径；读取点接在 `ApprovalClassifier` prompt 组装；无新 UI，可挂在现有记忆列表）。
- **集成点（供 lead）**：`ApprovalClassifier.swift:209` 的 prompt 追加「previous replies」段；拒绝动作处调用 `ApprovalNotes.record(summary:reason:)`。

#### A2. 承诺跟进（chat commitments / waiting-for）

- **源码依据**：`harness/dsh-nanomuse/src/chat-commitments.ts:1-17`（只保留明确承诺及其最新修订：request/at/due/closed）、`:26-44`（带日期的最多留到截止后 3 周且不超过最后修改 21 天，无日期 7 天过期；`dueSoon` = 未来 7 天内到期）、`:46-59`（中英文「我会/答应/提醒我/帮我起草」与「已发出/已取消/改期」/相对日期/时刻/不确定时刻的正则）；`nanomuse/server/waiting.py:1`（从主会话历史推导带日期的「等回复」）、`:197-260`（`Waiting`、`waiting_for()`：最多留 3 天、一次只跟一件事、对「好的」需无歧义的上文）；`nanomuse/docs/app.md:167-169`（到期后在主会话问一句；默认开；安静时段；每天最多一次；等 10 分钟静默；要先得到上一条的答复再问下一件）。
- **它能做什么**：从主会话用户消息里本地识别两类东西——(1) 带日期的承诺/待办（「我周五前要把报价发出去」）；(2) 带日期的等待回复（「在等供应商周五下午 3 点前回报价」）。到期（或临近到期）时给一条本地通知，或在用户打开 Poki 时在聊天里问一句「那件事做了吗？」；用户说「已发出/取消/改期」就关闭或改期。**不需要调用模型，也不读邮箱**。
- **Poki 当前是否已有**：**否**。Poki 有本地通知、Live Activity 与后台刷新（`Poki/Runtime/BackgroundRefresh.swift`、`Poki/App/PokiApp.swift` 的 BGTask 注册），但没有从对话文本抽取承诺/等待并跟踪的机制（`native/ios` 检索 follow-through/commitment 无命中）；Poki 的「routines」是设备自动化步骤（`PokiCore/Routines.swift` 的 `Skill`/`SkillStep`，`:242-271`、`:185-226`），与本项无关。
- **价值**：高（对「个人 agent」体感最强、成本又最低的一项）。它把「想起你没说完的事」做成纯本地、离线可用的能力，和 Poki 的定位（手机上自包含）很合。
- **风险**：中低。误识别会变成打扰 → 照抄 nanoMuse 的刹车：只匹配明确承诺句式、只保留带日期项、每天最多追问 1 条、安静时段不发、总开关默认开但可一键关、被判「已处理/取消/改期」即关闭；引用原话而不做总结。
- **工作量**：1–2 人日（新文件 `Poki/Chat/Commitments.swift`：`Commitment` 结构、`extract(from:text:now:)`、`dueSoon`、`apply(userReply:)`、JSON 持久化到 Application Support；`Poki/Chat/CommitmentFollowUp.swift` 负责通知/卡片触发）。
- **集成点（供 lead）**：主会话每次追加用户/助手消息后调用 `Commitments.shared.observe(text:role:at:)`（`ChatModel.swift` 接收流结束处）；打开会话时取 `dueSoon` 卡片；通知走既有 `UNUserNotificationCenter` 路径（`Poki/Activity/ActivityController.swift` 已有权限申请）。

#### A3. 记忆整理（Memory tidy-up）

- **源码依据**：`nanomuse/memory/consolidate.py:1-13`（「模型提议，本模块决定」：合并同义；事实变化保留更新者并可注明「从 A 搬到 B」；丢掉非持久事实；**不发明词**、**不删用户手写的条目**、一轮最多删 1/5（至少 4 条可删）；每次以旧文本入日志可撤销）、`:27-45`（`TIDY_PROMPT` 与 `MAX_LINES=150`、`MAX_REMOVED_SHARE=0.2`、`MIN_REMOVED=4`、`MAX_CONTENT=300`）；`nanomuse/memory/store.py:1-11`（变更日志含被替换的原文，可 Undo）；`nanomuse/docs/app.md:94`（`Tidy up` 按钮 + Recent changes 列每条合并/删除/更新/遗忘并可 Undo）。
- **它能做什么**：一次整理把「喜欢靠窗座位」和「坐飞机喜欢靠窗」合成一条；把「搬到北京了」和旧「住在上海」收敛成更新的一条；丢掉「今天问过天气」这类一次性内容。所有动作先过代码规则（不改写出新词、不删机主手写、限量），并保留旧文本可撤销。Poki 可在记忆页加一个「整理」按钮（手动触发），再可选在后台每次新增若干条后低优先级跑一次。
- **Poki 当前是否已有**：**部分**。Poki 已有 `MemoryLibrary`（`Poki/Connect/MemoryLibrary.swift:134` 单例；`:175-230` 按 app/类型分页与 `search`；`:322` `undo(_ change:)`；`:242-301` add/edit/forget；`:360-373` import/export；`PokiCore/MemoryPages.swift:103-173` 页面写入/编辑/锁定/撤销），但没有任何合并/去重/淘汰逻辑（`native/ios` 检索 `consolidat` 为 0；`tidy` 仅出现在 `HistoryStore` 的进程/网页记录清理）。
- **价值**：中高。记忆越用越乱是这类产品的常见退化；整理能把 Poki 现有的 undo / locked 机制用起来，直接提升召回质量，且不引入新存储。
- **风险**：中。模型可能改写失真 → 复用 nanoMuse 的约束（合并结果只能是原条目词的子集、用户手写条目永不自动删、一轮最多删 1/5、总数设上限）；必须把每次变更写进 `MemoryLibrary` 的 `MemoryChange` 日志以支持 Undo；跑在独立的一次性模型调用里（不带工具）。
- **工作量**：1–1.5 人日（新文件 `Poki/Connect/MemoryTidy.swift`：`propose(items:)` 组 prompt → 调一次无工具 `loop`（做法参照 `ApprovalClassifier.swift:209-226`）→ 解析 JSON → 逐条校验 → 调 `MemoryLibrary` 的 add/edit/forget 并记 undo；`MemoryView` 加按钮与结果摘要，均由 lead 合并）。

### P1 · 后续优先

#### B1. 凭据保险库（Credential Vault）+ 占位符解析 + 输出脱敏

- **源码依据**：`nanomuse/vault/vault.py:1-11`（Fernet 加密落盘；模型只见 `{{vault:EMAIL_PASSWORD}}`；只有声明 `accepts_secrets` 的工具才由 Sentinel 在执行前替换；任何工具输出回给模型前先把密钥值脱敏）、`:120-161`（`resolve()` 递归替换字符串/字典/列表；`redact()` 最长优先、长度 ≥6 的全局替换、3–5 字符按整词替换、<3 字符不处理）；`nanomuse/docs/sentinel.md:199-207`（配置用 `{{vault:NAME}}` 引用；shell 与 python_execute 不接受占位符，遇到直接拒绝并说明；输出里出现密钥换成 `[REDACTED:NAME]`；CLI `vault set/list/delete`）。
- **它能做什么**：机主把网站密码、邮箱应用专用密码、API 令牌等存进保险库（AES 加密，密钥在 Keychain）。模型在工具参数里只能写占位符；工具执行前由本地替换成真值；工具输出回传给模型前把真值替换为 `[REDACTED:名称]`。对 shell/任意代码类工具内置拒绝占位符，避免密钥经命令行泄漏。
- **Poki 当前是否已有**：**否**。Poki 的 Keychain（`Poki/App/SettingsVault.swift:3-10`）只备份自家设置；模型 key、relay 身份等各自存 Keychain（`Chat/ModelKeys.swift`、`RelayIdentity.swift`），没有面向用户的凭据库、没有 `{{vault:NAME}}` 占位符、没有输出脱敏（`native/ios` 检索 `vault` 仅落入上述自家设置/签名身份）。
- **价值**：高。Poki 已有 shell、浏览器、连接器与设备自动化，「替我把表填了 / 登录一下」是自然需求；保险库让机主把密码交给*工具*而不是交给*模型*，也是 prompt injection 的最后一道闸。
- **风险**：中。密钥管理（Keychain `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` + 不参与备份/导出）；短值脱敏会误伤普通词（照 nanoMuse 的门槛：<3 不脱敏、3–5 整词）；占位符可能出现在日志/聊天记录/任务日志（`TaskExecutionLog` 已对 key-like 字符串做遮蔽，但仍要扫）；Poki 目前默认破甲/不拦审批，占位符替换应只在明确的「使用凭据」工具动作里发生。
- **工作量**：2–3 人日（新文件 `Poki/Security/CredentialVault.swift`（Keychain 存储 + 名称列表）+ `Poki/Security/VaultPlaceholders.swift`（resolve/redact）+ 在工具结果回传处统一过一遍 `redact`（`Poki/Chat/ChatModel.swift` / `PiLoop.swift` 的 tool result 路径，由 lead 接入）+ 设置页「凭据」列表）。

#### B2. 人格与规则文档（SOUL / USER / MEMORY / IDENTITY / AGENTS.md 风格）

- **源码依据**：`nanomuse/persona_docs.py:1-13`（`<data_dir>/docs/` 下五份活文档：SOUL=语气/立场/边界，USER=长期画像与偏好，MEMORY=精编事实，IDENTITY=角色与命名，AGENTS=跨工作区的做事规则；写前留 `.bak`；拒绝明显密钥；渲染 SOUL 进系统提示时清洗 prompt-injection 行；长 SOUL 只做很宽的上限裁剪）、`:24-50`（五份文件名、字节上限与每份进提示的字符上限）、`:52-67`（`_SECRET_RE` 识别 sk-/ghp_/AIza/GOCSPX-/私钥；`_INJECTION_RE` 识别 ignore previous instructions）；`nanomuse/docs/parity.md:66`（这些文档跨设备同步）；iOS 侧同一套：`android/src/ios/NanoMuse/NanoMuseDocsSync.swift:1-8`（SOUL.md 正文、USER.md、MEMORY/Global.md）。
- **它能做什么**：机主有五份随时可改的 Markdown：Poki 的说话方式与边界（SOUL）、关于我的长期画像（USER）、身份与名字（IDENTITY）、跨项目规则（AGENTS）、以及一份精编记忆（MEMORY）。每次对话把它们（按字符上限）注入系统提示的固定段；写入时拒绝粘贴 API key、自动降级注入行、保留上一版备份；用户可在 Poki 的设置/记忆页直接编辑。
- **Poki 当前是否已有**：**否（有相近但不同）**。Poki 有按 app 自动积累的 MemoryPages 与 Senses 习惯（`PokiCore/MemoryPages.swift`、`Poki/History/SensesMemories.swift`），它们由对话/屏幕记录*自动*生成并支持锁定与撤销；但没有用户手写的全局人格/规则文档（`native/ios` 检索 `SOUL`、`USER.md`、`AGENTS.md` 均为 0）。
- **价值**：中高。与自动记忆互补：自动记忆会变、会错；用户手写的规则文档稳定可控，是「让 Poki 更像我的助手」最直接的旋钮。可复用 `Docs` 目录 + 现有 MemoryView 的编辑/导出风格。
- **风险**：中。注入系统提示 → 必须有清洗与长度上限；与 MemoryPages/Senses 形成「两套记忆」→ 要在 UI 上说清分工（文档=你写的规则；记忆=我记的事实）；token 成本。
- **工作量**：1.5–2 人日（新文件 `Poki/Connect/PersonaDocs.swift`（存储 + `.bak` + 清洗 + 上限）；`Poki/Chat/Harness/Harness.swift` 系统提示注入点（由 lead 接入，紧邻现有人格/记忆段）；`Poki/Connect/` 下新增编辑视图或复用 `MemoryView.swift` 的编辑页；本地化 key 由 lead 统一写）。

#### B3. 污点跟踪 + 出站白名单（Sentinel taint / egress）

- **源码依据**：`nanomuse/docs/sentinel.md:52-83`（决策顺序：deny_tools → 规则 → 常允许/常询问 → 风险×模式 → **污点**：会话已读过私密数据且调用发往 `egress_allowlist` 之外（或未知目的地）→ 一律询问，`auto`/常允许都不豁免 → **警告**（rm -rf、sudo、curl | sh、读环境变量、删文件）永不被模式放行）；`:193-197`（读邮件/日历/联系人/工作区外文件/MCP 私密资源会把该会话标脏；污点按会话隔离、只在内存、重启清除；为防提示注入外带）；`:22-24`（工具声明 `reads_private_data` 与 `egress`/`egress_target`；子进程环境变量清洗；`web_fetch` 拒绝私网/回环/元数据地址）。
- **它能做什么**：当会话里读过私密数据（例如屏幕历史、记忆、工作区外文件、连接器资源）后，任何把数据发往非白名单主机或任意命令（shell、浏览器提交、MCP 调用）的操作都需要机主确认，哪怕当前是自动模式；审批卡上写明目的地。这让「网页里一句话让 agent 把屏幕内容发到某地址」这类注入无法静默成功。
- **Poki 当前是否已有**：**否**。Poki 有审批分级与关键词规则（`PokiCore/Approvals.swift:7-45`、`:288` 起的 `reason(...)`）和模型分类器（`ApprovalClassifier.swift`），但没有「会话污点」状态，也不按目标主机判断出站（`native/ios` 检索 `taint`/`egress` 无实现命中）；且 Poki 的破甲默认关闭审批拦截（`freefall.approval.interception` 默认关，细节见 `docs/nanomuse-port-1-current-state.md` §6）。
- **价值**：高（Poki 同时拥有 shell、浏览器、屏幕历史、连接器，注入面大），属于「不拦正常事、只拦外带」的精准防线。
- **风险**：中高——与 Poki「破甲/不打扰」的既有立场正面冲突。建议：仅在破甲关闭（或用户显式开启「防外带」）时生效；或至少覆盖「读取了屏幕历史/记忆后向陌生主机发送」这一窄场景；目的地提取只做保守规则（URL host、MCP 端点、邮件域名），拿不准时只提示不拦截；避免对本地回环与模型 API 域名误报。
- **工作量**：2–3 人日（会话级 `Taint` 标记挂在 `PiLoop`/`ChatModel` 的会话上下文；工具调用前在现有审批入口（`PokiCore/Approvals.swift` 的 `reason` 与 `ApprovalClassifier` 之前）加一层 egress 判定；提取 host 的工具函数可复用 `Poki/Browser/BrowserAddress.swift` 的解析）。

#### B4. 公开源关注（Public watches：RSS/Atom、GitHub issues、论文）

- **源码依据**：`nanomuse/server/public_watches.py:1-29`（账号级 watch 选择、基线、待审阅变更；`_MAX_ACTIVE=16`）、`:219`（`PublicWatches`）；`nanomuse/server/watch_discovery.py:273-287`（`suggest_watches` / `reference_watches`：从聊天/连接源里找可跟的 URL、GitHub 仓库、DOI/作者 ID）；`nanomuse/docs/app.md:178-193`（四类源：GitHub 仓库/账号新 issue；ORCID/OpenAlex 作者；DOI/主题的引用与新论文；公开网站/RSS/Atom；首次成功读取只建基线；在线时 GitHub/RSS 每 4 小时、论文每天；忙碌源抽样；只读公开数据；可选让模型「只挑一条值得说的」）；iOS 实现：`android/src/ios/NanoMuse/NanoMusePublicWatches.swift:6-27`（**内置** `public-watches.js` 在 `JSContext` 里执行，外部数据只以 JSON 进入）、`:45-50`（`NanoMuseWatchReader` actor）、`NanoMusePublicReview.swift:1-20`（无工具、只回 `{"pick":N}`、把源内容当不可信数据）。
- **它能做什么**：机主丢给 Poki 一个博客 / GitHub 仓库 / 论文 DOI，Poki 记住并在前台打开或系统给到后台刷新时去抓新增条目，只在「新 issue 需要决定」「新论文引用了你关注的工作」「公告影响你的计划」这类时刻用一句话告诉机主并附原链接；首次只记基线；可暂停/忽略；聊天里反复提到的来源可被建议加入。
- **Poki 当前是否已有**：**否**（检索无对应实现；Poki 的浏览器工具 `Poki/Browser/WebTools.swift` 与 `PageReader.swift` 只做会话内的按需读取，不订阅变化）。
- **价值**：中高。是「从你问才答」到「替你盯着」的最短路径；数据全公开，无邮箱/日历权限负担；且与 build 9 的 JavaScriptCore 宿主（任务 2）天然可复用（把解析器写成受控 JS，外部文本只进 JSON）。
- **风险**：中。iOS 后台刷新不保证、抓取要限频与限大小（防噪声/防大响应）；HTML 解析需容错；推送噪声 → 每源限额 + 每天最多一条 + 安静时段；隐私低风险（只读公开 URL），但 URL 本身可能暴露兴趣 → 本地保存即可。
- **工作量**：2–4 人日（新文件 `Poki/Connect/PublicWatches.swift`（watch 模型 + 基线 + 去重 key）+ `Poki/Connect/WatchFetcher.swift`（URLSession + RSS/JSON 解析，或 JSC 引擎）+ 设置页列表 + 通知；结果喂给 A2 的通知/卡片通道）。

#### B5. 目标（Goals）：跨会话的长程目标、步骤、检查节奏与计划变更提案

- **源码依据**：`nanomuse/goals/store.py:1-12`（目标跨会话存活；agent 创建目标→起草计划→一次推进一步；后台/守护进程持续推进；分类（health/finance/career/…）、可选截止日、可选检查节奏（每天/工作日/每周/每月固定时刻）；**计划绝不背着用户改写**，只会提出修订剩余步骤的提案，由用户接受或忽略）、`:29-50`（状态枚举、分类、检查节奏语法 `daily 08:00` 等）；`nanomuse/docs/app.md:72-76`（两栏 Goals/Tracking；步骤 pending/in_progress/done/blocked + 备注；「Work on it now」「Check in with me now」；到期与检查提示；提案卡片）；iOS 实际约束：`android/src/ios/NanoMuse/NanoMuseGoals.swift:1-8`（模型用 ```` ```nanomuse-goal``` ```` 块交回目标，用 ```` ```nanomuse-goal-update``` ```` 块回报进度）、`android/src/ios/NanoMuse/NanoMuseScheduler.swift:5-14`（**iOS 不允许 App 在休眠时跑模型**：到点只发「Check-in: <goal> — open to run it」本地通知，运行发生在用户打开 App 时；后台刷新只补跑已到期项）。
- **它能做什么**：用户说「帮我三个月内把日语 N3 过了」，Poki 建一个目标并拆成可勾选的小步骤；每日/每周给一句检查提醒；用户打开 App 时可让某目标「推进一步」（读资料、生成计划、检查已完成项）；模型认为计划不再合适时只提交新步骤提案，用户点「采用」才替换剩余步骤。
- **Poki 当前是否已有**：**否**（`native/ios` 检索 `struct Goal` 等为 0；Poki 当前回合的 `TaskCard`/`report_plan` 只是单次任务的步骤，会话结束即止；`PokiCore/Routines.swift` 是设备自动化步骤）。
- **价值**：高，是 nanoMuse「keeps going」的第一内核；不过要实现完整，需要目标存储 + 工具（goal_create/update/step）+ 目标页 + 调度。
- **风险**：中高。范围大、容易半成品；iOS 后台限制意味着「自动推进」只在打开 App / 后台刷新窗口发生，文案要诚实；模型自动改计划要严格走用户批准；与「提醒/例行」边界需划分（目标=多步长期；提醒=一句话；例行=定时执行任务）。
- **工作量**：3–5 人日（P1 = 本轮之后的优先候选）。建议分两刀：第一刀只做「目标 + 步骤 + 检查提醒 + 手动推进一步」；第二刀再做后台自动推进与计划提案。

#### B6. 浏览器 hand_over 闭环（模型把登录/CAPTCHA 交还给人，Done 后重新观察继续）

- **源码依据**：`nanomuse/agent/holds.py:1-15`（hold 按「会话 × 工具」：用户点 Take over（by=user）或模型调用 hand_over（by=agent，理由=登录/CAPTCHA/支付）；hold 期间该工具的一切动作在 `Holds.wait()` 等待而不是失败；解除后再次观察并告知模型「人接管过，别信旧快照」）、`:195-243`（`hand_over()` 最多等 600 秒，超时自动撤 hold 并在事件里 `timed_out`；`took_over_note()` 告诉模型：用户已完成/未在 10 分钟内返回，都要重新看一眼再继续）；`nanomuse/docs/app.md:64`（Take over 后用户在真实页面上登录，密码不经过模型；点 Done，agent 被告知并继续）；iOS 侧：`android/src/ios/NanoMuse/NanoMuseBrowserHandOver.swift:1-50`（`wait()` 以 15 分钟超时等用户 Done；弹当前标签页的 sheet；`finish()`/`cancel()` 只解一次 continuation，避免双 resume）。
- **它能做什么**：模型在页面上遇到登录表单、短信/邮箱验证码、扫码、CAPTCHA 或支付确认时，调用 `hand_over(reason)` 让 Poki 立刻把当前页面交给机主；模型暂停等待；机主操作完点 Done，Poki 把「用户已完成，重新观察页面后继续」写进模型上下文，模型重新读页面再接着做。
- **Poki 当前是否已有**：**部分**。Poki 已有浏览器接管 UI（`Poki/Browser/BrowserPanel.swift:53` 的注释、`:109` Take Over 按钮、`:224` `BrowserTakeOverSheet`；`Poki/Browser/PokiBrowser.swift:187` `takeOver(reason:)`）与设备自动化的 `{handoff: {kind, text}}` 动作（`Poki/Chat/Harness/Harness.swift:413` 的 `do` 工具描述），但没有一个「模型-facing 的浏览器工具动作」来*发起* hand_over 并等待结果、也没有把「用户做过什么 → 让模型重新观察」的上下文注入。
- **价值**：中高：把现有的 Take Over 从「用户恰好看到并点」升级为「agent 主动识别卡点并请求人」，补齐自动化的最后一环。
- **风险**：中低。等待期间用户可能直接离开 → 需要超时（15 分钟）与取消；并发时同一会话只允许一个 hold；超时/完成都要告诉模型而不是静默继续用旧快照。
- **工作量**：1–2 人日（新文件 `Poki/Browser/BrowserHandOver.swift`：`awaitPending(reason:timeout:)` + 观察 `PokiBrowser.takeOver` 的会话结束事件；在浏览器工具动作枚举里加 `hand_over` 并在工具描述中写明何时使用（`Harness.swift`/`WebTools.swift` 属 lead 合并）；把 `took_over_note` 文案注入工具返回）。

### P2 · 后续观察

#### C1. 触发器（Triggers：事件驱动）
- **源码依据**：`nanomuse/triggers/store.py:1-26`（四类：`mail`（发件人/主题含全部关键词的新邮件）、`event`（标题/地点匹配的日历事件前 N 分钟）、`hook`（`POST /api/hooks/<id>?key=<secret>`，请求体即上下文）、`device`（某设备上线）；每次触发成为源会话里的一次后台运行、进 Feed；以邮件 UID/事件 uid+开始时间/投递 id 去重，绝不复放）、`:38`（`KINDS`）；`nanomuse/docs/app.md:82`（同一事件不重复触发；webhook 间隔 <10 秒拒绝；错误 key 与错误 URL 表现一致；触发后的私密数据同样产生污点）。
- **它能做什么**：不是「几点做什么」而是「发生什么就做什么」：新邮件到达、日历事件开始前、外部系统 POST 一个 webhook、某台设备上线。
- **Poki 现状**：无。Poki 没有邮件/日历连接；但已有 App Intents / AppShortcuts（`Poki/AppShortcuts.xcstrings`、`Shared/ApprovalIntents.swift`、`Shared/TalkIntents.swift`）、URL scheme `poki`、以及用于 Mac 配对的本地监听能力（`Poki/Runtime/LocalListener.swift`）。
- **价值**：中。裁剪到 Poki 可行的源（**快捷指令/App Intent 触发**、`poki://` 触发、Mac 配对端推送）后可作为「Poki 自动化」的入口；完整邮件/日历触发器在 Poki 上不现实。
- **风险**：中；后台长驻不可行，触发只能在前台或后台刷新窗口生效；webhook 需要可被外部访问的入口，Poki 不做。
- **工作量**：2–3 人日（裁剪版：触发器存储 + Shortcuts 意图「当…时，让 Poki 做…」+ 触发后在源会话起一次任务）。

#### C2. 每日 Feed 与准备（preparations）
- **源码依据**：`nanomuse/server/preparations.py:1`（「个人 Feed 的只读准备通道」：读取目标、记忆、近期会话、连接源，产出一个建议对并附可核对的证据摘录）；`nanomuse/docs/app.md:66`（Feed：每日例行与 Prepare now 会准备 brief/草稿/清单/问题；「What this is based on」展开证据；Edit draft / Already handled / While you were away）；`android/src/ios/NanoMuse/NanoMuseFeed.swift:1-9`（iOS：用一次无工具模型调用把目标与记忆/日志摘录配成卡片或保持沉默；帖子存 `nanomuse/feed/YYYY-MM-DD/NN.md`）；`nanomuse/server/context_review.py:1`（判断连接源里的一条新事实是否值得在主会话问一句；每天最多四次模型审阅）。
- **它能做什么**：每天（或手动）用 Poki 当前的目标、记忆与即将到来的日程，提前备好「会议提纲 / 邮件草稿 / 出行清单 / 一个该问的问题」，并把依据摊开给用户核对；没有值得说的就不说话。
- **Poki 现状**：无 Feed 概念（检索 `struct Feed`/`FeedItem` 为 0）。
- **价值**：中高（产品辨识度强），但依赖 B4/B5 以及未来的日历连接，前置条件多。
- **风险**：中；无证据不硬写（沿用 preparations 的「证据对不上就留空」）；模型成本与每日限额。
- **工作量**：4–6 人日；排 P2 等 B5 落地后再评估。

#### C3. 语义记忆召回（embeddings 融合）
- **源码依据**：`nanomuse/memory/store.py:1-11`（词频加权的关键词/二元组重合打分；有 embedding 端点时再融合按语义排序，二者都进）；`nanomuse/docs/app.md:94`、`:109-115`（Recall by meaning：Auto/On/Off + 独立 endpoint/model + 一次 Test 调用并索引全部记忆）。
- **它能做什么**：除了关键词命中，还能按意思召回（「写邮件给房东」命中「房东是 Bob Li」）。
- **Poki 现状**：`Poki/Connect/MemoryLibrary.swift:230` 的 `search(_:)` 是本地文本匹配；`ModelCatalog.swift:406` 注释明确「Chat models only: no embeddings」，没有 embedding 能力与索引。
- **价值**：中（中文场景收益明显）。
- **风险**：需额外的 embedding 提供方与 key（隐私与费用）；索引失效/重建；离线不可用。
- **工作量**：2–3 人日。

#### C4. 主动性档位与安静时段（Proactivity dial / quiet hours）
- **源码依据**：`nanomuse/docs/app.md:197-210`（Off/Low/Default/High 四档决定后台 pass 频率与是否开口；安静时段如 22:00–08:00 一率顺延；无事发生的一轮以 `[quiet]` 开头只在会话里留一行平淡记录、不打扰。
- **它能做什么**：给所有后台行为（B4、B5、C2、A2）一个总闸和节奏：不想要就直接关；High 才「每轮都说」。
- **Poki 现状**：有后台保活与刷新，但没有「主动性」这个概念/设置。
- **价值**：中；是上述主动能力的刹车，建议随 A2/B4/B5 一起做。
- **风险**：低。
- **工作量**：0.5–1 人日（一个 4 档偏好 + 安静时段区间 + 调度器统一读取）。

#### C5. 提示词瘦身（Prompt Diet）
- **源码依据**：`android/src/ios/NanoMuse/NanoMusePromptDiet.swift:1-11`（同一套指令用更少 token：只重写措辞，动作名、参数、枚举值与 required 列表保持不变；举 `browser_use` schema 从 7.9k 字符压缩为例）；`android/src/ios/NanoMuse/NanoMuseContextBudget.swift:5-13`（iOS 端 1.0.8 起固定 32k 压缩、28k 开始把旧的大工具结果落盘到 22k；并给出首字延迟随 prompt 长度上升的实测注释）。
- **它能做什么**：精简重复啰嗦的工具描述与系统提示段，降低每次请求的输入 token 与首字延迟，不改语义。
- **Poki 现状**：由 build 9 的 context 子任务（用量统计/思考强度/上下文压缩）覆盖 → 不重复立项。
- **风险**：改描述可能改变模型对工具的选择 → 一次只改一个工具，前后对比。
- **工作量**：0.5–1 人日；建议作为 context 任务的追加项。

#### C6. 回复反馈（赞 / 踩 + 停止原因）
- **源码依据**：`nanomuse/docs/app.md:60`（最新完成回复下的赞/踩；踩后一行原因（Wrong / Not helpful / Should not have done that / Too slow / Another reason）；停止后问一次 Why did you stop it；只调用本机 `POST /api/threads/{id}/feedback`；登录 Cloud 时只上报代码与轮次，从不上报对话原文）；`nanomuse/docs/app.md:226`（feedback API）。
- **它能做什么**：给每条回复一个轻量信号，攒起来用于日后调提示词/挑坏例。
- **Poki 现状**：未检索到回复级反馈机制。
- **价值**：中低；纯本地存即可，不涉及云端。
- **风险**：低。
- **工作量**：1 人日。

---

## 4. 三组清单

### 4.1 建议本轮加入（P0）

1. **A1 审批拒绝理由沉淀为记忆** — 0.5–1 人日；纯增量，风险最低；只改审批分类器 prompt 与拒绝路径。
2. **A2 承诺跟进** — 1–2 人日；纯本地、不调模型，直接体现 nanoMuse「记得你没说完的事」的体感；需要 lead 在 `ChatModel` 消息落盘处加一个 `observe` 调用。
3. **A3 记忆整理** — 1–1.5 人日；复用现有 `MemoryLibrary` 的 undo/forget 机制，提升记忆长期质量；需一次无工具模型调用。

> 若 build 9 排期已满，这三项可整体顺延到下一版，不影响主线；它们与 build 9 已排的权限/skills/files/context 四项没有文件重叠（除 A2/A3 各需要 lead 在共享文件加 1 个调用点）。

### 4.2 后续（P1 → P2）

- **P1 第一批**：B1 凭据保险库（与「替用户登录/填表」直接相关）；B6 浏览器 hand_over 闭环（成本低、接现有 Take Over）；B2 人格/规则文档（用户感知强的个性化旋钮）。
- **P1 第二批**：B5 目标（先做最小版：目标 + 步骤 + 检查提醒 + 手动推进）；B4 公开源关注（可先只做 RSS + GitHub issues）；B3 污点+出站（先只覆盖「读过私密数据后向陌生主机发送」窄场景，且默认只在非破甲模式生效）。
- **P2**：C4 主动性档位与安静时段（随 A2/B4/B5 一起）；C1 触发器（裁剪到快捷指令/App Intent 触发）；C3 语义召回；C5 提示词瘦身（并入 context 任务）；C6 回复反馈；C2 每日 Feed（等 B5 与日历能力就绪后再评估）。
- **后续可补充评估（本报告未展开）**：系统日历/提醒/联系人的原生工具（nanoMuse 有 `calendar_tool.py`、`reminder_tools.py`、`contacts_tool.py`，Poki 无对应原生接入）；Coding agents（`nanomuse/coding/`）；跨设备分工（Poki 已有 MacForward，可在其上加 @ 委派）。

### 4.3 不建议（不立项）

| 功能 | nanoMuse 依据 | 不立项理由 |
|---|---|---|
| GitHub star 提示（Nudges） | `nanomuse/nudges.py:1-15`、`:30-50`；`docs/parity.md:58` | 是 nanoMuse 自己 Relay 的增长手段（第 3/10/30 次任务、第 7/30 天等时机要星标），Poki 没有对应诉求。 |
| 头像工作室 / 动作片段 / emoji 脸 | `docs/parity.md:98-101`（`AvatarStudio`、`NanoMuseAvatarMotion`、`NanoMuseOwnClip`） | Poki 已有自己的 Bear 面孔体系（`Poki/Bear/LiveBear.swift`、`PokiMood.swift`）；换皮成本高、收益低。 |
| Hands（把手机/电脑屏幕当手） | `docs/parity.md:87`、`:158-161`（iOS 明确 n/a：系统不允许 App 驱动别的 App） | iOS 平台不允许；Poki 已用自己的进程内自动化与 Mac 配对替代。 |
| 账号 / 云同步 / Hub / Reach / 邀请与额度 | `docs/parity.md:13-48`、`:78-86`；`nanomuse/hub/service.py`、`nanomuse/sync/engine.py` | Poki 的形态是单机 + 自建直连模型，没有 nanoMuse Cloud 账号体系；跨设备需求由 `MacForward` 与 loopback 覆盖。仅在「文档跨设备同步」（B2 之后）时再单独评估。 |
| 聊天软件频道（Feishu/钉钉/企微/Telegram） | `docs/parity.md:78`；`nanomuse/channels/*.py` | Poki 已有 iMessage/Telegram 网关（`docs/imessage-gateway.md`），入口形态不同，不迁移。 |
| Cloud 中转/额度/自有 Key 目录/模型四槽位 | `docs/parity.md:13-48`；`nanomuse/cloud.py` | Poki 已有自己的模型选择与第三方 Key（`Poki/Chat/ModelCatalog.swift`、`ThirdPartyModels.swift`、`ModelUses.swift`），商业模式也不同。 |
| 模型观察式复核（Sentinel review, observe-only） | `nanomuse/docs/sentinel.md:146-191`；`nanomuse/sentinel/review.py:1-57` | Poki 已有更强的「模型审批分类器」（`ApprovalClassifier.swift`）直接参与 allow/deny，不只是观察；重复建设价值低。若要借鉴，只取「把调用的目的摘录+脱敏参数给复核模型」这一输入构造方式。 |
| 主题色板 | `docs/parity.md:101`（nanoMuse 自己在 0.1.33 移除） | 已被 nanoMuse 废弃。 |
| Android proot / 原 Android 层 | `docs/parity.md:92`；`android/` | Poki 已选 iSH/arm64 路线并在 build 8 接入（`docs/nanomuse-port-4-implementation.md`）。 |

---

## 5. 与 build 9 其他子任务的关系（避免重复/冲突）

| build 9 子任务 | 覆盖的 nanoMuse 精华 | 本报告的处理 |
|---|---|---|
| 1 permissions | 能力最大化；对应 nanoMuse 的 entitlement/权限面 | 不重复。B1（保险库）与 B3（污点）不依赖新系统权限，可独立做。 |
| 2 skills | SKILL.md 技能库、渐进披露、`/name` 调用、通道字段（api/api→cli/web/browser/gui，`nanomuse/skills/library.py:1-18, 35-51`）、内置 12 个技能（`docs/app.md:139-145`）、JSC 受控宿主（对应 nanoMuse iOS 的 `NanoMuseWatchScript` 模式） | 不重复立项。建议 skills 子任务吸收两点：① 技能保存/删除属于敏感动作（`docs/sentinel.md:20`），应走确认；② 技能里可标注「通道」（api→cli→web→browser→gui 首选顺序）。 |
| 3 files | FilesRoom 与双向文件 | 不重复。A3 记忆整理不改文件层。 |
| 4 context | 上下文用量、思考强度、手工/自动压缩；对应 `NanoMuseContextBudget`（`NanoMuseContextBudget.swift:5-13`） | 不重复。C5 提示词瘦身与 `context_review/context_watch`（从连接源提取可记事实）留给 context 任务评估。 |
| 5 nanomuse（本任务） | — | 只产出本文与仓库副本。 |
| lead（auto 模式 / 七项菜单 / 终端·浏览器 sheet / 下载进度 / 本地化） | — | A1/A2/A3/B2/B6 的共享文件改动点已列在各条目；B4/B5 若做，需要新工具注册（`Harness.swift` 工具清单 `:381-652` 一带）与提示词段。 |

---

## 6. 对上一会话文档的增量修订

- `docs/nanomuse-port-2-gap-analysis.md` §3 把「Memory / Goals / Reminders / Feed / Sentinel / Triggers」整体记为「后续评估（P3）」。本报告按源码成本-收益重新排序后：**记忆整理与承诺跟进（P0）**、**人格文档与污点/出站（P1）** 值得提前；**Feed 与反馈（P2）** 仍靠后；**模型观察式复核不建议**（Poki 的分类器已覆盖且更强）。
- 上一会话已完成的 Linux 沙箱（`docs/nanomuse-port-4-implementation.md`）属于 nanoMuse「会做事」的一部分，本报告不重复；本报告的新增候选全部是与沙箱正交的「安全/记忆/持续跟进」层。
- 本报告与 `docs/nanomuse-port-2-gap-analysis.md` 的差异：后者以「迁移 nanoMuse 能力到 iOS」为视角（含平台限制与构建风险），本报告以「build 9 之后 Poki 该吸收哪些精华」为视角，凡 Poki 已有等价能力（审批分类器、记忆页、浏览器接管、策略化技能）一律标为已覆盖，不重复计数。

---

## 7. 未验证与局限

1. **未运行任何一端**：没有执行 nanoMuse（Python/Android/iOS）也没有跑 Poki；「Poki 是否有 X」全部来自对 `native/ios-app/Poki`、`native/ios/PokiCore/Sources` 的关键词检索与文件通读，可能漏掉命名不直观的实现；「工作量」为经验估算，未做原型验证。
2. **并发改动**：调研时仓库 `git status` 显示 `ChatMode/ChatModel/ChatView/Harness/ChatHeaderBar/ReleaseNotesViews/Localizable.xcstrings` 正在被其他子智能体修改，另有 3 个新文件（`SandboxBrowserView.swift`、`SandboxTerminalView.swift`、`ThinkingStrength.swift`）。合并后 skills/context/permissions 相关「现状」字段可能变化（尤其 C5 与 B6 的工具接线方式）。
3. **nanoMuse 未全读**：其 Python 运行时约 190 个模块、iOS 侧 `android/src/ios/NanoMuse` 约 160 个文件，本报告只精读了与候选相关的模块（sentinel、vault、holds、goals、memory、persona_docs、skills/library、triggers、public_watches、preparations、waiting、followups、context_review 及若干 iOS 对应文件）；Cloud relay、账号同步、Channels、Coding agents、Android 原生层未展开评估。
4. **性能/成本数字**：`NanoMuseContextBudget.swift`/`NanoMusePromptDiet.swift` 里「32k 压缩、首字延迟」等数字是 nanoMuse 自己源码注释的实测口径，本报告只引用未复现。
5. **行号时效**：所有 `file:line` 指本地快照（nanoMuse `85b5b789`，2026-12-12；Poki build 8 + 在改文件），上游后续提交会使行号漂移，结论以符号名为准（如 `Sentinel.guard`、`Holds.hand_over`、`MemoryLibrary.search`）。
6. **合规/审核**：B4（公开源抓取）与把任何数据发给外部模型的默认行为涉及网络访问与隐私，需按 Poki 现有「本机优先」原则默认本地、显式开启；本报告不评估 App Store 审核影响。
