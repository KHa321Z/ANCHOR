import Foundation
import XCTest

@testable import AnchorCore

/// Algorithm 5 (report 5.7.2): breadth-first search from S to a state where U holds, at most L
/// steps, never breaking a hard precondition; the pending list taken in plan order for a
/// deletion; the path planned again when it no longer fits (5.7.2). L comes from
/// `config/anchor.default.json`.
final class RecoverySearchTests: XCTestCase {
    // MARK: - L

    func testLIsReadFromTheConfiguration() throws {
        let data = try Data(contentsOf: Repo.url("config/anchor.default.json"))
        let configured = try XCTUnwrap(
            (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["L"] as? Int)
        XCTAssertEqual(try configuredSettings().lengthLimit, configured)
        XCTAssertEqual(try configuredSettings().disturbed, .restored)
        XCTAssertThrowsError(try RecoveryPlanner.Settings(lengthLimit: 0)) {
            XCTAssertEqual($0 as? RecoveryPlanner.SettingsError, .outOfRange(name: "L", value: 0))
        }
    }

    /// A path of exactly L steps is found: a chain where each link needs the one before it out.
    func testAPathOfExactlyLStepsIsFound() throws {
        let limit = try configuredSettings().lengthLimit
        let seq = try makeSequencer(try chainGraph(limit))
        let goal: Condition = [fact("link_\(limit)"): [.absent]]
        let fix = try makePlanner().fix(restoring: goal, in: seq)
        XCTAssertEqual(fix.path, (1...limit).map { step("remove_link_\($0)") })
        XCTAssertEqual(assertKeepsHardRules(fix.path ?? [], from: seq)[fact("link_\(limit)")], .absent)
    }

    /// One step more than L is not searched: no path, so the VLM is asked (Table 5.9). The same
    /// chain is found with a limit one longer, so it is the limit that stops it.
    func testAPathLongerThanLAsksTheVLM() throws {
        let limit = try configuredSettings().lengthLimit
        let seq = try makeSequencer(try chainGraph(limit + 1))
        let goal: Condition = [fact("link_\(limit + 1)"): [.absent]]
        let question = try XCTUnwrap(try makePlanner().fix(restoring: goal, in: seq).question)
        XCTAssertEqual(question.reason, .noRecoveryPath)
        XCTAssertEqual(question.attempt, 1)
        XCTAssertEqual(question.restores, goal)
        XCTAssertEqual(question.kinds, [])
        XCTAssertEqual(question.expected, [.init(step: step("remove_link_1"), targetUntouched: true)])

        let longer = RecoveryPlanner(settings: try RecoveryPlanner.Settings(lengthLimit: limit + 1))
        XCTAssertEqual(longer.fix(restoring: goal, in: seq).path?.count, limit + 1)
    }

    /// A fact no step can change gives no path at any length: the VLM is asked.
    func testAFactNoStepChangesAsksTheVLM() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        let goal: Condition = [fact("wifi_card"): [.out]]
        let fix = try makePlanner().fix(restoring: goal, in: seq)
        XCTAssertEqual(fix.question?.reason, .noRecoveryPath)
        XCTAssertEqual(fix.question?.context[fact("wifi_card")], .seated)
        XCTAssertEqual(fix.question?.expected, [.init(step: step("unplug_battery"), targetUntouched: true)])
    }

    // MARK: - The search

    /// Prying with every screw in and the foot on: the shortest path takes the foot off before
    /// screw 3, which is under it; of the paths of that length, the one in plan order is found.
    func testTheShortestPathIsFoundAndKeepsEveryHardRule() throws {
        var seq = try makeSequencer()
        try seq.play(["power_off", "flip_device"])
        _ = try seq.receive(gateOutput(contacts: [touch(1, .tool("plastic_pry_tool"), "edge:front")]))
        let pry = try seq.warning(.outOfOrderAttempt)
        XCTAssertEqual(pry.unmet, [fact("screw_1"): [.absent], fact("screw_2"): [.absent], fact("screw_3"): [.absent]])
        let fix = try XCTUnwrap(try makePlanner().fix(for: pry, in: seq))
        let expected = ["peel_foot", "remove_screw_1", "remove_screw_2", "remove_screw_3"].map(step)
        XCTAssertEqual(fix, .path(Sequencer.Recovery(path: expected, restores: pry.unmet)))
        assertKeepsHardRules(expected, from: seq)
    }

