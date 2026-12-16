import Foundation
import XCTest

@testable import AnchorCore

/// The heartbeat and the stall timer (report 5.7.3, 5.8.2), on a simulated clock.
final class VLMTimerTests: XCTestCase {
    private func stalls(_ sim: SchedulerSimulation) -> [(Double, VLM.Event)] {
        sim.notices.filter { entry in
            switch entry.event {
            case .firstStall, .secondStall: true
            default: false
            }
        }.map { ($0.t, $0.event) }
    }

    private func assertStalls(
        _ sim: SchedulerSimulation, _ expected: [(Double, VLM.Event)], file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let got = stalls(sim)
        XCTAssertEqual(got.map(\.0), expected.map(\.0), file: file, line: line)
        XCTAssertEqual(got.map(\.1), expected.map(\.1), file: file, line: line)
    }

    // MARK: - Heartbeat

    /// Done when: heartbeat 40 s. With no other call, the heartbeat calls 40 s after the session
    /// starts and 40 s after each call, never sooner.
    func testTheHeartbeatCallsFortySecondsAfterTheLastCall() throws {
        var sim = try SchedulerSimulation()
        XCTAssertEqual(sim.scheduler.settings.heartbeat, 40)
        try sim.run(until: 39.5)
        XCTAssertTrue(sim.sent.isEmpty)
        try sim.run(until: 130)
        XCTAssertEqual(sim.sendTimes(.heartbeat), [40, 80, 120])
        XCTAssertEqual(sim.sent.map(\.request.reason), [.heartbeat, .heartbeat, .heartbeat])
    }

    /// Every call restarts the heartbeat, so two calls never happen back to back without reason
    /// (5.8.2).
    func testEveryCallRestartsTheHeartbeat() throws {
        var sim = try SchedulerSimulation()
        try sim.ask([.facts(question(1, .verify, [fact("screw_1"): [.absent]]))], at: 30)
        try sim.run(until: 115)
        XCTAssertEqual(sim.sendTimes(.verify), [30])
        XCTAssertEqual(sim.sendTimes(.heartbeat), [70, 110])
    }

    /// A heartbeat that falls due while other calls wait is skipped (5.8.5): it is not even queued,
    /// and the call that goes restarts it.
    func testAHeartbeatDueWhileCallsWaitIsSkipped() throws {
        var sim = try SchedulerSimulation()
        let asked = (1...4).map { VLM.Subject.facts(question($0, .verify, [FactID("screw_\($0)"): [.absent]])) }
        try sim.ask(asked, at: 0)
        // Sent at 0, 6 and 12; the fourth waits for the minute. The heartbeat falls due at 52.
        try sim.run(until: 55)
        XCTAssertEqual(sim.scheduler.queue.map(\.reason), [.verify])
        try sim.run(until: 130)
        XCTAssertEqual(sim.sendTimes(.verify), [0, 6, 12, 60])
        XCTAssertEqual(sim.sendTimes(.heartbeat), [100])
    }

    /// A heartbeat queued because the minute's limit was used up is dropped when another call goes
    /// first, since that call restarts it.
    func testAQueuedHeartbeatIsDroppedWhenAnotherCallGoes() throws {
        var sim = try SchedulerSimulation()
        let asked = (1...3).map { VLM.Subject.facts(question($0, .verify, [FactID("screw_\($0)"): [.absent]])) }
        try sim.ask(asked, at: 0)
        try sim.run(until: 52)
        XCTAssertEqual(sim.scheduler.queue.map(\.reason), [.heartbeat])
        try sim.ask([.user("Which screwdriver?")], at: 55)
        XCTAssertEqual(sim.scheduler.queue.map(\.reason), [.userQuestion, .heartbeat])
        try sim.run(until: 130)
        XCTAssertEqual(sim.sendTimes(.userQuestion), [60])
        XCTAssertEqual(sim.sendTimes(.heartbeat), [100])
    }

    // MARK: - Stall timer

