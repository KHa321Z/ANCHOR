import Foundation
import XCTest

@testable import AnchorCore
@testable import AnchorReplay

// The scenario suite's script and what a test reads back (CORE-10). A scenario is a short list of
// what the user does and the camera sees; the replay runs it end to end with the repository's
// configuration, so no threshold is written here.

/// A session written as events, one after another on one clock (contract C2).
struct Script {
    let graph: ProcedureGraph
    /// The time of the last line, for looking at the screen as it then stood.
    private(set) var now = 0.0
    private var lines: [[String: Any]] = []
    private var track = 0

    init(_ graph: ProcedureGraph) { self.graph = graph }

    /// Mark done on each step, one tap a second.
    mutating func taps(_ steps: String...) { taps(steps) }

    mutating func taps(_ steps: [String]) {
        for step in steps { add(["type": "tap", "action": "mark_done", "step": step], after: 1) }
    }

    /// Nothing happens for a while.
    mutating func waits(_ seconds: Double) { now += seconds }

    /// The camera reads one part clearly for a second, longer than `t_conf`, with no hand near.
    mutating func sees(_ fact: String, _ value: String) throws {
        let kind = try XCTUnwrap(graph.facts.first { $0.id.rawValue == fact }, fact).kind
        // C2 has no reading for a loosened captive screw or a released cover.
        let read = kind.values.filter { $0 != .loosened && !(kind == .cover && $0 == .released) }
        let scores = read.map { ($0.rawValue, $0.rawValue == value ? 0.9 : 0.05) }
        frames(
            readings: [
                [
                    "fact": fact, "kind": kind.rawValue, "sources": [kind == .fastener ? "crop" : "change"],
                    "scores": Dictionary(uniqueKeysWithValues: scores), "hidden": 0.0,
                ]
            ])
    }

    /// A hand, or a tool of the given detector class, stays on a region for a second, longer than
    /// `min_time`. The next thing the camera sees shows it gone.
    mutating func touches(_ region: String, with tool: String? = nil) {
        track += 1
        var contact: [String: Any] = ["track": track, "region": region, "conf": 0.9, "height_m": 0.004]
        contact["object"] = tool == nil ? "hand" : "tool"
        if let tool { contact.merge(["class": tool, "class_conf": 0.9, "tip_in": true]) { $1 } }
        if tool == nil { contact["overlap"] = 0.6 }
        frames(contacts: [contact])
    }

    /// The VLM's answer about one fact, after any cooldown has passed.
    mutating func vlm(_ reason: String, _ fact: String, _ value: String, _ outcome: String) {
        var line: [String: Any] = ["type": "vlm", "reason": reason, "fact": fact, "value": value, "outcome": outcome]
        if outcome == "confirmed" || outcome == "rejected" { line["confidence"] = 0.9 }
        add(line, after: 10)
    }

    /// The battery is seen unplugged, and the VLM confirms it (report 5.9.1).
    mutating func unplugsTheBattery() throws {
        try sees("battery_connector", "unplugged")
        vlm("hazard_clear", "battery_connector", "unplugged", "confirmed")
    }

    private mutating func frames(readings: [[String: Any]] = [], contacts: [[String: Any]] = []) {
        let registration: [String: Any] = ["trusted": true, "face": "underside", "inliers": 9, "error_px": 1.4]
        add(
            [
                "type": "frame", "frame": lines.count, "processed": true, "registration": registration,
                "readings": readings, "contacts": contacts,
            ], after: 1)
        add(["type": "frame", "frame": lines.count, "processed": false, "ssim": 0.97], after: 1)
    }

    private mutating func add(_ line: [String: Any], after seconds: Double) {
        now += seconds
        lines.append(line.merging(["t": now]) { $1 })
    }

    /// The stream as `anchor-replay` reads it.
    func stream() throws -> Data {
        let header: [String: Any] = [
            "type": "header", "schema_version": "0.1.0", "clip_id": "scenario", "graph_id": graph.graphID,
            "created_at": "2026-12-22T10:00:00+05:00", "producer": ["name": "script", "version": "0.1.0"],
        ]
        return try ([header] + lines).reduce(into: Data()) {
            $0 += try JSONSerialization.data(withJSONObject: $1, options: .sortedKeys) + Data("\n".utf8)
        }
    }

