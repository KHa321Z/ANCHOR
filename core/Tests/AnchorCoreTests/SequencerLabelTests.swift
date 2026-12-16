import XCTest

@testable import AnchorCore

/// PLAN.md CORE-04, Done when: one scripted scenario per label passes. Each test drives the
/// sequencer with gate outputs, taps and VLM answers, and checks the label and what report
/// Table 5.7 says the label does to S and to the rest of the record.
final class SequencerLabelTests: XCTestCase {
    /// The scenario of each label, by name, so a label added to the vocabulary without one fails.
    static let scenarios: [Sequencer.Label: (SequencerLabelTests) -> () throws -> Void] = [
        .expected: testLabel_expected, .recoveryStep: testLabel_recovery_step, .skipped: testLabel_skipped,
        .undone: testLabel_undone, .outOfOrder: testLabel_out_of_order,
        .outOfOrderAttempt: testLabel_out_of_order_attempt, .wrongExecution: testLabel_wrong_execution,
        .verify: testLabel_verify, .offGraph: testLabel_off_graph, .noChange: testLabel_no_change,
    ]

    func testEveryLabelOfTheVocabularyHasAScenario() {
        XCTAssertEqual(Set(Self.scenarios.keys), Set(Sequencer.Label.allCases))
    }

    /// EXPECTED: a step in Next, in any order within its group. Seen effects are written as
    /// observed; the step is marked done and Next moves on.
    func testLabel_expected() throws {
        var seq = try makeSequencer()
        XCTAssertEqual(seq.next, [step("power_off")])
        XCTAssertEqual(seq.phase, .access)
        try seq.play(["power_off"])
        XCTAssertEqual(seq.entry("power"), .init(value: .off, known: .observed, confidence: 1, sources: ["tap"]))

        let report = try seq.receive(gateOutput(changes: [update("orientation", "underside_up", confidence: 0.85)]))
        XCTAssertEqual(report.labels, [.expected])
        XCTAssertEqual(report.outcomes.first?.step, step("flip_device"))
        XCTAssertEqual(report.outcomes.first?.facts, [fact("orientation")])
        XCTAssertEqual(
            seq.entry("orientation"),
            .init(value: .undersideUp, known: .observed, confidence: 0.85, sources: ["change"]))
        XCTAssertEqual(seq.done[step("flip_device")], .expected)
        XCTAssertEqual(seq.next, [step("peel_foot")])

        // Within a group the order is free: screw 2 before screw 1 is expected.
        try seq.play(["peel_foot"])
        XCTAssertEqual(seq.next, [step("remove_screw_1"), step("remove_screw_2"), step("remove_screw_3")])
        let screw2 = try seq.receive(gateOutput(changes: [update("screw_2", "absent", sources: ["crop"])]))
        XCTAssertEqual(screw2.labels, [.expected])
        XCTAssertEqual(seq.next, [step("remove_screw_1"), step("remove_screw_3")])
    }

    /// RECOVERY STEP: the next step of the recovery path. After an out-of-order attempt (a
    /// screwdriver on the SSD screw before the battery is unplugged), the planner's path is
    /// followed; the path and the warning clear once the broken precondition holds.
    func testLabel_recovery_step() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        let attempt = try seq.receive(
            gateOutput(contacts: [touch(3, .tool("screwdriver"), "slot:ssd_screw")]))
        XCTAssertEqual(attempt.labels, [.outOfOrderAttempt])
        XCTAssertEqual(seq.warnings.map(\.label), [.outOfOrderAttempt])

        _ = try seq.follow(
            Sequencer.Recovery(
                path: [step("unplug_battery")], restores: [fact("battery_connector"): [.unplugged]]))
        XCTAssertEqual(seq.recovery?.path, [step("unplug_battery")])

