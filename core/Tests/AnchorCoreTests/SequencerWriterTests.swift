import Foundation
import XCTest

@testable import AnchorCore

/// PLAN.md CORE-04, Done when: only the sequencer writes the state (invariant 1; report 5.6).
///
/// The rule is kept by access control, not by convention: the state S and the rest of the record
/// are `let`, `private(set)` or `fileprivate(set)`, so only `Sequencer/Sequencer.swift` can write
/// them. A test cannot hold code that does not compile, so this one hands the compiler snippets
/// that try to write, with `@testable import`, which opens everything `internal`: what any other
/// file of AnchorCore can do. Each write must be refused as inaccessible or as a constant, and a
/// snippet that only reads must compile, so the refusals are not down to a broken set-up.
///
/// The writes are listed per stored property, and the list must name every stored property the
/// type has, so a property added later fails here until its refused write is listed (review R4).
final class SequencerWriterTests: XCTestCase {
    /// Each stored property of `Sequencer`, with writes to it that must not compile.
    static let writes: [String: [String]] = [
        "graph": ["s.graph = s.graph"],
        "settings": ["s.settings = s.settings"],
        "toolClasses": ["s.toolClasses = [:]"],
        "state": [
            "s.state = s.state", "s.state.entries = [:]", "s.state.entries[FactID(\"power\")] = nil",
            "var copy = s.state; copy.entries = [:]; _ = copy",
        ],
        "done": ["s.done = [:]", "s.done[StepID(\"power_off\")] = .expected"],
        "pending": ["s.pending = []"],
        "recovery": ["s.recovery = nil"],
        "held": ["s.held = [:]"],
        "unseen": ["s.unseen = []"],
        "warnings": ["s.warnings = []"],
        "dismissals": ["s.dismissals = []"],
        "withdrawnExceptions": ["s.withdrawnExceptions = []"],
        "liveContacts": ["s.liveContacts = []"],
        "inquiries": ["s.inquiries = []", "s.inquiries[0].deferred = [:]"],
        "lastID": ["s.lastID = 0"],
        "facts": ["s.facts = [:]"],
        "stepIndex": ["s.stepIndex = [:]"],
        "planPosition": ["s.planPosition = [:]"],
    ]

    /// The inputs (report 5.6): the only mutating members other code may call.
    static let inputs: Set<String> = ["receive", "tap", "answer", "follow", "deferFix"]

    func testEveryStoredPropertyHasARefusedWrite() throws {
        let seq = try makeSequencer()
        XCTAssertEqual(Set(Mirror(reflecting: seq).children.compactMap(\.label)), Set(Self.writes.keys))
        XCTAssertEqual(Mirror(reflecting: seq.state).children.compactMap(\.label), ["entries"])
    }

    func testNoOtherCodeCanWriteTheStateOrTheRecord() throws {
        let writes = Self.writes.keys.sorted().flatMap { Self.writes[$0] ?? [] }
        let lines = writes.enumerated().map { "func write\($0.offset)(_ s: inout Sequencer) { \($0.element) }" }
        let refused = try typecheck(lines)
        XCTAssertNotEqual(refused.status, 0, "a write outside Sequencer.swift compiled")
        let errors = refused.errors
        for (index, write) in writes.enumerated() {
            let line = index + 2  // after the import line
            let messages = errors.filter { $0.line == line }.map(\.message)
            XCTAssertFalse(messages.isEmpty, "not refused: \(write)")
            for message in messages {
                XCTAssertTrue(
                    message.contains("inaccessible") || message.contains("'let' constant"),
                    "\(write): refused for another reason: \(message)")
            }
        }
        XCTAssertEqual(Set(errors.map(\.line)), Set(writes.indices.map { $0 + 2 }), refused.output)
    }

    /// A mutating member that other code could call is one of the inputs; every other one is
    /// private to `Sequencer.swift`, so it cannot be used to write the record from elsewhere.
    func testOnlyTheInputsMutateFromOutside() throws {
        let source = try String(
            contentsOf: Repo.url("core/Sources/AnchorCore/Sequencer/Sequencer.swift"), encoding: .utf8)
        let declarations = source.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.contains("mutating func ") }
        XCTAssertFalse(declarations.isEmpty)
        for declaration in declarations {
            if declaration.hasPrefix("private mutating func ") { continue }
            let name = declaration.components(separatedBy: "public mutating func ").dropFirst().first?
                .prefix { $0.isLetter || $0.isNumber }
            XCTAssertTrue(name.map { Self.inputs.contains(String($0)) } ?? false, "not an input: \(declaration)")
        }
        let others = try FileManager.default.contentsOfDirectory(
            atPath: Repo.url("core/Sources/AnchorCore/Sequencer").path
        ).filter { $0 != "Sequencer.swift" }
        for file in others {
            let text = try String(
                contentsOf: Repo.url("core/Sources/AnchorCore/Sequencer/\(file)"), encoding: .utf8)
            XCTAssertFalse(text.contains("mutating func"), "\(file) mutates the sequencer")
        }
    }

    func testTheRecordCanBeRead() throws {
        let reads = try typecheck([
            "func read(_ s: Sequencer) -> Int {",
            "    let parts: [Int] = [s.state.entries.count, s.done.count, s.pending.count, s.held.count]",
            "    return parts.count + s.unseen.count + s.warnings.count + s.dismissals.count + s.next.count",
            "        + (s.recovery == nil ? 0 : 1) + s.questions.count + s.waitingFacts.count",
            "}",
        ])
        XCTAssertEqual(reads.status, 0, reads.output)
    }

    // MARK: - Running the compiler

    private struct Result {
        let status: Int32
        let output: String

        /// `file:line:column: error: message`, for the snippet's lines.
        var errors: [(line: Int, message: String)] {
            output.split(separator: "\n").compactMap { row in
                let parts = row.split(separator: ":", maxSplits: 4, omittingEmptySubsequences: false)
                guard parts.count == 5, parts[0].hasSuffix("snippet.swift"), parts[3] == " error",
                    let line = Int(parts[1])
                else { return nil }
                return (line, String(parts[4]))
            }
        }
    }

    /// Type-checks `@testable import AnchorCore` followed by `lines` against the module this test
    /// was built with.
    private func typecheck(_ lines: [String]) throws -> Result {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("anchor-writer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let snippet = folder.appendingPathComponent("snippet.swift")
        try (["@testable import AnchorCore"] + lines).joined(separator: "\n").write(
            to: snippet, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [
            "swiftc", "-typecheck", "-I", try modulesFolder().path,
            "-module-cache-path", folder.appendingPathComponent("cache").path, snippet.path,
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return Result(status: process.terminationStatus, output: output)
    }

    /// The folder holding `AnchorCore.swiftmodule`, beside this test's own build products.
    private func modulesFolder() throws -> URL {
        let products = Bundle(for: SequencerWriterTests.self).bundleURL
        let candidates = [products, products.deletingLastPathComponent()].flatMap {
            [$0.appendingPathComponent("Modules"), $0]
        }
        guard
            let found = candidates.first(where: {
                FileManager.default.fileExists(atPath: $0.appendingPathComponent("AnchorCore.swiftmodule").path)
            })
        else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: products.path])
        }
        return found
    }
}
