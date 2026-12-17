import XCTest

@testable import AnchorCore

/// PLAN.md CORE-05, Done when: each kind of mistake in report Table 5.8 yields the fix that table
/// names. One scripted scenario per row drives the sequencer to the mistake, asks the planner,
/// and checks the fix; where the fix is followed, the sequencer takes it back onto the plan. The
/// VLM is mocked: its answers are written in the test.
final class RecoveryMistakeTests: XCTestCase {
    /// Table 5.8's rows, each with its scenario and the kind of mistake it is.
    static let rows: [(kind: Sequencer.MistakeKind, scenario: (RecoveryMistakeTests) -> () throws -> Void)] = [
        (.transposition, testTranspositionAsItStarts_followsAPlannedPath),
        (.transposition, testTranspositionAlreadyDone_checksForDamage),
        (.deletion, testDeletion_doesTheMissingStepBeforeClosing),
        (.insertion, testInsertion_becomesAPendingEntry),
        (.substitution, testSubstitution_isTheVLMsCheckedFix),
        (.wrongExecution, testWrongExecution_showsTheRightTool),
    ]

    func testEveryKindOfMistakeHasARow() {
        XCTAssertEqual(Set(Self.rows.map(\.kind)), Set(Sequencer.MistakeKind.allCases))
        XCTAssertEqual(Self.rows.count, 6)
    }

    /// Transposition, as it starts: prying before every screw is out, and reaching inside before
    /// unplugging the battery (OUT OF ORDER ATTEMPT). Fix: stop, and follow a planned path back to
    /// a state where the broken precondition holds (now).
    func testTranspositionAsItStarts_followsAPlannedPath() throws {
        let planner = try makePlanner()
        var seq = try makeSequencer()
        try seq.play(["power_off", "flip_device", "peel_foot", "remove_screw_1", "remove_screw_2"])
        _ = try seq.receive(gateOutput(contacts: [touch(1, .tool("plastic_pry_tool"), "edge:front")]))
        let pry = try seq.warning(.outOfOrderAttempt)
        XCTAssertEqual(pry.mistake, .transposition)
        let fix = try XCTUnwrap(planner.fix(for: pry, in: seq))
        XCTAssertEqual(
            fix, .path(Sequencer.Recovery(path: [step("remove_screw_3")], restores: [fact("screw_3"): [.absent]])))

        guard case .path(let recovery) = fix else { return XCTFail("\(fix)") }
        _ = try seq.follow(recovery)
        let done = try seq.receive(gateOutput(changes: [update("screw_3", "absent", sources: ["crop"])]))
        XCTAssertEqual(done.labels, [.recoveryStep])
        XCTAssertNil(seq.recovery)
        XCTAssertEqual(done.cleared.map(\.label), [.outOfOrderAttempt])

        // Reaching inside: a screwdriver on the SSD screw with the battery still plugged in.
        try seq.play(["pry_cover"])
        _ = try seq.receive(gateOutput(contacts: [touch(2, .tool("screwdriver"), "slot:ssd_screw")]))
        let inside = try seq.warning(.outOfOrderAttempt)
        XCTAssertEqual(inside.unmet, [fact("battery_connector"): [.unplugged]])
        XCTAssertEqual(planner.fix(for: inside, in: seq)?.path, [step("unplug_battery")])
    }

    /// Transposition, already done: the cover forced off with screw 3 still in (OUT OF ORDER).
    /// Fix: stop, check the parts the step acted on for damage, and continue from the current
    /// state (now). No path is planned; Next already asks for screw 3.
    func testTranspositionAlreadyDone_checksForDamage() throws {
        let planner = try makePlanner()
        var seq = try makeSequencer()
        try seq.play(["power_off", "flip_device", "peel_foot", "remove_screw_1", "remove_screw_2"])
        _ = try seq.receive(gateOutput(changes: [update("cover", "removed", sources: ["depth", "change"])]))
        let forced = try seq.warning(.outOfOrder)
        XCTAssertEqual(forced.mistake, .transposition)
        XCTAssertEqual(planner.fix(for: forced, in: seq), .checkDamage([fact("cover")]))
        XCTAssertNil(seq.recovery)
        XCTAssertEqual(seq.next, [step("remove_screw_3")])
    }

