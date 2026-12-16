import Foundation

// The structure code adds to every graph (report 5.3.2, invariant 3), checked so that no
// graph guides without it, whoever wrote it: the battery hazard rule and its reassembly
// exception, the battery connector unplugged on every step inside the device, pending fixes
// and its precondition on refitting the cover (kind `safety`); reversal steps, the
// reassembly phase in reverse order, phases in plan order and default widgets (kind
// `structure`). `contracts/validate.py` checks the first three as its `#check` rules.

extension GraphValidator {
    static func structureErrors(_ graph: ProcedureGraph) -> [GraphValidationError] {
        var check = StructureCheck(index: GraphIndex(graph))
        check.battery()
        check.pendingFixes()
        check.reversals()
        check.phases()
        check.reassembly()
        return check.list.errors
    }
}

private struct StructureCheck {
    let index: GraphIndex
    var list = ErrorList()
    var graph: ProcedureGraph { index.graph }

    /// One battery connector, marked by `hazard_role` (INC-04); its hazard rule for each
    /// cover, with its warning and its reassembly exception; its precondition on every step
    /// inside.
    mutating func battery() {
        let marked = graph.facts.filter { $0.hazardRole == .batteryConnector }
        guard marked.count == 1, let battery = marked.first?.id else {
            list.add(
                .safety, "/facts", "a graph has one battery connector, marked by hazard_role; found \(marked.count)")
            return
        }
        let plug = StandardStructure.plugStep(graph, battery)
        for when in StandardStructure.batteryConditions(graph, battery) {
            let rules = graph.hazardRules.enumerated().filter {
                $0.element.source == .system && $0.element.part == battery && $0.element.when == when
            }
            if rules.isEmpty {
                let condition = when.byFact.map { "\($0.key) \(words($0.value))" }.joined(separator: " and ")
                list.add(.safety, "/hazard_rules", "the system's hazard rule \(condition), on \(battery), is missing")
            }
            for (position, rule) in rules where rule.reassemblyException != plug {
                list.add(
                    .safety, jsonPointer("hazard_rules", position, "reassembly_exception"),
                    "the exception is the reassembly step that plugs the battery back in: \(plug?.rawValue ?? "none")")
            }
            for (position, rule) in rules where rule.text != StandardStructure.batteryWarning {
                list.add(
                    .safety, jsonPointer("hazard_rules", position, "text"),
                    "the system's battery rule shows its own warning: \"\(StandardStructure.batteryWarning)\"")
            }
        }
        for (position, step) in graph.steps.enumerated()
        where StandardStructure.needsBatteryUnplugged(step, index, battery) {
            if step.pre[battery] != [.unplugged] {
                list.add(
                    .safety, jsonPointer("steps", position, "pre"),
                    "a step on a part inside the device needs \(battery): unplugged (report 5.3.2)")
            }
        }
    }

    /// One pending fixes fact, starting none, and refitting the cover needs it none
    /// (report 5.2.3, 5.3.2).
    mutating func pendingFixes() {
        let pending = graph.facts.enumerated().filter { $0.element.kind == .pendingFixes }
        guard pending.count == 1, let (position, fact) = pending.first else {
            list.add(.safety, "/facts", "a graph has one pending fixes fact; found \(pending.count)")
            return
        }
        if fact.initial != .noFixes {
            list.add(.safety, jsonPointer("facts", position, "initial"), "pending fixes starts none")
        }
        for (position, step) in graph.steps.enumerated() where step.type == .refitCover {
            if step.pre[fact.id] != [.noFixes] {
                list.add(
                    .safety, jsonPointer("steps", position, "pre"), "refitting the cover needs \(fact.id): none")
            }
        }
    }

    /// A step's reversal is of its type's reversal type, on the same target (Table 5.4).
    mutating func reversals() {
        for (position, step) in graph.steps.enumerated() {
            guard let expected = step.type.reversal, let id = step.reversal, let other = index.step(id) else {
                continue
            }
            if other.type != expected || other.target != step.target {
                list.add(
                    .structure, jsonPointer("steps", position, "reversal"),
                    "a \(step.type.rawValue) step on \(step.target) is undone by a \(expected.rawValue) step on it; "
                        + "\(id) is a \(other.type.rawValue) step on \(other.target)")
            }
        }
    }

