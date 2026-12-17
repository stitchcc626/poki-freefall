# Files 区域 v2：双源、按类型分类的文件管理

> 范围：`native/ios-app/Poki/Chat/Sandbox/FilesRoom.swift` 重写，新增 `native/ios-app/Poki/Files/**`，
> 测试 `native/ios-app/PokiTests/FilesWorkspaceTests.swift`。不改 `ChatView.swift` / `ChatModel.swift` /
> `Harness.swift` / `ChatHeaderBar.swift` / `ChatMode.swift` / `Localizable.xcstrings`。
> 任务编号：task-3（build9:files）。

## 1. 目标与结果

底部第三个 tab 的 Files 区域从「只读列出沙盒 workspace」改为按类型分类的文件管理，两个根：

| 来源 | 根 | 实现通道 |
| --- | --- | --- |
| iPhone | 本 App 的 `Documents` 文件夹 | `FileManager` |
| Sandbox | 会话的 `/var/poki/workspace` | `LinuxSandbox.shared.run(session:command:timeout:)` 执行 `ls` 等价循环 / `cat` / `head -c` / `mkdir` / `rm -rf` / `mv` / `cp -R` / base64 写入 |

两个来源都支持：浏览/进入/返回、新建文件夹、新建空文本文件、导入、重命名、删除、移动、复制、
文本编辑并保存、图片/文本预览、分享/导出；并可把文件/文件夹「复制到另一来源」（iPhone ⇄ Sandbox）。
顶部有来源切换（iPhone / Sandbox）与类型筛选条（全部/文档/图片/视频/音频/代码/压缩包/其他）；
操作失败在顶部红色错误条（或 sheet 内）以 App 当前 UI 语言提示（中文环境显示中文）。

## 2. 文件清单

| 文件 | 作用 |
| --- | --- |
| `Poki/Chat/Sandbox/FilesRoom.swift`（重写） | 房间主视图：头部、来源切换、操作条、类型筛选、路径/返回、错误条、文件列表（每行 `…` 菜单）、空态；承载预览/移动/复制/分享 sheet、导入器、重命名/新建/删除弹窗。保留 `FilesRoom(sessionID:)`。 |
| `Poki/Files/FilesCore.swift`（新增，纯 Foundation） | `FileSource`、`FileCategory`（扩展名集合与分类）、`FilesOpError`、`FilesTextContent`、`FilesPath`（命名校验、父子路径、后代判定、唯一命名）。 |
| `Poki/Files/FilesSandboxScript.swift`（新增，纯 Foundation） | 沙盒 shell 命令生成器（list / mkdir / base64 写入 / 读文本 / rm / mv / cp）与目录列表解析器 `parseList`。 |
| `Poki/Files/FilesModels.swift`（新增） | 本地化名称（来源/分类/错误文案）与 `FileNode`（图标、配色、size/日期明细、类别、是否可编辑文本/图片）。 |
| `Poki/Files/FilesWorkspaceModel.swift`（新增） | `@MainActor @Observable FilesWorkspaceModel`：双源列表、导航、全部写操作、文本读写、导入、跨源复制、导出、筛选。 |
| `Poki/Files/FilesPreviewSheet.swift`（新增） | 可复用预览 sheet（图片/文本/事实卡）、可复用文本编辑器 sheet（`FilesEditorSheet`）、系统分享 sheet 包装（`FilesShareSheet` / `FilesShareItem`）。 |
| `Poki/Files/FilesFolderPickerSheet.swift`（新增） | 移动/复制目标文件夹选择 sheet：仅列当前来源的文件夹，禁止选自身或自身子目录。 |
| `PokiTests/FilesWorkspaceTests.swift`（新增） | 纯规则 + 沙盒命令/解析 + iPhone 侧模型操作（临时 Documents 目录）单测。 |
| `docs/files-room-v2.md`（本文件） | 设计与集成说明。 |

`project-base.yml` 以 `Poki/` 整目录为源、`PokiTests/` 整目录为测试源，新增文件无需改工程文件。

## 3. 关键设计

