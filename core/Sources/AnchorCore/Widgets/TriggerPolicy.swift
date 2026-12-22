import Foundation

/// The trigger policy (report 5.9 and 6.6.1): after each event, it decides which widgets are
/// shown and how they share the screen, and hands the renderer the whole set as C10 commands.
///
/// Each run takes the sequencer, read only, and what happened since the last run, then follows
/// 6.6.1's seven steps: proposals from the hazard rules, the current step, the sequencer's
/// warnings, the VLM's latest answer and the pending list (1); the per-class thresholds τ_c of
/// Equation 5.1, with a hazard's W1 on the W5 threshold and safety overrides untested (2); ids
/// kept while a widget stays, so only new ones are announced (3); the priority order W5, W6, W3,
/// W1, W2, W4 (4); the screen limit, at most one W6 and `widget_limit` part widgets (5); the
/// screen state and dimming (6); and the anchors of Table 5.14 (7).
///
/// It writes nothing the sequencer owns (invariant 1): it keeps only what the screen needs, the
/// ids on screen, the step under way, the user's requests and the second stall that stand. The
/// same runs always give the same commands: no clock, no randomness (AGENTS.md Section 7).
public struct TriggerPolicy: Sendable {
    /// The policy's settings, read by name from the configuration (C3).
    public struct Settings: Equatable, Sendable {
        /// τ_c for each widget class (Equation 5.1, Table 5.10): `tau.W1` to `tau.W6`.
        public let tau: [WidgetClass: Double]
        /// Part-anchored widgets shown at once (6.6.1 step 5): `widget_limit`.
        public let widgetLimit: Int
        /// Whether a step's hazard note dims the other widgets: `core.step_note_dims_others`
        /// (INC-10, ADR-BOOT-03-widget-commands).
        public let stepNoteDimsOthers: Bool

        /// Checks the ranges C3 gives.
        public init(tau: [WidgetClass: Double], widgetLimit: Int, stepNoteDimsOthers: Bool) throws {
            for widgetClass in WidgetClass.allCases {
                guard let value = tau[widgetClass] else { throw SettingsError.missingThreshold(widgetClass) }
                guard (0...1).contains(value) else {
                    throw SettingsError.outOfRange(name: "tau.\(widgetClass.rawValue)", value: value)
                }
            }
            guard widgetLimit >= 1 else {
                throw SettingsError.outOfRange(name: "widget_limit", value: Double(widgetLimit))
            }
            self.tau = tau
            self.widgetLimit = widgetLimit
            self.stepNoteDimsOthers = stepNoteDimsOthers
        }

        /// τ for a class; every class has one (checked above).
        func threshold(_ widgetClass: WidgetClass) -> Double { tau[widgetClass] ?? 0 }
    }

    public enum SettingsError: Error, Equatable {
        case missingThreshold(WidgetClass)
        case outOfRange(name: String, value: Double)
    }

    /// Input the policy refuses whole, before it changes anything.
    public enum InputError: Error, Equatable {
        /// The sequencer guides another graph.
        case otherGraph(String)
        /// A step's motion that the asset manifest (C8) has no motion asset for, so W2 could not
        /// be drawn.
        case unmappedMotion(MotionKind)
        case badTime(Double)
        case timeWentBack(previous: Double, now: Double)
        case notAScore(Double)
        case unknownFact(String)
        case unknownStep(String)
        /// A W1 or W3 proposal with nothing to draw it on.
        case noTargets(WidgetClass)
    }

    /// A widget the VLM's latest answer proposes (report 5.8.3): its class and content, its
    /// targets and its calibrated confidence (Table 5.11).
    public struct Proposal: Equatable, Sendable {
        /// The answer's number, given by the caller: a new answer's widgets are announced anew.
        public let answer: Int
        public let content: WidgetCommand.Content
        public let targets: [FactID]
        public let confidence: Double
        public let step: StepID?

        public init(
            answer: Int, content: WidgetCommand.Content, targets: [FactID] = [], confidence: Double,
            step: StepID? = nil
        ) {
            self.answer = answer
            self.content = content
            self.targets = targets
            self.confidence = confidence
            self.step = step
        }
    }

