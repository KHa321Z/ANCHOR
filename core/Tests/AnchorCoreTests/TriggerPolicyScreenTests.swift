import Foundation
import XCTest

@testable import AnchorCore

/// What each run shows besides the thresholds and the limit: the current step's widgets, the
/// sequencer's cards, ids and announcements (6.6.1 step 3), the screen states and dimming (step 6,
/// Section 4.8), a step's hazard note (INC-10), and the input the policy refuses.
final class TriggerPolicyScreenTests: XCTestCase {
    /// The step view of Figure 4.4 (S4): the current step's tool, the rings on its group's screws
    /// with a tick on the one done, its movement and its text, in priority order.
    func testTheStepView() throws {
        var session = try PolicySession()
        try session.play(["power_off", "flip_device", "peel_foot", "remove_screw_1"])
        let commands = try session.run()
        XCTAssertEqual(commands.screenState, .normal)
        XCTAssertEqual(commands.step, StepID("remove_screw_2"))
        XCTAssertEqual(commands.group, 4)
        XCTAssertEqual(commands.ids, ["remove_screw_2.W3", "group4.W1", "remove_screw_2.W2", "group4.W4"])
        XCTAssertEqual(
            commands.widget("remove_screw_2.W3")?.content,
            .tool(.init(tool: ToolName("precision_screwdriver"), bit: "PH0")))
        let movement = try XCTUnwrap(commands.widget("remove_screw_2.W2"))
        guard case .movement(let content) = movement.content else { return XCTFail("not a movement") }
        XCTAssertEqual(content.asset, AssetName("curved_arrow"))
        XCTAssertFalse(content.endCue, "a screw turned out has no end position to outline")
        let text = try XCTUnwrap(commands.widget("group4.W4"))
        XCTAssertEqual(text.face, .underside)
        XCTAssertEqual(text.content, .information(.init(kind: .step, text: "Remove screw 2.")))
        XCTAssertTrue(commands.widgets.allSatisfy { !$0.dimmed && $0.isNew })
    }

    /// A widget kept from the last run is not announced again; a new step's are. The group's
    /// rings and text keep their ids across the group's steps and are updated in place.
    func testOnlyNewWidgetsAreAnnounced() throws {
        var session = try PolicySession()
        try session.play(["power_off", "flip_device", "peel_foot"])
        XCTAssertTrue(try session.run().widgets.allSatisfy(\.isNew))
        XCTAssertTrue(try session.run().widgets.allSatisfy { !$0.isNew }, "nothing changed")
        try session.play(["remove_screw_1"])
        let commands = try session.run()
        XCTAssertEqual(commands.widgets.filter(\.isNew).map(\.id), ["remove_screw_2.W3", "remove_screw_2.W2"])
        XCTAssertEqual(commands.seq, 2)
    }

    /// The first stall shows the step's W1, W3 and W4 again, as new, from the stall (5.7.3, 6.6.1).
    func testTheFirstStallRepeatsTheStep() throws {
        var session = try PolicySession()
        try session.play(["power_off", "flip_device", "peel_foot"])
        try session.run()
        let commands = try session.run(firstStall: true)
        XCTAssertEqual(commands.widgets.filter(\.isNew).map(\.id), ["remove_screw_1.W3", "group4.W1", "group4.W4"])
        XCTAssertEqual(commands.widgets.filter { $0.origin == .stall }.count, 3)
        XCTAssertEqual(commands.widget("remove_screw_1.W2")?.origin, .step)
    }