### 3.1 纯逻辑与 UI 分离
- `FilesCore.swift` + `FilesSandboxScript.swift` 只依赖 Foundation，可在宿主机（WSL Swift 工具链，Linux）直接编译并对
  `/bin/sh` 实际执行生成的命令做验证；iOS 端单测无需启动 iSH 即可覆盖这些规则。
- `FilesModels.swift` 把 `FileSource`/`FileCategory`/`FilesOpError` 的本地化名称与颜色/图标收在 UI 层扩展里。

### 3.2 路径与命名安全
- 用户可输入的名称先 `trim`，再经 `FilesPath.validate`：拒绝空、`.`、`..`、含 `/` 或 NUL/控制字符、UTF-8 超过 255 字节。
- 所有相对路径由「已校验的组件」用 `/` 连接，不含 `..`、不含前导/尾随斜杠；根为 `""`，不能重命名/删除/移动。
- 沙盒命令中每个路径片段整体 POSIX 单引号引用（`'…'`，内部 `'` → `'\''`），相对参数一律写 `./name`，
  避免以 `-` 开头的文件名被当作选项。
- 符号链接：目录列表中符号链接按普通文件列出、不作为文件夹进入；删除只删链接本身（`rm -rf` 作用于链接路径）。

### 3.3 沙盒侧实现（经 `LinuxSandbox.shared.run`）
- **列表**：`for p in * .[!.]* ..?*; do [ -e "$p" ] || [ -L "$p" ] || continue; …` 逐个输出
  `d|f<TAB>size<TAB>mtime<TAB>name`（`wc -c`、`stat -c %Y`），最后输出 `__FILES_END__`。
  解析用 `split(separator: "\t", maxSplits: 3)`，因此名字里的空格、引号、Unicode 均保留；缺少结束标记视为不完整并报错。
  文件夹不存在输出 `__FILES_MISSING__` 并 exit 2。**限制**：文件名含换行符时该行会断裂而被解析器丢弃。
- **新建文件夹**：`[ -e dest ] || [ -L dest ]` → `__FILES_EXISTS__` + exit 4；否则 `mkdir -p dest`。
- **写文本**：`: > dest` 后把 UTF-8 的 base64 按 24,000 字符分块 `printf '%s' 'chunk' | base64 -d >> dest`；
  `overwrite=false` 时先做存在性检查（exit 4）。新建文本文件与保存编辑共用此实现。
- **读文本**：先 `wc -c`；预览（`truncate: true`）超过 48 KB 用 `head -c 49152`，编辑（`truncate: false`）超过 48 KB 输出
  `__FILES_TOO_LARGE__` + exit 3。48 KB 上限低于 `LinuxSandbox.run` 的 64 KB 输出截断线（32 KB 头 + 32 KB 尾），
  所以文本不会撞上截断标记。
- **重命名/移动/复制/删除**：`mv` / `cp -R` 前检查目标是否存在（exit 4）；`rm -rf`。
- **导入与跨源复制、导出**：沙盒里的文件本质就在宿主的会话目录
  `Application Support/Poki/LinuxSessions/<dir>/workspace`（`PokiFsRouter.hostURL(forGuest:session:)` 与
  `/var/poki/workspace` 是同一目录）。二进制入/出沙盒用 `FileManager` 直接对路由目录拷贝（不截断、不改编码）；
  文本读取与一切沙盒内改动仍走 shell。路由目录在拷贝前用 `PokiFsRouter.shared.prepareDirectories(for:)` 确保存在。

### 3.4 iPhone 侧
- 根为 `FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first`。
- 列表键：`.isDirectoryKey / .isSymbolicLinkKey / .fileSizeKey / .contentModificationDateKey`（与旧版一致）。
- 文本保存用 `.atomic`；大小上限 48 KB（与沙盒一致，保证两源行为相同）。
- 同名冲突：新建/重命名/移动/复制 → `alreadyExists`（中文「“X”已存在」）；导入与跨源复制自动加 ` 2`、` 3` 后缀。
- 文本读取：已知文本类型先 UTF-8，失败回退 ISO-Latin-1；未知类型仅在无 NUL 且可解为 UTF-8 时按文本预览。

