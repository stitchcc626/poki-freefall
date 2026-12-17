# nanoMuse 主界面研究 → Poki 主界面设计方案（适配 Linux 沙盒命令行流式输出）

> 状态：**待用户敲定**（本轮只出设计方案，确认后才实施）。日期 2026-12-17。
> 源码依据：nanoMuse `D:\workspaces\deepseekworkspace\20261216_v4\nanoMuse`（main @ `85b5b789`）的 `android/src/ios/NanoMuse/NanoMuseShell.swift`、`NanoMuseChrome.swift`、`NanoMuseChatModifiers.swift`、`NanoMuseCodingTimeline.swift`、`docs/app.md`；Poki `D:\workspaces\deepseekworkspace\20261216_v1\upstream\poki\native\ios-app`（3.0 build 6）。

## 0. 一句话方案

效仿 nanoMuse 的「**一个固定的主会话 Chat 房间 + 若干并列房间 + 浮在内容上的头部 + 浮玻璃胶囊底栏 + 左侧抽屉 + 轻量内联卡→全屏详情**」壳层；把 Linux 沙盒的 `shell` 命令做成**会话内的流式终端卡（`.sandbox` 条目）**并新增一个 **Console 房间**（本会话所有沙盒命令的实时命令行流），另加 **Files 房间**（沙盒工作区浏览，后置）；现有首页、输入区（含 `iOS 自动化 / 沙箱` 模式按钮）、审批/提问卡、破甲覆盖层全部保留。

## 1. nanoMuse 主界面研究（源码摘要）

### 1.1 壳层入口与开关
- `NanoMuseRoot`（`NanoMuseShell.swift:77-175`）：先首启设置（`NanoMuseFirstRun`）；通过后若 `nanomuse.shell.enabled`（`NanoMuseShellPrefs.shell`，默认 true）走 `NanoMuseHomeView`（Muse 壳），否则回到上游 `ContentView`（经典布局）。
- `NanoMuseHomeView`（`NanoMuseShell.swift:358+`）是主界面本体；`roomsAndDrawer`（`:419-478`）是其布局核心。

### 1.2 五个标签 + 一个主会话
- `NanoMuseTab`（`NanoMuseShell.swift:37-70`）：`chat, feed, ideas, goals, library`；符号 `bubble.left / doc.text / lightbulb / checkmark.square / square.grid.2x2`，选中用对应 `.fill`。
- `roomsAndDrawer` 用 `ZStack(alignment: .bottom)`：
  - `chatLayer`（`:742`）：**固定的主会话** `AIChatView(sessionId:)` 始终挂载，仅在 `tab == .chat` 时可见/可点；主会话由 `NanoMuseMainChat`（`:245+`）管理（`chatId / liveId / isDraft`、`pin`、`adoptIfDraft`、`startFresh`）；右侧可 push 侧会话（`chatPath`）。
  - `roomLayer`（`:917`）：`switch tab` → `NanoMuseFeedRoom / NanoMuseIdeasRoom / NanoMuseGoalsRoom / NanoMuseLibraryRoom`，共用 `NanoMuseRoomChrome`（liveId、name、onMenu）。
  - 过渡用 `.opacity`（0.15s）；`reduceMotion` 时关闭位移动画。
- 文档 `docs/app.md`「What is on the screen」：五标签 + 头像后的菜单；手机宽度下是**浮在底部 12pt 的圆角胶囊**、与 composer 同宽（≤420pt）、**只有图标**；当前标签是实心图标 + ink 指示底（浅色黑/深色白），其它为描边灰；内容与 composer 都给胶囊让位；宽屏/桌面由**侧栏**代替底栏。

### 1.3 底栏 `NanoMuseBottomBar`（`NanoMuseShell.swift:1059-1140`）
- 几何常量：`tabSize = 60×46`、`pillPadding = 6`、`bottomGap = 12`、`inset = 16`、`maxWidth = 420`；五个槽等分宽度；选中胶囊指示器（`@Namespace` 匹配几何）。
- 材质：半透明毛玻璃 + 细边（hairline edge）；`reduceMotion` 时指示器无弹簧，直接淡入。
- 隐藏：键盘/输入时 `bottomBarHidden`（底栏隐藏，composer 与内容重新布局）。
- 关键布局手法 `nmBottomOverlay`（`NanoMuseChatModifiers.swift:32-40`、`:97+`）：**聊天保持全高**，composer 列站位在底栏上方（`NanoMuseComposerHost`），消息行从 composer 列与底栏**下面滚过**（玻璃模糊到背后的 transcript）；其它房间用 `safeAreaInset(.bottom)` 留出底栏高度（`NanoMuseShell.swift:431-447`）。这样避免「底栏吃安全区」导致输入框被遮（注释记录了 0.1.36-0.1.39 的历史事故）。
- 点同一非 chat 标签不重复动作；`if picked == tab, picked != .chat { return }`（`:466-468`）。

