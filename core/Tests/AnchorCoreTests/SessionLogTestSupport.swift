import Foundation
import XCTest

@testable import AnchorCore

/// The sessions the session log tests write, and the files that hold them.
enum LogSessions {
    typealias Event = SessionLog.Event
    typealias Entry = SessionLog.StateEntry

    /// The writer's output for each session, checked into `core/Tests/SessionLog/` and
    /// validated there against `contracts/log.schema.json` by `check_schema.py`.
    static func written() throws -> [(name: String, data: Data)] {
        [
            ("fixture-session", try SessionLog.document(header: fixtureHeader, events: fixtureEvents)),
            ("captive-screws", try SessionLog.document(header: captiveHeader, events: captiveEvents)),
            ("coverage", try SessionLog.document(header: try coverageHeader(), events: coverageEvents)),
        ]
    }

    static let folder = "core/Tests/SessionLog"

    // MARK: contracts/fixtures/log/valid/fixture-session.jsonl, line by line

    static let fixtureHeader = SessionLog.Header(
        sessionID: "s7f3k2q9", modelID: "FIXTURE-1000", task: .replaceStorage,
        graphID: "fixture-1000-replace_storage-v1",
        // The C1 fixture graph of this id says hand_reviewed false (INC-36).
        graph: .init(method: .vlm, handReviewed: true, confidence: .normal),
        startedAt: "2026-12-08T14:02:11+05:00", framesRecorded: false,
        configHash: String(repeating: "0", count: 63) + "1",
        app: .init(version: "0.1.0", build: "17", device: "iPhone14,3"), replay: nil)

    static let fixtureEvents: [Event] = [
        Event(
            .sessionStart, t: 0, step: StepID("power_off"), group: 1,
            state: [
                FactID("power"): Entry(.on, .assumed, confidence: 1),
                FactID("battery_connector"): Entry(.plugged, .assumed, confidence: 1),
                FactID("cover"): Entry(.attached, .observed, confidence: 0.93, sources: [.change]),
            ]),
        Event(.stepShown, t: 0.1, step: StepID("power_off"), group: 1, widget: .w4),
        Event(
            .stepDone, t: 6.4, step: StepID("power_off"),
            state: [FactID("power"): Entry(.off, .observed, confidence: 1, sources: [.tap])],
            label: .expected),
        Event(
            .stateChange, t: 412.7, step: StepID("unplug_battery"),
            state: [FactID("cover"): Entry(.removed, .observed, confidence: 0.88, sources: [.change, .contact])]),
        Event(
            .hazard, t: 412.7, step: StepID("unplug_battery"), widget: .w5, rule: HazardRuleID("battery_live"),
            override: true,
            text: "Battery connected: unplug it before touching anything inside."),
        Event(.question, t: 430.2, text: "Which way does the connector come out?"),
        Event(
            .vlmCall, t: 431,
            vlm: .init(
                reason: .userQuestion, provider: "mock", model: "mock-vlm", promptVersion: "user_question-0.1.0",
                latencyMS: 1810, outcome: .answered, requestID: "req-0011", image: .frame,
                tokens: .init(input: 1450, output: 60))),
        Event(
            .warning, t: 440.5, step: StepID("unplug_battery"), label: .outOfOrderAttempt,
            recovery: [StepID("unplug_battery")],
            widget: .w6, confidence: 0.41, text: "Stop: unplug the battery first."),
        Event(.warningDisputed, t: 442, step: StepID("unplug_battery"), label: .outOfOrderAttempt, widget: .w6),
        Event(
            .vlmCall, t: 455.3,
            vlm: .init(
                reason: .hazardClear, provider: "mock", model: "mock-vlm", promptVersion: "hazard_clear-0.1.0",
                latencyMS: 2140, outcome: .answered, requestID: "req-0007", image: .crops,
                facts: [FactID("battery_connector")],
                results: [
                    .init(fact: FactID("battery_connector"), value: .unplugged, result: .confirmed, confidence: 0.86)
                ],
                tokens: .init(input: 980, output: 40))),
        Event(
            .stepDone, t: 457.5, step: StepID("unplug_battery"),
            state: [
                FactID("battery_connector"): Entry(.unplugged, .observed, confidence: 0.86, sources: [.change, .vlm])
            ],
            label: .expected),
        Event(.hazardCleared, t: 457.5, rule: HazardRuleID("battery_live")),
        Event(.sessionEnd, t: 1520, outcome: .completed),
    ]

