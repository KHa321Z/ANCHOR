import Foundation
import XCTest

@testable import AnchorCore

/// Replies: the allowed lists (invariant 11), what a question does when no answer comes (report
/// 5.8.4), and the way answers reach the sequencer (CORE-04).
final class VLMReplyTests: XCTestCase {
    private let screw = question(1, .verify, [fact("screw_1"): [.absent]])

    private func result(
        _ fact: String, _ value: FactValue, _ outcome: Sequencer.Answer.Outcome, _ confidence: Double = 0.9
    )
        -> Sequencer.Answer
    {
        Sequencer.Answer(fact: FactID(fact), value: value, outcome: outcome, confidence: confidence)
    }

    /// The events other than sends and unanswered calls of other reasons.
    private func questionNotices(_ sim: SchedulerSimulation) -> [(Double, VLM.Event)] {
        sim.notices.compactMap { entry in
            switch entry.event {
            case .moveCamera, .askTap: (entry.t, entry.event)
            default: nil
            }
        }
    }

    /// One reply to one call, through the scheduler.
    private func verdict(_ subject: VLM.Subject, _ reply: VLM.Reply) throws -> VLM.Delivery.Verdict {
        var scheduler = try VLM.Scheduler(settings: defaultVLMSettings(), graph: storageGraph(), start: 0)
        guard case .send(let request)? = try scheduler.ask([subject], at: 0).first else {
            XCTFail("not sent")
            return .noAnswer
        }
        return try scheduler.end(request.id, reply, at: 1).verdict
    }

    // MARK: - No answer (5.8.4)

    /// A VERIFY with no answer (inconclusive, timed out or refused) is asked once more, after the user
    /// is asked to move the camera (W4); after a second, the user confirms the value with a tap
    /// (FR-07), and the VLM is not asked again.
    func testAVerifyWithNoAnswerIsAskedOnceMoreThenGoesToATap() throws {
        for outcome in [VLM.CallOutcome.inconclusive, .timedOut, .refused] {
            var sim = try SchedulerSimulation()
            sim.reply = { _ in VLM.Reply(outcome: outcome) }
            try sim.ask([.facts(screw)], at: 0)
            try sim.run(until: 100)
            let calls = sim.sent.filter { $0.request.reason == .verify }
            XCTAssertEqual(calls.map(\.t), [0, 6], outcome.rawValue)
            XCTAssertEqual(calls.map(\.request.attempt), [1, 2], outcome.rawValue)
            let notices = questionNotices(sim)
            XCTAssertEqual(notices.map(\.0), [1, 7], outcome.rawValue)
            XCTAssertEqual(notices.map(\.1), [.moveCamera(screw), .askTap(screw)], outcome.rawValue)
            XCTAssertEqual(sim.scheduler.awaitingTap, [screw], outcome.rawValue)
            let verdicts = sim.deliveries.filter { $0.delivery.request.reason == .verify }.map(\.delivery.verdict)
            XCTAssertEqual(verdicts, [.noAnswer, .noAnswer], outcome.rawValue)
        }
    }

    /// An answer outside the question's allowed list counts as no answer (invariant 11, IOS-12).
    func testAnAnswerOutsideTheAllowedListCountsAsNoAnswer() throws {
        var sim = try SchedulerSimulation()
        sim.reply = { request in
            request.reason == .verify
                ? VLM.Reply(outcome: .answered, results: [self.result("screw_1", .present, .confirmed)])
                : plainReply(request)
        }
        try sim.ask([.facts(screw)], at: 0)
        try sim.run(until: 20)
        let first = try XCTUnwrap(sim.deliveries.first?.delivery)
        XCTAssertEqual(first.verdict, .outsideAllowedList(.valueNotAsked(fact: fact("screw_1"), value: .present)))
        XCTAssertEqual(first.answers, [])
        XCTAssertEqual(first.events, [.moveCamera(screw)])
        XCTAssertEqual(sim.sendTimes(.verify), [0, 6])
    }

