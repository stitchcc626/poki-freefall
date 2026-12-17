# Poki AI 技能（Skill）与插件（Plugin）体系

适用版本：Poki iOS（Swift 5 / iOS 18）。实现位置：`Poki/Skills/`、`Poki/Plugins/`、`PokiTests/SkillPluginTests.swift`。本文说明与 DeepSeek Harness（dsh）技能/插件格式的兼容范围、对外 API、lead 集成点与已知限制。

## 1. 做了什么

- `SkillLibrary`（`Poki/Skills/SkillLibrary.swift`）：解析、扫描、安装（URL / 文件 / 粘贴 / 创建）、启停、编辑、删除 `SKILL.md`；按任务匹配技能并生成提示词注入段。内置 2 个只读技能（`task-checklist`、`concise-writing`）。
- `SkillFrontmatter`（`SkillFrontmatter.swift`）：YAML 子集 front matter 解析器（标量、引号、行内列表、短横线列表、嵌套 map 拍平为 `parent.child`、块标量 `|` / `>` 及 chomping 标记）。
- `ZipExtract`（`ZipExtract.swift`）：极简 ZIP 读取器（stored + deflate，经 Compression 框架原始 inflate），拒绝加密条目、ZIP64、绝对路径与 `..` 路径穿越，限制 1000 条目 / 40 MB 解压总量。
- `PluginManager`（`Poki/Plugins/PluginManager.swift`）：扫描与解析兼容 dsh 的插件清单，安装（URL / 文件 / 粘贴 / 创建 / 目录 / ZIP 包）、启停、删除；把启用且健康的插件工具注册为 `ToolSpec`；`callTool(name:arguments:)` 分发调用并返回 `PokiCore.ToolAnswer`。
- `PluginRuntime`（`PluginRuntime.swift`）：JavaScriptCore 运行时；每个插件独立 `JSContext` 与串行队列；受控宿主 API `host.log` / `host.storage` / `host.notify` / `host.now` / `host.randomUUID` / `host.plugin`；`ctx.tools.register` 注册工具；同步错误、超时（默认 10 秒）、缺 handler、保留名冲突等全部显式报错。
- `SkillsPluginsView`（`Poki/Skills/SkillsPluginsView.swift`）：技能 / 插件管理界面（分段切换、列表、详情、开关、创建、粘贴、URL 安装、文件导入、删除、插件工具试运行、最近日志）。

## 2. SKILL.md 格式与 dsh 兼容性

dsh 技能（已核对本机 `~/.dsh/skills/*/SKILL.md`、`~/.dsh/profiles/desktop/node_modules/dsh-deep-ptc-mode/skills/*/SKILL.md`）的实际结构：

```markdown
---
name: poki-freefall-release
description: 一句话说明技能用途与触发场景（可多行折叠）。
---

# 标题

Markdown 正文（步骤、表格、示例、已知坑）。
```

Poki 的 `SkillDocument` 读取并映射：

| SKILL.md 字段 | 处理 |
| --- | --- |
| `name`（必填） | 规范化为小写字母/数字/连字符（dsh 惯例），最长 64；非 ASCII 名称回退为哈希后缀；与内置技能重名时加 `-custom` |
| `description`（必填） | 存为 `summary`，用于匹配与提示词 |
| 正文 | 存为 `body`，匹配命中后原样注入（上限 6000 字符，超出截断并标记） |
| `triggers`（可选扩展） | 词/短语命中任务文本时加分（dsh 无此字段，Poki 扩展） |
| `allowed-tools` / `allowed_tools`（可选） | 逗号分隔列表，仅展示与保存，不强制 |
| 其他字段（`license`、`metadata.*` 等） | 解析但不持久化（编辑保存后不写回） |
| 多文件技能（`references/`、`scripts/`） | ZIP 安装时随 `SKILL.md` 一并保留在同目录，但模型不会自动读取这些附件 |

存储：`Application Support/Poki/Skills/<id>/SKILL.md`，根目录 `.poki-skills.json` 记录禁用列表和来源/时间元数据。内置技能不落盘，只读。

匹配算法（`matchedSkills(for:limit:)`）：任务文本与技能 name / description / body / triggers 做 token 重叠打分（ASCII 单词去停用词 + 中文相邻字二元组），名称完整命中 +8，trigger 子串命中 +5，name token 命中 +3，description token +1.5，body token 最多 +3；总分 > 2 才入选，取前 `limit`（默认 3）个。禁用或校验失败的技能不参与匹配。

