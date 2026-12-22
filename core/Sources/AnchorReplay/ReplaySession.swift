import AnchorCore
import Foundation

/// One replayed session (report 6.7.6): the gate, the sequencer, the recovery planner, the timers
/// and VLM scheduler, and the trigger policy, joined as the notes of CORE-04 to CORE-08 say, and
/// fed from an observation stream.
///
/// Time comes only from the stream's lines, and nothing is random, so the same inputs always give
/// the same bytes. A timer that falls due between two lines acts at the next line.
///
/// No VLM is called. A call about facts waits for the next `vlm` line of the same reason about one
/// of them. A call that no later line answers ends at once as timed out, since the default cooldown
/// would otherwise hold every later call back for good. That is always so for a heartbeat, a second
/// stall and a recovery question, whose answers C2 has no line for.
struct ReplaySession {
    /// What a session needs beside the stream: the settings read from C3, and C8's two maps.
    struct Setup {
        let gate: Gate.Settings
        let sequencer: Sequencer.Settings
        let planner: RecoveryPlanner.Settings
        let vlm: VLM.Settings
        let policy: TriggerPolicy.Settings
        /// C3 `vlm.in_session`, for the log.
        let provider: String
        let toolClasses: [ToolName: String]
        let motionAssets: [MotionKind: AssetName]
    }

    struct Output: Equatable {
        /// The session log (C6), JSON Lines.
        var log = Data()
        /// The widget timeline: JSON Lines, each line a C10 snapshot that stands until the next.
        var widgets = Data()
        /// Answers that were not used: no call was waiting for them, or the scheduler did not accept them.
        var unused: [String] = []
    }

    /// Written where C6 needs a text about the VLM that C2 does not carry.
    private static let notRecorded = "not recorded"

    private var gate: Gate
    private var sequencer: Sequencer
    private let planner: RecoveryPlanner
    private var scheduler: VLM.Scheduler
    private var policy: TriggerPolicy
    private let provider: String
    private var writer: SessionLog.Writer
    private let entries: [ObservationStream.Entry]
    private var output = Output()

    /// The stream's entry being taken, and its time. The session starts at 0, as C2's `t` does.
    private var index = -1
    private var now = 0.0
    /// The last processed frame; a skipped frame repeats it (report 5.5.1).
    private var seen: Gate.Observation?
    /// When each call out was sent.
    private var sent: [Int: Double] = [:]
    /// The warning whose fix is the path being followed, for `RecoveryPlanner.revise`.
    private var followed: Sequencer.Warning?

    /// Since the last run of the trigger policy.
    private var reports: [Sequencer.Report] = []
    private var stalled: [StepID]?
    private var stalledAgain: [StepID]?
    private var moveCamera: [Sequencer.Question] = []
    private var askTap: [Sequencer.Question] = []
    /// What the last run showed, and what the log already has of it.
    private var shown: WidgetCommands?
    private var hazardsShown: Set<HazardRuleID> = []
    private var warningsLogged: Set<String> = []

    /// Replays a whole stream.
    static func run(
        graph: ValidatedGraph, stream: ObservationStream, setup: Setup, header: SessionLog.Header
    ) throws -> Output {
        var session = try ReplaySession(graph: graph.graph, stream: stream, setup: setup, header: header)
        try session.start()
        for index in stream.entries.indices {
            do {
                try session.take(index)
            } catch {
                throw ObservationStream.LineError(line: stream.entries[index].line, problem: "refused: \(error)")
            }
        }
        try session.finish()
        return session.output
    }

    private init(graph: ProcedureGraph, stream: ObservationStream, setup: Setup, header: SessionLog.Header) throws {
        gate = Gate(settings: setup.gate)
        sequencer = try Sequencer(graph: graph, settings: setup.sequencer, toolClasses: setup.toolClasses)
        planner = RecoveryPlanner(settings: setup.planner)
        scheduler = VLM.Scheduler(settings: setup.vlm, graph: graph, start: now)
        policy = try TriggerPolicy(graph: graph, settings: setup.policy, motionAssets: setup.motionAssets)
        provider = setup.provider
        writer = try SessionLog.Writer(header: header)
        entries = stream.entries
        output.log = writer.headerLine
    }

