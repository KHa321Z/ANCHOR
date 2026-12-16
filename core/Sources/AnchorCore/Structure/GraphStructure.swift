import Foundation

// Report 5.3.2: "Everything structural is added by the system from the fixed lists,
// without the model": each step's default widgets and engagement objects (Table 5.4), the
// reversal steps and the reassembly phase, the standard battery rules and pending fixes
// (invariant 3). The model writes the access and swap steps; whatever it wrote of this
// structure is replaced, so it can neither remove nor weaken it. Code deletes only what it
// rebuilds, the reversal steps in reassembly and the system's battery rules; anything else
// stays, for the validator to report or for the user to see. The validator checks the
// result like any other graph (StructureCheck.swift). Readings the report leaves open are
// in the register as INC-34.

/// Which preconditions a reversal step that code builds carries, besides its type's starting
/// value on its target and the safety rules: report 5.2.2 says the others come from the
/// resources, and no resource describes a step code builds (INC-34, open). The plan order is
/// the same under both readings; they differ where the order is broken, for the sequencer's
/// hard and soft preconditions (CORE-04, report 5.2.3) and the recovery planner (CORE-05).
public enum ReversalPreconditions: String, CaseIterable, Hashable, Sendable {
    /// The forward step's other preconditions, copied. The default proposed in INC-34.
    case copy
    /// Those, and the dependencies mirrored: the reversals of the later steps that needed
    /// the forward step's effect come first. The foot is refitted once screw 3 is back, and
    /// the battery plugged in once the SSD screw is back.
    case mirror
}

extension ProcedureGraph {
    /// The graph with the structure code adds. Applying it twice, with the same reading of
    /// reversal preconditions, changes nothing more. The result is not marked validated:
    /// only ``ValidatedGraph`` marks a graph.
    public func addingStructure(reversalPreconditions: ReversalPreconditions = .copy) -> ProcedureGraph {
        var graph = self
        graph.validated = false
        let batteries = Set(facts.filter { $0.hazardRole == .batteryConnector }.map(\.id))
        graph.steps.removeAll { $0.phase == .reassembly && $0.type.isReversalType }
        graph.hazardRules.removeAll { $0.source == .system && batteries.contains($0.part) }
        for position in graph.steps.indices {
            let type = graph.steps[position].type
            graph.steps[position].widgets = type.defaultWidgets
            if type.startedBy == .userTap {
                graph.steps[position].engagementCue = nil
            } else {
                graph.steps[position].engagementCue?.objects = type.startedBy.engagementObjects
            }
        }
        if !graph.facts.contains(where: { $0.kind == .pendingFixes }) {
            let id = StandardStructure.freshIdentifier("pending_fixes", taken: Set(graph.facts.map(\.id.rawValue)))
            graph.facts.append(
                Fact(
                    id: FactID(id), kind: .pendingFixes, name: "pending fixes", initial: .noFixes,
                    known: .observed, inside: nil, hazardRole: nil, partClass: nil, fastener: nil, source: .system))
        }
        // The forward steps get the battery precondition first, so a mirrored dependency on
        // the unplugged battery is the same whether the model wrote the precondition or not.
        graph.addBatteryPreconditions()
        graph.addReassembly(reversalPreconditions)
        graph.addBatteryPreconditions()
        graph.addBatteryRules()
        let pending = graph.facts.filter { $0.kind == .pendingFixes }
        if pending.count == 1, let fact = pending.first?.id {
            for position in graph.steps.indices where graph.steps[position].type == .refitCover {
                graph.steps[position].pre[fact] = [.noFixes]
            }
        }
        return graph
    }