    /// The corrective state (S5, Figure 4.5): a W6 for prying the cover with its screws in, whose
    /// fix is "do U first" (Table 5.13), the steps that remove the screws; the step's widgets are
    /// dimmed; dismissing it takes it away (FR-11).
    func testTheCorrectiveState() throws {
        var session = try PolicySession()
        try session.play(["power_off", "flip_device", "peel_foot"])
        try session.receive(gateOutput(contacts: [touch(4, .tool("plastic_pry_tool"), "edge:front")]))
        let warning = try XCTUnwrap(session.sequencer.warnings.first)
        let fix = [StepID("remove_screw_1"), StepID("remove_screw_2"), StepID("remove_screw_3")]
        let commands = try session.run()
        XCTAssertEqual(commands.screenState, .corrective)
        let card = try XCTUnwrap(commands.widget("warning.\(warning.id)"))
        XCTAssertTrue(card.dismissible)
        XCTAssertEqual(card.step, StepID("pry_cover"))
        XCTAssertEqual(card.face, .underside)
        XCTAssertEqual(
            card.content,
            .corrective(
                .init(
                    label: .outOfOrderAttempt, mistake: .transposition,
                    text: "Stop. First: Remove screw 1. Remove screw 2. Remove screw 3.", fix: fix)))
        XCTAssertTrue(commands.widgets.dropFirst().allSatisfy { $0.dimReasons == [.corrective] })
        let planned = try session.run(fixes: [warning.id: [StepID("remove_screw_3")]])
        guard case .corrective(let content)? = planned.widget(card.id)?.content else { return XCTFail("no card") }
        XCTAssertEqual(content.fix, [StepID("remove_screw_3")], "the planner's path, when given, is the fix")
        XCTAssertEqual(content.text, "Stop. First: Remove screw 3.")
        try session.tap(.dismissWarning(track: 4))
        let after = try session.run()
        XCTAssertEqual(after.screenState, .normal)
        XCTAssertTrue(after.of(.w6).isEmpty)
    }

    /// A wrong tool: the W6 and the W3 of the tool the step needs, naming the class seen
    /// (Table 5.13).
    func testAWrongTool() throws {
        var session = try PolicySession()
        try session.play(["power_off", "flip_device", "peel_foot"])
        try session.receive(gateOutput(contacts: [touch(6, .tool("plastic_pry_tool"), "slot:screw_2")]))
        let warning = try XCTUnwrap(session.sequencer.warnings.first)
        XCTAssertEqual(warning.label, .wrongExecution)
        let commands = try session.run()
        XCTAssertEqual(commands.of(.w6).map(\.id), ["warning.\(warning.id)"])
        let tool = try XCTUnwrap(commands.widget("warning.\(warning.id).W3"))
        XCTAssertEqual(
            tool.content,
            .tool(.init(tool: ToolName("precision_screwdriver"), bit: "PH0", wrongTool: ClassName("plastic_pry_tool"))))
        XCTAssertEqual(tool.targets, [FactID("screw_2")])
    }

    /// A finished change out of order: the card asks for a damage check on the part (Table 5.7).
    func testAChangeOutOfOrderAsksForADamageCheck() throws {
        var session = try PolicySession()
        try session.play(["power_off", "flip_device", "peel_foot"])
        try session.receive(gateOutput(changes: [update("cover", "removed")]))
        let commands = try session.run()
        let card = try XCTUnwrap(commands.of(.w6).first)
        guard case .corrective(let content) = card.content else { return XCTFail("not a card") }
        XCTAssertEqual(content.label, .outOfOrder)
        XCTAssertEqual(content.checkDamage, [FactID("cover")])
        XCTAssertEqual(content.text, "Done out of order. Check the bottom cover for damage.")
        XCTAssertEqual(commands.hazardBanners.count, 1, "and the cover is off: the hazard state")
        XCTAssertEqual(commands.screenState, .hazard)
    }

    /// A step skipped puts the pending list on screen (Table 5.13).
    func testThePendingList() throws {
        var session = try PolicySession()
        try session.play(["power_off"])
        try session.tap(.markDone(StepID("peel_foot")))
        XCTAssertEqual(session.sequencer.pending, [.skipped(StepID("flip_device"))])
        let pending = try XCTUnwrap(try session.run().widget("pending.W4"))
        XCTAssertEqual(
            pending.content,
            .information(
                .init(
                    kind: .pending, text: "Still to do: Close the lid and turn the laptop over.",
                    pending: ["flip_device"])))
    }

