import XCTest

@testable import AnchorCore

/// Report 5.8.4: the VLM's fixes are checked by simulating their steps from the current state. A
/// fix that would break a hard rule is rejected and the VLM is asked once more; a fix that cannot
/// be written as checkable steps is not shown, and the user is asked to pause. The VLM is mocked:
/// each answer is written in the test.
final class RecoveryFixCheckTests: XCTestCase {
    /// The SSD screw out and the wireless card removed instead of the SSD: the planner's
    /// `off_graph` question, with the sequencer at that point.
    private func substitution() throws -> (Sequencer, RecoveryPlanner.Question) {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        try seq.unplugBattery()
        try seq.play(["remove_ssd_screw"])
        let report = try seq.receive(gateOutput(changes: [update("wifi_card", "out", sources: ["depth"])]))
        let outcome = try XCTUnwrap(report.outcomes.first)
        return (seq, try XCTUnwrap(try makePlanner().fix(for: outcome, in: seq)?.question))
    }

    private let cardBack = RecoveryPlanner.FixStep.new(.insertComponent, target: FactID("wifi_card"))

    /// A fix that would break a hard rule (the card put back with the battery plugged in) is
    /// rejected and the question asked once more; a second rejected fix makes the user pause.
    func testAFixThatBreaksAHardRuleIsAskedOnceMoreThenPauses() throws {
        let planner = try makePlanner()
        let (seq, asked) = try substitution()
        let unsafe = RecoveryPlanner.ProposedFix(
            mistake: .substitution, steps: [.graph(step("plug_battery")), cardBack])
        let retry = planner.fix(answering: asked, with: unsafe, in: seq)
        XCTAssertEqual(retry, .ask(asked.again()))
        let again = try XCTUnwrap(retry.question)
        XCTAssertEqual(again.attempt, 2)
        XCTAssertEqual(planner.fix(answering: again, with: unsafe, in: seq), .pause(again))

        // The same answer without the battery step passes on the second attempt.
        let safe = RecoveryPlanner.ProposedFix(mistake: .substitution, steps: [cardBack])
        guard case .typed(let typed) = planner.fix(answering: again, with: safe, in: seq) else {
            return XCTFail("the safe fix was rejected")
        }
        XCTAssertEqual(typed.restores, [fact("wifi_card"): [.seated]])
    }

    /// The fix must put back what changed: removing the SSD alone leaves the card out.
    func testAFixMustChangeBackWhatNoStepExplained() throws {
        let (seq, asked) = try substitution()
        let answer = RecoveryPlanner.ProposedFix(mistake: .substitution, steps: [.graph(step("remove_ssd"))])
        XCTAssertEqual(try makePlanner().fix(answering: asked, with: answer, in: seq), .ask(asked.again()))
    }

    /// Answers are restricted to the allowed lists (invariant 11): `off_graph` allows insertion and
    /// substitution, and needs one of them.
    func testOnlyTheKindsTheQuestionAllowsPass() throws {
        let (seq, asked) = try substitution()
        for kind in [nil, Sequencer.MistakeKind.transposition, .deletion, .wrongExecution] {
            let answer = RecoveryPlanner.ProposedFix(mistake: kind, steps: [cardBack])
            XCTAssertEqual(
                try makePlanner().fix(answering: asked, with: answer, in: seq), .ask(asked.again()),
                "\(String(describing: kind))")
        }
    }

    /// A fix that cannot be written as checkable steps is not shown: a step the graph does not
    /// have, a type that cannot act on its target's kind, or no step at all.
    func testStepsThatCannotBeCheckedAreRejected() throws {
        let (seq, asked) = try substitution()
        let unreadable: [[RecoveryPlanner.FixStep]] = [
            [.graph(step("no_such_step"))],
            [.new(.removeFastener, target: fact("wifi_card"))],
            [.new(.insertComponent, target: fact("no_such_part"))],
            [],
        ]
        for steps in unreadable {
            let answer = RecoveryPlanner.ProposedFix(mistake: .substitution, steps: steps)
            XCTAssertEqual(
                try makePlanner().fix(answering: asked, with: answer, in: seq), .ask(asked.again()), "\(steps)")
        }
    }

