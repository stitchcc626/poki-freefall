import Foundation

/// One command in Freefall's line grammar, emitted as soon as its line is complete.
public struct FreefallCommand: Sendable, Equatable, Codable {
    public var sequence: Int
    public var verb: String
    public var arguments: [String]
    public var raw: String

    public init(sequence: Int, verb: String, arguments: [String], raw: String) {
        self.sequence = sequence
        self.verb = verb
        self.arguments = arguments
        self.raw = raw
    }

    /// A normalised one-line form, quotes included where the grammar needs them.
    public var canonical: String {
        let parts = ([verb] + arguments).map { arg -> String in
            let needsQuotes = arg.isEmpty || arg.contains(where: { $0 == " " || $0 == "\t" || $0 == "\"" || $0 == "\n" })
            guard needsQuotes else { return arg }
            let escaped = arg.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
            return "\"\(escaped)\""
        }
        return parts.joined(separator: " ")
    }
}

public enum CommandParseError: Error, Equatable, Sendable {
    case unterminatedQuote
    case missingVerb
    /// One line grew past `CommandStreamParser.maxLineLength`; it is dropped up to its newline.
    case lineTooLong
}

/// Turns a reply that arrives in arbitrary chunks into complete commands, line by line.
/// Nothing waits for the whole reply: a command is emitted the moment its newline arrives.
public struct CommandStreamParser: Sendable {
    /// A line longer than this is not a command: the buffer is dropped instead of growing forever.
    public static let maxLineLength = 1 << 20
    private var buffer: [Character] = []
    private var inQuotes = false
    private var escaping = false
    private var discarding = false
    private var sequence = 0
    private var finished = false

    public init() {}

    /// Feed any fragment of the model's output; returns every command that became complete.
    /// A newline only ends a line outside quotes: `type "a\nb"` is one command.
    public mutating func feed(_ delta: String) -> [Result<FreefallCommand, CommandParseError>] {
        guard !finished else { return [] }
        var out: [Result<FreefallCommand, CommandParseError>] = []
        for ch in delta {
            if discarding {
                // An oversized line is dropped whole: only its closing newline matters.
                if escaping { escaping = false }
                else if inQuotes {
                    if ch == "\\" { escaping = true } else if ch == "\"" { inQuotes = false }
                } else if ch == "\"" { inQuotes = true }
                else if ch == "\n" || ch == "\r" { discarding = false }
                continue
            }
            buffer.append(ch)
            if escaping { escaping = false; continue }
            if inQuotes {
                if ch == "\\" { escaping = true } else if ch == "\"" { inQuotes = false }
                continue
            }
            if ch == "\"" { inQuotes = true; continue }
            if ch == "\n" || ch == "\r" {
                buffer.removeLast()
                let line = String(buffer)
                buffer.removeAll(keepingCapacity: true)
                if let result = parse(line) { out.append(result) }
                continue
            }
            if buffer.count > Self.maxLineLength {
                buffer.removeAll(keepingCapacity: true)
                discarding = true
                out.append(.failure(.lineTooLong))
            }
        }
        return out
    }

    public mutating func finish() -> [Result<FreefallCommand, CommandParseError>] {
        guard !finished else { return [] }
        finished = true
        var out: [Result<FreefallCommand, CommandParseError>] = []
        if !discarding, !buffer.isEmpty, let result = parse(String(buffer)) { out.append(result) }
        buffer.removeAll()
        discarding = false
        return out
    }

    private mutating func parse(_ rawLine: String) -> Result<FreefallCommand, CommandParseError>? {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
        do {
            let command = try CommandStreamParser.parseLine(line, sequence: sequence)
            // Only a command that was emitted takes a sequence number: a malformed line must not
            // leave a gap, or the in-order executor would wait on a sequence that never arrives.
            sequence += 1
            return .success(command)
        } catch let error as CommandParseError {
            return .failure(error)
        } catch {
            return .failure(.missingVerb)
        }
    }

    /// Parses one complete line. Double-quoted arguments support backslash escapes.
    public static func parseLine(_ line: String, sequence: Int) throws -> FreefallCommand {
        let tokens = try tokenize(line)
        guard let verb = tokens.first?.lowercased(), !verb.isEmpty else { throw CommandParseError.missingVerb }
        return FreefallCommand(sequence: sequence, verb: verb, arguments: Array(tokens.dropFirst()), raw: line)
    }

    public static func tokenize(_ line: String) throws -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        var escaping = false
        var sawToken = false
        for ch in line {
            if escaping {
                switch ch {
                case "n": current.append("\n")
                case "t": current.append("\t")
                default: current.append(ch)
                }
                escaping = false
                sawToken = true
                continue
            }
            if inQuotes {
                if ch == "\\" { escaping = true }
                else if ch == "\"" { inQuotes = false }
                else { current.append(ch) }
                continue
            }
            switch ch {
            case "\"":
                inQuotes = true; sawToken = true
            case " ", "\t":
                if sawToken { tokens.append(current); current = ""; sawToken = false }
            default:
                current.append(ch); sawToken = true
            }
        }
        if escaping { throw CommandParseError.unterminatedQuote }
        if inQuotes { throw CommandParseError.unterminatedQuote }
        if sawToken { tokens.append(current) }
        return tokens
    }
}

public extension CommandStreamParser {
    /// Parses a whole script (already complete) into commands; invalid lines are reported in order.
    static func parseScript(_ script: String) -> [Result<FreefallCommand, CommandParseError>] {
        var parser = CommandStreamParser()
        var out = parser.feed(script)
        out.append(contentsOf: parser.finish())
        return out
    }
}
