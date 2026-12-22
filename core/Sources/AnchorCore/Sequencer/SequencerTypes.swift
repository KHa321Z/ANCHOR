import Foundation

// The sequencer's vocabulary and the values it exchanges with the rest of the system
// (report 5.6, Tables 5.7 and 5.9; FR-11). The labels and mistake kinds are the closed
// lists of `contracts/vocabulary.schema.json` (invariant 2); an answer's outcomes are C2's.

extension Sequencer {
    /// What the sequencer makes of a change or a contact (report 5.6, Table 5.7). The order and
    /// the words are C6's `label`.
    public enum Label: String, VocabularyTerm {
        case expected
        case recoveryStep = "recovery_step"
        case skipped, undone
        case outOfOrder = "out_of_order"
        case outOfOrderAttempt = "out_of_order_attempt"
        case wrongExecution = "wrong_execution"
        case verify
        case offGraph = "off_graph"
        case noChange = "no_change"
    }

    /// The kinds of mistake of report 5.7.1 (Table 5.8), C6's `mistake_kind`.
    public enum MistakeKind: String, VocabularyTerm {
        case transposition, deletion, insertion, substitution
        case wrongExecution = "wrong_execution"
    }

    /// The sequencer's settings, read by name from the configuration (C3).
    public struct Settings: Equatable, Sendable {
        /// θ: how much of a step's effects a set of changes must show for the step to explain
        /// them (report 5.6.3). 1 is exact matching.
        public let theta: Double

        public init(theta: Double) throws {
            // Report 5.6.3: a share of a step's effects, so above 0 and at most 1 (C3).
            guard theta > 0, theta <= 1 else { throw SettingsError.outOfRange(name: "theta", value: theta) }
            self.theta = theta
        }
    }

    public enum SettingsError: Error, Equatable {
        case outOfRange(name: String, value: Double)
    }

    /// Input the sequencer refuses whole, before it writes anything.
    public enum InputError: Error, Equatable {
        /// Only validated graphs guide (invariant 4).
        case graphNotValidated
        case unknownFact(String)
        /// A value outside the fact's kind (report Table 5.3).
        case unknownValue(fact: String, value: String)
        case unknownStep(String)
        /// A graph step's tool that the asset manifest does not map to a detector class (C8), so
        /// the wrong-tool check could not tell it apart (AGENTS.md 7, Identifiers).
        case unmappedTool(String)
        /// A captive screw never shows an empty hole, so only the user's tap marks it loosened
        /// (invariant 15, D20).
        case loosenedOnlyByTap
        case notAScore(Double)
    }

    /// A tap of the user (C2 `tap`).
    public enum Tap: Equatable, Sendable {
        /// "Done" on a step: its effects, handled as observed changes (report 5.6.4).
        case markDone(StepID)
        /// The user states a fact's value, as when a question is put to them (report 5.8.4).
        case confirmValue(FactID, FactValue)
        /// Dismisses the corrective warnings (W6) caused by the contact of this track (FR-11).
        case dismissWarning(track: Int)
        /// Dismisses the one corrective warning shown under this C10 widget id. It also reaches a
        /// warning for a finished change, which has no track (FR-11, INC-42).
        case dismissWidget(String)

        /// Whether this tap dismisses `warning`.
        func dismisses(_ warning: Warning) -> Bool {
            switch self {
            case .dismissWarning(let track): warning.contact?.track == track
            case .dismissWidget(let id): warning.widgetID == id
            case .markDone, .confirmValue: false
            }
        }
    }

    /// A question to the VLM (report 5.8, Table 5.9). The facts it names wait, and the gate leaves
    /// them alone, until it is answered (Table 5.7, VERIFY).
    public struct Question: Equatable, Sendable {
        /// Table 5.9's reasons that the sequencer raises; the others belong to the recovery
        /// planner and the timers. Words from C6's `vlm_reason`.
        public enum Reason: String, VocabularyTerm {
            case verify
            case hazardClear = "hazard_clear"
            case fineState = "fine_state"
        }

