import Foundation

// Report 5.3.4, Algorithm 1 (ValidateGraph), on a graph that meets C1: vocabulary,
// missing details, references, then the simulation of the plan (order, interference,
// conflict) and the goal. Facts in pre(a) are checked against the state before a's group,
// not against the other steps of the group, which may be done in any order; every ordered
// pair in a group is checked for interference and every pair for conflict.

extension GraphValidator {
    static func planErrors(_ graph: ProcedureGraph) -> [GraphValidationError] {
        var check = PlanCheck(index: GraphIndex(graph))
        check.run()
        return check.list.errors
    }
}

private struct PlanCheck {
    let index: GraphIndex
    var list = ErrorList()
    var graph: ProcedureGraph { index.graph }

    mutating func run() {
        duplicates()
        references()
        vocabulary()
        missingDetails()
        simulate()
    }

    /// An id names one element only.
    mutating func duplicates() {
        func once(_ ids: [String], _ list: String, _ what: String, _ errors: inout ErrorList) {
            var seen: Set<String> = []
            for (position, id) in ids.enumerated() where !seen.insert(id).inserted {
                errors.add(.reference, jsonPointer(list, position, "id"), "\"\(id)\" names two \(what)")
            }
        }
        once(graph.facts.map(\.id.rawValue), "facts", "facts", &list)
        once(graph.fasteners.map(\.id.rawValue), "fasteners", "fastener groups", &list)
        once(graph.steps.map(\.id.rawValue), "steps", "steps", &list)
        once(graph.hazardRules.map(\.id.rawValue), "hazard_rules", "hazard rules", &list)
        once(graph.sources.map(\.id.rawValue), "sources", "resources", &list)
    }

    /// Every fact named in a precondition, effect, hazard rule or engagement cue is in the
    /// graph, and so is every other name: targets, the goal, fastener groups, reversal and
    /// exception steps, groups, layout parts and sources.
    mutating func references() {
        let index = self.index
        let groups = Set(graph.fasteners.map(\.id))
        let resources = Set(graph.sources.map(\.id))
        let planned = Set(graph.plan)
        func fact(_ id: FactID, _ place: String, _ list: inout ErrorList) {
            if index.facts[id] == nil { list.add(.reference, place, "no fact \"\(id)\" in the graph") }
        }
        func step(_ id: StepID?, _ place: String, _ list: inout ErrorList) {
            if let id, index.stepIndex[id] == nil { list.add(.reference, place, "no step \"\(id)\" in the graph") }
        }
        func source(_ source: SourceRef, _ place: String, _ list: inout ErrorList) {
            if case .resource(let id) = source, !resources.contains(id) {
                list.add(.reference, place + "/source", "no resource \"\(id)\" in sources (report 5.3.1)")
            }
        }
        for (id, _) in graph.goal.byFact { fact(id, jsonPointer("goal", id), &list) }
        for (position, item) in graph.facts.enumerated() {
            let place = jsonPointer("facts", position)
            if let group = item.fastener, !groups.contains(group) {
                list.add(.reference, place + "/fastener", "no fastener group \"\(group)\" in the graph")
            }
            source(item.source, place, &list)
        }
        for (position, group) in graph.fasteners.enumerated() {
            source(group.source, jsonPointer("fasteners", position), &list)
        }
        for (position, item) in graph.steps.enumerated() {
            let place = jsonPointer("steps", position)
            fact(item.target, place + "/target", &list)
            for (id, _) in item.pre.byFact { fact(id, place + jsonPointer("pre", id), &list) }
            for (id, _) in item.eff.byFact { fact(id, place + jsonPointer("eff", id), &list) }
            switch item.engagementCue?.region {
            case .slot(let id), .part(let id): fact(id, place + "/engagement_cue/region", &list)
            default: break
            }
            step(item.reversal, place + "/reversal", &list)
            if !planned.contains(item.group) {
                list.add(.reference, place + "/group", "group \(item.group) is not in the plan")
            }
            source(item.source, place, &list)
        }
        for (position, group) in graph.plan.enumerated() where index.members[group] == nil {
            list.add(.reference, jsonPointer("plan", position), "no step is in group \(group)")
        }
        for (position, rule) in graph.hazardRules.enumerated() {
            let place = jsonPointer("hazard_rules", position)
            for (id, _) in rule.when.byFact { fact(id, place + jsonPointer("when", id), &list) }
            fact(rule.part, place + "/part", &list)
            step(rule.reassemblyException, place + "/reassembly_exception", &list)
            source(rule.source, place, &list)
        }
        for (position, entry) in graph.layout.enumerated() {
            let place = jsonPointer("layout", position)
            fact(entry.fact, place + "/fact", &list)
            if let relative = entry.relativeTo { fact(relative, place + "/relative_to", &list) }
            source(entry.source, place, &list)
        }
    }

    /// A value is allowed for its fact's kind (Table 5.3) wherever it is written. Decoding
    /// has already refused terms outside the closed lists and starting values.
    mutating func vocabulary() {
        let index = self.index
        func check(_ fact: FactID, _ values: [FactValue], _ place: String, listed: Bool, _ list: inout ErrorList) {
            guard let kind = index.facts[fact]?.kind else { return }
            for (position, value) in values.enumerated() where !kind.allows(value) {
                let at = listed ? place + jsonPointer(position) : place
                list.add(.vocabulary, at, "a \(kind.rawValue) fact cannot be \(value.rawValue) (Table 5.3)")
            }
        }
        for (fact, values) in graph.goal.byFact {
            check(fact, values, jsonPointer("goal", fact), listed: true, &list)
        }
        for (position, step) in graph.steps.enumerated() {
            for (fact, values) in step.pre.byFact {
                check(fact, values, jsonPointer("steps", position, "pre", fact), listed: true, &list)
            }
            for (fact, value) in step.eff.byFact {
                check(fact, [value], jsonPointer("steps", position, "eff", fact), listed: false, &list)
            }
        }
        for (position, rule) in graph.hazardRules.enumerated() {
            for (fact, values) in rule.when.byFact {
                check(fact, values, jsonPointer("hazard_rules", position, "when", fact), listed: true, &list)
            }
        }
    }

