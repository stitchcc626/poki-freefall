# PokiFreeFall 3.0 (build 17)

进一步简化 Settings › Models：默认页面只保留最常用的两个模型选择，其余全部收进默认折叠的高级设置。功能、默认行为与已保存配置保持不变。

- **常用区**：只显示 Chat 与 Decisions 两个选择器（含当前模型与提供方）。一眼可知主模型和决策模型，页面不再铺满端点、格式与提供商。
- **高级设置（默认折叠）**：一键展开即可访问原有全部能力：Voice、Senses、当前 Chat/Decisions 技术生效值（模型、格式、端点）、Decisions API / Senses API 页面、Local 推荐、所有提供商与 API Key 管理、Add Provider。
- **信息架构收敛**：去重 In Use / Effective Now / Auxiliary Models / Providers 分散区块，合并为「常用 / 高级」两层；未删除任何原有选项与控件标识。
- **文案精简**：常用区 footer 一句话说明 Chat 与 Decisions 的职责及 Off 含义；高级区 footer 说明保留全部既有功能。
- **兼容**：不修改存储键、路由/回退逻辑、默认值或高级区任意选项；原有 Provider 跳转、Add Provider、Decisions/Senses API、模型 tick 列表全部原样保留。

## Assets

- `Poki-external-3.0-17.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 17`。
