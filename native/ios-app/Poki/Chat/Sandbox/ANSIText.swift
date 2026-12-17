import Foundation

/// A foreground colour a terminal program asked for with an SGR code. Black has no case: it is
/// unreadable on a dark terminal and the owner's output is shown on both, so codes 30 and 90 are
/// left alone.
enum ANSIColor: Equatable {
    case red, green, yellow, blue, magenta, cyan, white
    case brightRed, brightGreen, brightYellow, brightBlue, brightMagenta, brightCyan, brightWhite
}

struct ANSIStyle: Equatable {
    var color: ANSIColor? = nil
    var bold: Bool = false
    var dim: Bool = false
}

struct ANSISegment: Equatable {
    var text: String
    var style: ANSIStyle
}

/// Turns the raw bytes of a command's output into what a terminal would show: SGR colours, bold and
/// dim become styles; carriage returns overwrite, backspaces step back, tabs expand to 8 columns;
/// every other control character and escape sequence is dropped. It is display-only: the model's
/// text keeps its own bytes.
enum ANSIText {
    /// The output as styled runs of visible text. Neighbouring characters with the same style share a
    /// run; a colour or weight change starts a new one.
    static func segments(_ raw: String) -> [ANSISegment] {
        guard !raw.isEmpty else { return [] }
        var parser = Parser()
        parser.feed(raw)
        return parser.segments()
    }

    /// The same text with styles and control effects applied but nothing invisible: what copying,
    /// VoiceOver and summaries use.
    static func plain(_ raw: String) -> String {
        segments(raw).map(\.text).joined()
    }

    // MARK: - Parser

    private struct Cell {
        var scalar: Unicode.Scalar
        var style: ANSIStyle
    }

    private struct Parser {
        /// Finished lines, then the line being written.
        private var finished: [[Cell]] = []
        private var line: [Cell] = []
        private var cursor = 0
        private var style = ANSIStyle()
        private var scalars: [Unicode.Scalar] = []
        private var i = 0

        init() {}

        mutating func feed(_ raw: String) {
            scalars = Array(raw.unicodeScalars)
            i = 0
            while i < scalars.count {
                let s = scalars[i]
                switch s.value {
                case 0x1B: // ESC
                    escape()
                case 0x9B: // C1 CSI
                    i += 1
                    controlSequence()
                case 0x9D: // C1 OSC
                    i += 1
                    skipStringControl()
                case 0x90, 0x98, 0x9E, 0x9F: // C1 DCS / SOS / PM / APC
                    i += 1
                    skipStringControl()
                case 0x0A: // \n
                    finished.append(line)
                    line = []
                    cursor = 0
                    i += 1
                case 0x0D: // \r
                    cursor = 0
                    i += 1
                case 0x08: // \b
                    if cursor > 0 { cursor -= 1 }
                    i += 1
                case 0x09: // \t
                    let spaces = 8 - (cursor % 8)
                    for _ in 0..<spaces { put(" ") }
                    i += 1
                case 0x00..<0x20, 0x7F: // other C0 controls and DEL
                    i += 1
                case 0x80..<0xA0: // remaining C1 controls
                    i += 1
                default:
                    put(s)
                    i += 1
                }
            }
        }

        /// Writes one visible scalar at the cursor, overwriting what a carriage return or backspace
        /// left there.
        private mutating func put(_ scalar: Unicode.Scalar) {
            let cell = Cell(scalar: scalar, style: style)
            if cursor < line.count {
                line[cursor] = cell
            } else {
                while line.count < cursor { line.append(Cell(scalar: " ", style: style)) }
                line.append(cell)
            }
            cursor += 1
        }

        // MARK: Escapes

        private mutating func escape() {
            i += 1
            guard i < scalars.count else { return }
            let next = scalars[i]
            switch next.value {
            case 0x5B: // [ CSI
                i += 1
                controlSequence()
            case 0x5D: // ] OSC
                i += 1
                skipStringControl()
            case 0x50, 0x58, 0x5E, 0x5F: // P DCS, X SOS, ^ PM, _ APC
                i += 1
                skipStringControl()
            case 0x20...0x2F: // nF escape with intermediate bytes, e.g. ESC ( B
                while i < scalars.count, (0x20...0x2F).contains(scalars[i].value) { i += 1 }
                if i < scalars.count, (0x30...0x7E).contains(scalars[i].value) { i += 1 }
            case 0x30...0x7E: // two-byte escape, e.g. ESC c
                i += 1
            default:
                // A stray ESC before a control or non-ASCII byte: drop only the ESC and let the next
                // scalar be handled on its own.
                break
            }
        }