### 3.5 类型筛选
- 分类仅在文件上判断（目录恒为「全部」，筛选时目录始终保留以便继续导航）：
  - 文档：txt md markdown csv tsv log rtf pdf xls xlsx doc docx ppt pptx pages numbers key epub
  - 图片：png jpg jpeg gif webp heic heif bmp tif tiff ico svg
  - 视频：mp4 mov m4v avi mkv webm 3gp ts
  - 音频：mp3 wav m4a aac flac ogg opus aiff aif caf amr
  - 代码/配置：swift py js mjs cjs ts tsx jsx sh bash zsh json jsonl yaml yml toml ini cfg conf env c h cc cpp hpp rs go java kt rb php pl lua sql html htm css scss xml svg diff patch tex r plist gitignore
  - 压缩包：zip tar gz tgz bz2 xz 7z rar zst lz4 dmg ipa apk jar war
  - 其他：无扩展名或未列出的扩展名
- 可编辑文本 = 文档文本类（txt md markdown csv tsv log）∪ 代码/配置类。`.env`、`.gitignore` 这类点文件把点后部分当扩展名。

### 3.6 UI 与可访问性标识
- 结构：`header` → `sourcePicker`（胶囊分段：iPhone / Sandbox）→ `actionBar`（New Folder / New File / Import）→
  `categoryBar`（横向滚动 chip）→ `pathBar`（Back + 等宽路径 chip）→ 错误条 → 列表/空态/加载。
- 每行：主按钮（进入文件夹或打开预览）+ 右侧 `…` 菜单（Edit〔仅文本〕/ Share / Rename / Copy… / Move… /
  Copy to Sandbox|iPhone / Delete）。
- 弹窗：重命名、新建文件夹、新建文件（`TextField` 弹窗）、删除确认（`alert` + destructive）；预览、编辑器、
  移动/复制目标选择、系统分享为 sheet；导入用 `.fileImporter([.item], allowsMultipleSelection: true)`。
- 标识：`files.room`、`files.source.{iphone,sandbox}`、`files.newFolder`、`files.newFile`、`files.import`、
  `files.category.<rawValue>`、`files.back`、`files.path`、`files.error`、`files.empty`、`files.loading`、
  `files.row.<name>`、`files.menu.<name>`、`files.preview` / `.edit` / `.share` / `.close` / `.text` / `.image` / `.other` / `.error`、
  `files.editor` / `.text` / `.save` / `.cancel` / `.error` / `.failed`、`files.folderPicker` / `.row.<name>` / `.confirm` / `.cancel` / `.back` / `.path` / `.empty` / `.error`。
  （旧标识 `files.readOnly` 随只读徽标移除；`files.room`、`files.back`、`files.path`、`files.row.<name>`、`files.empty` 保留。）

## 4. 集成 API