        public let id: Int
        public let reason: Reason
        /// Each fact asked about, with the values the question checks.
        public let asked: Condition
        /// The step the question is about, if one is.
        public let step: StepID?
    }

    /// An answer about one fact (C2 `vlm`, report 5.8.4).
    public struct Answer: Equatable, Sendable {
        /// C2's outcomes. Only confirmed and rejected settle a question.
        public enum Outcome: String, VocabularyTerm {
            case confirmed, rejected, inconclusive
            case timedOut = "timed_out"
            case refused
        }

        public let fact: FactID
        /// The value the answer confirms or rejects.
        public let value: FactValue
        public let outcome: Outcome
        /// Optional in C2. A confirmed value without one is written with confidence 1 (INC-35).
        public let confidence: Double?

        public init(fact: FactID, value: FactValue, outcome: Outcome, confidence: Double? = nil) {
            self.fact = fact
            self.value = value
            self.outcome = outcome
            self.confidence = confidence
        }
    }

    /// A recovery path Prec from the recovery planner (report 5.6.1, 5.7.2).
    public struct Recovery: Equatable, Sendable {
        /// The steps still to do, in order.
        public let path: [StepID]
        /// The broken preconditions U the path restores. The path ends once they hold.
        public let restores: Condition

        public init(path: [StepID], restores: Condition) {
            self.path = path
            self.restores = restores
        }
    }

    /// An entry of the pending list (report 5.6.1).
    public enum PendingEntry: Equatable, Sendable {
        /// A step put off by a SKIPPED label, until it is done.
        case skipped(StepID)
        /// A fix that can wait, until its facts hold (report 5.7.1).
        case fix(Condition)
    }

    /// A corrective warning (W6) the sequencer stands behind (Table 5.7). Hazard warnings (W5)
    /// come from the hazard rules, not from here, and cannot be dismissed (5.6.5).
    public struct Warning: Equatable, Sendable {
        public let id: Int
        /// OUT OF ORDER, OUT OF ORDER ATTEMPT or WRONG EXECUTION.
        public let label: Label
        public let mistake: MistakeKind
        public let step: StepID?
        /// For WRONG EXECUTION, the steps at the region (Ae).
        public let candidates: [StepID]
        /// U: the hard preconditions that did not hold.
        public let unmet: Condition
        /// Steps before it in the plan that were not done (the refit rule, INC-12).
        public let missing: [StepID]
        /// The contact that caused it; nil for a finished change.
        public let contact: Gate.ContactEvent?
        /// Whether `step` has been done since the warning was raised. An attempt's step may have been
        /// done long before it, which is no reason to end the warning (INC-45, INC-46).
        var stepDoneSince = false

        /// The id of its W6 in C10, as the trigger policy writes it. No id is used twice in a
        /// session, so one from an earlier screen never names a later warning.
        var widgetID: String { "warning.\(id)" }
    }

    /// A warning the user dismissed, kept until the contact that caused it ends (5.6.5).
    public struct Dismissal: Equatable, Sendable {
        public let warning: Warning
    }

    /// One outcome of Algorithm 3 or 4.
    public struct Outcome: Equatable, Sendable {
        /// Nil for a contact that is an allowed start, or that no step's cue names (Algorithm 3's
        /// "none").
        public internal(set) var label: Label?
        public internal(set) var step: StepID?
        /// For WRONG EXECUTION, the steps at the region.
        public internal(set) var candidates: [StepID] = []
        /// For a change, the facts the outcome explains; for VERIFY, the facts asked about.
        public internal(set) var facts: [FactID] = []
        public internal(set) var unmet: Condition = [:]
        /// M for SKIPPED; the steps the refit rule finds undone for OUT OF ORDER (ATTEMPT).
        public internal(set) var missing: [StepID] = []
        /// For UNDONE, the step whose done flag was cleared.
        public internal(set) var reversed: StepID?
        public internal(set) var mistake: MistakeKind?
        public internal(set) var contact: Gate.ContactEvent?

