import Foundation

/// The heartbeat (report 5.8.2): it calls the VLM `heartbeat` seconds after the last call of any
/// kind, measured from when that call was sent; before any call, from the session's start
/// (INC-40). Every call restarts it.
public struct HeartbeatTimer: Equatable, Sendable {
    public let interval: Double
    /// When the last call was sent, or the session started.
    public private(set) var last: Double

    public init(interval: Double, start: Double) {
        self.interval = interval
        last = start
    }

    public var due: Double { last + interval }

    public func isDue(at t: Double) -> Bool { t >= due }

    public mutating func restart(at t: Double) { last = t }
}
