import Foundation
import XCTest

@testable import AnchorCore

/// The gate's inputs against the contracts: C2 observation frames and C3 settings.
final class GateContractTests: XCTestCase {
    private func lines(_ path: String) throws -> [Data] {
        let text = try String(contentsOf: repoRoot.appendingPathComponent(path), encoding: .utf8)
        return text.split(whereSeparator: \.isNewline).map { Data($0.utf8) }
    }

    private struct LineType: Decodable { let type: String }

    /// Every frame line of the valid C2 fixtures decodes and runs through the gate.
    func testValidC2FixtureFramesRunThroughTheGate() throws {
        let state: [String: Gate.Recorded] = [
            "screw_1": .init("present", .observed), "screw_2": .init("present", .observed),
            "cover": .init("attached", .observed), "battery_connector": .init("plugged", .assumed),
        ]
        var outputs: [Double: Gate.Output] = [:]
        for path in ["fixture-stream.jsonl", "captive-screws.jsonl"] {
            var gate = Gate(settings: try settings())
            for line in try lines("contracts/fixtures/observations/valid/" + path) {
                guard try JSONDecoder().decode(LineType.self, from: line).type == "frame" else { continue }
                let frame = try JSONDecoder().decode(Gate.Frame.self, from: line)
                outputs[frame.t] = try gate.step(frame, state: state)
            }
        }
        XCTAssertEqual(outputs.keys.sorted(), [10.0, 10.033, 14.2, 15.0, 92.0])
        XCTAssertEqual(outputs[14.2]?.unknown, ["screw_2"], "a slot 85% hidden is unknown, not absent")
        XCTAssertEqual(outputs[15.0]?.unknown, state.keys.sorted(), "registration not trusted")
        XCTAssertTrue(
            outputs.values.allSatisfy { $0.changes.isEmpty && $0.contacts.isEmpty }, "single frames decide nothing")
    }