    // MARK: contracts/fixtures/log/valid/captive-screws.jsonl

    static let captiveHeader = SessionLog.Header(
        sessionID: "s2k8m4x1", modelID: "FIXTURE-2000", task: .replaceMemory, graphID: "fixture-2000-replace_memory-v1",
        graph: .init(method: .vlm, handReviewed: true, confidence: .normal),
        startedAt: "2026-12-08T14:02:11+05:00", framesRecorded: false,
        configHash: String(repeating: "0", count: 63) + "1",
        app: .init(version: "0.1.0", build: "17", device: "iPhone14,3"), replay: nil)

    static let captiveEvents: [Event] = [
        Event(
            .sessionStart, t: 0, step: StepID("power_off"), group: 1,
            state: [FactID("cover_screw_1"): Entry(.present, .observed, confidence: 0.9, sources: [.crop])]),
        Event(
            .stepDone, t: 40, step: StepID("loosen_cover_screws"),
            state: [FactID("cover_screw_1"): Entry(.loosened, .observed, confidence: 1, sources: [.tap])],
            label: .expected),
    ]

    // MARK: Every field of C6 and every value of its closed lists, through the writer

    /// A replayed session on the C1 fixture graph, with every optional header field.
    static func coverageHeader() throws -> SessionLog.Header {
        let graph = try ProcedureGraph(jsonData: Data(contentsOf: Repo.url(Repo.storageFixture)))
        return SessionLog.Header(
            sessionID: "replay_laptop1-clean-01", graph: graph,
            startedAt: SessionLog.timestamp(
                Date(timeIntervalSince1970: 1_796_720_531), in: TimeZone(secondsFromGMT: 18_000)!),
            framesRecorded: false, configHash: String(repeating: "ab", count: 32),
            app: .init(version: "0.1.0", build: "42", device: "iPhone14,3"),
            replay: .init(clipID: "laptop1-clean-01", observationsHash: String(repeating: "c", count: 64)))
    }