### 1.4 头部浮层（`NanoMuseChrome.swift` 的 `NanoMuseLiveHeader`/`NanoMuseStillHeader`/`NanoMuseMuseHeader`；宿主 `NanoMuseChatHeaderHost`，`NanoMuseShell.swift:1253-1275`）
- 元素：中间 **face（头像，可点→agent 页）+ 名字 + 状态行**；左侧 `drawerDisc`（会话抽屉圆钮）；右侧 `chatMenu`（••• 圆钮菜单）。
- 状态行由 `NanoMuseStatus.line(waiting:needsApproval:processing:toolName:toolTitle:request:…)` 计算：等待审批/等待中/处理中（当前工具）/空闲时显示模型名（可选开关）——即**头部就是状态与入口**。
- 呈现：浮在 transcript 之上（`safeAreaInset(.top)` + `
mTopOverlay` 高度），下方是**画布色渐隐 scrim，不是 blur，也没有分隔线**；消息列表顶部内容内缩让行从头部下滚过（注释 `:738-754`）。
- 各房间共用同一套「房间头部」（`NanoMuseRoomChrome` / `NanoMuseRoomHeader` / `NanoMuseRoomMenu`）。

### 1.5 左侧抽屉 `NanoMuseDrawer`（`NanoMuseShell.swift:1312+`）
- 宽度 `min(320, 窗口宽×0.82)`；遮罩 `Color.black.opacity(0.35)`（点遮罩关闭）；左滑 `translation.width < -60` 关闭；`reduceMotion` 时淡入而非滑入；`animation(.easeInOut(0.22))`。
- 结构：其他会话（排除主会话/远端）的搜索（`title`+`lastMessage`）列表；设备聊天（Hub）；回调：`onOpenMain`（回主会话并切到 chat）、`onOpenSession`、`onNewChat`、`onPinMain`、`onDevices`、`onCoding`、`onSystemFiles`、`onAllChats`、`onSettings`。

### 1.6 聊天房间与工具输出
- `docs/app.md`「Chat」：一个主会话 + 侧会话（左上圆形 *Chats* 打开抽屉）；**消息流式生成**；**工具调用显示为 chips：点开看参数与输出**；agent 写的文件是**可打开的 artifact 卡**；审批是 approval card；需要信息是 question card；composer 在 agent 工作时保持打开，期间发的消息在下一次模型调用前**并入当前回合**。
- 附件：+ 按钮/粘贴，最多 10 个、每个 25MB，落盘 `attachments/<date>/`，照片缩到 1568px；图片/文件 chip 可点开。
- 浏览器卡：实时画面 + 标题/位置/刚做的事；可 *Take over* / *Hand back*。

### 1.7 命令行/等宽输出先例：Coding 时间线（`NanoMuseCodingTimeline.swift`）
- 数据 `NanoMuseCodingItem`（`:11-46`）：`role, kind, text, status, command(display_command), cwd, exitCode, duration, input, output, files, textTruncated`。
- 行样式（`:177-198`）：`Image(systemName: item.kind == "command" ? "terminal" : …)` + **命令 monospaced `.caption`、2 行截断**；exit code/耗时等用 `.caption2` monospaced；`output` 预览 monospaced。
- 详情页（`:303-369`）：`Section("Command")`（等宽可选）、`Input`、`Output`（等宽可选，“Nothing readable in this session yet.”，并显示“…Recorded output was truncated.”），`Exit code: N`；分页加载（`more` → 追加输出）。
- 另：`Agent/ISH/ShellCommandRingBuffer`（最近 10 条命令的状态，驱动后台保活与 Live Activity 的 "Shell"/terminal 图标），`AgentLiveActivityManager` 把 `shell`/`shell_execute` 映射为 `terminal` 符号 / "Shell"。
- 终端参考（只在需要 ANSI 时借鉴）：`android/src/ios/iSH/Terminal/{ANSIParser,TerminalEmulator,TerminalBuffer,TerminalCanvasView,TerminalInputView,TerminalKeyboardAccessory,TerminalTypes}.swift`。

