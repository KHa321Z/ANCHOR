import Foundation

/// The recovery planner (report 5.7): for each mistake the sequencer finds, the fix report
/// Table 5.8 names, planned from where the device actually is.
///
/// It reads the sequencer's record and writes nothing (invariant 1). What it returns is applied
/// by the sequencer's own inputs: a path through `follow(_:)`, a fix that can wait through
/// `deferFix(restoring:)`. Questions for the VLM are returned, never sent: the call, its
/// cooldown and its rate limit are the timers' (CORE-07), and the VLM is mocked in tests.
///
/// Table 5.8, row by row:
/// - transposition caught as it starts (OUT OF ORDER ATTEMPT): a path found by Algorithm 5 to a
///   state where U holds, or a question to the VLM when there is none within L steps;
/// - transposition already done (OUT OF ORDER): the parts the step acted on, to check for damage;
/// - deletion (OUT OF ORDER ATTEMPT on refitting the cover): a path that does the missing steps
///   and the pending entries, in plan order, before the cover goes back (5.7.2);
/// - insertion and substitution (OFF GRAPH): a question for the VLM, whose typed fix is checked
///   against the graph (5.8.4) and becomes a pending entry or a fix shown now;
/// - wrong execution (WRONG EXECUTION): the tool the step at the region needs.
///
/// The same inputs always give the same outputs: steps are tried in plan order, and every set
/// or dictionary is walked in a fixed order. Readings the report leaves open are INC-38.
public struct RecoveryPlanner: Sendable {
    public let settings: Settings

    public init(settings: Settings) {
        self.settings = settings
    }

    // MARK: - Mistakes the sequencer warns about

    /// The fix for a corrective warning (W6) the sequencer raised: OUT OF ORDER ATTEMPT, OUT OF
    /// ORDER or WRONG EXECUTION. Nil for a warning that names no step to fix.
    public func fix(for warning: Sequencer.Warning, in sequencer: Sequencer) -> Fix? {
        switch (warning.label, warning.mistake) {
        case (.wrongExecution, _):
            return rightTool(warning.candidates, sequencer)
        case (_, .deletion):
            // At the refit, a step still undone or a fix still pending: do it before closing.
            return deletionFix(warning, sequencer)
        case (.outOfOrderAttempt, _):
            return fix(restoring: warning.unmet, in: sequencer)
        case (.outOfOrder, _):
            guard let step = warning.step.flatMap(sequencer.step) else { return nil }
            return .checkDamage(actedOn(step))
        default:
            return nil
        }
    }

    /// A path back to a state where `unmet` holds (U), for a transposition caught as it starts:
    /// Algorithm 5 from S. When there is none within L steps, the question for the VLM.
    public func fix(restoring unmet: Condition, in sequencer: Sequencer) -> Fix {
        let simulation = Simulation(sequencer)
        guard
            let path = simulation.path(
                from: simulation.start, limit: settings.lengthLimit, until: { $0.holds(unmet) })
        else {
            return .ask(noPathQuestion(unmet, sequencer))
        }
        return .path(Sequencer.Recovery(path: path.compactMap(\.id), restores: unmet))
    }

    /// A transposition already done: the parts the step acted on, its target first, then any
    /// other fact its effects name (report 5.7.2, "such as the cover's clips"). Guidance then
    /// continues from the current state, which the sequencer has already brought up to date.
    private func actedOn(_ step: Step) -> [FactID] {
        [step.target] + step.eff.keys.filter { $0 != step.target }.sortedByID()
    }

    /// A wrong tool: the tool of the step at the region the user meant to start. That is the
    /// first step there that could start now, else the first in Next, else the first in the plan
    /// order (INC-38). Nil as the tool means the hand.
    private func rightTool(_ candidates: [StepID], _ sequencer: Sequencer) -> Fix? {
        let steps = candidates.compactMap(sequencer.step)
        let next = Set(sequencer.next)
        let chosen =
            steps.first { sequencer.unmet($0).isEmpty && sequencer.refitMissing($0).isEmpty }
            ?? steps.first { next.contains($0.id) } ?? steps.first
        return chosen.map { .rightTool(step: $0.id, tool: $0.tool) }
    }

    // MARK: - Deletion and the pending list (5.7.2)

