import Foundation
import XCTest

@testable import AnchorCore
@testable import AnchorReplay

/// The scenario suite (CORE-10): whole sessions, replayed from events to log and screen (report
/// 6.7.6). Every expected result is read from the report or from the register entry named with it,
/// not from what the code prints. The single rules have their own unit tests in AnchorCoreTests;
/// these check that the modules agree with each other over a session.
///
/// Left out, since the replay cannot show them yet: the answers to a recovery question, the second
/// stall, the camera and tap requests, the pause on screen (notes/CORE-09.md), and dismissing the
/// warning for a finished change (issue #128).
final class ScenarioTests: XCTestCase {
    static let opening = ["power_off", "flip_device", "peel_foot"]
    static let screws = ["remove_screw_1", "remove_screw_2", "remove_screw_3"]
    static let swap = ["remove_ssd_screw", "remove_ssd", "insert_ssd", "confirm_replacement"]
    /// From the cover's refit to the end.
    static let closing = [
        "refit_cover", "refit_screw_1", "refit_screw_2", "refit_screw_3", "refit_foot", "flip_back", "power_on",
    ]

    static func expected(_ steps: [String]) -> [String] { steps.map { "\($0) expected" } }

    /// A script that has done everything up to the open cover, by taps.
    func opened(_ graph: ProcedureGraph? = nil) throws -> Script {
        var script = Script(try graph ?? ScenarioGraph.storage())
        script.taps(Self.opening + Self.screws + ["pry_cover"])
        return script
    }

    /// The same, with the battery unplugged as well.
    func madeSafe(_ graph: ProcedureGraph? = nil) throws -> Script {
        var script = try opened(graph)
        try script.unplugsTheBattery()
        return script
    }

    // MARK: - A clean run

    /// Why: UC-02, and the base every other scenario departs from. The camera sees each part change,
    /// the cover screws in another order than listed (one group, 5.2.3). Every step is EXPECTED
    /// and nothing warns. The battery hazard starts with the open cover and ends on the VLM's answer,
    /// the only call every session needs (5.8.1); plugging the battery back in shows the
    /// reminder, not the hazard (5.9.1).
    func testACleanRunIsExpectedFromStartToEnd() throws {
        var script = Script(try ScenarioGraph.storage())
        script.taps("power_off", "flip_device")
        try script.sees("foot_rear_left", "peeled")
        for screw in ["screw_2", "screw_3", "screw_1"] {
            script.touches("slot:\(screw)", with: "screwdriver")
            try script.sees(screw, "absent")
        }
        script.touches("edge:front", with: "plastic_pry_tool")
        try script.sees("cover", "removed")
        let open = script.now
        script.touches("part:battery_connector")
        try script.unplugsTheBattery()
        try script.sees("ssd_screw", "absent")
        script.touches("part:ssd")
        try script.sees("ssd", "out")
        try script.sees("ssd", "seated")
        script.taps("confirm_replacement")
        try script.sees("ssd_screw", "present")
        try script.sees("battery_connector", "plugged")
        let plugged = script.now
        script.touches("part:cover")
        try script.sees("cover", "attached")
        script.taps(Array(Self.closing.dropFirst()))

        let session = try script.replay()
        XCTAssertEqual(
            session.story,
            Self.expected(Self.opening + ["remove_screw_2", "remove_screw_3", "remove_screw_1", "pry_cover"])
                + ["hazard", "unplug_battery expected", "hazard_cleared"]
                + Self.expected(Self.swap + ["refit_ssd_screw", "plug_battery"] + Self.closing))
        XCTAssertEqual(session.warnings, [])
        XCTAssertEqual(session.calls, ["hazard_clear": ["answered"]])
        XCTAssertTrue(session.screen(at: open).hazard)
        XCTAssertFalse(session.screen(at: plugged).hazard)
        XCTAssertTrue(session.screen(at: plugged).texts.contains("reminder"))
        session.assertCompleted()
    }

    // MARK: - The demo's step 3: the screws before the cable