### 1.8 可借鉴的设计原则（归纳）
1. **一主多房间**：主会话固定、常驻，其它房间并列切换；底栏只切房间，不切模型/设置。
2. **头部即身份 + 状态 + 入口**：脸/名/一行状态居中，左抽屉右菜单，浮在内容上（scrim 渐隐、无硬分隔）。
3. **浮玻璃底栏与 composer 同宽**：图标 only、选中填充 + ink 指示；内容（含消息行）从 composer 与底栏下滚过，composer 列站在底栏上方（env `nmBottomOverlay` 方案）。
4. **轻量内联摘要 → 全屏详情**：chip 看参数/输出，点开才展开；等宽字体显示命令/输出、exit code、耗时、截断提示。
5. **保持 composer 可用**：工作时消息并入当前回合；底部是竖排的 composer 列（附件、模式、模型按钮在同一胶囊内）。
6. **细节约定**：`reduceMotion` 淡入、动态字体、iPad/宽屏用侧栏、本地化文案、可访问性标识命名（`composer.*`、`provider.*` 等）。

## 2. Poki 主界面现状（源码）

- **`ChatView` 就是整个 app**（`ChatView.swift:1-8` 注释）：首页与对话同屏切换——首条消息前是 `HomePage`（`HomeView.swift` 的 `HomeMotion`：头像 56、首页头像 80、按钮 48、两行 suggestion 胶囊以 +20/-18 pt/s 滚动、从首页到对话的飞入 0.35s），首条消息把首页收到底、消息从输入框升起；`ChatTopBar` 固定在顶：左会话列表、中 Poki、右新对话。
- **顶部**：`ChatTopBar(status:home:busy:openThreads:newConversation:openDetails:openModel:openCustomization:)`；**没有**浮层头部 / 抽屉只在会话按钮里（`openThreads`）。
- **Transcript**：`ChatTranscript<Footer: View>`（`ChatView.swift:780`）行/组渲染 `ChatEntry`；`ChatEntry.Kind`（`ChatModel.swift:18-42`）：`time / you / poki / plan([PlanStep]) / note(ChatNote) / step(String, ok: Bool?) / request / question(ChatQuestion) / answer / browser(BrowserVisit) / card(ResultCard)`。**没有工具调用条目、没有 shell 条目**。
- **输入区**：`ComposerInputView`（`ChatView.swift:1526`）：底部胶囊里 `plus`、`CapsuleField`、右侧 `HStack{听写/麦克风、modeButton、mainButton}`，以及 `modelButton`（聚焦时显示）；`ComposerLayout` 测宽排版。build 6 新加：`ChatMode`（`ChatMode.swift`，键 `chat.mode`，默认 automation）与 `modeButton`（`ChatView.swift:2023`）——互斥菜单「在 iOS 里执行自动化 / 在沙箱里处理用户提出的问题」，`@AppStorage(ChatMode.key)` 持久化。
- **沙盒**：`ChatModel.performCall` 的 `case "shell"` → `await LinuxSandbox.shared.run(session:command:timeout:)` → 结束后一次性返回 `PokiCore.ToolAnswer(text: output, isError:…)`；`LinuxSandbox.run(session:command:timeout:onLine:)` 已有 `onLine:` 回调（`LinuxSandbox.swift:121`）、`LinuxShellExecutor.run(... onLine:onSpawn:)` 逐行回调（`LinuxShellExecutor.swift:39-83`），但**聊天路径没传 `onLine:`，所以目前无流式显示**。`LinuxSandbox` 并发上限 3、完成后按 64KB（头 32KB+尾 32KB）截断；`LinuxShellExecutor` 逐行输出 stderr 合并、非零退出码附注。
- **breaking**：无 tab 壳层、无 Console/Files 房间、无工具调用可见卡片、无 ANSI 解析。其余：审批/提问卡（显示在 composer 上方，`ChatView.swift` 注释）、`HomeBackdrop`、`PokiFlight`、`TalkBars`、Deep-link 搜索等保持不变。

## 3. 新主界面设计（效仿 nanoMuse）

### 3.1 信息架构（建议：3 个标签 + 抽屉）

| 标签 | 图标（SF Symbol） | 内容 | 说明 |
| --- | --- | --- | --- |
| **Chat**（默认） | `bubble.left` / `.fill` | 主会话（当前会话）+ 首页空态（`HomePage` 保留）+ transcript + composer + 模式按钮 | 固定主会话；侧会话仍在抽屉/列表 |
| **Console**（新） | `terminal` | 本会话 Linux 沙盒的命令行流（实时流式） | **核心适配**：所有 `.sandbox` 命令记录的完整流/历史 |
| **Files**（新，Phase 3） | `folder` | 会话沙箱工作区与附件（`/var/poki/workspace`、`attachments`）的只读浏览 | 借鉴 nanoMuse 的 Library/FileBrowser；可后置 |

- 右上 `•••` 菜单与抽屉继续放：新对话、搜索、设置、模型、更新等既有入口。
- 宽屏（iPad 横屏/Stage Manager，Poki `TARGETED_DEVICE_FAMILY 1,2`）：建议 Phase 2 之后以左侧 sidebar 代替底栏（可先不做，作为开放项）。
- **tab 选中态不持久**（每次启动回 Chat），与 nanoMuse 的 `@State tab` 一致；`chat.mode`（自动化/沙箱）仍然持久。

