import Foundation
import XCTest

@testable import AnchorCore

/// Any JSON value, compared by value: key order and number spelling (6 or 6.0) do not
/// matter, everything else does.
enum JSON: Hashable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSON].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    init(data: Data) throws { self = try JSONDecoder().decode(JSON.self, from: data) }

    func data() throws -> Data { try JSONEncoder().encode(self) }

    /// The value at a JSON Pointer, or nil.
    subscript(pointer: String) -> JSON? {
        var node: JSON? = self
        for token in Self.tokens(pointer) {
            switch node {
            case .object(let members): node = members[token]
            case .array(let items): node = Int(token).flatMap { items.indices.contains($0) ? items[$0] : nil }
            default: return nil
            }
        }
        return node
    }

    var strings: [String] {
        guard case .array(let items) = self else { return [] }
        return items.compactMap { if case .string(let text) = $0 { text } else { nil } }
    }

    var keys: Set<String> {
        guard case .object(let members) = self else { return [] }
        return Set(members.keys)
    }

    /// JSON Patch `add` or `replace` (RFC 6902) when `value` is given, `remove` when nil.
    func patched(_ pointer: String, _ value: JSON?) -> JSON {
        Self.patch(self, Array(Self.tokens(pointer)), value)
    }

    private static func patch(_ node: JSON, _ tokens: [String], _ value: JSON?) -> JSON {
        guard let token = tokens.first else { return value ?? .null }
        let rest = Array(tokens.dropFirst())
        switch node {
        case .object(var members):
            if rest.isEmpty {
                members[token] = value
            } else if let child = members[token] {
                members[token] = patch(child, rest, value)
            }
            return .object(members)
        case .array(var items):
            guard let index = Int(token), items.indices.contains(index) else { return node }
            if !rest.isEmpty {
                items[index] = patch(items[index], rest, value)
            } else if let value {
                items[index] = value
            } else {
                items.remove(at: index)
            }
            return .array(items)
        default:
            return node
        }
    }

    private static func tokens(_ pointer: String) -> [String] {
        pointer.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map {
            $0.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
        }
    }
}

/// Files of this repository, found from this source file's place in it.
enum Repo {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // AnchorCoreTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // core
        .deletingLastPathComponent()

    static func url(_ path: String) -> URL { root.appendingPathComponent(path) }

    static func json(_ path: String) throws -> JSON { try JSON(data: Data(contentsOf: url(path))) }

    /// The valid C1 fixtures, `contracts/fixtures/graph/valid/*.json`.
    static func graphFixtures() throws -> [URL] {
        let folder = url("contracts/fixtures/graph/valid")
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.path < $1.path }
    }

    static let storageFixture = "contracts/fixtures/graph/valid/fixture-storage.json"
}

/// Decodes a graph from a JSON value, returning the error instead of throwing it.
func decodeGraph(_ document: JSON) throws -> Result<ProcedureGraph, GraphDecodingError> {
    let data = try document.data()
    do throws(GraphDecodingError) {
        return .success(try ProcedureGraph(jsonData: data))
    } catch {
        return .failure(error)
    }
}