    /// Why: the demo's step-3 case, read as the battery's cable: the SSD's screw comes out while the
    /// battery is live. The hard order is broken (5.2.3), so the screwdriver already draws a W6 with
    /// the path back, a transposition as it starts. The user goes on: OUT OF ORDER, with the
    /// screw to check for damage, and guidance continues from the updated state (Tables 5.7 and
    /// 5.8), so the screw is not asked for again. The hazard stands until the VLM confirms.
    func testTheDemosStep3WithTheScrewOutBeforeTheBatteryCable() throws {
        var script = try opened()
        script.touches("slot:ssd_screw", with: "screwdriver")
        let starting = script.now
        try script.sees("ssd_screw", "absent")
        let done = script.now
        try script.unplugsTheBattery()
        let safe = script.now
        script.taps(Array(Self.swap.dropFirst()) + ["refit_ssd_screw", "plug_battery"] + Self.closing)

        let session = try script.replay()
        XCTAssertEqual(
            session.warnings.prefix(1), ["out_of_order_attempt transposition remove_ssd_screw: unplug_battery"])
        XCTAssertEqual(session.screen(at: starting).step, "unplug_battery")
        XCTAssertEqual(
            session.story(from: "hazard"),
            // "If the user does something else, it is planned again from the new state" (5.7.2).
            ["hazard", "remove_ssd_screw out_of_order", "unplug_battery recovery_step", "hazard_cleared"]
                + Self.expected(
                    Array(Self.swap.dropFirst()) + ["refit_ssd_screw", "plug_battery"] + Self.closing))
        XCTAssertEqual(session.screen(at: done).damageToCheck, ["ssd_screw"])
        XCTAssertEqual(session.screen(at: done).step, "unplug_battery")
        XCTAssertTrue(session.screen(at: done).hazard)
        XCTAssertEqual(session.screen(at: safe).step, "remove_ssd")
        XCTAssertFalse(session.screen(at: safe).hazard)
        session.assertCompleted()
    }

    /// Why: the demo's step-3 case, read as the charger's cable. No rule makes it a hard precondition,
    /// so the soft order is broken: SKIPPED, with a reminder and no warning (5.2.3, Table 5.13). The
    /// cable is asked for at once, and pulling it empties the pending list (5.6.1).
    func testTheDemosStep3WithTheScrewsOutBeforeTheChargerCable() throws {
        var script = Script(try ScenarioGraph.withCable())
        script.taps(Self.opening)
        for screw in ["screw_1", "screw_2", "screw_3"] { try script.sees(screw, "absent") }
        let skipped = script.now
        script.taps("unplug_cable")
        let resolved = script.now
        script.taps("pry_cover")
        try script.unplugsTheBattery()
        script.taps(
            Self.swap + ["refit_ssd_screw", "plug_battery", "refit_cover"]
                + ["refit_screw_1", "refit_screw_2", "refit_screw_3", "plug_cable", "refit_foot"]
                + ["flip_back", "power_on"])

        let session = try script.replay()
        XCTAssertEqual(
            Array(session.story.dropFirst(3).prefix(4)),
            Self.screws.map { "\($0) skipped" } + ["unplug_cable expected"])
        XCTAssertEqual(session.warnings, [])
        XCTAssertEqual(session.screen(at: skipped).step, "unplug_cable")
        XCTAssertEqual(session.screen(at: skipped).pending, ["unplug_cable"])
        XCTAssertEqual(session.screen(at: resolved).pending, [])
        XCTAssertEqual(session.screen(at: resolved).step, "pry_cover")
        session.assertCompleted()
    }

