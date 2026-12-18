# PokiFreeFall 3.0 (build 16)

本次更新梳理 Settings › Models 页面与相关设置，保持既有功能、默认行为与已保存配置不变。

- **术语统一**：辅助模型子系统统一为「Auxiliary Models / Auxiliary API」；用途名统一为 Chat / Voice / Decisions / Senses；页面统一为「Decisions API」「Senses API」「Senses Model」，不再混用 Decision Model / Perception / Third-Party API。
- **Effective Now 生效值卡**：Models 页新增当前生效值：Chat 模型/提供方/端点/API 风格；Decisions 模型/提供方/生效格式（标注 Automatic 或 Saved choice）/最终端点；关闭或未配置时明确写「由 Chat 判断」。
- **Decisions API 页**：修正「Chat Model」实际显示供应商名的问题（拆为 Chat provider / Chat model / Chat Base URL / Chat API style）；显示模型、生效格式、最终端点、请求默认值；新增「Automatic（推荐）」格式选项，OpenCode 决策模型自动 System One 并隐藏矛盾的 Chat Completions 选项；旧保存配置显示归一化且行为不变。
- **决策优先/失败回退**：决策模型优先逻辑保持不变；应用日志补充 prompt/typed 路由、automatic/saved 来源，和页面生效值一致。
- **文案纠错**：Add Provider 页更正「自定义端点可用 Decisions」；Senses 设置页的 Third-Party API 统一为 Senses API。
- **向后兼容**：已保存的 provider/model/格式配置全部保留；build 15 的 OpenCode System One 自动路由不变。

## Assets

- `Poki-external-3.0-16.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 16`。
