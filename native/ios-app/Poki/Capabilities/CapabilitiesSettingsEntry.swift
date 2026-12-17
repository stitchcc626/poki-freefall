import SwiftUI

// The Settings entry for Device Capabilities. The row reuses SettingsRow so it matches the other
// rows on the Settings home; CapabilitiesEntryLink is a ready-made destination-based NavigationLink.

/// The row alone, for a Settings list that navigates by value.
struct CapabilitiesSettingsRow: View {
    var body: some View {
        SettingsRow(title: "Device Capabilities",
                    caption: "Permissions, sensors and background modes",
                    symbol: "checklist")
    }
}

/// The row and its NavigationLink, for a Settings list that navigates by destination.
struct CapabilitiesEntryLink: View {
    var body: some View {
        NavigationLink {
            CapabilitiesView()
        } label: {
            CapabilitiesSettingsRow()
        }
        .accessibilityIdentifier("details.capabilities")
    }
}
