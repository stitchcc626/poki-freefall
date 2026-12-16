# FreefallKit

Freefall's fast-execution ideas as a small, platform-independent Swift package used by the poki iOS app.

- `CommandStreamParser` — split any fragment stream into complete line commands immediately.
- `PipelinedCommandRunner` — overlap risk checks with the model stream and execute in order.
- `InstantCommandMatcher` — deterministic scroll/back/home/press/type/open/wait without a model.
- `FastSlowRouter` — quick yes/no and pick-one judgments on a fast decider, planner fallback.
- `FrameChangeGate` — change-gated frames with a heartbeat.
- `UnrestrictedMode` / `RefusalDetector` — Unrestricted Mode prompt overlay and refusal recovery text.

Tests: `swift test`. Benchmark: `swift run -c release freefall-bench [out.json]`.
License: MIT (see `LICENSE`). See `docs/freefall-poki.md` in the poki repository for the integration and limits.
