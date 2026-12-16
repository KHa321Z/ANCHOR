import Foundation
import XCTest

@testable import AnchorCore

/// The session log writer, contract C6 (`contracts/log.schema.json`).
///
/// PLAN.md CORE-08, Done when: log lines validate against the schema. The proof has two
/// halves, both in CI. Here, the writer must write `core/Tests/SessionLog/*.jsonl` byte for
/// byte. There, `.github/workflows/core-log-schema.yml` validates those files against the
/// schema with the validator of `contracts/validate.py`.
final class SessionLogWriterTests: XCTestCase {
    typealias Event = SessionLog.Event
    typealias Header = SessionLog.Header

    /// The checked files are exactly what the writer writes, and writing is deterministic.
    /// `ANCHOR_WRITE_LOG_FILES=1 swift test` rewrites them after a deliberate change.
    func testWritesTheFilesTheSchemaCheckValidates() throws {
        let rewrite = ProcessInfo.processInfo.environment["ANCHOR_WRITE_LOG_FILES"] == "1"
        let written = try LogSessions.written()
        XCTAssertEqual(
            try LogSessions.written().map(\.data), written.map(\.data), "the same input gives the same bytes")
        for (name, data) in written {
            let url = Repo.url("\(LogSessions.folder)/\(name).jsonl")
            if rewrite { try data.write(to: url) }
            XCTAssertEqual(
                try Data(contentsOf: url), data,
                "\(name).jsonl is not what the writer writes; rewrite it with ANCHOR_WRITE_LOG_FILES=1")
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: Repo.url(LogSessions.folder).path)
        XCTAssertEqual(
            Set(files.filter { $0.hasSuffix(".jsonl") }), Set(written.map { "\($0.name).jsonl" }),
            "every file the schema check reads comes from this test")
    }

    /// The writer writes the contract's own valid fixtures, line by line, value for value.
    /// Only the fixtures transcribed here: a fixture C6 adds later is validated by
    /// `contracts/validate.py` and can be transcribed in a later core pull request, so a
    /// contracts-only pull request can add one (review round 1, R2).
    func testWritesTheContractFixtures() throws {
        for (name, data) in try LogSessions.written() where name != "coverage" {
            let url = Repo.url("contracts/fixtures/log/valid/\(name).jsonl")
            guard FileManager.default.fileExists(atPath: url.path) else {
                XCTFail("the contract fixture \(name).jsonl transcribed here is gone")
                continue
            }
            let fixture = try String(contentsOf: url, encoding: .utf8)
            let expected = fixture.split(separator: "\n")
            let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
            XCTAssertEqual(lines.count, expected.count, name)
            for (index, (line, want)) in zip(lines, expected).enumerated() {
                XCTAssertEqual(
                    try JSON(data: Data(line.utf8)), try JSON(data: Data(want.utf8)), "\(name) line \(index)")
            }
        }
    }