    // MARK: - The session

    private mutating func start() throws {
        let step = sequencer.next.first
        try log(
            SessionLog.Event(
                .sessionStart, t: now, step: step, group: group(of: step),
                state: sequencer.state.entries.mapValues(Self.logged)))
        try handle(scheduler.show(displayed, at: now))
        try runPolicy()
    }

    private mutating func take(_ index: Int) throws {
        let entry = entries[index]
        now = entry.t
        // A call that fell due since the last line is sent before this line's answers are matched,
        // while the look-ahead for its answer still starts at this line.
        if case .answers = entry.input { try handle(scheduler.tick(at: now)) }
        self.index = index
        switch entry.input {
        case .frame(let frame):
            if let observation = frame.observation { seen = observation }
            let changes = try gate.step(frame, state: sequencer.gateState, waiting: sequencer.gateWaiting)
            try apply { try $0.receive(changes) }
        case .tap(let tap):
            try apply { try $0.tap(tap) }
        case .answers(let reason, let answers):
            try end(reason, answers, line: entry.line)
        }
        try handle(scheduler.tick(at: now))
        try runPolicy()
    }

    private mutating func finish() throws {
        try log(SessionLog.Event(.sessionEnd, t: now, outcome: displayed.isEmpty ? .completed : .stopped))
    }

    /// The step on screen: the recovery path's next step while one is followed, otherwise Next.
    private var displayed: [StepID] { sequencer.recovery?.path.first.map { [$0] } ?? sequencer.next }

    // MARK: - Inputs to the sequencer

    /// Gives the sequencer one input, then its report to the planner and the scheduler.
    private mutating func apply(_ input: (inout Sequencer) throws -> Sequencer.Report) throws {
        let (report, progress) = try write(input)
        // The questions of one moment are asked together, so that they leave in urgency order.
        let subjects = report.questions.map(VLM.Subject.facts) + (try plan(report))
        if !subjects.isEmpty { try handle(scheduler.ask(subjects, at: now)) }
        try handle(scheduler.retain(sequencer.questions, at: now))
        try handle(scheduler.show(displayed, at: now))
        if progress {
            try handle(scheduler.progress(at: now))
            stalledAgain = nil  // A stall that fell due before this change is over.
        }
    }

    /// One input to the sequencer, logged. `progress`: it confirmed a change, a step done or a new
    /// value in S (5.7.3).
    private mutating func write(_ input: (inout Sequencer) throws -> Sequencer.Report) throws
        -> (report: Sequencer.Report, progress: Bool)
    {
        let before = sequencer.state
        let report = try input(&sequencer)
        reports.append(report)
        if sequencer.recovery == nil { followed = nil }
        try log(report, before: before)
        let changed = report.written.contains { before[$0]?.value != sequencer.state[$0]?.value }
        return (report, changed || !report.completed.isEmpty)
    }

    // MARK: - Recovery (report 5.7)

    /// The fixes for what a report found, or the path planned again (5.7.2). Returns the planner's
    /// questions for the VLM.
    private mutating func plan(_ report: Sequencer.Report) throws -> [VLM.Subject] {
        var questions: [VLM.Subject] = []
        var pathGiven = false
        for warning in report.raised {
            guard let fix = planner.fix(for: warning, in: sequencer) else { continue }
            if case .path = fix { pathGiven = true }
            questions += try follow(fix, startedBy: warning)
        }
        for outcome in report.outcomes {
            guard let fix = planner.fix(for: outcome, in: sequencer) else { continue }
            questions += try follow(fix, startedBy: nil)
        }
        // A path can only stop being valid when the record changes. Asked on every frame, `revise`
        // would ask the VLM again on every frame while no path is found.
        if !pathGiven, !report.written.isEmpty || !report.completed.isEmpty,
            let fix = planner.revise(sequencer, after: report, startedBy: followed)
        {
            questions += try follow(fix, startedBy: followed)
        }
        return questions
    }

