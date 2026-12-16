import XCTest

@testable import AnchorCore

/// Questions to the VLM and their answers (report 5.6.4, Table 5.7's VERIFY row, 5.8.4, Table 5.9),
/// and hazard clearance (5.9.1; invariants 5 and 6).
final class SequencerQuestionTests: XCTestCase {
    /// The state of `testLabel_verify`: the SSD screw seen out while the battery connector, under a
    /// hand, still reads plugged.
    private func verifyingSSDScrew() throws -> Sequencer {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        let report = try seq.receive(
            gateOutput(changes: [update("ssd_screw", "absent", sources: ["crop"])], unknown: ["battery_connector"]))
        XCTAssertEqual(report.labels, [.verify])
        return seq
    }

    /// Confirmed: the value is applied as observed and labelled like any change, so the unplug step
    /// is marked done; the waiting change is then labelled from the new S (5.6.4, 5.8.4).
    func testConfirmedVerifyLabelsTheStepsInPlanOrder() throws {
        var seq = try verifyingSSDScrew()
        let report = try seq.answer(vlm("battery_connector", .unplugged, .confirmed, confidence: 0.8))
        XCTAssertEqual(report.labels, [.expected, .expected])
        XCTAssertEqual(report.outcomes.map(\.step), [step("unplug_battery"), step("remove_ssd_screw")])
        XCTAssertEqual(
            seq.entry("battery_connector"),
            .init(value: .unplugged, known: .observed, confidence: 0.8, sources: ["vlm"]))
        XCTAssertEqual(
            seq.entry("ssd_screw"), .init(value: .absent, known: .observed, confidence: 0.9, sources: ["crop"]))
        XCTAssertEqual(seq.waitingFacts, [])
        XCTAssertEqual(seq.questions, [])
    }

    /// Rejected: S is kept, and the waiting change is labelled against it: the precondition is now
    /// known not to hold, so the step was done out of order.
    func testRejectedVerifyMakesTheChangeOutOfOrder() throws {
        var seq = try verifyingSSDScrew()
        let report = try seq.answer(vlm("battery_connector", .unplugged, .rejected))
        XCTAssertEqual(report.labels, [.outOfOrder])
        XCTAssertEqual(report.outcomes.first?.unmet, [fact("battery_connector"): [.unplugged]])
        XCTAssertEqual(seq.value("battery_connector"), .plugged)
        XCTAssertEqual(seq.value("ssd_screw"), .absent)
        XCTAssertEqual(seq.waitingFacts, [])
    }

    /// Inconclusive, timed out or refused: nothing is decided, and the facts stay waiting for the
    /// question to be asked again (5.8.4). An answer about a fact no question waits on is ignored.
    func testAnUnsettledAnswerKeepsTheFactsWaiting() throws {
        for outcome in [Sequencer.Answer.Outcome.inconclusive, .timedOut, .refused] {
            var seq = try verifyingSSDScrew()
            let before = seq
            XCTAssertEqual(try seq.answer(vlm("battery_connector", .unplugged, outcome)), Sequencer.Report())
            XCTAssertEqual(seq.state, before.state, outcome.rawValue)
            XCTAssertEqual(seq.waitingFacts, before.waitingFacts, outcome.rawValue)
        }
        var seq = try verifyingSSDScrew()
        XCTAssertEqual(try seq.answer(vlm("screw_1", .absent, .confirmed)), Sequencer.Report())
        XCTAssertEqual(seq.value("screw_1"), .absent)
    }

    /// A change that would end a hazard rule waits for the VLM (5.9.1). A tap never ends it, not
    /// Mark done and not a tapped value; the warning's condition stays in S until the VLM confirms.
    func testATapNeverClearsAHazard() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        let tapped = try seq.tap(.markDone(step("unplug_battery")))
        XCTAssertEqual(tapped.outcomes, [])
        XCTAssertEqual(tapped.questions.map(\.reason), [.hazardClear])
        XCTAssertEqual(tapped.questions.first?.asked, [fact("battery_connector"): [.unplugged]])
        XCTAssertEqual(seq.value("battery_connector"), .plugged)
        XCTAssertNil(seq.done[step("unplug_battery")])