    /// A new step inside the device needs the battery unplugged, as the code-added structure gives
    /// every inside step (invariant 3): with the battery plugged in, putting the card back alone
    /// fails, and unplugging the battery first passes. The checked fix names the graph's step by
    /// its identifier and the new one by type and target; it cannot be followed as a path, since
    /// a new step has no identifier.
    func testANewStepInsideTheDeviceNeedsTheBatteryUnplugged() throws {
        let planner = try makePlanner()
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        let report = try seq.receive(gateOutput(changes: [update("wifi_card", "out", sources: ["depth"])]))
        let asked = try XCTUnwrap(planner.fix(for: try XCTUnwrap(report.outcomes.first), in: seq)?.question)
        XCTAssertEqual(asked.expected, [.init(step: step("unplug_battery"), targetUntouched: true)])

        let alone = RecoveryPlanner.ProposedFix(mistake: .substitution, steps: [cardBack])
        XCTAssertEqual(planner.fix(answering: asked, with: alone, in: seq), .ask(asked.again()))
        let steps: [RecoveryPlanner.FixStep] = [.graph(step("unplug_battery")), cardBack]
        let unplugged = RecoveryPlanner.ProposedFix(mistake: .substitution, steps: steps)
        XCTAssertEqual(
            planner.fix(answering: asked, with: unplugged, in: seq),
            .typed(
                RecoveryPlanner.TypedFix(
                    mistake: .substitution, steps: steps, restores: [fact("wifi_card"): [.seated]], recovery: nil)))
    }

    /// The answer to `no_recovery_path`: a fix of graph steps that makes U hold is a path the
    /// sequencer can follow. A new step that is a graph step's type on that step's target is that
    /// step. A fix that leaves U unmet is rejected.
    func testANoPathAnswerOfGraphStepsIsAPath() throws {
        let planner = try makePlanner()
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        let goal: Condition = [fact("ssd_screw"): [.absent]]
        let asked = planner.noPathQuestion(goal, seq)
        let answer = RecoveryPlanner.ProposedFix(steps: [
            .new(.unplugConnector, target: fact("battery_connector")), .graph(step("remove_ssd_screw")),
        ])
        XCTAssertEqual(
            planner.fix(answering: asked, with: answer, in: seq),
            .path(Sequencer.Recovery(path: [step("unplug_battery"), step("remove_ssd_screw")], restores: goal)))

        let short = RecoveryPlanner.ProposedFix(steps: [.graph(step("unplug_battery"))])
        XCTAssertEqual(planner.fix(answering: asked, with: short, in: seq), .ask(asked.again()))
    }

