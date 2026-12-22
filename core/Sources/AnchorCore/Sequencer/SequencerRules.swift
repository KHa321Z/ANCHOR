import Foundation

// The decisions of Algorithms 3 and 4 (report 5.6.2, 5.6.3) and the views of the record. All of
// it reads the record and writes nothing: Sequencer.swift applies each decision (invariant 1).

extension Sequencer {
    // MARK: - Views

    /// The questions waiting for an answer.
    public var questions: [Question] { inquiries.map(\.question) }

    /// The facts waiting for an answer: asked about, or changed and held back until the answer.
    /// The gate leaves them alone (5.5.2).
    public var waitingFacts: Set<FactID> {
        Set(inquiries.flatMap { Array($0.question.asked.keys) + Array($0.deferred.keys) })
    }

    /// S as the gate reads it (Algorithm 2's input).
    public var gateState: [Gate.FactID: Gate.Recorded] {
        Dictionary(
            uniqueKeysWithValues: state.entries.map {
                ($0.key.rawValue, Gate.Recorded($0.value.value.rawValue, $0.value.known))
            })
    }

    /// The waiting facts as the gate names them, less those whose reading could still start a hazard:
    /// asked about, and at a safe value of a hazard rule in S. The gate goes on reading these, since
    /// a fact it leaves alone (5.5.2) would keep the W5 back until the answer (5.9.1; INC-50).
    public var gateWaiting: Set<Gate.FactID> {
        Set(
            waitingFacts.filter { fact in
                openQuestion(on: fact) == nil || !couldStartHazard(fact)
            }.map(\.rawValue))
    }

    /// Whether S holds a safe value of `fact` for a hazard rule, so that a change to a dangerous one, or
    /// to `value` if given, could start the hazard, alone or with the rule's other facts (INC-50).
    func couldStartHazard(_ fact: FactID, at value: FactValue? = nil) -> Bool {
        graph.hazardRules.contains { rule in
            guard let dangerous = rule.when[fact], !state.holds([fact: dangerous]) else { return false }
            return value.map { dangerous.contains($0) } ?? true
        }
    }

    /// Next: the undone steps of the earliest group in the plan order that still has one (5.6.1).
    public var next: [StepID] {
        guard let group = currentGroup else { return [] }
        return graph.steps.filter { $0.group == group && done[$0.id] == nil }.map(\.id)
    }

    /// The phase of the steps in Next; once every step is done, the phase of the last group.
    public var phase: Phase {
        let group = currentGroup ?? graph.plan.last
        return graph.steps.first { $0.group == group }?.phase ?? .reassembly
    }

    private var currentGroup: Int? {
        graph.plan.first { group in graph.steps.contains { $0.group == group && done[$0.id] == nil } }
    }

    /// Whether the graph has swap steps and all of them are done, so what is left is to close the device.
    var swapIsOver: Bool {
        let swap = graph.steps.filter { $0.phase == .swap }
        return !swap.isEmpty && swap.allSatisfy { done[$0.id] != nil }
    }

    // MARK: - Graph helpers

    func step(_ id: StepID) -> Step? { stepIndex[id].map { graph.steps[$0] } }

    /// A step's place in the plan order π: its group's place, then the graph's order, which only
    /// breaks ties within a group, where the order is free.
    func planOrder(_ step: Step) -> (Int, Int) {
        (planPosition[step.group] ?? graph.plan.count, stepIndex[step.id] ?? graph.steps.count)
    }

    func inPlanOrder(_ steps: [Step]) -> [Step] { steps.sorted { planOrder($0) < planOrder($1) } }

    /// The steps before `step` in π that are not done: M of Algorithm 4.
    func undoneBefore(_ step: Step) -> [StepID] {
        let position = planOrder(step).0
        return inPlanOrder(graph.steps.filter { planOrder($0).0 < position && done[$0.id] == nil }).map(\.id)
    }

    /// The hard preconditions of `step` that do not hold in S: U.
    func unmet(_ step: Step) -> Condition {
        step.pre.filter { fact, values in !state.holds([fact: values]) }
    }

    /// The refit rule (INC-12, ADR-BOOT-03-refit-rule): refitting the cover needs every step before
    /// it in π done.
    func refitMissing(_ step: Step) -> [StepID] {
        step.type == .refitCover ? undoneBefore(step) : []
    }

