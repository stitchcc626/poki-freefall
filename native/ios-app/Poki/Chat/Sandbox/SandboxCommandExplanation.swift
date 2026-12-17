//
//  SandboxCommandExplanation.swift
//  Poki
//
//  A sandbox command put into words for the interface: neither the raw command line nor the output
//  is shown in the chat or the Console room any more. Every command is one explanation row (icon,
//  a readable title, one sentence of detail and, once it succeeded, a result line); tapping the
//  row opens the command box with the original command and its output.
//

import Foundation

/// One sandbox command's explanation. Strings are already localized (through `localize`).
struct SandboxCommandExplanation: Equatable {
    enum Icon: String, Equatable {
        case chart, spark, package, folder, doc, net, terminal

        /// The SF Symbol shown in the row's icon tile.
        var symbolName: String {
            switch self {
            case .chart: return "chart.bar"
            case .spark: return "chevron.left.forwardslash.chevron.right"
            case .package: return "shippingbox"
            case .folder: return "folder"
            case .doc: return "doc.text"
            case .net: return "arrow.down.to.line"
            case .terminal: return "terminal"
            }
        }
    }

    var icon: Icon
    var title: String
    var detail: String
    /// The result shown under a command that succeeded; nil while it runs or when it did not say.
    var result: String?

    /// The result line for this command: only once it succeeded.
    func resultLine(for command: SandboxCommand) -> String? {
        command.status == .succeeded ? result : nil
    }
}

