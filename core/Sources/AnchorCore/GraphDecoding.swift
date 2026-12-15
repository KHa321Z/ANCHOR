import Foundation

// Reading and writing C1 documents.
//
// A reader follows ADR-BOOT-03-contract-conventions: it accepts any patch of the C1
// MAJOR.MINOR it was built for, skips fields it does not know, and refuses another
// MAJOR.MINOR with an error that names both. It also refuses every term outside the
// closed lists, and a fact whose starting value its kind does not allow (invariant 2;
// report Table 5.3; Algorithm 1's vocabulary error). Every other rule of C1, and the
// checks of Algorithm 1, are the validator's (CORE-02), which reports all errors at once.

/// Why a C1 document could not be read, and where.
public struct GraphDecodingError: Error, Hashable, Sendable, CustomStringConvertible {
    public enum Kind: String, Hashable, Sendable {
        /// The bytes are not JSON.
        case notJSON
        /// A required field is absent. Reported at the object that lacks it.
        case missingField
        /// A value of the wrong JSON type, or null where a value is required.
        case wrongType
        /// A term outside a closed list, or a starting value its fact kind does not allow.
        case vocabulary
        /// A `schema_version` of another MAJOR.MINOR than this build reads.
        case unsupportedVersion
    }

    public let kind: Kind
    /// The place, as a JSON Pointer (RFC 6901) into the document; "" is the root.
    public let pointer: String
    public let detail: String

    public init(_ kind: Kind, pointer: String, _ detail: String) {
        self.kind = kind
        self.pointer = pointer
        self.detail = detail
    }

    init(_ kind: Kind, at path: [CodingKey], _ detail: String) {
        self.init(kind, pointer: Self.pointer(path), detail)
    }

    init(_ error: DecodingError) {
        switch error {
        case .keyNotFound(let key, let context):
            self.init(.missingField, at: context.codingPath, "missing field \"\(key.stringValue)\"")
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            self.init(.wrongType, at: context.codingPath, context.debugDescription)
        case .dataCorrupted(let context):
            self.init(.wrongType, at: context.codingPath, context.debugDescription)
        @unknown default:
            self.init(.wrongType, pointer: "", "\(error)")
        }
    }

    public var description: String { "\(kind.rawValue) at \"\(pointer)\": \(detail)" }

    static func pointer(_ path: [CodingKey]) -> String {
        path.map { key in
            let token = (key.intValue.map(String.init) ?? key.stringValue)
                .replacingOccurrences(of: "~", with: "~0")
                .replacingOccurrences(of: "/", with: "~1")
            return "/" + token
        }.joined()
    }
}

/// The `schema_version` of a C1 document, MAJOR.MINOR.PATCH.
public struct GraphSchemaVersion: Codable, Hashable, Sendable, CustomStringConvertible {
    /// The C1 MAJOR.MINOR this build reads, from `x-version` in `contracts/graph.schema.json`.
    /// Any patch of it is read (ADR-BOOT-03-contract-conventions).
    public static let readable = "0.1"

    public let rawValue: String

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        let patch = text.dropFirst(Self.readable.count + 1)
        guard text.hasPrefix(Self.readable + "."), !patch.isEmpty,
            patch.allSatisfy({ ("0"..."9").contains($0) })
        else {
            throw GraphDecodingError(
                .unsupportedVersion, at: decoder.codingPath,
                "the graph is C1 \"\(text)\"; this build reads C1 \(Self.readable).x only")
        }
        rawValue = text
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }
}

extension ProcedureGraph {
    /// Reads one C1 document.
    public init(jsonData: Data) throws(GraphDecodingError) {
        do {
            self = try JSONDecoder().decode(ProcedureGraph.self, from: jsonData)
        } catch let error as GraphDecodingError {
            throw error
        } catch DecodingError.dataCorrupted(let context) where context.codingPath.isEmpty {
            // Foundation reports bytes that are not JSON, and a number that does not fit
            // an integer field (`"group": 1.5`), alike, with no place. Tell them apart.
            let isJSON = (try? JSONSerialization.jsonObject(with: jsonData, options: .fragmentsAllowed)) != nil
            throw isJSON
                ? GraphDecodingError(
                    .wrongType, pointer: "", "a number does not fit its field; Foundation names no place")
                : GraphDecodingError(.notJSON, pointer: "", context.debugDescription)
        } catch let error as DecodingError {
            throw GraphDecodingError(error)
        } catch {
            // JSONDecoder throws only DecodingError and what the model's own decoders throw.
            throw GraphDecodingError(.notJSON, pointer: "", "\(error)")
        }
    }

    /// Writes the graph as a C1 document, keys sorted, so the same graph always gives
    /// the same bytes.
    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

extension Fact {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(FactID.self, forKey: .id)
        kind = try container.decode(FactKind.self, forKey: .kind)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        initial = try container.decode(FactValue.self, forKey: .initial)
        known = try container.decode(Known.self, forKey: .known)
        inside = try container.decodeIfPresent(Bool.self, forKey: .inside)
        hazardRole = try container.decodeIfPresent(HazardRole.self, forKey: .hazardRole)
        partClass = try container.decodeIfPresent(ClassName.self, forKey: .partClass)
        fastener = try container.decodeIfPresent(FastenerGroupID.self, forKey: .fastener)
        source = try container.decode(SourceRef.self, forKey: .source)
        // Report Table 5.3: the kind fixes the values a fact can take.
        guard kind.allows(initial) else {
            throw GraphDecodingError(
                .vocabulary, at: container.codingPath + [CodingKeys.initial],
                "a \(kind.rawValue) fact cannot start \(initial.rawValue)")
        }
    }
}