    /// Only the facts still unsettled are asked again, so each call stays one specific question.
    func testOnlyTheUnsettledFactsAreAskedAgain() throws {
        let tie = question(3, .verify, [fact("screw_1"): [.absent], fact("screw_2"): [.absent]])
        var sim = try SchedulerSimulation()
        sim.reply = { request in
            guard request.attempt == 1 else { return plainReply(request) }
            return VLM.Reply(
                outcome: .answered,
                results: [self.result("screw_1", .absent, .confirmed), self.result("screw_2", .absent, .inconclusive)])
        }
        try sim.ask([.facts(tie)], at: 0)
        try sim.run(until: 20)
        let rest = question(3, .verify, [fact("screw_2"): [.absent]])
        XCTAssertEqual(sim.deliveries.first?.delivery.answers, [result("screw_1", .absent, .confirmed)])
        XCTAssertEqual(questionNotices(sim).map(\.1), [.moveCamera(rest)])
        XCTAssertEqual(sim.sent.map(\.request.subject), [.facts(tie), .facts(rest)])
        XCTAssertEqual(sim.deliveries.last?.delivery.answers, [result("screw_2", .absent, .confirmed)])
    }

    /// A hazard question is asked again for as long as no answer comes, each time after the user is
    /// asked to move the camera, and is never handed to a tap (5.8.4, invariant 5).
    func testAHazardQuestionIsRepeatedAndNeverGoesToATap() throws {
        let hazard = question(4, .hazardClear, [fact("battery_connector"): [.unplugged]])
        var sim = try SchedulerSimulation()
        sim.reply = { _ in VLM.Reply(outcome: .inconclusive) }
        try sim.ask([.facts(hazard)], at: 0)
        try sim.run(until: 200)
        XCTAssertEqual(sim.sendTimes(.hazardClear), [0, 6, 12, 60, 66, 72, 120, 126, 132, 180, 186, 192])
        XCTAssertEqual(sim.sent.map(\.request.attempt), Array(1...12))
        XCTAssertEqual(questionNotices(sim).map(\.1), Array(repeating: .moveCamera(hazard), count: 12))
        XCTAssertEqual(sim.scheduler.awaitingTap, [])
    }

    /// The reasons that are not questions about facts are not asked again by the scheduler; the
    /// caller is told. A recovery question goes back to the planner, which counts it (INC-38).
    func testOtherReasonsAreNotAskedAgain() throws {
        var sim = try SchedulerSimulation()
        sim.reply = { _ in VLM.Reply(outcome: .timedOut) }
        try sim.ask([.recovery(recoveryQuestion(.offGraph))], at: 0)
        try sim.run(until: 30)
        let delivery = try XCTUnwrap(sim.deliveries.first?.delivery)
        XCTAssertEqual(delivery.verdict, .noAnswer)
        XCTAssertEqual(delivery.events, [.unanswered(delivery.request)])
        XCTAssertEqual(sim.sendTimes(.offGraph), [0])
    }

    /// A reply to a question the sequencer has closed meanwhile is not passed on: it could settle a
    /// newer question about the same fact (INC-40).
    func testAReplyToAClosedQuestionIsNotPassedOn() throws {
        var sim = try SchedulerSimulation()
        try sim.ask([.facts(screw)], at: 0)
        try sim.retain([], at: 0.5)
        try sim.run(until: 2)
        let delivery = try XCTUnwrap(sim.deliveries.first?.delivery)
        XCTAssertEqual(delivery.verdict, .questionClosed)
        XCTAssertEqual(delivery.answers, [])
        XCTAssertEqual(delivery.events, [])
    }