    /// Why: the other end of a skipped step. Never done, it becomes a deletion when the cover is
    /// about to close (5.7.1): the attempt is stopped by a W6 whose fix starts with the skipped step,
    /// and doing it empties the pending list. Until then every reassembly step is SKIPPED, not UNDONE
    /// (INC-44, INC-46): nothing inside was left when the battery went in, so the reminder shows and
    /// the fix is the cable alone. The device then closes as expected.
    func testASkippedStepStillUndoneAtTheCoverIsADeletion() throws {
        var script = Script(try ScenarioGraph.withCable())
        script.taps(Self.opening + Self.screws + ["pry_cover"])
        try script.unplugsTheBattery()
        script.taps(Self.swap + ["refit_ssd_screw", "plug_battery"])
        let plugged = script.now
        script.touches("part:cover")
        let closing = script.now
        script.taps("unplug_cable")
        let resolved = script.now
        script.taps(
            ["refit_cover", "refit_screw_1", "refit_screw_2", "refit_screw_3", "plug_cable", "refit_foot"]
                + ["flip_back", "power_on"])

        let session = try script.replay()
        XCTAssertEqual(session.warnings, ["out_of_order_attempt deletion refit_cover: unplug_cable"])
        XCTAssertFalse(session.screen(at: plugged).hazard)
        XCTAssertTrue(session.screen(at: plugged).texts.contains("reminder"))
        XCTAssertEqual(session.screen(at: closing).step, "unplug_cable")
        XCTAssertEqual(session.screen(at: closing).pending, ["unplug_cable"])
        XCTAssertEqual(session.screen(at: resolved).pending, [])
        XCTAssertNil(session.screen(at: resolved).warning)
        XCTAssertEqual(
            session.story(from: "plug_battery skipped"),
            ["plug_battery skipped", "unplug_cable recovery_step"]
                + Self.expected(
                    ["refit_cover", "refit_screw_1", "refit_screw_2", "refit_screw_3", "plug_cable", "refit_foot"]
                        + ["flip_back", "power_on"]))
        session.assertCompleted()
    }

    // MARK: - Each kind of mistake (Table 5.8)

    /// Why: Table 5.8's first example, prying before every screw is out, stopped in time (UC-03). The
    /// fix is the shortest path to the broken preconditions, each step of it is a RECOVERY STEP, the
    /// warning ends with the path, and the same pry is then an allowed start.
    func testPryingEarlyIsStoppedAndThePathLeadsBack() throws {
        var script = Script(try ScenarioGraph.storage())
        script.taps(Self.opening + ["remove_screw_1"])
        script.touches("edge:front", with: "plastic_pry_tool")
        let warned = script.now
        try script.sees("screw_2", "absent")
        let halfway = script.now
        try script.sees("screw_3", "absent")
        let back = script.now
        script.touches("edge:front", with: "plastic_pry_tool")
        try script.sees("cover", "removed")
        try script.unplugsTheBattery()
        script.taps(Self.swap + ["refit_ssd_screw", "plug_battery"] + Self.closing)

        let session = try script.replay()
        XCTAssertEqual(
            session.warnings, ["out_of_order_attempt transposition pry_cover: remove_screw_2 remove_screw_3"])
        XCTAssertEqual(session.screen(at: warned).step, "remove_screw_2")
        XCTAssertEqual(session.screen(at: halfway).step, "remove_screw_3")
        XCTAssertNotNil(session.screen(at: halfway).warning)
        XCTAssertNil(session.screen(at: back).warning)
        XCTAssertEqual(
            Array(session.story.dropFirst(4).prefix(4)),
            ["remove_screw_2 recovery_step", "remove_screw_3 recovery_step", "pry_cover expected", "hazard"])
        session.assertCompleted()
    }