    /// Replays the script from its first line to its last. Every VLM answer in it must be used.
    func replay(file: StaticString = #filePath, line: UInt = #line) throws -> Session {
        let config = try ReplayCommandTests.file("config/anchor.default.json")
        let assets = try ReplayCommandTests.file("contracts/fixtures/asset-manifest/valid/fixture-manifest.json")
        let output = try ReplaySession.run(
            graph: ValidatedGraph(graph), stream: ObservationStream(jsonLines: stream()),
            setup: ReplaySession.Setup(config: config, assets: assets),
            header: SessionLog.Header(
                sessionID: "scenario", graph: graph, startedAt: "2026-12-22T10:00:00+05:00", framesRecorded: false,
                configHash: sha256Hex(config), app: SessionLog.Header.App(version: AnchorCoreInfo.version)))
        XCTAssertEqual(output.unused, [], file: file, line: line)
        return Session(
            goal: graph.goal, log: try ReplayCommandTests.lines(output.log),
            widgets: try ReplayCommandTests.lines(output.widgets))
    }
}

/// What a replay left behind: the session log (C6) and the widget timeline.
struct Session {
    typealias Line = [String: Any]

    let goal: Condition
    let log: [Line]
    let widgets: [Line]

    // MARK: - The log

    /// The labels in order, as `<step> <label>`, with `hazard` and `hazard_cleared` where they fell.
    var story: [String] {
        log.compactMap { event in
            let type = event["type"] as? String ?? ""
            if type == "hazard" || type == "hazard_cleared" { return type }
            guard type == "step_done" || type == "state_change", let label = event["label"] as? String else {
                return nil
            }
            return [event["step"] as? String, label].compactMap { $0 }.joined(separator: " ")
        }
    }

    /// The story from its first entry equal to `start`, for a scenario that begins mid-repair.
    func story(from start: String) -> [String] { Array(story.drop { $0 != start }) }

    /// Each W6 as it first showed: `<label> <mistake> <step>: <the steps of its fix>`.
    var warnings: [String] {
        log.filter { $0["type"] as? String == "warning" }.map { event in
            let what = ["label", "mistake", "step"].compactMap { event[$0] as? String }.joined(separator: " ")
            return "\(what): \((event["recovery"] as? [String] ?? []).joined(separator: " "))"
        }
    }

    /// The outcomes of the VLM calls, by reason. The heartbeat is left out: it only follows the clock.
    var calls: [String: [String]] {
        log.compactMap { $0["vlm"] as? Line }.reduce(into: [:]) { calls, call in
            guard let reason = call["reason"] as? String, reason != "heartbeat" else { return }
            calls[reason, default: []].append(call["outcome"] as? String ?? "")
        }
    }

    /// The value the log last gave a fact.
    func value(_ fact: String) -> String? {
        log.compactMap { (($0["state"] as? Line)?[fact] as? Line)?["value"] as? String }.last
    }

    /// The session ended with every step done, and the device is in the graph's goal state.
    func assertCompleted(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(log.last?["outcome"] as? String, "completed", file: file, line: line)
        for (fact, values) in goal {
            let value = value(fact.rawValue)
            XCTAssertTrue(
                values.contains { $0.rawValue == value }, "\(fact) is \(value ?? "nil")", file: file, line: line)
        }
    }

    // MARK: - The screen

    /// The screen as it stood at a time.
    func screen(at t: Double) -> Screen {
        Screen(snapshot: widgets.last { ($0["t"] as? Double ?? 0) <= t } ?? [:])
    }

    struct Screen {
        let snapshot: Line

        /// The step the user is asked for: the recovery path's next one, otherwise the plan's.
        var step: String? { snapshot["step"] as? String }
        /// The battery rule's warning (W5), not a step's own hazard note.
        var hazard: Bool { contents("W5", origin: "hazard_rule").count == 1 }
        /// The corrective card (W6), if one stands.
        var warning: Line? { contents("W6").first }
        var damageToCheck: [String]? { warning?["check_damage"] as? [String] }
        /// The tool shown in place of the wrong one (W3).
        var rightTool: String? { contents("W3").first { $0["wrong_tool"] != nil }?["tool"] as? String }
        /// The kinds of text on screen (W4), such as the pending list or the refit reminder.
        var texts: [String] { contents("W4").compactMap { $0["kind"] as? String } }
        var pending: [String] { contents("W4").flatMap { $0["pending"] as? [String] ?? [] } }

