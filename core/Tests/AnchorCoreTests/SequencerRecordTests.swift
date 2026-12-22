import Foundation
import XCTest

@testable import AnchorCore

/// The sequencer's record (report 5.6.1), its settings and inputs, and the rules around the labels:
/// the refit rule (INC-12), the cover's in-between value (5.2.2), the pending list and `loosened`.
final class SequencerRecordTests: XCTestCase {
    func testTheStartingStateIsTheGraphsStartingValues() throws {
        let seq = try makeSequencer()
        XCTAssertEqual(
            seq.entry("battery_connector"), .init(value: .plugged, known: .assumed, confidence: 1, sources: []))
        XCTAssertEqual(seq.entry("orientation")?.known, .observed)
        XCTAssertEqual(seq.state.entries.count, seq.graph.facts.count)
        XCTAssertEqual(seq.gateState["battery_connector"], Gate.Recorded("plugged", .assumed))
        XCTAssertEqual(seq.done, [:])
        XCTAssertEqual(seq.pending, [])
        XCTAssertNil(seq.recovery)
    }

    /// Only validated graphs guide (invariant 4). On `main` a graph's `validated` is what its document
    /// claims; the sequencer refuses one that does not even claim it.
    func testAGraphNotValidatedIsRefused() throws {
        let graph = try storageGraph([("/validated", .bool(false))])
        XCTAssertThrowsError(try makeSequencer(graph)) {
            XCTAssertEqual($0 as? Sequencer.InputError, .graphNotValidated)
        }
    }

    /// The wrong-tool check compares a step's tool with the detector class the asset manifest maps
    /// it to (AGENTS.md 7, Identifiers). A graph step whose tool the map lacks could not be told
    /// apart, so the sequencer refuses the graph rather than guess (review R5 on #127).
    func testAStepWhoseToolTheManifestDoesNotMapIsRefused() throws {
        let graph = try storageGraph()
        let settings = try Sequencer.Settings(theta: 1)
        XCTAssertNoThrow(try Sequencer(graph: graph, settings: settings, toolClasses: fixtureToolClasses()))
        let tools = graph.steps.compactMap(\.tool)
        XCTAssertGreaterThan(Set(tools).count, 1)
        for tool in Set(tools) {
            var classes = try fixtureToolClasses()
            classes[tool] = nil
            XCTAssertThrowsError(try Sequencer(graph: graph, settings: settings, toolClasses: classes)) {
                XCTAssertEqual($0 as? Sequencer.InputError, .unmappedTool(tool.rawValue))
            }
        }
        XCTAssertThrowsError(try Sequencer(graph: graph, settings: settings, toolClasses: [:])) {
            XCTAssertEqual($0 as? Sequencer.InputError, .unmappedTool(tools[0].rawValue))
        }
    }

    func testSettingsComeFromTheConfigurationByName() throws {
        let config = try Data(contentsOf: Repo.url("config/anchor.default.json"))
        XCTAssertEqual(try JSONDecoder().decode(Sequencer.Settings.self, from: config).theta, 1)
        for theta in [0, -0.5, 1.01, .nan] {
            XCTAssertThrowsError(try Sequencer.Settings(theta: theta)) {
                XCTAssertEqual(
                    ($0 as? Sequencer.SettingsError).map { if case .outOfRange(let name, _) = $0 { name } else { "" } },
                    "theta")
            }
        }
    }

    /// Input that names something the graph lacks is refused whole, before anything is written.
    func testInputOutsideTheGraphIsRefusedWithoutAWrite() throws {
        var seq = try makeSequencer()
        let before = seq
        let refusals: [(String, () throws -> Sequencer.Report, Sequencer.InputError)] = [
            (
                "unknown fact",
                { try seq.receive(gateOutput(changes: [update("screw_1", "absent"), update("screw_9", "absent")])) },
                .unknownFact("screw_9")
            ),
            (
                "unknown value", { try seq.receive(gateOutput(changes: [update("screw_1", "open")])) },
                .unknownValue(fact: "screw_1", value: "open")
            ),
            (
                "value of another kind", { try seq.receive(gateOutput(changes: [update("screw_1", "plugged")])) },
                .unknownValue(fact: "screw_1", value: "plugged")
            ),
            ("unknown step", { try seq.tap(.markDone(step("remove_screw_9"))) }, .unknownStep("remove_screw_9")),
            (
                "unknown recovery step", { try seq.follow(.init(path: [step("fly")], restores: [:])) },
                .unknownStep("fly")
            ),
            (
                "score out of range",
                { try seq.answer(vlm("battery_connector", .unplugged, .confirmed, confidence: 1.2)) }, .notAScore(1.2)
            ),
        ]
        for (name, call, expected) in refusals {
            XCTAssertThrowsError(try call(), name) { XCTAssertEqual($0 as? Sequencer.InputError, expected, name) }
            XCTAssertEqual(seq.state, before.state, name)
            XCTAssertEqual(seq.done, before.done, name)
        }
    }