    private mutating func follow(_ fix: RecoveryPlanner.Fix, startedBy warning: Sequencer.Warning?) throws
        -> [VLM.Subject]
    {
        switch fix {
        case .path(let recovery):
            _ = try write { try $0.follow(recovery) }
            if sequencer.recovery != nil { followed = warning }
        case .ask(let question):
            return [.recovery(question)]
        case .pending, .typed:
            break  // Only from an answer to a recovery question, which C2 has no line for.
        case .checkDamage, .rightTool:
            break  // For the screen: the policy takes them from the warning itself.
        case .pause:
            break  // For the screen, but the report names no widget for it (INC-43).
        }
        return []
    }

    // MARK: - The VLM (report 5.8)

    private mutating func handle(_ events: [VLM.Event]) throws {
        for event in events {
            switch event {
            case .send(let request):
                sent[request.id] = now
                let answered = entries[(index + 1)...].contains { entry in
                    guard case .answers(let reason, let answers) = entry.input else { return false }
                    return answers.contains { Self.asks(request, reason, about: $0.fact) }
                }
                if !answered { try end(request, VLM.Reply(outcome: .timedOut)) }
            case .firstStall(let steps):
                stalled = steps
            case .unanswered(let request):
                guard case .recovery(let question) = request.subject else { continue }
                let questions = try follow(planner.fix(unanswered: question), startedBy: nil)
                if !questions.isEmpty { try handle(scheduler.ask(questions, at: now)) }
            case .secondStall(let steps, _):
                stalledAgain = steps
            case .moveCamera(let question):
                moveCamera.append(question)
            case .askTap(let question):
                askTap.append(question)
            }
        }
    }

    private static func asks(_ request: VLM.Request, _ reason: VLM.Reason, about fact: FactID) -> Bool {
        guard case .facts(let question) = request.subject else { return false }
        return request.reason == reason && question.asked[fact] != nil
    }

    /// The answers of one call: they go to the call that is out for the same reason about their
    /// facts (notes/CORE-07.md).
    private mutating func end(_ reason: VLM.Reason, _ answers: [Sequencer.Answer], line: Int) throws {
        let request = scheduler.inFlight.first { call in
            answers.contains { Self.asks(call, reason, about: $0.fact) }
        }
        let mine = answers.filter { answer in request.map { Self.asks($0, reason, about: answer.fact) } ?? false }
        for answer in answers where !mine.contains(answer) {
            output.unused.append("\(line): no \(reason.rawValue) call is out about \(answer.fact); answer not used")
        }
        guard let request, let first = mine.first else { return }
        var reply = VLM.Reply(outcome: .answered)
        if mine.contains(where: { $0.outcome == .confirmed || $0.outcome == .rejected }) {
            reply.results = mine.filter { [.confirmed, .rejected, .inconclusive].contains($0.outcome) }
        } else {
            // C2's other outcomes are C6's ways of no answer, word for word.
            reply.outcome = VLM.CallOutcome(rawValue: first.outcome.rawValue) ?? .inconclusive
        }
        switch try end(request, reply) {
        case .outsideAllowedList(let problem):
            output.unused.append("\(line): the \(reason.rawValue) answer was not accepted: \(problem)")
        case .questionClosed:
            output.unused.append("\(line): the \(reason.rawValue) answer was not accepted: its question is closed")
        case .accepted, .noAnswer:
            break
        }
    }

    @discardableResult
    private mutating func end(_ request: VLM.Request, _ reply: VLM.Reply) throws -> VLM.Delivery.Verdict {
        let delivery = try scheduler.end(request.id, reply, at: now)
        try log(call(request, reply))
        for answer in delivery.answers { try apply { try $0.answer(answer) } }
        try handle(delivery.events)
        return delivery.verdict
    }