    /// The skipped steps that go on the pending list: those of M whose group comes before the plan's
    /// first cover refit, done or not, since a cover opened again is refitted again (review R1 on
    /// #135). The refit waits for `pending fixes: none` (5.2.3), so it cannot wait for itself or for
    /// a step that comes after it (INC-41). Those stay undone, and Next asks for them.
    func waitingBeforeRefit(_ missing: [StepID]) -> [StepID] {
        guard let refit = graph.steps.filter({ $0.type == .refitCover }).map({ planOrder($0).0 }).min()
        else { return missing }
        return missing.filter { id in step(id).map { planOrder($0).0 < refit } ?? false }
    }

    /// The steps after `id` in π that `id` reverses. Once `id` is done, it has taken back what they
    /// did, so their done flags are cleared, in any phase and whatever the label of `id`. Table 5.7
    /// clears one only for UNDONE, and 5.6.3 keeps that to the current phase (INC-41). A step
    /// before it in π keeps its flag: there `id` is the plan's own later step, as `plug_battery` is
    /// after `unplug_battery`, and undoes nothing the plan still needs.
    func laterSteps(reversedBy id: StepID) -> [StepID] {
        guard let reversal = step(id) else { return [] }
        return graph.steps.filter { $0.reversal == id && planOrder($0) > planOrder(reversal) }.map(\.id)
    }

    /// Report 5.7.1: a hard precondition broken is a transposition, except at refitting the cover,
    /// where a step still undone, or a fix still pending, is a deletion.
    func mistake(_ step: Step, unmet: Condition, missing: [StepID]) -> MistakeKind {
        guard step.type == .refitCover else { return .transposition }
        let fixPending = unmet.keys.contains { facts[$0]?.kind == .pendingFixes }
        return !missing.isEmpty || fixPending ? .deletion : .transposition
    }

    /// The facts the camera cannot vouch for now: unseen in the last frame (Unk), less those an
    /// answer has just settled, and every fact waiting for an answer. A change that waits but is in S
    /// already, since it starts a hazard, was seen (INC-50).
    func unknownFacts(answered: Set<FactID> = []) -> Set<FactID> {
        unseen.subtracting(answered).union(waitingFacts).subtracting(inquiries.flatMap(\.replaced.keys))
    }

    // MARK: - Algorithm 3: CheckAttempt

    enum AttemptDecision: Equatable {
        /// Algorithm 3's "none": an allowed start, or a contact no step's cue names.
        case passes(StepID?)
        case wrongExecution(candidates: [StepID])
        case verify(StepID, asked: Condition)
        case outOfOrderAttempt(StepID, unmet: Condition, missing: [StepID], mistake: MistakeKind)
    }

    /// One contact's outcome (report 5.6.2, Algorithm 3).
    func checkAttempt(_ contact: Gate.ContactEvent) -> AttemptDecision {
        let atRegion = inPlanOrder(
            graph.steps.filter { step in step.engagementCue.map { regionName($0.region) == contact.region } ?? false })
        // The wrong-tool check needs a known tool and a step at the region to compare with (INC-35).
        if case .tool(let toolClass) = contact.object, !atRegion.isEmpty,
            !atRegion.contains(where: { uses($0, toolClass) })
        {
            return .wrongExecution(candidates: atRegion.map(\.id))
        }
        let candidates = atRegion.filter { step in
            guard let objects = step.engagementCue?.objects else { return false }
            if case .hand = contact.object { return objects.contains(.hand) }
            return objects.contains(.tool)
        }
        // The attempted step is the first in π not done yet, and the first in π only once all are:
        // a screw's refit is attempted at its slot, not the removal done long ago (INC-45, INC-46).
        guard let first = candidates.first(where: { done[$0.id] == nil }) ?? candidates.first
        else { return .passes(nil) }
        let unknown = unknownFacts()
        if let start = candidates.first(where: { canStart($0, unknown: unknown, strict: true) }) {
            return .passes(start.id)
        }
        if let start = candidates.first(where: { canStart($0, unknown: unknown, strict: false) }) {
            return .verify(start.id, asked: start.pre.filter { doubtful($0.key, of: start, unknown: unknown) })
        }
        let unmet = unmet(first)
        let missing = refitMissing(first)
        let hidden = unmet.filter { $0.key != first.target && unknown.contains($0.key) }
        if !hidden.isEmpty { return .verify(first.id, asked: hidden) }
        return .outOfOrderAttempt(
            first.id, unmet: unmet, missing: missing, mistake: mistake(first, unmet: unmet, missing: missing))
    }