        XCTAssertEqual(try seq.tap(.confirmValue(fact("battery_connector"), .unplugged)), Sequencer.Report())
        XCTAssertEqual(seq.value("battery_connector"), .plugged)
        XCTAssertEqual(seq.waitingFacts, [fact("battery_connector")])

        let confirmed = try seq.answer(vlm("battery_connector", .unplugged, .confirmed))
        XCTAssertEqual(confirmed.labels, [.expected])
        XCTAssertEqual(
            seq.entry("battery_connector"),
            .init(value: .unplugged, known: .observed, confidence: 0.86, sources: ["tap", "vlm"]))
    }

    /// Rejected hazard clearance: the warning stays, and the same change is held until the reading
    /// changes, so the same question is not asked again at once (5.6.4).
    func testARejectedChangeIsHeldUntilItsReadingChanges() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        let unplugged = gateOutput(changes: [update("battery_connector", "unplugged")])
        XCTAssertEqual(try seq.receive(unplugged).questions.map(\.reason), [.hazardClear])
        _ = try seq.answer(vlm("battery_connector", .unplugged, .rejected))
        XCTAssertEqual(seq.value("battery_connector"), .plugged)
        XCTAssertEqual(seq.held, [fact("battery_connector"): .unplugged])

        let again = try seq.receive(unplugged)
        XCTAssertEqual(again.labels, [.noChange])
        XCTAssertEqual(again.questions, [])

        // The reading changes: the camera now clearly sees the connector plugged. The hold ends.
        _ = try seq.receive(gateOutput(confirmations: [update("battery_connector", "plugged")]))
        XCTAssertEqual(seq.held, [:])
        XCTAssertEqual(try seq.receive(unplugged).questions.map(\.reason), [.hazardClear])
    }

    /// Changes that arrive together are checked together: the cover seen removed and the connector
    /// seen unplugged in one frame still need the VLM before the connector counts as unplugged.
    func testAHazardEndedInTheSameFrameItStartsIsStillConfirmed() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps.dropLast().map { $0 })
        let report = try seq.receive(
            gateOutput(changes: [update("cover", "removed"), update("battery_connector", "unplugged")]))
        XCTAssertEqual(report.labels, [.expected])
        XCTAssertEqual(report.outcomes.first?.step, step("pry_cover"))
        XCTAssertEqual(report.questions.map(\.reason), [.hazardClear])
        XCTAssertEqual(seq.value("battery_connector"), .plugged)
    }

    /// No tap can stop the battery hazard from starting (review R1). With the cover still attached,
    /// or released mid-pry, the rule does not hold yet, but a tap that would unplug the connector
    /// still waits for the VLM (5.8.1, 5.9.1; invariants 5 and 16). So when the cover comes off,
    /// the hazard holds at once, and nothing inside may start.
    func testATapBeforeTheCoverComesOffDoesNotUnplugTheBattery() throws {
        let taps: [Sequencer.Tap] = [
            .markDone(step("unplug_battery")), .confirmValue(fact("battery_connector"), .unplugged),
        ]
        for cover in ["attached", "released"] {
            for tap in taps {
                let name = "\(cover), \(tap)"
                var seq = try makeSequencer()
                try seq.play(accessSteps.dropLast().map { $0 })
                let rule = try XCTUnwrap(seq.graph.hazardRules.first)
                if cover == "released" { _ = try seq.receive(gateOutput(changes: [update("cover", "released")])) }

                let tapped = try seq.tap(tap)
                XCTAssertEqual(tapped.outcomes, [], name)
                XCTAssertEqual(tapped.questions.map(\.reason), [.hazardClear], name)
                XCTAssertEqual(seq.value("battery_connector"), .plugged, name)
                XCTAssertNil(seq.done[step("unplug_battery")], name)

                let opened = try seq.receive(gateOutput(changes: [update("cover", "removed")]))
                XCTAssertEqual(opened.labels, [.expected], name)
                XCTAssertTrue(seq.state.holds(rule.when), name)
                XCTAssertEqual(seq.questions.map(\.reason), [.hazardClear], name)
                let reach = try seq.receive(gateOutput(contacts: [touch(3, .tool("screwdriver"), "slot:ssd_screw")]))
                XCTAssertNotEqual(reach.labels, [nil], name)

                // Only the VLM's answer unplugs it.
                let confirmed = try seq.answer(vlm("battery_connector", .unplugged, .confirmed))
                XCTAssertEqual(confirmed.labels, [.expected], name)
                XCTAssertFalse(seq.state.holds(rule.when), name)
            }
        }
    }

    /// An effect written as inferred (Table 5.7) is no evidence either: with partial matching, a
    /// step identified by another of its effects does not unplug the battery in S. The VLM is asked,
    /// and the step is done only once it confirms the withheld effect; rejected, the step stays
    /// undone, so Next still asks for it (review R3).
    func testAnInferredEffectDoesNotEndAHazard() throws {
        let graph = try storageGraph([("/steps/7/eff/wifi_card", .string("raised"))])
        for outcome in [Sequencer.Answer.Outcome.confirmed, .rejected] {
            var seq = try makeSequencer(graph, theta: 0.5)
            try seq.play(accessSteps)
            let rule = try XCTUnwrap(seq.graph.hazardRules.first)
            let report = try seq.receive(gateOutput(changes: [update("wifi_card", "raised")]))
            XCTAssertEqual(report.labels, [.expected])
            XCTAssertEqual(report.outcomes.first?.step, step("unplug_battery"))
            XCTAssertEqual(report.questions.map(\.reason), [.hazardClear])
            XCTAssertEqual(report.questions.first?.asked, [fact("battery_connector"): [.unplugged]])
            XCTAssertEqual(seq.value("battery_connector"), .plugged)
            XCTAssertTrue(seq.state.holds(rule.when))
            XCTAssertNil(seq.done[step("unplug_battery")])
            XCTAssertEqual(report.completed, [])
            XCTAssertEqual(seq.next, [step("unplug_battery")])

            let answered = try seq.answer(vlm("battery_connector", .unplugged, outcome))
            XCTAssertEqual(answered.outcomes, [], outcome.rawValue)
            if outcome == .confirmed {
                XCTAssertEqual(
                    seq.entry("battery_connector"),
                    .init(value: .unplugged, known: .observed, confidence: 0.86, sources: ["vlm"]))
                XCTAssertFalse(seq.state.holds(rule.when))
                XCTAssertEqual(seq.done[step("unplug_battery")], .expected)
                XCTAssertEqual(answered.completed, [step("unplug_battery")])
                XCTAssertEqual(seq.next, [step("remove_ssd_screw")])
            } else {
                XCTAssertEqual(seq.value("battery_connector"), .plugged)
                XCTAssertTrue(seq.state.holds(rule.when))
                XCTAssertNil(seq.done[step("unplug_battery")])
                XCTAssertEqual(answered.completed, [])
                XCTAssertEqual(seq.next, [step("unplug_battery")])
            }
        }
    }

    /// The same step, while the battery connector already waits on a question: its effect cannot
    /// be written, so the step is not done; the answer to that question brings the value in, and
    /// labels the step then (review R3).
    func testAStepWhoseHazardEffectIsWaitingIsNotDoneYet() throws {
        let graph = try storageGraph([("/steps/7/eff/wifi_card", .string("raised"))])
        var seq = try makeSequencer(graph, theta: 0.5)
        try seq.play(accessSteps)
        let parked = try seq.receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
        XCTAssertEqual(parked.questions.map(\.reason), [.hazardClear])

        let raised = try seq.receive(gateOutput(changes: [update("wifi_card", "raised")]))
        XCTAssertEqual(raised.labels, [.expected])
        XCTAssertEqual(raised.outcomes.first?.step, step("unplug_battery"))
        XCTAssertEqual(raised.questions, [])
        XCTAssertNil(seq.done[step("unplug_battery")])
        XCTAssertEqual(seq.value("battery_connector"), .plugged)

        let confirmed = try seq.answer(vlm("battery_connector", .unplugged, .confirmed))
        XCTAssertEqual(confirmed.labels, [.expected])
        XCTAssertEqual(seq.done[step("unplug_battery")], .expected)
        XCTAssertEqual(seq.value("battery_connector"), .unplugged)
    }

    /// Once the battery has been plugged back in as an expected step of reassembly, the rule's
    /// reassembly exception holds (5.9.1), and refitting the cover needs no hazard question.
    func testTheReassemblyExceptionLetsTheCoverCloseWithoutAQuestion() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        try seq.unplugBattery()
        try seq.play([
            "remove_ssd_screw", "remove_ssd", "insert_ssd", "confirm_replacement", "refit_ssd_screw", "plug_battery",
        ])
        XCTAssertEqual(seq.phase, .reassembly)
        let report = try seq.receive(gateOutput(changes: [update("cover", "attached")]))
        XCTAssertEqual(report.labels, [.expected])
        XCTAssertEqual(report.questions, [])
        XCTAssertEqual(seq.value("cover"), .attached)
    }

    /// Two steps explain the same change equally well: the facts wait for the VLM (Algorithm 4).
    /// Confirmed, the tie is broken by the plan order, since a value cannot tell the two apart
    /// (INC-35). Rejected, S is kept and the change is held.
    func testATieIsAskedThenBrokenByPlanOrder() throws {
        let graph = try storageGraph([try appended("/steps", copying: 2, ["id": .string("peel_foot_again")])])
        for outcome in [Sequencer.Answer.Outcome.confirmed, .rejected] {
            var seq = try makeSequencer(graph)
            try seq.play(["power_off", "flip_device"])
            let tie = try seq.receive(gateOutput(changes: [update("foot_rear_left", "peeled")]))
            XCTAssertEqual(tie.labels, [.verify])
            XCTAssertNil(tie.outcomes.first?.step)
            XCTAssertEqual(tie.questions.first?.asked, [fact("foot_rear_left"): [.peeled]])
            XCTAssertEqual(seq.waitingFacts, [fact("foot_rear_left")])

            let report = try seq.answer(vlm("foot_rear_left", .peeled, outcome))
            if outcome == .confirmed {
                XCTAssertEqual(report.labels, [.expected])
                XCTAssertEqual(report.outcomes.first?.step, step("peel_foot"))
                XCTAssertEqual(seq.entry("foot_rear_left")?.sources, ["change", "vlm"])
            } else {
                XCTAssertEqual(report.outcomes, [])
                XCTAssertEqual(seq.value("foot_rear_left"), .attached)
                XCTAssertEqual(seq.held, [fact("foot_rear_left"): .peeled])
            }
        }
    }

    /// The inferred check of CheckAttempt (5.6.2): with partial matching, the SSD seen raised labels
    /// the clip release and writes the clip as released, inferred. Pulling the SSD then asks the VLM
    /// to confirm the clip first; once it is observed, the same pull is an allowed start.
    func testAnInferredPreconditionIsConfirmedBeforeAStart() throws {
        let graph = try storageGraph([
            try appended(
                "/facts", copying: 10,
                ["id": .string("ssd_clip"), "kind": .string("clip"), "initial": .string("engaged")]),
            try appended(
                "/steps", copying: 9,
                [
                    "id": .string("release_ssd_clip"), "type": .string("release_clip"), "target": .string("ssd_clip"),
                    "pre": .object([
                        "ssd_clip": .array([.string("engaged")]), "ssd": .array([.string("seated")]),
                        "battery_connector": .array([.string("unplugged")]),
                    ]),
                    "eff": .object(["ssd_clip": .string("released"), "ssd": .string("raised")]),
                    "engagement_cue": .object([
                        "objects": .array([.string("hand")]), "region": .string("part:ssd_clip"),
                    ]),
                    "reversal": .null, "group": .number(7),
                ]),
            ("/steps/9/pre/ssd_clip", .array([.string("released")])),
        ])
        var seq = try makeSequencer(graph, theta: 0.5)
        try seq.play(accessSteps)
        try seq.unplugBattery()
        let raised = try seq.receive(
            gateOutput(changes: [update("ssd", "raised", confidence: 0.8, sources: ["depth"])]))
        XCTAssertEqual(raised.labels, [.expected])
        XCTAssertEqual(raised.outcomes.first?.step, step("release_ssd_clip"))
        XCTAssertEqual(seq.entry("ssd_clip"), .init(value: .released, known: .inferred, confidence: 0.8, sources: []))
        try seq.play(["remove_ssd_screw"])

        let pull = gateOutput(contacts: [touch(2, .hand, "part:ssd")])
        let first = try seq.receive(pull)
        XCTAssertEqual(first.labels, [.verify])
        XCTAssertEqual(first.outcomes.first?.step, step("remove_ssd"))
        XCTAssertEqual(first.questions.first?.asked, [fact("ssd_clip"): [.released]])
        XCTAssertEqual(seq.warnings, [])

        let confirmed = try seq.answer(vlm("ssd_clip", .released, .confirmed))
        XCTAssertEqual(confirmed.outcomes, [])
        XCTAssertEqual(seq.entry("ssd_clip")?.known, .observed)
        let second = try seq.receive(pull)
        XCTAssertEqual(second.labels, [nil])
        XCTAssertEqual(second.outcomes.first?.step, step("remove_ssd"))
    }

    /// A precondition hidden from the camera does not allow a start at its last value, except a
    /// fact of the step's own target, which the hand is expected to cover (5.6.2).
    func testAnUnseenPreconditionIsConfirmedButAnUnseenTargetIsNot() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        try seq.unplugBattery()
        try seq.play(["remove_ssd_screw"])
        let pull = [touch(2, .hand, "part:ssd")]
        let ownTarget = try seq.receive(gateOutput(contacts: pull, unknown: ["ssd"]))
        XCTAssertEqual(ownTarget.labels, [nil])
        XCTAssertEqual(ownTarget.outcomes.first?.step, step("remove_ssd"))

        let hidden = try seq.receive(gateOutput(contacts: pull, unknown: ["battery_connector", "ssd"]))
        XCTAssertEqual(hidden.labels, [.verify])
        XCTAssertEqual(hidden.questions.first?.asked, [fact("battery_connector"): [.unplugged]])
    }

    /// A fact the gate reports as ambiguous is asked about at once as a fine state, with every value
    /// its kind allows (Table 5.9); the answer is labelled like any change.
    func testAnAmbiguousFactIsAskedAsAFineState() throws {
        var seq = try makeSequencer()
        try seq.play(["power_off", "flip_device"])
        let report = try seq.receive(gateOutput(unknown: ["foot_rear_left"], ambiguous: ["foot_rear_left"]))
        XCTAssertEqual(report.labels, [.noChange])
        XCTAssertEqual(report.questions.map(\.reason), [.fineState])
        XCTAssertEqual(report.questions.first?.asked, [fact("foot_rear_left"): [.attached, .peeled]])
        XCTAssertEqual(seq.waitingFacts, [fact("foot_rear_left")])
        // Asked once: reported again while waiting, no second question.
        XCTAssertEqual(try seq.receive(gateOutput(ambiguous: ["foot_rear_left"])).questions, [])

        let answered = try seq.answer(vlm("foot_rear_left", .peeled, .confirmed, confidence: 0.7))
        XCTAssertEqual(answered.labels, [.expected])
        XCTAssertEqual(answered.outcomes.first?.step, step("peel_foot"))
    }

    /// A tapped value answers a VERIFY the VLM could not settle (5.8.4) and is applied as observed;
    /// a value that would end a hazard still waits for the VLM.
    func testATappedValueAnswersAVerify() throws {
        let graph = try storageGraph([try appended("/steps", copying: 2, ["id": .string("peel_foot_again")])])
        var seq = try makeSequencer(graph)
        try seq.play(["power_off", "flip_device"])
        _ = try seq.receive(gateOutput(changes: [update("foot_rear_left", "peeled")]))
        let tapped = try seq.tap(.confirmValue(fact("foot_rear_left"), .peeled))
        XCTAssertEqual(tapped.labels, [.expected])
        XCTAssertEqual(seq.entry("foot_rear_left")?.sources, ["change", "tap"])

        var hazard = try verifyingSSDScrew()
        let tappedHazard = try hazard.tap(.confirmValue(fact("battery_connector"), .unplugged))
        XCTAssertEqual(tappedHazard.questions.map(\.reason), [.hazardClear])
        XCTAssertEqual(hazard.value("battery_connector"), .plugged)
        XCTAssertEqual(hazard.waitingFacts, [fact("battery_connector"), fact("ssd_screw")])
    }
}
