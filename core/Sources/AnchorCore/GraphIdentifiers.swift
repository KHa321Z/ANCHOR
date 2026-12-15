import Foundation

/// An identifier read from a graph or another contract, typed by what it names, so a step
/// id cannot be used where a fact id is meant. Code never invents one (AGENTS.md
/// Section 7): identifiers come from the graph, tool names from the asset manifest (C8)
/// and class names from `contracts/classes.yaml` (C9).
///
/// Decoding takes any string; the C1 pattern (lower snake case) is the validator's check.
public struct GraphIdentifier<Tag>: RawRepresentable, Hashable, Codable, Sendable,
    CodingKeyRepresentable, CustomStringConvertible
{
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var codingKey: CodingKey { JSONKey(rawValue) }
    public init?<K: CodingKey>(codingKey: K) { rawValue = codingKey.stringValue }

    public var description: String { rawValue }
}

public typealias FactID = GraphIdentifier<Fact>
public typealias StepID = GraphIdentifier<Step>
public typealias FastenerGroupID = GraphIdentifier<FastenerGroup>
public typealias HazardRuleID = GraphIdentifier<HazardRule>
public typealias ResourceID = GraphIdentifier<RepairResource>
/// A tool name from the asset manifest (C8).
public typealias ToolName = GraphIdentifier<ToolNameTag>
/// A class name from `contracts/classes.yaml` (C9).
public typealias ClassName = GraphIdentifier<ClassNameTag>

public enum ToolNameTag {}
public enum ClassNameTag {}

/// Facts and the values each may hold; all must hold. A list allows any of its values,
/// as in `cover: attached or released` (report 5.2.2, Table 5.4). Used for a step's
/// preconditions, a hazard rule's condition and the task's goal.
public typealias Condition = [FactID: [FactValue]]

/// Facts and the one value each takes: a step's effects, final values only (report 5.2.2).
public typealias Assignment = [FactID: FactValue]

/// Where an element of the graph came from (report 5.3.1, Table 4.10, FR-19): a resource
/// in the graph's `sources`, the VLM's own knowledge, or the system.
public enum SourceRef: Hashable, Codable, Sendable {
    case resource(ResourceID)
    case vlm
    /// Added by code, such as the standard safety rules (report 5.3.2).
    case system

    public init(from decoder: Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "vlm": self = .vlm
        case "system": self = .system
        case let id: self = .resource(ResourceID(id))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .resource(let id): try container.encode(id.rawValue)
        case .vlm: try container.encode("vlm")
        case .system: try container.encode("system")
        }
    }
}

/// A target region of an engagement cue (report 5.3.3), written `slot:<fact>`,
/// `part:<fact>` or `edge:<edge>`. Their sizes come from configuration.
public enum TargetRegion: Hashable, Codable, Sendable {
    /// The position of a fastener or a foot.
    case slot(FactID)
    /// A region around a part.
    case part(FactID)
    /// A band along that edge of the cover outline: the seam.
    case edge(FaceEdge)

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        let pieces = text.split(separator: ":", maxSplits: 1).map(String.init)
        if pieces.count == 2 {
            switch pieces[0] {
            case "slot": self = .slot(FactID(pieces[1])); return
            case "part": self = .part(FactID(pieces[1])); return
            case "edge":
                if let edge = FaceEdge(rawValue: pieces[1]) { self = .edge(edge); return }
            default: break
            }
        }
        throw GraphDecodingError(
            .vocabulary, at: decoder.codingPath,
            "\"\(text)\" is not a target region: slot:<fact>, part:<fact> or edge:<edge>")
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .slot(let fact): try container.encode("slot:\(fact.rawValue)")
        case .part(let fact): try container.encode("part:\(fact.rawValue)")
        case .edge(let edge): try container.encode("edge:\(edge.rawValue)")
        }
    }
}

/// A required field whose value may be null, such as a step's `tool`. Decoding needs the
/// key, and encoding writes `null`, so a graph round-trips unchanged.
@propertyWrapper
public struct ExplicitNull<Value: Codable & Hashable & Sendable>: Codable, Hashable, Sendable {
    public var wrappedValue: Value?

    public init(wrappedValue: Value?) { self.wrappedValue = wrappedValue }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        wrappedValue = container.decodeNil() ? nil : try container.decode(Value.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let value = wrappedValue { try container.encode(value) } else { try container.encodeNil() }
    }
}

/// An optional field: C1 lets it be left out but never null, as for a fact's `name`.
/// Decoding refuses `null` at the field, and encoding leaves an absent value out, so a
/// graph round-trips unchanged. The container overloads below make the key optional.
@propertyWrapper
public struct NeverNull<Value: Codable & Hashable & Sendable>: Codable, Hashable, Sendable {
    public var wrappedValue: Value?

    public init(wrappedValue: Value?) { self.wrappedValue = wrappedValue }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            throw GraphDecodingError(
                .wrongType, at: decoder.codingPath, "null is not allowed here; leave the field out")
        }
        wrappedValue = try container.decode(Value.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    /// Reads a ``NeverNull`` field: absent is nil, null is refused.
    func decode<Value>(_: NeverNull<Value>.Type, forKey key: Key) throws -> NeverNull<Value> {
        guard contains(key) else { return NeverNull(wrappedValue: nil) }
        return try NeverNull(from: superDecoder(forKey: key))
    }
}

extension KeyedEncodingContainer {
    /// Writes a ``NeverNull`` field only when it has a value.
    mutating func encode<Value>(_ field: NeverNull<Value>, forKey key: Key) throws {
        if let value = field.wrappedValue { try encode(value, forKey: key) }
    }
}

/// A coding key for any string or array index.
struct JSONKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init(_ string: String) {
        stringValue = string
        intValue = nil
    }

    init(stringValue: String) { self.init(stringValue) }

    init(intValue: Int) {
        stringValue = String(intValue)
        self.intValue = intValue
    }
}