    /// Per fact, the sequencer gets one answer: a confirmation before a rejection. A fine state asks
    /// every value of its kind (Table 5.9).
    func testTheSequencerGetsOneSettlingAnswerPerFact() throws {
        let latch = question(5, .fineState, [fact("wifi_card"): FactKind.component.values])
        var scheduler = try VLM.Scheduler(settings: defaultVLMSettings(), graph: storageGraph(), start: 0)
        guard case .send(let request)? = try scheduler.ask([.facts(latch)], at: 0).first else {
            return XCTFail("not sent")
        }
        let reply = VLM.Reply(
            outcome: .answered,
            results: [result("wifi_card", .raised, .rejected), result("wifi_card", .seated, .confirmed, 0.7)])
        let delivery = try scheduler.end(request.id, reply, at: 1)
        XCTAssertEqual(delivery.verdict, .accepted)
        XCTAssertEqual(delivery.answers, [result("wifi_card", .seated, .confirmed, 0.7)])
    }

    // MARK: - Allowed lists (invariant 11, report 5.8.3)

    /// Each reason allows only its own parts of a reply (Table 5.9, Table 5.13), only the facts and
    /// values asked, and only the graph's steps and facts. Anything else is refused and counts as no
    /// answer. A reply that is not an answer is not checked: it is no answer anyway.
    func testEachReasonAllowsOnlyItsOwnAnswers() throws {
        let hazard = question(4, .hazardClear, [fact("battery_connector"): [.unplugged]])
        let fine = question(5, .fineState, [fact("screw_1"): FactKind.fastener.values])
        let offGraph = VLM.Subject.recovery(recoveryQuestion(.offGraph))
        let noPath = VLM.Subject.recovery(recoveryQuestion(.noRecoveryPath))
        let stall = VLM.Subject.secondStall(steps: [step("pry_cover")])
        let widget = VLM.WidgetProposal(widget: .w6, target: fact("screw_1"), confidence: 0.8)
        let fix: [RecoveryPlanner.FixStep] = [
            .graph(step("remove_screw_1")), .new(.removeFastener, target: fact("screw_2")),
        ]
        typealias Case = (String, VLM.Subject, VLM.Reply, VLM.Delivery.Verdict)
        let refused: [Case] = [
            (
                "mistake for a verify", .facts(screw), VLM.Reply(outcome: .answered, mistake: .transposition),
                .outsideAllowedList(.notAllowed(.mistake))
            ),
            (
                "text for a verify", .facts(screw), VLM.Reply(outcome: .answered, text: "Yes."),
                .outsideAllowedList(.notAllowed(.text))
            ),
            (
                "fix for a verify", .facts(screw), VLM.Reply(outcome: .answered, fix: fix),
                .outsideAllowedList(.notAllowed(.fix))
            ),
            (
                "widgets for a hazard", .facts(hazard), VLM.Reply(outcome: .answered, widgets: [widget]),
                .outsideAllowedList(.notAllowed(.widgets))
            ),
            (
                "fact not asked", .facts(screw),
                VLM.Reply(outcome: .answered, results: [result("screw_2", .absent, .confirmed)]),
                .outsideAllowedList(.factNotAsked(fact("screw_2")))
            ),
            (
                "loosened", .facts(fine),
                VLM.Reply(outcome: .answered, results: [result("screw_1", .loosened, .confirmed)]),
                .outsideAllowedList(.loosenedOnlyByTap)
            ),
            (
                "two values", .facts(fine),
                VLM.Reply(
                    outcome: .answered,
                    results: [result("screw_1", .present, .confirmed), result("screw_1", .absent, .confirmed)]),
                .outsideAllowedList(.twoValuesConfirmed(fact("screw_1")))
            ),
            (
                "not a score", .facts(screw),
                VLM.Reply(outcome: .answered, results: [result("screw_1", .absent, .confirmed, 1.5)]),
                .outsideAllowedList(.notAScore(1.5))
            ),
            (
                "results for an off-graph", offGraph,
                VLM.Reply(outcome: .answered, results: [result("wifi_card", .out, .confirmed)]),
                .outsideAllowedList(.notAllowed(.results))
            ),
            (
                "unknown step", offGraph, VLM.Reply(outcome: .answered, fix: [.graph(step("remove_keyboard"))]),
                .outsideAllowedList(.unknownStep(step("remove_keyboard")))
            ),
            (
                "unknown target", offGraph,
                VLM.Reply(outcome: .answered, fix: [.new(.removeFastener, target: fact("screw_9"))]),
                .outsideAllowedList(.unknownFact(fact("screw_9")))
            ),
            (
                "widgets for no path", noPath, VLM.Reply(outcome: .answered, widgets: [widget]),
                .outsideAllowedList(.notAllowed(.widgets))
            ),
            (
                "fix for a heartbeat", .heartbeat, VLM.Reply(outcome: .answered, fix: fix),
                .outsideAllowedList(.notAllowed(.fix))
            ),
            (
                "mistake for a heartbeat", .heartbeat, VLM.Reply(outcome: .answered, mistake: .wrongExecution),
                .outsideAllowedList(.notAllowed(.mistake))
            ),
            (
                "unknown widget target", .heartbeat,
                VLM.Reply(
                    outcome: .answered, widgets: [VLM.WidgetProposal(widget: .w1, target: fact("fan"), confidence: 0.6)]
                ),
                .outsideAllowedList(.unknownFact(fact("fan")))
            ),
            (
                "widget not a score", .heartbeat,
                VLM.Reply(
                    outcome: .answered, widgets: [VLM.WidgetProposal(widget: .w1, target: nil, confidence: -0.1)]),
                .outsideAllowedList(.notAScore(-0.1))
            ),
            (
                "text for a stall", stall, VLM.Reply(outcome: .answered, text: "A clip."),
                .outsideAllowedList(.notAllowed(.text))
            ),
            (
                "empty text", .user("Which screwdriver?"), VLM.Reply(outcome: .answered, text: " \n"),
                .outsideAllowedList(.emptyText)
            ),
        ]
        let accepted: [Case] = [
            ("verify", .facts(screw), confirming(screw), .accepted),
            (
                "verify with a W4", .facts(screw),
                VLM.Reply(outcome: .answered, results: confirming(screw).results, widgets: [widget]), .accepted
            ),
            (
                "off-graph", offGraph, VLM.Reply(outcome: .answered, mistake: .insertion, fix: fix, widgets: [widget]),
                .accepted
            ),
            ("no path", noPath, VLM.Reply(outcome: .answered, fix: fix), .accepted),
            ("stall", stall, VLM.Reply(outcome: .answered, widgets: [widget]), .accepted),
            ("heartbeat with nothing to show", .heartbeat, VLM.Reply(outcome: .answered), .accepted),
            ("user", .user("Which screwdriver?"), VLM.Reply(outcome: .answered, text: "The Phillips #0."), .accepted),
            (
                "not an answer", .facts(screw), VLM.Reply(outcome: .inconclusive, mistake: .deletion, text: "?"),
                .noAnswer
            ),
        ]
        for (name, subject, reply, expected) in refused + accepted {
            XCTAssertEqual(try verdict(subject, reply), expected, name)
        }
    }