### 3.2 新 `ChatShell` 布局（替换 `ChatView` 顶层）

```text
ChatShell (ZStack, alignment: .bottom, geometry 参考)  // 仿 NanoMuseHomeView.roomsAndDrawer
├─ ZStack:
│   ├─ chatLayer   // 现有 ChatView 内容 + 首页 HomePage，始终挂载，tab == .chat 才 opacity 1 / 可点
│   │    └─ .environment(\.pokiBottomOverlay, bottomBarHidden ? 0 : ShellBar.height)
│   ├─ consoleLayer (tab == .console)  // ConsoleRoom
│   └─ filesLayer   (tab == .files)    // Phase 3, FilesRoom
├─ 浮层 ShellBar（底部浮玻璃胶囊，见 3.4），tab 切换 + 选中指示器（matchedGeometry）
└─ overlay: Drawer（左侧滑出，遮罩 0.35），仿 NanoMuseDrawer
```

- `chatLayer` 内把现有 `ChatTopBar` 替换为**浮层头部**（3.3）；首页仍由 `ChatView` 负责（`home` 为真时显示 HomePage + 现有 `HomeMotion`）。
- **Composer 站位**：沿用 nanoMuse 的 `nmBottomOverlay` 手法——`chatLayer` 保持全高，composer 列底部加 `ShellBar.height` 的 padding（而不是把底栏当 safeAreaInset 吃掉）；消息行继续从 composer 列和底栏下面滚过（底栏毛玻璃模糊背后内容）。房间（Console/Files）用 `safeAreaInset(.bottom)` 留出底栏高度。键盘弹出时隐藏底栏（`bottomBarHidden`），composer 回到键盘上方。
- 现有 composer 内部结构（`plus / CapsuleField / 听写 / modeButton / mainButton / modelButton`）不动；只调整外层容器与底部间距（`ComposerLayout` 不变）。

### 3.3 浮层头部（仿 `NanoMuseMuseHeader`）

- 左侧：**抽屉圆钮**（原会话列表按钮的视觉，改为 drawerDisc，点开 3.5 的 Drawer）。
- 中间：**Poki 头像 + 名称 + 一行状态**。状态行复用 `ActivityWords.local`/现有状态词，空闲时显示当前模型名（可选，`AppStorage` 开关默认开）；处理中显示当前阶段（例如「沙盒运行: <命令首行截断>」/「正在看屏幕」），等待审批/提问显示对应提示——替换当前顶栏的静态标题效果。
- 右侧：**••• 圆钮菜单**（新对话、设置、模型、更新等），沿用现有菜单项。
- 呈现：`safeAreaInset(.top)` + 高度 env 让消息从头部下滚过；头部背景用 Poki 背景色的**渐隐 scrim（非 blur、无分隔线）**；`reduceMotion` 时无位移动画。

### 3.4 浮玻璃胶囊底栏（仿 `NanoMuseBottomBar`）

- 几何（沿用 nanoMuse 的常量，按 3 个标签等比）：槽高 46、`pillPadding` 6、距安全区底 `bottomGap` 12、左右 `inset` 16、最大宽 420（与 composer 同宽）；三个槽等分宽度。
- 材质：与现有 composer/胶囊同一套毛玻璃材质 + 1pt 细边（Poki 现有 glass 风格优先，不引入新主题色）。
- 图标 only：Chat `bubble.left`、Console `terminal`、Files `folder`；选中为 `.fill` + ink 指示胶囊（浅色黑、深色白），未选中描边灰；点当前非 Chat 标签不变；`sensoryFeedback(.selection)`；VoiceOver label 用本地化名（“对话/控制台/文件”）。
- 可见性：键盘/聚焦输入时隐藏（`bottomBarHidden`）；输入框展开时随 `keyboard` 动画收起。
- 切换动画：房间 `opacity` 0.15s；`reduceMotion` 时不做位移动画。

### 3.5 左侧抽屉（仿 `NanoMuseDrawer`）

- 宽 `min(320, 窗口宽×0.82)`；左侧滑入 + 0.35 黑遮罩；左滑 <-60pt 关闭；`reduceMotion` 淡入；`.easeInOut(0.22)`。
- 内容：顶部「主会话」入口（回到 chat tab）；会话搜索框（按标题/末条消息过滤）；侧会话列表（沿用 Poki 现有 `SessionStore` 列表与搜索跳转）；底部入口：新对话、设置、升级/更新（沿用现有入口）。
- 备注：Poki 目前 `openThreads` 已打开会话列表（iPhone 抽屉）；本设计把这个入口移到头部左侧圆钮，并把列表放进左侧滑出抽屉以与 nanoMuse 一致。

