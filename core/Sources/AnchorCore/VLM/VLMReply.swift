import Foundation

extension VLM {
    /// One step of a fix the VLM writes (report 5.8.3): a step of the graph by its identifier, or a
    /// new step in the fixed vocabulary, an action type on a target. The recovery planner (CORE-05)
    /// simulates it from S before it is shown (5.8.4).
    public enum FixStep: Equatable, Sendable {
        case step(StepID)
        case new(ActionType, target: FactID)
    }

    /// A widget the VLM proposes (5.8.3), with its target and confidence. It is shown only if it
    /// passes its class's threshold (5.9); the VLM never draws anything (5.10).
    public struct WidgetProposal: Equatable, Sendable {
        public let widget: WidgetClass
        /// The fact the widget is anchored to; nil for one that is not.
        public let target: FactID?
        public let confidence: Double

        public init(widget: WidgetClass, target: FactID?, confidence: Double) {
            self.widget = widget
            self.target = target
            self.confidence = confidence
        }
    }

    /// The reply to one call, as the client decodes it (report 5.8.3), or as a replay scripts it.
    /// Which parts a reply may fill depends on the call's reason (`Reply.allowed`).
    public struct Reply: Equatable, Sendable {
        /// The parts of a reply.
        public enum Part: String, CaseIterable, Sendable {
            case results, mistake, fix, widgets, text
        }

        /// Answered, or one of the ways of no answer (5.8.4).
        public var outcome: CallOutcome
        /// For a question about facts: whether each value asked is confirmed (C2 `vlm`), with the
        /// VLM's confidence before calibration.
        public var results: [Sequencer.Answer]
        /// For OFF GRAPH: the kind of mistake (report Table 5.8).
        public var mistake: Sequencer.MistakeKind?
        /// For OFF GRAPH and no recovery path: the fix, in order.
        public var fix: [FixStep]
        /// The widgets to show (Table 5.13).
        public var widgets: [WidgetProposal]
        /// For a user question: the short reply.
        public var text: String?

        public init(
            outcome: CallOutcome, results: [Sequencer.Answer] = [], mistake: Sequencer.MistakeKind? = nil,
            fix: [FixStep] = [], widgets: [WidgetProposal] = [], text: String? = nil
        ) {
            self.outcome = outcome
            self.results = results
            self.mistake = mistake
            self.fix = fix
            self.widgets = widgets
            self.text = text
        }

        /// The parts a reply to a call of this reason may fill. 5.8.3 lists what the VLM returns
        /// "depending on the question"; Table 5.9 gives each reason its question, and Table 5.13 the
        /// events whose widgets come from the VLM: a change no step explains, a VERIFY, the second
        /// stall, the heartbeat and a user question (INC-40).
        public static func allowed(_ reason: Reason) -> Set<Part> {
            switch reason {
            case .hazardClear: [.results]
            case .verify, .fineState: [.results, .widgets]
            case .offGraph: [.mistake, .fix, .widgets]
            case .noRecoveryPath: [.fix]
            case .secondStall, .heartbeat: [.widgets]
            case .userQuestion: [.text, .widgets]
            }
        }

        /// The kinds of mistake an OFF GRAPH reply may name. Table 5.8 has the VLM type only these
        /// two, from a change no step explains; 5.7.2 tells it how to tell them apart. Transposition
        /// and deletion are found by the sequencer's rules, a wrong tool by its own check.
        public static let offGraphMistakes: Set<Sequencer.MistakeKind> = [.insertion, .substitution]

        var filled: Set<Part> {
            var parts: Set<Part> = []
            if !results.isEmpty { parts.insert(.results) }
            if mistake != nil { parts.insert(.mistake) }
            if !fix.isEmpty { parts.insert(.fix) }
            if !widgets.isEmpty { parts.insert(.widgets) }
            if text != nil { parts.insert(.text) }
            return parts
        }
    }

    /// Why an answered reply was refused. An answer outside the call's allowed lists counts as no
    /// answer (invariant 11; PLAN.md IOS-12).
    public enum ReplyProblem: Error, Equatable, Sendable {
        /// A part the call's reason does not allow.
        case notAllowed(Reply.Part)
        /// An OFF GRAPH reply naming a kind of mistake other than an insertion or a substitution
        /// (`Reply.offGraphMistakes`, Table 5.8).
        case mistakeNotAllowed(Sequencer.MistakeKind)
        case factNotAsked(FactID)
        case valueNotAsked(fact: FactID, value: FactValue)
        /// Only the user's tap sets `loosened` (D20, invariant 15): the VLM neither confirms nor
        /// rejects it.
        case loosenedOnlyByTap
        /// Two values of one fact confirmed in one reply.
        case twoValuesConfirmed(FactID)
        /// A step the graph does not have.
        case unknownStep(StepID)
        /// A fact the graph does not have.
        case unknownFact(FactID)
        /// A confidence outside 0 to 1.
        case notAScore(Double)
        /// A user question's reply with no words in it.
        case emptyText
    }
}

extension VLM.Reply {
    /// The first way an answered reply breaks its call's allowed lists, or nil (invariant 11,
    /// report 5.8.3): only the parts its reason allows; for OFF GRAPH, only an insertion or a
    /// substitution; for a question about facts, only the facts and values asked, never `loosened`,
    /// at most one value confirmed per fact; only the graph's steps and facts; confidences from 0
    /// to 1.
    func problem(for subject: VLM.Subject, facts: Set<FactID>, steps: Set<StepID>) -> VLM.ReplyProblem? {
        let allowed = Self.allowed(subject.reason)
        if let part = VLM.Reply.Part.allCases.first(where: { filled.contains($0) && !allowed.contains($0) }) {
            return .notAllowed(part)
        }
        // Only OFF GRAPH allows a mistake, so this checks it alone.
        if let mistake, !Self.offGraphMistakes.contains(mistake) { return .mistakeNotAllowed(mistake) }
        if case .facts(let question) = subject {
            var confirmed: [FactID: FactValue] = [:]
            for result in results {
                if result.value == .loosened { return .loosenedOnlyByTap }
                guard let values = question.asked[result.fact] else { return .factNotAsked(result.fact) }
                guard values.contains(result.value) else {
                    return .valueNotAsked(fact: result.fact, value: result.value)
                }
                if let confidence = result.confidence, !(0...1).contains(confidence) { return .notAScore(confidence) }
                if result.outcome == .confirmed {
                    if let other = confirmed[result.fact], other != result.value {
                        return .twoValuesConfirmed(result.fact)
                    }
                    confirmed[result.fact] = result.value
                }
            }
        }
        for step in fix {
            switch step {
            case .step(let id): if !steps.contains(id) { return .unknownStep(id) }
            case .new(_, let target): if !facts.contains(target) { return .unknownFact(target) }
            }
        }
        for proposal in widgets {
            if let target = proposal.target, !facts.contains(target) { return .unknownFact(target) }
            if !(0...1).contains(proposal.confidence) { return .notAScore(proposal.confidence) }
        }
        if let text, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .emptyText }
        return nil
    }

    /// The answers that settle a question, one per fact asked, in the facts' order: a confirmation
    /// if the reply has one, else a rejection. An inconclusive or missing result settles nothing,
    /// so the sequencer is not given it (5.8.4).
    func settling(_ question: Sequencer.Question) -> [Sequencer.Answer] {
        question.asked.keys.sortedByID().compactMap { fact in
            let mine = results.filter { $0.fact == fact }
            return mine.first { $0.outcome == .confirmed } ?? mine.first { $0.outcome == .rejected }
        }
    }
}
