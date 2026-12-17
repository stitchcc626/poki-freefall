import SwiftUI

/// The main shell's floating header, laid out as `ChatTopBar` in HomeView.swift: the conversations
/// button on the left when the list opens from here, Poki's picture and name in the middle (`PokiHead`,
/// whose `picturePlace(.top)` anchor `PokiFlight` draws at), and a round glass More menu on the right.
/// The bar has no background of its own; the conversation passes under it.
struct ChatHeaderBar: View {
    var sizes = HomeSizes()
    var status: PokiStatus
    var home: Bool
    /// A task is under way: no new conversation until it ends or is stopped.
    var busy: Bool
    /// Opens the conversations (the drawer on iPhone); nil where the list is always beside the chat.
    var openThreads: (() -> Void)?
    var newConversation: () -> Void
    /// A tap on Poki's name opens the status card.
    var openDetails: () -> Void
    /// Settings › Models, for the menu's Add Model.
    var openModel: () -> Void = {}
    var openCustomization: (() -> Void)? = nil
    /// More menu extensions: sandbox terminal, sandbox browser, this conversation's files, modern
    /// context management, token usage, thinking strength, skills & plugins, device capabilities,
    /// and clearing this conversation.
    var openTerminal: () -> Void = {}
    var openBrowser: () -> Void = {}
    var openConversationFiles: () -> Void = {}
    var openContext: () -> Void = {}
    var openTokenUsage: () -> Void = {}
    var openSkills: () -> Void = {}
    var openCapabilities: () -> Void = {}
    var openDSHBridge: () -> Void = {}
    var clearConversation: () -> Void = {}
    var thinking: ChatThinkingStrength = .current
    var setThinking: (ChatThinkingStrength) -> Void = { _ in }

    var body: some View {
        ZStack(alignment: .top) {
            HStack {
                if let openThreads {
                    Button(action: openThreads) { glyph("line.3.horizontal") }
                        .buttonStyle(.plain)
                        .glassSurface(in: Circle(), interactive: true)
                        .accessibilityLabel(Text("Conversations"))
                        .accessibilityIdentifier("chat.threads")
                        .accessibilityShowsLargeContentViewer {
                            Label("Conversations", systemImage: "line.3.horizontal")
                        }
                }
                Spacer(minLength: 8)
                Menu {
                    Button {
                        newConversation()
                    } label: {
                        Label("New Conversation", systemImage: "square.and.pencil")
                    }
                    .disabled(busy)
                    if let openCustomization {
                        Button {
                            openCustomization()
                        } label: {
                            Label(AppLocalization.text(LocalizedStringResource("Outfits")), systemImage: "hanger")
                        }
                    }
                    Divider()
                    Button { openTerminal() } label: {
                        Label("Open Sandbox Terminal", systemImage: "terminal")
                    }
                    .accessibilityIdentifier("chat.more.terminal")
                    Button { openBrowser() } label: {
                        Label("Open Sandbox Browser", systemImage: "globe")
                    }
                    .accessibilityIdentifier("chat.more.browser")
                    Button { openConversationFiles() } label: {
                        Label("Conversation Files", systemImage: "folder")
                    }
                    .accessibilityIdentifier("chat.more.files")
                    Divider()
                    Button { openContext() } label: {
                        Label("Context Management", systemImage: "text.alignleft")
                    }
                    .accessibilityIdentifier("chat.more.context")
                    Button { openTokenUsage() } label: {
                        Label("Token Usage", systemImage: "chart.bar")
                    }
                    .accessibilityIdentifier("chat.more.tokens")
                    Menu {
                        ForEach(ChatThinkingStrength.allCases) { level in
                            Button {
                                setThinking(level)
                            } label: {
                                if level == thinking {
                                    Label(level.title, systemImage: "checkmark")
                                } else {
                                    Text(level.title)
                                }
                            }
                        }
                    } label: {
                        Label("Thinking Strength · \(thinking.title)", systemImage: "brain")
                    }
                    .accessibilityIdentifier("chat.more.thinking")
                    Divider()
                    Button { openSkills() } label: {
                        Label("Skills & Plugins", systemImage: "puzzlepiece.extension")
                    }
                    .accessibilityIdentifier("chat.more.skills")
                    Button { openCapabilities() } label: {
                        Label("Device Capabilities", systemImage: "lock.shield")
                    }
                    .accessibilityIdentifier("chat.more.capabilities")
                    Button { openDSHBridge() } label: {
                        Label("DSH Bridge", systemImage: "personalhotspot")
                    }
                    .accessibilityIdentifier("chat.more.dshbridge")
                    Divider()
                    Button(role: .destructive) {
                        clearConversation()
                    } label: {
                        Label("Clear This Conversation", systemImage: "trash")
                    }
                    .disabled(busy)
                    .accessibilityIdentifier("chat.more.clear")
                } label: {
                    glyph("ellipsis")
                }
                .buttonStyle(.plain)
                .glassSurface(in: Circle(), interactive: true)
                .accessibilityLabel(Text("More"))
                .accessibilityIdentifier("chat.more")
            }
            .padding(.top, (sizes.avatar - sizes.button) / 2)
            PokiHead(status: status, home: home, openModel: openModel, openDetails: openDetails,
                     openCustomization: openCustomization)
                .allowsHitTesting(!home)
                .accessibilityHidden(home)
                .padding(.horizontal, sizes.button + 12)
        }
        .glassGroup()
        .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 4)
        .frame(maxWidth: 720)
        // A bar's controls stop growing where the system's bars do.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func glyph(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.allo(.body, .semibold))
            .foregroundStyle(Color(.label))
            .frame(width: sizes.button, height: sizes.button)
            .contentShape(.circle)
    }
}