        init(_ label: Label?, step: StepID? = nil) {
            self.label = label
            self.step = step
        }
    }

    /// What one call did: the outcomes in order, the questions it opened, the warnings it raised,
    /// cleared or saw disputed, and the facts of S it wrote.
    public struct Report: Equatable, Sendable {
        public internal(set) var outcomes: [Outcome] = []
        public internal(set) var questions: [Question] = []
        /// The steps this call marked done, in order. A step whose hazard effect waited for the VLM
        /// is done by the call that confirms it, not by the one that labelled it.
        public internal(set) var completed: [StepID] = []
        public internal(set) var raised: [Warning] = []
        public internal(set) var cleared: [Warning] = []
        /// Warnings the user dismissed: C6 `warning_disputed`.
        public internal(set) var disputed: [Warning] = []
        /// Sorted.
        public internal(set) var written: [FactID] = []

        public init() {}
    }

    // MARK: - Internal record

    /// A value on its way into S: from the gate's Δ, a tap, or an answer.
    struct Change: Equatable, Sendable {
        /// `effect`: an effect of a labelled step that Δ did not show, to be written as inferred.
        enum Origin: Equatable, Sendable { case gate, tap, vlm, effect }

        let fact: FactID
        let value: FactValue
        let confidence: Double
        let sources: [String]
        let origin: Origin
        /// Confirmed by the VLM, so it may end a hazard (5.9.1).
        let vlmConfirmed: Bool
    }

    /// An open question and the changes that wait on it.
    struct Inquiry: Equatable, Sendable {
        let question: Question
        var deferred: [FactID: Change]
        /// Effects of a step already labelled, held back because writing them would end a hazard:
        /// a confirmation writes them, and labels nothing again.
        var withheld: Assignment = [:]
        /// The step those effects belong to, done once they are confirmed (review R3).
        var completes: Completion?
        var answers: [FactID: Settled] = [:]
        /// The entries of S that waiting changes replaced early, because they start a hazard: the
        /// answer labels those changes from S as it was before them (INC-50).
        var replaced: [FactID: State.Entry] = [:]
        /// Parts inside the device touched or changed while a hazard rule's part waits here. They
        /// withdraw the reassembly exception again once the answer has labelled the step (INC-50).
        var touchedInside: [FactID] = []
    }

    /// What marking a labelled step done involves (Table 5.7).
    struct Completion: Equatable, Sendable {
        let step: StepID
        let label: Label
        /// M, for SKIPPED: the steps that go on the pending list.
        let missing: [StepID]
    }

    /// A sent contact, as the gate keys it when it ends: its track and its region.
    struct ContactKey: Hashable, Sendable {
        let track: Int
        let region: String
    }

    /// A confirmed or rejected answer to one fact of a question: by the VLM, by a tap, or by the
    /// gate, for a hazard's fact it now reads clearly (INC-50).
    struct Settled: Equatable, Sendable {
        let value: FactValue
        let holds: Bool
        let confidence: Double
        let origin: Change.Origin
        /// The signal an answer adds to the fact's sources; the gate's change brings its own.
        var sources: [String] {
            switch origin {
            case .tap: ["tap"]
            case .vlm: ["vlm"]
            case .gate, .effect: []
            }
        }
    }
}

extension Sequencer.Settings: Decodable {
    private enum Key: String, CodingKey {
        case theta
    }

    /// Reads the sequencer's keys from the whole configuration file (C3) and ignores the rest.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        try self.init(theta: c.decode(Double.self, forKey: .theta))
    }
}

extension Collection where Element == FactID {
    func sortedByID() -> [FactID] { sorted { $0.rawValue < $1.rawValue } }
}