    /// The VLM is told whether the target of the step the user should be doing is untouched: the
    /// SSD out and then read raised, a value no step gives, leaves inserting it unable to start.
    func testTheQuestionSaysWhetherTheExpectedTargetIsUntouched() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        try seq.unplugBattery()
        try seq.play(["remove_ssd_screw", "remove_ssd"])
        let report = try seq.receive(gateOutput(changes: [update("ssd", "raised", sources: ["depth"])]))
        XCTAssertEqual(report.labels, [.offGraph])
        let asked = try XCTUnwrap(try makePlanner().fix(for: try XCTUnwrap(report.outcomes.first), in: seq)?.question)
        XCTAssertEqual(asked.changed, [fact("ssd"): .raised])
        XCTAssertEqual(asked.expected, [.init(step: step("insert_ssd"), targetUntouched: false)])
        XCTAssertEqual(asked.steps, seq.inPlanOrder(seq.graph.steps).map(\.id))
        XCTAssertNil(try makePlanner().fix(for: Sequencer.Outcome(.noChange), in: seq))
    }

    /// Review R3 on #130: the planner's questions use C6's `vlm_reason`, and only its two
    /// reasons. An answer to a question with any other reason is not taken as a fix: the same
    /// answer passes for the planner's own question.
    func testOnlyThePlannersReasonsAreChecked() throws {
        XCTAssertEqual(RecoveryPlanner.Question.reasons.map(\.rawValue), ["off_graph", "no_recovery_path"])
        let planner = try makePlanner()
        let (seq, asked) = try substitution()
        XCTAssertTrue(RecoveryPlanner.Question.reasons.contains(asked.reason))
        let answer = RecoveryPlanner.ProposedFix(mistake: .substitution, steps: [cardBack])
        guard case .typed = planner.fix(answering: asked, with: answer, in: seq) else {
            return XCTFail("the planner's own question was rejected")
        }
        for other in SessionLog.VLMCall.Reason.allCases where !RecoveryPlanner.Question.reasons.contains(other) {
            let foreign = RecoveryPlanner.Question(
                reason: other, attempt: asked.attempt, changed: asked.changed, restores: asked.restores,
                expected: asked.expected, context: asked.context, kinds: asked.kinds, steps: asked.steps)
            XCTAssertEqual(planner.fix(answering: foreign, with: answer, in: seq), .ask(foreign.again()), "\(other)")
        }
    }

    /// Cross-PR item 1 of review round 1 on #130: the planner's question goes to the VLM as it is
    /// (`VLM.Subject.recovery`), and an accepted reply comes back as the planner's `ProposedFix`,
    /// in the one `FixStep` both use.
    func testAQuestionGoesThroughTheSchedulerAndItsReplyIsChecked() throws {
        let planner = try makePlanner()
        let (seq, asked) = try substitution()
        let reply = VLM.Reply(outcome: .answered, mistake: .substitution, fix: [cardBack])
        var sim = try SchedulerSimulation()
        sim.reply = { _ in reply }
        try sim.ask([.recovery(asked)], at: 0)
        try sim.run(until: 5)
        let delivery = try XCTUnwrap(sim.deliveries.first?.delivery)
        XCTAssertEqual(delivery.request.subject, .recovery(asked))
        XCTAssertEqual(delivery.request.reason, .offGraph)
        XCTAssertEqual(delivery.request.urgency, .mistake)
        XCTAssertEqual(delivery.verdict, .accepted)
        let proposed = RecoveryPlanner.ProposedFix(reply)
        XCTAssertEqual(proposed, RecoveryPlanner.ProposedFix(mistake: .substitution, steps: [cardBack]))
        guard case .typed(let typed) = planner.fix(answering: asked, with: proposed, in: seq) else {
            return XCTFail("the reply's fix was rejected")
        }
        XCTAssertEqual(typed.restores, [fact("wifi_card"): [.seated]])
        XCTAssertEqual(asked.kinds, Sequencer.MistakeKind.allCases.filter(VLM.Reply.offGraphMistakes.contains))
    }

    /// Cross-PR item 2 of review round 1 on #130: a planner's question that gets no answer. The
    /// scheduler does not ask it again by itself (INC-40); the planner counts the no answer on the
    /// question, like a rejected fix: asked once more, then the user is asked to pause (INC-38).
    /// Before, nothing counted it and the planner never reached the pause.
    func testAnUnansweredQuestionIsAskedOnceMoreThenPauses() throws {
        let planner = try makePlanner()
        let (seq, asked) = try substitution()
        var sim = try SchedulerSimulation()
        sim.reply = { _ in VLM.Reply(outcome: .timedOut) }
        try sim.ask([.recovery(asked)], at: 0)
        try sim.run(until: 10)
        let first = try XCTUnwrap(sim.deliveries.last?.delivery)
        XCTAssertEqual(first.events, [.unanswered(first.request)])
        XCTAssertEqual(first.request.attempt, 1)

        let retry = planner.fix(unanswered: asked)
        XCTAssertEqual(retry, .ask(asked.again()))
        let again = try XCTUnwrap(retry.question)
        try sim.ask([.recovery(again)], at: 10)
        try sim.run(until: 20)
        let second = try XCTUnwrap(sim.deliveries.last?.delivery)
        XCTAssertEqual(second.request.subject, .recovery(again))
        XCTAssertEqual(second.request.attempt, 2)
        XCTAssertEqual(second.events, [.unanswered(second.request)])
        XCTAssertEqual(planner.fix(unanswered: again), .pause(again))
        XCTAssertEqual(sim.sendTimes(.offGraph).count, 2)

        // A no answer and a rejected fix count together: after one of each, the user pauses.
        let unsafe = RecoveryPlanner.ProposedFix(
            mistake: .substitution, steps: [.graph(step("plug_battery")), cardBack])
        XCTAssertEqual(planner.fix(answering: again, with: unsafe, in: seq), .pause(again))
    }
}
