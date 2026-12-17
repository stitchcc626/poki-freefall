import AVFoundation
import Contacts
import CoreMotion
import EventKit
import Foundation
import MediaPlayer
import Observation
import Photos
import Speech
import UserNotifications

/// The Device Capabilities page's model: reads every authorization status iOS exposes without
/// prompting, and asks for one capability at a time when the person taps a row's button.
@MainActor
@Observable
final class CapabilityCenter {
    static let shared = CapabilityCenter()

    /// The latest reading of each capability.
    private(set) var statuses: [CapabilityKind: CapabilityStatus] = [:]
    /// Capabilities with a prompt or probe in flight.
    private(set) var busy: Set<CapabilityKind> = []
    private(set) var isRefreshing = false
    private(set) var lastRefreshed: Date?

    @ObservationIgnored private let locationProbe = LocationProbe()
    @ObservationIgnored private let bluetoothProbe = BluetoothProbe()
    @ObservationIgnored private let localNetworkProbe = LocalNetworkProbe()
    @ObservationIgnored private let motionProbe = MotionProbe()
    // The stores are kept while a request is pending: EventKit and Contacts need their store alive.
    @ObservationIgnored private var contactsStore: CNContactStore?
    @ObservationIgnored private var eventStore: EKEventStore?

    init() {
        statuses = Dictionary(uniqueKeysWithValues: CapabilityKind.allCases.map { ($0, initialStatus(for: $0)) })
        locationProbe.onChange = { [weak self] status in self?.statuses[.location] = status }
        bluetoothProbe.onChange = { [weak self] status in self?.statuses[.bluetooth] = status }
    }

    func status(of kind: CapabilityKind) -> CapabilityStatus {
        statuses[kind] ?? initialStatus(for: kind)
    }

    private func initialStatus(for kind: CapabilityKind) -> CapabilityStatus {
        switch kind.action {
        case .entitlement: .needsEntitlement(kind.requirement ?? "")
        case .probe: .unknown
        case .ask, .firstUse: .notDetermined
        }
    }

    /// Reads every status that does not prompt. Safe to call on every appearance.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        for kind in CapabilityKind.allCases where !busy.contains(kind) {
            statuses[kind] = await read(kind)
        }
        lastRefreshed = Date()
    }

    /// Asks iOS for one capability (or runs the Local Network probe). No-op for entitlement-gated
    /// rows and for capabilities iOS asks about on first use only.
    func request(_ kind: CapabilityKind) async {
        guard kind.action == .ask || kind.action == .probe, !busy.contains(kind) else { return }
        busy.insert(kind)
        statuses[kind] = .checking
        defer {
            busy.remove(kind)
        }

        switch kind {
        case .notifications:
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
        case .photoLibrary:
            _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        case .saveToPhotos:
            _ = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        case .camera:
            _ = await AVCaptureDevice.requestAccess(for: .video)
        case .microphone:
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .contacts:
            await requestContacts()
        case .calendars:
            await requestEvents(.event)
        case .reminders:
            await requestEvents(.reminder)
        case .location:
            locationProbe.request()
            try? await Task.sleep(for: .seconds(1))
        case .bluetooth:
            bluetoothProbe.request()
            try? await Task.sleep(for: .seconds(1))
        case .localNetwork:
            let answer = await localNetworkProbe.probe()
            statuses[.localNetwork] = answer
            return
        case .motion:
            statuses[.motion] = await motionProbe.request()
            return
        case .mediaLibrary:
            statuses[.mediaLibrary] = await requestMediaLibrary()
            return
        case .speechRecognition:
            statuses[.speechRecognition] = await requestSpeech()
            return
        default:
            return
        }
        statuses[kind] = await read(kind)
    }

    // MARK: - Readings

    private func read(_ kind: CapabilityKind) async -> CapabilityStatus {
        switch kind {
        case .notifications:
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            return PermissionReadings.notifications(settings.authorizationStatus)
        case .photoLibrary:
            return PermissionReadings.photos(PHPhotoLibrary.authorizationStatus(for: .readWrite))
        case .saveToPhotos:
            return PermissionReadings.photos(PHPhotoLibrary.authorizationStatus(for: .addOnly))
        case .camera:
            return PermissionReadings.capture(AVCaptureDevice.authorizationStatus(for: .video))
        case .microphone:
            return PermissionReadings.capture(AVCaptureDevice.authorizationStatus(for: .audio))
        case .contacts:
            return PermissionReadings.contacts(CNContactStore.authorizationStatus(for: .contacts))
        case .calendars:
            return PermissionReadings.events(EKEventStore.authorizationStatus(for: .event))
        case .reminders:
            return PermissionReadings.events(EKEventStore.authorizationStatus(for: .reminder))
        case .location:
            return locationProbe.status
        case .bluetooth:
            return bluetoothProbe.status
        case .localNetwork:
            // No public status API: keep the last probe's answer (unknown until probed once).
            return status(of: .localNetwork)
        case .motion:
            return PermissionReadings.motion(CMMotionActivityManager.authorizationStatus())
        case .mediaLibrary:
            return PermissionReadings.mediaLibrary(MPMediaLibrary.authorizationStatus())
        case .speechRecognition:
            return PermissionReadings.speech(SFSpeechRecognizer.authorizationStatus())
        case .faceID:
            return PermissionReadings.faceID()
        case .health, .homeKit, .nfc, .iCloud, .weatherKit, .screenTime, .pushNotifications,
             .criticalAlerts:
            return .needsEntitlement(kind.requirement ?? "")
        }
    }

    // MARK: - Requests that report through a completion handler

    private func requestContacts() async {
        let store = contactsStore ?? CNContactStore()
        contactsStore = store
        _ = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            store.requestAccess(for: .contacts) { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }

    private func requestEvents(_ type: EKEntityType) async {
        let store = eventStore ?? EKEventStore()
        eventStore = store
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            switch type {
            case .event:
                store.requestFullAccessToEvents { _, _ in continuation.resume() }
            case .reminder:
                store.requestFullAccessToReminders { _, _ in continuation.resume() }
            @unknown default:
                continuation.resume()
            }
        }
    }

    private func requestMediaLibrary() async -> CapabilityStatus {
        let status = await withCheckedContinuation { (continuation: CheckedContinuation<MPMediaLibraryAuthorizationStatus, Never>) in
            MPMediaLibrary.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        return PermissionReadings.mediaLibrary(status)
    }

    private func requestSpeech() async -> CapabilityStatus {
        let status = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        return PermissionReadings.speech(status)
    }
}