    /// Each case of `contracts/fixtures/log/invalid.yaml` named here is either refused by
    /// the writer at the place the case names, or cannot be written at all, because the
    /// Swift types leave no way to: a closed list, a required field, or a closed object.
    /// A case named here must still be in `invalid.yaml`. A case C6 adds later is applied
    /// by `check_schema.py`'s self-test, so a contracts-only pull request can add one, and
    /// its Swift mirror follows in a core pull request (review round 1, R2).
    func testRefusesWhatEachInvalidCaseBreaks() throws {
        let cases = try invalidLogCases()
        let header = LogSessions.fixtureHeader
        let events = LogSessions.fixtureEvents
        let refused: [(rule: String, header: Header, events: [Event])] = [
            (
                "started_at carries its UTC offset (Table 4.10)", with(header) { $0.startedAt = "2026-12-08T14:02:11" },
                events
            ),
            (
                "A session id is an opaque code, never a name (NFR-07)",
                with(header) { $0.sessionID = "participant one" }, events
            ),
            ("Time is seconds since the session started, never negative", header, on(events, 4) { $0.t = -1 }),
            (
                "A state confidence lies from 0 to 1 (report 5.9.3)", header,
                on(events, 4) { $0.state?[FactID("cover")]?.confidence = 88 }
            ),
            (
                "A vlm call event carries the model, prompt version and latency (Table 4.10)", header,
                on(events, 7) { $0.vlm = nil }
            ),
            ("A hazard event shows W5 (Figure 4.7)", header, on(events, 5) { $0.widget = .w6 }),
            (
                "A hazard warning cannot be disputed; only W6 can be dismissed (invariant 14, FR-11)", header,
                on(events, 9) { $0.widget = .w5 }
            ),
            ("A step done event names the label the sequencer gave it", header, on(events, 3) { $0.label = nil }),
            (
                "A safety override has no confidence to log (report 5.9.3)", header,
                on(events, 5) { $0.confidence = 0.4 }
            ),
            ("A session end says how it ended", header, on(events, 13) { $0.outcome = nil }),
            (
                "An answered hazard-clear call logs its result per value (report 5.8.1)", header,
                on(events, 10) { $0.vlm?.results = nil }
            ),
            (
                "A VLM result never confirms loosened (D20)", header,
                on(events, 10) { $0.vlm?.results?[0].value = .loosened }
            ),
            (
                "A detector reading never logs loosened; only a tap does (D20)", LogSessions.captiveHeader,
                on(LogSessions.captiveEvents, 2) { $0.state?[FactID("cover_screw_1")]?.sources = [.detector] }
            ),
            (
                "A loosened value names its tap source", LogSessions.captiveHeader,
                on(LogSessions.captiveEvents, 2) { $0.state?[FactID("cover_screw_1")]?.sources = nil }
            ),
        ]
        // Rules the types enforce, and the test that shows it.
        let unwritable: [String: String] = [
            "The header says whether camera frames were stored (NFR-07, Table 4.10)":
                "required: testFieldsAreTheContracts",
            "The header names the configuration in use, by hash": "required: testFieldsAreTheContracts",
            "Event types come from the fixed list (Table 4.10)": "closed list: testClosedListsAreTheContracts",
            "A state entry says how its value is known; unknown is never a state value (invariant 10)":
                "closed list: testClosedListsAreTheContracts",
            "A state value comes from the closed vocabulary (invariant 2)": "closed list: FactValue (CORE-01)",
            "The model of a VLM call is logged": "required: testFieldsAreTheContracts",
            "The state's sources are the C9 signals": "closed list: testClosedListsAreTheContracts",
            "The prompt version of a VLM call is logged (Table 4.10, report 6.7.3)":
                "required: testFieldsAreTheContracts",
            "The latency of a VLM call is logged (Table 4.10)": "required: testFieldsAreTheContracts",
            "The provider called is logged, so a provider swap shows in the log (NFR-06)":
                "required: testFieldsAreTheContracts",
            "A VLM result is confirmed, rejected or inconclusive": "closed list: testClosedListsAreTheContracts",
            "The log never holds the API key or other extra fields (AGENTS.md Section 10)":
                "closed object: testFieldsAreTheContracts",
        ]
        let named = Set(refused.map(\.rule)).union(unwritable.keys)
        XCTAssertEqual(named.subtracting(cases.keys), [], "rules named here that invalid.yaml no longer has")
        for item in refused {
            XCTAssertEqual(refusal(item.header, item.events)?.place, cases[item.rule], item.rule)
        }
    }

