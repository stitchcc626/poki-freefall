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
}

/// Turns a reply that arrives in arbitrary chunks into complete commands, line by line.
/// Nothing waits for the whole reply: a command is emitted the moment its newline arrives.
public struct CommandStreamParser: Sendable {
    private var buffer = ""
    private var sequence = 0
    private var finished = false

    public init() {}

    /// Feed any fragment of the model's output; returns every command that became complete.
    public mutating func feed(_ delta: String) -> [Result<FreefallCommand, CommandParseError>] {
        guard !finished else { return [] }
        buffer += delta
        var out: [Result<FreefallCommand, CommandParseError>] = []
        while let newline = buffer.firstIndex(where: { $0 == "\n" || $0 == "\r" }) {
            let line = String(buffer[buffer.startIndex..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
            if let result = parse(line) { out.append(result) }
        }
        return out
    }

    public mutating func finish() -> [Result<FreefallCommand, CommandParseError>] {
        guard !finished else { return [] }
        finished = true
        var out: [Result<FreefallCommand, CommandParseError>] = []
        if !buffer.isEmpty, let result = parse(buffer) { out.append(result) }
        buffer = ""
        return out
    }

    private mutating func parse(_ rawLine: String) -> Result<FreefallCommand, CommandParseError>? {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
        let seq = sequence
        sequence += 1
        do {
            return .success(try CommandStreamParser.parseLine(line, sequence: seq))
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
