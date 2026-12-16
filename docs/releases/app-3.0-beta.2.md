# PokiFreeFall 3.0 (build 2)

- OpenCode Go 模型全量拉取：决策/感知模型列表合并 OpenCode 的多个来源（工作区 Console 全量 `/console/api/v1/models`、Go 目录 `/inference/go/v1/models`、OpenCode 目录 `/inference/v1/models` 以及当前聊天 base 的 `/models`），去重并过滤 embedding 等非对话模型；密钥无权读取的目录会被跳过，其余照常合并。
- 任务日志设置：设置 › 任务日志新增“记录任务日志”开关与“日志详细程度”（简要 / 标准 / 完整），默认开启且为完整；更改即时生效（对下一任务及之后记录的步骤）。
- 默认 iPhone 操作提示词：文字任务主系统提示词与实时语音提示词默认注入“快速、准确操作 iPhone”的操作准则（批量动作、少重复读屏、使用元素引用、失败自适应、确认结果后再报告并立即收尾）。
- 实时语音支持自定义供应商：自定义供应商详情新增“用于实时语音”开关；在 Voice 用途下可为自定义供应商手动添加实时语音模型；实时语音会话使用该供应商第一个地址与 Key 的 Realtime API。
- 资源镜像：开发者磁盘映像（Cryptex / Personalized 全部文件）与 Poki Loopback 快捷指令已保存进本仓库 `mirror/`，PokiCore 与 App 改为从我们的项目地址获取（GitHub 主源，Gitee 回退）。
- 保留 build 1 的全部能力：版本详情下载整体进度、随时取消、断点续传、手动选择 GitHub/Gitee 源，以及更早的任务日志、版本说明、历史版本与回退等。