## 3. 插件清单格式与 dsh 兼容性

dsh 的真实插件是 npm 包（已核对本机 `dsh-deep-ptc-mode/package.json` 与 dsh-doc 的 `references/host-plugin.md`）：`name` / `version` / `description` / `type: "module"` / `exports` / `main` / `files` / `engines.dsh` / `dsh.bundle.patch` / `cordis.patch.yml`；Host 入口导出 `apply(ctx, config)`，另有 `locale/*.json`、`icon`、`docs/DETAIL.md` 等展示资源。

Poki 的 `PluginManifest` 解析形态（`package.json`，也接受 `plugin.json` / `poki-plugin.json`）：

```json
{
  "name": "@scope/hello-plugin",
  "version": "1.0.0",
  "description": "What the plugin does",
  "type": "module",
  "main": "index.js",
  "exports": { ".": "./index.js" },
  "engines": { "dsh": ">=0.3.0" },
  "dsh": { "bundle": { "patch": "./cordis.patch.yml" } },
  "poki": {
    "entry": "index.js",
    "description": "Optional override",
    "config": { "key": "value" },
    "tools": [
      { "name": "hello_echo", "description": "Echo text back.",
        "parameters": { "type": "object", "properties": { "text": { "type": "string" } }, "required": ["text"] } }
    ]
  }
}
```

- 识别 dsh 字段：`name`、`version`、`description`、`main`、`exports["."]`（字符串或 `import/default/require/node`）、`engines.dsh`、`dsh.bundle.patch`、`type`、`keywords`（`dsh-plugin`）。存在 `dsh` / `dsh.bundle.patch` / `keywords: ["dsh-plugin"]` 时标记 `isDSHShaped`，界面显示 DSH 徽标。
- 工具与入口扩展放在 `poki` 节（也接受 `dsh.poki`）：`entry`、`tools`、`config`、`description`。没有 `poki` 时回退到 `main` / `exports` / `index.js` 与顶层 `tools`。
- 展示资源（`locale/*.json`、`icon`、`docs/DETAIL.md`）被忽略，不参与执行。
- 清单里的 `tools` 若声明了某工具，运行期必须由脚本注册同名 handler，否则报 `missingHandler`（状态 Incompatible）。

### 3.1 插件脚本写法

JavaScriptCore 不支持 ESM。`PluginRuntime.preprocess` 会：去掉 `export` 关键字（`export function apply` → `function apply`；`export default X` → `var __poki_default = X`；删除 `export { ... }` 行）；遇到 `import ...` / `export * from` 直接抛 `unsupportedSyntax`（Incompatible，提示“ES module imports are not supported on iOS”）。`require(name)` 存在但在调用时抛出清晰错误。`type: "module"` 的包按脚本处理后仍可运行。

支持三种工具注册方式：

1. dsh 风格：`function apply(ctx, config) { ctx.tools.register(spec, handler); }`（或 `module.exports.apply` / `export default` 对象的 `.apply`）。`apply` 必须同步注册工具（返回 Promise 不支持）。
2. 全局 `tools` 对象（或 `module.exports.tools`）：`var tools = { my_tool: function (args, ctx) { return "..."; } }`；自动生成通用 schema（`{"type":"object","properties":{}}`，`additionalProperties` 不限制）。工具名需匹配 `^[a-z][a-z0-9_]{1,47}$`。
3. 省略 `poki.tools` 时，以 `ctx.tools.register({name, description, parameters}, handler)` 传入的 spec 为准；清单与脚本同时声明同名工具时，清单的 description/parameters 优先。

handler 签名 `handler(args, ctx)`：`args` 是解析后的参数对象；返回字符串原样作为工具结果，返回对象/数组则 `JSON.stringify`，返回 `undefined/null` 为 `"OK"`，返回 Promise 报错“Async (Promise) tool handlers are not supported”。同步 `throw` 的 `e.stack` 作为错误结果返回（`isError = true`）。单次输出上限 20,000 字符，超出截断；参数上限 100 KB；脚本上限 512 KB；加载等待 5 秒，工具超时 10 秒。

### 3.2 受控宿主 API

