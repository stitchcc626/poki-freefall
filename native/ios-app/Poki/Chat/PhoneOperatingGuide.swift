import Foundation

/// Short, always-on operation rules appended to chat tasks and voice turns so the model
/// spends its steps on the phone instead of narrating or re-reading the same screen.
enum PhoneOperatingGuide {
    static let chat = """
# Fast, accurate iPhone operation
- Reuse the screen already in context: call look only when no current screen is available or the last action changed what is visible.
- Prefer one do call that batches the next actions, or do {path: ...} when the taps are known; do not send one call per tap.
- Think at most one short sentence between calls. Do not narrate each step or restate the screen.
- Tap and type only with refs from the latest look. Never invent refs or guess coordinates.
- Read every action's result. If it failed, adjust from the new screen; after the same failure twice, stop and report it.
- Claim success only after the final screen confirms the requested result.
- Once the result is verified, call finish_task immediately; no extra look or status call.
"""

    static let voice = """
# Fast, accurate operation
- Answer in one sentence, or call the tool directly; do not narrate what you are about to do.
- Batch the next actions in one do call with refs from the latest look, and do not repeat an identical look.
- Say it succeeded only after the result is confirmed on screen.
"""
}
