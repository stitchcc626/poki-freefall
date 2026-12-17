import SwiftUI

// Device Capabilities: what this build can ask iOS for, what it has been granted, and what iOS
// keeps behind an entitlement the sideloaded build does not have. Every status shown here is read
// from the system API at the time the page opens; nothing is cached across launches.

/// Where a capability sits on the Device Capabilities page.
enum CapabilityCategory: String, CaseIterable, Identifiable, Sendable {
    /// Permission prompts (purpose strings in Info.plist).
    case permissions
    /// Needs a capability in the provisioning profile (entitlement), not just a purpose string.
    case entitlementGated

    var id: String { rawValue }
}

/// What the button on a row does.
enum CapabilityAction: Equatable, Sendable {
    /// Shows the system prompt while iOS still allows asking.
    case ask
    /// Starts a probe (Local Network has no status API; the probe makes iOS prompt on first use).
    case probe
    /// iOS asks on first use only (Face ID); there is nothing to request on this page.
    case firstUse
    /// Gated by an entitlement that must be in the provisioning profile.
    case entitlement
}

/// One row of the audit.
enum CapabilityKind: String, CaseIterable, Identifiable, Sendable {
    // Permissions.
    case notifications
    case photoLibrary
    case saveToPhotos
    case camera
    case microphone
    case contacts
    case calendars
    case reminders
    case location
    case bluetooth
    case localNetwork
    case motion
    case mediaLibrary
    case speechRecognition
    case faceID
    // Entitlement-gated capabilities (listed truthfully as unavailable on a sideloaded build).
    case health
    case homeKit
    case nfc
    case iCloud
    case weatherKit
    case screenTime
    case pushNotifications
    case criticalAlerts

    var id: String { rawValue }

    var category: CapabilityCategory {
        switch self {
        case .notifications, .photoLibrary, .saveToPhotos, .camera, .microphone, .contacts,
             .calendars, .reminders, .location, .bluetooth, .localNetwork, .motion,
             .mediaLibrary, .speechRecognition, .faceID:
            .permissions
        case .health, .homeKit, .nfc, .iCloud, .weatherKit, .screenTime, .pushNotifications,
             .criticalAlerts:
            .entitlementGated
        }
    }

    var action: CapabilityAction {
        switch self {
        case .localNetwork: .probe
        case .faceID: .firstUse
        case .health, .homeKit, .nfc, .iCloud, .weatherKit, .screenTime, .pushNotifications,
             .criticalAlerts:
            .entitlement
        case .notifications, .photoLibrary, .saveToPhotos, .camera, .microphone, .contacts,
             .calendars, .reminders, .location, .bluetooth, .motion, .mediaLibrary,
             .speechRecognition:
            .ask
        }
    }

    /// English key in Shared/Localizable.xcstrings.
    var title: String {
        switch self {
        case .notifications: "Notifications"
        case .photoLibrary: "Photo Library"
        case .saveToPhotos: "Save to Photos"
        case .camera: "Camera"
        case .microphone: "Microphone"
        case .contacts: "Contacts"
        case .calendars: "Calendars"
        case .reminders: "Reminders"
        case .location: "Location"
        case .bluetooth: "Bluetooth"
        case .localNetwork: "Local Network"
        case .motion: "Motion & Fitness"
        case .mediaLibrary: "Apple Music"
        case .speechRecognition: "Speech Recognition"
        case .faceID: "Face ID"
        case .health: "Health"
        case .homeKit: "HomeKit"
        case .nfc: "NFC"
        case .iCloud: "iCloud"
        case .weatherKit: "WeatherKit"
        case .screenTime: "Screen Time"
        case .pushNotifications: "Push Notifications"
        case .criticalAlerts: "Critical Alerts"
        }
    }

    /// English key in Shared/Localizable.xcstrings: what the capability is for on this iPhone.
    var detail: String {
        switch self {
        case .notifications: "Approvals, finished tasks and other alerts shown while Poki is in the background."
        case .photoLibrary: "Lets agents see your photos when a task needs to attach one to a message."
        case .saveToPhotos: "Lets agents save a picture they fetch to Photos."
        case .camera: "Takes photos to send in a message and scans the pairing code that Poki Setup shows on your computer."
        case .microphone: "Listens while you talk to Poki in Voice and records audio for dictation."
        case .contacts: "Lets agents look up a contact's name and details when you ask them to."
        case .calendars: "Lets agents read and add calendar events when you ask them to."
        case .reminders: "Lets agents read and add reminders when you ask them to."
        case .location: "Keeps Poki running in the background while it is on. Poki never reads or sends your location."
        case .bluetooth: "Lets agents talk to nearby Bluetooth devices when you ask them to."
        case .localNetwork: "Reaches developer services on this iPhone, your Mac and the voice bridge on your local network."
        case .motion: "Lets agents read walking, running, cycling and other activity when you ask them to."
        case .mediaLibrary: "Lets agents search your Apple Music library when you ask them to."
        case .speechRecognition: "Transcribes dictation and app audio on this iPhone."
        case .faceID: "Unlocks Screen History. Face ID asks the first time it is used; there is no separate permission to request here."
        case .health: "Read and write health data such as steps, heart rate and workouts."
        case .homeKit: "Query and control smart-home accessories."
        case .nfc: "Read and write NFC tags."
        case .iCloud: "Sync data through iCloud and CloudKit."
        case .weatherKit: "Read weather data with WeatherKit."
        case .screenTime: "Read app and website usage, and manage Screen Time."
        case .pushNotifications: "Receive silent and visible remote notifications from your own relay."
        case .criticalAlerts: "Deliver Critical Alerts that sound through Focus and silent mode."
        }
    }