### 3.6 命令行流式输出显示（**适配核心**）

#### 3.6.1 数据模型（建议新增，Codable）

```swift
struct SandboxCommand: Codable, Equatable, Identifiable {
    var id: UUID
    var command: String                  // 用户/模型给的原始命令文本
    var cwd: String                      // "/var/poki/workspace"（或回退 /root 时实际值，见现有脚本：mkdir -p /var/poki; cd /var/poki/workspace || cd /root）
    var startedAt: Date
    var endedAt: Date?
    var status: Status                   // running / succeeded / failed / timedOut / cancelled / interrupted
    var exitCode: Int32?                 // 结束时才有
    var duration: TimeInterval?
    var output: String                   // 已收到的输出（行合并、ANSI 处理后的可直接显示文本）
    var rawTail: String?                 // 可选：未处理的尾部片段（行未闭合缓冲）
    var truncated: Bool                  // 存储超过上限被截断
    var storedBytes: Int                 // 持久化上限计数
    enum Status: String, Codable { case running, succeeded, failed, timedOut, cancelled, interrupted }
}
```
- 存入会话条目：`ChatEntry.Kind` 新增 `case sandbox(SandboxCommand)`（`ChatModel.swift` 现枚举 18-42 行）；随会话 `Codable` 持久化，兼容旧存档（解码未知 kind 的处理需检查现有 Codable 实现）。
- **持久化策略**（建议）：每条命令输出每会话保留头 32KB + 尾 32KB（与现有 `LinuxSandbox` 64KB 截断一致），超出部分置 `truncated=true`；会话加载时 `.sandbox` 条目按序恢复。
- Console 房间的数据 = 当前会话所有 `.sandbox` 条目按时间排序；实时更新同一条记录。

#### 3.6.2 流式管线（现有回调已具备）

- `ChatModel.performCall` 的 `case "shell"`（现为等待 `await LinuxSandbox.shared.run(session:command:timeout:)` 后一次性返回）：改为：
  1. 生成 `SandboxCommand` 并插入 `entries`（`.sandbox` 条目，位置在 `.you` 之后 / 当前运行组内），`add` 逻辑复用；
  2. 调 `LinuxSandbox.shared.run(session:command:timeout:onLine:)`（`LinuxSandbox.swift:121` 已存在的参数）——`onLine` 在主线程外被逐行调用；用**合并节流（约 10–15Hz 或每 32–64ms 一次 + 结束时 flush）**更新 `SandboxCommand.output` 并 `entries[i].kind = .sandbox(cmd)`；
  3. `onSpawn`（`LinuxShellExecutor.swift:46` 已有 `onSpawn:`；如 `LinuxSandbox.run` 未暴露 pid，需加一个参数）拿到 pid → 关联 cancel；现有 stop/cancel 调用 `LinuxSandbox.cancel(session:)`（Swift 层已有）后把状态置 `.cancelled`；
  4. 结束：`exitCode`、`timedOut`、`duration` 写入；状态 `succeeded/failed/timedOut`；返回给模型的 `ToolAnswer`（text、isError）**保持现状不变**（模型看到的仍是被 `LinuxSandbox` 截断后的 64KB 文本）。
- 并发：`LinuxSandbox` 上限 3 条；每条命令独立条目/卡片，按发起顺序排；同时最多 3 张卡片 running。
- 每行同时流：stderr 合并（如现状）。ANSI 在**显示层**处理（不污染给模型的文本）。
- interruption（app 被杀/切后台挂起）：`.running` 条目在会话恢复或下次加载时若 `endedAt==nil` → 标 `interrupted`（文本提示“上次运行被中断”）。

#### 3.6.3 显示样式（会话内联卡 + Console 房间 + 全屏详情）

**A. 会话内联 `SandboxCommandCard`（在 Chat tab 中）**
- 头部：状态点（运行中脉冲/spinner；成功绿、失败红、超时橙、取消灰）+ `$` + 命令（等宽 `.system(.footnote, design: .monospaced)`，最多 2 行、超出省略；tap → 复制）；右侧：运行中显示计时 `+12s`，结束显示 `exit 0`（绿）/`exit N`（红）与耗时（`.caption2` 等宽）。
- 输出区：等宽（`.system(.caption, design: .monospaced)`），默认显示**最后 12 行**（用户可展开内联到更多/收起）；行前无行号；stdout 主色 `.label`、stderr 红（保留）；空白/控制字符清理；每行单行软换行（`lineLimit(nil)` + `fixedSize(horizontal:false, vertical:true)`）以免横向滚动破坏可读性。
- 运行中：自动跟随最后一行（如果用户上滑查看较早内容，则暂停跟随并显示“↓ 跳到最新”小按钮；点击回到底部恢复跟随）。停止按钮复用现有主按钮（运行中为停止样式）+ 卡片头可选“取消”小按钮。
- 结束折叠态：显示最后 12 行 + 脚注 `已截断（原输出 120 KB，显示 64 KB）` / `已超时（300s）` / `已取消`。
- 点卡片（头部以外）或“展开” → `SandboxCommandDetail` 全屏 sheet（`.presentationDetents([.large])` 或导航 push）。
- 空/无命令时（自动化模式或其他工具）：不显示此卡；仅 `shell` 调用出现该卡。