    /// The reversal steps in reverse order (report 5.2.3), one group for each group of the
    /// plan, after the swap. Only what is still in effect when the swap ends is undone, so a
    /// part taken out and put back is not taken out again (INC-34).
    private mutating func addReassembly(_ preconditions: ReversalPreconditions) {
        let groups = Set(steps.map(\.group))
        var seen: Set<Int> = []
        plan = plan.filter { groups.contains($0) && seen.insert($0).inserted }
        let index = GraphIndex(self)
        var state = index.initialState
        for (_, members) in index.planGroups {
            for position in members where steps[position].phase != .reassembly {
                for (fact, value) in steps[position].eff where index.usable(fact, [value]) { state[fact] = value }
            }
        }
        var names = Set(steps.map(\.id))
        var nextGroup = (plan + steps.map(\.group)).max().map { $0 + 1 } ?? 1
        var reassembly: [Step] = []
        // The forward step each reversal step undoes, and its group's place in the plan.
        var undone: [(forward: Int, rank: Int)] = []
        let planGroups = index.planGroups
        for rank in planGroups.indices.reversed() {
            let members = planGroups[rank].steps
            var undo: [Step] = []
            for position in members
            where steps[position].phase != .reassembly
                && StandardStructure.isStillInPlace(steps[position], state, index.initialState)
            {
                let step = steps[position]
                let given = step.reversal.flatMap { names.contains($0) ? nil : $0 }
                let taken = Set(names.map(\.rawValue))
                let id = given ?? StepID(StandardStructure.freshIdentifier("undo_" + step.id.rawValue, taken: taken))
                names.insert(id)
                steps[position].reversal = id
                undo.append(reversalStep(of: step, id: id, group: nextGroup, index: index))
                undone.append((position, rank))
            }
            guard !undo.isEmpty else { continue }
            for step in undo {
                for (fact, value) in step.eff { state[fact] = value }
            }
            reassembly += undo
            plan.append(nextGroup)
            nextGroup += 1
        }
        if preconditions == .mirror {
            for (first, done) in undone.enumerated() {
                let forward = steps[done.forward]
                guard let restored = reassembly[first].eff[forward.target] else { continue }
                for (second, later) in undone.enumerated() where later.rank > done.rank {
                    let dependent = steps[later.forward]
                    guard let needed = dependent.pre[forward.target], !needed.contains(restored),
                        let value = reassembly[second].eff[dependent.target]
                    else { continue }
                    reassembly[first].pre[dependent.target] = [value]
                }
            }
        }
        steps += reassembly
        // A step undone inside the swap, such as a part taken out and put back, names the
        // step that undoes it.
        let all = Set(steps.map(\.id))
        for position in steps.indices where steps[position].reversal.map({ !all.contains($0) }) ?? true {
            let step = steps[position]
            guard let type = step.type.reversal else { continue }
            if let other = steps.first(where: { $0.type == type && $0.target == step.target && $0.id != step.id }) {
                steps[position].reversal = other.id
            }
        }
    }

    /// The step that undoes `step`: the reversal type's change and the forward step's other
    /// preconditions (INC-34), its tool if a tool starts it, and wording from the type.
    private func reversalStep(of step: Step, id: StepID, group: Int, index: GraphIndex) -> Step {
        let type = step.type.reversal ?? step.type
        let name = index.facts[step.target]?.name ?? step.target.rawValue.replacingOccurrences(of: "_", with: " ")
        let words = ReversalWords.of(type, part: name)
        var pre = step.pre
        pre[step.target] = type.change.from
        let tool: ToolName? =
            switch type.startedBy {
            case .tool, .handOrTool: step.tool
            case .hand, .userTap: nil
            }
        var cue: EngagementCue?
        if type.startedBy != .userTap, type.change.kind != .orientation {
            let region: TargetRegion = type.change.kind == .fastener ? .slot(step.target) : .part(step.target)
            cue = EngagementCue(objects: type.startedBy.engagementObjects, region: region)
        }
        let motion = type == .flipBack ? step.motionSpec.filter { $0.kind == .flip } : words.motionSpec
        return Step(
            id: id, text: words.text, type: type, target: step.target, pre: pre, eff: [step.target: type.change.to],
            tool: tool, motion: words.motion, motionSpec: motion, hazard: nil, completionCue: words.completionCue,
            engagementCue: cue, reversal: step.id, expectedS: step.expectedS, group: group, phase: .reassembly,
            widgets: type.defaultWidgets, source: .system)
    }

    /// The battery connector unplugged before any step inside the device (report 5.3.2),
    /// when exactly one connector is marked as the battery's.
    private mutating func addBatteryPreconditions() {
        guard let battery = StandardStructure.battery(self) else { return }
        let index = GraphIndex(self)
        for position in steps.indices where StandardStructure.needsBatteryUnplugged(steps[position], index, battery) {
            steps[position].pre[battery] = [.unplugged]
        }
    }

    /// The standard battery hazard rules (report 5.3.2, 5.2.4), when exactly one connector
    /// is marked as the battery's: one for each cover, with its reassembly exception. Their
    /// names are not the model's: a model rule called `battery_live` keeps its name.
    private mutating func addBatteryRules() {
        guard let battery = StandardStructure.battery(self) else { return }
        let plug = StandardStructure.plugStep(self, battery)
        let conditions = StandardStructure.batteryConditions(self, battery)
        var taken = Set(hazardRules.map(\.id.rawValue))
        for when in conditions {
            let cover = when.keys.first { $0 != battery }
            let base = conditions.count > 1 ? "battery_live_\(cover?.rawValue ?? "")" : "battery_live"
            let id = StandardStructure.freshIdentifier(base, taken: taken)
            taken.insert(id)
            hazardRules.append(
                HazardRule(
                    id: HazardRuleID(id), when: when, part: battery, text: StandardStructure.batteryWarning,
                    reassemblyException: plug, source: .system))
        }
    }
}

/// The standard structure, as both the code that adds it and the validator read it.
enum StandardStructure {
    /// The battery rule's warning, shown by W5 (report 5.2.4, 5.9).
    static let batteryWarning = "The battery is live: unplug its connector before touching anything inside."