        private func contents(_ widgetClass: String, origin: String? = nil) -> [Line] {
            (snapshot["widgets"] as? [Line] ?? []).filter {
                $0["class"] as? String == widgetClass && (origin == nil || $0["origin"] as? String == origin)
            }.compactMap { $0["content"] as? Line }
        }
    }
}

// MARK: - Graphs

enum ScenarioGraph {
    /// The contract's storage repair (C1 fixture): one foot, three cover screws, the battery, the SSD.
    static func storage() throws -> ProcedureGraph {
        try ProcedureGraph(
            jsonData: ReplayCommandTests.file("contracts/fixtures/graph/valid/fixture-storage.json"))
    }

    /// The storage repair with its access and swap steps changed, and the reassembly and the safety
    /// structure built again by code (CORE-02, INC-34's default reading).
    static func rebuilt(_ change: (inout ProcedureGraph) throws -> Void = { _ in }) throws -> ProcedureGraph {
        var graph = try storage()
        graph.steps.removeAll { $0.phase == .reassembly }
        graph.hazardRules = []
        try change(&graph)
        graph.plan = Array(Set(graph.steps.map(\.group))).sorted()
        return try ValidatedGraph(graph.addingStructure()).graph
    }

    /// With a charger cable, unplugged just before the cover screws. No resource makes it a hard
    /// precondition of the screws.
    static func withCable() throws -> ProcedureGraph {
        try rebuilt { graph in
            var cable = try XCTUnwrap(graph.facts.first { $0.id == FactID("screw_1") })
            (cable.id, cable.kind, cable.name) = (FactID("cable"), .cable, "charger cable")
            (cable.initial, cable.fastener) = (.plugged, nil)
            graph.facts.append(cable)
            for index in graph.steps.indices where graph.steps[index].group > 3 { graph.steps[index].group += 1 }
            let place = try XCTUnwrap(graph.steps.firstIndex { $0.id == StepID("remove_screw_1") })
            var unplug = graph.steps[place]
            (unplug.id, unplug.type, unplug.target) = (StepID("unplug_cable"), .unplugCable, cable.id)
            (unplug.text, unplug.group, unplug.reversal) = ("Unplug the charger.", 4, StepID("plug_cable"))
            (unplug.pre, unplug.eff) = ([cable.id: [.plugged]], [cable.id: .unplugged])
            (unplug.tool, unplug.engagementCue, unplug.widgets) = (nil, nil, [])
            (unplug.motion, unplug.motionSpec, unplug.completionCue) = ("", [], "")
            graph.steps.insert(unplug, at: place)
        }
    }

    /// With this many cover screws in place of three, none hidden: real covers have eight to twelve.
    static func withCoverScrews(_ count: Int) throws -> ProcedureGraph {
        try rebuilt { graph in
            let fact = try XCTUnwrap(graph.facts.first { $0.id == FactID("screw_1") })
            let place = try XCTUnwrap(graph.steps.firstIndex { $0.id == StepID("remove_screw_1") })
            let pry = try XCTUnwrap(graph.steps.firstIndex { $0.type == .pryCover })
            for number in 4...count {
                var (screw, remove) = (fact, graph.steps[place])
                screw.id = FactID("screw_\(number)")
                screw.name = "screw \(number)"
                graph.facts.append(screw)
                remove.id = StepID("remove_screw_\(number)")
                remove.target = screw.id
                (remove.pre, remove.eff) = ([screw.id: [.present]], [screw.id: .absent])
                remove.reversal = StepID("refit_screw_\(number)")
                remove.engagementCue?.region = .slot(screw.id)
                graph.steps.insert(remove, at: place + number - 1)
                graph.steps[pry + number - 3].pre[screw.id] = [.absent]
            }
        }
    }
}