**B. Console 房间（`tab == .console`）**
- 头部：房间名「Console」+ 当前会话标题（沿用会话名）+ 右侧菜单（清空本会话记录视图? 不删数据 / 打开当前工作区入口）；顶部或空态展示当前工作区路径 `/var/poki/workspace`（只读文本）。
- 内容：当前会话所有 `SandboxCommand` 的纵向记录流（最新在下，倒序加载/尾随）；每条即上面的卡片（但可展开 inline 查看完整，或点开详情）。
- 实时：`running` 命令在顶部/尾部固定显示，等宽行流式追加；等待输入为空时看历史；空状态文案：「沙箱命令会显示在这里。在对话中输入请求并选择“沙箱”模式，模型会在本机 Linux 环境中运行命令。」；另提示“1–3 并发命令按顺序显示”。
- 复制：长按/菜单复制命令、复制全部输出；`TextSelection` 允许在详情中拖选。
- 清理：`Console` 只展示，不提供删除数据（与 ChatEntry 同生命周期，随会话删除）；可加“折叠全部”。

**C. 全屏详情 `SandboxCommandDetail`（仿 nanoMuse Coding 详情 sheet 的 Section 结构）**
- Section「Command」：等宽可选命令；`Exit code: N` / `Timed out after 300s` / `Cancelled` / `Running…`；耗时、cwd。
- Section「Output」：完整已接收输出（等宽可选，文本可选 + 分页/按行 LazyVStack 渲染以容纳长输出）；截断提示 `已截断（显示前/后 32KB）`；运行中实时追加。
- 工具条：按钮「复制命令」「复制输出」「在 Console 打开」（若从 Chat 进入）。

**D. ANSI 处理（显示层）**
- `ANSIText`（新文件）：仅解析 SGR（`ESC[...m`）颜色/粗体，映射：默认、红、绿、黄、蓝、品红、青、白、亮色 → 语义色（主色/`Tint` 现有色/`Color(.systemRed)` 等，深浅色可读）；`reset`；粗体用 `.fontWeight(.semibold)`。
- 其它 CSI/OSC（光标移动、清屏、标题、超链接）**忽略序列本身**，只保留可见文本；`\r` 回车覆盖（行尾重写）、`\b` 退格（简单实现：覆盖前一字符）、`\t` 展开 8 列；NUL 与不可打印控制字符丢弃；UTF-8 非法字节替换 U+FFFD。
- 只做显示，不变更给模型的文本。
- 行解析器单独可测（`PokiTests` 单测：颜色、CR 覆盖、tab、控制字符、截断）。

#### 3.6.4 状态与头部联动
- 头部状态行：`running` 时显示「沙箱运行中：<命令首行截断>」；同时刻只在当前会话展示；`Console` 房间也显示同一状态。
- Live Activity 暂不改（后续可选，仿 nanoMuse 的 “Shell” 映射）。

### 3.7 Files 房间（Phase 3，可选）
- 浏览 `Application Support/Poki/LinuxSessions/<sid>/workspace` 与 `attachments`、以及 `/var/poki` 下已挂载目录（只读列表 + 文件预览 / 图片）。
- 可借用 nanoMuse 的 `FileBrowserView` 的层级浏览思路（注意：其路径是 rootfs 的宿主机路径 `RootfsManager.shared.dataPath` 下 `var/minis`）；Poki 对应为 `LinuxSandbox` 的会话目录。
- 不提供写入/删除；会话文件随会话删除。

### 3.8 设计 token 与规范（沿用 nanoMuse 常量 + Poki 现有风格）

