import AnchorCore
import Foundation
import XCTest

@testable import AnchorReplay

/// The `anchor-replay` command (CORE-09; report 6.7.6), run on files held in memory, and once as
/// the built program.
final class ReplayCommandTests: XCTestCase {
    static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // AnchorReplayTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // core
        .deletingLastPathComponent()
    static let session = "core/Tests/Replay/session"

    final class Files: @unchecked Sendable {
        var contents: [String: Data] = [:]
    }

    typealias Line = [String: Any]

    var files = Files()

    static func file(_ path: String) throws -> Data { try Data(contentsOf: repo.appendingPathComponent(path)) }

    override func setUpWithError() throws {
        files.contents = [
            "storage.json": try Self.file("contracts/fixtures/graph/valid/fixture-storage.json"),
            "memory.json": try Self.captiveGraph(),
            "stream.jsonl": try Self.file("contracts/fixtures/observations/valid/fixture-stream.jsonl"),
            "captive.jsonl": try Self.file("contracts/fixtures/observations/valid/captive-screws.jsonl"),
            "session.jsonl": try Self.file("\(Self.session).observations.jsonl"),
            "config.json": try Self.file("config/anchor.default.json"),
            "assets.json": try Self.file("contracts/fixtures/asset-manifest/valid/fixture-manifest.json"),
        ]
    }

