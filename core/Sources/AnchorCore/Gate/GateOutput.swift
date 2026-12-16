import Foundation

extension Gate {
    /// A value the gate passes on: a change in Δ, or a confirmation in Γ (report 5.5.2, 5.5.4).
    public struct FactUpdate: Equatable, Sendable {
        public let fact: FactID
        public let value: Value
        /// The average score of the value over the frames that confirmed it (report 5.5.4).
        /// A skipped frame repeats the last processed reading, so it counts as a frame.
        public let confidence: Double
        /// The signals behind those frames, sorted: C6 `state_entry.sources`.
        public let sources: [String]
    }

    /// A contact sent in E (report 5.5.3).
    public struct ContactEvent: Equatable, Sendable {
        public enum Object: Equatable, Sendable {
            case hand
            /// A tool whose class confidence stayed at or above `c_high` throughout, with its class.
            case tool(String)
            /// A tool whose class was ever unsure, so it is never later called the wrong tool.
            case unknownTool
        }

        /// The tracker's identity, so a W6 can be dismissed by track (C2 tap `dismiss_warning`).
        public let track: Int
        public let object: Object
        public let region: String
        /// Seconds since the contact began, when it was sent.
        public let duration: Double
        /// The average contact confidence over its frames (5.4.4).
        public let confidence: Double
    }

    /// A sent contact that has ended: absent for `t_conf` (5.5.3). The sequencer keeps a dismissed
    /// W6 from returning until the contact that caused it has ended (5.6.5, FR-11).
    public struct ContactEnd: Equatable, Sendable {
        public let track: Int
        public let region: String
    }

    /// What the gate sends the sequencer after one frame (Algorithm 2's output).
    public struct Output: Equatable, Sendable {
        /// Δ: facts whose value has clearly and lastingly changed from S.
        public var changes: [FactUpdate] = []
        /// Γ: assumed or inferred values in S that are now clearly and lastingly seen.
        public var confirmations: [FactUpdate] = []
        /// E: hands or tools that have stayed on a target region for `min_time`.
        public var contacts: [ContactEvent] = []
        /// Unk: the facts the camera cannot read right now, sorted.
        public var unknown: [FactID] = []
        /// Facts in view and uncovered whose reading stayed unclear for `t_conf`, each reported once.
        public var ambiguous: [FactID] = []
        /// Contacts sent in E earlier that have now ended, each reported once, sorted.
        public var endedContacts: [ContactEnd] = []

        public init() {}
    }

    /// A frame the gate refuses: time comes from the monotonic clock, so it never goes back.
    public enum StepError: Error, Equatable {
        case badTime(Double)
        case timeWentBack(previous: Double, now: Double)
    }
}
