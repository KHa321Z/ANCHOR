import Foundation
import XCTest

@testable import AnchorCore

/// Attempts at a part whose removal is already done (INC-45), and reassembly while an access step
/// is still skipped (INC-44), as INC-46 answers them. Each hazard is read from the screen, through
/// the trigger policy, since a missing or lost warning is what both entries are about.
final class SequencerReassemblyTests: XCTestCase {
    private func screwdriver(_ track: Int, _ region: String) -> Gate.ContactEvent {
        touch(track, .tool("screwdriver"), region)
    }

    /// The W6 of an attempt at `id` is on screen, and still is after a frame with nothing new.
    private func assertWarned(
        _ session: inout PolicySession, attempt id: String, unmet: Condition, hazard: Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        for frame in ["at once", "a frame later"] {
            XCTAssertEqual(session.sequencer.warnings.map(\.label), [.outOfOrderAttempt], frame, file: file, line: line)
            XCTAssertEqual(session.sequencer.warnings.map(\.step), [step(id)], frame, file: file, line: line)
            XCTAssertEqual(session.sequencer.warnings.map(\.unmet), [unmet], frame, file: file, line: line)
            let commands = try session.run()
            XCTAssertEqual(commands.of(.w6).count, 1, frame, file: file, line: line)
            XCTAssertEqual(commands.hazardBanners.count, hazard ? 1 : 0, frame, file: file, line: line)
            try session.receive(gateOutput())
        }
    }

    // MARK: - The attempted step (INC-45; report 5.6.2, 5.9.1)

    /// INC-45 (1): the battery is back in before the SSD's screw. A screwdriver at that screw's slot
    /// is an attempt at the refit, not at the removal done long ago, and what it breaks is only the
    /// live battery (UC-03: the W6 names the missing step).
    func testAScrewdriverOverALiveBatteryIsAnAttemptAtTheRefit() throws {
        var session = try PolicySession()
        try session.play(toTheBattery)
        try session.unplugBattery()
        try session.play(swapSteps)
        try session.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        try session.receive(gateOutput(contacts: [screwdriver(1, "slot:ssd_screw")]))
        try assertWarned(
            &session, attempt: "refit_ssd_screw", unmet: [fact("battery_connector"): [.unplugged]], hazard: true)
    }

    /// INC-45 (2): under INC-34's `copy`, a cover screw whose foot is already back on.
    func testAScrewdriverOnAScrewUnderItsFootIsAnAttemptAtTheRefit() throws {
        var session = try PolicySession(graph: try builtGraph(.copy))
        try session.play(toTheBattery)
        try session.unplugBattery()
        try session.play(policySwapSteps + ["plug_battery"])
        try session.receive(gateOutput(changes: [update("foot_rear_left", "attached")]))
        try session.play(["refit_cover"])
        try session.receive(gateOutput(contacts: [screwdriver(1, "slot:screw_3")]))
        try assertWarned(
            &session, attempt: "refit_screw_3", unmet: [fact("foot_rear_left"): [.peeled]], hazard: false)
    }

    /// INC-45 (3), 5.9.1's own case: the battery is back in as expected, then a hand touches the SSD.
    /// Both steps there are done, so the first in the plan is the attempted one; the W5 comes back
    /// "together with the OUT OF ORDER ATTEMPT", and both stay.
    func testATouchInsideAfterTheBatteryIsBackShowsBothWarnings() throws {
        var session = try PolicySession()
        try session.play(toTheBattery)
        try session.unplugBattery()
        try session.play(policySwapSteps)
        try session.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        XCTAssertTrue(try session.run().hazardBanners.isEmpty)
        try session.receive(gateOutput(contacts: [touch(1, .hand, "part:ssd")]))
        try assertWarned(
            &session, attempt: "remove_ssd",
            unmet: [fact("battery_connector"): [.unplugged], fact("ssd_screw"): [.absent]], hazard: true)
    }

    /// INC-45, the last sequence: the SSD is out, the battery plugged in early, a hand at its slot.
    func testAHandAtAnEmptySlotIsAnAttemptToPutThePartIn() throws {
        var session = try PolicySession()
        try session.play(toTheBattery)
        try session.unplugBattery()
        try session.play(["remove_ssd_screw", "remove_ssd"])
        try session.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        try session.receive(gateOutput(contacts: [touch(1, .hand, "part:ssd")]))
        try assertWarned(
            &session, attempt: "insert_ssd", unmet: [fact("battery_connector"): [.unplugged]], hazard: true)
    }