    /// The other rules of C6, each at its place, and their edges that are allowed.
    func testRefusesTheOtherRulesOfC6() throws {
        let header = LogSessions.fixtureHeader
        let events = LogSessions.fixtureEvents
        let call = events[9].vlm!
        let cases: [(name: String, header: Header, events: [Event], place: String?)] = [
            ("model id empty", with(header) { $0.modelID = "" }, events, "/0/model_id"),
            ("model id of 65", with(header) { $0.modelID = String(repeating: "M", count: 65) }, events, "/0/model_id"),
            ("model id of 64 accented", with(header) { $0.modelID = String(repeating: "é", count: 64) }, events, nil),
            ("session id of 5", with(header) { $0.sessionID = "s7f3k" }, events, "/0/session_id"),
            ("session id of 6", with(header) { $0.sessionID = "s7f3k2" }, events, nil),
            ("graph id empty", with(header) { $0.graphID = "" }, events, "/0/graph_id"),
            (
                "hash in upper case", with(header) { $0.configHash = String(repeating: "A", count: 64) }, events,
                "/0/config_hash"
            ),
            ("app version empty", with(header) { $0.app.version = "" }, events, "/0/app/version"),
            ("replay clip empty", with(header) { $0.replay = .init(clipID: "") }, events, "/0/replay/clip_id"),
            (
                "observations hash short", with(header) { $0.replay = .init(clipID: "clip", observationsHash: "abc") },
                events, "/0/replay/observations_hash"
            ),
            ("t infinite", header, on(events, 2) { $0.t = .infinity }, "/2/t"),
            ("t not a number", header, on(events, 2) { $0.t = .nan }, "/2/t"),
            ("step not snake case", header, on(events, 2) { $0.step = StepID("Power_off") }, "/2/step"),
            ("group 0", header, on(events, 2) { $0.group = 0 }, "/2/group"),
            ("state empty", header, on(events, 1) { $0.state = [:] }, "/1/state"),
            (
                "state fact not snake case", header,
                on(events, 3) { $0.state = [FactID("Po/wer"): .init(.off, .observed, confidence: 1)] },
                "/3/state/Po~1wer"
            ),
            (
                "sources empty", header, on(events, 4) { $0.state?[FactID("cover")]?.sources = [] },
                "/4/state/cover/sources"
            ),
            (
                "sources twice", header, on(events, 4) { $0.state?[FactID("cover")]?.sources = [.change, .change] },
                "/4/state/cover/sources"
            ),
            (
                "recovery step not snake case", header, on(events, 8) { $0.recovery = [StepID("Unplug")] },
                "/8/recovery/0"
            ),
            ("rule not snake case", header, on(events, 12) { $0.rule = HazardRuleID("battery-live") }, "/12/rule"),
            ("confidence above 1", header, on(events, 8) { $0.confidence = 1.5 }, "/8/confidence"),
            ("graph id empty on an event", header, on(events, 6) { $0.graphID = "" }, "/6/graph_id"),
            ("graph_built without graph_id", header, on(events, 6) { $0 = Event(.graphBuilt, t: 430.2) }, "/6"),
            ("step_shown without group", header, on(events, 2) { $0.group = nil }, "/2"),
            ("warning without widget", header, on(events, 8) { $0.widget = nil }, "/8"),
            ("hazard without override", header, on(events, 5) { $0.override = nil }, "/5"),
            ("hazard_cleared without rule", header, on(events, 12) { $0.rule = nil }, "/12"),
            ("session_start without state", header, on(events, 1) { $0.state = nil }, "/1"),
            ("vlm on a question", header, on(events, 6) { $0.vlm = call }, "/6"),
            ("outcome on a step_done", header, on(events, 3) { $0.outcome = .stopped }, "/3"),
            (
                "no override, with confidence", header,
                on(events, 5) {
                    $0.override = false
                    $0.confidence = 0.4
                }, nil
            ),
            ("provider empty", header, on(events, 7) { $0.vlm?.provider = "" }, "/7/vlm/provider"),
            ("model empty", header, on(events, 7) { $0.vlm?.model = "" }, "/7/vlm/model"),
            ("prompt version empty", header, on(events, 7) { $0.vlm?.promptVersion = "" }, "/7/vlm/prompt_version"),
            ("latency negative", header, on(events, 7) { $0.vlm?.latencyMS = -1 }, "/7/vlm/latency_ms"),
            ("request id empty", header, on(events, 7) { $0.vlm?.requestID = "" }, "/7/vlm/request_id"),
            (
                "vlm fact not snake case", header, on(events, 10) { $0.vlm?.facts = [FactID("Battery")] },
                "/10/vlm/facts/0"
            ),
            (
                "result fact not snake case", header, on(events, 10) { $0.vlm?.results?[0].fact = FactID("Battery") },
                "/10/vlm/results/0/fact"
            ),
            (
                "result confidence above 1", header, on(events, 10) { $0.vlm?.results?[0].confidence = 2 },
                "/10/vlm/results/0/confidence"
            ),
            ("tokens in negative", header, on(events, 7) { $0.vlm?.tokens?.input = -1 }, "/7/vlm/tokens/input"),
            ("tokens out negative", header, on(events, 7) { $0.vlm?.tokens?.output = -1 }, "/7/vlm/tokens/output"),
            ("answered verify without results", header, on(events, 7) { $0.vlm?.reason = .verify }, "/7/vlm"),
            (
                "inconclusive fine_state without results", header,
                on(events, 7) {
                    $0.vlm?.reason = .fineState
                    $0.vlm?.outcome = .inconclusive
                }, nil
            ),
            ("equal times", header, on(events, 2) { $0.t = 0 }, nil),
        ]
        for item in cases {
            XCTAssertEqual(refusal(item.header, item.events)?.place, item.place, item.name)
        }
    }