    /// The closed lists the sequencer writes are the contracts' (invariant 2): labels and mistake
    /// kinds from C6's vocabulary, question reasons from Table 5.9, answer outcomes from C2.
    func testClosedListsMatchTheContracts() throws {
        let vocabulary = try Repo.json("contracts/vocabulary.schema.json")
        let observations = try Repo.json("contracts/observations.schema.json")
        XCTAssertEqual(Sequencer.Label.allCases.map(\.rawValue), vocabulary["/$defs/label/enum"]?.strings)
        XCTAssertEqual(Sequencer.MistakeKind.allCases.map(\.rawValue), vocabulary["/$defs/mistake_kind/enum"]?.strings)
        XCTAssertEqual(Gate.Known.allCases.map(\.rawValue), vocabulary["/$defs/known/enum"]?.strings)
        let reasons = Set(vocabulary["/$defs/vlm_reason/enum"]?.strings ?? [])
        XCTAssertTrue(Set(Sequencer.Question.Reason.allCases.map(\.rawValue)).isSubset(of: reasons))
        XCTAssertEqual(
            Sequencer.Answer.Outcome.allCases.map(\.rawValue),
            observations["/$defs/vlm/properties/outcome/enum"]?.strings)
    }

    /// Only a tap sets `loosened` (D20, INC-02): Mark done on a captive screw's step writes it, with
    /// the source `tap`; a VLM answer that would set it is refused.
    func testOnlyATapLoosensACaptiveScrew() throws {
        let graph = try storageGraph([
            ("/steps/3/type", .string("loosen_captive_fastener")), ("/steps/3/eff/screw_1", .string("loosened")),
        ])
        var seq = try makeSequencer(graph)
        try seq.play(["power_off", "flip_device", "peel_foot", "remove_screw_1"])
        XCTAssertEqual(seq.entry("screw_1"), .init(value: .loosened, known: .observed, confidence: 1, sources: ["tap"]))
        XCTAssertThrowsError(try seq.answer(vlm("screw_2", .loosened, .confirmed))) {
            XCTAssertEqual($0 as? Sequencer.InputError, .loosenedOnlyByTap)
        }
    }

    /// INC-12: closing the cover while a step before it in the plan is undone is a deletion (5.7.1),
    /// whether caught as it starts or once done. The fact precondition `pending fixes: none` is
    /// checked as any other.
    func testTheRefitRuleTypesAMissingStepAsADeletion() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        try seq.unplugBattery()
        try seq.play(["remove_ssd_screw", "remove_ssd", "insert_ssd", "confirm_replacement", "refit_ssd_screw"])

        let attempt = try seq.receive(gateOutput(contacts: [touch(2, .hand, "part:cover")]))
        XCTAssertEqual(attempt.labels, [.outOfOrderAttempt])
        XCTAssertEqual(attempt.outcomes.first?.step, step("refit_cover"))
        XCTAssertEqual(attempt.outcomes.first?.missing, [step("plug_battery")])
        XCTAssertEqual(attempt.outcomes.first?.unmet, [:])
        XCTAssertEqual(attempt.outcomes.first?.mistake, .deletion)