    /// An attempt's warning still ends when its step is done after it: also when the step was
    /// done once before, and when the change arrives with the contact, at the next input.
    func testAnAttemptsWarningEndsWhenItsStepIsDoneAfterIt() throws {
        var again = try makeSequencer()
        try again.playThroughSwap()
        try again.play(["refit_ssd_screw", "plug_battery"])
        _ = try again.receive(gateOutput(contacts: [screwdriver(1, "slot:ssd_screw")]))
        XCTAssertEqual(again.warnings.map(\.step), [step("remove_ssd_screw")])
        let out = try again.receive(gateOutput(changes: [update("ssd_screw", "absent", sources: ["crop"])]))
        XCTAssertEqual(out.cleared.map(\.label), [.outOfOrderAttempt])
        XCTAssertEqual(again.warnings.map(\.label), [.outOfOrder])

        var together = try makeSequencer()
        try together.play(["power_off", "flip_device", "peel_foot", "remove_screw_1", "remove_screw_2"])
        _ = try together.receive(
            gateOutput(
                changes: [update("cover", "removed", sources: ["depth"])],
                contacts: [touch(1, .tool("plastic_pry_tool"), "edge:front")]))
        XCTAssertEqual(together.warnings.map(\.label), [.outOfOrderAttempt, .outOfOrder])
        XCTAssertEqual(try together.receive(gateOutput()).cleared.map(\.label), [.outOfOrderAttempt])
    }

    // MARK: - Reassembly with an access step skipped (INC-44; report 5.6.3, 5.9.1)

    /// Everything up to the given swap steps, but the laptop is never said to be off: a skipped
    /// access step no other step needs, which keeps the current phase at access.
    private func skippingPowerOff(_ swap: [String]) throws -> PolicySession {
        var session = try PolicySession()
        try session.play(Array(toTheBattery.dropFirst()))
        try session.unplugBattery()
        try session.play(swap)
        XCTAssertEqual(session.sequencer.phase, .access)
        XCTAssertEqual(session.sequencer.next, [step("power_off")])
        return session
    }

    private let plugged = gateOutput(changes: [update("battery_connector", "plugged")])

    /// Once the swap is done, plugging the battery in closes the device (5.2.3): SKIPPED, with the
    /// skipped step still pending, and `unplug_battery` keeps its done flag. Nothing inside was left,
    /// so the reminder shows, a touch inside still brings the W5 back, and it then stays.
    func testReassemblyIsNotUndoingWhileAnAccessStepIsSkipped() throws {
        var session = try skippingPowerOff(policySwapSteps)
        try session.receive(gateOutput(contacts: [touch(1, .hand, "part:ssd")]))
        try session.receive(gateOutput(ended: [Gate.ContactEnd(track: 1, region: "part:ssd")]))
        try session.receive(plugged)
        XCTAssertEqual(session.reports.last?.labels, [.skipped])
        XCTAssertEqual(session.sequencer.pending, [.skipped(step("power_off"))])
        XCTAssertNotNil(session.sequencer.done[step("unplug_battery")])
        let commands = try session.run()
        XCTAssertTrue(commands.hazardBanners.isEmpty)
        XCTAssertNotNil(commands.widget("hazard.battery_live.reminder"))

        try session.receive(gateOutput(contacts: [touch(2, .hand, "part:ssd")]))
        XCTAssertEqual(try session.run().hazardBanners.count, 1)
        try session.receive(gateOutput(ended: [Gate.ContactEnd(track: 2, region: "part:ssd")]))
        XCTAssertEqual(try session.run().hazardBanners.count, 1)
    }

    /// Before the swap is done, plugging the battery back in is still a self-correction (5.6.3), and
    /// the hazard shows.
    func testPluggingInDuringTheSwapIsStillUndone() throws {
        var session = try skippingPowerOff(["remove_ssd_screw", "remove_ssd"])
        try session.receive(plugged)
        XCTAssertEqual(session.reports.last?.labels, [.undone])
        XCTAssertNil(session.sequencer.done[step("unplug_battery")])
        XCTAssertEqual(try session.run().hazardBanners.count, 1)
    }

