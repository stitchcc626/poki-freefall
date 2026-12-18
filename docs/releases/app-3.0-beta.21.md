# PokiFreeFall 3.0 (build 21)

修复决策门在部分动作上不询问决策模型（gemini-decision-1）的问题：build 20 把门控收窄为“整批动作必须都是 tap/long_press/type”，导致 `launch`（打开 App）以及 `path` 里的 tap 等交互动作被直接放行，只会调用 Chat 模型 deepseek。

## 真机证据（build 20，3.0 (20)）
- AppLog：`third-party decision model gemini-decision-1 uses systemOne (saved) at https://opencode.ai/inference/go/systemone/v1/systemone`，18:00–18:13 共 12 次决策调用全部成功返回概率（0.77–0.95）。
- 18:20:55「Open Calculator」、18:22:14「Open IPhoneClient（支付宝）」两项任务的 `do` 仅为 `launch` 动作，无任何 `[decisions]` 行。
- 18:01:31 一个 `path` 内的 Tap 动作同样没有决策调用（批次不是纯 tap 顶层对象）。

## 修复
- **门控范围**：`gatedActionKeys` 增加 `launch`、`run`；`path` / `choose` 内部的步骤递归判断。
- **批次判断**：由“整批全部为门控动作”改为“批次中任一动作属于门控动作（含 path 步骤）即询问决策模型”。
- **保留 build 20 优化**：高置信 0.85 才拦截、失败 90 s 冷却、问法、自动化期间隐藏 Live Activity；纯导航动作（swipe/scroll/drag/wait/key/button）仍不门控。
- Chat 模型（deepseek-v4.1-flash）等其他配置不变。

## Assets

- `Poki-external-3.0-21.ipa`：未签名 arm64 IPA，Bundle ID `nz.zheha.pokifreefall`，`CFBundleShortVersionString = 3.0`，`CFBundleVersion = 21`。