| API | 行为 | 限制 |
| --- | --- | --- |
| `host.log(level, message)` / `host.log(message)` | 写入插件日志（内存环形缓冲，200 条），详情页“最近日志”可见 | 不落盘 |
| `host.storage.get(key)` | 返回 JSON 值；不存在为 `undefined` | key ≤128 字符 |
| `host.storage.set(key, value)` | 持久化 JSON 值（Application Support/Poki/PluginStorage/<id>.json） | 200 个 key，单值 ≤64 KB，值必须可 JSON 序列化 |
| `host.storage.remove(key)` / `host.storage.keys()` | 删除 / 列出 key | 同上 |
| `host.notify(title, body)` | 主线程投递本地通知（`UNUserNotificationCenter`），并发出 `Notification.Name("PokiPluginNotice")`，userInfo 带 plugin/title/body | 未获通知授权时系统不显示；不弹授权框 |
| `host.now()` | ISO 8601 时间字符串 | — |
| `host.randomUUID()` | UUID 字符串 | — |
| `host.plugin` | `{id, name, version}` | 只读值副本 |

`ctx` 还包含 `ctx.tools.register`、`ctx.log`、`ctx.storage`、`ctx.notify`、`ctx.plugin`、`ctx.config`（清单 `poki.config`）、`ctx.logger.info/warn/error/debug`。未提供的 dsh/Cordis API（`ctx.on`、`ctx.effect`、`ctx.inject`、`inject` 等）调用时会抛 TypeError，状态显示 Failed 并保留原始错误文本；声明了 `dsh.bundle.patch` 的包在详情页额外给出“Cordis lifecycle APIs ... not available on iOS”提示。

### 3.3 兼容性矩阵

| 能力 | 状态 |
| --- | --- |
| SKILL.md YAML front matter（`name`/`description`/`allowed-tools`、块标量、列表、嵌套 map） | 支持 |
| dsh 技能目录 `~/.dsh/skills/<name>/SKILL.md` 导入 | 支持（单文件或 ZIP） |
| `triggers` 扩展字段 | Poki 扩展，dsh 忽略 |
| 技能附件（references/scripts）保留 | 支持（ZIP）；模型不自动读取 |
| dsh 形态 package.json（`name/version/description/main/exports/engines.dsh/dsh.bundle.patch`） | 解析并识别 |
| 纯 JS 的 `apply(ctx, config)` 插件（用 `export` 语法、无 import） | 支持（重写 export 后运行） |
| `ctx.tools.register` / 全局 `tools` 对象 | 支持 |
| `host.log / host.storage / host.notify` | 支持 |
| `import` / `require` / npm 依赖 | 不兼容，明确报错 |
| Cordis 生命周期（`ctx.on`、`ctx.effect`、`inject`、`cordis.patch.yml` 的配置行） | 不兼容，明确报错/提示 |
| 插件提供 Client UI / locale / icon / DETAIL 文档 | 忽略（不使用） |
| 异步（Promise）工具 handler、后台事件 | 不支持，明确报错 |
| 插件网络访问（fetch/http） | 未提供（无 `host.fetch`） |
| 多插件工具重名、与 Poki 内置工具重名 | 后加载插件状态 Failed 并说明冲突 |

## 4. 存储位置

- 技能：`Application Support/Poki/Skills/<id>/SKILL.md`；状态 `.poki-skills.json`。
- 插件：`Application Support/Poki/Plugins/<id>/package.json + 入口脚本`；状态 `.poki-plugins.json`；存储 `Application Support/Poki/PluginStorage/<id>.json`。
- 两者都在 Application Support（会被 iCloud 备份，但不出现在“文件”App 的 Documents 中）。

## 5. 对外 API（lead 集成用）

### 5.1 SkillLibrary

```swift
@MainActor @Observable final class SkillLibrary {
    static let shared: SkillLibrary
    private(set) var skills: [SkillDocument]
    private(set) var loadError: String?

    init(root: URL, builtIns: [SkillDocument] = [])   // 测试/自定义目录

    func reload()
    func skill(withID id: String) -> SkillDocument?
    @discardableResult func installFromText(_ text: String, source: SkillSource = .pasted) throws -> SkillDocument
    @discardableResult func installFromFile(_ url: URL) throws -> [SkillDocument]
    @discardableResult func installFromURL(_ url: URL) async throws -> [SkillDocument]
    @discardableResult func installArchive(data: Data, source: SkillSource) throws -> [SkillDocument]
    @discardableResult func create(name: String, summary: String, body: String, triggers: [String] = [], allowedTools: [String] = []) throws -> SkillDocument
    @discardableResult func update(id: String, summary: String, body: String, triggers: [String]) throws -> SkillDocument
    func setEnabled(_ id: String, _ enabled: Bool)
    func toggle(_ id: String)
    func delete(_ id: String) throws

    func matchedSkills(for task: String, limit: Int = 3) -> [SkillDocument]
    func promptSection(for task: String, limit: Int = 3, maxCharacters: Int = 6000) -> String?
    func catalogSection() -> String?
}
```