        _ = try seq.receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
        let report = try seq.answer(vlm("battery_connector", .unplugged, .confirmed))
        XCTAssertEqual(report.labels, [.recoveryStep])
        XCTAssertEqual(report.outcomes.first?.step, step("unplug_battery"))
        XCTAssertEqual(seq.done[step("unplug_battery")], .recoveryStep)
        XCTAssertNil(seq.recovery)
        XCTAssertEqual(seq.warnings, [])
        XCTAssertEqual(report.cleared.map(\.label), [.outOfOrderAttempt])
    }

    /// SKIPPED: a step whose hard preconditions hold, done before a step earlier in the plan. Its
    /// effects are applied and it is marked done; the steps it skipped go on the pending list,
    /// and `pending fixes` is outstanding until they are done (5.6.1).
    func testLabel_skipped() throws {
        var seq = try makeSequencer()
        try seq.play(["power_off", "flip_device"])
        let report = try seq.receive(gateOutput(changes: [update("screw_1", "absent", sources: ["crop"])]))
        XCTAssertEqual(report.labels, [.skipped])
        XCTAssertEqual(report.outcomes.first?.step, step("remove_screw_1"))
        XCTAssertEqual(report.outcomes.first?.missing, [step("peel_foot")])
        XCTAssertEqual(seq.value("screw_1"), .absent)
        XCTAssertEqual(seq.done[step("remove_screw_1")], .skipped)
        XCTAssertEqual(seq.pending, [.skipped(step("peel_foot"))])
        XCTAssertEqual(seq.entry("pending_fixes")?.value, .outstanding)
        XCTAssertEqual(seq.next, [step("peel_foot")])

        try seq.play(["peel_foot"])
        XCTAssertEqual(seq.pending, [])
        XCTAssertEqual(seq.value("pending_fixes"), .noFixes)
        XCTAssertEqual(seq.next, [step("remove_screw_2"), step("remove_screw_3")])
    }

    /// UNDONE: refitting screw 1 while the cover screws are still being removed reverses a done
    /// step of the current phase. Its done flag is cleared, so the step is asked for again.
    func testLabel_undone() throws {
        var seq = try makeSequencer()
        try seq.play(["power_off", "flip_device", "peel_foot", "remove_screw_1"])
        let report = try seq.receive(gateOutput(changes: [update("screw_1", "present", sources: ["crop"])]))
        XCTAssertEqual(report.labels, [.undone])
        XCTAssertEqual(report.outcomes.first?.step, step("refit_screw_1"))
        XCTAssertEqual(report.outcomes.first?.reversed, step("remove_screw_1"))
        XCTAssertEqual(seq.entry("screw_1")?.known, .observed)
        XCTAssertEqual(seq.value("screw_1"), .present)
        XCTAssertNil(seq.done[step("remove_screw_1")])
        XCTAssertNil(seq.done[step("refit_screw_1")])
        XCTAssertEqual(seq.next, [step("remove_screw_1"), step("remove_screw_2"), step("remove_screw_3")])
    }

    /// OUT OF ORDER: the cover forced off with screw 3 still in. The change is applied as observed,
    /// the step is marked done, and the user is asked to check for damage (a transposition, W6).
    func testLabel_out_of_order() throws {
        var seq = try makeSequencer()
        try seq.play(["power_off", "flip_device", "peel_foot", "remove_screw_1", "remove_screw_2"])
        let report = try seq.receive(gateOutput(changes: [update("cover", "removed", sources: ["depth", "change"])]))
        XCTAssertEqual(report.labels, [.outOfOrder])
        let outcome = try XCTUnwrap(report.outcomes.first)
        XCTAssertEqual(outcome.step, step("pry_cover"))
        XCTAssertEqual(outcome.unmet, [fact("screw_3"): [.absent]])
        XCTAssertEqual(outcome.mistake, .transposition)
        XCTAssertEqual(
            seq.entry("cover"), .init(value: .removed, known: .observed, confidence: 0.9, sources: ["depth", "change"]))
        XCTAssertEqual(seq.done[step("pry_cover")], .outOfOrder)
        XCTAssertEqual(seq.next, [step("remove_screw_3")])
        XCTAssertEqual(report.raised.map(\.label), [.outOfOrder])
        XCTAssertEqual(seq.warnings.first?.step, step("pry_cover"))
    }

    /// OUT OF ORDER ATTEMPT: a pry tool at the seam while screw 3 is still in. Nothing has happened
    /// yet, so S is unchanged; a W6 stands, carrying U for the recovery planner (Table 5.7).
    func testLabel_out_of_order_attempt() throws {
        var seq = try makeSequencer()
        try seq.play(["power_off", "flip_device", "peel_foot", "remove_screw_1", "remove_screw_2"])
        let before = seq.state
        let report = try seq.receive(
            gateOutput(contacts: [touch(1, .tool("plastic_pry_tool"), "edge:front")]))
        XCTAssertEqual(report.labels, [.outOfOrderAttempt])
        let outcome = try XCTUnwrap(report.outcomes.first)
        XCTAssertEqual(outcome.step, step("pry_cover"))
        XCTAssertEqual(outcome.unmet, [fact("screw_3"): [.absent]])
        XCTAssertEqual(outcome.mistake, .transposition)
        XCTAssertEqual(outcome.contact?.track, 1)
        XCTAssertEqual(seq.state, before)
        XCTAssertNil(seq.done[step("pry_cover")])
        XCTAssertEqual(seq.warnings.map(\.label), [.outOfOrderAttempt])
        XCTAssertEqual(seq.warnings.first?.unmet, [fact("screw_3"): [.absent]])

        // The attempt warning clears once its broken precondition holds by any route.
        let fixed = try seq.receive(gateOutput(changes: [update("screw_3", "absent", sources: ["crop"])]))
        XCTAssertEqual(fixed.labels, [.expected])
        XCTAssertEqual(fixed.cleared.map(\.label), [.outOfOrderAttempt])
        XCTAssertEqual(seq.warnings, [])
    }

    /// WRONG EXECUTION: a known tool that no step at the region uses, such as a metal pry tool at
    /// the seam where the step needs the plastic spudger (C8 maps tool names to detector classes).
    func testLabel_wrong_execution() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps.dropLast().map { $0 })
        let before = seq.state
        let report = try seq.receive(gateOutput(contacts: [touch(1, .tool("metal_pry_tool"), "edge:front")]))
        XCTAssertEqual(report.labels, [.wrongExecution])
        XCTAssertEqual(report.outcomes.first?.candidates, [step("pry_cover")])
        XCTAssertEqual(report.outcomes.first?.mistake, .wrongExecution)
        XCTAssertEqual(seq.state, before)
        XCTAssertEqual(seq.warnings.map(\.label), [.wrongExecution])

        // The right tool at the same seam is an allowed start, and the wrong-tool warning clears.
        let right = try seq.receive(gateOutput(contacts: [touch(1, .tool("plastic_pry_tool"), "edge:front")]))
        XCTAssertEqual(right.labels, [nil])
        XCTAssertEqual(right.outcomes.first?.step, step("pry_cover"))
        XCTAssertEqual(right.cleared.map(\.label), [.wrongExecution])
    }

    /// VERIFY: the SSD screw comes out while the battery connector, hidden under a hand, still
    /// reads plugged in S. The precondition is in Unk, so the VLM is asked; the facts wait, and S
    /// is unchanged until it answers (Table 5.7).
    func testLabel_verify() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        let before = seq.state
        let report = try seq.receive(
            gateOutput(changes: [update("ssd_screw", "absent", sources: ["crop"])], unknown: ["battery_connector"]))
        XCTAssertEqual(report.labels, [.verify])
        XCTAssertEqual(report.outcomes.first?.step, step("remove_ssd_screw"))
        XCTAssertEqual(report.outcomes.first?.facts, [fact("battery_connector")])
        XCTAssertEqual(report.questions.map(\.reason), [.verify])
        XCTAssertEqual(report.questions.first?.asked, [fact("battery_connector"): [.unplugged]])
        XCTAssertEqual(seq.state, before)
        XCTAssertEqual(seq.waitingFacts, [fact("battery_connector"), fact("ssd_screw")])
        XCTAssertEqual(seq.gateWaiting, ["battery_connector", "ssd_screw"])
    }

    /// OFF GRAPH: a change no step explains, such as the wireless card disturbed. It is applied as
    /// observed, and the VLM decides its kind (Table 5.7, 5.7.2).
    func testLabel_off_graph() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        let report = try seq.receive(gateOutput(changes: [update("wifi_card", "raised", sources: ["depth"])]))
        XCTAssertEqual(report.labels, [.offGraph])
        XCTAssertNil(report.outcomes.first?.step)
        XCTAssertEqual(report.outcomes.first?.facts, [fact("wifi_card")])
        XCTAssertEqual(
            seq.entry("wifi_card"), .init(value: .raised, known: .observed, confidence: 0.9, sources: ["depth"]))
        XCTAssertEqual(seq.next, [step("unplug_battery")])
    }

    /// NO CHANGE: the gate sent no change. S keeps its values; a confirmation only marks its fact
    /// observed with the confidence it came with (5.6, rule 3 of 5.2.1).
    func testLabel_no_change() throws {
        var seq = try makeSequencer()
        let report = try seq.receive(
            gateOutput(confirmations: [update("screw_1", "present", confidence: 0.93, sources: ["crop"])]))
        XCTAssertEqual(report.labels, [.noChange])
        XCTAssertEqual(
            seq.entry("screw_1"), .init(value: .present, known: .observed, confidence: 0.93, sources: ["crop"]))
        XCTAssertEqual(seq.done, [:])
        XCTAssertEqual(seq.next, [step("power_off")])
    }
}