```swift
// 调用点不变（ChatView.swift 中两处）：
FilesRoom(sessionID: chat.sessionID)

// 新增公开类型（都在 Poki 模块内，默认 internal）：
enum FileSource: String, CaseIterable, Identifiable { case iphone, sandbox }
enum FileCategory: String, CaseIterable, Identifiable { case all, documents, images, videos, audio, code, archives, other }
enum FilesOpError: Error, Equatable { case emptyName, invalidName(String), alreadyExists(String), notFound(String),
    cannotModifyRoot, invalidDestination, tooLarge, unreadable(String), writeFailed(String), sandboxFailed(String) }
struct FileNode: Identifiable, Hashable { var name, relativePath: String; var isDirectory: Bool; var size: Int64?;
    var modified: Date?; var source: FileSource }
struct FilesTextContent: Equatable { var text: String; var truncated: Bool; var byteCount: Int64 }
struct SandboxListEntry: Equatable { var name: String; var isDirectory: Bool; var size: Int64?; var modified: Date? }
enum FilesPath { static func trimmed/validate/join/parent/name/isDescendant/isSafeRelativePath/uniqueName ... }
enum FilesSandboxScript { static let workspaceRoot, endMarker, existsMarker, tooLargeMarker, missingMarker, maxTextBytes
    static func quote/guestPath/absoluteGuestPath/list/parseList/makeDirectory/writeData/readText/delete/move/copy }
@MainActor @Observable final class FilesWorkspaceModel {
    init(sessionID: String, documentsURL: URL? = nil)          // documentsURL 仅测试注入；生产用默认 Documents
    var source: FileSource; var category: FileCategory; var entries: [FileNode]; var isLoading: Bool; var errorMessage: String?
    var iphonePath: [String]; var sandboxPath: [String]
    var currentComponents: [String] { get set }; var currentRelativePath: String { get }
    var reloadKey: String { get }; var displayPath: String { get }; var visibleEntries: [FileNode] { get }
    static let previewByteLimit = 48 * 1024; static let editByteLimit = 48 * 1024
    func select(source: FileSource); func select(category: FileCategory); func enter(_ node: FileNode)
    func goUp(); func goRoot(); func clearError(); func present(_ error: Error)
    func reload() async
    nonisolated static func list(source:relativePath:sessionID:documentsURL:) async throws -> [FileNode]
    func listDirectories(source:relativePath:) async throws -> [FileNode]
    @discardableResult func createFolder(named: String) async -> Bool
    @discardableResult func createTextFile(named: String, content: String = "") async -> Bool
    @discardableResult func rename(_ node: FileNode, to: String) async -> Bool
    @discardableResult func delete(_ node: FileNode) async -> Bool
    @discardableResult func move(_ node: FileNode, toDirectory: String) async -> Bool
    @discardableResult func copy(_ node: FileNode, toDirectory: String) async -> Bool
    func loadText(_ node: FileNode, forEditing: Bool) async throws -> FilesTextContent
    func saveText(_ node: FileNode, text: String) async throws
    @discardableResult func importFiles(from: [URL]) async -> Bool
    @discardableResult func copyToOtherSource(_ node: FileNode) async -> Bool
    func exportURL(for node: FileNode) throws -> URL
    func previewURL(for node: FileNode) -> URL?; func sandboxHostURL(relativePath: String) -> URL?
    nonisolated static func displayPath(source:components:) -> String
    nonisolated static func decodeText(_:knownText:truncated:) -> String?; nonisolated static func repairTruncatedUTF8(_:) -> String
    nonisolated static func cleanSandboxDetail(_:) -> String; nonisolated static func sorted(_:) -> [FileNode]
    nonisolated static func iphoneURL(base:relativePath:) -> URL; nonisolated static func listIphone(base:relativePath:) throws -> [FileNode]
}
struct FilesPreviewSheet: View { let node: FileNode; var model: FilesWorkspaceModel }
struct FilesEditorSheet: View { let node: FileNode; var model: FilesWorkspaceModel }
struct FilesFolderPickerSheet: View { enum Mode { case move, copy }; let node: FileNode; let mode: Mode; var model: FilesWorkspaceModel }
struct FilesShareItem: Identifiable { let url: URL }
struct FilesShareSheet: UIViewControllerRepresentable { let items: [Any] }
```

集成只需保证本任务文件与新 key 进入工程与 `Localizable.xcstrings`；`ChatView` 无需修改。

## 5. 新增本地化 key（由 lead 写入 `Localizable.xcstrings`）

既有 key（无需新增）：`Files`、`Sandbox`、`All`、`Other`、`Copy`、`The workspace is empty`、`Files the model creates in /var/poki/workspace will appear here.`、`Rename`、`Name`、`Cancel`、`Save`、`Delete`、`Back`、`Edit`、`Share`、`Preview`、`Close`。

以下 43 个为新增（`%@` 为字符串占位符，与目录既有风格一致，key 使用弯引号 `“ ”` 与 `’`）：