`SkillDocument` 字段：`id, name, summary, body, triggers, allowedTools, enabled, builtIn, source, installedAt, updatedAt, directory, validationError`，以及 `markdown`（重新生成 SKILL.md）。

### 5.2 PluginManager

```swift
@MainActor @Observable final class PluginManager {
    static let shared: PluginManager
    private(set) var plugins: [PluginPackage]
    private(set) var issues: [String]

    init(root: URL, storageRoot: URL)
    func reload()
    func plugin(withID id: String) -> PluginPackage?
    func recentLogs(for id: String) -> [String]

    @discardableResult func installFromDirectory(_ directory: URL, source: PluginSource = .file, replace: Bool = false) throws -> PluginPackage
    @discardableResult func installFromFile(_ url: URL, replace: Bool = false) throws -> [PluginPackage]
    @discardableResult func installFromURL(_ url: URL, replace: Bool = false) async throws -> [PluginPackage]
    @discardableResult func installArchive(data: Data, source: PluginSource, replace: Bool = false) throws -> [PluginPackage]
    @discardableResult func installFromText(_ text: String, source: PluginSource = .pasted, replace: Bool = false) throws -> PluginPackage
    @discardableResult func create(name: String, description: String, code: String) throws -> PluginPackage
    func setEnabled(_ id: String, _ enabled: Bool)
    func delete(_ id: String) throws

    var toolSpecs: [ToolSpec]          // 启用且 ready 的插件工具
    func hasTool(_ name: String) -> Bool
    func callTool(name: String, arguments: String) async -> PokiCore.ToolAnswer

    static let reservedToolNames: Set<String>
    nonisolated static func templateCode(toolName: String, summary: String) -> String
}
```

`PluginPackage` 字段：`id, name, version, summary, directory, enabled, source, installedAt, manifest, toolDeclarations: [PluginToolDefinition], status: PluginStatus, notes: [String], isDSHShaped`。`PluginStatus`：`.ready / .disabled / .incompatible(String) / .failed(String)`。

### 5.3 lead 需要接入的位置（本次未改这些文件）

1. **Harness 提示词段**：`Poki/Chat/Harness/Harness.swift`，`taskInstructions(for:inSplitView:asking:...inSplitView:)`（`MainActor`）在 `if !brief.text.isEmpty { parts.append(brief.text) }` 之后追加：
```swift
if let skillSection = SkillLibrary.shared.promptSection(for: task) { parts.append(skillSection) }
```
（splitView 早返回分支可按需同样追加。）`Harness.taskInstructions` 已标注 `MainActor`，可直接访问 `SkillLibrary.shared` 与 `PluginManager.shared`。

2. **工具列表**（`Harness.toolSpecs(...)` 非 splitView 返回，line ~408）：
```swift
return catalogTools(...) + extra + webTools + (includeShell ? [shell] : []) + senses + [hideLiveActivity] + taskTools + PluginManager.shared.toolSpecs
```
如果 `Harness.toolSpecs` 的 `nonisolated` 调用点编译报 MainActor 隔离，给 `toolSpecs` 加 `MainActor`（所有调用点都在 ChatModel / `MainActor` 上下文）或把插件工具在 ChatModel 组装处单独拼接。splitView 分支默认不提供插件工具（splitView 的 switch 只放行固定工具名）；需要时在 `toolSpecs(inSplitView: true)` 与 `performCall` 的 splitView 白名单同步加入。

3. **performCall 分发**：`Poki/Chat/ChatModel.swift` 的 `private func performCall(_ call: ToolCall) async -> PokiCore.ToolAnswer`，在 `switch call.name` 中 `case "screen_history"` 之前、`default` 之前加入：
```swift
case let name where PluginManager.shared.hasTool(name):
    return await PluginManager.shared.callTool(name: name, arguments: call.arguments)
```
（必须在 `default` 之前；`hasTool` 只对已启用且加载成功的插件工具返回 true，不会截获内置工具或未知工具。）