    /// Why: Table 5.8's second kind: the cover forced off with screws still in, too fast for a
    /// contact (UC-03 1-B). The user is asked to check the cover, the hazard shows with no wait
    /// (invariant 6), and guidance continues with the screws that are still in.
    func testACoverForcedOffAsksForADamageCheckAndGoesOn() throws {
        var script = Script(try ScenarioGraph.storage())
        script.taps(Self.opening + ["remove_screw_1"])
        try script.sees("cover", "removed")
        let forced = script.now
        script.taps("remove_screw_2", "remove_screw_3")
        try script.unplugsTheBattery()
        script.taps(Self.swap + ["refit_ssd_screw", "plug_battery"] + Self.closing)

        let session = try script.replay()
        XCTAssertEqual(session.warnings.count, 1)
        XCTAssertTrue(
            try XCTUnwrap(session.warnings.first).hasPrefix("out_of_order transposition pry_cover"),
            "\(session.warnings)")
        XCTAssertEqual(session.screen(at: forced).damageToCheck, ["cover"])
        XCTAssertTrue(session.screen(at: forced).hazard)
        XCTAssertEqual(session.screen(at: forced).step, "remove_screw_2")
        XCTAssertEqual(
            Array(session.story.dropFirst(4).prefix(6)),
            ["pry_cover out_of_order", "hazard"]
                + Self.expected(["remove_screw_2", "remove_screw_3", "unplug_battery"]) + ["hazard_cleared"])
        session.assertCompleted()
    }

    /// Why: insertion and substitution, which look the same until the VLM types them (5.7.2): the
    /// Wi-Fi card comes out while the SSD's screw is due. The change is written and the VLM is asked,
    /// once more after no answer (INC-38); the plan does not move. The card seen back in is again a
    /// change no step explains. C2 has no line for the answer, so the typed fix is not covered.
    func testAPartTheTaskDoesNotNeedIsOffGraph() throws {
        var script = try madeSafe()
        try script.sees("wifi_card", "out")
        script.taps("remove_ssd_screw")
        let out = script.now
        // Both calls and their pauses are over before the card goes back.
        script.taps("remove_ssd", "insert_ssd", "confirm_replacement", "refit_ssd_screw")
        try script.sees("wifi_card", "seated")
        script.taps(["plug_battery"] + Self.closing)

        let session = try script.replay()
        let offGraph = session.story.filter { $0.hasSuffix("off_graph") }
        XCTAssertEqual(offGraph.count, 2)
        XCTAssertEqual(Array(try XCTUnwrap(session.calls["off_graph"]).prefix(2)), ["timed_out", "timed_out"])
        XCTAssertEqual(session.screen(at: out).step, "remove_ssd")
        XCTAssertEqual(
            session.story(from: "hazard_cleared").filter { !$0.hasSuffix("off_graph") },
            ["hazard_cleared"]
                + Self.expected(Self.swap + ["refit_ssd_screw", "plug_battery"] + Self.closing))
        session.assertCompleted()
    }

    /// Why: Table 5.8's wrong execution: a metal tool at the seam when the cover may be pried. The
    /// screen names the right tool with the warning (Table 5.13), and the right tool ends it.
    func testAMetalToolAtTheSeamIsTheWrongTool() throws {
        var script = Script(try ScenarioGraph.storage())
        script.taps(Self.opening + Self.screws)
        script.touches("edge:front", with: "metal_pry_tool")
        let wrong = script.now
        script.touches("edge:front", with: "plastic_pry_tool")
        let right = script.now
        try script.sees("cover", "removed")

        let session = try script.replay()
        XCTAssertEqual(session.warnings, ["wrong_execution wrong_execution pry_cover: "])
        XCTAssertEqual(session.screen(at: wrong).rightTool, "plastic_spudger")
        XCTAssertNil(session.screen(at: right).warning)
        XCTAssertNil(session.screen(at: right).rightTool)
        XCTAssertEqual(session.story(from: "pry_cover expected"), ["pry_cover expected", "hazard"])
        XCTAssertEqual(session.log.last?["outcome"] as? String, "stopped")
    }

    /// Why: the study's sixth case, the user correcting themselves (5.7.1): a screw put back while the
    /// screws are still coming out is UNDONE, not a mistake. Its step is asked for again.
    func testAScrewPutBackIsASelfCorrection() throws {
        var script = Script(try ScenarioGraph.storage())
        script.taps(Self.opening)
        try script.sees("screw_1", "absent")
        try script.sees("screw_1", "present")
        let undone = script.now
        try script.sees("screw_1", "absent")
        script.taps("remove_screw_2", "remove_screw_3", "pry_cover")
        try script.unplugsTheBattery()
        script.taps(Self.swap + ["refit_ssd_screw", "plug_battery"] + Self.closing)

        let session = try script.replay()
        XCTAssertEqual(session.story.filter { $0.hasSuffix(" undone") }.count, 1)
        XCTAssertEqual(session.screen(at: undone).step, "remove_screw_1")
        XCTAssertEqual(session.story.filter { $0 == "remove_screw_1 expected" }.count, 2)
        XCTAssertEqual(session.warnings, [])
        session.assertCompleted()
    }