    /// Every precondition true in S and no step missing before it. Strict: none only inferred, and
    /// none unseen unless it is a fact of the step's own target, which the contact is expected to
    /// hide (5.6.2).
    private func canStart(_ step: Step, unknown: Set<FactID>, strict: Bool) -> Bool {
        guard unmet(step).isEmpty, refitMissing(step).isEmpty else { return false }
        return !strict || !step.pre.keys.contains { doubtful($0, of: step, unknown: unknown) }
    }

    private func doubtful(_ fact: FactID, of step: Step, unknown: Set<FactID>) -> Bool {
        state[fact]?.known == .inferred || (fact != step.target && unknown.contains(fact))
    }

    /// A step uses a tool class when its tool maps to that class in the asset manifest (C8). The
    /// initializer refuses a graph with a tool the manifest does not map.
    private func uses(_ step: Step, _ toolClass: String) -> Bool {
        guard let tool = step.tool else { return false }
        return toolClasses[tool] == toolClass
    }

    private func regionName(_ region: TargetRegion) -> String {
        switch region {
        case .slot(let fact): "slot:\(fact.rawValue)"
        case .part(let fact): "part:\(fact.rawValue)"
        case .edge(let edge): "edge:\(edge.rawValue)"
        }
    }

    // MARK: - Algorithm 4: ClassifyTransition

    enum LabelDecision: Equatable {
        case verify(asked: Condition)
        case outOfOrder(unmet: Condition, missing: [StepID], mistake: MistakeKind)
        case recoveryStep, expected
        case undone(reversed: StepID)
        case skipped(missing: [StepID])
    }

    enum TransitionDecision: Equatable {
        /// No step explains the remaining changes.
        case offGraph
        /// Two steps explain the same facts equally well.
        case tie(facts: [FactID])
        case label(StepID, explains: [FactID], LabelDecision)
    }

    /// One turn of Algorithm 4's loop over the changes still to label.
    func nextTransition(_ delta: [FactID: Change], answered: Set<FactID>) -> TransitionDecision {
        var explaining: [(step: Step, match: Double, explains: Set<FactID>)] = []
        for step in graph.steps where !step.eff.isEmpty {
            var found = Set<FactID>()
            var contradicted = false
            for (fact, value) in step.eff {
                guard let change = delta[fact] else { continue }
                if change.value == value { found.insert(fact) } else { contradicted = true }
            }
            guard !contradicted, !found.isEmpty else { continue }
            let match = Double(found.count) / Double(step.eff.count)
            if match >= settings.theta { explaining.append((step, match, found)) }
        }
        explaining.sort { $0.match != $1.match ? $0.match > $1.match : planOrder($0.step) < planOrder($1.step) }
        guard let best = explaining.first else { return .offGraph }
        let rivals = explaining.dropFirst().filter {
            $0.match == best.match && !$0.explains.isDisjoint(with: best.explains)
        }
        let tied = rivals.reduce(best.explains) { $0.union($1.explains) }
        // Once an answer has settled the tied facts, the tie is broken by the plan order (INC-35).
        // A tie over a change that starts a hazard is broken at once: its question is only whether the
        // camera is right, and a warning does not wait for that (5.9.1; INC-50).
        if !rivals.isEmpty, !tied.isSubset(of: answered),
            tied.isDisjoint(with: hazardStarting(delta).map(\.fact))
        {
            return .tie(facts: tied.sortedByID())
        }
        return .label(best.step.id, explains: best.explains.sortedByID(), label(best.step, answered: answered))
    }

    /// Algorithm 4's Label(a). The order of the tests matters (5.6.3).
    func label(_ step: Step, answered: Set<FactID>) -> LabelDecision {
        let unknown = unknownFacts(answered: answered)
        let unmet = unmet(step)
        let missing = refitMissing(step)
        if !unmet.isEmpty || !missing.isEmpty {
            let hidden = unmet.filter { unknown.contains($0.key) }
            if !hidden.isEmpty { return .verify(asked: hidden) }
            return .outOfOrder(unmet: unmet, missing: missing, mistake: mistake(step, unmet: unmet, missing: missing))
        }
        if recovery?.path.first == step.id { return .recoveryStep }
        if next.contains(step.id) { return .expected }
        let current = phase
        let reversed = graph.steps.first(where: {
            $0.reversal == step.id && done[$0.id] != nil && $0.phase == current
        })
        // Once the swap is over, a reassembly step closes the device and undoes nothing, even if a
        // skipped access step keeps the current phase back (5.2.3; INC-44, INC-46).
        if let reversed, step.phase != .reassembly || !swapIsOver { return .undone(reversed: reversed.id) }
        let skipped = undoneBefore(step)
        var unseenEffects: Condition = [:]
        for id in skipped {
            for (fact, value) in self.step(id)?.eff ?? [:] where unknown.contains(fact) {
                unseenEffects[fact, default: []].append(value)
            }
        }
        return unseenEffects.isEmpty ? .skipped(missing: skipped) : .verify(asked: unseenEffects)
    }