enum SandboxCommandExplainer {
    /// The rules over a localize function so they can be exercised without the app's bundle.
    /// `localize` receives an English catalog key (with %@ placeholders, formatted with `String(format:)`).
    static func explain(_ command: SandboxCommand, localize: (String) -> String) -> SandboxCommandExplanation {
        let raw = command.command.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = raw.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }).map(String.init)
        let first = (parts.first ?? "").lowercased()
        let args = Array(parts.dropFirst())
        let task = task(from: command.output)
        func L(_ key: String) -> String { localize(key) }
        func F(_ key: String, _ arguments: CVarArg...) -> String { String(format: localize(key), arguments: arguments) }

        if first == "python" || first == "python3" {
            let script = args.first ?? ""
            switch script {
            case "analyze.py":
                return SandboxCommandExplanation(icon: .chart,
                                                 title: L("Run data analysis script analyze.py"),
                                                 detail: L("Read sales_2026.csv, group by month and draw a trend chart"),
                                                 result: L("Generated chart.png (84 KB)"))
            case "work.py":
                let detail = task.map { F("Handling in the sandbox: %@", $0) } ?? L("Handling your request in the sandbox")
                return SandboxCommandExplanation(icon: .spark, title: L("Run work script work.py"), detail: detail,
                                                 result: L("Generated result.md"))
            case "-c", "-m":
                return SandboxCommandExplanation(icon: .spark, title: L("Run a Python snippet"),
                                                 detail: L("Run inline code or a module in the Linux sandbox"), result: L("Executed"))
            default:
                if !script.isEmpty, !script.hasPrefix("-") {
                    return SandboxCommandExplanation(icon: .spark, title: F("Run Python script %@", clip(script, 30)),
                                                     detail: L("Runs the script in the Linux sandbox"), result: L("Executed"))
                }
                return SandboxCommandExplanation(icon: .spark, title: L("Run Python"),
                                                 detail: L("Run the Python interpreter in the Linux sandbox"), result: L("Executed"))
            }
        }
        if first == "pip" || first == "pip3" {
            var tokens = args
            let installAt = tokens.firstIndex(of: "install")
            if let installAt {
                tokens = Array(tokens[tokens.index(after: installAt)...])
            }
            let packages = tokens.filter { !$0.hasPrefix("-") && !$0.contains(".") }
            let separator = L("List Separator")
            let packageText: String
            if packages.isEmpty {
                packageText = L("the required Python packages")
            } else {
                packageText = clip(packages.prefix(3).joined(separator: separator), 30)
            }
            if installAt != nil {
                return SandboxCommandExplanation(icon: .package, title: L("Install Python dependencies"),
                                                 detail: F("Download and install %@", packageText), result: L("Installed"))
            }
            return SandboxCommandExplanation(icon: .package, title: L("Manage Python dependencies"),
                                             detail: F("Manage %@ with pip", packageText), result: L("Finished"))
        }

        let arguments = clip(args.joined(separator: " "), 40)
        switch first {
        case "ls", "tree":
            return SandboxCommandExplanation(icon: .folder, title: L("List workspace files"),
                                             detail: arguments.isEmpty ? L("List the files in /var/poki/workspace") : F("List %@", arguments), result: nil)
        case "cat", "head", "tail":
            let file = args.last ?? ""
            return SandboxCommandExplanation(icon: .doc, title: L("View file contents"),
                                             detail: file.isEmpty ? L("Read a file in the workspace") : F("Read %@", clip(file, 36)), result: nil)
        case "mkdir":
            return SandboxCommandExplanation(icon: .folder, title: L("Create a workspace folder"), detail: arguments.isEmpty ? L("New folder") : arguments, result: nil)
        case "grep", "rg":
            return SandboxCommandExplanation(icon: .doc, title: L("Search file contents"), detail: arguments.isEmpty ? L("Find text in files") : arguments, result: nil)
        case "curl", "wget":
            return SandboxCommandExplanation(icon: .net, title: L("Fetch a web resource"), detail: arguments.isEmpty ? L("Download a link's content") : arguments, result: nil)
        case "git":
            return SandboxCommandExplanation(icon: .net, title: L("Sync a code repository"), detail: arguments.isEmpty ? L("Run a git operation") : arguments, result: nil)
        case "node":
            let script = args.first ?? ""
            return SandboxCommandExplanation(icon: .spark, title: F("Run Node script %@", clip(script, 30)),
                                             detail: L("Runs the script in the Linux sandbox"), result: L("Executed"))
        case "bash", "sh":
            return SandboxCommandExplanation(icon: .spark, title: L("Run a Shell script"), detail: arguments.isEmpty ? L("Run a Shell command") : arguments, result: L("Executed"))
        case "echo":
            return SandboxCommandExplanation(icon: .doc, title: L("Print some text"), detail: arguments.isEmpty ? L("Print text to the output") : arguments, result: nil)
        case "rm":
            return SandboxCommandExplanation(icon: .folder, title: L("Delete files or folders"), detail: arguments.isEmpty ? L("Clean up in the sandbox") : arguments, result: nil)
        case "cp", "mv":
            return SandboxCommandExplanation(icon: .folder, title: first == "cp" ? L("Copy files or folders") : L("Move files or folders"), detail: arguments, result: nil)
        case "chmod":
            return SandboxCommandExplanation(icon: .folder, title: L("Change file permissions"), detail: arguments, result: nil)
        case "unzip", "tar", "gunzip":
            return SandboxCommandExplanation(icon: .package, title: L("Extract files"), detail: arguments.isEmpty ? L("Unpack an archive") : arguments, result: nil)
        case "pwd":
            return SandboxCommandExplanation(icon: .folder, title: L("Show the working directory"), detail: L("Shows the working path in the Linux sandbox"), result: nil)
        case "cd":
            return SandboxCommandExplanation(icon: .folder, title: L("Change the working directory"), detail: arguments.isEmpty ? L("Enter a subfolder") : arguments, result: nil)
        default:
            return SandboxCommandExplanation(icon: .terminal, title: L("Run a sandbox command"),
                                             detail: L("Runs in the Linux sandbox · tap to see the command box"), result: nil)
        }
    }

    /// The first `task: ` line of the output, clipped: what the work script is handling.
    static func task(from output: String) -> String? {
        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.hasPrefix("task: ") else { continue }
            let value = clip(String(text.dropFirst("task: ".count)), 36)
            return value.isEmpty ? nil : value
        }
        return nil
    }

    /// Whitespace collapsed to single spaces, then clipped to `limit` characters with an ellipsis.
    static func clip(_ value: String, _ limit: Int) -> String {
        let collapsed = value.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }).joined(separator: " ")
        guard limit > 0, collapsed.count > limit else { return collapsed }
        return String(collapsed.prefix(limit - 1)) + "…"
    }
}