    // MARK: - Hazards (5.9.1)

    /// Why: a warning ends only on evidence (invariant 5, UC-05). A late answer, a tap, an
    /// inconclusive answer and a rejected one each leave the battery hazard up and the step undone.
    /// After the rejection the same reading asks nothing new; once it has changed, the VLM is asked
    /// again (Table 5.7), and only its confirmation ends the hazard.
    func testOnlyAConfirmedAnswerEndsTheBatteryHazard() throws {
        var script = try opened()
        var standing: [Double] = []
        try script.sees("battery_connector", "unplugged")
        script.vlm("hazard_clear", "battery_connector", "unplugged", "timed_out")
        standing.append(script.now)
        script.taps("unplug_battery")
        standing.append(script.now)
        for outcome in ["inconclusive", "rejected"] {
            script.vlm("hazard_clear", "battery_connector", "unplugged", outcome)
            standing.append(script.now)
        }
        script.waits(60)  // Past the limit of calls a minute (NFR-09).
        try script.sees("battery_connector", "unplugged")
        standing.append(script.now)
        try script.sees("battery_connector", "plugged")
        try script.unplugsTheBattery()

        let session = try script.replay()
        for time in standing {
            XCTAssertTrue(session.screen(at: time).hazard, "at \(time) s")
            XCTAssertEqual(session.screen(at: time).step, "unplug_battery", "at \(time) s")
        }
        XCTAssertEqual(session.calls["hazard_clear"], ["timed_out", "inconclusive", "answered", "answered"])
        XCTAssertEqual(session.story(from: "hazard"), ["hazard", "unplug_battery expected", "hazard_cleared"])
        XCTAssertFalse(session.screen(at: script.now).hazard)
        XCTAssertEqual(session.screen(at: script.now).step, "remove_ssd_screw")
    }

    // MARK: - Reversed and skipped steps in reassembly (INC-41, #135)

    /// Why: #135's first sequence, and Table 5.8's deletion, the cover closed over an unplugged battery.
    /// The battery goes in before the SSD's screw, so at the cover the path unplugs it, refits the
    /// screw and plugs it in again. Unplugging clears `plug_battery`, so leaving out the path's last
    /// step is a deletion; following it to its end lets the cover close as EXPECTED. That last step
    /// is on the path by INC-38's open default, `restored`. The fix shown once the cover is closed is
    /// not checked: it works inside a closed device (gap 5 in notes/CORE-10.md).
    func testAPathThatUnplugsTheBatteryAsksForItAgain() throws {
        var script = try madeSafe()
        script.taps(Self.swap)
        try script.sees("battery_connector", "plugged")
        script.touches("part:cover")
        try script.unplugsTheBattery()
        try script.sees("ssd_screw", "present")
        let left = script.now

        var short = script
        try short.sees("cover", "attached")
        let closed = try short.replay()
        let attempt =
            "out_of_order_attempt deletion refit_cover: unplug_battery refit_ssd_screw plug_battery"
        XCTAssertEqual(closed.warnings.first, attempt)
        XCTAssertEqual(closed.screen(at: left).step, "plug_battery")
        XCTAssertEqual(closed.story.last, "refit_cover out_of_order")
        XCTAssertEqual(closed.screen(at: short.now).warning?["mistake"] as? String, "deletion")

        try script.sees("battery_connector", "plugged")
        try script.sees("cover", "attached")
        script.taps(Array(Self.closing.dropFirst()))
        let session = try script.replay()
        XCTAssertEqual(session.warnings, [attempt])
        XCTAssertEqual(
            session.story(from: "plug_battery skipped").filter { !$0.hasPrefix("hazard") },
            [
                "plug_battery skipped", "unplug_battery recovery_step", "refit_ssd_screw recovery_step",
                "plug_battery recovery_step",
            ] + Self.expected(Self.closing))
        session.assertCompleted()
    }