    /// The same inputs always give the same fix (AGENTS.md Section 7).
    func testTheSameInputsGiveTheSameFix() throws {
        var seq = try makeSequencer()
        try seq.play(["power_off", "flip_device"])
        _ = try seq.receive(gateOutput(contacts: [touch(1, .tool("plastic_pry_tool"), "edge:front")]))
        let pry = try seq.warning(.outOfOrderAttempt)
        let first = try makePlanner().fix(for: pry, in: seq)
        for _ in 0..<5 { XCTAssertEqual(try makePlanner().fix(for: pry, in: seq), first) }
    }

    /// INC-34: the reading of reversal preconditions changes which paths are legal. After the
    /// swap, plugging the battery back in needs nothing more under `copy`; under `mirror` the SSD
    /// screw goes back first.
    func testReversalPreconditionsChangeThePath() throws {
        let goal: Condition = [fact("battery_connector"): [.plugged]]
        var paths: [ReversalPreconditions: [StepID]] = [:]
        for reading in ReversalPreconditions.allCases {
            var seq = try makeSequencer(try builtGraph(reading))
            try seq.playThroughSwap()
            let path = try XCTUnwrap(try makePlanner().fix(restoring: goal, in: seq).path, "\(reading)")
            assertKeepsHardRules(path, from: seq)
            paths[reading] = path
        }
        XCTAssertEqual(paths[.copy], [step("plug_battery")])
        XCTAssertEqual(paths[.mirror], [step("refit_ssd_screw"), step("plug_battery")])
    }

    /// INC-34 through the sequencer: a screwdriver on screw 1 before the cover is back. Under
    /// `copy`, refitting the screw needs only its hole empty, so the start is allowed. Under
    /// `mirror`, it needs the cover on, so it is an attempt out of order; the path refits the
    /// cover first, and before that plugs the battery back in, since the refit rule needs every
    /// step before it done (INC-12): the search never plans a refit the sequencer would refuse. The
    /// attempted step is the refit, not the screw's removal (INC-46), so the path ends once the cover
    /// is on, and the user goes on with the screw.
    func testAScrewBeforeTheCoverUnderEachReading() throws {
        for reading in ReversalPreconditions.allCases {
            var seq = try makeSequencer(try builtGraph(reading))
            try seq.playThroughSwap()
            try seq.play(["refit_ssd_screw"])
            let report = try seq.receive(gateOutput(contacts: [touch(1, .tool("screwdriver"), "slot:screw_1")]))
            switch reading {
            case .copy:
                XCTAssertEqual(report.labels, [nil])
                XCTAssertEqual(report.outcomes.first?.step, step("refit_screw_1"))
                XCTAssertEqual(seq.warnings, [])
            case .mirror:
                XCTAssertEqual(report.labels, [.outOfOrderAttempt])
                let attempt = try seq.warning(.outOfOrderAttempt)
                let path = try XCTUnwrap(try makePlanner().fix(for: attempt, in: seq)?.path)
                XCTAssertEqual(attempt.step, step("refit_screw_1"))
                XCTAssertEqual(path, ["plug_battery", "refit_cover"].map(step))
                assertKeepsHardRules(path, from: seq)
            }
        }
    }