    // MARK: - Hazards (5.9.1)

    /// The changes, among `delta` and those waiting for an answer, that make a hazard rule hold that
    /// does not hold in S. A warning starts without waiting (5.9.1, invariant 6), so none of them may
    /// be held back by a question (INC-50).
    func hazardStarting(_ delta: [FactID: Change] = [:]) -> [Change] {
        let changes = inquiries.reduce(delta) { $0.merging($1.deferred) { new, _ in new } }
        return graph.hazardRules.flatMap { rule -> [Change] in
            let safe = rule.when.filter { !state.holds([$0.key: $0.value]) }
            let starting = safe.compactMap { fact, dangerous in
                changes[fact].flatMap { dangerous.contains($0.value) ? $0 : nil }
            }
            return starting.count == safe.count ? starting : []
        }
    }

    /// The changes not confirmed by the VLM that would end a hazard rule, or stop it from starting,
    /// which therefore wait for it (5.8.1, 5.9.1; invariants 5 and 16).
    ///
    /// A change that moves a rule's own part (`battery_connector`) out of the rule's values always
    /// waits, whether or not the rule holds now: otherwise a tap while the cover is still on would
    /// keep the hazard from ever starting (review R1). A change to another fact of the rule waits
    /// when the rule holds without it and not with it, or holds without all the unconfirmed changes
    /// to its facts together.
    func hazardEnding(_ delta: [FactID: Change]) -> [FactID] {
        var after: [FactID: FactValue] = state.entries.mapValues(\.value)
        for (fact, change) in delta { after[fact] = change.value }
        func holds(_ condition: Condition, _ values: [FactID: FactValue]) -> Bool {
            condition.allSatisfy { fact, allowed in values[fact].map { allowed.contains($0) } ?? false }
        }
        func reverted(_ facts: [FactID]) -> [FactID: FactValue] {
            var values = after
            for fact in facts { values[fact] = state[fact]?.value }
            return values
        }
        var ending = Set<FactID>()
        for rule in graph.hazardRules {
            if let change = delta[rule.part], !change.vlmConfirmed, let dangerous = rule.when[rule.part],
                !dangerous.contains(change.value)
            {
                ending.insert(rule.part)
            }
        }
        for rule in graph.hazardRules where !excepted(rule) && !holds(rule.when, after) {
            let open = rule.when.keys.filter { delta[$0].map { !$0.vlmConfirmed } ?? false }
            if holds(rule.when, reverted(open)) {
                ending.formUnion(open)
                continue
            }
            ending.formUnion(open.filter { holds(rule.when, reverted([$0])) })
        }
        return ending.sortedByID()
    }

    /// The reassembly exception (5.9.1): once the rule's reassembly step is done as an expected or
    /// recovery step, with no step inside the device left, no touch inside since, and no contact
    /// inside still live (INC-39; review R3 on #132), the rule no longer stops the device being
    /// closed. The hazard display shows it as a reminder. A reassembly step done as SKIPPED counts
    /// too, unless `withdrawnExceptions` holds the rule because work was left when it was done
    /// (INC-46).
    func excepted(_ rule: HazardRule) -> Bool {
        guard let id = rule.reassemblyException, let label = done[id],
            [.expected, .recoveryStep, .skipped].contains(label)
        else { return false }
        return !withdrawnExceptions.contains(rule.id)
            && !insideStepIsLeft
            && !liveContacts.contains { regionFact($0.region).flatMap { facts[$0]?.inside } == true }
    }

    /// Whether a step inside the device is still to do.
    var insideStepIsLeft: Bool { graph.steps.contains { facts[$0.target]?.inside == true && done[$0.id] == nil } }

    /// The cover's in-between changes (5.2.2): to `released`, or from `released` back to
    /// `attached` outside reassembly. Applied as observed, and labelled nothing.
    func isInBetween(_ change: Change) -> Bool {
        guard facts[change.fact]?.kind == .cover else { return false }
        if change.value == .released { return true }
        return change.value == .attached && state[change.fact]?.value == .released && phase != .reassembly
    }
}