4. **管理界面入口**：`Poki/Connect/SettingsView.swift` 的 `SettingsRoute` 增加 `case skillsPlugins`；`SettingsDestination` 中 `case .skillsPlugins: SkillsPluginsView()`；`SettingsHome` 的 Form 中加一行：
```swift
NavigationLink(value: SettingsRoute.skillsPlugins) { Label("Skills & Plugins", systemImage: "puzzlepiece.extension") }
```

5. **可选：插件通知接入**：监听 `Notification.Name("PokiPluginNotice")`（`PluginNotifier.noticeName`）即可在 App 内自定义展示 `host.notify`。

## 6. 验证方式与结果

- 本机（Windows 主机与 WSL `Ubuntu-22.04`）均无 `swiftc`，未能实际编译或运行 XCTest / Xcode 构建。已做静态审查：全部新 Swift 文件括号/圆括号/方括号配平检查通过；逐行核对 Swift 5 / iOS 18 API（Foundation、Observation、SwiftUI、UniformTypeIdentifiers、JavaScriptCore、UserNotifications、Compression）。
- 新增测试 `PokiTests/SkillPluginTests.swift`（17 个 XCTest 用例，`MainActor`，仅用临时目录）：front matter 解析、安装/启停/持久化/删除、创建/更新/重名、校验失败、中英文匹配与提示词注入、内置技能只读、内置重名后缀、ZIP 解包与路径穿越拒绝、ZIP 安装保留附件、插件创建/工具调用/host.storage 持久化、脚本错误与未知工具、ESM export + 清单工具、import 不兼容、缺 handler、保留名冲突、禁用/启用/删除、粘贴 JSON 与 ZIP 安装、Promise handler 报错。**这些用例尚未运行**，需在有 Xcode / swiftc 的机器上执行。
- 未验证项：真实 dsh 插件包（含 Cordis patch）的安装效果、JavaScriptCore 在 iOS 真机上的桥接行为（block 返回值、JSContext.exception 行为）、URLSession 下载安装、通知授权与显示、fileImporter 安全作用域访问。

## 7. 已知限制与风险

1. **超时无法中断 JavaScript**：JavaScriptCore 不提供中断正在执行的脚本的公开 API。工具调用超时（10s）后调用方会收到错误并释放，但卡死的脚本线程仍占用该插件的串行队列直到 App 重启；插件加载超时（5s）同理。界面与测试避免执行死循环。
2. **插件加载是同步等待**：`PluginRuntime.load()` 在主线程用信号量等待后台队列最多 5 秒；慢脚本会卡住 UI 至多 5 秒。`create` / 安装后立即 reload 时同理。
3. **无网络宿主 API**：未提供 `host.fetch` / HTTP；插件不能访问网络。需要时须在宿主侧显式新增并做权限/域名白名单。
4. **ESM 仅做语法改写**：只移除 export 关键字，不解析 import；依赖 npm 的 dsh 插件不可用，`apply` 内异步注册的工具不会被收集。
5. **技能提示词注入是匹配式**：关键词/片段的打分可能漏掉语义相关但无字面重叠的技能；未命中时不会注入。需要“总是注入”的技能可把 triggers 设得很短或由 lead 改用 `catalogSection()` 全量列出。
6. **附件不可读**：ZIP 技能中的 references/scripts 只保留在磁盘，模型见不到；除非正文引用其内容。
7. **插件工具 schema 可能被简化**：仅由 JS 注册且未在清单声明的工具使用通用空 schema（模型仍可传任意参数对象）；需要精确参数时在 `poki.tools` 中声明。
8. **存储/体积限制**：技能文件与插件包 ≤10 MB；ZIP 解压 ≤40 MB / 1000 条目；插件存储 200 key / 64 KB 每值；插件日志仅内存 200 条；插件脚本 ≤512 KB。
9. **通知**：`host.notify` 依赖用户已授予通知权限；未授权时仅发出 `PokiPluginNotice` 进程内通知。
10. **本地化**：界面文案已用英文 key；下节列表需由 lead 写入 `Shared/Localizable.xcstrings`。错误信息（SkillError / PluginError / PluginRuntimeError / PluginManifestError）为英文运行时文本，未加入本地化目录。
11. **与现有 “skills” 术语区分**：Poki 既有 `RoutineStore` / MemoryLibrary 的 “skills”（App 操作例程，由 `skills` 工具访问）保持不变；本次新增的是 SKILL.md 文档技能库（`SkillLibrary`）与 JS 插件工具，二者互不影响。