    /// The search clears the done flag of a step it reverses, as the sequencer does (INC-41): a path
    /// that unplugs a battery plugged in too early plugs it back in before the cover, since the
    /// sequencer would refuse the refit without it.
    func testAPathRedoesAStepItReversedBeforeTheRefit() throws {
        var seq = try makeSequencer(try builtGraph(.mirror))
        try seq.playThroughSwap()
        _ = try seq.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        XCTAssertEqual(seq.done[step("plug_battery")], .outOfOrder)
        _ = try seq.receive(gateOutput(contacts: [touch(1, .tool("screwdriver"), "slot:screw_1")]))
        let attempt = try seq.warning(.outOfOrderAttempt)
        let path = try XCTUnwrap(try makePlanner().fix(for: attempt, in: seq)?.path)
        XCTAssertEqual(
            Array(path.prefix(4)), ["unplug_battery", "refit_ssd_screw", "plug_battery", "refit_cover"].map(step))
        assertKeepsHardRules(path, from: seq)
    }

    // MARK: - Deletion and the pending list

    /// Report 5.7.2: the pending entries are taken in plan order, not in the order they were
    /// added, and each is reached from the state the one before leaves. Added in reverse, the
    /// battery first and the SSD screw second, the path still refits the screw while the battery
    /// is unplugged, then plugs it in.
    func testPendingEntriesAreTakenInPlanOrder() throws {
        var seq = try makeSequencer()
        try seq.playThroughSwap()
        _ = try seq.deferFix(restoring: [fact("battery_connector"): [.plugged]])
        _ = try seq.deferFix(restoring: [fact("ssd_screw"): [.present]])
        _ = try seq.receive(gateOutput(contacts: [touch(1, .hand, "part:cover")]))
        let closing = try seq.warning(.outOfOrderAttempt)
        XCTAssertEqual(closing.mistake, .deletion)
        // Each fix sits after the step that would restore it.
        let planner = try makePlanner()
        let graphStep = { (id: String) in try XCTUnwrap(seq.step(step(id))) }
        XCTAssertEqual(
            planner.deletionEntries(closing, seq),
            [
                .step(try graphStep("refit_ssd_screw")), .fix([fact("ssd_screw"): [.present]]),
                .step(try graphStep("plug_battery")), .fix([fact("battery_connector"): [.plugged]]),
            ])
        let path = try XCTUnwrap(planner.fix(for: closing, in: seq)?.path)
        XCTAssertEqual(path, [step("refit_ssd_screw"), step("plug_battery")])
        assertKeepsHardRules(path, from: seq)
    }

