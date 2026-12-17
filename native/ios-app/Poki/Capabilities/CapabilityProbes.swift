import AVFoundation
import Contacts
import CoreBluetooth
import CoreLocation
import CoreMotion
import EventKit
import Foundation
import LocalAuthentication
import MediaPlayer
import Network
import Photos
import Speech
import UserNotifications

// Read-only mappings from the system's authorization enums to CapabilityStatus, plus the few
// probes that need a live object (location, Bluetooth, local network, motion).

enum PermissionReadings {
    static func notifications(_ status: UNAuthorizationStatus) -> CapabilityStatus {
        switch status {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .authorized: .authorized
        case .provisional: .provisional
        case .ephemeral: .ephemeral
        @unknown default: .unknown
        }
    }

    static func photos(_ status: PHAuthorizationStatus) -> CapabilityStatus {
        switch status {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        case .authorized: .authorized
        case .limited: .limited
        @unknown default: .unknown
        }
    }

    static func capture(_ status: AVAuthorizationStatus) -> CapabilityStatus {
        switch status {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        case .authorized: .authorized
        @unknown default: .unknown
        }
    }

    static func contacts(_ status: CNAuthorizationStatus) -> CapabilityStatus {
        switch status {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        case .authorized: .authorized
        case .limited: .limited
        @unknown default: .unknown
        }
    }

    static func events(_ status: EKAuthorizationStatus) -> CapabilityStatus {
        switch status {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        case .fullAccess: .authorized
        case .writeOnly: .writeOnly
        @unknown default: .unknown
        }
    }

    static func mediaLibrary(_ status: MPMediaLibraryAuthorizationStatus) -> CapabilityStatus {
        switch status {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .restricted: .restricted
        case .authorized: .authorized
        @unknown default: .unknown
        }
    }

    static func speech(_ status: SFSpeechRecognizerAuthorizationStatus) -> CapabilityStatus {
        switch status {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .restricted: .restricted
        case .authorized: .authorized
        @unknown default: .unknown
        }
    }

    static func motion(_ status: CMAuthorizationStatus) -> CapabilityStatus {
        switch status {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        case .authorized: .authorized
        @unknown default: .unknown
        }
    }

    static func bluetooth(_ status: CBManagerAuthorization) -> CapabilityStatus {
        switch status {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        case .allowedAlways: .authorized
        @unknown default: .unknown
        }
    }

    /// Face ID has no grant this page can read: enrolled and usable is `available`; otherwise
    /// either this iPhone has no biometry (`unavailable`) or it is not set up (`notEnrolled`).
    static func faceID() -> CapabilityStatus {
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            return .available
        }
        return context.biometryType == .none ? .unavailable : .notEnrolled
    }
}

/// Location: the manager reports its own authorization, on the main queue.
@MainActor
final class LocationProbe: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    var onChange: (@MainActor (CapabilityStatus) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
    }

    var status: CapabilityStatus {
        switch manager.authorizationStatus {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        case .authorizedWhenInUse: .whenInUse
        case .authorizedAlways: .always
        @unknown default: .unknown
        }
    }

    /// Asks for While Using. The prompt only appears while the status is notDetermined.
    func request() {
        manager.requestWhenInUseAuthorization()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onChange?(status)
    }
}

/// Bluetooth: creating a central is what makes iOS show its Bluetooth prompt.
@MainActor
final class BluetoothProbe: NSObject, CBCentralManagerDelegate {
    private var central: CBCentralManager?
    var onChange: (@MainActor (CapabilityStatus) -> Void)?

    var status: CapabilityStatus { PermissionReadings.bluetooth(CBManager.authorization) }

    func request() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        onChange?(status)
    }
}

/// Local Network: iOS publishes no authorization status for it. The only honest reading is a probe:
/// browse for the app's own Bonjour type (declared in NSBonjourServices). A ready browser means the
/// permission is on; the waiting error with kDNSServiceErr_PolicyDenied (-65555) or EPERM means it
/// is off. No answer before the timeout stays unknown rather than guessing.
@MainActor
final class LocalNetworkProbe {
    private var browser: NWBrowser?
    private var continuation: CheckedContinuation<CapabilityStatus, Never>?
    private var timeout: Task<Void, Never>?

    func probe(timeout seconds: TimeInterval = 8) async -> CapabilityStatus {
        stop()
        return await withCheckedContinuation { (continuation: CheckedContinuation<CapabilityStatus, Never>) in
            self.continuation = continuation
            let browser = NWBrowser(for: .bonjour(type: "_poki._tcp", domain: nil), using: .tcp)
            self.browser = browser
            browser.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in self?.handle(state) }
            }
            browser.start(queue: .main)
            timeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                self?.finish(.unknown)
            }
        }
    }

    /// Stops a probe in flight without an answer.
    func cancel() {
        browser?.cancel()
        browser = nil
        timeout?.cancel()
        timeout = nil
        if let continuation {
            self.continuation = nil
            continuation.resume(returning: .unknown)
        }
    }

    private func handle(_ state: NWBrowser.State) {
        switch state {
        case .ready:
            finish(.authorized)
        case .waiting(let error), .failed(let error):
            if Self.isPolicyDenied(error) { finish(.denied) }
        case .cancelled:
            finish(.unknown)
        default:
            break
        }
    }

    private func finish(_ status: CapabilityStatus) {
        browser?.cancel()
        browser = nil
        timeout?.cancel()
        timeout = nil
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: status)
    }

    private static func isPolicyDenied(_ error: NWError) -> Bool {
        switch error {
        case .dns(let code):
            // kDNSServiceErr_PolicyDenied, from <dns_sd.h>; the value iOS reports when Local Network is off.
            return code == -65555
        case .posix(let code):
            return code == .EPERM || code == .EACCES
        default:
            return false
        }
    }

    private func stop() {
        browser?.stateUpdateHandler = nil
        browser?.cancel()
        browser = nil
        timeout?.cancel()
        timeout = nil
    }
}

/// Motion & Fitness: there is no request method; starting activity updates is what prompts.
@MainActor
final class MotionProbe {
    private var manager: CMMotionActivityManager?

    func request() async -> CapabilityStatus {
        if CMMotionActivityManager.authorizationStatus() == .notDetermined {
            let manager = CMMotionActivityManager()
            self.manager = manager
            manager.startActivityUpdates(to: .main) { _ in }
            // Give the person time to answer the prompt that starting updates brought up.
            try? await Task.sleep(for: .seconds(2))
            manager.stopActivityUpdates()
            self.manager = nil
        }
        return PermissionReadings.motion(CMMotionActivityManager.authorizationStatus())
    }
}