    /// Done when: stall 45 s. The first stall comes after the step's expected duration and calls
    /// nothing; the second comes after twice that and calls the VLM (5.7.3, 5.8.2).
    func testTheFirstStallComesAtFortyFiveSecondsAndOnlyTheSecondCalls() throws {
        let graph = try storageGraph()
        XCTAssertEqual(graph.steps.first { $0.id == step("power_off") }?.expectedS, 45)
        var sim = try SchedulerSimulation(graph: graph)
        XCTAssertEqual(sim.scheduler.settings.stallTimer, 45)
        try sim.show(["power_off"], at: 0)
        try sim.run(until: 44.5)
        assertStalls(sim, [])
        try sim.run(until: 200)
        assertStalls(
            sim,
            [
                (45, .firstStall(steps: [step("power_off")])),
                (90, .secondStall(steps: [step("power_off")], reusing: nil)),
            ])
        XCTAssertEqual(sim.sendTimes(.secondStall), [90])
        XCTAssertEqual(
            sim.sent.first { $0.request.reason == .secondStall }?.request.subject,
            .secondStall(steps: [step("power_off")]))
        // After the second stall nothing more, until progress or a new step (INC-40).
        XCTAssertEqual(sim.sendTimes(.heartbeat), [40, 80, 130, 170])
    }

    /// The timer restarts whenever a change is confirmed (5.7.3).
    func testAConfirmedChangeRestartsTheStallTimer() throws {
        var sim = try SchedulerSimulation()
        try sim.show(["power_off"], at: 0)
        try sim.progress(at: 30)
        try sim.run(until: 130)
        assertStalls(
            sim,
            [
                (75, .firstStall(steps: [step("power_off")])),
                (120, .secondStall(steps: [step("power_off")], reusing: nil)),
            ])
    }

    /// A change confirmed at the very moment a stall falls due wins: no stall.
    func testProgressAtTheMomentOfAStallPreventsIt() throws {
        var sim = try SchedulerSimulation()
        try sim.show(["power_off"], at: 0)
        try sim.progress(at: 45)
        try sim.run(until: 89.5)
        assertStalls(sim, [])
    }

    /// A new displayed step restarts the timer; showing the same step again does not.
    func testANewStepRestartsTheTimer() throws {
        var sim = try SchedulerSimulation()
        try sim.show(["power_off"], at: 0)
        try sim.show(["power_off"], at: 20)
        try sim.show(["flip_device"], at: 40)
        try sim.run(until: 90)
        assertStalls(sim, [(85, .firstStall(steps: [step("flip_device")]))])
        try sim.show([], at: 100)
        try sim.run(until: 300)
        XCTAssertEqual(stalls(sim).count, 1, "no step shown, no stall")
    }

    /// The length is the step's own expected duration (C1 `expected_s`). A displayed step of several
    /// actions runs for the longest of them; a step the graph does not have, such as one the VLM
    /// wrote as a fix, runs for `stall_timer` (INC-40).
    func testTheLengthComesFromTheStepsOrFromTheConfiguration() throws {
        let graph = try storageGraph([("/steps/3/expected_s", .number(20)), ("/steps/4/expected_s", .number(30))])
        let base = try defaultVLMSettings()
        let settings = try VLM.Settings(
            heartbeat: base.heartbeat, stallTimer: 12, callLimit: base.callLimit, cooldown: base.cooldown)
        let cases: [([String], Double)] = [
            (["remove_screw_1"], 20), (["remove_screw_1", "remove_screw_2", "remove_screw_3"], 45),
            (["remove_hidden_screw"], 12),
        ]
        for (steps, first) in cases {
            var sim = try SchedulerSimulation(settings, graph: graph)
            try sim.show(steps, at: 0)
            try sim.run(until: 2 * first)
            XCTAssertEqual(stalls(sim).map(\.0), [first, 2 * first], "\(steps)")
        }
    }