    // MARK: - The screen (report 6.6.1)

    /// Runs the trigger policy once on everything the line did, logs what it newly shows, and adds
    /// the snapshot to the timeline if the screen changed.
    private mutating func runPolicy() throws {
        let hidden = seen?.readings.filter { $0.hidden >= gate.settings.occShare }.map { FactID($0.fact) } ?? []
        // No `fixes`: the policy then shows the recovery path being followed, as it now stands.
        let commands = try policy.run(
            sequencer,
            TriggerPolicy.Events(
                t: now, reports: reports, firstStall: stalled == displayed,
                secondStall: stalledAgain == displayed, moveCamera: moveCamera, askTap: askTap,
                registrationTrusted: seen?.registrationTrusted ?? false, notVisible: Set(hidden)))
        reports = []
        stalled = nil
        stalledAgain = nil
        moveCamera = []
        askTap = []
        try log(commands)
        if shown.map({ !Self.sameScreen($0, commands) }) ?? true {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            output.widgets += try encoder.encode(commands) + Data("\n".utf8)
        }
        shown = commands
    }

    /// Whether a run left the screen as it was: all but the time, the run's number and the `new`
    /// marks that have ended. A widget announced anew, such as a stall's reminder, is a change.
    private static func sameScreen(_ a: WidgetCommands, _ b: WidgetCommands) -> Bool {
        a.step == b.step && a.group == b.group && a.screenState == b.screenState
            && a.widgets.count == b.widgets.count
            && zip(a.widgets, b.widgets).allSatisfy { a, b in
                !b.isNew && a.id == b.id && a.origin == b.origin && a.step == b.step && a.anchor == b.anchor
                    && a.targets == b.targets && a.face == b.face && a.confidence == b.confidence
                    && a.forHazard == b.forHazard && a.dimReasons == b.dimReasons && a.content == b.content
            }
    }
}

// MARK: - The session log (C6)

extension ReplaySession {
    private mutating func log(_ event: SessionLog.Event) throws {
        output.log += try writer.line(for: event)
    }

    /// What one input did to the record: each change undone or off the graph, each step done with
    /// the effects it wrote, then the other facts written.
    private mutating func log(_ report: Sequencer.Report, before: Sequencer.State) throws {
        var fresh = report.written.filter { before[$0] != sequencer.state[$0] }
        func taken(_ facts: Set<FactID>) -> [FactID: SessionLog.StateEntry]? {
            var state: [FactID: SessionLog.StateEntry] = [:]
            for fact in fresh where facts.contains(fact) { state[fact] = sequencer.state[fact].map(Self.logged) }
            fresh.removeAll { facts.contains($0) }
            return state.isEmpty ? nil : state
        }
        for outcome in report.outcomes where outcome.label == .undone || outcome.label == .offGraph {
            guard let state = taken(Set(outcome.facts)) else { continue }
            try log(
                SessionLog.Event(
                    .stateChange, t: now, step: outcome.step, state: state, label: outcome.label.flatMap(Self.logged)))
        }
        for id in report.completed {
            let outcome = report.outcomes.first { $0.step == id && $0.label != nil }
            guard let label = sequencer.done[id] ?? outcome?.label else { continue }
            let effects = sequencer.graph.steps.first { $0.id == id }?.eff.keys.map { $0 } ?? []
            try log(
                SessionLog.Event(
                    .stepDone, t: now, step: id, state: taken(Set(effects)), label: Self.logged(label),
                    mistake: outcome?.mistake.flatMap(Self.logged)))
        }
        if let state = taken(Set(fresh)) {
            try log(SessionLog.Event(.stateChange, t: now, step: displayed.first, state: state))
        }
        for warning in report.disputed {
            try log(
                SessionLog.Event(
                    .warningDisputed, t: now, step: warning.step ?? warning.candidates.first,
                    label: Self.logged(warning.label), mistake: Self.logged(warning.mistake), widget: .w6))
        }
    }

