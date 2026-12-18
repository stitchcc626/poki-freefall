# Settings › Models 二次简化（3.0 build 17）

## 1. 反馈与诊断
用户反馈：“模型配置页还是太复杂了，我都混淆了”。
build 16 虽然补上了术语、生效值、自动格式与端点展示，但 Models 首屏同时出现：In Use 四个选择器 + Effective Now 多行技术值 + Auxiliary Models 两个链接/副标题 + Local 推荐 + Providers 列表。技术信息与日常选择混在同一层级，造成信息过载。

## 2. 调整原则
- 默认只回答两个问题：**我的 Chat 模型是什么？我的 Decisions 模型是什么？**
- 所有技术性、非高频内容收进一个默认折叠的高级区，一键展开仍可到达每个原有控件。
- 不改存储键、默认路由、回退行为、已保存配置或原有选项；只调整信息架构、默认展示层级与文案。

## 3. 结构调整（前后对照）

### 调整前（build 16 默认首屏）
- `In Use`：Chat / Voice / Decisions / Senses 四个菜单选择器 + 长段说明
- `Effective Now`：Chat model / Chat endpoint / Decisions model / Decisions format / Decisions endpoint
- `Auxiliary Models`：Decisions API / Senses API 链接与副标题 + 长段说明
- 条件显示的 `LocalRecommendation`
- `Providers`：Local、所有账号供应商、自定义供应商、Add Provider

### 调整后（build 17 默认首屏）
- `常用`：**Chat** 选择器、**Decisions** 选择器（均为菜单，选中值展示“模型 · 提供方/通道”；关闭显示 `Off — Chat decides`）
- `高级`：一个 **Advanced Settings ▸** 折叠行，默认收起

### 展开 Advanced Settings 后（全部原能力仍可用）
- Voice 选择器
- Senses 选择器
- 技术生效值行：Chat model / Chat endpoint / Decisions model / Decisions format / Decisions endpoint
- `Decisions API`（带模型 · 格式副标题）与 `Senses API`（带模型副标题）链接
- Local 推荐（条件显示，原样）
- 提供商区：Local、内置账号供应商、自定义供应商、`Add Provider`（原样保留标识与跳转/sheet）

## 4. 改动清单
| 项目 | 现状（build 16） | build 17 调整 | 理由 |
| --- | --- | --- | --- |
| 首屏选择器数量 | 4 个（Chat/Voice/Decisions/Senses） | 2 个（Chat/Decisions），其余 2 个移入高级 | 初学者最常见的只有主模型与决策模型；语音/视觉是低频设置 |
| 技术生效值位置 | 独立 Effective Now 区块常驻首屏 | 收进高级区，标签与自动/保存状态不变 | 不查文档的新用户无需先理解 Endpoint/Format/Base URL |
| Auxiliary API 入口 | 独立灰色长段区块 | 移入高级区，保留 Decisions API / Senses API 两链接与副标题 | 复用 Chat 连接的辅助 API 属于进阶配置 |
| 提供商管理 | 首屏列表 + Add Provider | 移入高级区，全部提供商行、跳转、Add Provider 原样 | 配置完模型后不常改；保留全部可达性 |
| 首屏说明文案 | 长段 In Use + Effective Now 说明叠加 | 常用区一句话说明 Chat/Decisions/Off；高级区一句话说明包含内容 | 降低第一眼阅读负担 |
| 功能与配置 | — | 存储键、默认值、回退逻辑、Provider 页面标识均不变 | 保持既有功能与默认行为 |

## 5. 保留能力映射（高级区）
| 原能力 | build 17 入口 | 标识/实现 |
| --- | --- | --- |
| Voice 模型 | Advanced → Voice 选择器 | `ModelUsePicker(.voice)`，`models.use.voice` |
| Senses 模型 | Advanced → Senses 选择器 | `ModelUsePicker(.senses)`，`models.use.senses` |
| 生效模型/格式/端点 | Advanced → 技术行 | 与 `ModelRoutingSummary`、请求路径、日志同源 |
| Decisions API 设置 | Advanced → Decisions API | `models.thirdparty.decision` → `ThirdPartyModelSettingsView(.decision)` |
| Senses API 设置 | Advanced → Senses API | `models.thirdparty.senses` → `ThirdPartyModelSettingsView(.senses)` |
| Local 推荐 | Advanced → LocalRecommendation | 原条件渲染不变 |
| Local 模型详情 | Advanced → Local 行 | `models.provider.local` → `LocalProviderDetail()` |
| 内置供应商 / 账号 | Advanced → 账号行 | `AccountDetail(provider:)` 原样 |
| 自定义供应商 | Advanced → 自定义行 | `CustomProviderDetail(id:)` 原样 |
| 添加提供商 | Advanced → Add Provider | `models.provider.add` sheet `AddAccount` |
| Chat / Decisions 核心选择 | 首屏常用区 | `models.use.chat` / `models.use.decision` |

## 6. 自查（新用户视角）
- 首屏只看到两个选择器：**Chat** 与 **Decisions**；各自右侧直接显示当前选中项（如 `gpt-6.3-astra · OpenCode Go`、`jev-1.14 · Auxiliary API`）。无需理解 Base URL、Format、Endpoint。
- 若 Decisions 显示 `Off — Chat decides`，用户立即知道当前没启用决策模型，由 Chat 模型判断。
- 需要技术细节时点开 **Advanced Settings**，所有原有字段与选项仍在：端点、格式、请求默认、Auxiliary API 页面、Voice/Senses、提供商与 API Key 管理。

## 7. 文件与验证
- 改动：`native/ios-app/Poki/Chat/ModelSettingsView.swift`（ModelSettingsSections 重构、删除独立 EffectiveNowSection/AuxiliaryModelsSection）、`Shared/Localizable.xcstrings`（新增 5 键并更新 1 键，总计 3434）、`docs/releases/app-3.0-beta.17.md`、`ReleaseNotes.json`（23 条）、`project-base.yml`（build 17）。
- 语法解析：`swiftc -parse ModelSettingsView.swift` 通过。
- build 17 `BUILD SUCCEEDED`；IPA `Poki-external-3.0-17.ipa` 118,491,885 B，SHA-256 `329d5c6d79be56a36169470689c74c81890650090e38a8168252f4a931c8420f`，版本 3.0 (17)，ReleaseNotes 23 条；包内标记：`Common`、`Advanced Settings`、`Advanced`、`Voice, Senses, endpoints, formats and providers`、`Off — Chat decides` 均在，旧 `Third-Party API` / `Perception Model` 计数为 0。
- 发布：GitHub Release 487351609（IPA + SHA256SUMS）；Gitee Release 1471639（part1/part2/SHA256SUMS，清理 `app-3.0-beta.11` 三附件腾配额）；代码 commit `58ee4e0`。
