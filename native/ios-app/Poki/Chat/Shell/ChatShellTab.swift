import Foundation

/// The rooms of the main shell, in the order the bottom bar shows them.
enum ChatShellTab: String, CaseIterable, Identifiable {
    case chat, console, files, dsh

    var id: String { rawValue }

    /// The tab's name, for its accessibility label and the room's title.
    var title: String {
        switch self {
        case .chat: AppLocalization.text(LocalizedStringResource("Chat"))
        case .console: AppLocalization.text(LocalizedStringResource("Console"))
        case .files: AppLocalization.text(LocalizedStringResource("Files"))
        case .dsh: AppLocalization.text(LocalizedStringResource("DSH"))
        }
    }

    /// The outline symbol shown while the tab is not selected.
    var symbol: String {
        switch self {
        case .chat: "bubble.left"
        case .console: "terminal"
        case .files: "folder"
        case .dsh: "personalhotspot"
        }
    }

    /// The filled symbol shown on the ink capsule while the tab is selected.
    var filledSymbol: String {
        switch self {
        case .chat: "bubble.left.fill"
        case .console: "terminal.fill"
        case .files: "folder.fill"
        case .dsh: "personalhotspot"
        }
    }
}