    /// What a run of the policy newly shows: a hazard rule's W5 and its end, a W6 and the step.
    private mutating func log(_ commands: WidgetCommands) throws {
        var hazards: Set<HazardRuleID> = []
        for widget in commands.widgets {
            switch widget.content {
            case .hazard(let hazard):
                guard widget.origin == .hazardRule, let rule = hazard.rule else { continue }
                hazards.insert(rule)
                guard !hazardsShown.contains(rule) else { continue }
                try log(
                    SessionLog.Event(
                        .hazard, t: now, step: commands.step, widget: .w5, rule: rule, override: widget.override,
                        confidence: widget.confidence, text: hazard.text))
            case .corrective(let corrective):
                guard warningsLogged.insert(widget.id).inserted else { continue }
                try log(
                    SessionLog.Event(
                        .warning, t: now, step: widget.step, label: Self.logged(corrective.label),
                        mistake: corrective.mistake.flatMap(Self.logged),
                        recovery: corrective.fix.isEmpty ? nil : corrective.fix, widget: .w6,
                        confidence: widget.confidence, text: corrective.text))
            default:
                continue
            }
        }
        for rule in hazardsShown.subtracting(hazards).sorted(by: { $0.rawValue < $1.rawValue }) {
            try log(SessionLog.Event(.hazardCleared, t: now, rule: rule))
        }
        hazardsShown = hazards
        if let step = commands.step, let group = commands.group, step != shown?.step {
            try log(
                SessionLog.Event(
                    .stepShown, t: now, step: step, group: group,
                    widget: commands.widgets.first { $0.origin == .step }?.widgetClass))
        }
    }

    private func call(_ request: VLM.Request, _ reply: VLM.Reply) -> SessionLog.Event {
        let facts: [FactID]
        var results: [SessionLog.VLMCall.Answer]?
        switch request.subject {
        case .facts(let question):
            facts = Array(question.asked.keys)
            if reply.outcome == .answered {
                results = reply.results.compactMap { answer in
                    SessionLog.VLMCall.Verdict(rawValue: answer.outcome.rawValue).map {
                        // C6 needs a confidence; the sequencer too takes a missing one as 1 (INC-35).
                        .init(fact: answer.fact, value: answer.value, result: $0, confidence: answer.confidence ?? 1)
                    }
                }
            }
        case .recovery(let question): facts = Array(question.changed.keys) + Array(question.restores.keys)
        default: facts = []
        }
        let seconds = now - (sent[request.id] ?? now)
        return SessionLog.Event(
            .vlmCall, t: now,
            vlm: SessionLog.VLMCall(
                reason: request.reason, provider: provider, model: Self.notRecorded, promptVersion: Self.notRecorded,
                latencyMS: (seconds * 1000).rounded(), outcome: reply.outcome,
                facts: facts.isEmpty ? nil : facts.sorted { $0.rawValue < $1.rawValue }, results: results))
    }

    private func group(of step: StepID?) -> Int? { sequencer.graph.steps.first { $0.id == step }?.group }

    private static func logged(_ entry: Sequencer.State.Entry) -> SessionLog.StateEntry {
        let sources = entry.sources.compactMap(SessionLog.Source.init(rawValue:))
        return SessionLog.StateEntry(
            entry.value, entry.known, confidence: entry.confidence, sources: sources.isEmpty ? nil : sources)
    }

    /// The log spells the sequencer's labels and mistake kinds the same way (C6, vocabulary).
    private static func logged(_ label: Sequencer.Label) -> SessionLog.Label? { .init(rawValue: label.rawValue) }
    private static func logged(_ kind: Sequencer.MistakeKind) -> SessionLog.MistakeKind? {
        .init(rawValue: kind.rawValue)
    }
}