    /// One thing a deletion's path must reach: a step to do, or a fix to restore.
    enum Entry: Equatable {
        case step(Step)
        case fix(Condition)
    }

    /// A deletion: the missing steps and the pending entries are taken in plan order, and each
    /// is reached from the state the one before it leaves (report 5.7.2). A step is reached by
    /// Algorithm 5 to its preconditions and then done, so the fix is "do the missing step"
    /// (Table 5.8); a fix entry by Algorithm 5 to the facts it restores. Each part is at most L
    /// steps long. Under `Disturbed.restored`, the path ends by putting back what it changed on
    /// the way, and any entry a later one undid; under `leftAsIs` it ends at the last entry.
    /// `earlier` is what a path planned before set out to restore, when this one replaces it.
    private func deletionFix(
        _ warning: Sequencer.Warning, _ sequencer: Sequencer, keeping earlier: Condition = [:]
    ) -> Fix {
        let simulation = Simulation(sequencer)
        let entries = deletionEntries(warning, sequencer)
        var wanted = earlier.merging(warning.unmet) { _, new in new }
        for entry in entries {
            switch entry {
            case .step(let step): wanted.merge(step.eff.mapValues { [$0] }) { _, new in new }
            case .fix(let condition): wanted.merge(condition) { _, new in new }
            }
        }
        let limit = settings.lengthLimit
        var node = simulation.start
        var path: [Move] = []
        func reach(_ goal: (Simulation.Node) -> Bool) -> Bool {
            guard let found = simulation.path(from: node, limit: limit, until: goal),
                let end = simulation.walking(found, from: node)
            else { return false }
            path += found
            node = end
            return true
        }
        for entry in entries {
            switch entry {
            case .step(let step):
                let move = Move(step)
                guard !node.done.contains(step.id) else { continue }
                guard reach({ simulation.allows(move, in: $0) }) else { return .ask(noPathQuestion(wanted, sequencer)) }
                path.append(move)
                node = simulation.applying(move, to: node)
            case .fix(let condition):
                guard reach({ $0.holds(condition) }) else { return .ask(noPathQuestion(wanted, sequencer)) }
            }
        }
        if settings.disturbed == .restored {
            // Put back what the path changed on the way, and any entry a later one undid.
            for (fact, value) in simulation.start.values where wanted[fact] == nil && node.values[fact] != value {
                wanted[fact] = [value]
            }
            if !node.holds(wanted) {
                guard reach({ $0.holds(wanted) }) else { return .ask(noPathQuestion(wanted, sequencer)) }
            }
        }
        return .path(Sequencer.Recovery(path: path.compactMap(\.id), restores: wanted))
    }

    /// The missing steps of the refit rule and the pending entries, in plan order: a step at its
    /// place in π; a fix at the place of the first step whose effect restores one of its facts,
    /// after that step; a fix no step restores last, in the order of the pending list (INC-38).
    /// The refit itself is not an entry: the path leads up to it.
    func deletionEntries(_ warning: Sequencer.Warning, _ sequencer: Sequencer) -> [Entry] {
        var stepIDs = warning.missing
        var fixes: [Condition] = []
        for entry in sequencer.pending {
            switch entry {
            case .skipped(let id): if !stepIDs.contains(id) { stepIDs.append(id) }
            case .fix(let condition): fixes.append(condition)
            }
        }
        let steps = sequencer.inPlanOrder(stepIDs.compactMap(sequencer.step).filter { $0.type != .refitCover })
        let ordered = sequencer.inPlanOrder(sequencer.graph.steps)
        func place(_ condition: Condition) -> (Int, Int)? {
            ordered.first { step in
                step.eff.contains { fact, value in condition[fact]?.contains(value) ?? false }
            }.map(sequencer.planOrder)
        }
        var placed: [(place: (Int, Int), entry: Entry)] = steps.map { (sequencer.planOrder($0), .step($0)) }
        var unplaced: [Entry] = []
        for condition in fixes {
            if let at = place(condition) {
                placed.append((at, .fix(condition)))
            } else {
                unplaced.append(.fix(condition))
            }
        }
        // A stable sort: a fix placed at a step's place comes after that step.
        let sorted = placed.enumerated().sorted { first, second in
            let (a, b) = (first.element.place, second.element.place)
            return a != b ? a < b : first.offset < second.offset
        }
        return sorted.map { $0.element.entry } + unplaced
    }

