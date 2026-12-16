import Foundation

extension SessionLog {
    /// One event line (C6 `event`; report Table 4.10). Which fields an event needs depends
    /// on its type; the writer refuses a line without them, as C6 does.
    public struct Event: Encodable, Equatable, Sendable {
        public var type: EventType
        /// Seconds since the session started, on the monotonic clock. Clock time is
        /// `started_at` plus `t`.
        public var t: Double
        /// The current step.
        public var step: StepID?
        /// The displayed step (plan group) on screen.
        public var group: Int?
        /// The facts that changed, or for `session_start` the starting state.
        public var state: [FactID: StateEntry]?
        public var label: Label?
        public var mistake: MistakeKind?
        /// The recovery path shown, as step ids in order.
        public var recovery: [StepID]?
        /// The widget class shown, if any.
        public var widget: WidgetClass?
        /// A hazard rule id (C1 `hazard_rules`).
        public var rule: HazardRuleID?
        /// Shown as a safety override, on an assumed value, without a threshold test
        /// (report 5.9.3). Such an event has no `confidence`.
        public var override: Bool?
        /// The widget's confidence p (report 5.9.3).
        public var confidence: Double?
        /// Only on a `vlm_call` event, and required there.
        public var vlm: VLMCall?
        /// For `graph_built`: the new graph's id.
        public var graphID: String?
        /// Text shown, or the user's question. Never a name or other personal detail.
        public var text: String?
        /// Only on `session_end`, and required there.
        public var outcome: Outcome?

        enum CodingKeys: String, CodingKey {
            case type, t, step, group, state, label, mistake, recovery, widget, rule, override
            case confidence, vlm, graphID = "graph_id", text, outcome
        }

        public init(
            _ type: EventType, t: Double, step: StepID? = nil, group: Int? = nil,
            state: [FactID: StateEntry]? = nil, label: Label? = nil, mistake: MistakeKind? = nil,
            recovery: [StepID]? = nil, widget: WidgetClass? = nil, rule: HazardRuleID? = nil,
            override: Bool? = nil, confidence: Double? = nil, vlm: VLMCall? = nil,
            graphID: String? = nil, text: String? = nil, outcome: Outcome? = nil
        ) {
            self.type = type
            self.t = t
            self.step = step
            self.group = group
            self.state = state
            self.label = label
            self.mistake = mistake
            self.recovery = recovery
            self.widget = widget
            self.rule = rule
            self.override = override
            self.confidence = confidence
            self.vlm = vlm
            self.graphID = graphID
            self.text = text
            self.outcome = outcome
        }

        /// How a session ended (`session_end`).
        public enum Outcome: String, VocabularyTerm {
            case completed, stopped, aborted
        }
    }

    /// The event types of report Table 4.10, plus `step_shown` and `session_end` (C6).
    public enum EventType: String, VocabularyTerm {
        case sessionStart = "session_start"
        case stateChange = "state_change"
        case stepShown = "step_shown"
        case stepDone = "step_done"
        case warning
        case warningDisputed = "warning_disputed"
        case hazard
        case hazardCleared = "hazard_cleared"
        case vlmCall = "vlm_call"
        case graphBuilt = "graph_built"
        case question
        case sessionEnd = "session_end"
    }

    /// A fact's new value, how it is known and the confidence of its evidence (C6
    /// `state_entry`; Table 4.10, report 5.9.3). `unknown` is never a state value
    /// (invariant 10), so `known` has no such case.
    public struct StateEntry: Encodable, Equatable, Sendable {
        public var value: FactValue
        public var known: Gate.Known
        public var confidence: Double
        /// The signals that confirmed it. `loosened` comes from a tap alone (D20, INC-02).
        public var sources: [Source]?

        public init(_ value: FactValue, _ known: Gate.Known, confidence: Double, sources: [Source]? = nil) {
            self.value = value
            self.known = known
            self.confidence = confidence
            self.sources = sources
        }
    }

    /// A signal that can confirm a fact, as C9 names it (C2 `source`).
    public enum Source: String, VocabularyTerm {
        case change, contact, depth, tray, detector, crop, vlm, tap
    }