    /// While a recovery path stands, the screen guides its first step, even one already done: the
    /// sequencer labels that step, and only that one, RECOVERY STEP (5.6.1, Table 5.7). Here the
    /// battery went back in before the SSD screw, and the path (CORE-05's deletion path for it)
    /// starts by unplugging it again (review R1 on #132).
    func testARecoveryPathThatStartsWithADoneStep() throws {
        var session = try PolicySession()
        try session.play(toTheBattery)
        try session.unplugBattery()
        try session.play(Array(policySwapSteps.dropLast()))
        try session.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        XCTAssertNotNil(session.sequencer.done[StepID("unplug_battery")])
        let path = ["unplug_battery", "refit_ssd_screw", "plug_battery"].map { StepID($0) }
        try session.follow(.init(path: path, restores: [FactID("ssd_screw"): [.present]]))
        XCTAssertEqual(session.sequencer.recovery?.path, path)
        let commands = try session.run()
        XCTAssertEqual(commands.step, StepID("unplug_battery"))
        XCTAssertNotNil(commands.widget("unplug_battery.W2"))
        XCTAssertEqual(commands.hazardBanners.count, 1, "the battery is plugged in with the cover off")
    }

    // MARK: - A step's own hazard note (5.9.1; ADR-BOOT-03-widget-commands; INC-10)

    /// The note shows from the step's allowed start until it is done, without setting the hazard
    /// state. Whether it dims the other widgets is `core.step_note_dims_others`: each value.
    func testAStepNoteAndTheDimmingOption() throws {
        for dims in [true, false] {
            var session = try PolicySession(settings: policySettings(stepNoteDimsOthers: dims))
            try session.play([
                "power_off", "flip_device", "peel_foot", "remove_screw_1", "remove_screw_2", "remove_screw_3",
            ])
            XCTAssertNil(try session.run().widget("pry_cover.note"), "not under way yet")
            try session.receive(
                gateOutput(contacts: [touch(1, .tool("plastic_pry_tool"), "edge:front", confidence: 0.86)]))
            let commands = try session.run()
            let note = try XCTUnwrap(commands.widget("pry_cover.note"))
            XCTAssertEqual(note.origin, .stepNote)
            XCTAssertEqual(note.confidence, 0.86)
            XCTAssertFalse(note.override)
            XCTAssertEqual(
                note.content, .hazard(.init(text: "The cover clips crack if forced.", part: FactID("cover"))))
            XCTAssertEqual(commands.screenState, .normal, "a note is not a hazard state")
            for widget in commands.widgets where widget.id != note.id {
                XCTAssertEqual(widget.dimReasons, dims ? [.stepNote] : [], "\(widget.id), dims \(dims)")
            }
            try session.receive(gateOutput(changes: [update("cover", "removed")]))
            XCTAssertNil(try session.run().widget("pry_cover.note"), "done")
        }
    }

    /// The note ends when another step becomes current: here, screw 2 started while screw 3's
    /// note shows (a note given to screw 3 for the test).
    func testANoteEndsWhenAnotherStepBecomesCurrent() throws {
        var session = try PolicySession(graph: storageGraph([("/steps/5/hazard", .string("Mind the foot."))]))
        try session.play(["power_off", "flip_device", "peel_foot", "remove_screw_1"])
        try session.receive(gateOutput(contacts: [touch(1, .tool("screwdriver"), "slot:screw_3")]))
        XCTAssertNotNil(try session.run().widget("remove_screw_3.note"))
        XCTAssertEqual(session.runs.last?.step, StepID("remove_screw_3"), "the step under way is current")
        try session.receive(gateOutput(contacts: [touch(2, .tool("screwdriver"), "slot:screw_2")]))
        let commands = try session.run()
        XCTAssertNil(commands.widget("remove_screw_3.note"))
        XCTAssertEqual(commands.step, StepID("remove_screw_2"))
    }

    /// A step started by a tap shows its note while it is current, with confidence 1.
    func testATapStepShowsItsNoteWhileCurrent() throws {
        var session = try PolicySession(
            graph: storageGraph([("/steps/0/hazard", .string("Unplug the charger first."))]))
        let note = try XCTUnwrap(try session.run().widget("power_off.note"))
        XCTAssertEqual(note.confidence, 1)
        try session.play(["power_off"])
        XCTAssertNil(try session.run().widget("power_off.note"))
    }