    func testDecodingRejectsWhatC2Rejects() throws {
        let reading =
            #"{"fact": "screw_1", "kind": "fastener", "sources": ["crop"], "scores": {"present": 0.9, "absent": 0.05}, "hidden": 0.0}"#
        let rows: [(String, String, Gate.InputError?)] = [
            ("not a frame", #"{"type": "tap", "t": 1, "action": "mark_done", "step": "a"}"#, .notAFrame(type: "tap")),
            (
                "skipped frame with readings",
                #"{"type": "frame", "t": 1, "frame": 3, "processed": false, "readings": []}"#,
                .skippedFrameCarries(field: "readings")
            ),
            (
                "skipped frame with a tray count",
                #"{"type": "frame", "t": 1, "frame": 3, "processed": false, "tray": {"count": 2, "conf": 0.9}}"#,
                .skippedFrameCarries(field: "tray")
            ),
            (
                "processed frame without contacts",
                #"{"type": "frame", "t": 1, "frame": 3, "processed": true, "registration": {"trusted": true}, "readings": []}"#,
                .processedFrameLacks(field: "contacts")
            ),
            (
                "score above 1", reading.replacingOccurrences(of: "0.9", with: "1.2"),
                .notAScore(field: "scores.present", value: 1.2)
            ),
            (
                "negative hidden share", reading.replacingOccurrences(of: "\"hidden\": 0.0", with: "\"hidden\": -0.1"),
                .notAScore(field: "hidden", value: -0.1)
            ),
            ("no sources", reading.replacingOccurrences(of: #"["crop"]"#, with: "[]"), .noSources(fact: "screw_1")),
            (
                "unknown contact object",
                #"{"track": 1, "object": "foot", "conf": 0.5, "region": "edge:front", "height_m": 0}"#,
                .unknownContactObject("foot")
            ),
            (
                "tool contact without its class",
                #"{"track": 1, "object": "tool", "conf": 0.5, "region": "edge:front", "height_m": 0}"#,
                nil
            ),
        ]
        func decode(_ json: String) throws {
            let data = Data(json.utf8)
            if json.contains("\"fact\"") {
                _ = try JSONDecoder().decode(Gate.Reading.self, from: data)
            } else if json.contains("\"track\"") {
                _ = try JSONDecoder().decode(Gate.Contact.self, from: data)
            } else {
                _ = try JSONDecoder().decode(Gate.Frame.self, from: data)
            }
        }
        for (name, json, expected) in rows {
            XCTAssertThrowsError(try decode(json), name) { error in
                if let expected { XCTAssertEqual(error as? Gate.InputError, expected, name) }
            }
        }
    }

    /// The gate reads its settings by the report's names; the values come from the file.
    func testSettingsComeFromTheDefaultConfiguration() throws {
        let data = try Data(contentsOf: repoRoot.appendingPathComponent("config/anchor.default.json"))
        let loaded = try JSONDecoder().decode(Gate.Settings.self, from: data)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let keys: [(String, Double)] = [
            ("c_high", loaded.cHigh), ("c_low", loaded.cLow), ("occ_share", loaded.occShare),
            ("touch_share", loaded.touchShare), ("h_touch", loaded.hTouch), ("t_conf", loaded.tConf),
            ("min_time", loaded.minTime),
        ]
        for (key, value) in keys { XCTAssertEqual(json[key] as? Double, value, key) }
        let core = try XCTUnwrap(json["core"] as? [String: Any])
        XCTAssertEqual(core["unknown_frame"] as? String, loaded.unknownFrame.rawValue)
        XCTAssertEqual(core["unobserved_agreement"] as? String, loaded.unobservedAgreement.rawValue)
        XCTAssertEqual(core["contact_onset"] as? String, loaded.contactOnset.rawValue)

        func fixture(_ name: String) throws -> Gate.Settings {
            let url = repoRoot.appendingPathComponent("contracts/fixtures/config/valid/\(name).json")
            return try JSONDecoder().decode(Gate.Settings.self, from: try Data(contentsOf: url))
        }
        XCTAssertEqual(try fixture("pauses-run-partial-matching").unknownFrame, .pausesRun)
        // A 0.1.0 file has neither INC-33 key; the defaults hold (C3 0.1.1, optional keys).
        XCTAssertEqual(try fixture("pauses-run-partial-matching").unobservedAgreement, .endsRun)
        XCTAssertEqual(try fixture("pauses-run-partial-matching").contactOnset, .restartsOnAbsence)
        XCTAssertEqual(try fixture("gate-options-alternatives").unobservedAgreement, .sendsChange)
        XCTAssertEqual(try fixture("gate-options-alternatives").contactOnset, .keepsStart)
    }

    func testSettingsRejectWhatC3Rejects() throws {
        let base = try settings()
        func make(cHigh: Double = base.cHigh, cLow: Double = base.cLow, tConf: Double = base.tConf) throws
            -> Gate.Settings
        {
            try Gate.Settings(
                cHigh: cHigh, cLow: cLow, occShare: base.occShare, touchShare: base.touchShare, hTouch: base.hTouch,
                tConf: tConf, minTime: base.minTime, unknownFrame: base.unknownFrame
            )
        }
        XCTAssertThrowsError(try make(cLow: 0.6)) {
            XCTAssertEqual($0 as? Gate.SettingsError, .cLowNotBelowCHigh(cLow: 0.6, cHigh: 0.6))
        }
        XCTAssertThrowsError(try make(cHigh: 1.5)) {
            XCTAssertEqual($0 as? Gate.SettingsError, .outOfRange(name: "c_high", value: 1.5))
        }
        XCTAssertThrowsError(try make(tConf: 0)) {
            XCTAssertEqual($0 as? Gate.SettingsError, .outOfRange(name: "t_conf", value: 0))
        }
        let file =
            #"{"c_high": 0.6, "c_low": 0.3, "occ_share": 0.5, "touch_share": 0.3, "h_touch": 0.015, "t_conf": 0.5, "min_time": 0.5, "core": {"unknown_frame": "ends_run"}}"#
        func decode(core: String) throws -> Gate.Settings {
            let json = file.replacingOccurrences(of: #"{"unknown_frame": "ends_run"}"#, with: core)
            return try JSONDecoder().decode(Gate.Settings.self, from: Data(json.utf8))
        }
        XCTAssertThrowsError(try decode(core: #"{"unknown_frame": "sometimes"}"#))
        XCTAssertThrowsError(try decode(core: #"{"unknown_frame": "ends_run", "contact_onset": "never"}"#))
        let options = #""unobserved_agreement": "sends_change", "contact_onset": "keeps_start""#
        let other = try decode(core: #"{"unknown_frame": "ends_run", "# + options + "}")
        XCTAssertEqual(other.unobservedAgreement, .sendsChange)
        XCTAssertEqual(other.contactOnset, .keepsStart)
    }
}
