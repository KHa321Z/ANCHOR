import Foundation

/// The in-session VLM calls of report 5.8: what one call asks (`Subject`, `Request`), what comes
/// back and how it is checked (`Reply`), and when calls are made (`Scheduler`, with the timers of
/// 5.8.2 and the limits of 5.8.5).
///
/// Logic only. The client that sends a request to the hosted VLM, with the prompt files and
/// answer lists of VLM-01, is IOS-12's; it makes every call through `Scheduler`, so the cooldown and
/// the per-minute limit hold (invariant 11). The graph builder's calls are the server's and are not
/// counted here (report 6.2).
public enum VLM {
    /// Table 5.9's reasons for a call: C6's `vlm_reason`, as the session log writes them.
    public typealias Reason = SessionLog.VLMCall.Reason
    /// How a call ended (5.8.4): C6's `vlm_call.outcome`.
    public typealias CallOutcome = SessionLog.VLMCall.Outcome

    /// How many times the VLM is asked one question before the user takes over: once, then "once
    /// more" (report 5.8.4). A VERIFY or a fine state then goes to a tap (`Scheduler`); a recovery
    /// question, with no answer or with a rejected fix, to a pause (`RecoveryPlanner`). A hazard
    /// question is asked until it is answered. One rule for both (review round 1 on #130).
    static let asksBeforeUser = 2  // allow-literal: report 5.8.4's rule, not a tuning value
}

extension VLM {
    /// What one call asks: one specific question (invariant 11, report 5.8.3). The sequencer's own
    /// questions are passed on as they are, so nothing about them is written twice.
    public enum Subject: Equatable, Sendable {
        /// The sequencer's questions about facts (Table 5.9: VERIFY, a hazard about to clear, a fine
        /// state), with the values each asks about.
        case facts(Sequencer.Question)
        /// The recovery planner's questions, passed on as they are (CORE-05, review round 1 on
        /// #130): OFF GRAPH, what kind of mistake a change no step explains is and how to fix it
        /// (5.7.1); or no recovery path, how the device gets back onto the plan when the search
        /// found none within L steps (5.7.2). The question holds what changed or what must hold
        /// again, the steps the user should be doing and whether their targets are untouched,
        /// which tell an insertion from a substitution (5.7.2), the relevant facts, the kinds of
        /// mistake allowed and the steps a fix may name (5.8.3).
        case recovery(RecoveryPlanner.Question)
        /// The second stall: what is most likely still holding the displayed step back, and where
        /// the user should check (5.7.3).
        case secondStall(steps: [StepID])
        /// The heartbeat: has anything happened that no detector class covers (5.8.2)?
        case heartbeat
        /// The user's own question, by voice or text.
        case user(String)

        public var reason: Reason {
            switch self {
            case .facts(let question):
                switch question.reason {
                case .verify: .verify
                case .hazardClear: .hazardClear
                case .fineState: .fineState
                }
            case .recovery(let question): question.reason
            case .secondStall: .secondStall
            case .heartbeat: .heartbeat
            case .user: .userQuestion
            }
        }

        public var urgency: Urgency {
            switch reason {
            case .hazardClear: .hazard
            case .verify, .fineState: .verify
            case .offGraph, .noRecoveryPath: .mistake
            case .userQuestion: .user
            case .secondStall: .stall
            case .heartbeat: .heartbeat
            }
        }
    }

    /// The order in which waiting calls are made, most urgent first (report 5.8.5): confirming a
    /// hazard, then attempts and VERIFY questions, then user questions, then the heartbeat. A fine
    /// state is a VERIFY (5.8.4). 5.8.5 does not place a change that needs typing, a missing
    /// recovery path or the second stall; they go where INC-40 proposes.
    public enum Urgency: Int, Comparable, CaseIterable, Sendable {
        /// A change that would end a hazard rule (5.9.1).
        case hazard
        /// VERIFY questions, raised by an attempt (Algorithm 3) or a change (Algorithm 4), and fine
        /// states.
        case verify
        /// A mistake that waits for its fix: OFF GRAPH, and no recovery path (INC-40).
        case mistake
        /// The user's own question.
        case user
        /// The second stall (INC-40).
        case stall
        /// The heartbeat. It is skipped when it falls due while other calls wait.
        case heartbeat

        public static func < (lhs: Urgency, rhs: Urgency) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// A call for the client to make now (`Scheduler.Event.send`).
    public struct Request: Equatable, Sendable {
        /// The scheduler's number for the call. The client names it when the call ends.
        public let id: Int
        public let subject: Subject
        /// 1 the first time a subject is asked; then 2, 3, ... each time a question about facts is
        /// asked again after no answer, with a new crop once the user has moved the camera (5.8.4).
        /// For a recovery question, the question's own `attempt`, which the planner counts
        /// (`RecoveryPlanner.fix(unanswered:)`, INC-38).
        public let attempt: Int

        public var reason: Reason { subject.reason }
        public var urgency: Urgency { subject.urgency }
    }
}