    /// Reversal types make up the reassembly phase and nothing else (Table 5.4, report
    /// 5.2.3); a group has one phase; the plan runs access, swap, reassembly; each step
    /// shows its type's default widgets.
    mutating func phases() {
        let steps = graph.steps
        for (position, step) in steps.enumerated() {
            if step.type.isReversalType != (step.phase == .reassembly) {
                let rule =
                    step.type.isReversalType
                    ? "a \(step.type.rawValue) step is a reversal step, so it is in reassembly"
                    : "only reversal steps are in reassembly; \(step.type.rawValue) is not one"
                list.add(.structure, jsonPointer("steps", position, "phase"), rule)
            }
            if Set(step.widgets) != Set(step.type.defaultWidgets) {
                let widgets = step.type.defaultWidgets.map(\.rawValue).joined(separator: ", ")
                list.add(
                    .structure, jsonPointer("steps", position, "widgets"),
                    "a \(step.type.rawValue) step shows \(widgets), added by the system (Table 5.4)")
            }
        }
        let order: [Phase] = [.access, .swap, .reassembly]
        var latest = 0
        for (position, (group, members)) in index.planGroups.enumerated() {
            guard let first = members.first else { continue }
            for member in members where steps[member].phase != steps[first].phase {
                list.add(.structure, jsonPointer("steps", member, "phase"), "the steps of group \(group) share a phase")
            }
            let rank = order.firstIndex(of: steps[first].phase) ?? 0
            if rank < latest {
                list.add(
                    .structure, jsonPointer("plan", position),
                    "group \(group) is \(steps[first].phase.rawValue), after \(order[latest].rawValue)")
            }
            latest = max(latest, rank)
        }
    }

    /// The reassembly phase is the reversal steps in reverse order (report 5.2.3, 5.3.2):
    /// every access or swap step whose effect still holds when the swap ends is undone
    /// there, each reassembly step undoes an access or swap step, and a step undone later
    /// in reassembly was done earlier.
    mutating func reassembly() {
        let steps = graph.steps
        var state = index.initialState
        for (_, members) in index.planGroups {
            for position in members where steps[position].phase != .reassembly {
                for (fact, value) in steps[position].eff where index.usable(fact, [value]) { state[fact] = value }
            }
        }
        for (position, step) in steps.enumerated() where step.phase != .reassembly {
            guard let id = step.reversal, let reversal = index.step(id),
                StandardStructure.isStillInPlace(step, state, index.initialState)
            else { continue }
            if reversal.phase != .reassembly {
                list.add(
                    .structure, jsonPointer("steps", position, "reversal"),
                    "\(step.id) is still in effect when the swap ends, so its reversal \(id) is in reassembly")
            }
        }
        var rank: [Int: Int] = [:]
        for (position, (group, _)) in index.planGroups.enumerated() { rank[group] = position }
        var undoes: [(reassembly: Int, forward: Int)] = []
        for (position, step) in steps.enumerated() where step.phase == .reassembly {
            guard let id = step.reversal, let forward = index.stepIndex[id] else { continue }
            if steps[forward].phase == .reassembly {
                list.add(
                    .structure, jsonPointer("steps", position, "reversal"),
                    "a reassembly step undoes an access or swap step; \(id) is in reassembly")
            } else {
                undoes.append((position, forward))
            }
        }
        for first in undoes {
            for second in undoes {
                guard let doneFirst = rank[steps[first.forward].group],
                    let doneSecond = rank[steps[second.forward].group],
                    let undoneFirst = rank[steps[first.reassembly].group],
                    let undoneSecond = rank[steps[second.reassembly].group],
                    doneFirst < doneSecond, undoneFirst < undoneSecond
                else { continue }
                list.add(
                    .structure, jsonPointer("steps", first.reassembly, "group"),
                    "reassembly runs in reverse order: \(steps[first.reassembly].id) undoes "
                        + "\(steps[first.forward].id), done before \(steps[second.forward].id), so it comes after "
                        + "\(steps[second.reassembly].id)")
            }
        }
    }
}