    /// Deletion: closing the cover with the battery still unplugged (OUT OF ORDER ATTEMPT on
    /// refitting the cover while a step before it is undone). Fix: do the missing step (before
    /// closing).
    func testDeletion_doesTheMissingStepBeforeClosing() throws {
        let planner = try makePlanner()
        var seq = try makeSequencer()
        try seq.playThroughSwap()
        try seq.play(["refit_ssd_screw"])
        _ = try seq.receive(gateOutput(contacts: [touch(4, .hand, "part:cover")]))
        let closing = try seq.warning(.outOfOrderAttempt)
        XCTAssertEqual(closing.mistake, .deletion)
        XCTAssertEqual(closing.missing, [step("plug_battery")])
        let fix = try XCTUnwrap(planner.fix(for: closing, in: seq))
        XCTAssertEqual(
            fix,
            .path(
                Sequencer.Recovery(path: [step("plug_battery")], restores: [fact("battery_connector"): [.plugged]])))

        guard case .path(let recovery) = fix else { return XCTFail("\(fix)") }
        _ = try seq.follow(recovery)
        let plugged = try seq.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        XCTAssertEqual(plugged.labels, [.recoveryStep])
        XCTAssertEqual(plugged.cleared.map(\.label), [.outOfOrderAttempt])
        // Now the cover may go back.
        let refit = try seq.receive(gateOutput(contacts: [touch(5, .hand, "part:cover")]))
        XCTAssertEqual(refit.labels, [nil])
        XCTAssertEqual(refit.outcomes.first?.step, step("refit_cover"))

        // Not caught as it starts: the cover already back with the battery unplugged (OUT OF
        // ORDER, typed as a deletion). The fix is the same, with no damage check (INC-38).
        var closed = try makeSequencer()
        try closed.playThroughSwap()
        try closed.play(["refit_ssd_screw"])
        let shut = try closed.receive(gateOutput(changes: [update("cover", "attached", sources: ["depth"])]))
        XCTAssertEqual(shut.labels, [.outOfOrder])
        let done = try closed.warning(.outOfOrder)
        XCTAssertEqual(done.mistake, .deletion)
        XCTAssertEqual(planner.fix(for: done, in: closed)?.path, [step("plug_battery")])
    }

    /// Insertion: removing a screw the task does not need (harmless), or unplugging the antenna
    /// cable (risky): OFF GRAPH, typed by the VLM. Fix: note where the screw came from, or plug
    /// the cable back in, before the cover goes back. Both are fixes that can wait: a pending
    /// entry, which keeps `pending fixes` outstanding so the cover cannot be refitted first.
    func testInsertion_becomesAPendingEntry() throws {
        let planner = try makePlanner()
        let cases: [(graph: ProcedureGraph, fact: String, value: String, back: ActionType)] = [
            (try graphWith("spare_screw", copying: FixtureFact.ssdScrew), "spare_screw", "absent", .refitFastener),
            (
                try graphWith("antenna", copying: FixtureFact.batteryConnector, ["hazard_role": .string("none")]),
                "antenna", "unplugged", .plugConnector
            ),
        ]
        for (graph, id, value, back) in cases {
            var seq = try makeSequencer(graph)
            try seq.play(accessSteps)
            try seq.unplugBattery()
            try seq.play(["remove_ssd_screw"])
            let report = try seq.receive(gateOutput(changes: [update(id, value, sources: ["detector"])]))
            XCTAssertEqual(report.labels, [.offGraph], id)
            let outcome = try XCTUnwrap(report.outcomes.first)
            let asked = try XCTUnwrap(planner.fix(for: outcome, in: seq)?.question, id)
            XCTAssertEqual(asked.reason, .offGraph)
            XCTAssertEqual(asked.kinds, [.insertion, .substitution])

            // The mocked VLM: an insertion, fixed by putting the part back.
            let answer = RecoveryPlanner.ProposedFix(mistake: .insertion, steps: [.new(back, target: fact(id))])
            let fix = planner.fix(answering: asked, with: answer, in: seq)
            let restored: FactValue = back.change.to
            XCTAssertEqual(fix, .pending([fact(id): [restored]]), id)

            guard case .pending(let condition) = fix else { continue }
            _ = try seq.deferFix(restoring: condition)
            XCTAssertEqual(seq.pending, [.fix(condition)], id)
            XCTAssertEqual(seq.value("pending_fixes"), .outstanding, id)
        }
    }