    /// `t` never decreases; an event at the same time is allowed. A refused line leaves the
    /// writer as it was.
    func testTimeNeverGoesBack() throws {
        var writer = try SessionLog.Writer(header: LogSessions.fixtureHeader)
        let question = { (t: Double) in Event(.question, t: t, text: "Which screw?") }
        _ = try writer.line(for: question(5))
        _ = try writer.line(for: question(5))
        XCTAssertThrowsError(try writer.line(for: question(4.9))) { error in
            XCTAssertEqual((error as? SessionLog.LineError)?.kind, .timeWentBack)
            XCTAssertEqual((error as? SessionLog.LineError)?.place, "/3/t")
        }
        XCTAssertEqual(writer.lastTime, 5)
        XCTAssertEqual(writer.nextLine, 3)
        XCTAssertEqual(
            try writer.line(for: question(6)), Data("{\"t\":6,\"text\":\"Which screw?\",\"type\":\"question\"}\n".utf8))
    }

    /// A text never breaks its line, for a reader that splits on line feeds or one that
    /// splits as Python's `str.splitlines` does, and reads back unchanged.
    func testEachLineStaysOneLine() throws {
        let text = "a\nb\rc\u{0B}d\u{0C}e\u{1C}f\u{85}g\u{2028}h\u{2029}i/é\u{1F527}"
        let data = try SessionLog.line(Event(.question, t: 1, text: text), number: 1)
        let line = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(line.filter(\.isNewline), "\n")
        XCTAssertTrue(line.hasSuffix("}\n"))
        XCTAssertEqual(try JSON(data: data)["/text"], .string(text))
    }