    /// INC-44's guard: the battery plugged in before the SSD's screw, and the screw then refitted over
    /// the live battery. No step inside remains, but 5.9.1 excludes a battery plugged in early, so
    /// the W5 stays, with or without a skipped access step, until the battery is unplugged and
    /// plugged in again.
    func testAScrewRefittedOverALiveBatteryKeepsTheWarning() throws {
        for skipped in [true, false] {
            var session = try PolicySession()
            try session.play(skipped ? Array(toTheBattery.dropFirst()) : toTheBattery)
            try session.unplugBattery()
            try session.play(swapSteps)
            try session.receive(plugged)
            XCTAssertEqual(session.reports.last?.labels, [.skipped])
            XCTAssertEqual(try session.run().hazardBanners.count, 1)
            try session.receive(gateOutput(changes: [update("ssd_screw", "present", sources: ["crop"])]))
            XCTAssertEqual(session.reports.last?.labels, [.outOfOrder])
            for _ in 1...2 {
                let commands = try session.run()
                XCTAssertEqual(commands.hazardBanners.count, 1)
                XCTAssertNil(commands.widget("hazard.battery_live.reminder"))
                try session.receive(gateOutput())
            }
            try session.receive(gateOutput(changes: [update("cover", "attached", sources: ["depth"])]))
            XCTAssertEqual(session.reports.last?.questions.map(\.reason), [.hazardClear])

            try session.answer(vlm("cover", .attached, .rejected))
            try session.unplugBattery()
            XCTAssertTrue(try session.run().hazardBanners.isEmpty)
            try session.receive(plugged)
            XCTAssertNotNil(try session.run().widget("hazard.battery_live.reminder"))
        }
    }

    /// The skipped step's fact is unseen when the battery goes in. The label is VERIFY, as Algorithm 4
    /// has it, and never UNDONE; the W5 shows meanwhile (invariant 6; INC-50). Whatever the answer,
    /// `unplug_battery` keeps its done flag, and only the SSD's screw decides whether the W5 stays.
    func testAnUnseenSkippedStepDoesNotDelayTheWarning() throws {
        for (swap, outcome) in [
            (swapSteps, Sequencer.Answer.Outcome.confirmed), (swapSteps, .rejected),
            (policySwapSteps, .confirmed), (policySwapSteps, .rejected),
        ] {
            let name = "\(swap.count) \(outcome)"
            var session = try skippingPowerOff(swap)
            try session.receive(gateOutput(changes: [update("battery_connector", "plugged")], unknown: ["power"]))
            XCTAssertEqual(session.reports.last?.labels, [.verify], name)
            XCTAssertEqual(session.sequencer.value("battery_connector"), .plugged, name)
            XCTAssertEqual(try session.run().hazardBanners.count, 1, name)

            try session.answer(vlm("power", .off, outcome))
            XCTAssertNotNil(session.sequencer.done[step("unplug_battery")], name)
            XCTAssertNotNil(session.sequencer.done[step("plug_battery")], name)
            XCTAssertEqual(session.sequencer.done[step("power_off")], outcome == .confirmed ? .expected : nil, name)
            XCTAssertEqual(try session.run().hazardBanners.count, swap == swapSteps ? 1 : 0, name)
        }
    }

    /// The exception takes SKIPPED only in reassembly: with a swap step left, one outside the
    /// device, a plugged battery is still a hazard (5.9.1).
    func testABatterySkippedOverASwapStepGetsNoException() throws {
        var graph = try storageGraph()  // An SSD with no screw, so nothing inside is left after it.
        graph.steps.removeAll { $0.target == fact("ssd_screw") }
        for index in graph.steps.indices { graph.steps[index].pre[fact("ssd_screw")] = nil }
        var session = try PolicySession(graph: graph)
        try session.play(toTheBattery)
        try session.unplugBattery()
        try session.play(["remove_ssd", "insert_ssd"])
        try session.receive(plugged)
        XCTAssertEqual(session.reports.last?.labels, [.skipped])
        XCTAssertEqual(try session.run().hazardBanners.count, 1)
        try session.play(["confirm_replacement"])
        XCTAssertEqual(try session.run().hazardBanners.count, 1)
    }