    // MARK: - Changes no step explains (5.7.2)

    /// The question for an OFF GRAPH outcome: what kind of mistake the change is, insertion or
    /// substitution, and how to fix it. The VLM is told the changes, the steps the user should
    /// be doing and whether their targets are untouched (5.7.2). Nil for any other outcome.
    public func fix(for outcome: Sequencer.Outcome, in sequencer: Sequencer) -> Fix? {
        guard outcome.label == .offGraph, !outcome.facts.isEmpty else { return nil }
        var changed: Assignment = [:]
        for fact in outcome.facts { changed[fact] = sequencer.state[fact]?.value }
        let expected = expectedSteps(sequencer)
        return .ask(
            Question(
                reason: .offGraph, attempt: 1, changed: changed, restores: [:], expected: expected,
                context: context(Set(outcome.facts), expected, sequencer), kinds: offGraphKinds,
                steps: sequencer.inPlanOrder(sequencer.graph.steps).map(\.id)))
    }

    /// The kinds an OFF GRAPH answer may give: those the VLM types (`VLM.Reply.offGraphMistakes`,
    /// Table 5.8), in the vocabulary's order.
    private var offGraphKinds: [Sequencer.MistakeKind] {
        Sequencer.MistakeKind.allCases.filter(VLM.Reply.offGraphMistakes.contains)
    }

    /// The question when Algorithm 5 finds no path within L steps (Table 5.9).
    func noPathQuestion(_ restores: Condition, _ sequencer: Sequencer) -> Question {
        let expected = expectedSteps(sequencer)
        return Question(
            reason: .noRecoveryPath, attempt: 1, changed: [:], restores: restores, expected: expected,
            context: context(Set(restores.keys), expected, sequencer), kinds: [],
            steps: sequencer.inPlanOrder(sequencer.graph.steps).map(\.id))
    }

    private func expectedSteps(_ sequencer: Sequencer) -> [Question.Expected] {
        sequencer.next.compactMap(sequencer.step).map { step in
            let starts = step.pre[step.target] ?? step.type.change.from
            let untouched = sequencer.state[step.target].map { starts.contains($0.value) } ?? false
            return Question.Expected(step: step.id, targetUntouched: untouched)
        }
    }

    /// The relevant facts in S (5.8.3): those asked about, and those the expected steps act on
    /// or need.
    private func context(_ facts: Set<FactID>, _ expected: [Question.Expected], _ sequencer: Sequencer) -> Assignment {
        var relevant = facts
        for step in expected.compactMap({ sequencer.step($0.step) }) {
            relevant.insert(step.target)
            relevant.formUnion(step.pre.keys)
        }
        var values: Assignment = [:]
        for fact in relevant { values[fact] = sequencer.state[fact]?.value }
        return values
    }

    // MARK: - Keeping the path valid (5.7.2)

    /// Checks the path being followed after an input (5.7.2): if the next step's preconditions no
    /// longer hold, or the user did something other than the path's next step, it is planned
    /// again from the new state, in the way it was planned first. `warning` is the warning whose
    /// fix the path is, or nil for a path from elsewhere, such as the VLM's (5.8.4). A deletion's
    /// path is planned again as a deletion's: entry by entry, each part at most L steps, still
    /// putting back what the path set out to (review R1 on #130). Any other path is searched
    /// again to the facts it restores. Nil when there is no path or it stands.
    public func revise(_ sequencer: Sequencer, after report: Sequencer.Report, startedBy warning: Sequencer.Warning?)
        -> Fix?
    {
        guard let current = sequencer.recovery, let first = current.path.first, let next = sequencer.step(first)
        else { return nil }
        let elsewhere = report.outcomes.contains { outcome in
            switch outcome.label {
            case .expected?, .skipped?, .undone?, .outOfOrder?, .offGraph?: true
            default: false
            }
        }
        let blocked = !sequencer.unmet(next).isEmpty || !sequencer.refitMissing(next).isEmpty
        guard elsewhere || blocked else { return nil }
        if let warning, warning.mistake == .deletion {
            return deletionFix(warning, sequencer, keeping: current.restores)
        }
        return fix(restoring: current.restores, in: sequencer)
    }
}