    /// Why: the same with no path followed: the battery plugged in during the swap and unplugged again
    /// by the user. Both are SKIPPED, since UNDONE is for the current phase (5.6.3); `plug_battery` is
    /// still asked for before the cover, and the session ends with the battery in.
    func testABatteryPluggedInEarlyAndUnpluggedIsAskedForAgain() throws {
        var script = try madeSafe()
        try script.sees("battery_connector", "plugged")
        let live = script.now
        try script.unplugsTheBattery()
        script.taps(Self.swap + ["refit_ssd_screw"])
        let before = script.now
        script.touches("part:cover")
        script.taps(["plug_battery"] + Self.closing)

        let session = try script.replay()
        XCTAssertTrue(session.screen(at: live).hazard, "plugged in early, the exception does not hold")
        XCTAssertEqual(
            Array(session.story(from: "plug_battery skipped").prefix(4)),
            ["plug_battery skipped", "hazard", "unplug_battery skipped", "hazard_cleared"])
        XCTAssertEqual(session.screen(at: before).step, "plug_battery")
        XCTAssertEqual(session.warnings, ["out_of_order_attempt deletion refit_cover: plug_battery"])
        session.assertCompleted()
    }

    /// Why: #135's OUT OF ORDER case. The SSD's screw taken out again after the battery is back in
    /// breaks the hard order: a step inside is left, so the reminder gives way to the hazard (5.9.1),
    /// and the screw is asked for again before the cover, by a path that is safe to follow.
    /// The path ends by plugging the battery in again by INC-38's open default, `restored`.
    func testAScrewTakenOutAgainOverALiveBatteryBringsTheHazardBack() throws {
        var script = try madeSafe()
        script.taps(Self.swap + ["refit_ssd_screw"])
        try script.sees("battery_connector", "plugged")
        let reminded = script.now
        try script.sees("ssd_screw", "absent")
        let live = script.now
        script.touches("part:cover")
        let closing = script.now
        try script.unplugsTheBattery()
        try script.sees("ssd_screw", "present")
        try script.sees("battery_connector", "plugged")
        try script.sees("cover", "attached")
        script.taps(Array(Self.closing.dropFirst()))

        let session = try script.replay()
        XCTAssertFalse(session.screen(at: reminded).hazard)
        XCTAssertTrue(session.screen(at: live).hazard)
        XCTAssertEqual(session.screen(at: live).damageToCheck, ["ssd_screw"])
        // The card at the cover names the missing step (5.7.1), whichever warning carries it.
        XCTAssertEqual(
            session.screen(at: closing).warning?["fix"] as? [String],
            ["unplug_battery", "refit_ssd_screw", "plug_battery"])
        XCTAssertEqual(
            session.story(from: "remove_ssd_screw out_of_order"),
            [
                "remove_ssd_screw out_of_order", "hazard", "unplug_battery recovery_step", "hazard_cleared",
                "refit_ssd_screw recovery_step", "plug_battery recovery_step",
            ] + Self.expected(Self.closing))
        session.assertCompleted()
    }

