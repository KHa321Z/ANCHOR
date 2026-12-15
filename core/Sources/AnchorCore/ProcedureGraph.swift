import Foundation

// The procedure graph, contract C1 (`contracts/graph.schema.json`): report Section 4.9
// (Figure 4.8, Table 4.10) and Sections 5.2 and 5.3, plus the structured motion field
// (INC-18). Field names follow C1 exactly.
//
// Decoding (GraphDecoding.swift) reads the shape: types, required fields, the closed
// lists and the contract version. The rules across fields and the consistency of
// Algorithm 1 are the validator's (CORE-02).
//
// Properties are set only inside AnchorCore, where code adds the safety structure
// (AGENTS.md invariant 3). That stops an accidental edit, not a forged graph: any code
// can write a graph out, change the bytes and read them back. A decoded graph is
// therefore a claim, `validated` included, until the validator has checked it.

/// One procedure graph for one laptop model and task (report 4.9.1).
public struct ProcedureGraph: Codable, Hashable, Sendable {
    /// The version of C1 the file was written against.
    public internal(set) var schemaVersion: GraphSchemaVersion
    /// This exact version of the graph; a rebuilt or corrected graph gets a new one.
    public internal(set) var graphID: String
    /// Exact model number from the laptop label (report 5.3.1).
    public internal(set) var modelID: String
    public internal(set) var task: RepairTask
    /// Facts that must hold when the task is finished, `replacement: installed` included.
    public internal(set) var goal: Condition
    public internal(set) var builtBy: BuiltBy
    /// ISO 8601 with its UTC offset.
    @NeverNull public internal(set) var createdAt: String?
    public internal(set) var sources: [RepairResource]
    public internal(set) var confidence: GraphConfidence
    /// Set by the builder when the graph passed Algorithm 1 (FR-20). As decoded, it is
    /// what the document claims, not proof: only the validator's own run may let a graph
    /// guide (invariant 4).
    public internal(set) var validated: Bool
    /// The plan order: step groups in order (report 5.2.3).
    public internal(set) var plan: [Int]
    public internal(set) var facts: [Fact]
    public internal(set) var fasteners: [FastenerGroup]
    public internal(set) var steps: [Step]
    public internal(set) var hazardRules: [HazardRule]
    /// Approximate positions, 0 to 1 across each face (report 5.3.3).
    public internal(set) var layout: [LayoutEntry]

    enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion = "schema_version", graphID = "graph_id", modelID = "model_id"
        case task, goal, builtBy = "built_by", createdAt = "created_at", sources, confidence
        case validated, plan, facts, fasteners, steps, hazardRules = "hazard_rules", layout
    }
}

/// Who built the graph (report Table 4.10, 6.7.3). A hand-built or hand-reviewed graph is
/// a testing aid only (report 6.7.6, D9).
public struct BuiltBy: Codable, Hashable, Sendable {
    public internal(set) var method: BuildMethod
    /// The VLM that built it.
    @NeverNull public internal(set) var model: String?
    /// The version of the graph-building prompt.
    @NeverNull public internal(set) var promptVersion: String?
    /// Absent means false; kept as written so the graph round-trips unchanged.
    @NeverNull public internal(set) var handReviewed: Bool?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case method, model, promptVersion = "prompt_version", handReviewed = "hand_reviewed"
    }
}

/// A resource the graph was built from (report Table 4.10, FR-21).
public struct RepairResource: Codable, Hashable, Sendable {
    public internal(set) var id: ResourceID
    public internal(set) var type: ResourceType
    /// The model the resource was written for. A related model's resource is supporting
    /// evidence only (report 5.3.5, invariant 17).
    public internal(set) var modelID: String
    @NeverNull public internal(set) var title: String?
    @NeverNull public internal(set) var url: String?
    /// Path in the resource store.
    @NeverNull public internal(set) var file: String?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, type, modelID = "model_id", title, url, file
    }
}

/// The state of one part, or of the session (report 5.2.1).
public struct Fact: Codable, Hashable, Sendable {
    public internal(set) var id: FactID
    public internal(set) var kind: FactKind
    /// Plain-language name, such as "screw 3".
    @NeverNull public internal(set) var name: String?
    /// The value at session start; always one its kind allows (Table 5.3).
    public internal(set) var initial: FactValue
    public internal(set) var known: Known
    /// The part is inside the device (report 5.3.2).
    @NeverNull public internal(set) var inside: Bool?
    /// On every connector: whether it is the battery's (invariant 3, INC-04).
    @NeverNull public internal(set) var hazardRole: HazardRole?
    /// A detection hint only; code never identifies a fact by it (INC-04).
    @NeverNull public internal(set) var partClass: ClassName?
    /// The fastener group of a fastener fact.
    @NeverNull public internal(set) var fastener: FastenerGroupID?
    public internal(set) var source: SourceRef

    /// How the starting value is known: seen, or assumed from the procedure, at its
    /// dangerous end (report 5.2.1, invariant 16). `inferred` belongs to the state, not
    /// to the graph.
    public enum Known: String, VocabularyTerm {
        case observed, assumed
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, kind, name, initial, known, inside, hazardRole = "hazard_role"
        case partClass = "part_class", fastener, source
    }
}