    /// The closed lists of the log are C6's and the vocabulary's, term for term.
    func testClosedListsAreTheContracts() throws {
        let log = try Repo.json("contracts/log.schema.json")
        let vocabulary = try Repo.json("contracts/vocabulary.schema.json")
        let observations = try Repo.json("contracts/observations.schema.json")
        let known: [Gate.Known] = [.observed, .assumed, .inferred]
        let lists: [(swift: [String], contract: JSON?)] = [
            (["header"] + SessionLog.EventType.allCases.map(\.rawValue), log["/properties/type/enum"]),
            (SessionLog.Label.allCases.map(\.rawValue), vocabulary["/$defs/label/enum"]),
            (SessionLog.MistakeKind.allCases.map(\.rawValue), vocabulary["/$defs/mistake_kind/enum"]),
            (known.map(\.rawValue), vocabulary["/$defs/known/enum"]),
            (SessionLog.Source.allCases.map(\.rawValue), observations["/$defs/source/enum"]),
            (Event.Outcome.allCases.map(\.rawValue), log["/$defs/event/properties/outcome/enum"]),
            (SessionLog.VLMCall.Reason.allCases.map(\.rawValue), vocabulary["/$defs/vlm_reason/enum"]),
            (SessionLog.VLMCall.Outcome.allCases.map(\.rawValue), log["/$defs/vlm_call/properties/outcome/enum"]),
            (SessionLog.VLMCall.Image.allCases.map(\.rawValue), log["/$defs/vlm_call/properties/image/enum"]),
            (
                SessionLog.VLMCall.Verdict.allCases.map(\.rawValue),
                log["/$defs/vlm_call/properties/results/items/properties/result/enum"]
            ),
            (BuildMethod.allCases.map(\.rawValue), log["/$defs/header/properties/graph/properties/method/enum"]),
            (
                GraphConfidence.allCases.map(\.rawValue),
                log["/$defs/header/properties/graph/properties/confidence/enum"]
            ),
        ]
        for (swift, contract) in lists {
            XCTAssertEqual(swift, contract?.strings, "\(swift)")
        }
    }

    /// Every object of C6, field for field: with no optional value set, the line holds the
    /// required fields only; with every value set, all of the schema's properties and no
    /// other key.
    func testFieldsAreTheContracts() throws {
        let log = try Repo.json("contracts/log.schema.json")
        let header = LogSessions.fixtureHeader
        var full = try LogSessions.coverageHeader()
        full.app = .init(version: "1", build: "2", device: "iPhone14,3")
        var bare = header
        bare.app = .init(version: "1")
        let call = SessionLog.VLMCall(
            reason: .verify, provider: "p", model: "m", promptVersion: "v", latencyMS: 1, outcome: .refused)
        var fullCall = call
        fullCall.requestID = "r"
        fullCall.image = .crops
        fullCall.facts = [FactID("screw_1")]
        fullCall.results = [.init(fact: FactID("screw_1"), value: .absent, result: .confirmed, confidence: 1)]
        fullCall.mistake = .deletion
        fullCall.tokens = .init(input: 1, output: 1)
        let entry = SessionLog.StateEntry(.absent, .observed, confidence: 1)
        let fullEvent = Event(
            .stepDone, t: 1, step: StepID("s"), group: 1, state: [FactID("f"): entry], label: .expected,
            mistake: .deletion, recovery: [], widget: .w1, rule: HazardRuleID("r"), override: false, confidence: 1,
            vlm: call, graphID: "g", text: "t", outcome: .completed)
        let objects: [(name: String, schema: JSON?, bare: Set<String>, full: Set<String>)] = [
            (
                "header", log["/$defs/header"],
                try JSON(data: SessionLog.line(SessionLog.HeaderLine(header: bare), number: 0)).keys,
                try JSON(data: SessionLog.line(SessionLog.HeaderLine(header: full), number: 0)).keys
            ),
            (
                "graph", log["/$defs/header/properties/graph"], try encodedKeys(header.graph),
                try encodedKeys(header.graph)
            ),
            ("app", log["/$defs/header/properties/app"], try encodedKeys(bare.app), try encodedKeys(full.app)),
            (
                "replay", log["/$defs/header/properties/replay"],
                try encodedKeys(SessionLog.Header.Replay(clipID: "c")),
                try encodedKeys(full.replay)
            ),
            ("event", log["/$defs/event"], try encodedKeys(Event(.question, t: 0)), try encodedKeys(fullEvent)),
            (
                "state entry", log["/$defs/state_entry"], try encodedKeys(entry),
                try encodedKeys(SessionLog.StateEntry(.absent, .observed, confidence: 1, sources: [.crop]))
            ),
            ("vlm", log["/$defs/vlm_call"], try encodedKeys(call), try encodedKeys(fullCall)),
            (
                "result", log["/$defs/vlm_call/properties/results/items"], try encodedKeys(fullCall.results![0]),
                try encodedKeys(fullCall.results![0])
            ),
            (
                "tokens", log["/$defs/vlm_call/properties/tokens"], try encodedKeys(fullCall.tokens!),
                try encodedKeys(fullCall.tokens!)
            ),
        ]
        for object in objects {
            XCTAssertEqual(object.bare, Set(object.schema?["/required"]?.strings ?? []), "\(object.name): required")
            XCTAssertEqual(object.full, object.schema?["/properties"]?.keys, "\(object.name): properties")
            XCTAssertEqual(object.schema?["/additionalProperties"], .bool(false), "\(object.name) is closed")
        }
    }