    /// The outcomes of CheckAttempt (Algorithm 3) and the labels of ClassifyTransition
    /// (Algorithm 4).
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

    /// The kinds of mistake (report Table 5.8). A self-correction is logged as `undone`.
    public enum MistakeKind: String, VocabularyTerm {
        case transposition, deletion, insertion, substitution
        case wrongExecution = "wrong_execution"
    }
}

extension SessionLog.Event {
    /// C6 `event`: the ranges and patterns of its fields, then what its type requires.
    func check() throws(SessionLog.LineError) {
        try LogCheck.require(t.isFinite && t >= 0, "/t", "t is seconds since the start: finite, 0 or more")
        if let step { try LogCheck.id(step.rawValue, "/step") }
        if let group { try LogCheck.require(group >= 1, "/group", "a group is 1 or more") }
        if let state {
            try LogCheck.require(!state.isEmpty, "/state", "a state names at least one fact")
            for (fact, entry) in state.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                let place = "/state/" + LogCheck.token(fact.rawValue)
                try LogCheck.id(fact.rawValue, place)
                try entry.check(at: place)
            }
        }
        for (index, step) in (recovery ?? []).enumerated() { try LogCheck.id(step.rawValue, "/recovery/\(index)") }
        if let rule { try LogCheck.id(rule.rawValue, "/rule") }
        if let confidence { try LogCheck.unit(confidence, "/confidence") }
        if let graphID { try LogCheck.require(!graphID.isEmpty, "/graph_id", "the graph id is empty") }
        if let vlm { try vlm.check() }
        try checkType()
    }

    /// The fields each event type requires or rules out (the `allOf` of C6 `event`).
    private func checkType() throws(SessionLog.LineError) {
        switch type {
        case .sessionStart, .stateChange: try needs(["state": state != nil])
        case .stepShown: try needs(["step": step != nil, "group": group != nil])
        case .stepDone: try needs(["step": step != nil, "label": label != nil])
        case .warning, .warningDisputed:
            try needs(["widget": widget != nil, "label": label != nil])
            try LogCheck.require(widget == .w6, "/widget", "a warning shows W6; only W6 can be disputed (FR-11)")
        case .hazard:
            try needs(["widget": widget != nil, "rule": rule != nil, "override": override != nil])
            try LogCheck.require(widget == .w5, "/widget", "a hazard shows W5")
        case .hazardCleared: try needs(["rule": rule != nil])
        case .vlmCall: try needs(["vlm": vlm != nil])
        case .graphBuilt: try needs(["graph_id": graphID != nil])
        case .sessionEnd: try needs(["outcome": outcome != nil])
        case .question: break
        }
        if type != .vlmCall, vlm != nil {
            throw SessionLog.LineError(.fieldNotAllowed, pointer: "", "only a vlm_call event has vlm")
        }
        if type != .sessionEnd, outcome != nil {
            throw SessionLog.LineError(.fieldNotAllowed, pointer: "", "only a session_end event has outcome")
        }
        if override == true, confidence != nil {
            throw SessionLog.LineError(
                .fieldNotAllowed, pointer: "", "a safety override has no confidence (report 5.9.3)")
        }
    }

    /// Refuses the line, at the line itself, if a field its type requires is absent.
    private func needs(_ fields: KeyValuePairs<String, Bool>) throws(SessionLog.LineError) {
        for (name, present) in fields where !present {
            throw SessionLog.LineError(.missingField, pointer: "", "a \(type.rawValue) event needs \(name)")
        }
    }
}

extension SessionLog.StateEntry {
    /// C6 `state_entry`.
    func check(at place: String) throws(SessionLog.LineError) {
        try LogCheck.unit(confidence, place + "/confidence")
        if let sources {
            try LogCheck.require(
                !sources.isEmpty && Set(sources).count == sources.count, place + "/sources",
                "sources are at least one signal, each once")
        }
        if value == .loosened {
            // D20, INC-02: only the user's tap sets `loosened`.
            guard let sources else {
                throw SessionLog.LineError(.missingField, pointer: place, "loosened names its source, the tap")
            }
            try LogCheck.require(sources == [.tap], place + "/sources", "only a tap sets loosened (D20)")
        }
    }
}
