import Foundation
import XCTest

@testable import AnchorCore

/// One JSON Patch operation (RFC 6902): `add` inserts into an array (`-` appends) and sets
/// an object member, `replace` overwrites, `remove` deletes.
enum PatchOp {
    case add(String, JSON)
    case replace(String, JSON)
    case remove(String)

    /// An operation as `invalid.yaml` writes it: `{op: ..., path: ..., value: ...}`.
    init(_ value: JSON) throws {
        guard case .string(let op)? = value["/op"], case .string(let path)? = value["/path"] else {
            throw PatchError("not a patch operation: \(value)")
        }
        switch op {
        case "add": self = .add(path, value["/value"] ?? .null)
        case "replace": self = .replace(path, value["/value"] ?? .null)
        case "remove": self = .remove(path)
        default: throw PatchError("unsupported patch op \(op)")
        }
    }
}

struct PatchError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

extension JSON {
    /// The document with the operations applied in order.
    func applying(_ ops: [PatchOp]) throws -> JSON {
        try ops.reduce(self) { document, op in
            switch op {
            case .add(let path, let value): try document.changed(Self.tokens(path), .add(value))
            case .replace(let path, let value): try document.changed(Self.tokens(path), .replace(value))
            case .remove(let path): try document.changed(Self.tokens(path), .remove)
            }
        }
    }

    private enum Change {
        case add(JSON), replace(JSON), remove
    }

    private func changed(_ tokens: [String], _ change: Change) throws -> JSON {
        guard let token = tokens.first else { throw PatchError("a patch cannot replace the whole document") }
        let last = tokens.count == 1
        switch self {
        case .object(var members):
            if last {
                switch change {
                case .add(let value): members[token] = value
                case .replace(let value):
                    guard members[token] != nil else { throw PatchError("replace: no member \(token)") }
                    members[token] = value
                case .remove:
                    guard members.removeValue(forKey: token) != nil else { throw PatchError("remove: no \(token)") }
                }
            } else {
                guard let child = members[token] else { throw PatchError("no member \(token)") }
                members[token] = try child.changed(Array(tokens.dropFirst()), change)
            }
            return .object(members)
        case .array(var items):
            let index = token == "-" ? items.count : Int(token) ?? -1
            if last, case .add(let value) = change, (0...items.count).contains(index) {
                items.insert(value, at: index)
                return .array(items)
            }
            guard items.indices.contains(index) else { throw PatchError("no item \(token)") }
            if !last {
                items[index] = try items[index].changed(Array(tokens.dropFirst()), change)
            } else if case .replace(let value) = change {
                items[index] = value
            } else {
                items.remove(at: index)
            }
            return .array(items)
        default:
            throw PatchError("cannot patch inside \(self)")
        }
    }

    private static func tokens(_ pointer: String) -> [String] {
        pointer.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map {
            $0.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
        }
    }
}

/// Reads the YAML flow values that `invalid.yaml` writes on one line: `[...]`, `{key: value}`,
/// double-quoted strings and plain scalars. Plain scalars resolve as PyYAML's `safe_load`
/// does (YAML 1.1), which is what `contracts/validate.py` reads them with: `on` and `off`
/// are booleans there, so they are here.
struct FlowYAML {
    private let characters: [Character]
    private var index = 0

    static func parse(_ text: String) throws -> JSON {
        var reader = FlowYAML(characters: Array(text))
        let value = try reader.value(endingAt: [])
        reader.skipSpaces()
        guard reader.index == reader.characters.count else { throw PatchError("trailing text in \(text)") }
        return value
    }

    private init(characters: [Character]) { self.characters = characters }

    private var next: Character? { index < characters.count ? characters[index] : nil }

    private mutating func skipSpaces() {
        while next == " " { index += 1 }
    }

    private mutating func expect(_ character: Character) throws {
        skipSpaces()
        guard next == character else { throw PatchError("expected \(character) at \(index)") }
        index += 1
    }

    private mutating func value(endingAt ends: Set<Character>) throws -> JSON {
        skipSpaces()
        switch next {
        case "[":
            index += 1
            var items: [JSON] = []
            skipSpaces()
            if next == "]" {
                index += 1
                return .array(items)
            }
            while true {
                items.append(try value(endingAt: [",", "]"]))
                skipSpaces()
                if next == "]" {
                    index += 1
                    return .array(items)
                }
                try expect(",")
            }
        case "{":
            index += 1
            var members: [String: JSON] = [:]
            while true {
                skipSpaces()
                if next == "}" {
                    index += 1
                    return .object(members)
                }
                let key = plainText(endingAt: [":"])
                try expect(":")
                members[key] = try value(endingAt: [",", "}"])
                skipSpaces()
                if next == "," { index += 1 }
            }
        case "\"":
            index += 1
            var text = ""
            while let character = next, character != "\"" {
                text.append(character)
                index += 1
            }
            try expect("\"")
            return .string(text)
        default:
            return Self.resolve(plainText(endingAt: ends))
        }
    }

    private mutating func plainText(endingAt ends: Set<Character>) -> String {
        var text = ""
        while let character = next, !ends.contains(character) {
            text.append(character)
            index += 1
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    private static func resolve(_ text: String) -> JSON {
        switch text {
        case "", "~", "null", "Null", "NULL": return .null
        case "true", "True", "TRUE", "yes", "Yes", "YES", "on", "On", "ON": return .bool(true)
        case "false", "False", "FALSE", "no", "No", "NO", "off", "Off", "OFF": return .bool(false)
        default:
            if text.wholeMatch(of: #/[-+]?([0-9]+(\.[0-9]*)?|\.[0-9]+)([eE][-+]?[0-9]+)?/#) != nil,
                let number = Double(text)
            {
                return .number(number)
            }
            return .string(text)
        }
    }
}

extension InvalidGraphCase {
    /// The case's patch, read from its line of `invalid.yaml`.
    func operations() throws -> [PatchOp] {
        guard case .array(let items) = try FlowYAML.parse(patch) else { throw PatchError("patch is not a list") }
        return try items.map(PatchOp.init)
    }
}

/// Validation of a JSON value, as `anchor-validate` sees it: the document's bytes.
func validationErrors(_ document: JSON) throws -> [GraphValidationError] {
    GraphValidator.errors(inJSON: try document.data())
}

/// `contracts/validate.py`'s rule: the expected place itself, or a place inside it. An error
/// at an ancestor does not count, and the root is expected only by "".
func isPlace(_ found: String, inside expected: String) -> Bool {
    expected.isEmpty ? found.isEmpty : found == expected || found.hasPrefix(expected + "/")
}

/// The storage fixture as a JSON value.
func storageFixture() throws -> JSON { try Repo.json(Repo.storageFixture) }

/// The storage fixture as a graph.
func storageGraph() throws -> ProcedureGraph {
    try ProcedureGraph(jsonData: Data(contentsOf: Repo.url(Repo.storageFixture)))
}