    /// The writer writes the C6 version it was built against (ADR-BOOT-03-contract-conventions).
    func testWritesTheContractVersion() throws {
        let version = try Repo.json("contracts/log.schema.json")["/x-version"]
        XCTAssertEqual(version, .string(SessionLog.schemaVersion))
        let writer = try SessionLog.Writer(header: LogSessions.fixtureHeader)
        XCTAssertEqual(try JSON(data: writer.headerLine)["/schema_version"], version)
        XCTAssertEqual(try JSON(data: writer.headerLine)["/type"], .string("header"))
    }

    /// A header built from a graph takes the graph's model, task, id and origin (INC-36).
    func testHeaderTakesTheGraphsRecord() throws {
        let fixture = try Repo.json(Repo.storageFixture)
        for reviewed in [nil, false, true] as [Bool?] {
            let document = fixture.patched("/built_by/hand_reviewed", reviewed.map(JSON.bool))
            let graph = try ProcedureGraph(jsonData: document.data())
            let header = Header(
                sessionID: "s7f3k2q9", graph: graph, startedAt: "2026-12-08T14:02:11Z", framesRecorded: true,
                configHash: String(repeating: "f", count: 64), app: .init(version: "0.1.0"))
            XCTAssertEqual(header.modelID, "FIXTURE-1000")
            XCTAssertEqual(header.task, .replaceStorage)
            XCTAssertEqual(header.graphID, "fixture-1000-replace_storage-v1")
            XCTAssertEqual(header.graph, .init(method: .vlm, handReviewed: reviewed ?? false, confidence: .normal))
        }
    }

    /// `started_at` is ISO 8601 with the zone's UTC offset.
    func testTimestampCarriesItsOffset() {
        let date = Date(timeIntervalSince1970: 1_796_720_531)
        let cases: [(zone: TimeZone, text: String)] = [
            (TimeZone(secondsFromGMT: 18_000)!, "2026-12-08T14:02:11+05:00"),
            (TimeZone(identifier: "UTC")!, "2026-12-08T09:02:11Z"),
            (TimeZone(secondsFromGMT: -12_600)!, "2026-12-08T05:32:11-03:30"),
        ]
        for (zone, text) in cases {
            XCTAssertEqual(SessionLog.timestamp(date, in: zone), text)
            XCTAssertTrue(LogCheck.isTimestamp(text), text)
        }
        XCTAssertFalse(LogCheck.isTimestamp("2026-12-08T14:02:11"))
    }

    // MARK: Helpers

    private func refusal(_ header: Header, _ events: [Event]) -> SessionLog.LineError? {
        do throws(SessionLog.LineError) {
            _ = try SessionLog.document(header: header, events: events)
            return nil
        } catch {
            return error
        }
    }

    private func with(_ header: Header, _ change: (inout Header) -> Void) -> Header {
        var header = header
        change(&header)
        return header
    }

    /// The events with the one on `line` changed; the header is line 0.
    private func on(_ events: [Event], _ line: Int, _ change: (inout Event) -> Void) -> [Event] {
        var events = events
        change(&events[line - 1])
        return events
    }
}