    /// The battery connector, if exactly one connector is marked as the battery's (INC-04).
    static func battery(_ graph: ProcedureGraph) -> FactID? {
        let marked = graph.facts.filter { $0.hazardRole == .batteryConnector }
        return marked.count == 1 ? marked.first?.id : nil
    }

    /// An identifier made from `base` that `taken` does not hold, within C1's 64 characters
    /// (`isIdentifier`): cut to length, then numbered from 2 if it is taken.
    static func freshIdentifier(_ base: String, taken: Set<String>) -> String {
        let length = 64
        var candidate = String(base.prefix(length))
        var number = 2
        while taken.contains(candidate) {
            let suffix = "_\(number)"
            candidate = String(base.prefix(length - suffix.count)) + suffix
            number += 1
        }
        return candidate
    }

    /// The battery rule's conditions: each cover removed with the battery connector
    /// plugged, one rule per cover, since the hazard holds once any cover over the inside
    /// is off (report 5.2.4, INC-34); the connector plugged alone if there is no cover.
    static func batteryConditions(_ graph: ProcedureGraph, _ battery: FactID) -> [Condition] {
        var seen: Set<FactID> = []
        let covers = graph.facts.filter { $0.kind == .cover && seen.insert($0.id).inserted }.map(\.id)
        return covers.isEmpty ? [[battery: [.plugged]]] : covers.map { [$0: [.removed], battery: [.plugged]] }
    }

    /// The reassembly step that plugs the battery connector back in: the hazard rule's
    /// reassembly exception (report 5.2.4).
    static func plugStep(_ graph: ProcedureGraph, _ battery: FactID) -> StepID? {
        graph.steps.first { $0.phase == .reassembly && $0.type == .plugConnector && $0.target == battery }?.id
    }

    /// Every step on a part inside the device needs the battery connector unplugged, except
    /// the step that unplugs it and its reversal, which act on the connector (report 5.3.2).
    static func needsBatteryUnplugged(_ step: Step, _ index: GraphIndex, _ battery: FactID) -> Bool {
        step.target != battery && index.facts[step.target]?.inside == true
    }

    /// Whether `step`'s change is still in effect when the swap ends, and so is undone in
    /// reassembly by a step of a reversal type (Table 5.4, report 5.2.3).
    static func isStillInPlace(_ step: Step, _ state: [FactID: FactValue], _ initial: [FactID: FactValue]) -> Bool {
        guard let type = step.type.reversal, type.isReversalType, let value = step.eff[step.target] else {
            return false
        }
        return state[step.target] == value && initial[step.target] != value
    }
}

/// What a reversal step says, from its type and its part (report 5.3.2): the instruction,
/// the movement for W2, and the end state, as report Table 5.3 gives its evidence.
private struct ReversalWords {
    var text: String
    var motion = ""
    var motionSpec: [Motion] = []
    var completionCue = ""

    static func of(_ type: ActionType, part: String) -> ReversalWords {
        let press = [Motion(kind: .press, direction: nil, edge: nil, axis: nil, angleDeg: nil)]
        let turn = [Motion(kind: .rotate, direction: .clockwise, edge: nil, axis: nil, angleDeg: nil)]
        let screw = "Turn clockwise until the screw is snug."
        switch type {
        case .powerOn:
            return ReversalWords(text: "Turn the laptop on and tap Done.")
        case .plugCable:
            return ReversalWords(
                text: "Plug the \(part) back in.", motion: "Push the cable end into its port.", motionSpec: press,
                completionCue: "A cable end at the port.")
        case .flipBack:
            return ReversalWords(text: "Turn the laptop back over.", completionCue: "The lid faces up.")
        case .refitFoot:
            return ReversalWords(
                text: "Press the \(part) back in place.", motion: "Press the foot down along its length.",
                motionSpec: press, completionCue: "A rubber foot at its position.")
        case .refitFastener:
            return ReversalWords(
                text: "Refit \(part).", motion: screw, motionSpec: turn, completionCue: "A screw head in the hole.")
        case .tightenFastener:
            return ReversalWords(
                text: "Tighten \(part).", motion: screw, motionSpec: turn, completionCue: "A screw head in the hole.")
        case .refitCover:
            return ReversalWords(
                text: "Put the \(part) back.", motion: "Press the cover down along its edges.", motionSpec: press,
                completionCue: "A closed seam all round.")
        case .plugConnector:
            return ReversalWords(
                text: "Plug the \(part) back in.", motion: "Press the connector straight into its socket.",
                motionSpec: press, completionCue: "The connector sits in its socket.")
        case .engageClip:
            return ReversalWords(
                text: "Close the \(part).", motion: "Press the clips closed.", motionSpec: press,
                completionCue: "The clips closed over the part they hold.")
        default:
            // Only reversal types undo a step in reassembly (Table 5.4).
            return ReversalWords(text: "Undo: \(type.rawValue.replacingOccurrences(of: "_", with: " ")) \(part).")
        }
    }
}