    /// The VLM types a change no step explains as an insertion or a substitution, nothing else
    /// (Table 5.8, 5.7.2): an OFF GRAPH reply naming any other kind of mistake is refused and counts
    /// as no answer (invariant 11). Review R1.
    func testAnOffGraphReplyNamesOnlyAnInsertionOrASubstitution() throws {
        let offGraph = VLM.Subject.recovery(recoveryQuestion(.offGraph))
        let fix: [RecoveryPlanner.FixStep] = [.graph(step("remove_screw_1"))]
        XCTAssertEqual(VLM.Reply.offGraphMistakes, [.insertion, .substitution])
        for kind in Sequencer.MistakeKind.allCases {
            let expected: VLM.Delivery.Verdict =
                [.insertion, .substitution].contains(kind) ? .accepted : .outsideAllowedList(.mistakeNotAllowed(kind))
            XCTAssertEqual(
                try verdict(offGraph, VLM.Reply(outcome: .answered, mistake: kind, fix: fix)), expected, kind.rawValue)
        }
    }

    // MARK: - With the sequencer (CORE-04)

    /// End to end: the battery reads unplugged, so the sequencer asks `hazard_clear`. The first
    /// answer is inconclusive: the user is asked to move the camera, and a tap changes nothing. The
    /// second confirms, and the sequencer writes the value and marks the step done (5.8.4, 5.9.1).
    func testAHazardQuestionThroughTheSequencer() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        let report = try seq.receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
        let hazard = try XCTUnwrap(report.questions.first)
        XCTAssertEqual(hazard.reason, .hazardClear)
        var scheduler = try VLM.Scheduler(settings: defaultVLMSettings(), graph: seq.graph, start: 0)