// In this file, so it can set the property wrappers' storage.
extension Fact {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(FactID.self, forKey: .id)
        kind = try container.decode(FactKind.self, forKey: .kind)
        _name = try container.decode(NeverNull<String>.self, forKey: .name)
        initial = try container.decode(FactValue.self, forKey: .initial)
        known = try container.decode(Known.self, forKey: .known)
        _inside = try container.decode(NeverNull<Bool>.self, forKey: .inside)
        _hazardRole = try container.decode(NeverNull<HazardRole>.self, forKey: .hazardRole)
        _partClass = try container.decode(NeverNull<ClassName>.self, forKey: .partClass)
        _fastener = try container.decode(NeverNull<FastenerGroupID>.self, forKey: .fastener)
        source = try container.decode(SourceRef.self, forKey: .source)
        // Report Table 5.3: the kind fixes the values a fact can take.
        guard kind.allows(initial) else {
            throw GraphDecodingError(
                .vocabulary, at: container.codingPath + [CodingKeys.initial],
                "a \(kind.rawValue) fact cannot start \(initial.rawValue)")
        }
    }
}

/// Fasteners that share every detail (report Table 4.10, `fastener.*`).
public struct FastenerGroup: Codable, Hashable, Sendable {
    public internal(set) var id: FastenerGroupID
    public internal(set) var count: Int
    @NeverNull public internal(set) var lengthMM: Double?
    public internal(set) var head: FastenerHead
    /// Screwdriver bit, as W3 names it, such as PH0 or T5.
    public internal(set) var bit: String
    /// Under a foot or a label.
    public internal(set) var hidden: Bool
    /// Stays in its hole when loosened.
    public internal(set) var captive: Bool
    public internal(set) var source: SourceRef

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, count, lengthMM = "length_mm", head, bit, hidden, captive, source
    }
}

/// One action (report 5.2.2, Tables 4.10, 5.4 and 5.5).
public struct Step: Codable, Hashable, Sendable {
    public internal(set) var id: StepID
    /// Plain-language instruction.
    public internal(set) var text: String
    public internal(set) var type: ActionType
    /// The fact the step acts on.
    public internal(set) var target: FactID
    /// Hard preconditions pre(a).
    public internal(set) var pre: Condition
    /// Effects eff(a): final values only.
    public internal(set) var eff: Assignment
    /// From the asset manifest (C8); nil for a hand or a tap.
    @ExplicitNull public internal(set) var tool: ToolName?
    /// Free-text movement, as Table 5.5 has it.
    public internal(set) var motion: String
    /// The structured motion field, drawn by W2 with no model call (INC-18).
    public internal(set) var motionSpec: [Motion]
    /// Shown as W5 while the step is under way; nil if none.
    @ExplicitNull public internal(set) var hazard: String?
    /// What the device looks like once the step is done (W2).
    public internal(set) var completionCue: String
    /// Nil for a step with none.
    @ExplicitNull public internal(set) var engagementCue: EngagementCue?
    /// The step that undoes this one; nil only for confirm replacement.
    @ExplicitNull public internal(set) var reversal: StepID?
    /// Expected duration in seconds, for the stall timer. C1 types it as a number;
    /// report Table 4.10 says integer (INC-32).
    public internal(set) var expectedS: Double
    public internal(set) var group: Int
    public internal(set) var phase: Phase
    /// The action type's default widgets (Table 5.4), added by the system.
    public internal(set) var widgets: [WidgetClass]
    public internal(set) var source: SourceRef

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, text, type, target, pre, eff, tool, motion, motionSpec = "motion_spec", hazard
        case completionCue = "completion_cue", engagementCue = "engagement_cue", reversal
        case expectedS = "expected_s", group, phase, widgets, source
    }
}

/// A hand or tool inside a target region that shows a step has started (report 5.2.2,
/// Table 5.5).
public struct EngagementCue: Codable, Hashable, Sendable {
    public internal(set) var objects: [EngagementObject]
    public internal(set) var region: TargetRegion

    enum CodingKeys: String, CodingKey, CaseIterable {
        case objects, region
    }
}

/// One movement of the structured motion field (INC-18), in the face frame.
public struct Motion: Codable, Hashable, Sendable {
    public internal(set) var kind: MotionKind
    @NeverNull public internal(set) var direction: MotionDirection?
    @NeverNull public internal(set) var edge: FaceEdge?
    @NeverNull public internal(set) var axis: MotionAxis?
    @NeverNull public internal(set) var angleDeg: Double?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case kind, direction, edge, axis, angleDeg = "angle_deg"
    }
}

/// A condition on facts under which the device is dangerous to work on (report 5.2.4,
/// 5.9.1).
public struct HazardRule: Codable, Hashable, Sendable {
    public internal(set) var id: HazardRuleID
    public internal(set) var when: Condition
    /// The fact the rule is about, highlighted by W1 with the W5.
    public internal(set) var part: FactID
    /// The W5 banner text.
    public internal(set) var text: String
    /// The reassembly step after which the rule shows a W4 reminder instead; nil if none.
    @ExplicitNull public internal(set) var reassemblyException: StepID?
    public internal(set) var source: SourceRef

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, when, part, text, reassemblyException = "reassembly_exception", source
    }
}

/// The approximate position of a part on a face (report 5.3.3, Table 4.10), in the face
/// frame of ADR-BOOT-03-layout-frame. C1 gives either `x` and `y`, or `relative_to`.
public struct LayoutEntry: Codable, Hashable, Sendable {
    public internal(set) var fact: FactID
    public internal(set) var face: Face
    /// 0 at the left edge, 1 at the right edge.
    @NeverNull public internal(set) var x: Double?
    /// 0 at the front edge, 1 at the back (hinge) edge.
    @NeverNull public internal(set) var y: Double?
    /// The part this one lies under, such as a screw under a foot.
    @NeverNull public internal(set) var relativeTo: FactID?
    public internal(set) var source: SourceRef

    enum CodingKeys: String, CodingKey, CaseIterable {
        case fact, face, x, y, relativeTo = "relative_to", source
    }
}