    /// A graph for the captive stream, which has none among the fixtures: the storage graph with
    /// screw 1 captive, under the names the stream uses.
    static func captiveGraph() throws -> Data {
        var text = String(decoding: try file("contracts/fixtures/graph/valid/fixture-storage.json"), as: UTF8.self)
        for (old, new) in [
            ("remove_screw_1", "loosen_cover_screws"), ("\"screw_1\"", "\"cover_screw_1\""),
            ("slot:screw_1", "slot:cover_screw_1"),
            ("fixture-1000-replace_storage-v1", "fixture-2000-replace_memory-v1"),
        ] {
            text = text.replacingOccurrences(of: old, with: new)
        }
        var graph = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? Line)
        var groups = try XCTUnwrap(graph["fasteners"] as? [Line])
        groups[0]["count"] = 1
        groups.append(groups[0].merging(["id": "captive_cover_screw", "captive": true]) { $1 })
        graph["fasteners"] = groups
        graph["facts"] = try XCTUnwrap(graph["facts"] as? [Line]).map { fact in
            fact["id"] as? String == "cover_screw_1"
                ? fact.merging(["fastener": "captive_cover_screw"]) { $1 } : fact
        }
        // The access half; code adds the reassembly and the safety structure again.
        let steps = try XCTUnwrap(graph["steps"] as? [Line]).filter { $0["phase"] as? String != "reassembly" }
        graph["steps"] = steps.map { step in
            var step = step
            step["widgets"] = [String]()
            if step["id"] as? String == "loosen_cover_screws" {
                step["type"] = "loosen_captive_fastener"
                step["eff"] = ["cover_screw_1": "loosened"]
            }
            if var pre = step["pre"] as? Line, pre["cover_screw_1"] as? [String] == ["absent"] {
                pre["cover_screw_1"] = ["loosened"]
                step["pre"] = pre
            }
            return step
        }
        graph["hazard_rules"] = [Any]()
        graph["plan"] = Array(1...steps.count)
        let built = try ProcedureGraph(jsonData: JSONSerialization.data(withJSONObject: graph)).addingStructure()
        return try ValidatedGraph(built).graph.jsonData()
    }

    // MARK: - Helpers

    static func arguments(_ graph: String, _ stream: String, config: String = "config.json") -> [String] {
        [
            "--graph", graph, "--observations", stream, "--config", config, "--assets", "assets.json",
            "--log", "log.jsonl", "--widgets", "widgets.jsonl",
        ]
    }

    func run(_ arguments: [String]) -> ReplayCommand.Result {
        let files = self.files
        return ReplayCommand(
            read: { path in
                guard let data = files.contents[path] else { throw CocoaError(.fileNoSuchFile) }
                return data
            },
            write: { data, path in files.contents[path] = data }
        ).run(arguments)
    }

    /// Replays a stream and returns the parsed log and timeline.
    func replay(_ graph: String, _ stream: String) throws -> (log: [Line], widgets: [Line]) {
        let result = run(Self.arguments(graph, stream))
        XCTAssertEqual(result.status, 0, result.errorOutput)
        return (try Self.lines(files.contents["log.jsonl"]), try Self.lines(files.contents["widgets.jsonl"]))
    }

    static func lines(_ data: Data?) throws -> [Line] {
        try XCTUnwrap(data).split(separator: UInt8(ascii: "\n")).map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? Line)
        }
    }

    func events(_ log: [Line], _ type: String) -> [Line] { log.filter { $0["type"] as? String == type } }

    /// `<step> <label>` of each step done.
    func stepsDone(_ log: [Line]) -> [String] {
        events(log, "step_done").map { "\($0["step"] as? String ?? "") \($0["label"] as? String ?? "")" }
    }

    /// A stream for the storage graph: a header and the given lines.
    func stream(_ lines: [String], header: String = #""created_at":"2026-12-22T10:00:00+05:00""#) -> Data {
        let first =
            #"{"type":"header","schema_version":"0.1.0","clip_id":"c","graph_id":"fixture-1000-replace_storage-v1""#
            + #","producer":{"name":"script","version":"0.1.0"}"# + (header.isEmpty ? "" : ",") + header + "}"
        return Data(([first] + lines).map { $0 + "\n" }.joined().utf8)
    }

    // MARK: - Repeated runs

    static let sessions = [
        ("storage.json", "stream.jsonl"), ("memory.json", "captive.jsonl"), ("storage.json", "session.jsonl"),
    ]

    /// The task's acceptance, over the contract fixtures and the scripted session: each run is a
    /// new process of the built program, since Swift orders sets and dictionaries differently in
    /// each process, and that is what could make two runs differ.
    func testRepeatedRunsOfTheProgramWriteTheSameBytes() throws {
        let program = URL(fileURLWithPath: Bundle(for: Self.self).bundlePath)
        let binary = [program.deletingLastPathComponent(), program]
            .map { $0.appendingPathComponent("anchor-replay") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
        let executable = try XCTUnwrap(binary, "anchor-replay is not beside \(program.path)")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("anchor-replay-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, data) in files.contents { try data.write(to: folder.appendingPathComponent(name)) }

        for (graph, stream) in Self.sessions {
            _ = try replay(graph, stream)
            for pass in 1...5 {
                let process = Process()
                process.executableURL = executable
                process.arguments = Self.arguments(graph, stream)
                process.currentDirectoryURL = folder
                process.standardError = FileHandle.nullDevice
                try process.run()
                process.waitUntilExit()
                XCTAssertEqual(process.terminationStatus, 0, stream)
                for output in ["log.jsonl", "widgets.jsonl"] {
                    let url = folder.appendingPathComponent(output)
                    XCTAssertEqual(
                        try Data(contentsOf: url), files.contents[output], "\(stream): \(output), pass \(pass)")
                    try FileManager.default.removeItem(at: url)
                }
            }
        }
    }

    /// The outputs that core/Tests/Replay/check_schema.py checks against C6 and C10 are what the
    /// command writes. `ANCHOR_WRITE_REPLAY_FILES=1 swift test` rewrites them after a deliberate
    /// change. The log's header is compared without the two values that follow the bytes of the
    /// inputs, so that a new key in the configuration does not fail this test.
    func testWritesTheFilesTheSchemaCheckValidates() throws {
        let rewrite = ProcessInfo.processInfo.environment["ANCHOR_WRITE_REPLAY_FILES"] == "1"
        for (graph, stream) in Self.sessions {
            _ = try replay(graph, stream)
            let name = stream.replacingOccurrences(of: ".jsonl", with: "")
            for output in ["log", "widgets"] {
                let url = Self.repo.appendingPathComponent("core/Tests/Replay/\(name).\(output).jsonl")
                let written = try XCTUnwrap(files.contents["\(output).jsonl"])
                if rewrite { try written.write(to: url) }
                XCTAssertEqual(
                    try Self.comparable(Data(contentsOf: url)), try Self.comparable(written),
                    "\(url.lastPathComponent) is not what the replay writes; rewrite it with ANCHOR_WRITE_REPLAY_FILES=1"
                )
            }
        }
    }

    private static func comparable(_ data: Data) throws -> [String] {
        var lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\n")
        for (pattern, name) in [
            (#""config_hash":"[0-9a-f]{64}""#, "config_hash"), (#""session_id":"replay-[0-9a-f]{16}""#, "session_id"),
        ] {
            lines[0] = lines[0].replacingOccurrences(of: pattern, with: name, options: .regularExpression)
        }
        return lines
    }

    // MARK: - The sessions

    /// The contract's storage stream: its frames are too far apart to confirm anything, so the
    /// hazard answer finds no call and is named, and the taps are what the log holds.
    func testTheContractStorageStream() throws {
        let (log, widgets) = try replay("storage.json", "stream.jsonl")
        let result = run(Self.arguments("storage.json", "stream.jsonl"))
        XCTAssertEqual(
            result.errorOutput,
            "stream.jsonl:8: no hazard_clear call is out about battery_connector; answer not used\n")
        XCTAssertEqual(stepsDone(log), ["confirm_replacement skipped"])
        XCTAssertEqual(log.first?["started_at"] as? String, "2026-12-08T10:05:00+05:00")
        XCTAssertEqual(log.last?["outcome"] as? String, "stopped")
        XCTAssertEqual(widgets.first?["step"] as? String, "power_off")
    }

    /// The contract's captive stream: only the tap marks the screw loosened (D20).
    func testTheContractCaptiveStream() throws {
        let (log, _) = try replay("memory.json", "captive.jsonl")
        XCTAssertEqual(stepsDone(log), ["loosen_cover_screws skipped"])
        let screw = (events(log, "step_done").first?["state"] as? Line)?["cover_screw_1"] as? Line
        XCTAssertEqual(screw?["value"] as? String, "loosened")
        XCTAssertEqual(screw?["sources"] as? [String], ["tap"])
    }

    /// The scripted session reaches every module: a whole repair with an attempt to pry the cover
    /// early (dismissed), a wrong tool, lost registration, the battery hazard ended by the VLM's
    /// answer, a change off the graph, a stall, and the cover tried before the battery is back.
    func testTheScriptedSessionReachesEveryModule() throws {
        let (log, widgets) = try replay("storage.json", "session.jsonl")
        let graph = try ProcedureGraph(jsonData: try XCTUnwrap(files.contents["storage.json"]))
        let done = events(log, "step_done").compactMap { $0["step"] as? String }
        XCTAssertEqual(done, graph.steps.map(\.id.rawValue))
        XCTAssertEqual(log.last?["outcome"] as? String, "completed")

        let warnings = events(log, "warning")
        XCTAssertEqual(
            warnings.compactMap { $0["label"] as? String },
            ["out_of_order_attempt", "wrong_execution", "out_of_order_attempt"])
        XCTAssertEqual(warnings.last?["mistake"] as? String, "deletion")
        XCTAssertEqual(warnings.last?["recovery"] as? [String], ["plug_battery"])
        XCTAssertEqual(events(log, "warning_disputed").count, 1)

        // The hazard shows at once and ends only with the VLM's answer (invariants 5 and 6).
        let answered = events(log, "vlm_call").filter { ($0["vlm"] as? Line)?["outcome"] as? String == "answered" }
        XCTAssertEqual(answered.compactMap { $0["t"] as? Double }, [33])
        XCTAssertEqual(events(log, "hazard").compactMap { $0["t"] as? Double }, [28.5])
        XCTAssertEqual(events(log, "hazard_cleared").compactMap { $0["t"] as? Double }, [33])

        let states = Set(widgets.compactMap { $0["screen_state"] as? String })
        XCTAssertEqual(states, ["normal", "corrective", "hazard"])
        let ids = Set(widgets.flatMap { ($0["widgets"] as? [Line] ?? []).compactMap { $0["id"] as? String } })
        XCTAssertTrue(ids.isSuperset(of: ["peel_foot.note", "warning.2.W3", "hazard.battery_live.reminder"]), "\(ids)")
        let times = widgets.compactMap { $0["t"] as? Double }
        XCTAssertEqual(times, times.sorted())
    }

    /// The header names what was replayed, by the hashes of the files themselves.
    func testTheLogHeaderNamesTheInputs() throws {
        let header = try XCTUnwrap(try replay("storage.json", "session.jsonl").log.first)
        XCTAssertEqual(header["config_hash"] as? String, sha256Hex(try XCTUnwrap(files.contents["config.json"])))
        let source = header["replay"] as? Line
        XCTAssertEqual(source?["clip_id"] as? String, "core-09-session")
        XCTAssertEqual(
            source?["observations_hash"] as? String, sha256Hex(try XCTUnwrap(files.contents["session.jsonl"])))
        XCTAssertEqual(header["frames_recorded"] as? Bool, false)
    }

    /// FIPS 180-4's vectors, and the lengths where the padding changes.
    func testSHA256() {
        for (text, hash) in [
            ("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
            ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
            (
                "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
                "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
            ),
            (String(repeating: "a", count: 55), "9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318"),
            (String(repeating: "a", count: 64), "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb"),
        ] {
            XCTAssertEqual(sha256Hex(Data(text.utf8)), hash)
        }
    }

    // MARK: - Dismissal by a warning's id (issue #128, INC-42)

    /// The contract's stream for issue #128: the cover comes off with its screws recorded present,
    /// so the W6 is for a finished change and has no track. The tap names it by the id the card had
    /// in the timeline. The W6 goes, stays gone while the cover is read as off, and is logged as
    /// disputed once; the hazard stays, and the rest of the log is as if no W6 had been named.
    func testAWarningWithNoTrackIsDismissedByTheIDOnScreen() throws {
        let stream = try Self.file("contracts/fixtures/observations/valid/dismiss-by-id.jsonl")
        let outdated = String(decoding: stream, as: UTF8.self)
            .replacingOccurrences(of: #""warning.1""#, with: #""warning.99""#)
        files.contents["outdated.jsonl"] = Data(outdated.utf8)
        files.contents["dismiss.jsonl"] = stream
        func ids(_ snapshot: Line?, _ widgetClass: String) -> [String] {
            (snapshot?["widgets"] as? [Line] ?? []).filter { $0["class"] as? String == widgetClass }
                .compactMap { $0["id"] as? String }
        }

        let kept = try replay("storage.json", "outdated.jsonl")
        let keptLog = try logLines()
        XCTAssertEqual(ids(kept.widgets.last, "W6"), ["warning.1"], "an id that names no warning changes nothing")
        XCTAssertEqual(events(kept.log, "warning_disputed").count, 0)

        let (log, widgets) = try replay("storage.json", "dismiss.jsonl")
        let shown = widgets.filter { ids($0, "W6") == ["warning.1"] }
        XCTAssertEqual(shown.first?["t"] as? Double, 5.5)
        XCTAssertEqual(widgets.last?["t"] as? Double, 7)
        XCTAssertEqual(ids(widgets.last, "W6"), [])
        XCTAssertEqual(ids(widgets.last, "W5"), ["hazard.battery_live"])
        XCTAssertEqual(events(log, "warning").count, 1)
        let disputed = events(log, "warning_disputed")
        XCTAssertEqual(disputed.compactMap { $0["t"] as? Double }, [7])
        XCTAssertEqual(disputed.first?["label"] as? String, "out_of_order")
        XCTAssertEqual(disputed.first?["step"] as? String, "pry_cover")
        XCTAssertEqual(try logLines().filter { !$0.contains("warning_disputed") }, keptLog)
    }

    /// The last replay's log, without its header, which names the stream by its hash.
    private func logLines() throws -> [String] {
        String(decoding: try XCTUnwrap(files.contents["log.jsonl"]), as: UTF8.self)
            .components(separatedBy: "\n").dropFirst().map { $0 }
    }

    // MARK: - Review round 1 on #134

    /// The lines of a clear reading, seen for half a second, longer than `t_conf`. `contact` is a
    /// pry tool's at the cover's edge, by its track.
    func seen(_ t: Double, _ reading: String, contact track: Int? = nil) -> [String] {
        let contact = track.map {
            #"{"track":\#($0),"object":"tool","class":"plastic_pry_tool","class_conf":0.9,"conf":0.8,"#
                + #""region":"edge:front","height_m":0.004,"tip_in":true}"#
        }
        return [
            #"{"type":"frame","t":\#(t),"frame":1,"processed":true,"#
                + #""registration":{"trusted":true,"face":"underside","inliers":9,"error_px":1.4},"#
                + #""readings":[\#(reading)],"contacts":[\#(contact ?? "")]}"#,
            #"{"type":"frame","t":\#(t + 0.5),"frame":2,"processed":false,"ssim":0.97}"#,
        ]
    }

    func reading(_ fact: String, _ kind: String, _ source: String, _ value: String, not other: String) -> String {
        #"{"fact":"\#(fact)","kind":"\#(kind)","sources":["\#(source)"],"#
            + #""scores":{"\#(value)":0.9,"\#(other)":0.05},"hidden":0.0}"#
    }

    /// Taps for the steps up to and with `last`, one a second from 1.
    func done(through last: Int) -> [String] {
        let steps = [
            "power_off", "flip_device", "peel_foot", "remove_screw_1", "remove_screw_2", "remove_screw_3", "pry_cover",
        ]
        return steps.prefix(last).enumerated().map {
            #"{"type":"tap","t":\#($0 + 1),"action":"mark_done","step":"\#($1)"}"#
        }
    }

    func hazardAnswer(_ t: Double, _ value: String) -> String {
        #"{"type":"vlm","t":\#(t),"reason":"hazard_clear","fact":"battery_connector","value":"\#(value)","#
            + #""outcome":"confirmed","confidence":0.9}"#
    }

    /// R1: with two warnings standing, the older W6 does not go back to steps already done.
    func testAnOlderWarningDoesNotShowAStalePath() throws {
        let screwIn = reading("screw_1", "fastener", "crop", "present", not: "absent")
        let screwOut = reading("screw_1", "fastener", "crop", "absent", not: "present")
        files.contents["two.jsonl"] = stream(
            done(through: 3) + seen(5, screwIn, contact: 1) + seen(7, screwOut) + seen(9, screwOut, contact: 2))
        let (_, widgets) = try replay("storage.json", "two.jsonl")
        let fixes = widgets.map { snapshot in
            (snapshot["widgets"] as? [Line] ?? []).filter { $0["class"] as? String == "W6" }
                .compactMap { ($0["content"] as? Line)?["fix"] as? [String] }
        }
        XCTAssertTrue(fixes.contains([["remove_screw_1", "remove_screw_2", "remove_screw_3"]]), "\(fixes)")
        XCTAssertEqual(fixes.last, [["remove_screw_2", "remove_screw_3"]])
    }

    /// R2: an answer the scheduler does not accept is named, not dropped in silence.
    func testAnAnswerOutsideTheAllowedListIsNamed() throws {
        let unplugged = reading("battery_connector", "connector", "change", "unplugged", not: "plugged")
        files.contents["wrong.jsonl"] = stream(done(through: 7) + seen(9, unplugged) + [hazardAnswer(12, "plugged")])
        let result = run(Self.arguments("storage.json", "wrong.jsonl"))
        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(
            result.errorOutput.hasPrefix("wrong.jsonl:11: the hazard_clear answer was not accepted"),
            result.errorOutput)
    }

    /// R3: a call that fell due since the line before is sent before the answer on this line is
    /// matched. Here the off-graph call's cooldown ends between the last frame and the answer.
    func testAnAnswerReachesACallThatFellDueSinceTheLineBefore() throws {
        let card = reading("wifi_card", "component", "depth", "out", not: "seated")
        let unplugged = reading("battery_connector", "connector", "change", "unplugged", not: "plugged")
        files.contents["due.jsonl"] = stream(
            done(through: 7) + seen(8, card) + seen(10, unplugged) + [hazardAnswer(20, "unplugged")])
        let (log, _) = try replay("storage.json", "due.jsonl")
        XCTAssertEqual(run(Self.arguments("storage.json", "due.jsonl")).errorOutput, "")
        XCTAssertEqual(events(log, "hazard_cleared").compactMap { $0["t"] as? Double }, [20])
    }

    /// R4: a write error is status 2, and the usage says that it can leave the log behind.
    func testAWriteErrorIsStatus2() {
        let files = self.files
        let result = ReplayCommand(
            read: { try XCTUnwrap(files.contents[$0]) },
            write: { _, path in if path == "widgets.jsonl" { throw CocoaError(.fileWriteNoPermission) } }
        ).run(Self.arguments("storage.json", "stream.jsonl"))
        XCTAssertEqual(result.status, 2)
        XCTAssertTrue(result.errorOutput.hasPrefix("widgets.jsonl: cannot write"), result.errorOutput)
        XCTAssertTrue(ReplayCommand.usage.contains("a write error can leave the log"))
    }

    // MARK: - What the VLM scheduler asks of the user (INC-43)

    /// The W4 texts of each snapshot whose id has the ending, with the snapshot's time.
    func texts(_ widgets: [Line], ending: String) -> [(t: Double, text: String)] {
        widgets.flatMap { snapshot in
            (snapshot["widgets"] as? [Line] ?? []).filter { ($0["id"] as? String)?.hasSuffix(ending) == true }
                .map {
                    XCTAssertEqual($0["class"] as? String, "W4")
                    return (snapshot["t"] as? Double ?? -1, ($0["content"] as? Line)?["text"] as? String ?? "")
                }
        }
    }

    func confirm(_ t: Double, _ fact: String, _ kind: String, _ value: String) -> String {
        #"{"type":"tap","t":\#(t),"action":"confirm_value","fact":"\#(fact)","kind":"\#(kind)","value":"\#(value)"}"#
    }

    /// A call about the end of the battery hazard that no line answers: the user is asked for a
    /// clearer view, under the hazard banner, until the VLM confirms (5.8.4).
    func testAHazardWithoutAnAnswerAsksToMoveTheCamera() throws {
        let unplugged = reading("battery_connector", "connector", "change", "unplugged", not: "plugged")
        files.contents["camera.jsonl"] = stream(done(through: 7) + seen(9, unplugged) + seen(20, unplugged))
        let (_, widgets) = try replay("storage.json", "camera.jsonl")
        let shown = texts(widgets, ending: ".camera")
        XCTAssertEqual(shown.first?.t, 9.5)
        XCTAssertEqual(shown.first?.text, "Move the camera for a clearer view of: battery connector.")
        XCTAssertEqual(widgets.last?["screen_state"] as? String, "hazard")
        XCTAssertEqual(texts(widgets, ending: ".tap").count, 0, "never a tap for a hazard")
    }

    /// The SSD screw seen out while the battery connector reads neither way: the VERIFY gets no
    /// answer, then no answer again, and the user is asked for a tap. The tap answers the VERIFY but
    /// does not end the hazard (invariant 5).
    func testAVerifyWithoutAnAnswerAsksForATap() throws {
        let screwOut = reading("ssd_screw", "fastener", "crop", "absent", not: "present")
        let hidden =
            #"{"fact":"battery_connector","kind":"connector","sources":["change"],"#
            + #""scores":{"plugged":0.5,"unplugged":0.5},"hidden":0.9}"#
        let lines = seen(9, screwOut + "," + hidden) + seen(16, screwOut + "," + hidden)
        files.contents["tap.jsonl"] = stream(
            done(through: 7) + lines + [confirm(18, "battery_connector", "connector", "unplugged")])
        let (log, widgets) = try replay("storage.json", "tap.jsonl")
        XCTAssertEqual(texts(widgets, ending: ".camera").first?.t, 9.5)
        let tap = texts(widgets, ending: ".tap")
        XCTAssertEqual(tap.first?.t, 16)
        XCTAssertEqual(
            tap.first?.text,
            "The camera cannot confirm this. Check it, then confirm with a tap: battery connector is unplugged.")
        XCTAssertFalse(tap.contains { $0.t >= 18 }, "the tap closes the question")
        XCTAssertEqual(events(log, "hazard_cleared").count, 0)
        XCTAssertEqual(widgets.last?["screen_state"] as? String, "hazard")
    }

    /// The cover pried at with its screws out by taps alone, and no progress for twice the step's 45
    /// seconds: the screws are to be checked (5.7.3), until the cover comes off.
    func testTheSecondStallAsksToCheckTheScrews() throws {
        let on = reading("cover", "cover", "change", "attached", not: "removed")
        let off = reading("cover", "cover", "change", "removed", not: "attached")
        files.contents["stall.jsonl"] = stream(
            done(through: 6) + seen(7, on, contact: 1) + seen(52, on) + seen(97, on) + seen(99, off))
        let (_, widgets) = try replay("storage.json", "stall.jsonl")
        let shown = texts(widgets, ending: ".check")
        XCTAssertEqual(shown.map(\.t), [97])
        XCTAssertEqual(
            shown.first?.text,
            "Still stuck? First check these. Absent: screw 1; screw 2; screw 3, under the rear-left foot.")
        XCTAssertEqual(widgets.last?["step"] as? String, "unplug_battery")

        // A stall that fell due just before a change is over when the screen is next drawn.
        let raised = reading("wifi_card", "component", "depth", "raised", not: "seated")
        files.contents["late.jsonl"] = stream(
            done(through: 6) + seen(7, on, contact: 1) + seen(52, on)
                + seen(95.7, raised))
        XCTAssertEqual(texts(try replay("storage.json", "late.jsonl").widgets, ending: ".check").count, 0)
    }

    // MARK: - Refusals

    func testWrongUseIsStatus2() {
        let good = Self.arguments("storage.json", "stream.jsonl")
        for (arguments, problem) in [
            ([], "--graph is missing"), (Array(good.dropLast(2)), "--widgets is missing"),
            (Array(good.dropLast()), "--widgets needs a file"), (good + ["--speed", "2"], "unknown argument --speed"),
            (good + ["--log", "x"], "--log given twice"),
        ] {
            let result = run(arguments)
            XCTAssertEqual(result.status, 2)
            XCTAssertTrue(result.errorOutput.contains(problem), result.errorOutput)
        }
        let absent = run(Self.arguments("storage.json", "absent.jsonl"))
        XCTAssertEqual(absent, .init(status: 2, errorOutput: "absent.jsonl: cannot read\n"))
        XCTAssertEqual(run(["--help"]), .init(status: 0, output: ReplayCommand.usage))
    }

    /// Only a validated graph guides (AGENTS.md invariant 4).
    func testAGraphThatFailsTheValidatorIsNotReplayed() throws {
        var graph = try XCTUnwrap(
            JSONSerialization.jsonObject(with: try XCTUnwrap(files.contents["storage.json"])) as? Line)
        graph["hazard_rules"] = [Any]()
        files.contents["broken.json"] = try JSONSerialization.data(withJSONObject: graph)
        let result = run(Self.arguments("broken.json", "stream.jsonl"))
        XCTAssertEqual(result.status, 1)
        XCTAssertTrue(result.errorOutput.hasPrefix("broken.json: "), result.errorOutput)
        XCTAssertNil(files.contents["log.jsonl"])
    }

    /// Each refused stream names its line, and nothing is written.
    func testARefusedStreamNamesItsLineAndWritesNothing() throws {
        func tap(_ t: Double, _ step: String) -> String {
            #"{"type":"tap","t":\#(t),"action":"mark_done","step":"\#(step)"}"#
        }
        func version(_ version: String) -> Data {
            let old = #""schema_version":"0.1.0""#
            let new = #""schema_version":"\#(version)""#
            return Data(String(decoding: stream([]), as: UTF8.self).replacingOccurrences(of: old, with: new).utf8)
        }
        for (name, data, place) in [
            ("another graph's", try XCTUnwrap(files.contents["captive.jsonl"]), ":1: read against graph"),
            ("no created_at", stream([], header: ""), ":1: no created_at"),
            ("another version's", version("0.3.0"), ":1: C2 0.3.0 is not"),
            ("an empty dismissal", stream([#"{"type":"tap","t":1,"action":"dismiss_warning"}"#]), ":2: not a C2 line"),
            ("not JSON", stream([tap(1, "power_off"), "{"]), ":3: not a C2 line"),
            ("an unknown type", stream([#"{"type":"note","t":1}"#]), ":2: not a C2 line"),
            ("time going back", stream([tap(2, "power_off"), tap(1, "flip_device")]), ":3: refused"),
            ("an unknown step", stream([tap(1, "no_such_step")]), ":2: refused"),
            ("empty", Data(), ":1: not a C2 line"),
        ] {
            files.contents["bad.jsonl"] = data
            let result = run(Self.arguments("storage.json", "bad.jsonl"))
            XCTAssertEqual(result.status, 1, name)
            XCTAssertTrue(result.errorOutput.hasPrefix("bad.jsonl" + place), "\(name): \(result.errorOutput)")
            XCTAssertNil(files.contents["log.jsonl"], name)
        }
    }

    func testAConfigurationWithoutASettingIsRefused() {
        files.contents["empty.json"] = Data("{}".utf8)
        XCTAssertEqual(run(Self.arguments("storage.json", "stream.jsonl", config: "empty.json")).status, 1)
    }
}