        guard case .send(let first)? = try scheduler.ask(report.questions.map(VLM.Subject.facts), at: 10).first else {
            return XCTFail("not sent")
        }
        let unclear = try scheduler.end(first.id, VLM.Reply(outcome: .inconclusive), at: 11)
        XCTAssertEqual(unclear.events, [.moveCamera(hazard)])
        XCTAssertEqual(try seq.tap(.confirmValue(fact("battery_connector"), .unplugged)), Sequencer.Report())
        XCTAssertEqual(try scheduler.retain(seq.questions, at: 12), [])

        guard case .send(let second)? = try scheduler.tick(at: 16).first else { return XCTFail("not sent again") }
        XCTAssertEqual(second.attempt, 2)
        let confirmed = try scheduler.end(second.id, confirming(hazard, confidence: 0.85), at: 17)
        XCTAssertEqual(confirmed.verdict, .accepted)
        var completed: [StepID] = []
        for answer in confirmed.answers { completed += try seq.answer(answer).completed }
        XCTAssertEqual(completed, [step("unplug_battery")])
        XCTAssertEqual(seq.value("battery_connector"), .unplugged)
        XCTAssertEqual(seq.questions, [])
        XCTAssertEqual(try scheduler.retain(seq.questions, at: 17), [])
        XCTAssertEqual(scheduler.queue, [])
    }

    /// End to end: a VERIFY about the battery connector that the VLM cannot settle twice goes to the
    /// user. Their tap settles the VERIFY, but cannot end the hazard: the sequencer asks
    /// `hazard_clear`, which the scheduler sends first (invariant 5).
    func testAVerifyThroughTheSequencerEndsInATapThatCannotEndTheHazard() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        let report = try seq.receive(
            gateOutput(changes: [update("ssd_screw", "absent", sources: ["crop"])], unknown: ["battery_connector"]))
        let verify = try XCTUnwrap(report.questions.first)
        XCTAssertEqual(verify.reason, .verify)
        var scheduler = try VLM.Scheduler(settings: defaultVLMSettings(), graph: seq.graph, start: 0)

        var tapAsked: [Sequencer.Question] = []
        var events = try scheduler.ask(report.questions.map(VLM.Subject.facts), at: 0)
        for t in stride(from: 0.5, through: 20, by: 0.5) {
            for case .send(let request) in events {
                let delivery = try scheduler.end(request.id, VLM.Reply(outcome: .timedOut), at: t)
                for case .askTap(let asked) in delivery.events { tapAsked.append(asked) }
            }
            events = try scheduler.tick(at: t)
        }
        XCTAssertEqual(tapAsked, [verify])
        XCTAssertEqual(scheduler.awaitingTap, [verify])

        let fact = try XCTUnwrap(verify.asked.keys.first)
        let value = try XCTUnwrap(verify.asked[fact]?.first)
        let tapped = try seq.tap(.confirmValue(fact, value))
        XCTAssertEqual(tapped.questions.map(\.reason), [.hazardClear])
        XCTAssertEqual(seq.value("battery_connector"), .plugged)
        XCTAssertEqual(try scheduler.retain(seq.questions, at: 21), [])
        XCTAssertEqual(scheduler.awaitingTap, [])
        let sent = try scheduler.ask(tapped.questions.map(VLM.Subject.facts), at: 21)
        guard case .send(let hazard)? = sent.first else { return XCTFail("not sent") }
        XCTAssertEqual(hazard.reason, .hazardClear)
    }
}
