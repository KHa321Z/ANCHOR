import Foundation

/// The stall timer (report 5.7.3, 5.8.2): it runs for the displayed step's expected duration and
/// restarts whenever a change is confirmed. The first stall shows the step again and needs no VLM
/// call; the second, if there is still no progress, offers help and calls the VLM. Nothing more
/// follows until progress or a new step (INC-40).
///
/// Time comes from outside: each call passes the time in seconds on the session's monotonic clock.
/// The timer is not shown on screen (4.8).
public struct StallTimer: Equatable, Sendable {
    /// A stall that fell due.
    public enum Stall: Equatable, Sendable {
        case first(steps: [StepID])
        /// `since`: when the timer last restarted, which bounds a heartbeat answer that may be reused
        /// (`VLM.SecondStall.reuseHeartbeat`).
        case second(steps: [StepID], since: Double)
    }

    private enum Stage: Equatable, Sendable {
        case running, firstStalled, secondStalled
    }

    /// The displayed step's actions; empty while no step is shown, and then nothing falls due.
    public private(set) var steps: [StepID] = []
    /// Seconds from a restart to the first stall, and from the first to the second.
    public private(set) var length: Double = 0
    /// When the timer last restarted.
    public private(set) var since: Double = 0
    private var stage = Stage.running

    public init() {}

    /// Shows a step: the timer restarts with its length. The same steps shown again change nothing.
    public mutating func show(_ steps: [StepID], length: Double, at t: Double) {
        guard steps != self.steps else { return }
        self.steps = steps
        self.length = length
        restart(at: t)
    }

    /// A change was confirmed (5.7.3).
    public mutating func restart(at t: Double) {
        since = t
        stage = .running
    }

    /// The stalls due by `t`, in order. `including` says whether one due exactly at `t` counts: an
    /// input at `t` that restarts the timer comes first, so it is not counted then.
    public mutating func fire(upTo t: Double, including: Bool) -> [Stall] {
        guard !steps.isEmpty else { return [] }
        var due: [Stall] = []
        while stage != .secondStalled {
            // The first stall after one length, the second after two (5.7.3).
            let next = since + length * (stage == .running ? 1 : 2)
            guard next < t || (including && next == t) else { break }
            if stage == .running {
                stage = .firstStalled
                due.append(.first(steps: steps))
            } else {
                stage = .secondStalled
                due.append(.second(steps: steps, since: since))
            }
        }
        return due
    }
}