    /// Why: #135's second defect, on a graph built by code (INC-34's `copy`): the foot pressed back
    /// before the cover is SKIPPED, and the refit does not wait for itself. Screw 3 lies under
    /// that foot, so its refit then breaks a hard precondition: the attempt shows a W6 (UC-03, INC-45)
    /// whose path peels the foot again.
    func testAFootPressedBackBeforeTheCoverDoesNotBlockIt() throws {
        var script = try madeSafe(try ScenarioGraph.rebuilt())
        script.taps(Self.swap + ["refit_ssd_screw", "plug_battery"])
        try script.sees("foot_rear_left", "attached")
        let foot = script.now
        script.touches("part:cover")
        try script.sees("cover", "attached")
        script.taps("refit_screw_1", "refit_screw_2")
        script.touches("slot:screw_3", with: "screwdriver")
        let blocked = script.now
        script.taps("peel_foot", "refit_screw_3", "refit_foot", "flip_back", "power_on")

        let session = try script.replay()
        XCTAssertEqual(session.screen(at: foot).step, "refit_cover")
        XCTAssertEqual(session.screen(at: foot).pending, [])
        XCTAssertEqual(
            Array(session.story(from: "refit_foot skipped").prefix(5)),
            ["refit_foot skipped"] + Self.expected(["refit_cover", "refit_screw_1", "refit_screw_2"])
                + ["peel_foot recovery_step"])
        XCTAssertEqual(session.screen(at: blocked).step, "peel_foot")
        XCTAssertEqual(session.warnings, ["out_of_order_attempt transposition refit_screw_3: peel_foot"])
        XCTAssertEqual(session.screen(at: blocked).warning?["fix"] as? [String], ["peel_foot"])
        session.assertCompleted()
    }

    /// Why: #135's review case. The cover is closed without the battery, the laptop turned over before
    /// its screws and back, and the cover opened again. The refit then waits for the battery alone,
    /// not for the screws that come after it.
    func testACoverOpenedAgainWaitsOnlyForTheBattery() throws {
        var script = try madeSafe()
        script.taps(Self.swap + ["refit_ssd_screw"])
        try script.sees("cover", "attached")
        script.taps("flip_back")
        let turned = script.now
        script.taps("flip_device")
        try script.sees("cover", "removed")
        try script.sees("battery_connector", "plugged")
        let ready = script.now
        script.touches("part:cover")
        try script.sees("cover", "attached")
        script.taps(Array(Self.closing.dropFirst()))

        let session = try script.replay()
        XCTAssertEqual(session.screen(at: turned).pending, ["plug_battery"])
        XCTAssertEqual(session.screen(at: ready).pending, [])
        XCTAssertEqual(session.screen(at: ready).step, "refit_cover")
        XCTAssertFalse(session.warnings.contains { $0.hasPrefix("out_of_order_attempt") }, "\(session.warnings)")
        // The missing step is the deletion's fix (Table 5.8), so it is on the path until it is done.
        XCTAssertEqual(
            Array(session.story.suffix(8)), ["plug_battery recovery_step"] + Self.expected(Self.closing))
        session.assertCompleted()
    }

    // MARK: - No path

    /// Why: the last recovery outcome a replay reaches: no path within `L` steps, so the VLM is asked
    /// (Algorithm 5), once more after no answer (INC-38), and no fix is invented. Eight
    /// screws in the cover are enough, and real covers have more: see notes/CORE-10.md.
    func testWithMoreScrewsThanAPathMayHaveTheVLMIsAsked() throws {
        var script = Script(try ScenarioGraph.withCoverScrews(8))
        script.taps(Self.opening)
        script.touches("edge:front", with: "plastic_pry_tool")
        let warned = script.now
        script.taps((1...8).map { "remove_screw_\($0)" })
        let out = script.now
        script.taps("pry_cover")

        let session = try script.replay()
        XCTAssertEqual(session.warnings.count, 1)
        XCTAssertTrue(
            try XCTUnwrap(session.warnings.first).hasPrefix("out_of_order_attempt transposition pry_cover"),
            "\(session.warnings)")
        XCTAssertEqual(session.calls["no_recovery_path"], ["timed_out", "timed_out"])
        XCTAssertEqual(session.screen(at: warned).step, "remove_screw_1")
        XCTAssertEqual(
            Array(session.story.dropFirst(3)),
            Self.expected((1...8).map { "remove_screw_\($0)" } + ["pry_cover"]) + ["hazard"])
        XCTAssertNil(session.screen(at: out).warning)
    }
}