    /// A step carries what its action type needs (report 5.2.2, Table 5.4): a target of the
    /// type's kind; the type's starting values as its precondition on the target; the type's
    /// change as its effect, and nothing else but the raised component of a released clip;
    /// and its tool, when a tool starts it.
    mutating func missingDetails() {
        for (position, step) in graph.steps.enumerated() {
            let place = jsonPointer("steps", position)
            let type = step.type.rawValue
            if case .tool(let kind) = step.type.startedBy, step.tool == nil {
                list.add(.missingDetail, place + "/tool", "a \(type) step is started by a \(kind.words); name it")
            }
            guard let target = index.facts[step.target] else { continue }
            let change = step.type.change
            guard target.kind == change.kind else {
                let actual = target.kind.rawValue
                list.add(
                    .missingDetail, place + "/target", "a \(type) step acts on a \(change.kind) fact, not a \(actual)")
                continue
            }
            if let pre = step.pre[step.target] {
                if index.usable(step.target, pre), !pre.allSatisfy(change.from.contains) {
                    list.add(
                        .missingDetail, place + jsonPointer("pre", step.target),
                        "\(step.target) must hold a value a \(type) step starts from: \(words(change.from))")
                }
            } else {
                list.add(.missingDetail, place + "/pre", "a \(type) step needs \(step.target) \(words(change.from))")
            }
            if let value = step.eff[step.target] {
                if index.usable(step.target, [value]), value != change.to {
                    list.add(
                        .missingDetail, place + jsonPointer("eff", step.target), "a \(type) step ends \(change.to)")
                }
            } else {
                list.add(.missingDetail, place + "/eff", "a \(type) step sets \(step.target) to \(change.to)")
            }
            var allowed: Set<FactID> = [step.target]
            if let held = step.type.heldComponentChange {
                let raised = step.eff.byFact.filter { index.facts[$0.key]?.kind == held.kind && $0.value == held.to }
                if raised.count == 1, let component = raised.first?.key {
                    allowed.insert(component)
                } else if raised.isEmpty {
                    list.add(.missingDetail, place + "/eff", "releasing a clip also raises the component it holds")
                }
            }
            for (fact, _) in step.eff.byFact where !allowed.contains(fact) {
                list.add(.missingDetail, place + jsonPointer("eff", fact), "a \(type) step does not change \(fact)")
            }
        }
    }

    /// Algorithm 1's simulation: from S0, each group of the plan in order.
    mutating func simulate() {
        var state = index.initialState
        let steps = graph.steps
        for (group, members) in index.planGroups {
            for position in members {
                for (fact, allowed) in steps[position].pre.byFact where index.usable(fact, allowed) {
                    if let value = state[fact], !allowed.contains(value) {
                        list.add(
                            .order, jsonPointer("steps", position, "pre", fact),
                            "\(steps[position].id) cannot start: \(fact) is \(value) when group \(group) begins, "
                                + "and it needs \(words(allowed))")
                    }
                }
            }
            for a in members {
                for b in members where a != b {
                    for (fact, value) in steps[a].eff.byFact where index.usable(fact, [value]) {
                        guard let allowed = steps[b].pre[fact], index.usable(fact, allowed), !allowed.contains(value)
                        else { continue }
                        list.add(
                            .interference, jsonPointer("steps", a, "eff", fact),
                            "\(steps[a].id) and \(steps[b].id) cannot be done in any order: \(steps[a].id) sets "
                                + "\(fact) to \(value), and \(steps[b].id) needs \(words(allowed))")
                    }
                }
            }
            for (offset, a) in members.enumerated() {
                for b in members.dropFirst(offset + 1) {
                    for (fact, value) in steps[a].eff.byFact where index.usable(fact, [value]) {
                        guard let other = steps[b].eff[fact], index.usable(fact, [other]), other != value else {
                            continue
                        }
                        list.add(
                            .conflict, jsonPointer("steps", b, "eff", fact),
                            "\(steps[a].id) and \(steps[b].id) set \(fact) to \(value) and \(other): "
                                + "the result would depend on their order")
                    }
                }
            }
            for position in members {
                for (fact, value) in steps[position].eff where index.usable(fact, [value]) { state[fact] = value }
            }
        }
        for (fact, allowed) in graph.goal.byFact where index.usable(fact, allowed) {
            if let value = state[fact], !allowed.contains(value) {
                list.add(
                    .goal, jsonPointer("goal", fact),
                    "the plan does not finish the task: \(fact) ends \(value), and the goal needs \(words(allowed))")
            }
        }
        // Only the confirm-replacement tap can show the new part is in (report 5.3.1).
        let replacements = graph.facts.filter { $0.kind == .replacement }.map(\.id)
        if !replacements.contains(where: { graph.goal[$0] == [.installed] }) {
            list.add(.goal, "/goal", "the goal needs the replacement installed (report 5.3.1)")
        }
    }
}

extension ToolKind {
    /// The tool as report Table 5.4 names it.
    var words: String {
        switch self {
        case .screwdriver: "screwdriver"
        case .pickTool: "pick tool"
        case .pryTool: "pry tool"
        case .spudger: "spudger"
        }
    }
}
