# PokiFreeFall 3.0 (build 9)

本次更新包含 7 项能力改造：iOS 权限最大化、更新下载进度、AI 自主决定执行通道、右上角菜单扩展、AI 技能与插件体系、nanoMuse 功能评估，以及文件区改版。

- **iOS 权限与能力最大化**：新增「设备权限与能力」页面，可查看并申请通知、照片、相机、麦克风、通讯录、日历、提醒、位置、蓝牙、本地网络、运动、Apple Music、语音识别、Face ID 等权限；声明 `processing` 后台处理模式与 BGProcessingTask、`LSSupportsOpeningDocumentsInPlace`、50 个可查询 App scheme 与完整用途说明，并如实列出需 Apple 配置描述文件授权的能力（HealthKit、HomeKit、NFC、iCloud、WeatherKit、Screen Time、推送、重要警告）。
- **更新下载进度**：版本详情显示「已下载 x / y MB · N%」，按整包统计（Gitee 分片不重复计数），支持取消与断点续传，保留原有 SHA256SUMS 校验与全能签分享流程。
- **AI 自主决定**：输入区模式新增第三项「AI 自主决定」。选择后模型同时拥有手机自动化工具与 Linux 沙盒 `shell`，可按步骤自由往返切换；原有「iOS 自动化」「沙盒」两种模式保持不变。
- **右上角菜单扩展**：新增打开沙盒终端、打开沙盒浏览器、对话文件管理、上下文管理（手动压缩 + 自动压缩开关与阈值）、Token 用量、思考强度、技能与插件、设备能力与清空本次对话。
- **AI 技能与插件**：支持安装/创建/启停/删除 SKILL.md 技能（兼容 dsh front matter 与匹配注入），以及兼容 dsh 清单形态的插件包；插件工具在 JavaScriptCore 中运行，提供 host.log / host.storage / host.notify 受控宿主 API。
- **nanoMuse 精华功能评估**：产出 15 项候选评估报告（docs/nanomuse-essence-evaluation.md），本轮不实施，待审核。
- **文件区改版**：按类型分类（全部/文档/图片/视频/音频/代码/压缩包/其他），支持 iPhone Documents 与沙盒 /var/poki/workspace 两个来源的浏览、新建、导入、重命名、删除、移动、复制、文本编辑、图片预览、分享导出与跨源复制。

## Assets

- `Poki-external-3.0-9.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 9`。
- `SHA256SUMS`：上述 IPA 的 SHA-256。