        let closed = try seq.receive(gateOutput(changes: [update("cover", "attached")]))
        XCTAssertEqual(closed.labels, [.outOfOrder])
        XCTAssertEqual(closed.outcomes.first?.missing, [step("plug_battery")])
        XCTAssertEqual(closed.outcomes.first?.mistake, .deletion)
        XCTAssertEqual(seq.value("cover"), .attached)
        XCTAssertEqual(seq.done[step("refit_cover")], .outOfOrder)
        // The attempt has happened: its warning gives way to the one for the done step, which
        // still names the missing step for the recovery planner.
        XCTAssertEqual(closed.cleared.map(\.label), [.outOfOrderAttempt])
        XCTAssertEqual(seq.warnings.map(\.label), [.outOfOrder])
        XCTAssertEqual(seq.warnings.first?.missing, [step("plug_battery")])
    }

    /// Report 5.6.1, 5.2.3 (INC-41): a RECOVERY STEP that reverses a done step clears its done flag,
    /// so the refit rule asks for that step again. The battery is plugged in before the SSD screw,
    /// the path unplugs it and refits the screw, and the cover goes back without the path's last
    /// step: a deletion, not an expected refit over an unplugged battery.
    func testARecoveryStepClearsTheDoneFlagOfTheStepItReverses() throws {
        var seq = try makeSequencer()
        try seq.playThroughSwap()
        _ = try seq.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        XCTAssertEqual(seq.done[step("plug_battery")], .skipped)
        _ = try seq.receive(gateOutput(contacts: [touch(1, .hand, "part:cover")]))
        let closing = try seq.warning(.outOfOrderAttempt)
        guard case .path(let recovery)? = try makePlanner().fix(for: closing, in: seq) else {
            return XCTFail("no path")
        }
        XCTAssertEqual(recovery.path, ["unplug_battery", "refit_ssd_screw", "plug_battery"].map(step))
        _ = try seq.follow(recovery)
        _ = try seq.receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
        XCTAssertEqual(try seq.answer(vlm("battery_connector", .unplugged, .confirmed)).labels, [.recoveryStep])
        XCTAssertNil(seq.done[step("plug_battery")])
        XCTAssertEqual(seq.done[step("unplug_battery")], .recoveryStep)
        let screw = try seq.receive(gateOutput(changes: [update("ssd_screw", "present", sources: ["crop"])]))
        XCTAssertEqual(screw.labels, [.recoveryStep])
        XCTAssertEqual(seq.next, [step("plug_battery")])

        // The path's last step left out.
        var closed = seq
        let refit = try closed.receive(gateOutput(changes: [update("cover", "attached", sources: ["depth"])]))
        XCTAssertEqual(refit.labels, [.outOfOrder])
        XCTAssertEqual(refit.raised.map(\.mistake), [.deletion])
        XCTAssertEqual(refit.raised.map(\.missing), [[step("plug_battery")]])

        // The path followed to its end: the step later in the plan clears nothing before it, and
        // the cover is the next expected step.
        XCTAssertEqual(
            try seq.receive(gateOutput(changes: [update("battery_connector", "plugged")])).labels, [.recoveryStep])
        XCTAssertEqual(seq.done[step("unplug_battery")], .recoveryStep)
        XCTAssertEqual(seq.next, [step("refit_cover")])
        XCTAssertEqual(
            try seq.receive(gateOutput(changes: [update("cover", "attached", sources: ["depth"])])).labels, [.expected])
        XCTAssertEqual(seq.warnings, [])
    }

    /// The same with the battery plugged in during the swap: the reversed step belongs to a later
    /// phase than the current one, and is still asked for again.
    func testARecoveryStepClearsTheFlagOfAStepOfALaterPhase() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        try seq.unplugBattery()
        _ = try seq.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        XCTAssertEqual(seq.done[step("plug_battery")], .skipped)
        XCTAssertEqual(seq.phase, .swap)
        _ = try seq.receive(gateOutput(contacts: [touch(1, .tool("screwdriver"), "slot:ssd_screw")]))
        let attempt = try seq.warning(.outOfOrderAttempt)
        guard case .path(let recovery)? = try makePlanner().fix(for: attempt, in: seq) else {
            return XCTFail("no path")
        }
        XCTAssertEqual(recovery.path, [step("unplug_battery")])
        _ = try seq.follow(recovery)
        _ = try seq.receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
        XCTAssertEqual(try seq.answer(vlm("battery_connector", .unplugged, .confirmed)).labels, [.recoveryStep])
        XCTAssertNil(seq.done[step("plug_battery")])
        try seq.play(swapSteps + ["refit_ssd_screw"])
        XCTAssertEqual(seq.next, [step("plug_battery")])
    }

    /// The same with no path followed (INC-41): the battery plugged in during the swap and unplugged
    /// again. The unplugging keeps its label, SKIPPED, since UNDONE is for the current phase
    /// (5.6.3), but `plug_battery` is asked for again and the cover does not close without it.
    func testASkippedStepClearsTheFlagOfTheLaterStepItReverses() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        try seq.unplugBattery()
        _ = try seq.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        XCTAssertEqual(seq.done[step("plug_battery")], .skipped)
        _ = try seq.receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
        XCTAssertEqual(try seq.answer(vlm("battery_connector", .unplugged, .confirmed)).labels, [.skipped])
        XCTAssertNil(seq.done[step("plug_battery")])
        XCTAssertNotNil(seq.done[step("unplug_battery")])
        try seq.play(swapSteps + ["refit_ssd_screw"])
        XCTAssertEqual(seq.next, [step("plug_battery")])
        let refit = try seq.receive(gateOutput(changes: [update("cover", "attached", sources: ["depth"])]))
        XCTAssertEqual(refit.labels, [.outOfOrder])
        XCTAssertEqual(refit.raised.map(\.mistake), [.deletion])
        XCTAssertEqual(refit.raised.map(\.missing), [[step("plug_battery")]])
    }

    /// OUT OF ORDER marks a step done too, so it clears the same flags (INC-41): the SSD screw taken
    /// out again after the battery is back in is asked for again before the cover.
    func testAnOutOfOrderStepClearsTheFlagOfTheLaterStepItReverses() throws {
        var seq = try makeSequencer()
        try seq.playThroughSwap()
        try seq.play(["refit_ssd_screw", "plug_battery"])
        let screw = try seq.receive(gateOutput(changes: [update("ssd_screw", "absent", sources: ["crop"])]))
        XCTAssertEqual(screw.labels, [.outOfOrder])
        XCTAssertEqual(screw.raised.map(\.step), [step("remove_ssd_screw")])
        XCTAssertNil(seq.done[step("refit_ssd_screw")])
        XCTAssertNotNil(seq.done[step("plug_battery")])
        XCTAssertEqual(seq.next, [step("refit_ssd_screw")])
        // A step inside is left again, so the reassembly exception ends (5.9.1): the battery is live,
        // and closing the cover, which would end the hazard, is confirmed by the VLM first.
        let rule = try XCTUnwrap(seq.graph.hazardRules.first)
        XCTAssertFalse(seq.excepted(rule))
        let closing = try seq.receive(gateOutput(changes: [update("cover", "attached", sources: ["depth"])]))
        XCTAssertEqual(closing.questions.map(\.reason), [.hazardClear])
        let refit = try seq.answer(vlm("cover", .attached, .confirmed))
        XCTAssertEqual(refit.labels, [.outOfOrder])
        XCTAssertEqual(refit.raised.map(\.missing), [[step("refit_ssd_screw")]])
    }

    /// A session done in order clears no done flag, though each reassembly step reverses an earlier one.
    func testNormalProgressClearsNoDoneFlag() throws {
        for graph in [try storageGraph(), try builtGraph(.copy), try builtGraph(.mirror)] {
            var seq = try makeSequencer(graph)
            try seq.playThroughSwap()
            while let id = seq.next.first {
                let before = Set(seq.done.keys)
                try seq.play([id.rawValue])
                XCTAssertEqual(Set(seq.done.keys), before.union([id]))
            }
            XCTAssertEqual(Set(seq.done.keys), Set(graph.steps.map(\.id)))
        }
    }

    /// Report 5.2.3 (INC-41): the refit waits for `pending fixes: none`, so a SKIPPED step puts
    /// neither the refit nor a step after it on the pending list. On a graph built under INC-34's
    /// `copy`, the foot pressed back before the cover skips the refit and the cover screws; all of
    /// them stay in Next's order, and the cover may still go back.
    func testASkippedRefitDoesNotWaitForItself() throws {
        var seq = try makeSequencer(try builtGraph(.copy))
        try seq.playThroughSwap()
        try seq.play(["refit_ssd_screw", "plug_battery"])
        let foot = try seq.receive(gateOutput(changes: [update("foot_rear_left", "attached")]))
        XCTAssertEqual(foot.labels, [.skipped])
        XCTAssertEqual(
            foot.outcomes.first?.missing, ["refit_cover", "refit_screw_1", "refit_screw_2", "refit_screw_3"].map(step))
        XCTAssertEqual(seq.pending, [])
        XCTAssertEqual(seq.value("pending_fixes"), .noFixes)
        XCTAssertEqual(seq.next, [step("refit_cover")])
        let touched = try seq.receive(gateOutput(contacts: [touch(1, .hand, "part:cover")]))
        XCTAssertEqual(touched.labels, [nil])
        let refit = try seq.receive(gateOutput(changes: [update("cover", "attached", sources: ["depth"])]))
        XCTAssertEqual(refit.labels, [.expected])
        XCTAssertEqual(seq.warnings, [])
        XCTAssertEqual(seq.next, ["refit_screw_1", "refit_screw_2", "refit_screw_3"].map(step))
    }

    /// Review R1 on #135: the same when the refit is already done and so is not in M. The cover is
    /// closed without the battery, the laptop turned over before the cover screws and back, and the
    /// cover reopened: the refit does not wait for the screws that come after it.
    func testAStepSkippedAfterTheRefitDoesNotBlockTheNextRefit() throws {
        var seq = try makeSequencer()
        try seq.playThroughSwap()
        try seq.play(["refit_ssd_screw"])
        func see(_ fact: String, _ value: String) throws -> [Sequencer.Label?] {
            try seq.receive(gateOutput(changes: [update(fact, value)])).labels
        }
        XCTAssertEqual(try see("cover", "attached"), [.outOfOrder])
        XCTAssertEqual(try see("orientation", "lid_up"), [.skipped])
        XCTAssertEqual(seq.pending, [.skipped(step("plug_battery"))])
        _ = try see("orientation", "underside_up")
        _ = try see("cover", "removed")
        XCTAssertNil(seq.done[step("refit_cover")])
        XCTAssertEqual(try see("battery_connector", "plugged"), [.expected])
        XCTAssertEqual(seq.pending, [])
        XCTAssertEqual(seq.next, [step("refit_cover")])
        let touched = try seq.receive(gateOutput(contacts: [touch(1, .hand, "part:cover")]))
        XCTAssertEqual(touched.labels, [nil])
        XCTAssertEqual(try see("cover", "attached"), [.expected])
        XCTAssertEqual(seq.warnings, [])
    }

    /// The steps before the refit still wait on the pending list, and the refit for them.
    func testAStepSkippedBeforeTheRefitStillBlocksIt() throws {
        var seq = try makeSequencer(try builtGraph(.copy))
        try seq.playThroughSwap()
        try seq.play(["refit_ssd_screw"])
        let foot = try seq.receive(gateOutput(changes: [update("foot_rear_left", "attached")]))
        XCTAssertEqual(foot.labels, [.skipped])
        XCTAssertEqual(seq.pending, [.skipped(step("plug_battery"))])
        XCTAssertEqual(seq.value("pending_fixes"), .outstanding)
        let touched = try seq.receive(gateOutput(contacts: [touch(1, .hand, "part:cover")]))
        XCTAssertEqual(touched.labels, [.outOfOrderAttempt])
        XCTAssertEqual(touched.outcomes.first?.mistake, .deletion)
        XCTAssertEqual(touched.outcomes.first?.missing, [step("plug_battery")])
    }

    /// Report 5.2.2: the cover's change to `released`, or back to `attached` outside reassembly, is
    /// applied as observed but labels no step.
    func testTheCoversInBetweenValueLabelsNothing() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps.dropLast().map { $0 })
        let released = try seq.receive(gateOutput(changes: [update("cover", "released")]))
        XCTAssertEqual(released.outcomes, [])
        XCTAssertEqual(seq.entry("cover")?.value, .released)
        XCTAssertEqual(seq.entry("cover")?.known, .observed)
        let back = try seq.receive(gateOutput(changes: [update("cover", "attached")]))
        XCTAssertEqual(back.outcomes, [])
        XCTAssertEqual(seq.value("cover"), .attached)
        XCTAssertEqual(seq.next, [step("pry_cover")])
    }

    /// A fix that can wait goes on the pending list, which sets `pending fixes` to outstanding until
    /// its facts hold again, by any route (5.6.1, 5.7.1).
    func testADeferredFixIsPendingUntilItsFactsHold() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        let restore: Condition = [fact("wifi_card"): [.seated]]
        _ = try seq.receive(gateOutput(changes: [update("wifi_card", "raised")]))
        _ = try seq.deferFix(restoring: restore)
        XCTAssertEqual(seq.pending, [.fix(restore)])
        XCTAssertEqual(seq.value("pending_fixes"), .outstanding)
        _ = try seq.receive(gateOutput(changes: [update("wifi_card", "seated")]))
        XCTAssertEqual(seq.pending, [])
        XCTAssertEqual(seq.value("pending_fixes"), .noFixes)
    }

    /// The same inputs always give the same outputs (AGENTS.md Section 7), whatever the order the
    /// changes of one frame are listed in.
    func testTheSameInputsGiveTheSameOutputs() throws {
        let changes = [update("screw_1", "absent"), update("screw_2", "absent"), update("wifi_card", "out")]
        var reports: [Sequencer.Report] = []
        for order in [changes, changes.reversed()] {
            var seq = try makeSequencer()
            try seq.play(["power_off", "flip_device", "peel_foot"])
            reports.append(try seq.receive(gateOutput(changes: order)))
        }
        XCTAssertEqual(reports[0], reports[1])
        XCTAssertEqual(reports[0].labels, [.expected, .expected, .offGraph])
    }
}