| # | en（key） | zh-Hans | zh-Hant |
| --- | --- | --- | --- |
| 1 | iPhone | iPhone | iPhone |
| 2 | Documents | 文档 | 文件 |
| 3 | Images | 图片 | 圖片 |
| 4 | Videos | 视频 | 影片 |
| 5 | Audio | 音频 | 音訊 |
| 6 | Code | 代码 | 程式碼 |
| 7 | Archives | 压缩包 | 壓縮檔 |
| 8 | Browse, edit and move files on this iPhone and in the sandbox workspace | 在这台 iPhone 和沙盒工作区中浏览、编辑与移动文件 | 在這台 iPhone 和沙盒工作區中瀏覽、編輯與移動檔案 |
| 9 | New Folder | 新建文件夹 | 新增資料夾 |
| 10 | New File | 新建文件 | 新增檔案 |
| 11 | Import | 导入 | 匯入 |
| 12 | Create | 创建 | 建立 |
| 13 | More actions | 更多操作 | 更多操作 |
| 14 | Copy to Sandbox | 复制到沙盒 | 複製到沙盒 |
| 15 | Copy to iPhone | 复制到 iPhone | 複製到 iPhone |
| 16 | Copy… | 复制… | 複製… |
| 17 | Move… | 移动… | 移動… |
| 18 | Move | 移动 | 移動 |
| 19 | Move Here | 移动到此 | 移動至此 |
| 20 | Copy Here | 复制到此 | 複製至此 |
| 21 | “%@” will be removed. This can’t be undone. | “%@”将被移除，且无法撤销。 | 「%@」將被移除，且無法復原。 |
| 22 | A new empty text file is created in this folder. Tap it to edit. | 将在此文件夹中新建一个空的文本文件，点按即可编辑。 | 將在此資料夾中新增一個空的文字檔，點一下即可編輯。 |
| 23 | This file is empty | 此文件为空 | 此檔案是空的 |
| 24 | Showing the beginning of this file. Edit opens at most 48 KB. | 仅显示文件开头的内容；编辑最多打开 48 KB。 | 僅顯示檔案開頭的內容；編輯最多開啟 48 KB。 |
| 25 | No preview for this file type. Use Share to open it in another app. | 此文件类型暂无预览，可使用分享在其他 App 中打开。 | 此檔案類型沒有預覽，可使用分享在其他 App 中開啟。 |
| 26 | At most 48 KB of text can be edited here. | 此处最多可编辑 48 KB 的文本。 | 此處最多可編輯 48 KB 的文字。 |
| 27 | No folders inside | 没有子文件夹 | 沒有子資料夾 |
| 28 | No matching files | 没有符合条件的文件 | 沒有符合條件的檔案 |
| 29 | This folder is empty | 此文件夹为空 | 此資料夾是空的 |
| 30 | Try another file type, or add a file with Import. | 试试其他文件类型，或点按“导入”添加文件。 | 試試其他檔案類型，或點按「匯入」新增檔案。 |
| 31 | Files you create or import here live in this app’s Documents folder. | 你在这里创建或导入的文件保存在此 App 的 Documents 文件夹中。 | 你在這裡建立或匯入的檔案會存放在此 App 的 Documents 資料夾中。 |
| 32 | Enter a name | 请输入名称 | 請輸入名稱 |
| 33 | “%@” can’t be used as a name | “%@”不能用作名称 | 「%@」不可作為名稱 |
| 34 | “%@” already exists | “%@”已存在 | 「%@」已存在 |
| 35 | “%@” was not found | 未找到“%@” | 找不到「%@」 |
| 36 | The root folder can’t be changed | 根目录不可更改 | 根目錄不可變更 |
| 37 | A folder can’t be moved or copied into itself | 不能将文件夹移动或复制到其自身内部 | 無法將資料夾移動或複製到其自身內部 |
| 38 | This file is too large to open here | 此文件过大，无法在此打开 | 此檔案過大，無法在此開啟 |
| 39 | “%@” couldn’t be read | 无法读取“%@” | 無法讀取「%@」 |
| 40 | “%@” couldn’t be saved | 无法保存“%@” | 無法儲存「%@」 |
| 41 | Sandbox command failed: %@ | 沙盒命令失败：%@ | 沙盒指令失敗：%@ |
| 42 | Timed out | 操作超时 | 操作逾時 |
| 43 | Dismiss | 关闭 | 關閉 |

（表内 43 个 key 已逐一与现有 `Localizable.xcstrings` 比对确认不在目录中；`Copy`/`Other`/`All`/`Sandbox` 等既有 key 直接复用，不在表内。）

## 6. 验证

已做（本机 WSL Ubuntu-22.04，simbox 自带 Swift 6.4.3 工具链）：

