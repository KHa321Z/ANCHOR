import Foundation
import XCTest

@testable import AnchorCore

/// The hazard rules on screen (report 5.2.4, 5.9.1, 5.9.3; invariants 5, 6, 14 and 16), on the
/// fixture's rule `battery_live`: cover removed and battery connector plugged, with its
/// reassembly exception `plug_battery`.
final class HazardDisplayTests: XCTestCase {
    /// The warning starts without waiting, the moment the cover is off, as an override on the
    /// assumed battery connector (5.9.1, invariant 16), and every other widget is dimmed.
    func testAWarningStartsTheMomentTheCoverIsOff() throws {
        var session = try PolicySession()
        try session.play(Array(toTheBattery.dropLast()))
        XCTAssertTrue(try session.run().hazardBanners.isEmpty, "the cover is still on")
        try session.play(["pry_cover"])
        let commands = try session.run()
        let banner = try XCTUnwrap(commands.widget("hazard.battery_live"))
        XCTAssertEqual(
            banner.content,
            .hazard(
                .init(
                    text: "The battery is live: unplug its connector before touching anything inside.",
                    rule: HazardRuleID("battery_live"), part: FactID("battery_connector"))))
        XCTAssertTrue(banner.override)
        XCTAssertFalse(banner.dismissible)
        let highlight = try XCTUnwrap(commands.widget("hazard.battery_live.W1"))
        XCTAssertEqual(highlight.targets, [FactID("battery_connector")])
        XCTAssertEqual(highlight.forHazard, "hazard.battery_live")
        XCTAssertEqual(commands.screenState, .hazard)
        XCTAssertEqual(commands.step, StepID("unplug_battery"))
    }

    /// No tap ends the warning: not a dismissal, not a tapped value, not Mark done. Only the VLM's
    /// confirmation that the battery is unplugged ends it (5.8.4, 5.9.1; invariants 5 and 14).
    func testOnlyTheVLMEndsTheWarning() throws {
        var session = try PolicySession()
        try session.play(toTheBattery)
        let taps: [Sequencer.Tap] = [
            .dismissWarning(track: 1), .confirmValue(FactID("battery_connector"), .unplugged),
            .markDone(StepID("unplug_battery")),
        ]
        for tap in taps {
            try session.tap(tap)
            XCTAssertEqual(try session.run().hazardBanners.count, 1, "\(tap)")
        }
        try session.receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
        XCTAssertEqual(try session.run().hazardBanners.count, 1, "the gate's change waits for the VLM")
        try session.answer(vlm("battery_connector", .unplugged, .inconclusive))
        XCTAssertEqual(try session.run().hazardBanners.count, 1, "an inconclusive answer keeps it on")
        try session.answer(vlm("battery_connector", .unplugged, .confirmed))
        let commands = try session.run()
        XCTAssertTrue(commands.hazardBanners.isEmpty)
        XCTAssertEqual(commands.screenState, .normal)
    }

    /// The reassembly exception (5.9.1): once the battery is plugged back in as an expected step,
    /// with no step inside left, a W4 reminder to refit the cover replaces the warning.
    func testTheReassemblyExceptionShowsAReminder() throws {
        var session = try reassembled()
        try session.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        XCTAssertEqual(session.sequencer.done[StepID("plug_battery")], .expected)
        let commands = try session.run()
        XCTAssertTrue(commands.hazardBanners.isEmpty)
        let reminder = try XCTUnwrap(commands.widget("hazard.battery_live.reminder"))
        XCTAssertEqual(reminder.origin, .reassemblyException)
        XCTAssertEqual(
            reminder.content,
            .information(.init(kind: .reminder, text: "Put the bottom cover back and press along its edges.")))
        XCTAssertEqual(commands.screenState, .normal)
    }

    /// A hand or tool on a part inside brings the warning back at once, and it stays after the
    /// contact ends; a contact on the cover or an edge does not (5.9.1).
    func testATouchInsideBringsTheWarningBack() throws {
        var session = try reassembled()
        try session.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        try session.receive(
            gateOutput(contacts: [touch(8, .hand, "part:cover"), touch(9, .tool("plastic_pry_tool"), "edge:back")]))
        XCTAssertNotNil(try session.run().widget("hazard.battery_live.reminder"), "the cover is outside")
        try session.receive(gateOutput(contacts: [touch(10, .hand, "part:ssd")]))
        XCTAssertEqual(try session.run().hazardBanners.count, 1)
        try session.receive(gateOutput(ended: [Gate.ContactEnd(track: 10, region: "part:ssd")]))
        try session.receive(gateOutput())
        XCTAssertEqual(try session.run().hazardBanners.count, 1, "withdrawn until the step is done again")
        assertNoWarningGaveWay(session.runs)
    }

