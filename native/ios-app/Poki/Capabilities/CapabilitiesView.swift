import SwiftUI
import UIKit

/// Device Capabilities: every permission this build can ask iOS for, with its live authorization
/// status and an Ask button; the background modes Info.plist declares; and the capabilities iOS
/// keeps behind a provisioning-profile entitlement, listed as such.
struct CapabilitiesView: View {
    @State private var center = CapabilityCenter.shared
    @Environment(\.openURL) private var openURL

    private var permissionKinds: [CapabilityKind] {
        CapabilityKind.allCases.filter { $0.category == .permissions }
    }

    private var gatedKinds: [CapabilityKind] {
        CapabilityKind.allCases.filter { $0.category == .entitlementGated }
    }

    var body: some View {
        List {
            Section {
                ForEach(permissionKinds) { kind in
                    CapabilityRow(kind: kind,
                                  status: center.status(of: kind),
                                  busy: center.busy.contains(kind),
                                  ask: { Task { await center.request(kind) } },
                                  openSettings: openSettings)
                }
            } header: {
                Text("Permissions")
            } footer: {
                Text("PokiFreeFall asks only when you tap Ask, or the first time a feature needs access. After a denial, iOS only changes a permission in Settings.")
                    .font(.footnote)
                    .foregroundStyle(Color(.secondaryLabel))
            }

            BackgroundModesSection()

            Section {
                ForEach(gatedKinds) { kind in
                    CapabilityRow(kind: kind,
                                  status: center.status(of: kind),
                                  busy: false,
                                  ask: {},
                                  openSettings: openSettings)
                }
            } header: {
                Text("Requires an Entitlement")
            } footer: {
                Text("These need a capability that Apple grants to the app's provisioning profile. A sideloaded build signed with a personal Apple Account does not have them, so they stay listed here as unavailable.")
                    .font(.footnote)
                    .foregroundStyle(Color(.secondaryLabel))
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Text("Device Capabilities"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await center.refresh() }
        .task { await center.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await center.refresh() }
        }
        .accessibilityIdentifier("capabilities.list")
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }
}

/// One capability: icon, name, what it is for, live status, and the buttons that apply.
private struct CapabilityRow: View {
    let kind: CapabilityKind
    let status: CapabilityStatus
    let busy: Bool
    let ask: () -> Void
    let openSettings: () -> Void

    private var showsAsk: Bool {
        switch kind.action {
        case .ask: status == .notDetermined
        case .probe: true
        default: false
        }
    }

    private var askLabel: LocalizedStringKey {
        if kind.action == .probe {
            return status == .unknown ? "Check" : "Check Again"
        }
        return "Ask"
    }

    private var showsButtons: Bool { busy || showsAsk || status.needsSettings }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(status.tone.color)
                    .frame(width: 28, height: 28)
                    .background(status.tone.background, in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(kind.title))
                        .font(.body)
                        .foregroundStyle(Color(.label))
                    Text(LocalizedStringKey(kind.detail))
                        .font(.footnote)
                        .foregroundStyle(Color(.secondaryLabel))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text(status.label)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(status.tone.color)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
                    .accessibilityIdentifier("capabilities.status.\(kind.rawValue)")
            }
            if let requirement = kind.requirement {
                Text(verbatim: requirement)
                    .font(.caption.monospaced())
                    .foregroundStyle(Color(.tertiaryLabel))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.leading, 40)
            }
            if showsButtons {
                HStack(spacing: 8) {
                    if busy {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(Text("Checking…"))
                    } else if showsAsk {
                        Button(action: ask) {
                            Text(askLabel)
                        }
                        .buttonStyle(CapabilityCapsuleButtonStyle())
                        .accessibilityIdentifier("capabilities.ask.\(kind.rawValue)")
                    }
                    if status.needsSettings {
                        Button(action: openSettings) {
                            Text("Open Settings")
                        }
                        .buttonStyle(CapabilityCapsuleButtonStyle())
                        .accessibilityIdentifier("capabilities.settings.\(kind.rawValue)")
                    }
                }
                .padding(.leading, 40)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("capabilities.row.\(kind.rawValue)")
    }
}

/// The background modes Info.plist actually declares, read at run time rather than hard-coded.
private struct BackgroundModesSection: View {
    private var declared: [String] { BackgroundModeInfo.declared }
    private var taskIdentifiers: [String] { BackgroundModeInfo.taskIdentifiers }

    var body: some View {
        Section {
            ForEach(declared, id: \.self) { mode in
                let info = BackgroundModeInfo.known[mode]
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: info?.symbol ?? "gearshape")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Tint.blueText)
                        .frame(width: 28, height: 28)
                        .background(Tint.blueSoft, in: .circle)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LocalizedStringKey(info?.title ?? "Unknown Background Mode"))
                            .font(.body)
                            .foregroundStyle(Color(.label))
                        Text(LocalizedStringKey(info?.detail ?? "This build declares a background mode this page does not know."))
                            .font(.footnote)
                            .foregroundStyle(Color(.secondaryLabel))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: mode)
                            .font(.caption.monospaced())
                            .foregroundStyle(Color(.tertiaryLabel))
                    }
                    Spacer(minLength: 8)
                    Text("Declared")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CapabilityTone.good.color)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("capabilities.mode.\(mode)")
            }
            if !taskIdentifiers.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Background task identifiers")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color(.secondaryLabel))
                    ForEach(taskIdentifiers, id: \.self) { identifier in
                        Text(verbatim: identifier)
                            .font(.caption.monospaced())
                            .foregroundStyle(Color(.secondaryLabel))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("capabilities.tasks")
            }
        } header: {
            Text("Background Modes")
        } footer: {
            Text("The modes this build declares in Info.plist. iOS decides when any of them runs: a declared mode adds a way back to the app, never a guarantee.")
                .font(.footnote)
                .foregroundStyle(Color(.secondaryLabel))
        }
    }
}

/// A small capsule button in Poki's blue, matching the Settings page's secondary actions.
private struct CapabilityCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Tint.blueText)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Tint.blueSoft, in: .capsule)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.capsule)
    }
}