    /// A second-stall call still waiting when progress comes is dropped: the step is moving again.
    func testAWaitingSecondStallCallIsDroppedOnProgress() throws {
        var sim = try SchedulerSimulation()
        try sim.show(["power_off"], at: 0)
        try sim.run(until: 49.5)
        let asked = (1...2).map { VLM.Subject.facts(question($0, .verify, [FactID("screw_\($0)"): [.absent]])) }
        try sim.ask(asked, at: 50)
        // The heartbeat at 40, these at 50 and 56: at 90 the minute is used up, so the second
        // stall's call waits until 100.
        try sim.run(until: 95)
        XCTAssertEqual(sim.scheduler.queue.map(\.reason), [.secondStall])
        try sim.progress(at: 96)
        XCTAssertFalse(sim.scheduler.queue.contains { $0.reason == .secondStall })
        try sim.run(until: 115)
        XCTAssertEqual(sim.sendTimes(.secondStall), [])
        XCTAssertEqual(sim.sendTimes(.heartbeat), [40, 100])
    }

    /// Option `second_stall` (INC-40). `new_call`, the default: the second stall asks its own
    /// question (Table 5.9). `reuse_heartbeat`: a heartbeat answered since the timer last restarted
    /// is reused instead of a new call (5.8.2).
    func testTheSecondStallCallsOrReusesARecentHeartbeat() throws {
        var called = try SchedulerSimulation(try vlmSettings(secondStall: .newCall))
        try called.show(["power_off"], at: 0)
        try called.run(until: 100)
        XCTAssertEqual(called.sendTimes(.secondStall), [90])

        var reused = try SchedulerSimulation(try vlmSettings(secondStall: .reuseHeartbeat))
        try reused.show(["power_off"], at: 0)
        try reused.run(until: 100)
        let heartbeat = try XCTUnwrap(reused.sent.last { $0.request.reason == .heartbeat })
        XCTAssertEqual(heartbeat.t, 80)
        assertStalls(
            reused,
            [
                (45, .firstStall(steps: [step("power_off")])),
                (90, .secondStall(steps: [step("power_off")], reusing: heartbeat.request.id)),
            ])
        XCTAssertEqual(reused.sendTimes(.secondStall), [])

        // With no heartbeat answered since the restart, the second stall calls after all.
        var unanswered = try SchedulerSimulation(try vlmSettings(secondStall: .reuseHeartbeat))
        unanswered.reply = { _ in VLM.Reply(outcome: .timedOut) }
        try unanswered.show(["power_off"], at: 0)
        try unanswered.run(until: 100)
        XCTAssertEqual(unanswered.sendTimes(.secondStall), [90])

        // A heartbeat answered before the last restart describes an older state: not reused.
        var stale = try SchedulerSimulation(try vlmSettings(secondStall: .reuseHeartbeat))
        stale.reply = { request in request.id == 1 ? VLM.Reply(outcome: .answered) : VLM.Reply(outcome: .timedOut) }
        try stale.show(["power_off"], at: 0)
        try stale.run(until: 41.5)
        try stale.progress(at: 42)
        try stale.run(until: 140)
        XCTAssertEqual(stale.sendTimes(.heartbeat), [40, 80, 120])
        XCTAssertEqual(stalls(stale).map(\.0), [87, 132])
        XCTAssertEqual(stale.sendTimes(.secondStall), [132])
    }

    /// Time comes from outside and never goes back (AGENTS.md Section 7).
    func testTimeNeverGoesBack() throws {
        var scheduler = try VLM.Scheduler(settings: defaultVLMSettings(), graph: storageGraph(), start: 10)
        XCTAssertThrowsError(try scheduler.tick(at: 9)) {
            XCTAssertEqual($0 as? VLM.InputError, .timeWentBack(from: 10, to: 9))
        }
        XCTAssertNoThrow(try scheduler.tick(at: 10))
        XCTAssertThrowsError(try scheduler.end(7, VLM.Reply(outcome: .answered), at: 11)) {
            XCTAssertEqual($0 as? VLM.InputError, .notInFlight(7))
        }
    }
}