    /// The battery plugged back in before the SSD screw (SKIPPED under the fixture's reading), then
    /// the cover tried: a deletion. The screw needs the battery unplugged again. INC-38's
    /// `disturbed`: under `restored`, the default proposed, the path plugs the battery back in
    /// before the cover; under `leftAsIs`, report 5.7.2 as written, it ends at the screw. Either way
    /// the cover does not go back over an unplugged battery: unplugging it cleared the done flag of
    /// `plug_battery` (INC-41), so under `leftAsIs` Next asks for that step and the refit waits.
    func testADeletionPathPutsBackWhatItChangedUnderEachReading() throws {
        for disturbed in RecoveryPlanner.Disturbed.allCases {
            var seq = try makeSequencer()
            try seq.playThroughSwap()
            let early = try seq.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
            XCTAssertEqual(early.labels, [.skipped])
            XCTAssertEqual(seq.pending, [.skipped(step("refit_ssd_screw"))])
            _ = try seq.receive(gateOutput(contacts: [touch(1, .hand, "part:cover")]))
            let closing = try seq.warning(.outOfOrderAttempt)
            XCTAssertEqual(closing.mistake, .deletion)

            let planner = try makePlanner(disturbed: disturbed)
            let fix = try XCTUnwrap(planner.fix(for: closing, in: seq))
            guard case .path(let recovery) = fix else { return XCTFail("\(disturbed): \(fix)") }
            assertKeepsHardRules(recovery.path, from: seq)
            switch disturbed {
            case .restored:
                XCTAssertEqual(recovery.path, ["unplug_battery", "refit_ssd_screw", "plug_battery"].map(step))
                XCTAssertEqual(recovery.restores[fact("battery_connector")], [.plugged])
            case .leftAsIs:
                XCTAssertEqual(recovery.path, ["unplug_battery", "refit_ssd_screw"].map(step))
                XCTAssertNil(recovery.restores[fact("battery_connector")])
            }

            // Follow it through the sequencer.
            _ = try seq.follow(recovery)
            _ = try seq.receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
            XCTAssertEqual(try seq.answer(vlm("battery_connector", .unplugged, .confirmed)).labels, [.recoveryStep])
            let screw = try seq.receive(gateOutput(changes: [update("ssd_screw", "present", sources: ["crop"])]))
            XCTAssertEqual(screw.labels, [.recoveryStep])
            XCTAssertEqual(seq.pending, [])
            switch disturbed {
            case .restored:
                XCTAssertEqual(seq.recovery?.path, [step("plug_battery")])
                let plug = try seq.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
                XCTAssertEqual(plug.labels, [.recoveryStep])
                XCTAssertNil(seq.recovery)
                XCTAssertEqual(seq.value("battery_connector"), .plugged)
            case .leftAsIs:
                XCTAssertNil(seq.recovery)
                XCTAssertEqual(seq.value("battery_connector"), .unplugged)
            }
            let refit = try seq.receive(gateOutput(contacts: [touch(2, .hand, "part:cover")]))
            switch disturbed {
            case .restored:
                XCTAssertEqual(refit.labels, [nil])
            case .leftAsIs:
                XCTAssertEqual(refit.labels, [.outOfOrderAttempt])
                XCTAssertEqual(refit.outcomes.first?.missing, [step("plug_battery")])
                XCTAssertEqual(seq.next, [step("plug_battery")])
            }
        }
    }

    /// An entry no step of the graph can restore, such as a cable the graph has no step for: no
    /// path, so the VLM is asked, with every fact the deletion's path must make hold.
    func testAnEntryNoStepRestoresAsksTheVLM() throws {
        var seq = try makeSequencer()
        try seq.playThroughSwap()
        try seq.play(["refit_ssd_screw", "plug_battery"])
        _ = try seq.deferFix(restoring: [fact("wifi_card"): [.out]])
        _ = try seq.receive(gateOutput(contacts: [touch(1, .hand, "part:cover")]))
        let closing = try seq.warning(.outOfOrderAttempt)
        XCTAssertEqual(closing.unmet, [fact("pending_fixes"): [.noFixes]])
        let question = try XCTUnwrap(try makePlanner().fix(for: closing, in: seq)?.question)
        XCTAssertEqual(question.reason, .noRecoveryPath)
        XCTAssertEqual(question.restores, [fact("pending_fixes"): [.noFixes], fact("wifi_card"): [.out]])
    }

    // MARK: - Keeping the path valid (5.7.2)

    /// The user does something other than the path's next step: the path is planned again from
    /// the new state.
    func testThePathIsPlannedAgainWhenTheUserDoesSomethingElse() throws {
        let planner = try makePlanner()
        var seq = try makeSequencer()
        try seq.play(["power_off", "flip_device"])
        _ = try seq.receive(gateOutput(contacts: [touch(1, .tool("plastic_pry_tool"), "edge:front")]))
        let pry = try seq.warning(.outOfOrderAttempt)
        guard case .path(let recovery)? = planner.fix(for: pry, in: seq) else { return XCTFail("no path") }
        _ = try seq.follow(recovery)
        XCTAssertEqual(seq.recovery?.path.first, step("peel_foot"))

        let other = try seq.receive(gateOutput(changes: [update("screw_2", "absent", sources: ["crop"])]))
        XCTAssertEqual(other.labels, [.skipped])
        let revised = try XCTUnwrap(planner.revise(seq, after: other, startedBy: pry))
        XCTAssertEqual(
            revised,
            .path(
                Sequencer.Recovery(
                    path: ["peel_foot", "remove_screw_1", "remove_screw_3"].map(step), restores: recovery.restores)))

        // Following the path is not doing something else: it stands.
        guard case .path(let again) = revised else { return }
        _ = try seq.follow(again)
        let foot = try seq.tap(.markDone(step("peel_foot")))
        XCTAssertEqual(foot.labels, [.recoveryStep])
        XCTAssertNil(planner.revise(seq, after: foot, startedBy: pry))
        XCTAssertEqual(seq.recovery?.path, ["remove_screw_1", "remove_screw_3"].map(step))
    }