    /// Substitution: removing the wireless card instead of the SSD (OFF GRAPH, typed by the VLM).
    /// The VLM is told the step the user should be doing and that its target is untouched. Fix:
    /// put the wrong part back, then go to the right one (now), checked against the graph.
    func testSubstitution_isTheVLMsCheckedFix() throws {
        let planner = try makePlanner()
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        try seq.unplugBattery()
        try seq.play(["remove_ssd_screw"])
        let report = try seq.receive(gateOutput(changes: [update("wifi_card", "out", sources: ["depth"])]))
        XCTAssertEqual(report.labels, [.offGraph])
        let asked = try XCTUnwrap(planner.fix(for: try XCTUnwrap(report.outcomes.first), in: seq)?.question)
        XCTAssertEqual(asked.changed, [fact("wifi_card"): .out])
        XCTAssertEqual(asked.expected, [.init(step: step("remove_ssd"), targetUntouched: true)])
        XCTAssertEqual(asked.context[fact("ssd")], .seated)
        XCTAssertEqual(asked.context[fact("battery_connector")], .unplugged)

        // The mocked VLM: a substitution; put the card back (a step the graph lacks), then
        // remove the SSD.
        let answer = RecoveryPlanner.ProposedFix(
            mistake: .substitution,
            steps: [.new(.insertComponent, target: fact("wifi_card")), .graph(step("remove_ssd"))])
        let fix = planner.fix(answering: asked, with: answer, in: seq)
        XCTAssertEqual(
            fix,
            .typed(
                RecoveryPlanner.TypedFix(
                    mistake: .substitution, steps: answer.steps, restores: [fact("wifi_card"): [.seated]],
                    recovery: nil)))
    }

    /// Wrong execution: prying with a metal tool where the step needs the plastic spudger (WRONG
    /// EXECUTION for a wrong tool). Fix: stop, and show the right tool (now).
    func testWrongExecution_showsTheRightTool() throws {
        let planner = try makePlanner()
        var seq = try makeSequencer()
        try seq.play(accessSteps.dropLast().map { $0 })
        _ = try seq.receive(gateOutput(contacts: [touch(1, .tool("metal_pry_tool"), "edge:front")]))
        let wrong = try seq.warning(.wrongExecution)
        XCTAssertEqual(
            planner.fix(for: wrong, in: seq), .rightTool(step: step("pry_cover"), tool: ToolName("plastic_spudger")))

        // A screwdriver on the cover, which goes back by hand: the right "tool" is the hand.
        var closing = try makeSequencer()
        try closing.playThroughSwap()
        try closing.play(["refit_ssd_screw", "plug_battery"])
        _ = try closing.receive(gateOutput(contacts: [touch(2, .tool("screwdriver"), "part:cover")]))
        let byHand = try closing.warning(.wrongExecution)
        XCTAssertEqual(planner.fix(for: byHand, in: closing), .rightTool(step: step("refit_cover"), tool: nil))
    }
}