| 项 | 取值 |
| --- | --- |
| 底栏槽 | 高 46，`pillPadding` 6，三槽等分 |
| 底栏位置 | 距安全区底 12，左右 inset 16，最大宽 420（= composer 宽） |
| 顶部浮层 | `safeAreaInset(.top)` + 高度 env `pokiTopOverlay`，背景画布色渐隐 scrim、无分隔线 |
| 抽屉 | `min(320, 宽×0.82)`，遮罩黑 0.35，左滑 -60 关闭，0.22s easeInOut |
| 命令/输出字体 | `.system(.footnote/.caption, design: .monospaced)`，exit code/耗时 `.caption2` monospaced |
| 内联输出 | 默认最后 12 行；自动跟随底部（上滑暂停，显示“跳到最新”） |
| 动效 | 房间切换 opacity 0.15s；底栏显隐 0.2s；`reduceMotion` 全部退化为 opacity |
| 颜色 | 只复用 Poki 现有 `Tint`/系统语义色，不新增主题 |
| 本地化 | 新文案全部入 `Localizable.xcstrings`（en + zh-Hans + zh-Hant） |
| 可访问性 | 每个控件有 `accessibilityIdentifier`（如 `shell.tab.console`、`sandbox.card.<id>`、`sandbox.detail.output`）；卡片状态有 accessibility label/value |

### 3.9 代码落点（拟，实施时确认）

| 文件 | 改动 |
| --- | --- |
| 新增 `Poki/Chat/Shell/ChatShell.swift` | 顶层 `ChatShell`：`ShellTab`（.chat/.console/.files）、底栏 `ShellBar`、tab 状态、房间切换、抽屉 overlay |
| 新增 `Poki/Chat/Shell/ChatHeaderOverlay.swift` | 浮层头部（抽屉钮、Poki 头像+名+状态、••• 菜单）、状态行计算 |
| 新增 `Poki/Chat/Shell/ChatDrawer.swift` | 左侧抽屉（主会话、搜索、会话列表、新对话、设置入口） |
| 新增 `Poki/Chat/Sandbox/SandboxCommand.swift` | `SandboxCommand` 模型（Codable、状态枚举、持久化截断策略） |
| 新增 `Poki/Chat/Sandbox/SandboxCommandCard.swift` | 内联命令卡（运行/结束/折叠/跟随/取消/复制） |
| 新增 `Poki/Chat/Sandbox/SandboxCommandDetail.swift` | 全屏详情 sheet（Command/Output/元信息/截断） |
| 新增 `Poki/Chat/Sandbox/ConsoleRoom.swift` | Console 房间（本会话命令流、空态、实时） |
| 新增 `Poki/Chat/Sandbox/ANSIText.swift` | SGR 解析/颜色映射/CR/tab/控制字符处理 → AttributedString |
| 新增 `PokiTests/SandboxConsoleTests.swift` | ANSI 处理、截断、状态机、持久化 round-trip |
| 修改 `Poki/Chat/ChatView.swift` | 抽出首页/transcript 到可被 `ChatShell` 承载；`ChatTopBar` 换成浮层头部；composer 列加底栏 overlay env；新增 `pokiBottomOverlay` 环境值；保留 `HomeMotion`/`PokiFlight`/`HomeBackdrop` |
| 修改 `Poki/Chat/ChatModel.swift` | `ChatEntry.Kind` 加 `.sandbox(SandboxCommand)`；`performCall` shell 分支流式（onLine/onSpawn/throttle）；取消/停止联动；持久化兼容解码；`entries` 更新路径 |
| 修改 `Shared/Localizable.xcstrings` | 新增标签/空态/status/提示等文案（en/zh-Hans/zh-Hant） |
| 可选修改 `Poki/Linux/LinuxSandbox.swift` | `run(...)` 增加 `onSpawn`（若未暴露）与确保 `onLine` 在主线程外回调的文档注释 |

## 4. 分阶段实施（建议）

| 阶段 | 内容 | 验收（可在本机验证的部分） | 粗估 |
| --- | --- | --- | --- |
| **P1 流式核心** | `SandboxCommand`、ANSI 解析、shell 分支流式（onLine 节流 + onSpawn/cancel）、内联卡、全屏详情、单测 | 单测通过（ANSI/截断/状态/round-trip）；xcodebuild 成功；包内含标记 | 4–6 人日 |
| **P2 壳层** | `ChatShell` 3 标签、浮玻璃底栏、浮层头部（状态行）、左侧抽屉、composer 列站位（overlay env）、房间切换动画 | 构建成功；包内容校验；交互逻辑静态检查 | 4–6 人日 |
| **P3 Files 房间 + 打磨** | 工作区/附件只读浏览；可访问性、动态字体、reduce-motion、本地化补全 | 构建成功；l10n 审计 | 3–5 人日 |
| **P4 收尾** | 真机走查（需用户设备）、文档、发布 | 用户真机确认 | — |

（以上工时为粗估，未经实施验证。）

## 5. 需要你敲定的选项（默认按「建议」执行）