    /// What happened since the last run (6.6.1: the sequencer has already taken it all in).
    public struct Events: Sendable {
        /// Seconds since the session started, on the monotonic clock.
        public var t: Double
        /// The sequencer's reports since the last run, in order: for the contacts that start a
        /// step or touch inside, and the steps done.
        public var reports: [Sequencer.Report]
        /// The widgets of the VLM's latest answer, already checked as in 5.8.4.
        public var answer: [Proposal]
        /// The recovery planner's fix for a W6, by the sequencer's warning id (5.7).
        public var fixes: [Int: [StepID]]
        /// The first stall of the current step (5.7.3): its W1, W3 and W4 are shown again as new.
        public var firstStall: Bool
        /// The second stall of the current step (5.7.3), with no progress since: the facts to check
        /// again are shown. Passed once; the policy keeps it until progress or another step.
        public var secondStall: Bool
        /// Questions the VLM could not settle, for a clearer view (5.8.4, W4). Passed once, like
        /// `askTap`: the policy keeps each until the sequencer closes its question.
        public var moveCamera: [Sequencer.Question]
        /// Questions the VLM could not settle twice, for the user's tap (5.8.4, FR-07). The
        /// scheduler sends none for a hazard's end, and the sequencer lets no tap end one (invariant 5).
        public var askTap: [Sequencer.Question]
        /// Registration is trusted (invariant 10): if not, every widget anchored to the device dims.
        public var registrationTrusted: Bool
        /// Facts whose anchor cannot be seen now (Table 5.14): their part widgets dim.
        public var notVisible: Set<FactID>

        public init(
            t: Double, reports: [Sequencer.Report] = [], answer: [Proposal] = [], fixes: [Int: [StepID]] = [:],
            firstStall: Bool = false, secondStall: Bool = false, moveCamera: [Sequencer.Question] = [],
            askTap: [Sequencer.Question] = [], registrationTrusted: Bool = true, notVisible: Set<FactID> = []
        ) {
            self.t = t
            self.reports = reports
            self.answer = answer
            self.fixes = fixes
            self.firstStall = firstStall
            self.secondStall = secondStall
            self.moveCamera = moveCamera
            self.askTap = askTap
            self.registrationTrusted = registrationTrusted
            self.notVisible = notVisible
        }
    }

    /// The step under way: started by an allowed contact (Algorithm 3's "none" with a step), with
    /// that contact's confidence, for its hazard note (ADR-BOOT-03-widget-commands, INC-10).
    struct UnderWay: Equatable, Sendable {
        let step: StepID
        let confidence: Double
    }

    /// What the user is asked to do about a question the VLM could not settle (5.8.4).
    enum Request: String, Sendable {
        case camera, tap
    }

    /// The second stall that stands: its step, and the values of S then. A new value is progress.
    struct SecondStall: Equatable, Sendable {
        let step: StepID
        let values: Assignment
    }

    public let graph: ProcedureGraph
    public let settings: Settings
    /// The C8 motion asset that draws each motion kind.
    public let motionAssets: [MotionKind: AssetName]

    /// The hazard rules, as read from the sequencer.
    public let hazards: HazardDisplay
    /// The ids shown by the last run.
    public private(set) var onScreen: Set<String> = []
    /// The number of runs so far, so the next run's `seq`.
    public private(set) var runs = 0
    private(set) var underWay: UnderWay?
    /// The cover's pry step, once the user has tried it (5.7.3, INC-43). Apart from `underWay`,
    /// which any other allowed contact replaces, and which a VERIFY does not set. It starts with a
    /// contact on the step's cue that is allowed or a VERIFY. It ends when the step is done, or is
    /// not the current one while no question about it is open.
    private(set) var triedPry: StepID?
    /// By the question's id, while the sequencer holds it open (INC-43).
    private(set) var requests: [Int: Request] = [:]
    private(set) var secondStall: SecondStall?
    private var lastT: Double?

    let facts: [FactID: Fact]
    let steps: [StepID: Step]