    /// While the exception is withdrawn, the sequencer holds the rule like any other: closing the
    /// cover waits for the VLM, the W5 stays meanwhile, and only a confirmed answer ends it (5.9.1,
    /// invariant 5, INC-39). With the exception standing, the cover is refit without a question.
    func testAWithdrawnExceptionLetsOnlyTheVLMEndTheWarning() throws {
        var session = try reassembled()
        try session.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        try session.receive(gateOutput(contacts: [touch(10, .hand, "part:ssd")]))
        XCTAssertEqual(session.sequencer.withdrawnExceptions, [HazardRuleID("battery_live")])
        try session.receive(gateOutput(changes: [update("cover", "attached")]))
        XCTAssertEqual(session.reports.last?.questions.map(\.reason), [.hazardClear])
        XCTAssertEqual(session.sequencer.value("cover"), .removed)
        XCTAssertEqual(try session.run().hazardBanners.count, 1)
        try session.answer(vlm("cover", .attached, .confirmed))
        XCTAssertEqual(session.sequencer.value("cover"), .attached)
        XCTAssertTrue(try session.run().hazardBanners.isEmpty)

        var standing = try reassembled()
        try standing.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        try standing.receive(gateOutput(changes: [update("cover", "attached")]))
        XCTAssertEqual(standing.reports.last?.questions, [])
        XCTAssertEqual(standing.sequencer.value("cover"), .attached)
        XCTAssertTrue(try standing.run().hazardBanners.isEmpty)
    }

    /// A hand still on a part inside when the battery goes back in keeps the warning until the
    /// gate reports that contact ended: the exception stands only while nothing touches inside
    /// (5.9.1; review R3 on #132). A contact that ended before the step does not count.
    func testAHandStillInsideKeepsTheWarning() throws {
        func handInside() throws -> PolicySession {
            var session = try reassembled()
            try session.receive(
                gateOutput(contacts: [touch(5, .hand, "part:ssd"), touch(6, .tool("screwdriver"), "slot:ssd_screw")]))
            try session.receive(gateOutput(ended: [Gate.ContactEnd(track: 6, region: "slot:ssd_screw")]))
            try session.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
            XCTAssertEqual(session.sequencer.done[StepID("plug_battery")], .expected)
            return session
        }
        var session = try handInside()
        let commands = try session.run()
        XCTAssertEqual(commands.hazardBanners.count, 1, "a hand is still on the SSD")
        XCTAssertNil(commands.widget("hazard.battery_live.reminder"))
        try session.receive(gateOutput(ended: [Gate.ContactEnd(track: 5, region: "part:ssd")]))
        XCTAssertNotNil(try session.run().widget("hazard.battery_live.reminder"), "the hand has left")

        var closing = try handInside()
        try closing.receive(gateOutput(changes: [update("cover", "attached")]))
        XCTAssertEqual(closing.reports.last?.questions.map(\.reason), [.hazardClear], "closing waits for the VLM")
        XCTAssertEqual(closing.sequencer.value("cover"), .removed)
    }

    /// The contact that plugs the battery in comes before the step is done, even in the same
    /// gate output, so it does not withdraw the exception; while it lasts it is a hand inside, so
    /// the reminder shows once it ends (review R3 on #132).
    func testTheContactThatPlugsTheBatteryDoesNotCount() throws {
        var session = try reassembled()
        try session.receive(
            gateOutput(
                changes: [update("battery_connector", "plugged")], contacts: [touch(3, .hand, "part:battery_connector")]
            ))
        XCTAssertEqual(try session.run().hazardBanners.count, 1, "the hand is still on the connector")
        try session.receive(gateOutput(ended: [Gate.ContactEnd(track: 3, region: "part:battery_connector")]))
        XCTAssertNotNil(try session.run().widget("hazard.battery_live.reminder"))
        XCTAssertTrue(session.sequencer.withdrawnExceptions.isEmpty)
    }