## 8. 新增本地化 key（`Shared/Localizable.xcstrings`，共 83 条）

| Key (en) | zh-Hans | zh-Hant |
| --- | --- | --- |
| A .zip plugin package, or JSON plugin text with a code field. | 包含 package.json 的 .zip 插件包，或带 code 字段的 JSON 插件文本。 | 包含 package.json 的 .zip 外掛套件，或含 code 欄位的 JSON 外掛文字。 |
| A SKILL.md file or a .zip archive containing SKILL.md. | SKILL.md 文件，或包含 SKILL.md 的 .zip 压缩包。 | SKILL.md 檔案，或包含 SKILL.md 的 .zip 壓縮檔。 |
| Add | 添加 | 新增 |
| Address | 地址 | 網址 |
| Allowed Tools | 允许的工具 | 允許的工具 |
| Arguments (JSON) | 参数（JSON） | 參數（JSON） |
| Built-in | 内置 | 內建 |
| Built-in skills are read-only. Create a custom skill to keep your own version. | 内置技能为只读。创建自定义技能即可保存你自己的版本。 | 內建技能為唯讀。建立自訂技能即可保存你自己的版本。 |
| Cancel | 取消 | 取消 |
| Create | 创建 | 建立 |
| Create Plugin | 创建插件 | 建立外掛 |
| Create Skill | 创建技能 | 建立技能 |
| Created in Poki | 在 Poki 中创建 | 在 Poki 中建立 |
| DSH | DSH | DSH |
| Define apply(ctx, config) and call ctx.tools.register(spec, handler). host.log, host.storage and host.notify are available; Node.js modules are not. | 定义 apply(ctx, config) 并调用 ctx.tools.register(spec, handler)。可使用 host.log、host.storage 和 host.notify；不支持 Node.js 模块。 | 定義 apply(ctx, config) 並呼叫 ctx.tools.register(spec, handler)。可使用 host.log、host.storage 與 host.notify；不支援 Node.js 模組。 |
| Delete | 删除 | 刪除 |
| Delete Plugin | 删除插件 | 刪除外掛 |
| Delete Skill | 删除技能 | 刪除技能 |
| Delete this plugin? | 删除此插件？ | 刪除此外掛？ |
| Delete this skill? | 删除此技能？ | 刪除此技能？ |
| Description | 描述 | 描述 |
| Details | 详情 | 詳情 |
| Disabled | 已停用 | 已停用 |
| Edit Skill | 编辑技能 | 編輯技能 |
| Enabled | 启用 | 啟用 |
| Enter a valid http or https URL. | 请输入有效的 http 或 https 网址。 | 請輸入有效的 http 或 https 網址。 |
| Failed | 失败 | 失敗 |
| From URL | 来自网址 | 來自網址 |
| Import File | 导入文件 | 匯入檔案 |
| Imported file | 导入的文件 | 匯入的檔案 |
| Incompatible | 不兼容 | 不相容 |
| Install | 安装 | 安裝 |
| Install Plugin from URL | 从网址安装插件 | 從網址安裝外掛 |
| Install Skill from URL | 从网址安装技能 | 從網址安裝技能 |
| Install from URL | 从网址安装 | 從網址安裝 |
| Installed Plugins | 已安装的插件 | 已安裝的外掛 |
| Installed Skills | 已安装的技能 | 已安裝的技能 |
| Installing… | 正在安装… | 正在安裝… |
| Instructions | 说明 | 指示 |
| Manifest | 清单 | 清單 |
| Markdown steps the model follows when this skill is matched. | 技能匹配后模型遵循的 Markdown 步骤。 | 技能配對後模型遵循的 Markdown 步驟。 |
| Name | 名称 | 名稱 |
| New Plugin | 新建插件 | 新增外掛 |
| New Skill | 新建技能 | 新增技能 |
| No plugins yet. Create one or import a plugin package with the + button. | 还没有插件。点 + 创建，或导入插件包。 | 還沒有外掛。點 + 建立，或匯入外掛套件。 |
| No skills yet. Add a SKILL.md with the + button. | 还没有技能。点 + 添加 SKILL.md。 | 還沒有技能。點 + 新增 SKILL.md。 |
| OK | 好 | 好 |
| Paste Plugin JSON | 粘贴插件 JSON | 貼上外掛 JSON |
| Paste SKILL.md | 粘贴 SKILL.md | 貼上 SKILL.md |
| Paste a JSON object with name, version, description, code and optionally poki.tools. The code string holds the JavaScript entry. | 粘贴一个包含 name、version、description、code 以及可选 poki.tools 的 JSON 对象；code 字符串存放 JavaScript 入口脚本。 | 貼上包含 name、version、description、code 及可選 poki.tools 的 JSON 物件；code 字串存放 JavaScript 入口指令碼。 |
| Paste a SKILL.md with YAML front matter (name and description) followed by Markdown instructions. | 粘贴带 YAML front matter（name 和 description）及 Markdown 说明的 SKILL.md。 | 貼上含 YAML front matter（name 與 description）及 Markdown 指示的 SKILL.md。 |
| Pasted | 粘贴 | 貼上 |
| Plugin | 插件 | 外掛 |
| Plugin JSON | 插件 JSON | 外掛 JSON |
| Plugins | 插件 | 外掛 |
| Plugins run JavaScript in JavaScriptCore and add tools the model can call. Supported host APIs: host.log, host.storage, host.notify. Node.js modules and Cordis lifecycle APIs are not available. | 插件在 JavaScriptCore 中运行 JavaScript，并为模型添加可调用的工具。支持的宿主 API：host.log、host.storage、host.notify。不支持 Node.js 模块与 Cordis 生命周期 API。 | 外掛在 JavaScriptCore 中執行 JavaScript，並為模型新增可呼叫的工具。支援的宿主 API：host.log、host.storage、host.notify。不支援 Node.js 模組與 Cordis 生命週期 API。 |
| Ready | 就绪 | 就緒 |
| Recent Logs | 最近日志 | 最近日誌 |
| Run Tool | 运行工具 | 執行工具 |
| Runs the tool on this iPhone with the arguments above. The result stays in this panel. | 用上面的参数在 iPhone 上运行该工具，结果显示在此面板。 | 用上方參數在 iPhone 上執行此工具，結果顯示於此面板。 |
| SKILL.md | SKILL.md | SKILL.md |
| Save | 保存 | 儲存 |
| Section | 分区 | 區段 |
| Skill | 技能 | 技能 |
| Skills | 技能 | 技能 |
| Skills & Plugins | 技能与插件 | 技能與外掛 |
| Skills are SKILL.md instruction files. Enabled skills that match a task are added to the model's instructions. | 技能是 SKILL.md 说明文件。已启用且与任务匹配的技能会加入模型的指令。 | 技能是 SKILL.md 指示檔案。已啟用且與任務配對的技能會加入模型的指令。 |
| Source | 来源 | 來源 |
| Status | 状态 | 狀態 |
| The description tells the model when the skill applies. Triggers are words or phrases that make the skill match a task. | 描述告诉模型该技能何时适用。触发词是让技能匹配任务的词或短语。 | 描述告訴模型該技能何時適用。觸發詞是讓技能配對任務的字詞或片語。 |
| The name becomes the package name (letters, digits, dots, dashes or underscores). | 该名称会成为包名（字母、数字、点、短横线或下划线）。 | 此名稱會成為套件名稱（字母、數字、點、連字號或底線）。 |
| This package uses the DeepSeek Harness manifest shape. | 此包使用 DeepSeek Harness 清单格式。 | 此套件使用 DeepSeek Harness 清單格式。 |
| This plugin was removed. | 此插件已被移除。 | 此外掛已被移除。 |
| This skill was removed. | 此技能已被移除。 | 此技能已被移除。 |
| Tool | 工具 | 工具 |
| Tools | 工具 | 工具 |
| Triggers | 触发词 | 觸發詞 |
| Triggers, comma separated | 触发词（逗号分隔） | 觸發詞（逗號分隔） |
| Try Tool | 试用工具 | 試用工具 |
| Updated | 更新于 | 更新於 |
| Version | 版本 | 版本 |
| https://example.com/package.zip | https://example.com/package.zip | https://example.com/package.zip |
| index.js | index.js | index.js |