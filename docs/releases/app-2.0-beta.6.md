# PokiFreeFall 2.0 (build 6)

- 性能：参考 DeskDive 的帧变化检测与上下文缓存思路——普通聊天每次请求默认最多附带最近 2 张工具截图（语音保持 1 张）；连续完全相同的画面不重复附带图片；相同截图 PNG 复用上次 JPEG/缩略图编码。
- 完全汉化：补齐全部界面、按钮、提示与报错的简体中文文案，清理半汉化表述；专有名词（OpenAI、Apple ID 等）保留原名。
- 决策模型：适配 jev（System One / OpenAI Decisions），模型列表拉取与决策请求补齐 OpenCode 所需请求头与超时设置。
- 版本仍为 2.0，build 由 5 升至 6。

## Assets

- `Poki-external-2.0-6.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 2.0`，`CFBundleVersion = 6`。
- `SHA256SUMS`：上述 IPA 的 SHA-256。

已安装旧版本的设备可在 Settings › Signing & Updates 检查到本更新并下载。
