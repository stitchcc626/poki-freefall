# PokiFreeFall 3.0 (build 20)

针对 iOS 自动化“反应慢”做性能优化（基于真机 197.3 s / 25 次工具调用的京东上门取件任务日志）。

## 真机耗时分解（build 19）
- 总耗时 197.3 s / 25 次工具调用；Chat 模型 26 轮 = 157.7 s（约 80%，平均 6.07 s/轮，首 token 3.77 s）。
- 决策门 21 次，每次约 0.57 s；其中 8 次拦截（5 次为 swipe/scroll/drag），每次拦截导致额外一轮 Chat（约 6 s，合计约 48 s）。
- 最后一步点击被 Poki Live Activity 抢占，任务在 197 s 处中止。

## 优化
- **决策门精细门控**：只对 tap / long_press / type 询问决策模型；swipe、scroll_to、drag、launch、button、wait、key 等可逆/导航动作直接放行，不再产生无谓请求与误拦。
- **只在高置信否定时阻断**：仅当决策模型 ≥0.85 置信认为动作不适合时才不发送并返回最新屏幕让 Chat 重新规划；0.6–0.85 等不确定/温和否定按“无法判断”回退 Chat 原计划。
- **决策失败冷却**：决策模型报错/超时/无答案后 90 秒内跳过决策门，避免每次动作重复支付失败请求（如地区 403）。
- **提问措辞校准**：明确“合理下一步即答 yes，只在明显错位/矛盾时答 no”，降低误拦。
- **自动化期间隐藏 Live Activity**：开始 iOS 自动化任务时自动隐藏 Poki Live Activity（沿用现有 “Let Poki Hide the Live Activity” 设置），避免横幅覆盖导致点击被抢占、任务中止或额外重试。
- **保持**：决策模型优先、失败/低置信回退 Chat；不改 Chat 模型、路由、其他功能。

## Assets

- `Poki-external-3.0-20.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 20`。