    /// Review R1 on #142: the exception once given, the SSD's screw comes out and goes back over the
    /// live battery, with no contact seen. That work was not done with the battery unplugged (5.9.1),
    /// so the W5 stays and the cover asks the VLM, whichever label the plug had. The way out is the
    /// path that unplugs the battery, refits the screw and plugs it in again.
    func testInsideWorkRedoneOverALiveBatteryKeepsTheWarning() throws {
        func screw(_ value: String) -> Gate.Output {
            gateOutput(changes: [update("ssd_screw", value, sources: ["crop"])])
        }
        for (start, label) in [(1, Sequencer.Label.skipped), (0, .expected), (0, .recoveryStep)] {
            var session = try PolicySession()
            try session.play(Array(toTheBattery.dropFirst(start)))
            try session.unplugBattery()
            try session.play(policySwapSteps)
            if label == .recoveryStep {
                try session.follow(.init(path: [step("plug_battery")], restores: [fact("cover"): [.attached]]))
            }
            try session.receive(plugged)
            XCTAssertEqual(session.sequencer.done[step("plug_battery")], label)
            XCTAssertNotNil(try session.run().widget("hazard.battery_live.reminder"), "\(label)")

            for value in ["absent", "present"] {
                try session.receive(screw(value))
                XCTAssertEqual(session.reports.last?.labels, [.outOfOrder], "\(label) \(value)")
                XCTAssertEqual(try session.run().hazardBanners.count, 1, "\(label) \(value)")
            }
            try session.receive(gateOutput(changes: [update("cover", "attached", sources: ["depth"])]))
            XCTAssertEqual(session.reports.last?.questions.map(\.reason), [.hazardClear], "\(label)")
            try session.answer(vlm("cover", .attached, .rejected))

            try session.receive(screw("absent"))
            try session.follow(
                .init(
                    path: ["unplug_battery", "refit_ssd_screw", "plug_battery"].map(step),
                    restores: [fact("cover"): [.attached]]))
            try session.unplugBattery()
            try session.receive(screw("present"))
            try session.receive(plugged)
            XCTAssertEqual(session.sequencer.done[step("plug_battery")], .recoveryStep)
            XCTAssertNotNil(try session.run().widget("hazard.battery_live.reminder"), "\(label)")
        }
    }

    /// Review round 2 on #142: a part inside that no step explains changes over the live battery, with
    /// no contact seen (OFF GRAPH). It withdraws the exception like any work inside; the part put
    /// back does not return it, and unplugging the battery and plugging it in again does.
    func testAnOffGraphChangeInsideOverALiveBatteryBringsTheWarningBack() throws {
        for (start, label) in [(1, Sequencer.Label.skipped), (0, .expected)] {
            var session = try PolicySession()
            try session.play(Array(toTheBattery.dropFirst(start)))
            try session.unplugBattery()
            try session.play(policySwapSteps)
            try session.receive(plugged)
            XCTAssertEqual(session.sequencer.done[step("plug_battery")], label)
            XCTAssertNotNil(try session.run().widget("hazard.battery_live.reminder"), "\(label)")
            for value in ["out", "seated"] {
                try session.receive(gateOutput(changes: [update("wifi_card", value)]))
                XCTAssertEqual(session.reports.last?.labels, [.offGraph], "\(label) \(value)")
                XCTAssertEqual(try session.run().hazardBanners.count, 1, "\(label) \(value)")
            }
            try session.receive(gateOutput(changes: [update("cover", "attached", sources: ["depth"])]))
            XCTAssertEqual(session.reports.last?.questions.map(\.reason), [.hazardClear], "\(label)")
            try session.answer(vlm("cover", .attached, .rejected))
            try session.unplugBattery()
            XCTAssertTrue(try session.run().hazardBanners.isEmpty, "\(label)")
            try session.receive(plugged)
            XCTAssertNotNil(try session.run().widget("hazard.battery_live.reminder"), "\(label)")
        }
    }

    /// Review R2 on #142, under INC-34's `mirror`, where plugging the battery in needs the SSD's screw
    /// back. A hand reaches for the connector and hides the screw's slot, so the VLM is asked about the
    /// screw. The battery's label waits for that answer, and its W5 does not (invariant 6; INC-50).
    func testAQuestionFromAHandAtTheConnectorDoesNotDelayTheWarning() throws {
        var session = try PolicySession(graph: try builtGraph(.mirror))
        try session.play(toTheBattery)
        try session.unplugBattery()
        try session.play(swapSteps)
        try session.receive(
            gateOutput(contacts: [touch(1, .hand, "part:battery_connector")], unknown: ["ssd_screw"]))
        XCTAssertEqual(session.reports.last?.questions.map(\.asked), [[fact("ssd_screw"): [.present]]])
        try session.receive(plugged)
        XCTAssertEqual(session.reports.last?.labels, [.verify])
        XCTAssertEqual(try session.run().hazardBanners.count, 1)
        try session.answer(vlm("ssd_screw", .present, .rejected))
        XCTAssertEqual(session.reports.last?.labels, [.outOfOrder])
        XCTAssertEqual(try session.run().hazardBanners.count, 1)
    }
}
