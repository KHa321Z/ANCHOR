import Foundation

// The rules of contract C1 (`contracts/graph.schema.json`) that decoding leaves to the
// validator (notes/CORE-01.md): patterns, ranges, sizes, uniqueness and C1's conditional
// rules. Each error is at the place `contracts/validate.py` reports it, so the contract's
// invalid cases fail here at the same place.

extension GraphValidator {
    static func contractErrors(_ graph: ProcedureGraph) -> [GraphValidationError] {
        var rules = ContractRules()
        rules.check(graph)
        return rules.list.errors
    }
}

private struct ContractRules {
    var list = ErrorList()

    mutating func check(_ graph: ProcedureGraph) {
        if graph.graphID.wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9._\-]{0,127}/#) == nil {
            list.add(.schema, "/graph_id", "a graph id is 1 to 128 letters, digits, dots, dashes or underscores")
        }
        if !(1...64).contains(graph.modelID.unicodeScalars.count) {
            list.add(.schema, "/model_id", "a model number is 1 to 64 characters")
        }
        let timestamp = #/[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+\-][0-9]{2}:[0-9]{2})/#
        if let created = graph.createdAt, created.wholeMatch(of: timestamp) == nil {
            list.add(.schema, "/created_at", "a time is ISO 8601 with its UTC offset")
        }
        builtBy(graph.builtBy)
        for (index, resource) in graph.sources.enumerated() {
            self.resource(resource, at: jsonPointer("sources", index))
        }
        plan(graph.plan)
        if graph.facts.isEmpty { list.add(.schema, "/facts", "a graph has at least one fact") }
        for (index, fact) in graph.facts.enumerated() { self.fact(fact, at: jsonPointer("facts", index)) }
        for (index, group) in graph.fasteners.enumerated() { fastenerGroup(group, at: jsonPointer("fasteners", index)) }
        if graph.steps.isEmpty { list.add(.schema, "/steps", "a graph has at least one step") }
        for (index, step) in graph.steps.enumerated() { self.step(step, at: jsonPointer("steps", index)) }
        for (index, rule) in graph.hazardRules.enumerated() { hazardRule(rule, at: jsonPointer("hazard_rules", index)) }
        for (index, entry) in graph.layout.enumerated() { layout(entry, at: jsonPointer("layout", index)) }
        condition(graph.goal, at: "/goal")
    }

    mutating func id(_ text: String, _ place: String) {
        if !isIdentifier(text) {
            list.add(.schema, place, "\"\(text)\" is not an id: lower snake case, 1 to 64 characters, from a letter")
        }
    }

    mutating func source(_ source: SourceRef, _ place: String) {
        if case .resource(let resource) = source { id(resource.rawValue, place + "/source") }
    }

    mutating func nonEmpty(_ text: String?, _ place: String) {
        if text?.isEmpty == true { list.add(.schema, place, "an empty text; leave it out or write it") }
    }

    mutating func builtBy(_ builtBy: BuiltBy) {
        if builtBy.method == .vlm, builtBy.model == nil || builtBy.promptVersion == nil {
            list.add(.schema, "/built_by", "a VLM-built graph names its model and prompt version (Table 4.10)")
        }
        nonEmpty(builtBy.model, "/built_by/model")
        nonEmpty(builtBy.promptVersion, "/built_by/prompt_version")
    }

    mutating func resource(_ resource: RepairResource, at place: String) {
        id(resource.id.rawValue, place + "/id")
        if ["vlm", "system"].contains(resource.id.rawValue) {
            list.add(
                .schema, place + "/id", "vlm and system are reserved source names, not resource ids (report 5.3.1)")
        }
        nonEmpty(resource.modelID, place + "/model_id")
        if let url = resource.url, !url.hasPrefix("http://"), !url.hasPrefix("https://") {
            list.add(.schema, place + "/url", "a resource's url is http or https")
        }
        nonEmpty(resource.file, place + "/file")
        if resource.url == nil, resource.file == nil {
            list.add(.schema, place, "a resource gives its url or its file in the resource store")
        }
    }

    mutating func plan(_ plan: [Int]) {
        if plan.isEmpty { list.add(.schema, "/plan", "the plan has at least one group") }
        var seen: Set<Int> = []
        for (index, group) in plan.enumerated() {
            if group < 1 { list.add(.schema, jsonPointer("plan", index), "groups are numbered from 1") }
            if !seen.insert(group).inserted { list.add(.schema, jsonPointer("plan", index), "group \(group) is twice") }
        }
    }

    mutating func fact(_ fact: Fact, at place: String) {
        id(fact.id.rawValue, place + "/id")
        if let partClass = fact.partClass { id(partClass.rawValue, place + "/part_class") }
        if let group = fact.fastener { id(group.rawValue, place + "/fastener") }
        source(fact.source, place)
        if fact.kind == .fastener {
            if fact.fastener == nil || fact.inside == nil {
                list.add(.schema, place, "a fastener fact names its fastener group and says whether it is inside")
            }
        } else if fact.fastener != nil {
            list.add(.schema, place, "only a fastener fact names a fastener group")
        }
        if fact.kind == .pendingFixes || fact.kind == .replacement {
            if fact.inside != nil || fact.partClass != nil || fact.fastener != nil {
                list.add(.schema, place, "a session fact describes no part: no inside, part_class or fastener (5.2.1)")
            }
        } else if fact.inside == nil, fact.kind != .fastener {
            list.add(.schema, place, "a fact about a part says whether the part is inside the device (report 5.3.2)")
        }
        if fact.kind == .connector {
            if fact.hazardRole == nil {
                list.add(.schema, place, "every connector says by hazard_role whether it is the battery's (INC-04)")
            } else if fact.hazardRole == .batteryConnector {
                // The dangerous starting value (report 5.2.1, invariant 16).
                if fact.initial != .plugged {
                    list.add(.safety, place + "/initial", "the battery connector starts plugged, the dangerous value")
                }
                if fact.known != .assumed {
                    list.add(.safety, place + "/known", "the battery connector starts assumed: it is not yet visible")
                }
                if fact.inside != true { list.add(.safety, place + "/inside", "the battery connector is inside") }
            }
        } else if fact.hazardRole != nil {
            list.add(.schema, place, "only a connector carries hazard_role")
        }
    }

    mutating func fastenerGroup(_ group: FastenerGroup, at place: String) {
        id(group.id.rawValue, place + "/id")
        if group.count < 1 { list.add(.schema, place + "/count", "a fastener group has at least one fastener") }
        if let length = group.lengthMM, !(length > 0) { list.add(.schema, place + "/length_mm", "a length is above 0") }
        if group.bit.isEmpty {
            list.add(.missingDetail, place + "/bit", "a fastener group names its bit, for W3 (Table 5.5)")
        }
        source(group.source, place)
    }

    mutating func step(_ step: Step, at place: String) {
        id(step.id.rawValue, place + "/id")
        if step.text.isEmpty { list.add(.schema, place + "/text", "a step has its instruction") }
        id(step.target.rawValue, place + "/target")
        condition(step.pre, at: place + "/pre")
        if step.eff.isEmpty { list.add(.schema, place + "/eff", "a step has at least one effect") }
        for fact in step.eff.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            id(fact.rawValue, place + "/eff" + jsonPointer(fact.rawValue))
        }
        if let tool = step.tool { id(tool.rawValue, place + "/tool") }
        for (index, motion) in step.motionSpec.enumerated() {
            self.motion(motion, at: place + jsonPointer("motion_spec", index))
        }
        nonEmpty(step.hazard, place + "/hazard")
        if let cue = step.engagementCue {
            if cue.objects.isEmpty || Set(cue.objects).count != cue.objects.count {
                list.add(.schema, place + "/engagement_cue/objects", "an engagement cue lists hand, tool or both, once")
            }
            if case .slot(let fact) = cue.region { id(fact.rawValue, place + "/engagement_cue/region") }
            if case .part(let fact) = cue.region { id(fact.rawValue, place + "/engagement_cue/region") }
        }
        if let reversal = step.reversal { id(reversal.rawValue, place + "/reversal") }
        if !(step.expectedS > 0) { list.add(.schema, place + "/expected_s", "an expected duration is above 0") }
        if step.group < 1 { list.add(.schema, place + "/group", "groups are numbered from 1") }
        if Set(step.widgets).count != step.widgets.count {
            list.add(.schema, place + "/widgets", "a widget class is listed twice")
        }
        source(step.source, place)
        // C1's rules by action type (Table 5.4).
        if step.type.startedBy == .userTap {
            if step.engagementCue != nil {
                list.add(.schema, place + "/engagement_cue", "a step started by a tap has no engagement cue")
            }
            if step.tool != nil { list.add(.schema, place + "/tool", "a step started by a tap has no tool") }
        }
        if step.type.change.kind == .fastener, step.tool == nil {
            list.add(.missingDetail, place + "/tool", "a fastener step names its screwdriver, so W3 has a tool to show")
        }
        if step.type == .confirmReplacement {
            if step.reversal != nil { list.add(.structure, place + "/reversal", "confirm replacement has no reversal") }
        } else if step.reversal == nil {
            list.add(.structure, place + "/reversal", "every step but confirm replacement names its reversal step")
        }
    }

    mutating func motion(_ motion: Motion, at place: String) {
        let ways: [MotionDirection]? =
            switch motion.kind {
            case .rotate: [.clockwise, .counterclockwise]
            case .slide, .tiltAndPull: [.plusX, .minusX, .plusY, .minusY]
            default: nil
            }
        if let ways, !ways.contains(where: { $0 == motion.direction }) {
            list.add(.schema, place, "a \(motion.kind.rawValue) says which way: \(ways.map(\.rawValue))")
        }
        if motion.kind == .pry, motion.edge == nil { list.add(.schema, place, "a pry names its edge") }
        if motion.kind == .flip, motion.axis == nil { list.add(.schema, place, "a flip names its axis") }
        if let angle = motion.angleDeg, !(0...180).contains(angle) {
            list.add(.schema, place + "/angle_deg", "an angle is 0 to 180 degrees")
        }
    }

    mutating func hazardRule(_ rule: HazardRule, at place: String) {
        id(rule.id.rawValue, place + "/id")
        condition(rule.when, at: place + "/when")
        id(rule.part.rawValue, place + "/part")
        if rule.text.isEmpty { list.add(.schema, place + "/text", "a hazard rule has its banner text") }
        if let step = rule.reassemblyException { id(step.rawValue, place + "/reassembly_exception") }
        source(rule.source, place)
    }

    mutating func layout(_ entry: LayoutEntry, at place: String) {
        id(entry.fact.rawValue, place + "/fact")
        for (name, value) in [("x", entry.x), ("y", entry.y)] {
            if let value, !(0...1).contains(value) {
                list.add(.schema, place + "/" + name, "a layout position is 0 to 1 across the face (report 5.3.3)")
            }
        }
        if let relative = entry.relativeTo { id(relative.rawValue, place + "/relative_to") }
        source(entry.source, place)
        let position = entry.x != nil && entry.y != nil && entry.relativeTo == nil
        let underPart = entry.relativeTo != nil && entry.x == nil && entry.y == nil
        if !position, !underPart {
            list.add(.schema, place, "a layout entry gives x and y, or the part it lies under, not both")
        }
    }

    mutating func condition(_ condition: Condition, at place: String) {
        if condition.isEmpty { list.add(.schema, place, "a condition names at least one fact") }
        for (fact, values) in condition.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let at = place + jsonPointer(fact.rawValue)
            id(fact.rawValue, at)
            if values.isEmpty { list.add(.schema, at, "a condition allows at least one value") }
            if Set(values).count != values.count { list.add(.schema, at, "a value is listed twice") }
        }
    }
}

/// C1's identifier pattern, `^[a-z][a-z0-9_]{0,63}$` (`contracts/vocabulary.schema.json`).
func isIdentifier(_ text: String) -> Bool {
    text.wholeMatch(of: #/[a-z][a-z0-9_]{0,63}/#) != nil
}
