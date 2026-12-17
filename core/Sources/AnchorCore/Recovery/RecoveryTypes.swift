import Foundation

// The recovery planner's vocabulary (report 5.7, Table 5.8; 5.8.3 and 5.8.4 for the VLM's
// part). The mistake kinds are the sequencer's (C6 `mistake_kind`); the reasons for a call
// are C6's `vlm_reason`.

extension RecoveryPlanner {
    /// The planner's settings. `L` is read by name from the configuration (C3).
    public struct Settings: Equatable, Sendable {
        /// L: the most steps a recovery path may have (report 5.7.2, Algorithm 5), C3 `L`.
        public let lengthLimit: Int
        /// What a deletion's path does with the facts it changes on the way (INC-38).
        public let disturbed: Disturbed

        public init(lengthLimit: Int, disturbed: Disturbed = .restored) throws {
            // C3: an integer of at least 1.
            guard lengthLimit >= 1 else { throw SettingsError.outOfRange(name: "L", value: lengthLimit) }
            self.lengthLimit = lengthLimit
            self.disturbed = disturbed
        }
    }

    public enum SettingsError: Error, Equatable {
        case outOfRange(name: String, value: Int)
    }

    /// What the path of a deletion's fix does with a fact it changes that no missing step or
    /// pending entry asks for, such as the battery unplugged again to refit the SSD screw
    /// after the battery was plugged back in (report 5.7.2; INC-38, open). Not a C3 key.
    public enum Disturbed: String, CaseIterable, Sendable {
        /// The path ends by putting each such fact back as it was when the fix was planned,
        /// so the cover is not refitted with the battery left unplugged. The default proposed.
        case restored
        /// Report 5.7.2 as written: the path ends once it has reached every entry.
        case leftAsIs = "left_as_is"
    }

    /// The fix report Table 5.8 names for a mistake, or the question that will find one.
    public enum Fix: Equatable, Sendable {
        /// Follow this path now, through `Sequencer.follow(_:)`: back to a state where U holds,
        /// for a transposition caught as it starts, or through the missing steps and the
        /// pending entries before the cover is refitted, for a deletion. C10 `corrective.fix`.
        case path(Sequencer.Recovery)
        /// Check these parts for damage, then continue from the current state: a transposition
        /// already done. C10 `corrective.check_damage`.
        case checkDamage([FactID])
        /// A fix that can wait, for the pending list (`Sequencer.deferFix(restoring:)`): an
        /// insertion. Refitting the cover waits for it (`pending fixes: none`).
        case pending(Condition)
        /// The VLM's fix, checked against the graph (5.8.4), to show now: a substitution, or a
        /// path the search did not find that needs a step the graph lacks.
        case typed(TypedFix)
        /// The tool the step at the region needs, nil for the hand, shown by W3 with the W6: a
        /// wrong execution.
        case rightTool(step: StepID, tool: ToolName?)
        /// Ask the VLM (Table 5.9): what kind of mistake a change no step explains is, or how
        /// to get back onto the plan when the search found no path within L steps.
        case ask(Question)
        /// No fix that could be checked, after the question was asked once more: the user is
        /// asked to pause, and the case is logged (5.8.4).
        case pause(Question)
    }

    /// A fix the VLM proposed that passed the check of report 5.8.4.
    public struct TypedFix: Equatable, Sendable {
        /// The kind the VLM gave; nil for a `no_recovery_path` answer, which gives none.
        public let mistake: Sequencer.MistakeKind?
        public let steps: [FixStep]
        /// The facts the fix makes hold.
        public let restores: Condition
        /// The fix as a path the sequencer can follow, when every step is a step of the graph.
        /// A new step has no identifier (AGENTS.md Section 7), so no label can name it (INC-38).
        public let recovery: Sequencer.Recovery?
    }

    /// One step of a fix the VLM writes (report 5.8.3).
    public enum FixStep: Hashable, Sendable {
        /// A step of the graph, by its identifier.
        case graph(StepID)
        /// A step the graph lacks, in the fixed vocabulary: an action type and its target. Its
        /// precondition and effect come from the type (Table 5.4), with the battery rule for a
        /// target inside the device (invariant 3).
        case new(ActionType, target: FactID)
    }

    /// A question for the VLM from the recovery planner (Table 5.9, 5.8.3): one narrow
    /// question, with the context it needs and the answers it may give (invariant 11).
    public struct Question: Equatable, Sendable {
        /// Table 5.9's reasons that belong to the recovery planner. The vocabulary is C6's
        /// `vlm_reason` (`SessionLog.VLMCall.Reason`); the planner asks only these two, and the
        /// check of an answer rejects a question with any other (review R3 on #130).
        public static let reasons: [SessionLog.VLMCall.Reason] = [.offGraph, .noRecoveryPath]

        /// A step the user should be doing, and whether its target still has the value the
        /// step starts from: a part like the target removed while the target is untouched is
        /// most likely a substitution (5.7.2).
        public struct Expected: Equatable, Sendable {
            public let step: StepID
            public let targetUntouched: Bool
        }

        /// One of `reasons`.
        public let reason: SessionLog.VLMCall.Reason
        /// 1, then 2 when it is asked once more after its fix was rejected (5.8.4).
        public let attempt: Int
        /// For `off_graph`: the changes no step explains, as S now holds them.
        public let changed: Assignment
        /// For `no_recovery_path`: the facts the path must make hold.
        public let restores: Condition
        /// Next, the steps the user should be doing.
        public let expected: [Expected]
        /// The relevant facts in S (5.8.3).
        public let context: Assignment
        /// The kinds of mistake the answer may give; empty when the question asks for none.
        public let kinds: [Sequencer.MistakeKind]
        /// The graph's steps, in plan order, that the fix may name (5.8.3).
        public let steps: [StepID]

        /// The same question, asked once more.
        func again() -> Question {
            Question(
                reason: reason, attempt: attempt + 1, changed: changed, restores: restores, expected: expected,
                context: context, kinds: kinds, steps: steps)
        }
    }

    /// The VLM's answer to a planner's question: the kind of mistake, for `off_graph`, and a fix
    /// written as steps (5.8.3).
    public struct ProposedFix: Equatable, Sendable {
        public let mistake: Sequencer.MistakeKind?
        public let steps: [FixStep]

        public init(mistake: Sequencer.MistakeKind? = nil, steps: [FixStep]) {
            self.mistake = mistake
            self.steps = steps
        }

        /// The fix a reply to one of the planner's questions proposes (`VLM.Subject.recovery`),
        /// for `fix(answering:with:in:)`. Only for a reply the scheduler accepted
        /// (`VLM.Delivery.Verdict.accepted`); a call with no answer goes to `fix(unanswered:)`.
        public init(_ reply: VLM.Reply) {
            self.init(mistake: reply.mistake, steps: reply.fix)
        }
    }
}

extension RecoveryPlanner.Settings: Decodable {
    private enum Key: String, CodingKey {
        case lengthLimit = "L"
    }

    /// Reads the planner's key from the whole configuration file (C3) and ignores the rest.
    /// `disturbed` is not a C3 key, so it takes its default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        try self.init(lengthLimit: c.decode(Int.self, forKey: .lengthLimit))
    }
}