    /// The symbol on the row.
    var symbol: String {
        switch self {
        case .notifications: "bell.badge"
        case .photoLibrary: "photo.on.rectangle"
        case .saveToPhotos: "photo.badge.plus"
        case .camera: "camera"
        case .microphone: "mic"
        case .contacts: "person.crop.circle"
        case .calendars: "calendar"
        case .reminders: "checklist"
        case .location: "location"
        case .bluetooth: "antenna.radiowaves.left.and.right"
        case .localNetwork: "network"
        case .motion: "figure.walk"
        case .mediaLibrary: "music.note.list"
        case .speechRecognition: "waveform"
        case .faceID: "faceid"
        case .health: "heart.text.square"
        case .homeKit: "house"
        case .nfc: "wave.3.right"
        case .iCloud: "icloud"
        case .weatherKit: "sun.max"
        case .screenTime: "hourglass"
        case .pushNotifications: "bell.and.waves.left.and.right"
        case .criticalAlerts: "exclamationmark.triangle"
        }
    }

    /// The entitlement a profile must carry for an entitlement-gated row; nil for permissions.
    var requirement: String? {
        switch self {
        case .health: "com.apple.developer.healthkit"
        case .homeKit: "com.apple.developer.homekit"
        case .nfc: "com.apple.developer.nfc.readersession.formats"
        case .iCloud: "com.apple.developer.icloud-services + icloud-container-identifiers"
        case .weatherKit: "com.apple.developer.weatherkit"
        case .screenTime: "com.apple.developer.family-controls"
        case .pushNotifications: "aps-environment"
        case .criticalAlerts: "com.apple.developer.usernotifications.critical-alerts"
        case .notifications, .photoLibrary, .saveToPhotos, .camera, .microphone, .contacts,
             .calendars, .reminders, .location, .bluetooth, .localNetwork, .motion,
             .mediaLibrary, .speechRecognition, .faceID:
            nil
        }
    }

    /// The Info.plist purpose-string key the permission needs; shown in the report, not the UI.
    var purposeKey: String? {
        switch self {
        case .notifications: nil
        case .photoLibrary: "NSPhotoLibraryUsageDescription"
        case .saveToPhotos: "NSPhotoLibraryAddUsageDescription"
        case .camera: "NSCameraUsageDescription"
        case .microphone: "NSMicrophoneUsageDescription"
        case .contacts: "NSContactsUsageDescription"
        case .calendars: "NSCalendarsFullAccessUsageDescription"
        case .reminders: "NSRemindersFullAccessUsageDescription"
        case .location: "NSLocationWhenInUseUsageDescription"
        case .bluetooth: "NSBluetoothAlwaysUsageDescription"
        case .localNetwork: "NSLocalNetworkUsageDescription"
        case .motion: "NSMotionUsageDescription"
        case .mediaLibrary: "NSAppleMusicUsageDescription"
        case .speechRecognition: "NSSpeechRecognitionUsageDescription"
        case .faceID: "NSFaceIDUsageDescription"
        case .health, .homeKit, .nfc, .iCloud, .weatherKit, .screenTime, .pushNotifications,
             .criticalAlerts:
            nil
        }
    }
}

/// The normalised answer iOS gives about one capability.
enum CapabilityStatus: Equatable, Sendable {
    case notDetermined
    case authorized
    /// Photos or Contacts: access to the items the person picked.
    case limited
    case denied
    case restricted
    /// Location: while the app is in use.
    case whenInUse
    /// Location: always.
    case always
    /// Calendars or Reminders: add events without reading them.
    case writeOnly
    /// Notifications: quiet provisional authorisation.
    case provisional
    /// Notifications: App Clip style ephemeral authorisation.
    case ephemeral
    /// Face ID enrolled and usable.
    case available
    /// Face ID is not set up on this iPhone.
    case notEnrolled
    /// No hardware, or the feature is off on this device.
    case unavailable
    /// Local Network before the first probe (iOS has no status API for it).
    case unknown
    /// A prompt or probe is in flight.
    case checking
    /// Needs a provisioning-profile entitlement this build does not have.
    case needsEntitlement(String)
    /// The Info.plist purpose string is missing, so iOS would end the app on the request.
    case missingPurpose(String)

