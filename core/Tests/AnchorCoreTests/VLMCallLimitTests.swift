import Foundation
import XCTest

@testable import AnchorCore

/// The cooldown and the per-minute limit on VLM calls (report 5.8.5, NFR-09, invariant 11), on a
/// simulated clock.
final class VLMCallLimitTests: XCTestCase {
    private func verify(_ id: Int, _ fact: String = "screw_1") -> VLM.Subject {
        .facts(question(id, .verify, [FactID(fact): [.absent]]))
    }

    /// The scheduler reads its values by the report's names (C3). The default file holds Table 6.3's
    /// starting values, and the cooldown's placeholder (INC-14).
    func testSettingsComeFromTheDefaultConfiguration() throws {
        let data = try Data(contentsOf: Repo.url("config/anchor.default.json"))
        let loaded = try JSONDecoder().decode(VLM.Settings.self, from: data)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let keys: [(String, Double)] = [
            ("heartbeat", loaded.heartbeat), ("stall_timer", loaded.stallTimer), ("vlm_call_limit", loaded.callLimit),
            ("vlm_cooldown", loaded.cooldown),
        ]
        for (key, value) in keys { XCTAssertEqual(json[key] as? Double, value, key) }
        XCTAssertEqual(loaded.heartbeat, 40)
        XCTAssertEqual(loaded.stallTimer, 45)
        XCTAssertEqual(loaded.callLimit, 3)
        XCTAssertEqual(loaded.cooldown, 5)
        // The INC-40 options have no C3 key yet, so a configuration file gives their defaults.
        XCTAssertEqual(loaded.cooldownFrom, .callEnd)
        XCTAssertEqual(loaded.secondStall, .newCall)

        for name in ["pauses-run-partial-matching", "gate-options-alternatives"] {
            let url = Repo.url("contracts/fixtures/config/valid/\(name).json")
            XCTAssertNoThrow(try JSONDecoder().decode(VLM.Settings.self, from: Data(contentsOf: url)), name)
        }
    }

    func testSettingsRejectWhatC3Rejects() throws {
        let base = try defaultVLMSettings()
        func make(
            heartbeat: Double = base.heartbeat, stall: Double = base.stallTimer, limit: Double = base.callLimit,
            cooldown: Double = base.cooldown
        ) throws -> VLM.Settings {
            try VLM.Settings(heartbeat: heartbeat, stallTimer: stall, callLimit: limit, cooldown: cooldown)
        }
        let cases: [(String, Double, () throws -> VLM.Settings)] = [
            ("heartbeat", 0, { try make(heartbeat: 0) }),
            ("stall_timer", -45, { try make(stall: -45) }),
            ("vlm_call_limit", 0, { try make(limit: 0) }),
            ("vlm_cooldown", -1, { try make(cooldown: -1) }),
            ("heartbeat", .infinity, { try make(heartbeat: .infinity) }),
        ]
        for (name, value, build) in cases {
            XCTAssertThrowsError(try build(), name) {
                XCTAssertEqual($0 as? VLM.SettingsError, .outOfRange(name: name, value: value))
            }
        }
        XCTAssertThrowsError(try make(limit: .nan))
        // C3 allows a cooldown of 0.
        XCTAssertNoThrow(try make(cooldown: 0))
    }

    /// Done when: at most three calls a minute. Ten minutes of VERIFY questions, a new one every
    /// second, each answered in a second: no span of 60 s holds more than `vlm_call_limit` starts,
    /// and the limit is reached, not undershot.
    func testAtMostThreeCallsAMinute() throws {
        var sim = try SchedulerSimulation()
        let limit = sim.scheduler.settings.callLimit
        XCTAssertEqual(limit, 3)
        for i in 0..<600 { try sim.ask([verify(i + 1)], at: Double(i)) }
        try sim.run(until: 600)
        let times = sim.sent.map(\.t)
        for start in times {
            XCTAssertLessThanOrEqual(Double(starts(times, from: start, length: 60)), limit, "\(start)")
        }
        XCTAssertEqual(starts(times, from: 0, length: 600), 30)
        // First the cooldown spaces them (0, then 1 + 5, ...), then the minute's limit holds the fourth.
        XCTAssertEqual(Array(times.prefix(6)), [0, 6, 12, 60, 66, 72])
    }

    /// The limit holds by itself, with no cooldown: three at once, then nothing until the first of
    /// them is a minute old.
    func testTheLimitHoldsWithoutACooldown() throws {
        let base = try defaultVLMSettings()
        let settings = try VLM.Settings(
            heartbeat: base.heartbeat, stallTimer: base.stallTimer, callLimit: base.callLimit, cooldown: 0,
            cooldownFrom: .callStart)
        var sim = try SchedulerSimulation(settings)
        try sim.ask((1...10).map { verify($0) }, at: 0)
        try sim.run(until: 130)
        XCTAssertEqual(sim.sendTimes(.verify), [0, 0, 0, 60, 60, 60, 120, 120, 120])
    }

    /// C3 allows a limit that is not a whole number: 2.5 a minute is ⌈2.5⌉ = 3 calls in any 72 s, so
    /// the average never passes 2.5 (INC-40).
    func testAFractionalLimitKeepsTheAverage() throws {
        let base = try defaultVLMSettings()
        let settings = try VLM.Settings(
            heartbeat: base.heartbeat, stallTimer: base.stallTimer, callLimit: 2.5, cooldown: 0,
            cooldownFrom: .callStart)
        var sim = try SchedulerSimulation(settings)
        try sim.ask((1...9).map { verify($0) }, at: 0)
        try sim.run(until: 150)
        XCTAssertEqual(sim.sendTimes(.verify), [0, 0, 0, 72, 72, 72, 144, 144, 144])
    }

    /// Option `cooldown_from` (INC-40). `call_end`, the default: the pause runs from the end of a
    /// call, so one call is out at a time. `call_start`: from its start, so calls may overlap.
    func testTheCooldownRunsFromTheEndOrTheStartOfACall() throws {
        let expected: [(VLM.CooldownFrom, [Double])] = [(.callEnd, [0, 8 + 5]), (.callStart, [0, 5])]
        for (from, times) in expected {
            var sim = try SchedulerSimulation(try vlmSettings(cooldownFrom: from))
            sim.latency = 8
            try sim.ask([verify(1), verify(2, "screw_2")], at: 0)
            try sim.run(until: 30)
            XCTAssertEqual(sim.sendTimes(.verify), times, from.rawValue)
        }
    }

    /// The limiter on its own: when the next call may start.
    func testTheLimiterSaysWhenTheNextCallMayStart() throws {
        var limiter = VLM.CallLimiter(settings: try defaultVLMSettings())
        XCTAssertEqual(limiter.earliestStart(at: 0), 0)
        limiter.started(1, at: 0)
        XCTAssertNil(limiter.earliestStart(at: 1), "one call is out at a time under call_end")
        limiter.ended(1, at: 2)
        XCTAssertEqual(limiter.earliestStart(at: 2), 7)
        limiter.started(2, at: 7)
        limiter.ended(2, at: 8)
        limiter.started(3, at: 13)
        limiter.ended(3, at: 14)
        // Three calls since 0: the fourth waits until the first is a minute old.
        XCTAssertEqual(limiter.earliestStart(at: 19), 60)
        XCTAssertEqual(limiter.earliestStart(at: 61), 61)
    }
}