    /// The exception counts only if no step inside remains (5.9.1): with the SSD screw moved after
    /// the battery in the plan, plugging the battery in leaves it to do, and the warning stays.
    func testAnInsideStepLeftKeepsTheWarning() throws {
        let graph = try storageGraph([("/steps/12/group", .number(13))])
        XCTAssertEqual(graph.steps[12].id, StepID("refit_ssd_screw"))
        var session = try PolicySession(graph: graph)
        try session.play(toTheBattery)
        try session.unplugBattery()
        try session.play(Array(policySwapSteps.dropLast()))
        try session.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        XCTAssertEqual(session.sequencer.done[StepID("plug_battery")], .expected)
        let commands = try session.run()
        XCTAssertEqual(commands.hazardBanners.count, 1)
        XCTAssertNil(commands.widget("hazard.battery_live.reminder"))
        XCTAssertFalse(session.sequencer.excepted(try XCTUnwrap(session.sequencer.graph.hazardRules.first)))
    }

    /// Plugged in early, out of plan order, the battery gets no exception (5.9.1).
    func testABatteryPluggedInEarlyGetsNoException() throws {
        var session = try PolicySession()
        try session.play(toTheBattery)
        try session.unplugBattery()
        try session.play(["remove_ssd_screw", "remove_ssd"])
        try session.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        XCTAssertNotEqual(session.sequencer.done[StepID("plug_battery")], .expected)
        XCTAssertEqual(try session.run().hazardBanners.count, 1)
    }

    /// Once withdrawn, the exception comes back only when the battery is plugged in again as the
    /// expected step: unplugged (VLM-confirmed, which undoes the plug step) and plugged again.
    func testTheExceptionIsGrantedAgainWhenTheStepIsDoneAgain() throws {
        var session = try reassembled()
        try session.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        try session.receive(gateOutput(contacts: [touch(10, .tool("screwdriver"), "slot:ssd_screw")]))
        XCTAssertEqual(try session.run().hazardBanners.count, 1)
        try session.receive(gateOutput(ended: [Gate.ContactEnd(track: 10, region: "slot:ssd_screw")]))
        XCTAssertEqual(try session.run().hazardBanners.count, 1, "withdrawn, not only while the tool is there")
        try session.unplugBattery()
        XCTAssertNil(session.sequencer.done[StepID("plug_battery")], "undone")
        XCTAssertTrue(try session.run().hazardBanners.isEmpty)
        try session.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        let commands = try session.run()
        XCTAssertNotNil(commands.widget("hazard.battery_live.reminder"))
        assertNoWarningGaveWay(session.runs)
    }

    /// The exception is the sequencer's, the one writer, not the policy's: a run that never saw
    /// the report still shows what the sequencer holds, and so does a new policy.
    func testTheExceptionIsTheSequencers() throws {
        var session = try reassembled()
        try session.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        session.reports = []
        XCTAssertNotNil(try session.run().widget("hazard.battery_live.reminder"))
        var fresh = try TriggerPolicy(
            graph: storageGraph(), settings: configPolicySettings(), motionAssets: fixtureMotionAssets())
        let commands = try fresh.run(session.sequencer, .init(t: 100))
        XCTAssertNotNil(commands.widget("hazard.battery_live.reminder"))
        XCTAssertTrue(commands.hazardBanners.isEmpty)
    }

    /// The session to the end of the swap: battery unplugged, every inside step done.
    private func reassembled() throws -> PolicySession {
        var session = try PolicySession()
        try session.play(toTheBattery)
        try session.unplugBattery()
        try session.play(policySwapSteps)
        try session.run()
        return session
    }

    /// A W5 on screen never gives way to the reminder after a touch inside: the exception is granted
    /// again only when its step is done again.
    private func assertNoWarningGaveWay(_ runs: [WidgetCommands], file: StaticString = #filePath, line: UInt = #line) {
        for (before, after) in zip(runs, runs.dropFirst()) where before.widget("hazard.battery_live") != nil {
            XCTAssertNil(after.widget("hazard.battery_live.reminder"), "run \(after.seq)", file: file, line: line)
        }
    }
}