    /// English key in Shared/Localizable.xcstrings.
    var label: LocalizedStringResource {
        switch self {
        case .notDetermined: LocalizedStringResource("Not Asked Yet")
        case .authorized: LocalizedStringResource("Allowed")
        case .limited: LocalizedStringResource("Limited Access")
        case .denied: LocalizedStringResource("Denied")
        case .restricted: LocalizedStringResource("Restricted")
        case .whenInUse: LocalizedStringResource("While Using")
        case .always: LocalizedStringResource("Always")
        case .writeOnly: LocalizedStringResource("Write Only")
        case .provisional: LocalizedStringResource("Provisional")
        case .ephemeral: LocalizedStringResource("Ephemeral")
        case .available: LocalizedStringResource("Available")
        case .notEnrolled: LocalizedStringResource("Not Set Up")
        case .unavailable: LocalizedStringResource("Unavailable")
        case .unknown: LocalizedStringResource("Not Checked")
        case .checking: LocalizedStringResource("Checking…")
        case .needsEntitlement: LocalizedStringResource("Needs Entitlement")
        case .missingPurpose: LocalizedStringResource("Missing Purpose String")
        }
    }

    var tone: CapabilityTone {
        switch self {
        case .authorized, .available, .always, .whenInUse:
            .good
        case .limited, .writeOnly, .provisional, .ephemeral, .notEnrolled, .missingPurpose:
            .caution
        case .denied, .restricted, .unavailable:
            .bad
        case .notDetermined, .unknown, .checking:
            .neutral
        case .needsEntitlement:
            .locked
        }
    }

    /// iOS only changes these in Settings; the row offers Open Settings.
    var needsSettings: Bool {
        switch self {
        case .denied, .restricted, .limited, .writeOnly: true
        default: false
        }
    }
}

/// Colours of a status label and the row icon, in the app's own light and dark values.
enum CapabilityTone {
    case neutral
    case good
    case caution
    case bad
    case locked

    var color: Color {
        switch self {
        case .neutral: Color(.secondaryLabel)
        case .good: Color(light: 0x0E6B3C, dark: 0x74E3A8)
        case .caution: Color(light: 0x7A4B00, dark: 0xFFD280)
        case .bad: Color(light: 0x8C1D22, dark: 0xFFA3A6)
        case .locked: Color(.tertiaryLabel)
        }
    }

    var background: Color {
        switch self {
        case .neutral: Color(.secondarySystemFill)
        case .good: Color(light: 0xE4F6EC, dark: 0x0D2E1D)
        case .caution: Color(light: 0xFFF4DC, dark: 0x33270A)
        case .bad: Color(light: 0xFDECEC, dark: 0x3A1517)
        case .locked: Color(.tertiarySystemFill)
        }
    }
}

/// A UIBackgroundMode this build can declare, with its title and what it does here. The page
/// lists whatever Info.plist actually declares; unknown values fall back to their raw name.
enum BackgroundModeInfo {
    static let known: [String: (title: String, detail: String, symbol: String)] = [
        "audio": ("Audio", "Plays audio and keeps a silent audio session alive while Poki is on, so it is not suspended.", "speaker.wave.2"),
        "location": ("Location Updates", "Keeps Poki running with background location updates when silent audio cannot, with the blue location pill.", "location"),
        "fetch": ("Background App Refresh", "Wakes Poki now and then with a BGAppRefreshTask so the keeper can start again.", "arrow.clockwise"),
        "processing": ("Background Processing", "Runs a short BGProcessingTask to tidy up while the iPhone is idle; iOS decides when.", "gearshape.2"),
        "remote-notification": ("Remote Notifications", "Wakes Poki for silent and visible push notifications when the signing profile has push enabled.", "bell.badge"),
        "bluetooth-central": ("Bluetooth LE Central", "Keeps Poki running while it is connected to Bluetooth LE accessories.", "antenna.radiowaves.left.and.right"),
        "bluetooth-peripheral": ("Bluetooth LE Peripheral", "Keeps Poki running while it advertises as a Bluetooth LE accessory.", "dot.radiowaves.left.and.right"),
        "screen-capture": ("Screen Capture", "Keeps screen capture running in the background.", "rectangle.dashed"),
    ]

    /// The values this build declares in Info.plist, in Info.plist order.
    static var declared: [String] {
        (Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]) ?? []
    }

    /// The task identifiers declared in Info.plist.
    static var taskIdentifiers: [String] {
        (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]) ?? []
    }
}
