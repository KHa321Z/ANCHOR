import Foundation

extension VLM {
    /// The limits on in-session calls (report 5.8.5, NFR-09, invariant 11): a cooldown after each
    /// call, and at most `vlm_call_limit` calls a minute.
    ///
    /// The minute is a sliding window. For a whole-number limit n, no span of 60 s, [t, t + 60),
    /// holds more than n call starts. C3 allows any limit above 0 and calls it an average, so a
    /// limit L that is not whole allows ⌈L⌉ calls in any span of ⌈L⌉ × 60 / L seconds, which keeps
    /// the average at or under L (INC-40). No reason is exempt: a hazard question waits like any
    /// other, but first in line (`Scheduler`).
    public struct CallLimiter: Equatable, Sendable {
        /// Seconds in the minute of "calls per minute": a unit, not a setting.
        static let secondsPerMinute = 60.0  // allow-literal: the length of a minute

        public let settings: Settings
        /// The calls out now.
        public private(set) var inFlight: Set<Int> = []
        /// Start times of the calls still inside the window, oldest first.
        private var starts: [Double] = []
        private var lastStart: Double?
        private var lastEnd: Double?

        public init(settings: Settings) { self.settings = settings }

        /// ⌈vlm_call_limit⌉, kept as a number so that a large limit cannot overflow.
        var perWindow: Double { settings.callLimit.rounded(.up) }

        /// The window those calls must fit in: a minute for a whole-number limit.
        var window: Double { perWindow * Self.secondsPerMinute / settings.callLimit }

        /// The earliest time, `now` or later, at which a new call may start; nil while it waits for
        /// a call that is out to end (cooldown from the call's end).
        public func earliestStart(at now: Double) -> Double? {
            var earliest = now
            switch settings.cooldownFrom {
            case .callEnd:
                guard inFlight.isEmpty else { return nil }
                if let lastEnd { earliest = max(earliest, lastEnd + settings.cooldown) }
            case .callStart:
                if let lastStart { earliest = max(earliest, lastStart + settings.cooldown) }
            }
            // A start at t counts the starts in (t - window, t]: it needs the one that would make
            // too many to be at least a window old.
            let recent = starts.filter { $0 > now - window }
            if Double(recent.count) >= perWindow {
                let index = recent.count - Int(perWindow)
                earliest = max(earliest, recent[index] + window)
            }
            return earliest
        }

        /// Whether a call may start now.
        public func mayStart(at now: Double) -> Bool { earliestStart(at: now).map { $0 <= now } ?? false }

        public mutating func started(_ id: Int, at t: Double) {
            let oldest = t - window
            starts.removeAll { $0 <= oldest }
            starts.append(t)
            inFlight.insert(id)
            lastStart = t
        }

        /// A call ended: answered, timed out or failed. An id that is not out changes nothing.
        public mutating func ended(_ id: Int, at t: Double) {
            guard inFlight.remove(id) != nil else { return }
            lastEnd = t
        }
    }
}