    /// `motionAssets` maps each motion kind to the C8 motion asset that draws it. Every step that
    /// shows a W2 must have an asset for its first motion.
    public init(graph: ProcedureGraph, settings: Settings, motionAssets: [MotionKind: AssetName]) throws {
        for step in graph.steps where step.widgets.contains(.w2) {
            if let kind = step.motionSpec.first?.kind, motionAssets[kind] == nil {
                throw InputError.unmappedMotion(kind)
            }
        }
        self.graph = graph
        self.settings = settings
        self.motionAssets = motionAssets
        hazards = HazardDisplay(graph: graph)
        facts = Dictionary(graph.facts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        steps = Dictionary(graph.steps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// One run (report 6.6.1).
    public mutating func run(_ sequencer: Sequencer, _ events: Events) throws -> WidgetCommands {
        try check(sequencer, events)
        lastT = events.t
        follow(events.reports, sequencer)
        let current = currentStep(sequencer)
        if let underWay, underWay.step != current?.id { self.underWay = nil }
        keep(events, sequencer, current)

        // 1. Proposals, each with its class, targets and p (Table 5.11).
        var proposals = hazardProposals(sequencer)
        proposals += noteProposals(current)
        proposals += warningProposals(sequencer, events)
        proposals += answerProposals(events, sequencer)
        proposals += requestProposals(sequencer)
        proposals += secondStallProposals(current, sequencer)
        proposals += stepProposals(current, sequencer, stalled: events.firstStall)
        proposals += pendingProposals(sequencer)

        // 2. Thresholds: p ≥ τ_c; a hazard's W1 uses the W5 threshold; an override is not tested.
        proposals = proposals.filter { proposal in
            guard let p = proposal.confidence else { return true }
            return p >= settings.threshold(proposal.forHazard == nil ? proposal.widgetClass : .w5)
        }
        // A step's highlight on a part its hazard's W1 already marks is that W1 (hazard.json).
        let marked = Set(proposals.filter { $0.forHazard != nil }.flatMap(\.targets))
        proposals.removeAll {
            $0.origin != .vlm && $0.widgetClass == .w1 && $0.forHazard == nil && !$0.targets.isEmpty
                && Set($0.targets).isSubset(of: marked)
        }

        // 4. Priority order; the sort is stable, so equal ranks keep the order of collection.
        let ordered = proposals.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }
            .map(\.element)

        // 5. The screen limit.
        var shown: [Candidate] = []
        var parts = 0
        var correctiveShown = false
        for proposal in ordered {
            if proposal.widgetClass == .w5 {
                shown.append(proposal)  // the banner is always shown
            } else if proposal.forHazard != nil {
                shown.append(proposal)  // with its banner (5.9.1); it takes a part place first
                parts += 1
            } else if proposal.widgetClass == .w6 {
                if !correctiveShown { shown.append(proposal) }
                correctiveShown = true
            } else if proposal.anchor == .part {
                if parts < settings.widgetLimit { shown.append(proposal) }
                parts += 1
            } else {
                shown.append(proposal)
            }
        }

        // 6. The screen state and dimming; 3 and 7: ids, announcements and anchors.
        let state: WidgetCommands.ScreenState =
            shown.contains { $0.widgetClass == .w5 && ($0.origin == .hazardRule || $0.origin == .vlm) }
            ? .hazard : shown.contains { $0.widgetClass == .w6 } ? .corrective : .normal
        let noteDims = settings.stepNoteDimsOthers && shown.contains { $0.origin == .stepNote }
        let widgets = shown.map { proposal in
            WidgetCommand(
                id: proposal.id, origin: proposal.origin, step: proposal.step, anchor: proposal.anchor,
                targets: proposal.anchor == .part ? proposal.targets : [], face: proposal.face,
                confidence: proposal.confidence, forHazard: proposal.forHazard,
                dimReasons: dimReasons(proposal, state: state, noteDims: noteDims, events),
                isNew: proposal.forceNew || !onScreen.contains(proposal.id), content: proposal.content)
        }
        onScreen = Set(widgets.map(\.id))
        defer { runs += 1 }
        return WidgetCommands(
            t: events.t, seq: runs, step: current?.id, group: current?.group, screenState: state, widgets: widgets)
    }

    /// Report 6.6.1 step 6, Table 5.14 and invariant 10, in C10's order of reasons.
    private func dimReasons(
        _ proposal: Candidate, state: WidgetCommands.ScreenState, noteDims: Bool, _ events: Events
    ) -> [WidgetCommand.DimReason] {
        var reasons: [WidgetCommand.DimReason] = []
        let guidance = proposal.widgetClass != .w5 && proposal.widgetClass != .w6 && proposal.forHazard == nil
        if guidance, state == .hazard { reasons.append(.hazard) }
        if guidance, state == .corrective { reasons.append(.corrective) }
        if guidance, noteDims { reasons.append(.stepNote) }
        if proposal.anchor == .part, !proposal.targets.isEmpty,
            proposal.targets.allSatisfy(events.notVisible.contains)
        {
            reasons.append(.notVisible)
        }
        if !events.registrationTrusted, proposal.anchor != .screen { reasons.append(.unregistered) }
        return reasons
    }

    // MARK: - The current step

    /// The steps the user is expected to do: the recovery path's first step while a mistake is
    /// being fixed, done before or not, since the sequencer labels that step RECOVERY STEP
    /// (Table 5.7); otherwise Next (report 5.6.1). Skipping a step of the path is the sequencer's
    /// to decide, not the display's (review R1 on #132).
    func expected(_ sequencer: Sequencer) -> [StepID] {
        if let first = sequencer.recovery?.path.first { return [first] }
        return sequencer.next
    }

    /// The step the screen is about: the step under way if it is expected, otherwise the first
    /// expected step in plan order (INC-39).
    func currentStep(_ sequencer: Sequencer) -> Step? {
        let expected = expected(sequencer)
        let id = underWay.flatMap { expected.contains($0.step) ? $0.step : nil } ?? expected.first
        return id.flatMap { steps[$0] }
    }

    /// Notes the step each allowed contact starts, and forgets it once it is done.
    private mutating func follow(_ reports: [Sequencer.Report], _ sequencer: Sequencer) {
        for outcome in reports.flatMap(\.outcomes) where outcome.label == nil {
            if let step = outcome.step, let contact = outcome.contact {
                underWay = UnderWay(step: step, confidence: contact.confidence)
            }
        }
        if let underWay, sequencer.done[underWay.step] != nil { self.underWay = nil }
        for outcome in reports.flatMap(\.outcomes) where outcome.label == nil || outcome.label == .verify {
            if let step = outcome.step, outcome.contact != nil, steps[step]?.type == .pryCover { triedPry = step }
        }
    }

    /// Takes in the requests and the second stall, and drops those that are over (INC-43): a request
    /// once its question is closed, a tried pry as `triedPry` says, the second stall at progress or
    /// another step.
    private mutating func keep(_ events: Events, _ sequencer: Sequencer, _ current: Step?) {
        for question in events.moveCamera { requests[question.id] = .camera }
        for question in events.askTap { requests[question.id] = .tap }
        let open = Set(sequencer.questions.map(\.id))
        requests = requests.filter { open.contains($0.key) }

        if let step = triedPry {
            let asked = sequencer.questions.contains { $0.step == step }
            if sequencer.done[step] != nil || (step != current?.id && !asked) { triedPry = nil }
        }

        let values = sequencer.state.entries.mapValues(\.value)
        if events.secondStall { secondStall = current.map { SecondStall(step: $0.id, values: values) } }
        if let stall = secondStall, stall.step != current?.id || stall.values != values { secondStall = nil }
    }

    // MARK: - Checking input

    private func check(_ sequencer: Sequencer, _ events: Events) throws {
        guard sequencer.graph.graphID == graph.graphID else { throw InputError.otherGraph(sequencer.graph.graphID) }
        guard events.t.isFinite, events.t >= 0 else { throw InputError.badTime(events.t) }
        if let lastT, events.t < lastT { throw InputError.timeWentBack(previous: lastT, now: events.t) }
        for proposal in events.answer {
            guard (0...1).contains(proposal.confidence) else { throw InputError.notAScore(proposal.confidence) }
            if let fact = proposal.targets.first(where: { facts[$0] == nil }) {
                throw InputError.unknownFact(fact.rawValue)
            }
            if let step = proposal.step, steps[step] == nil { throw InputError.unknownStep(step.rawValue) }
            let widgetClass = proposal.content.widgetClass
            if (widgetClass == .w1 || widgetClass == .w3), proposal.targets.isEmpty {
                throw InputError.noTargets(widgetClass)
            }
        }
        for step in events.fixes.values.joined() where steps[step] == nil {
            throw InputError.unknownStep(step.rawValue)
        }
    }
}

extension TriggerPolicy.Settings: Decodable {
    private enum Key: String, CodingKey {
        case tau, widgetLimit = "widget_limit", core
    }

    private enum CoreKey: String, CodingKey {
        case stepNoteDimsOthers = "step_note_dims_others"
    }

    /// Reads the policy's keys from the whole configuration file (C3) and ignores the rest.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let tau = try c.decode([String: Double].self, forKey: .tau)
        let core = try c.nestedContainer(keyedBy: CoreKey.self, forKey: .core)
        try self.init(
            tau: Dictionary(
                uniqueKeysWithValues: WidgetClass.allCases.compactMap { w in tau[w.rawValue].map { (w, $0) } }),
            widgetLimit: c.decode(Int.self, forKey: .widgetLimit),
            stepNoteDimsOthers: core.decode(Bool.self, forKey: .stepNoteDimsOthers))
    }
}
