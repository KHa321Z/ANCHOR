import Foundation
import XCTest

@testable import AnchorCore

/// The order in which waiting calls are made (report 5.8.5): confirming a hazard, then VERIFY
/// questions, then user questions, then the heartbeat; the other reasons as INC-40 places them.
final class VLMUrgencyTests: XCTestCase {
    private let hazard = VLM.Subject.facts(question(90, .hazardClear, [fact("battery_connector"): [.unplugged]]))

    private func verify(_ id: Int) -> VLM.Subject { .facts(question(id, .verify, [fact("screw_1"): [.absent]])) }

    /// Every reason of Table 5.9 has an urgency, and the order is 5.8.5's.
    func testEveryReasonHasItsUrgency() {
        let subjects: [(VLM.Subject, VLM.Urgency)] = [
            (hazard, .hazard), (verify(1), .verify),
            (.facts(question(2, .fineState, [fact("wifi_card"): FactKind.component.values])), .verify),
            (.offGraph(facts: [fact("wifi_card")], next: [step("unplug_battery")]), .mistake),
            (.noRecoveryPath(unmet: [fact("cover"): [.removed]]), .mistake),
            (.user("Which screwdriver?"), .user), (.secondStall(steps: [step("pry_cover")]), .stall),
            (.heartbeat, .heartbeat),
        ]
        XCTAssertEqual(Set(subjects.map(\.0.reason)), Set(VLM.Reason.allCases))
        for (subject, urgency) in subjects { XCTAssertEqual(subject.urgency, urgency, subject.reason.rawValue) }
        XCTAssertEqual(VLM.Urgency.allCases.sorted(), [.hazard, .verify, .mistake, .user, .stall, .heartbeat])
    }

    /// Done when: waiting calls leave in urgency order. Asked in the reverse order while a call is
    /// out, they leave most urgent first, and asked in the same tier, first asked, first sent. The
    /// heartbeat comes 40 s after the last of them.
    func testWaitingCallsLeaveInUrgencyOrder() throws {
        var sim = try SchedulerSimulation()
        try sim.ask([.user("Is this the right drive?")], at: 0)
        let waiting: [VLM.Subject] = [
            .secondStall(steps: [step("pry_cover")]), .user("Which screwdriver?"),
            .noRecoveryPath(unmet: [fact("cover"): [.removed]]),
            .offGraph(facts: [fact("wifi_card")], next: [step("unplug_battery")]),
            .facts(question(2, .fineState, [fact("wifi_card"): FactKind.component.values])), verify(1), hazard,
        ]
        try sim.ask(waiting, at: 0.5)
        XCTAssertEqual(sim.scheduler.queue.first?.reason, .hazardClear)
        try sim.run(until: 170)
        XCTAssertEqual(
            sim.sent.map(\.request.reason),
            [
                .userQuestion, .hazardClear, .fineState, .verify, .noRecoveryPath, .offGraph, .userQuestion,
                .secondStall, .heartbeat,
            ])
        let last = try XCTUnwrap(sim.sent.dropLast().last?.t)
        XCTAssertEqual(sim.sendTimes(.heartbeat).first, last + sim.scheduler.settings.heartbeat)
    }

    /// A hazard question is never starved by the limiter. Asked when the minute's calls are used up
    /// and other calls wait, it is the next call made, at the first moment one may start; VERIFY
    /// questions that keep arriving do not get ahead of it, and neither does one asked at the same
    /// moment it becomes free.
    func testAHazardQuestionIsNeverStarved() throws {
        var sim = try SchedulerSimulation()
        try sim.ask((1...6).map { verify($0) } + [.user("Which screwdriver?")], at: 0)
        try sim.run(until: 20)
        XCTAssertEqual(sim.sendTimes(.verify), [0, 6, 12])
        try sim.ask([hazard], at: 20)
        XCTAssertEqual(sim.scheduler.queue.first?.reason, .hazardClear)
        for t in stride(from: 21.0, through: 60.0, by: 1) { try sim.ask([verify(Int(t) + 100)], at: t) }
        try sim.run(until: 61)
        let after = sim.sent.filter { $0.t >= 20 }
        XCTAssertEqual(after.first?.request.reason, .hazardClear)
        XCTAssertEqual(after.first?.t, 60)
    }

    /// A hazard question asked again after no answer stays at the head of the queue (5.8.4).
    func testAHazardQuestionAskedAgainStaysAtTheHead() throws {
        var sim = try SchedulerSimulation()
        sim.reply = { request in
            request.reason == .hazardClear ? VLM.Reply(outcome: .inconclusive) : plainReply(request)
        }
        try sim.ask([hazard, verify(1), verify(2)], at: 0)
        try sim.run(until: 59)
        XCTAssertEqual(sim.sent.map(\.request.reason), [.hazardClear, .hazardClear, .hazardClear])
        XCTAssertEqual(sim.sent.map(\.request.attempt), [1, 2, 3])
        XCTAssertEqual(sim.scheduler.queue.map(\.reason), [.hazardClear, .verify, .verify])
    }

    /// A question already waiting, out or waiting for a tap is not queued twice.
    func testAQuestionIsAskedOnce() throws {
        var sim = try SchedulerSimulation()
        try sim.ask([verify(1), verify(2), verify(1)], at: 0)
        try sim.ask([verify(1), verify(2)], at: 0.5)
        try sim.run(until: 30)
        XCTAssertEqual(sim.sent.map(\.request.attempt), [1, 1])
        XCTAssertEqual(
            sim.sent.compactMap { request -> Int? in
                if case .facts(let asked) = request.request.subject { return asked.id }
                return nil
            }, [1, 2])
    }

    /// A question the sequencer has closed, by a tap or another answer, leaves the queue (5.6.4).
    func testAClosedQuestionLeavesTheQueue() throws {
        var sim = try SchedulerSimulation()
        let first = question(1, .verify, [fact("screw_1"): [.absent]])
        let second = question(2, .verify, [fact("screw_2"): [.absent]])
        try sim.ask([.facts(first), .facts(second)], at: 0)
        XCTAssertEqual(sim.scheduler.queue.count, 1)
        try sim.retain([first], at: 0.5)
        XCTAssertTrue(sim.scheduler.queue.isEmpty)
        try sim.run(until: 30)
        XCTAssertEqual(sim.sent.count, 1)
    }
}