    /// Before the next step is shown, its preconditions are checked: if they no longer hold, the
    /// path is planned again from there.
    func testThePathIsPlannedAgainWhenItsNextStepCannotStart() throws {
        var seq = try makeSequencer()
        try seq.play(["power_off", "flip_device"])
        _ = try seq.follow(Sequencer.Recovery(path: [step("remove_screw_3")], restores: [fact("screw_3"): [.absent]]))
        let revised = try makePlanner().revise(seq, after: Sequencer.Report(), startedBy: nil)
        XCTAssertEqual(revised?.path, [step("peel_foot"), step("remove_screw_3")])
        XCTAssertNil(try makePlanner().revise(try makeSequencer(), after: Sequencer.Report(), startedBy: nil))
    }

    /// Review R1 on #130: a deletion's path is planned again as a deletion, entry by entry, each
    /// part at most L steps, with the facts it set out to restore. The whole path may be longer
    /// than L (INC-38), so a single search to its facts within L would find none.
    func testADeletionPathIsPlannedAgainAsADeletion() throws {
        var seq = try makeSequencer()
        try seq.playThroughSwap()
        _ = try seq.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        _ = try seq.receive(gateOutput(contacts: [touch(1, .hand, "part:cover")]))
        let closing = try seq.warning(.outOfOrderAttempt)
        XCTAssertEqual(closing.mistake, .deletion)
        let whole = ["unplug_battery", "refit_ssd_screw", "plug_battery"].map(step)
        XCTAssertEqual(try makePlanner().fix(for: closing, in: seq)?.path, whole)

        // With a limit one shorter than the whole path, each part still fits.
        let planner = RecoveryPlanner(settings: try .init(lengthLimit: whole.count - 1))
        guard case .path(let recovery)? = planner.fix(for: closing, in: seq) else { return XCTFail("no path") }
        XCTAssertEqual(recovery.path, whole)
        _ = try seq.follow(recovery)

        // Something else happens: the path is planned again, still as the deletion's path.
        let other = try seq.receive(gateOutput(changes: [update("wifi_card", "out", sources: ["depth"])]))
        XCTAssertEqual(other.labels, [.offGraph])
        guard case .path(let again)? = planner.revise(seq, after: other, startedBy: closing) else {
            return XCTFail("not planned again as a path")
        }
        XCTAssertEqual(again, recovery)
        _ = try seq.follow(again)

        // Once its first step has unplugged the battery, the battery is still one of the facts
        // to put back under `restored`, though S now starts with it unplugged.
        _ = try seq.receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
        XCTAssertEqual(try seq.answer(vlm("battery_connector", .unplugged, .confirmed)).labels, [.recoveryStep])
        let back = try seq.receive(gateOutput(changes: [update("wifi_card", "seated", sources: ["depth"])]))
        XCTAssertEqual(back.labels, [.offGraph])
        let rest = planner.revise(seq, after: back, startedBy: closing)
        XCTAssertEqual(rest?.path, ["refit_ssd_screw", "plug_battery"].map(step))
        assertKeepsHardRules(rest?.path ?? [], from: seq)
    }
}
