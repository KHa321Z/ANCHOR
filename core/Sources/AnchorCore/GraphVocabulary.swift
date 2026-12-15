import Foundation

/// A term of one of the closed lists that every contract shares
/// (`contracts/vocabulary.schema.json`).
///
/// Decoding a term outside its list throws ``GraphDecodingError`` of kind
/// ``GraphDecodingError/Kind/vocabulary`` at the place it was read, so nothing outside
/// the fixed lists is ever read into a graph (AGENTS.md invariant 2; report 5.3.4,
/// Algorithm 1, "vocabulary error").
public protocol VocabularyTerm: Codable, CaseIterable, Hashable, Sendable, RawRepresentable
where RawValue == String {}

extension VocabularyTerm {
    public init(from decoder: Decoder) throws {
        let word = try decoder.singleValueContainer().decode(String.self)
        guard let term = Self(rawValue: word) else {
            throw GraphDecodingError(
                .vocabulary, at: decoder.codingPath,
                "\"\(word)\" is not in the closed list of \(Self.self)")
        }
        self = term
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// The tasks of FR-01.
public enum RepairTask: String, VocabularyTerm {
    case replaceMemory = "replace_memory"
    case replaceStorage = "replace_storage"
    case replaceBattery = "replace_battery"
}

/// Every value of every fact kind (report Table 5.3). Which values a kind allows is
/// ``FactKind/values``.
public enum FactValue: String, VocabularyTerm {
    case on, off, plugged, unplugged
    case lidUp = "lid_up"
    case undersideUp = "underside_up"
    case attached, peeled, present, absent, loosened, released, removed, engaged
    case seated, raised, out
    /// `pending fixes: none`. Not named `none`, so it is never confused with `Optional.none`.
    case noFixes = "none"
    case outstanding, pending, installed
}

/// The kind of a fact, which fixes the values it can take (report 5.2.1, Table 5.3).
public enum FactKind: String, VocabularyTerm {
    case power, cable, orientation, foot, fastener, cover, connector, clip, component
    case pendingFixes = "pending_fixes"
    case replacement

    /// The values a fact of this kind can take, in the order of report Table 5.3.
    /// The camera reads only some of them (D15, D20, INC-02, INC-23); that is C2's
    /// concern, not the graph's.
    public var values: [FactValue] {
        switch self {
        case .power: [.on, .off]
        case .cable: [.plugged, .unplugged]
        case .orientation: [.lidUp, .undersideUp]
        case .foot: [.attached, .peeled]
        case .fastener: [.present, .absent, .loosened]
        case .cover: [.attached, .released, .removed]
        case .connector: [.plugged, .unplugged]
        case .clip: [.engaged, .released]
        case .component: [.seated, .raised, .out]
        case .pendingFixes: [.noFixes, .outstanding]
        case .replacement: [.pending, .installed]
        }
    }

    /// Whether a fact of this kind can take `value` (report Table 5.3).
    public func allows(_ value: FactValue) -> Bool { values.contains(value) }
}

/// The phases of the plan order (report 5.2.3).
public enum Phase: String, VocabularyTerm {
    case access, swap, reassembly
}

/// The six widget classes (report Table 5.12).
public enum WidgetClass: String, VocabularyTerm {
    case w1 = "W1", w2 = "W2", w3 = "W3", w4 = "W4", w5 = "W5", w6 = "W6"
}

/// A face of the device that is registered and has a layout (report 5.3.3).
public enum Face: String, VocabularyTerm {
    case underside, inside
}

/// An edge of a face, in the face frame of ADR-BOOT-03-layout-frame: front is the
/// edge opposite the hinge.
public enum FaceEdge: String, VocabularyTerm {
    case front, back, left, right
}

/// What shows that a step has started: a hand or a tool in its target region
/// (report 5.2.2, Table 5.5). `tool` matches any tool.
public enum EngagementObject: String, VocabularyTerm {
    case hand, tool
}

/// One movement of the structured motion field (C1; INC-18).
public enum MotionKind: String, VocabularyTerm {
    case rotate, slide, pry, lift, press, peel, flip
    case tiltAndPull = "tilt_and_pull"
}

/// A direction in the face frame: +x toward the right edge, +y toward the back edge.
public enum MotionDirection: String, VocabularyTerm {
    case clockwise, counterclockwise
    case plusX = "+x", minusX = "-x", plusY = "+y", minusY = "-y"
}

/// The axis of a flip, in the face frame.
public enum MotionAxis: String, VocabularyTerm {
    case x, y
}

/// The head type of a fastener group (report Table 4.10, `fastener.head`).
public enum FastenerHead: String, VocabularyTerm {
    case phillips, torx, pentalobe, slotted, hex, other
    case triWing = "tri_wing"
}

/// The kind of a repair resource (report Table 4.10, `sources`; Table 5.6).
public enum ResourceType: String, VocabularyTerm {
    case manual, guide, video
}

/// Marks the battery's connector among the connector facts (C1; invariant 3, INC-04).
public enum HazardRole: String, VocabularyTerm {
    case batteryConnector = "battery_connector"
    /// Any other connector. Not named `none`, so it is never confused with `Optional.none`.
    case otherConnector = "none"
}

/// A graph's confidence: `lower` when it was not built from the exact model's
/// resources alone (FR-03, report 5.3.5).
public enum GraphConfidence: String, VocabularyTerm {
    case normal, lower
}

/// Who built a graph (report Table 4.10, `built by`; report 6.7.6, D9).
public enum BuildMethod: String, VocabularyTerm {
    case vlm, hand
}