1. **纯逻辑真实编译 + 运行**：`swiftc -o harness FilesCore.swift FilesSandboxScript.swift main.swift` 编译通过，
   77 项断言全过（`checks=77 failures=0`）。除 `FilesPath`/`FileCategory`/`parseList`/`quote` 等纯函数外，
   还把生成的 list/mkdir/写入/读取/move/copy/delete 命令中的 `/var/poki/workspace` 替换为临时目录，在真实
   `/bin/sh` 上执行并核对磁盘结果：含空格/单引号/Unicode/点文件/双点开头文件的列表，64 KB 分块 base64 写入往返，
   48 KB 截断读与超限拒绝，重复名 exists 拒绝（exit 4），`cp -R` 目录、`mv` 改名、`rm -rf` 目录，缺失目录列表（exit 2）。
2. **语法解析**：`swiftc -parse` 对本任务全部 8 个 Swift 文件返回 0（FilesCore / FilesSandboxScript / FilesModels /
   FilesWorkspaceModel / FilesPreviewSheet / FilesFolderPickerSheet / FilesRoom / FilesWorkspaceTests）。

未做（受环境限制，需说明）：

- 未在 Xcode / 完整 iOS 工程上做类型检查与完整构建（本机无 Xcode；`PokiTests/FilesWorkspaceTests.swift` 未在 iOS 模拟器实际运行）。
- 未在真机或 iSH 沙盒内实际执行这些命令（只在本机 Linux `/bin/sh` 上验证了命令语义；Alpine busybox 的
  `stat -c %Y` / `wc -c` / `head -c` / `base64 -d` / `cp -R` / `rm -rf` 均为标准 applet，但未在设备上跑过）。
- SwiftUI 预览/编辑/选择 sheet 的交互、无障碍、iPhone 侧文件选择器（security-scoped URL）未在设备上点测。

## 7. 局限与风险

1. **48 KB 文本上限**：受 `LinuxSandbox.run` 64 KB 输出截断（32 KB 头 + 32 KB 尾）约束，两源统一用 48 KB 作为
   预览截断与编辑上限；更大的文本只能预览开头，分享/导出不受此限（走宿主文件拷贝）。
2. **沙盒文件名含换行**：列表是逐行协议，名字含 `\n` 的条目会被解析器丢弃，界面上看不到；其余字符（空格、引号、
   Unicode、`\t`、点文件）均支持。
3. **二进制/大文件传输走宿主路由目录**：导入、跨源复制、导出直接 `FileManager` 拷贝
   `Application Support/Poki/LinuxSessions/<dir>/workspace`（即 `PokiFsRouter` 对 `/var/poki/workspace` 的映射），
   不经过 shell；这在同进程、同会话路由前提下与沙盒看到的是同一份文件，但若未来 `PokiFsRouter` 改变映射方式，
   需要同步调整 `sandboxDirectoryURL` / `sandboxHostURL`。沙盒文本读取与全部写操作仍经 `LinuxSandbox.shared.run`。
4. **沙盒命令细节假设**：`stat -c %Y`（busybox 支持）；`wc -c < "$p"` 的数字可能带空格，已 `tr -d ' '`；
   `for p in * .[!.]* ..?*` 依赖 POSIX glob 未匹配时保留字面量并由 `[ -e "$p" ] || [ -L "$p" ] || continue` 过滤。
   若目标环境的 `sh` 对未匹配 glob 报错（`nullglob` 之类），需要调整列表命令。
5. **iPhone `Documents` 根**：按任务描述以 App 的 Documents 为 iPhone 根，不展示 App 容器其余目录（Library/Caches 等）。
   Info.plist 未改；若要系统「文件」App 直接可见，需另配 `UIFileSharingEnabled`（超出本任务写权限）。
6. **沙盒首次使用**：沙盒来源的列表会在 `LinuxSandbox.run` 内按需 `prepare()` 启动 rootfs；首次可能较慢。
   导入/跨源复制到沙盒只创建宿主路由目录，不主动启动内核。
7. **并发编辑**：列表刷新用递增 token 丢弃过期结果；同目录内多人/模型同时改动时以最后一次刷新为准，没有文件锁。