    /// Not a realistic session: it uses every field, and every value of every closed list
    /// but the session outcome (one per log), with each source on a fact kind C9 maps it to.
    static let coverageEvents: [Event] = {
        var events: [Event] = [
            Event(
                .sessionStart, t: 0, step: StepID("power_off"), group: 1,
                state: [
                    FactID("power"): Entry(.on, .assumed, confidence: 1),
                    FactID("battery_connector"): Entry(.plugged, .assumed, confidence: 1),
                    FactID("cover"): Entry(.attached, .observed, confidence: 0.93, sources: [.change]),
                ]),
            Event(.stepShown, t: 0.1, step: StepID("power_off"), group: 1, widget: .w4, text: "Turn the laptop off."),
            Event(
                .stepDone, t: 6.4, step: StepID("power_off"),
                state: [FactID("power"): Entry(.off, .observed, confidence: 1, sources: [.tap])],
                label: .expected),
            Event(
                .stateChange, t: 30, step: StepID("remove_screw_2"),
                state: [
                    FactID("orientation"): Entry(.undersideUp, .observed, confidence: 0.97, sources: [.vlm]),
                    FactID("foot_rear_left"): Entry(.peeled, .observed, confidence: 0.8, sources: [.change, .contact]),
                    FactID("screw_1"): Entry(.absent, .inferred, confidence: 0.7, sources: [.tray]),
                    FactID("screw_2"): Entry(.absent, .observed, confidence: 0.91, sources: [.detector, .crop]),
                    FactID("ssd"): Entry(.raised, .observed, confidence: 0.64, sources: [.depth]),
                    FactID("pending_fixes"): Entry(.noFixes, .assumed, confidence: 1),
                ]),
            Event(
                .warning, t: 31, step: StepID("remove_screw_2"), group: 4, label: .outOfOrder, mistake: .transposition,
                recovery: [StepID("refit_screw_2"), StepID("remove_screw_1")], widget: .w6, confidence: 0.62,
                text: "Remove screw 1 first."),
            Event(.warningDisputed, t: 32.5, step: StepID("remove_screw_2"), group: 4, label: .outOfOrder, widget: .w6),
            Event(
                .hazard, t: 40, step: StepID("pry_cover"), widget: .w5, rule: HazardRuleID("battery_live"),
                override: false, confidence: 0.72,
                text: "Battery connected: unplug it before touching anything inside."),
            Event(.graphBuilt, t: 41, graphID: "fixture-1000-replace_storage-v2"),
            Event(
                .question, t: 42,
                text: "Which way?\nLeft\u{2028}or\u{2029}right\u{85}/ é \"quoted\" \\ \u{1F527}"),
        ]
        let widgets: [WidgetClass] = [.w1, .w2, .w3]
        for (index, widget) in widgets.enumerated() {
            events.append(Event(.stepShown, t: 50 + Double(index), step: StepID("pry_cover"), group: 5, widget: widget))
        }
        for (index, label) in SessionLog.Label.allCases.enumerated() {
            events.append(Event(.stepDone, t: 60 + Double(index), step: StepID("pry_cover"), label: label))
        }
        for (index, mistake) in SessionLog.MistakeKind.allCases.enumerated() {
            events.append(
                Event(
                    .warning, t: 80 + Double(index), step: StepID("remove_ssd"), label: .wrongExecution,
                    mistake: mistake,
                    widget: .w6))
        }
        let calls: [SessionLog.VLMCall] = [
            .init(
                reason: .verify, provider: "mock", model: "mock-vlm", promptVersion: "verify-0.1.0", latencyMS: 912.5,
                outcome: .answered, requestID: "req-1", image: .crops, facts: [FactID("screw_1"), FactID("screw_3")],
                results: [
                    .init(fact: FactID("screw_1"), value: .absent, result: .confirmed, confidence: 0.91),
                    .init(fact: FactID("screw_3"), value: .absent, result: .rejected, confidence: 0.3),
                ],
                tokens: .init(input: 900, output: 35)),
            .init(
                reason: .hazardClear, provider: "mock", model: "mock-vlm", promptVersion: "hazard_clear-0.1.0",
                latencyMS: 2140, outcome: .answered, image: .crops, facts: [FactID("battery_connector")],
                results: [
                    .init(fact: FactID("battery_connector"), value: .unplugged, result: .confirmed, confidence: 0.86)
                ]),
            .init(
                reason: .fineState, provider: "mock", model: "mock-vlm", promptVersion: "fine_state-0.1.0",
                latencyMS: 1500, outcome: .inconclusive, image: .crops, facts: [FactID("ssd")],
                results: [.init(fact: FactID("ssd"), value: .raised, result: .inconclusive, confidence: 0.2)]),
            .init(
                reason: .offGraph, provider: "mock", model: "mock-vlm", promptVersion: "off_graph-0.1.0",
                latencyMS: 2400,
                outcome: .answered, image: .frame, mistake: .substitution),
            .init(
                reason: .noRecoveryPath, provider: "mock", model: "mock-vlm", promptVersion: "no_recovery_path-0.1.0",
                latencyMS: 8000, outcome: .timedOut),
            .init(
                reason: .secondStall, provider: "mock", model: "mock-vlm", promptVersion: "second_stall-0.1.0",
                latencyMS: 120, outcome: .refused, image: .frame),
            .init(
                reason: .heartbeat, provider: "mock", model: "mock-vlm", promptVersion: "heartbeat-0.1.0", latencyMS: 0,
                outcome: .answered, image: .noImage, tokens: .init(input: 0, output: 0)),
            .init(
                reason: .userQuestion, provider: "mock", model: "mock-vlm", promptVersion: "user_question-0.1.0",
                latencyMS: 1810, outcome: .answered, image: .frame),
        ]
        for (index, call) in calls.enumerated() {
            events.append(Event(.vlmCall, t: 100 + Double(index), vlm: call))
        }
        events += [
            Event(.hazardCleared, t: 110, rule: HazardRuleID("battery_live")),
            Event(.sessionEnd, t: 110, outcome: .aborted),
        ]
        return events
    }()
}

/// The rules of `contracts/fixtures/log/invalid.yaml` and the place each must fail, read
/// as text: the tests have no YAML reader, and each case has one `rule` and one `expect`
/// line.
func invalidLogCases() throws -> [String: String] {
    let text = try String(contentsOf: Repo.url("contracts/fixtures/log/invalid.yaml"), encoding: .utf8)
    var cases: [String: String] = [:]
    var rule: String?
    for line in text.split(whereSeparator: \.isNewline) {
        if line.hasPrefix("- rule: ") {
            rule = String(line.dropFirst("- rule: ".count))
        } else if line.hasPrefix("  expect: "), let current = rule {
            cases[current] = String(line.dropFirst("  expect: ".count))
        }
    }
    return cases
}

/// The keys of an encodable value's top-level JSON object.
func encodedKeys(_ value: some Encodable) throws -> Set<String> {
    try JSON(data: JSONEncoder().encode(value)).keys
}