1. **标签集合**：建议 **Chat / Console / Files** 三个（v1 = P1+P2 先上 Chat+Console，Files 在 P3）；也可缩为 2 个（Chat / Console）。
2. **首页去留**：建议 `HomePage` 保留为 Chat 标签的空态（首条消息后收起），首页也显示底栏。
3. **底栏形态**：建议图标 only 的浮玻璃胶囊、与 composer 同宽（≤420）、键盘弹出时隐藏；宽屏 sidebar 可延后。
4. **内联卡默认行数**：建议最后 12 行（展开/详情看全部）。
5. **Console 是否只读**：建议 v1 只读（展示当前会话的命令流与历史）；自由输入终端作为后续可选。
6. **持久化**：建议每条命令随会话保存输出头 32KB+尾 32KB（超出截断标记），跨重启恢复；`running` 但无 `endedAt` 的标 `interrupted`。
7. **ANSI**：建议只支持 SGR 颜色/粗体（不做完整 VT 终端仿真）。
8. **Console 的数据范围**：建议只显示当前会话；跨会话汇总放到抽屉里的会话级入口之后再说。

## 6. 证据索引

| 主题 | 源文件 |
| --- | --- |
| 五标签枚举 | `nanoMuse/android/src/ios/NanoMuse/NanoMuseShell.swift:37-70` |
| 主界面壳层与房间/抽屉布局 | 同文件 `:77-175`（Root）、`:245-340`（MainChat）、`:358-660`（HomeView）、`:419-478`（roomsAndDrawer）、`:742-800`（chatLayer）、`:917-940`（roomLayer） |
| 浮底栏 | 同文件 `:1059-1140` |
| 头部浮层宿主 | 同文件 `:1253-1275`；`NanoMuseChrome.swift` `NanoMuseLiveHeader`/`NanoMuseStillHeader` |
| 左侧抽屉 | 同文件 `:1312-1400`（及后续） |
| 内容从 composer/底栏下滚过 | `NanoMuseChatModifiers.swift:32-40`、`:97+`（`NanoMuseComposerHost`） |
| 五标签与浮胶囊说明 | `nanoMuse/docs/app.md`「What is on the screen」 |
| 工具调用 chips / artifact / 审批卡 | `nanoMuse/docs/app.md`「Chat」 |
| Coding 时间线：命令/输出/详情 | `NanoMuseCodingTimeline.swift:11-46`（模型）、`:177-198`（行）、`:303-369`（详情） |
| 终端 ANSI 参考 | `android/src/ios/iSH/Terminal/ANSIParser.swift` 等 7 文件 |
| shell 命令历史/Live Activity | `Agent/ISH/ShellCommandRingBuffer.swift`、`Agent/Background/AgentLiveActivityManager.swift:306,322` |
| Poki 主界面即 ChatView | `native/ios-app/Poki/Chat/ChatView.swift:1-8`；`HomeView.swift:1-9`（HomeMotion） |
| Poki 顶栏 | `ChatView.swift:199`（`ChatTopBar(...)`） |
| Poki transcript/entry 类型 | `ChatView.swift:780`（`ChatTranscript`）；`ChatModel.swift:17-42`（`ChatEntry.Kind`） |
| Poki 输入区 | `ChatView.swift:1526`（`ComposerInputView`）、`:2023`（`modeButton`） |
| Poki 模式（build 6） | `ChatMode.swift`（键 `chat.mode`、默认 automation） |
| Poki 沙盒 API 与流式回调节点 | `LinuxSandbox.swift:121`（`onLine`）；`LinuxShellExecutor.swift:39-83`（`onLine`/`onSpawn`）；`ChatModel.swift` `performCall` 的 `case "shell"` |
| 构建链（实施时） | `20261216_v1/scripts/wsl-build.sh`：`sync → assets → stubcodex → xcodegen → xcodegen2 → build3` |

## 7. 实施记录（2026-12-17，3.0 build 7）

- 已按本设计在 `native/ios-app` 落地（多智能体协同：sandbox-core / sandbox-ui / shell-chrome + lead 集成）。落点见 `docs/freefall-poki.md` §22、`docs/github-updates.md` 3.0 build 7 验证记录。
- 实际取舍：① 浮层头部中栏沿用 `PokiHead`（保持 PokiFlight 的 `picturePlace(.top)` 锚点与名称菜单），右侧 `•••` 菜单项为“新对话 + Outfits”（复用既有键）；② 三标签浮胶囊 `ShellTabBar` 位于 composer 下方、随 `writing`（键盘）隐藏，内容滚过顶部依赖 iOS 26 的 `safeAreaBar`/软滚动边缘（iOS < 26 为安全区 inset）；③ Files 房间用 `PokiFsRouter` 的 host 目录做只读列表/进入/预览（文本≤64KB、图片、其它仅信息），刷新按 `sessionID|path`；④ `ANSIText` 中 SGR 30/90（黑）忽略不改色；卡片输出为 executor `onLine` 原始行（最终 `(exit code: N)` 等附注不进卡片，由状态/徽标表达）。
