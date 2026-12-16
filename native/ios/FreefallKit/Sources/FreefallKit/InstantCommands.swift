import Foundation

/// Commands that need no model at all: Freefall's instant grammar, mapped onto actions the phone
/// can run (scroll, press, back, home, open, type, wait).
public enum InstantCommand: Sendable, Equatable, Codable {
    case scroll(direction: String, amount: Int)
    case press(keys: String)
    case back
    case home
    case open(String)
    case type(String)
    case wait(ms: Int)

    public var command: FreefallCommand {
        switch self {
        case .scroll(let direction, let amount):
            return FreefallCommand(sequence: 0, verb: "scroll", arguments: [direction, String(max(1, amount))], raw: "")
        case .press(let keys):
            return FreefallCommand(sequence: 0, verb: "press", arguments: [keys], raw: "")
        case .back:
            return FreefallCommand(sequence: 0, verb: "back", arguments: [], raw: "")
        case .home:
            return FreefallCommand(sequence: 0, verb: "home", arguments: [], raw: "")
        case .open(let target):
            return FreefallCommand(sequence: 0, verb: "open", arguments: [target], raw: "")
        case .type(let text):
            return FreefallCommand(sequence: 0, verb: "type", arguments: [text], raw: "")
        case .wait(let ms):
            return FreefallCommand(sequence: 0, verb: "wait", arguments: [String(ms)], raw: "")
        }
    }

    public var line: String { command.canonical }
}

/// Matches a plain-language request that is fully determined, so the planner model can be skipped.
public enum InstantCommandMatcher {
    public static func match(_ input: String) -> InstantCommand? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "。.!！?？,，;；"))
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()

        // Scroll: direction plus an optional count or 'a bit'.
        for (prefix, direction) in [("scroll down", "down"), ("scroll up", "up"), ("向下滚动", "down"), ("往下滚动", "down"), ("往下滚", "down"), ("向下滚", "down"), ("向上滚动", "up"), ("往上滚动", "up"), ("往上滚", "up"), ("向上滚", "up")] {
            guard lower.hasPrefix(prefix) else { continue }
            let rest = lower.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if rest.isEmpty || rest == "a bit" || rest == "一点" || rest == "一下" { return .scroll(direction: direction, amount: 1) }
            let digits = rest.replacingOccurrences(of: "次", with: "").replacingOccurrences(of: "screens", with: "").replacingOccurrences(of: "screen", with: "").trimmingCharacters(in: .whitespaces)
            if let n = Int(digits), n > 0, n <= 20 { return .scroll(direction: direction, amount: n) }
            return nil
        }

        // Back and home.
        if ["back", "go back", "返回", "后退", "回上一页", "上一页"].contains(lower) { return .back }
        if ["home", "go home", "回到桌面", "回桌面", "回到主屏幕", "主屏幕", "回主屏"].contains(lower) { return .home }

        // Tab and zoom shortcuts.
        if ["next tab", "下一个标签页", "下一标签页", "切换到下一个标签页"].contains(lower) { return .press(keys: "cmd+tab") }
        if ["previous tab", "prev tab", "上一个标签页", "上一标签页", "切换到上一个标签页"].contains(lower) { return .press(keys: "cmd+shift+tab") }
        if ["zoom in", "放大"].contains(lower) { return .press(keys: "cmd+=") }
        if ["zoom out", "缩小"].contains(lower) { return .press(keys: "cmd+-") }

        // press <keys>
        for prefix in ["press ", "按键 ", "按 "] where lower.hasPrefix(prefix) {
            let keys = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if !keys.isEmpty { return .press(keys: keys.lowercased()) }
        }

        // type <text> / 输入 <text>
        for prefix in ["type ", "输入", "打字 "] where lower.hasPrefix(prefix) {
            var rest = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if rest.count >= 2, rest.hasPrefix("\""), rest.hasSuffix("\"") { rest = String(rest.dropFirst().dropLast()) }
            if !rest.isEmpty { return .type(rest) }
        }

        // open <app or url>
        for prefix in ["open ", "打开 ", "打开"] where lower.hasPrefix(prefix) {
            var rest = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if rest.count >= 2, rest.hasPrefix("\""), rest.hasSuffix("\"") { rest = String(rest.dropFirst().dropLast()) }
            if !rest.isEmpty { return .open(rest) }
        }

        // wait <n> ms / s
        if lower.hasPrefix("wait ") || lower.hasPrefix("等待") {
            let rest = lower.hasPrefix("wait ") ? String(lower.dropFirst(5)) : String(lower.dropFirst(2))
            let cleaned = rest.replacingOccurrences(of: " ", with: "")
            if cleaned.hasSuffix("ms") || cleaned.hasSuffix("毫秒") {
                let digits = cleaned.replacingOccurrences(of: "ms", with: "").replacingOccurrences(of: "毫秒", with: "")
                if let n = Int(digits), n >= 0, n <= 30_000 { return .wait(ms: n) }
            } else if cleaned.hasSuffix("s") || cleaned.hasSuffix("秒") {
                let digits = cleaned.replacingOccurrences(of: "s", with: "").replacingOccurrences(of: "秒", with: "")
                if let n = Double(digits), n >= 0, n <= 30 { return .wait(ms: Int(n * 1000)) }
            }
        }
        return nil
    }
}
