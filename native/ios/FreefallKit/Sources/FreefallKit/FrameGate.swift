import Foundation

/// Change-gated screen frames, as Freefall captures them: a frame is admitted when its picture
/// changed, and a slow heartbeat keeps the planner's picture fresh even when nothing moves.
public struct FrameChangeGate: Sendable, Equatable {
    public var minIntervalMs: Double
    public var heartbeatMs: Double
    private var lastDigest: UInt64?
    private var lastAcceptedAtMs: Double?

    public init(minIntervalMs: Double = 0, heartbeatMs: Double = 2000) {
        self.minIntervalMs = minIntervalMs
        self.heartbeatMs = heartbeatMs
    }

    public mutating func offer(bytes: [UInt8], atMs: Double) -> Bool {
        offer(digest: FrameChangeGate.fnv1a(bytes), atMs: atMs)
    }

    public mutating func offer(digest: UInt64, atMs: Double) -> Bool {
        let accepted: Bool
        if let lastDigest, let lastAcceptedAtMs {
            accepted = digest != lastDigest ? atMs - lastAcceptedAtMs >= minIntervalMs : atMs - lastAcceptedAtMs >= heartbeatMs
        } else {
            accepted = true
        }
        if accepted { lastDigest = digest; lastAcceptedAtMs = atMs }
        return accepted
    }

    /// FNV-1a over the encoded frame. Fast, allocation-free, and good enough for change detection.
    public static func fnv1a(_ bytes: [UInt8]) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }
}