    // MARK: - Dimming for registration and visibility (Table 5.14, invariant 10)

    /// Untrusted registration dims every widget on the device, and never the W5 banner; a part
    /// that cannot be seen dims its widgets.
    func testRegistrationAndVisibilityDim() throws {
        var session = try PolicySession()
        try session.play(toTheBattery)
        let untrusted = try session.run(registrationTrusted: false)
        for widget in untrusted.widgets {
            XCTAssertEqual(widget.dimReasons.contains(.unregistered), widget.anchor != .screen, widget.id)
        }
        XCTAssertFalse(untrusted.widget("hazard.battery_live")?.dimmed ?? true)
        let hidden = try session.run(notVisible: [FactID("battery_connector")])
        XCTAssertEqual(hidden.widget("hazard.battery_live.W1")?.dimReasons, [.notVisible])
        XCTAssertEqual(hidden.widget("unplug_battery.W2")?.dimReasons, [.hazard, .notVisible])
    }

    // MARK: - Input the policy refuses

    func testRefusedInput() throws {
        var session = try PolicySession()
        try session.run()
        let events: [(TriggerPolicy.Events, TriggerPolicy.InputError)] = [
            (.init(t: 0.5), .timeWentBack(previous: 1, now: 0.5)),
            (.init(t: -.infinity), .badTime(-.infinity)),
            (.init(t: 2, answer: [try proposal(.w4, 1.5)]), .notAScore(1.5)),
            (.init(t: 2, answer: [try proposal(.w1, 1, target: "fan")]), .unknownFact("fan")),
            (
                .init(t: 2, answer: [.init(answer: 1, content: try content(.w3), confidence: 1)]),
                .noTargets(.w3)
            ),
            (.init(t: 2, fixes: [1: [StepID("glue_it")]]), .unknownStep("glue_it")),
        ]
        for (event, expected) in events {
            XCTAssertThrowsError(try session.policy.run(session.sequencer, event)) {
                XCTAssertEqual($0 as? TriggerPolicy.InputError, expected)
            }
        }
        XCTAssertEqual(session.policy.runs, 1, "a refused run changes nothing")
        let other = try makeSequencer(storageGraph([("/graph_id", .string("another-graph"))]))
        XCTAssertThrowsError(try session.policy.run(other, .init(t: 2))) {
            XCTAssertEqual($0 as? TriggerPolicy.InputError, .otherGraph("another-graph"))
        }
    }

    /// Every step that shows a W2 needs a motion asset (C8), or the policy is not made.
    func testAMotionWithoutAnAssetIsRefused() throws {
        var assets = try fixtureMotionAssets()
        assets[.rotate] = nil
        XCTAssertThrowsError(
            try TriggerPolicy(graph: storageGraph(), settings: configPolicySettings(), motionAssets: assets)
        ) { XCTAssertEqual($0 as? TriggerPolicy.InputError, .unmappedMotion(.rotate)) }
    }

    /// The settings C3 would refuse.
    func testSettingsOutOfRange() throws {
        let tau = try configPolicySettings().tau
        XCTAssertThrowsError(try TriggerPolicy.Settings(tau: tau, widgetLimit: 0, stepNoteDimsOthers: true)) {
            XCTAssertEqual($0 as? TriggerPolicy.SettingsError, .outOfRange(name: "widget_limit", value: 0))
        }
        XCTAssertThrowsError(
            try TriggerPolicy.Settings(tau: tau.merging([.w5: 1.2]) { $1 }, widgetLimit: 4, stepNoteDimsOthers: true)
        ) { XCTAssertEqual($0 as? TriggerPolicy.SettingsError, .outOfRange(name: "tau.W5", value: 1.2)) }
        XCTAssertThrowsError(
            try TriggerPolicy.Settings(tau: tau.filter { $0.key != .w2 }, widgetLimit: 4, stepNoteDimsOthers: true)
        ) { XCTAssertEqual($0 as? TriggerPolicy.SettingsError, .missingThreshold(.w2)) }
    }
}