        /// A CSI sequence: ESC [ parameter bytes (0x30-0x3F), intermediate bytes (0x20-0x2F), one
        /// final byte (0x40-0x7E). Only SGR (final `m`, no intermediates) has an effect; every other
        /// sequence is dropped whole.
        private mutating func controlSequence() {
            let paramStart = i
            while i < scalars.count, (0x30...0x3F).contains(scalars[i].value) { i += 1 }
            let paramEnd = i
            var hasIntermediate = false
            while i < scalars.count, (0x20...0x2F).contains(scalars[i].value) {
                hasIntermediate = true
                i += 1
            }
            guard i < scalars.count, (0x40...0x7E).contains(scalars[i].value) else {
                // Unterminated: drop the rest so no escape bytes show as text.
                i = scalars.count
                return
            }
            let final = scalars[i].value
            i += 1
            guard final == 0x6D, !hasIntermediate else { return }
            applySGR(scalars[paramStart..<paramEnd])
        }

        private mutating func applySGR(_ params: ArraySlice<Unicode.Scalar>) {
            var tokens: [Int] = []
            var value = 0
            var hasDigit = false
            var valid = true
            for s in params {
                if s.value == 0x3B { // ;
                    tokens.append(hasDigit ? value : 0)
                    value = 0
                    hasDigit = false
                } else if (0x30...0x39).contains(s.value) {
                    // Bound the number so a long digit run cannot overflow; anything large is unknown.
                    value = min(value * 10 + Int(s.value - 0x30), 100_000)
                    hasDigit = true
                } else {
                    valid = false
                    break
                }
            }
            guard valid else { return }
            tokens.append(hasDigit ? value : 0)
            for token in tokens {
                switch token {
                case 0:
                    style = ANSIStyle()
                case 1:
                    style.bold = true
                case 2:
                    style.dim = true
                case 22:
                    style.bold = false
                    style.dim = false
                case 30, 90:
                    break // black: no readable colour on both grounds
                case 31: style.color = .red
                case 32: style.color = .green
                case 33: style.color = .yellow
                case 34: style.color = .blue
                case 35: style.color = .magenta
                case 36: style.color = .cyan
                case 37: style.color = .white
                case 39: style.color = nil
                case 91: style.color = .brightRed
                case 92: style.color = .brightGreen
                case 93: style.color = .brightYellow
                case 94: style.color = .brightBlue
                case 95: style.color = .brightMagenta
                case 96: style.color = .brightCyan
                case 97: style.color = .brightWhite
                default:
                    break // unknown SGR: ignored, the text stays
                }
            }
        }

        /// Drops an OSC / DCS / SOS / PM / APC string, through BEL or ST (ESC \\).
        private mutating func skipStringControl() {
            while i < scalars.count {
                let v = scalars[i].value
                if v == 0x07 {
                    i += 1
                    return
                }
                if v == 0x1B {
                    if i + 1 < scalars.count, scalars[i + 1].value == 0x5C {
                        i += 2
                        return
                    }
                    // An ESC inside the string that is not ST: keep looking unless it starts ST.
                    i += 1
                    continue
                }
                if v == 0x9C { // C1 ST
                    i += 1
                    return
                }
                i += 1
            }
        }

        // MARK: Flatten

        mutating func segments() -> [ANSISegment] {
            finished.append(line)
            var result: [ANSISegment] = []
            var currentStyle: ANSIStyle?
            var text = String.UnicodeScalarView()

            func flush() {
                guard let style = currentStyle, !text.isEmpty else { return }
                result.append(ANSISegment(text: String(text), style: style))
                text = String.UnicodeScalarView()
                currentStyle = nil
            }

            for (index, cells) in finished.enumerated() {
                for cell in cells {
                    if let style = currentStyle, style != cell.style { flush() }
                    if currentStyle == nil { currentStyle = cell.style }
                    text.append(cell.scalar)
                }
                if index < finished.count - 1 {
                    if currentStyle == nil { currentStyle = ANSIStyle() }
                    text.append("\n")
                }
            }
            flush()
            return result
        }
    }
}
