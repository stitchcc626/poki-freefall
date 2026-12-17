import Foundation

/// A parsed SKILL.md: YAML-style front matter between two "---" lines plus the Markdown body.
/// The subset of YAML understood here covers what DSH skills use in practice: scalar keys,
/// quoted strings, inline lists, dash lists, nested maps (flattened as "parent.child") and
/// block scalars ("|", ">", with optional chomping markers).
struct SkillFrontmatter: Equatable {
    var fields: [String: String]
    var lists: [String: [String]]
    var body: String
    var hadFrontmatter: Bool

    func string(_ key: String) -> String? {
        fields[key.lowercased()]
    }

    func list(_ key: String) -> [String] {
        lists[key.lowercased()] ?? []
    }

    static func parse(_ source: String) -> SkillFrontmatter {
        var text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let lines = text.components(separatedBy: "\n")
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---" else {
            return SkillFrontmatter(fields: [:], lists: [:],
                                    body: text.trimmingCharacters(in: .whitespacesAndNewlines),
                                    hadFrontmatter: false)
        }
        var closeIndex: Int?
        var scan = 1
        while scan < lines.count {
            let trimmed = lines[scan].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." { closeIndex = scan; break }
            scan += 1
        }
        guard let close = closeIndex else {
            return SkillFrontmatter(fields: [:], lists: [:],
                                    body: text.trimmingCharacters(in: .whitespacesAndNewlines),
                                    hadFrontmatter: false)
        }
        let content = Array(lines[1..<close])
        let body = lines[(close + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        var fields: [String: String] = [:]
        var lists: [String: [String]] = [:]
        var index = 0
        while index < content.count {
            let raw = content[index]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { index += 1; continue }
            let indent = raw.prefix(while: { $0 == " " || $0 == "\t" }).count
            if indent > 0 { index += 1; continue }
            guard let colon = raw.firstIndex(of: ":") else { index += 1; continue }
            let key = String(raw[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let rest = String(raw[raw.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            var next = index + 1
            var nested: [String] = []
            while next < content.count {
                let line = content[next]
                if line.trimmingCharacters(in: .whitespaces).isEmpty { nested.append(line); next += 1; continue }
                let nestedIndent = line.prefix(while: { $0 == " " || $0 == "\t" }).count
                if nestedIndent == 0 { break }
                nested.append(line)
                next += 1
            }
            if rest == "|" || rest == "|-" || rest == "|+" || rest == ">" || rest == ">-" || rest == ">+" {
                fields[key] = blockScalar(nested, folded: rest.hasPrefix(">"))
            } else if rest.isEmpty {
                let items = nested.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
                if !items.isEmpty && items.allSatisfy({ $0.hasPrefix("- ") || $0 == "-" }) {
                    lists[key] = items.map { scalar(String($0.dropFirst().trimmingCharacters(in: .whitespaces))) }
                } else {
                    for item in items {
                        guard let marker = item.firstIndex(of: ":") else { continue }
                        let sub = item[..<marker].trimmingCharacters(in: .whitespaces).lowercased()
                        let value = String(item[item.index(after: marker)...]).trimmingCharacters(in: .whitespaces)
                        fields[key + "." + sub] = scalar(value)
                    }
                }
            } else if rest.hasPrefix("[") && rest.hasSuffix("]") {
                let inner = String(rest.dropFirst().dropLast())
                lists[key] = inner.split(separator: ",").map { scalar(String($0).trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
            } else {
                fields[key] = scalar(rest)
            }
            index = next
        }
        return SkillFrontmatter(fields: fields, lists: lists, body: body, hadFrontmatter: true)
    }

    private static func blockScalar(_ lines: [String], folded: Bool) -> String {
        let nonEmpty = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let indents = nonEmpty.map { $0.prefix(while: { $0 == " " || $0 == "\t" }).count }
        let base = indents.min() ?? 0
        let stripped = lines.map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return "" }
            if line.count <= base { return trimmed }
            return String(line.dropFirst(base))
        }
        if folded {
            var result = ""
            var previousBlank = false
            for line in stripped {
                if line.isEmpty {
                    result += "\n"
                    previousBlank = true
                } else {
                    if !result.isEmpty && !previousBlank { result += " " }
                    result += line
                    previousBlank = false
                }
            }
            return result.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return stripped.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func scalar(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespaces)
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            value = String(value.dropFirst().dropLast())
            value = value.replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
        } else if value.count >= 2, value.hasPrefix("'"), value.hasSuffix("'") {
            value = String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        } else if let hash = value.range(of: " #") {
            value = String(value[..<hash.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        return value
    }
}
