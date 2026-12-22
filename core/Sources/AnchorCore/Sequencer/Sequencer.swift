import Foundation

/// The sequencer (report 5.6): it labels what the gate, the user and the VLM report against the
/// procedure graph, and keeps the record of the session.
///
/// Only the sequencer writes the guidance state (invariant 1). That is kept by access control:
/// every part of the record is `private(set)` here, and the entries of S are `fileprivate(set)`,
/// so no code outside this file can write them, inside AnchorCore or out. The decisions of
/// Algorithms 3 and 4 live in SequencerRules.swift and only read the record; everything they
/// decide is applied here. `SequencerWriterTests` checks that a write from elsewhere does not
/// compile.
///
/// The same inputs always give the same outputs (AGENTS.md Section 7): no clock, no randomness,
/// and every set or dictionary is walked in a fixed order.
public struct Sequencer: Sendable {
    /// The state S (report 5.6.1): for each fact, its value, how it is known, how confident the
    /// system is, and the signals behind it (C6 `state_entry`).
    public struct State: Equatable, Sendable {
        public struct Entry: Equatable, Sendable {
            public let value: FactValue
            /// Observed, assumed or inferred (report 5.2.1).
            public let known: Gate.Known
            public let confidence: Double
            /// The signals behind the value, sorted: `tap` and `vlm` beside the gate's.
            public let sources: [String]

            public init(value: FactValue, known: Gate.Known, confidence: Double, sources: [String]) {
                self.value = value
                self.known = known
                self.confidence = confidence
                self.sources = sources
            }
        }

        public fileprivate(set) var entries: [FactID: Entry]

        fileprivate init(entries: [FactID: Entry]) { self.entries = entries }

        public subscript(_ fact: FactID) -> Entry? { entries[fact] }

        /// Whether every fact of `condition` has one of its values.
        public func holds(_ condition: Condition) -> Bool {
            condition.allSatisfy { fact, values in entries[fact].map { values.contains($0.value) } ?? false }
        }
    }

    public let graph: ProcedureGraph
    public let settings: Settings
    /// Each tool name's detector class, from the asset manifest (C8), for the wrong-tool check.
    public let toolClasses: [ToolName: String]

    /// S.
    public private(set) var state: State
    /// The done flags, with the label each step was done under.
    public private(set) var done: [StepID: Label] = [:]
    /// Skipped steps and deferred fixes (5.6.1). `pending fixes` follows it.
    public private(set) var pending: [PendingEntry] = []
    /// Prec, while a mistake is being fixed.
    public private(set) var recovery: Recovery?
    /// Facts whose change the VLM rejected, with the rejected value: that value is ignored until
    /// the reading changes (5.6.4).
    public private(set) var held: [FactID: FactValue] = [:]
    /// Unk of the last gate output.
    public private(set) var unseen: Set<FactID> = []
    /// The W6 warnings standing.
    public private(set) var warnings: [Warning] = []
    /// Dismissed warnings, until their contacts end (5.6.5).
    public private(set) var dismissals: [Dismissal] = []
    /// The hazard rules whose reassembly exception is withdrawn: since their reassembly step was last
    /// done, a part inside was touched (5.9.1, INC-39) or changed OUT OF ORDER or OFF GRAPH, or the
    /// step itself was done as SKIPPED too early (INC-46). Doing the step again decides anew.
    public private(set) var withdrawnExceptions: Set<HazardRuleID> = []
    /// The contacts the gate has sent and not yet reported ended.
    private(set) var liveContacts: Set<ContactKey> = []
    /// The open questions and the changes waiting on them.
    private(set) var inquiries: [Inquiry] = []
    /// Numbers questions and warnings.
    private var lastID = 0

    let facts: [FactID: Fact]
    let stepIndex: [StepID: Int]
    let planPosition: [Int: Int]

