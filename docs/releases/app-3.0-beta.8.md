# PokiFreeFall 3.0 (build 8)

沙盒命令在会话与 Console 中改为可读的「命令释义」行；点击释义才打开「命令框」查看原始命令与输出。

- **命令释义行**（替代原先内联的 `$ 命令行 + 输出框`）：状态点 + 类型图标 + 可读标题 + 一句说明 + 完成时的结果行 + 右侧状态徽标（`运行中 · Ns` / `完成 · 2.4s` / `失败 · exit N` / `已取消` / `已超时` / `已中断`）与 `›`。整行是一个按钮，点击打开命令框；不再在会话或 Console 中直接显示原始命令行与终端输出。
- **命令框**（详情 sheet）：顶部为释义（标题 / 说明 / 结果），其下为 `$ 原始命令`、状态（`完成 · exit 0` 等）· 耗时 · cwd、Output 全文（ANSI 着色、运行中流式更新、可选中）、截断说明、`复制命令` / `复制输出`、`关闭`。
- **释义规则**（`SandboxCommandExplainer`，对齐 HTML 原型）：
  - `python3 analyze.py` → 「运行数据分析脚本 analyze.py」·「读取 sales_2026.csv，按月汇总并画出趋势图」· 完成「已生成 chart.png（84 KB）」；
  - `python3 work.py` → 「运行工作脚本 work.py」· 运行中从输出 `task:` 行取「在沙箱中处理：…」· 完成「已生成 result.md」；
  - `pip install …` → 「安装 Python 依赖」·「下载并安装 …」·「安装完成」；其它 pip 子命令 → 「管理 Python 依赖」；
  - 常见命令：`ls` 查看工作区文件、`cat/head/tail` 查看文件内容、`mkdir` 创建工作区目录、`grep/rg` 搜索文件内容、`curl/wget` 获取网络资源、`git` 同步代码仓库、`echo` 输出一段文本、`rm` 删除文件或目录、`cp/mv` 复制/移动文件或目录、`chmod` 修改文件权限、`unzip/tar` 解压文件、`pwd` 查看当前所在目录、`cd` 切换工作目录、`python3 文件` 运行 Python 脚本、`node` 运行 Node 脚本、`bash/sh` 执行 Shell 脚本；
  - 未知命令兜底：「执行一条沙箱命令」·「在 Linux 沙箱里运行 · 点开释义查看命令框」。
- **Console 房间**：同样只列释义行（每行可点开命令框）；新增脚注「命令以可读释义列出；点任意一条释义，打开命令框查看原始命令与输出。」；头部与空态保持。
- **本地化**：新增 55 个键（en / zh-Hans / zh-Hant），含 `Command Box`、释义标题/说明/结果、`Opens the command box`、Console 脚注，以及 `Handling in the sandbox: %@` 等占位模板；既有状态键（Done / Failed / Running / Cancelled / Timed Out / Interrupted）沿用。
- **保留 build 7 的全部功能**：Chat / Console / Files 三标签浮胶囊壳层、浮层头部、左侧抽屉、输入区模式按钮（iOS 自动化 / 沙箱）、破甲覆盖层、自动化卡、Files 只读房间、流式内核（取消/恢复/截断/超时缺省）。
- **测试**：新增 `PokiTests/SandboxCommandExplanationTests.swift`（XCTest：analyze / work 含 task 行与结果可见性 / pip / 常见动词 / 未知兜底 / clip / 图标符号）；另用 Linux Swift 6.4.3 编译真实 `SandboxCommand.swift` + `SandboxCommandExplanation.swift` + 独立 harness 运行 39 项断言全过（ALL_OK，含 `%@` 模板中文格式化）；XCTest 文件经 `swiftc -parse` 0 error（本机工具链无 XCTest 宿主，未运行 XCTest）。
- **未实测项（无真机）**：真机上的释义行换行/动态字体/触感、命令框 sheet 布局与滚动、运行中徽标计时动画。

## Assets

- `Poki-external-3.0-8.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 8`。
- `SHA256SUMS`：上述 IPA 的 SHA-256。

已安装 3.0 (7) 的设备可在 Settings › Signing & Updates 检查到本更新并下载。