    /// Starts a session with the graph's starting values (report 5.2.1, invariant 16).
    /// `toolClasses` is the asset manifest's map from tool name to detector class (C8). Every tool
    /// a step names must be in it, or the wrong-tool check could not tell that tool apart.
    public init(graph: ProcedureGraph, settings: Settings, toolClasses: [ToolName: String]) throws {
        // Invariant 4. On `main` this is the document's claim; CORE-02's validator will vouch for it.
        guard graph.validated else { throw InputError.graphNotValidated }
        if let tool = graph.steps.compactMap(\.tool).first(where: { toolClasses[$0] == nil }) {
            throw InputError.unmappedTool(tool.rawValue)
        }
        self.graph = graph
        self.settings = settings
        self.toolClasses = toolClasses
        facts = Dictionary(graph.facts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        stepIndex = Dictionary(
            graph.steps.indices.map { (graph.steps[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
        planPosition = Dictionary(
            graph.plan.indices.map { (graph.plan[$0], $0) }, uniquingKeysWith: { first, _ in first })
        var entries: [FactID: State.Entry] = [:]
        for fact in graph.facts {
            entries[fact.id] = State.Entry(
                value: fact.initial, known: fact.known == .observed ? .observed : .assumed, confidence: 1, sources: [])
        }
        state = State(entries: entries)
    }

    // MARK: - Inputs

    /// One gate output: Γ, then E through CheckAttempt (Algorithm 3), then Δ through
    /// ClassifyTransition (Algorithm 4), then the record is brought up to date (5.6.4).
    public mutating func receive(_ output: Gate.Output) throws -> Report {
        let changes = try output.changes.map { try change($0) }.sorted { $0.fact.rawValue < $1.fact.rawValue }
        let confirmations = try output.confirmations.map { try change($0) }.sorted {
            $0.fact.rawValue < $1.fact.rawValue
        }
        let unknown = try output.unknown.map { try fact($0) }
        let ambiguous = try output.ambiguous.map { try fact($0) }.sortedByID()

        let doneBefore = done
        var report = Report()
        unseen = Set(unknown)
        let waiting = waitingFacts
        let leftAlone = gateWaiting
        var delta: [Change] = []
        // Clear readings of a hazard's fact that a question asks about (INC-50).
        let seen = (confirmations + changes).filter {
            waiting.contains($0.fact) && !leftAlone.contains($0.fact.rawValue)
        }
        for change in confirmations + changes where !waiting.contains(change.fact) {
            if let value = held[change.fact] {
                if value == change.value { continue }
                held[change.fact] = nil  // the reading has changed
            }
            if state[change.fact]?.value == change.value {
                write(change.fact, observed(change), &report)
            } else {
                delta.append(change)
            }
        }

        for end in output.endedContacts {
            liveContacts.remove(ContactKey(track: end.track, region: end.region))
            dismissals.removeAll { $0.warning.contact?.track == end.track && $0.warning.contact?.region == end.region }
        }
        for contact in output.contacts { liveContacts.insert(ContactKey(track: contact.track, region: contact.region)) }
        // A touch inside withdraws the reassembly exception (5.9.1, INC-39). E comes before Δ, so
        // a reassembly step done in this same output grants it again.
        withdrawExceptions(ifInside: output.contacts.compactMap { regionFact($0.region) })
        var started = Set<StepID>()
        for contact in output.contacts {
            let decision = checkAttempt(contact)
            if case .passes(let step?) = decision { started.insert(step) }
            apply(decision, for: contact, &report)
        }
        for fact in ambiguous {
            if let kind = facts[fact]?.kind {
                ask(.fineState, asked: [fact: kind.values], step: nil, deferring: [], &report)
            }
        }
        if delta.isEmpty, seen.isEmpty, output.contacts.isEmpty {
            report.outcomes.append(Outcome(.noChange))
        }
        classify(delta, answered: [], &report)
        for change in seen { settle(by: change, &report) }
        return finish(report, doneBefore: doneBefore, started: started)
    }

    /// A tap of the user (C2 `tap`, report 5.6.4, FR-11).
    public mutating func tap(_ tap: Tap) throws -> Report {
        let doneBefore = done
        var report = Report()
        switch tap {
        case .markDone(let id):
            guard let marked = step(id) else { throw InputError.unknownStep(id.rawValue) }
            let waiting = waitingFacts
            var delta: [Change] = []
            var starting: [Change] = []
            for fact in marked.eff.keys.sortedByID() {
                guard let value = marked.eff[fact] else { continue }
                let change = tapped(fact, value)
                if waiting.contains(fact) {
                    // Only a tap that starts a hazard settles a question about its fact (INC-50).
                    if hazardStarting([fact: change]).contains(change) { starting.append(change) }
                    continue
                }
                held[fact] = nil  // the user's word lifts a hold
                if state[fact]?.value == value { write(fact, observed(change), &report) } else { delta.append(change) }
            }
            if delta.isEmpty, starting.isEmpty { report.outcomes.append(Outcome(.noChange)) }
            classify(delta, answered: [], &report)
            for change in starting { settle(by: change, &report) }

        case .confirmValue(let fact, let value):
            try check(fact, value)
            if let index = openQuestion(on: fact) {
                // A tap never ends a hazard (5.9.1, invariant 5): only the VLM answers that question.
                guard inquiries[index].question.reason != .hazardClear else { return Report() }
                settle(index, fact, Settled(value: value, holds: true, confidence: 1, origin: .tap), &report)
            } else {
                guard !waitingFacts.contains(fact) else { return Report() }
                held[fact] = nil
                let change = tapped(fact, value)
                if state[fact]?.value == value {
                    write(fact, observed(change), &report)
                    report.outcomes.append(Outcome(.noChange))
                } else {
                    classify([change], answered: [], &report)
                }
            }

        case .dismissWarning, .dismissWidget:
            // Only a W6 is dismissed; a hazard warning is not a warning of this list and S is not
            // touched, so it stands until evidence ends it (5.6.5).
            let disputed = warnings.filter { tap.dismisses($0) }
            guard !disputed.isEmpty else { return Report() }
            warnings.removeAll { tap.dismisses($0) }
            // The dismissal lasts until the causing contact ends; if it has ended already, there is
            // nothing to wait for, and the next contact may raise the warning again (review R2). A
            // finished change has no contact to wait for either: S holds it now, so the same reading
            // is no change. Doing the action again raises the warning again; so does a further effect
            // of it seen later, when θ allows partial matching (INC-42).
            dismissals += disputed.filter { warning in
                warning.contact.map { liveContacts.contains(ContactKey(track: $0.track, region: $0.region)) } ?? false
            }.map(Dismissal.init)
            report.disputed = disputed
        }
        return finish(report, doneBefore: doneBefore)
    }

    /// An answer about one fact (5.8.4). Confirmed or rejected settles the fact; once every fact of
    /// its question is settled, the waiting changes are labelled. Inconclusive, timed out or
    /// refused leaves the facts waiting.
    public mutating func answer(_ answer: Answer) throws -> Report {
        try check(answer.fact, answer.value)
        if let confidence = answer.confidence, !(confidence >= 0 && confidence <= 1) {
            throw InputError.notAScore(confidence)
        }
        guard answer.value != .loosened else { throw InputError.loosenedOnlyByTap }
        guard let index = openQuestion(on: answer.fact), answer.outcome == .confirmed || answer.outcome == .rejected
        else { return Report() }
        let doneBefore = done
        var report = Report()
        let settled = Settled(
            value: answer.value, holds: answer.outcome == .confirmed, confidence: answer.confidence ?? 1, origin: .vlm)
        settle(index, answer.fact, settled, &report)
        return finish(report, doneBefore: doneBefore)
    }

    /// Follows the recovery planner's path (5.7.2): its next step is labelled RECOVERY STEP.
    public mutating func follow(_ recovery: Recovery) throws -> Report {
        for id in recovery.path where step(id) == nil { throw InputError.unknownStep(id.rawValue) }
        try check(recovery.restores)
        self.recovery = recovery.path.isEmpty ? nil : recovery
        return finish(Report(), doneBefore: done)
    }

    /// Puts a fix that can wait on the pending list until its facts hold (5.6.1, 5.7.1).
    public mutating func deferFix(restoring condition: Condition) throws -> Report {
        try check(condition)
        if !pending.contains(.fix(condition)) { pending.append(.fix(condition)) }
        return finish(Report(), doneBefore: done)
    }

    // MARK: - Algorithm 3

    private mutating func apply(_ decision: AttemptDecision, for contact: Gate.ContactEvent, _ report: inout Report) {
        var outcome: Outcome
        switch decision {
        case .passes(let step):
            outcome = Outcome(nil, step: step)
        case .wrongExecution(let candidates):
            outcome = Outcome(.wrongExecution)
            outcome.candidates = candidates
            outcome.mistake = .wrongExecution
        case .verify(let step, let asked):
            outcome = Outcome(.verify, step: step)
            outcome.facts = asked.keys.sortedByID()
            ask(.verify, asked: asked, step: step, deferring: [], &report)
        case .outOfOrderAttempt(let step, let unmet, let missing, let mistake):
            outcome = Outcome(.outOfOrderAttempt, step: step)
            outcome.unmet = unmet
            outcome.missing = missing
            outcome.mistake = mistake
        }
        outcome.contact = contact
        report.outcomes.append(outcome)
        if let label = outcome.label, let mistake = outcome.mistake {
            raise(label, mistake, outcome, &report)
        }
    }

    // MARK: - Algorithm 4

    /// Labels a set of changes and applies each label (Algorithm 4, Table 5.7). `answered` holds
    /// the facts an answer has just settled.
    private mutating func classify(_ changes: [Change], answered: Set<FactID>, _ report: inout Report) {
        var delta = Dictionary(changes.map { ($0.fact, $0) }, uniquingKeysWith: { _, last in last })
        for fact in hazardEnding(delta) {
            guard let change = delta.removeValue(forKey: fact) else { continue }
            ask(.hazardClear, asked: [fact: [change.value]], step: nil, deferring: [change], &report)
        }
        for fact in delta.keys.sortedByID() {
            guard let change = delta[fact], isInBetween(change) else { continue }
            write(fact, observed(change), &report)
            delta[fact] = nil
        }
        while !delta.isEmpty {
            switch nextTransition(delta, answered: answered) {
            case .offGraph:
                var outcome = Outcome(.offGraph)
                outcome.facts = delta.keys.sortedByID()
                for fact in outcome.facts {
                    if let change = delta[fact] { write(fact, observed(change), &report) }
                }
                report.outcomes.append(outcome)
                // A part inside that no step explains changed: work inside too (INC-46).
                withdrawExceptions(ifInside: outcome.facts)
                delta = [:]

            case .tie(let tied):
                var outcome = Outcome(.verify)
                outcome.facts = tied
                report.outcomes.append(outcome)
                let waiting = tied.compactMap { delta.removeValue(forKey: $0) }
                ask(
                    .verify, asked: Dictionary(uniqueKeysWithValues: waiting.map { ($0.fact, [$0.value]) }), step: nil,
                    deferring: waiting, &report)

            case .label(let id, let explains, let decision):
                let explained = explains.compactMap { delta.removeValue(forKey: $0) }
                guard let labelled = step(id) else { continue }
                report.outcomes.append(apply(decision, to: labelled, explained: explained, &report))
            }
        }
    }

    /// Table 5.7: what one label does to S and to the rest of the record.
    private mutating func apply(_ decision: LabelDecision, to step: Step, explained: [Change], _ report: inout Report)
        -> Outcome
    {
        var outcome: Outcome
        switch decision {
        case .verify(let asked):
            outcome = Outcome(.verify, step: step.id)
            outcome.facts = asked.keys.sortedByID()
            ask(.verify, asked: asked, step: step.id, deferring: explained, &report)
            return outcome

        case .outOfOrder(let unmet, let missing, let mistake):
            // It has physically happened: S shows what did, and the step is done (5.6.4).
            for change in explained { write(change.fact, observed(change), &report) }
            markDone(step.id, as: .outOfOrder, &report)
            // Work inside over a live battery ends the reassembly exception like a touch, even if no
            // contact was seen: doing that work again does not bring it back (5.9.1; INC-46).
            withdrawExceptions(ifInside: [step.target])
            outcome = Outcome(.outOfOrder, step: step.id)
            outcome.unmet = unmet
            outcome.missing = missing
            outcome.mistake = mistake
            raise(.outOfOrder, mistake, outcome, &report)

        case .recoveryStep, .expected, .skipped:
            var completion = Completion(step: step.id, label: .expected, missing: [])
            if case .skipped(let missing) = decision {
                completion = Completion(step: step.id, label: .skipped, missing: missing)
            } else if decision == .recoveryStep {
                completion = Completion(step: step.id, label: .recoveryStep, missing: [])
            }
            outcome = Outcome(completion.label, step: step.id)
            outcome.missing = completion.missing
            // A step whose effect would end a hazard is done only once the VLM confirms it (R3).
            if applyEffects(of: step, explained, completing: completion, &report) { complete(completion, &report) }

        case .undone(let reversed):
            // A self-correction: the reversed step is asked for again.
            _ = applyEffects(of: step, explained, completing: nil, &report)
            done[reversed] = nil
            outcome = Outcome(.undone, step: step.id)
            outcome.reversed = reversed
        }
        outcome.facts = explained.map(\.fact).sortedByID()
        return outcome
    }

    /// Sets a step's done flag, whatever its label, and clears those of the later steps it reverses:
    /// it has just taken back what they did, so they are still to do (INC-41).
    private mutating func markDone(_ id: StepID, as label: Label, _ report: inout Report) {
        done[id] = label
        report.completed.append(id)
        for index in warnings.indices where warnings[index].step == id { warnings[index].stepDoneSince = true }
        for later in laterSteps(reversedBy: id) { done[later] = nil }
    }

    /// Withdraws every rule's reassembly exception if one of `touched` is inside the device, until the
    /// rule's reassembly step is done again (5.9.1; INC-39, INC-46).
    private mutating func withdrawExceptions(ifInside touched: [FactID]) {
        guard touched.contains(where: { facts[$0]?.inside == true }) else { return }
        withdrawnExceptions = Set(graph.hazardRules.filter { $0.reassemblyException != nil }.map(\.id))
        for index in inquiries.indices
        where graph.hazardRules.contains(where: { inquiries[index].deferred[$0.part] != nil }) {
            inquiries[index].touchedInside = touched
        }
    }

    /// Marks a labelled step done, with what its label adds to the record (Table 5.7).
    private mutating func complete(_ completion: Completion, _ report: inout Report) {
        markDone(completion.step, as: completion.label, &report)
        for rule in graph.hazardRules where rule.reassemblyException == completion.step {
            // Plugged in as SKIPPED, the battery gets the exception only if nothing but access steps
            // was left at that moment. Finishing the work inside later, over a live battery, does not
            // earn it (5.9.1: "not early or out of order"; INC-46).
            let onlyAccessLeft = completion.missing.allSatisfy { step($0)?.phase == .access } && !insideStepIsLeft
            if completion.label == .skipped, !onlyAccessLeft {
                withdrawnExceptions.insert(rule.id)
            } else {
                withdrawnExceptions.remove(rule.id)
            }
        }
        for id in waitingBeforeRefit(completion.missing) where !pending.contains(.skipped(id)) {
            pending.append(.skipped(id))
        }
        if completion.label == .recoveryStep, let path = recovery?.path, path.first == completion.step,
            let restores = recovery?.restores
        {
            recovery = Recovery(path: Array(path.dropFirst()), restores: restores)
        }
    }

    /// Applies eff(a): the effects seen in Δ as observed, the rest as inferred, at the mean
    /// confidence of the changes that identified the step (Table 5.7; INC-35). An inferred value
    /// is no evidence, so one that would end a hazard is withheld and asked about (5.9.1), and the
    /// step waits for the answer; if its fact already waits on a question, that answer brings the
    /// value in instead. Returns whether the step can be marked done now (review R3).
    private mutating func applyEffects(
        of step: Step, _ explained: [Change], completing completion: Completion?, _ report: inout Report
    ) -> Bool {
        for change in explained.sorted(by: { $0.fact.rawValue < $1.fact.rawValue }) {
            write(change.fact, observed(change), &report)
        }
        let seen = Set(explained.map(\.fact))
        let confidence = explained.map(\.confidence).reduce(0, +) / Double(max(explained.count, 1))
        var doneNow = true
        for fact in step.eff.keys.sortedByID() where !seen.contains(fact) {
            guard let value = step.eff[fact], state[fact]?.value != value else { continue }
            let inferred = Change(
                fact: fact, value: value, confidence: confidence, sources: [], origin: .effect, vlmConfirmed: false)
            let endsHazard = !hazardEnding([fact: inferred]).isEmpty
            if waitingFacts.contains(fact) {
                if endsHazard { doneNow = false }
            } else if !endsHazard {
                write(fact, State.Entry(value: value, known: .inferred, confidence: confidence, sources: []), &report)
            } else {
                doneNow = false
                ask(
                    .hazardClear, asked: [fact: [value]], step: step.id, deferring: [], withholding: [fact: value],
                    completing: completion, &report)
            }
        }
        return doneNow
    }

    // MARK: - Questions and answers

    /// Opens a question, at most one per fact (5.6.4). Facts already waiting are not asked again;
    /// changes that wait on them join the question that asks about them.
    private mutating func ask(
        _ reason: Question.Reason, asked: Condition, step: StepID?, deferring changes: [Change],
        withholding withheld: Assignment = [:], completing completion: Completion? = nil, _ report: inout Report
    ) {
        let waiting = waitingFacts
        let fresh = asked.filter { !waiting.contains($0.key) }
        guard !fresh.isEmpty else {
            let index = inquiries.firstIndex { inquiry in
                asked.keys.contains { inquiry.question.asked[$0] != nil || inquiry.deferred[$0] != nil }
            }
            if let index {
                for change in changes { inquiries[index].deferred[change.fact] = change }
            }
            return
        }
        lastID += 1
        let question = Question(id: lastID, reason: reason, asked: fresh, step: step)
        let deferred = Dictionary(changes.map { ($0.fact, $0) }, uniquingKeysWith: { _, last in last })
        inquiries.append(Inquiry(question: question, deferred: deferred, withheld: withheld, completes: completion))
        report.questions.append(question)
    }

    /// The question that asks about `fact` and has no answer on it yet.
    func openQuestion(on fact: FactID) -> Int? {
        inquiries.firstIndex { $0.question.asked[fact] != nil && $0.answers[fact] == nil }
    }

    /// Settles the question about a hazard's fact with a change of that fact itself: a clear reading of
    /// the gate, or a tap that starts the hazard (INC-50).
    private mutating func settle(by change: Change, _ report: inout Report) {
        guard let index = openQuestion(on: change.fact) else { return }
        inquiries[index].deferred[change.fact] = change
        let settled = Settled(
            value: change.value, holds: true, confidence: change.confidence, origin: change.origin)
        settle(index, change.fact, settled, &report)
    }

    /// Records a settled answer. Once every fact of the question is settled, confirmed values are
    /// applied as observed, through Algorithm 4 when they change S; rejected ones keep S and hold
    /// the gate's change; the other waiting changes are labelled from the new S (Table 5.7, VERIFY).
    private mutating func settle(_ index: Int, _ fact: FactID, _ settled: Settled, _ report: inout Report) {
        inquiries[index].answers[fact] = settled
        let inquiry = inquiries[index]
        guard inquiry.question.asked.keys.allSatisfy({ inquiry.answers[$0] != nil }) else { return }
        inquiries.remove(at: index)
        // A change in S already is labelled from S as it was before it (INC-50). If it has to wait
        // again, `showHazards` puts it back before anyone reads S.
        for (fact, entry) in inquiry.replaced { state.entries[fact] = entry }

        var deferred = inquiry.deferred
        var batch: [Change] = []
        for fact in inquiry.question.asked.keys.sortedByID() {
            guard let answer = inquiry.answers[fact] else { continue }
            let waited = deferred.removeValue(forKey: fact)
            let agreeing = waited.flatMap { $0.value == answer.value ? $0 : nil }
            if answer.holds, inquiry.withheld[fact] == answer.value {
                // The withheld effect of a step already labelled: written, not labelled again, and
                // the step is done once none of its effects is still withheld (review R3).
                write(
                    fact,
                    State.Entry(
                        value: answer.value, known: .observed, confidence: answer.confidence, sources: answer.sources),
                    &report)
                if let completion = inquiry.completes,
                    !inquiries.contains(where: { $0.completes?.step == completion.step })
                {
                    complete(completion, &report)
                }
                continue
            }
            if inquiry.withheld[fact] != nil, let step = inquiry.completes?.step {
                // The withheld effect did not happen: the step stays undone, and Next asks for it.
                for index in inquiries.indices where inquiries[index].completes?.step == step {
                    inquiries[index].completes = nil
                }
            }
            if answer.holds {
                let sources = Set((agreeing?.sources ?? []) + answer.sources).sorted()
                let change = Change(
                    fact: fact, value: answer.value, confidence: answer.confidence, sources: sources,
                    origin: answer.origin, vlmConfirmed: answer.origin == .vlm)
                if state[fact]?.value == answer.value {
                    write(fact, observed(change), &report)
                } else {
                    batch.append(change)
                }
            } else if let agreeing, agreeing.origin == .gate {
                held[fact] = agreeing.value
            }
        }
        // An answer cannot say when a part inside changed: before the battery went in, or after, over a
        // live one. The warning wins, and the exception is withdrawn (5.9.1; INC-50, review R1 on #143).
        let undated = inquiry.replaced.isEmpty ? [] : batch.map(\.fact).filter { inquiry.replaced[$0] == nil }
        batch += deferred.keys.sortedByID().compactMap { deferred[$0] }
        classify(batch, answered: Set(inquiry.question.asked.keys), &report)
        withdrawExceptions(ifInside: inquiry.touchedInside + undated)
    }

    /// Writes to S every waiting change that starts a hazard, so that its W5 shows now (5.9.1, invariant
    /// 6; INC-50). The change goes on waiting for its label, and its fact for the answer. One that
    /// would also end another hazard waits for the VLM as ever (invariant 5).
    private mutating func showHazards(_ report: inout Report) {
        for change in hazardStarting() where hazardEnding([change.fact: change]).isEmpty {
            guard state[change.fact]?.value != change.value,
                let index = inquiries.firstIndex(where: { $0.deferred[change.fact] != nil })
            else { continue }
            inquiries[index].replaced[change.fact] = state[change.fact]
            write(change.fact, observed(change), &report)
        }
    }

    // MARK: - Warnings

    /// Raises a W6 for an outcome, unless the same warning stands, or was dismissed and its
    /// contact has not ended (5.6.5).
    private mutating func raise(_ label: Label, _ mistake: MistakeKind, _ outcome: Outcome, _ report: inout Report) {
        func same(_ warning: Warning) -> Bool {
            warning.label == label && warning.step == outcome.step && warning.candidates == outcome.candidates
                && warning.contact?.track == outcome.contact?.track
        }
        if outcome.contact != nil, dismissals.contains(where: { same($0.warning) }) { return }
        if warnings.contains(where: same) { return }
        lastID += 1
        let warning = Warning(
            id: lastID, label: label, mistake: mistake, step: outcome.step, candidates: outcome.candidates,
            unmet: outcome.unmet, missing: outcome.missing, contact: outcome.contact)
        warnings.append(warning)
        report.raised.append(warning)
    }

    // MARK: - Keeping the record consistent (5.6.4)

    /// After every input: the hazards that waiting changes start, the pending list and `pending
    /// fixes`, the recovery path and the warnings.
    private mutating func finish(_ report: Report, doneBefore: [StepID: Label], started: Set<StepID> = []) -> Report {
        var report = report
        showHazards(&report)
        pending.removeAll { entry in
            switch entry {
            case .skipped(let id): done[id] != nil
            case .fix(let condition): state.holds(condition)
            }
        }
        let fixes: FactValue = pending.isEmpty ? .noFixes : .outstanding
        for fact in graph.facts where fact.kind == .pendingFixes && state[fact.id]?.value != fixes {
            write(fact.id, State.Entry(value: fixes, known: .observed, confidence: 1, sources: []), &report)
        }
        if let recovery, recovery.path.isEmpty || state.holds(recovery.restores) {
            self.recovery = nil
        }

        let newlyDone = Set(done.keys.filter { doneBefore[$0] == nil })
        let raised = Set(report.raised.map(\.id))
        let ended = warnings.filter { warning in
            guard !raised.contains(warning.id) else { return false }
            switch warning.label {
            case .outOfOrderAttempt:
                // The attempt has happened since, or what it broke now holds.
                return warning.stepDoneSince
                    || (state.holds(warning.unmet) && warning.missing.allSatisfy { done[$0] != nil })
            case .wrongExecution:
                return !Set(warning.candidates).isDisjoint(with: newlyDone.union(started))
            default:
                // The user has moved on to another step, or undone this one.
                return !newlyDone.subtracting(warning.step.map { [$0] } ?? []).isEmpty
                    || warning.step.map { done[$0] == nil } ?? false
            }
        }
        if !ended.isEmpty {
            let ids = Set(ended.map(\.id))
            warnings.removeAll { ids.contains($0.id) }
            report.cleared += ended
        }
        report.written = Set(report.written).sortedByID()
        return report
    }

    // MARK: - Writing S

    private mutating func write(_ fact: FactID, _ entry: State.Entry, _ report: inout Report) {
        state.entries[fact] = entry
        report.written.append(fact)
    }

    private func observed(_ change: Change) -> State.Entry {
        State.Entry(value: change.value, known: .observed, confidence: change.confidence, sources: change.sources)
    }

    private func tapped(_ fact: FactID, _ value: FactValue) -> Change {
        Change(fact: fact, value: value, confidence: 1, sources: ["tap"], origin: .tap, vlmConfirmed: false)
    }

    // MARK: - Checking input against the graph

    private func fact(_ name: String) throws -> FactID {
        let id = FactID(name)
        guard facts[id] != nil else { throw InputError.unknownFact(name) }
        return id
    }

    private func check(_ fact: FactID, _ value: FactValue) throws {
        guard let kind = facts[fact]?.kind else { throw InputError.unknownFact(fact.rawValue) }
        guard kind.allows(value) else { throw InputError.unknownValue(fact: fact.rawValue, value: value.rawValue) }
    }

    private func check(_ condition: Condition) throws {
        for fact in condition.keys.sortedByID() {
            for value in condition[fact] ?? [] { try check(fact, value) }
        }
    }

    /// A gate update as a change: its fact and value must be the graph's, its confidence a score,
    /// and it may not loosen a screw (invariant 15).
    private func change(_ update: Gate.FactUpdate) throws -> Change {
        let id = try fact(update.fact)
        guard let value = FactValue(rawValue: update.value), facts[id]?.kind.allows(value) == true else {
            throw InputError.unknownValue(fact: update.fact, value: update.value)
        }
        guard update.confidence >= 0, update.confidence <= 1 else { throw InputError.notAScore(update.confidence) }
        guard value != .loosened else { throw InputError.loosenedOnlyByTap }
        return Change(
            fact: id, value: value, confidence: update.confidence, sources: update.sources, origin: .gate,
            vlmConfirmed: false)
    }
}
