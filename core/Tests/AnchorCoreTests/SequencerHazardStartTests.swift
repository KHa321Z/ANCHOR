import Foundation
import XCTest

@testable import AnchorCore

/// A change that starts a hazard shows its W5 at once, whatever question is open (report 5.9.1, "a
/// warning starts without waiting"; invariant 6; INC-50). Only the step's label waits, and the
/// answer gives it as if the change had not been written yet. Each hazard is read from the
/// screen, through the trigger policy.
final class SequencerHazardStartTests: XCTestCase {
    private typealias Outcome = Sequencer.Answer.Outcome

    private let plugged = gateOutput(changes: [update("battery_connector", "plugged")])

    /// The defect's sequence, up to the battery: the swap is done and the SSD's screw still out.
    private func swapDone(_ graph: ProcedureGraph? = nil) throws -> PolicySession {
        var session = try PolicySession(graph: graph)
        try session.play(toTheBattery)
        try session.unplugBattery()
        try session.play(swapSteps)
        return session
    }

    /// The same, then the battery reads plugged in while the screw's slot is unseen.
    private func waitingOnTheScrew(_ graph: ProcedureGraph? = nil) throws -> PolicySession {
        var session = try swapDone(graph)
        try session.receive(
            gateOutput(changes: [update("battery_connector", "plugged")], unknown: ["ssd_screw"]))
        XCTAssertEqual(session.reports.last?.labels, [.verify])
        XCTAssertEqual(session.reports.last?.questions.map(\.asked), [[fact("ssd_screw"): [.present]]])
        return session
    }

    private func assertHazard(
        _ session: inout PolicySession, _ name: String = "", file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let commands = try session.run()
        XCTAssertEqual(commands.hazardBanners.count, 1, name, file: file, line: line)
        XCTAssertNil(commands.widget("hazard.battery_live.reminder"), name, file: file, line: line)
    }

    private func assertReminder(
        _ session: inout PolicySession, _ name: String = "", file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let commands = try session.run()
        XCTAssertEqual(commands.hazardBanners.count, 0, name, file: file, line: line)
        XCTAssertNotNil(commands.widget("hazard.battery_live.reminder"), name, file: file, line: line)
    }

    /// The way out: the battery unplugged, as the VLM confirms, the screw refitted if it is still out,
    /// and the battery plugged in again. The W5 ends, and the reminder shows.
    private func replug(
        _ session: inout PolicySession, _ name: String = "", screw: Bool = false, file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        try session.receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
        XCTAssertEqual(session.reports.last?.questions.map(\.reason), [.hazardClear], name, file: file, line: line)
        try assertHazard(&session, name, file: file, line: line)
        try session.answer(vlm("battery_connector", .unplugged, .confirmed))
        XCTAssertNil(session.sequencer.done[step("plug_battery")], name, file: file, line: line)
        XCTAssertTrue(try session.run().hazardBanners.isEmpty, name, file: file, line: line)
        if screw { try session.receive(gateOutput(changes: [update("ssd_screw", "present", sources: ["crop"])])) }
        try session.receive(plugged)
        try assertReminder(&session, name, file: file, line: line)
    }

    /// The fixture and the graphs built under each reading of INC-34.
    private func graphs() throws -> [(name: String, graph: ProcedureGraph)] {
        [("fixture", try storageGraph()), ("copy", try builtGraph(.copy)), ("mirror", try builtGraph(.mirror))]
    }

    // MARK: - A question about another fact

    /// The battery is plugged in while the SSD's screw is unseen. The W5 shows at once and stays while
    /// the question is open, and the step is not done yet. Confirmed: both steps are done, but the screw
    /// may have gone in after the battery, so the W5 stays (review R1 on #143). Rejected: the battery
    /// went in early, and the W5 stays. Either way, unplugging the battery ends it once the VLM
    /// confirms, and plugging it in again earns the reminder. No answer: nothing changes.
    func testABatteryPluggedInWhileTheScrewIsUnseenWarnsAtOnce() throws {
        for (graphName, graph) in try graphs() {
            for outcome in [Outcome.confirmed, .rejected, .inconclusive, .timedOut, .refused] {
                let name = "\(graphName), \(outcome)"
                var session = try waitingOnTheScrew(graph)
                for _ in 1...2 {
                    try assertHazard(&session, name)
                    XCTAssertEqual(session.sequencer.value("battery_connector"), .plugged, name)
                    XCTAssertNil(session.sequencer.done[step("plug_battery")], name)
                    try session.receive(gateOutput(unknown: ["battery_connector", "ssd_screw"]))
                }

                try session.answer(vlm("ssd_screw", .present, outcome))
                XCTAssertEqual(session.sequencer.value("battery_connector"), .plugged, name)
                switch outcome {
                case .confirmed:
                    XCTAssertEqual(session.reports.last?.labels, [.expected, .expected], name)
                    XCTAssertEqual(
                        session.reports.last?.completed, ["refit_ssd_screw", "plug_battery"].map(step), name)
                    XCTAssertEqual(session.sequencer.next, [step("refit_cover")], name)
                    XCTAssertEqual(session.sequencer.pending, [], name)
                    try assertHazard(&session, name)
                    try replug(&session, name)
                case .rejected:
                    let label: Sequencer.Label = graphName == "mirror" ? .outOfOrder : .skipped
                    XCTAssertEqual(session.reports.last?.labels, [label], name)
                    XCTAssertEqual(session.sequencer.done[step("plug_battery")], label, name)
                    XCTAssertEqual(session.sequencer.value("ssd_screw"), .absent, name)
                    XCTAssertEqual(session.sequencer.next, [step("refit_ssd_screw")], name)
                    try assertHazard(&session, name)
                    try replug(&session, name, screw: true)
                default:
                    XCTAssertEqual(session.reports.last, Sequencer.Report(), name)
                    XCTAssertNil(session.sequencer.done[step("plug_battery")], name)
                    try assertHazard(&session, name)
                }
            }
        }
    }

    /// The same when the user taps Mark done instead, and when the open question about the screw is a
    /// fine state the gate raised before.
    func testATapAndAnOpenFineStateQuestionWarnAtOnceToo() throws {
        var tapped = try swapDone()
        try tapped.receive(gateOutput(unknown: ["ssd_screw"]))
        try tapped.tap(.markDone(step("plug_battery")))
        XCTAssertEqual(tapped.reports.last?.labels, [.verify])
        try assertHazard(&tapped)

        var asked = try swapDone()
        try asked.receive(gateOutput(unknown: ["ssd_screw"], ambiguous: ["ssd_screw"]))
        XCTAssertEqual(asked.reports.last?.questions.map(\.reason), [.fineState])
        try asked.receive(plugged)
        XCTAssertEqual(asked.reports.last?.labels, [.verify])
        XCTAssertEqual(asked.reports.last?.questions, [])
        try assertHazard(&asked)
        try asked.answer(vlm("ssd_screw", .present, .confirmed))
        XCTAssertEqual(asked.reports.last?.labels, [.expected, .expected])
        try assertHazard(&asked)
    }

    /// Review R1 on #143: the screw is refitted over the live battery with no contact seen, and shows
    /// only in the VLM's answer, or in a tap. Nobody can tell whether it went in before the battery, so
    /// the exception is withdrawn: the W5 stays and closing the cover asks the VLM, with or without a
    /// skipped access step.
    func testAScrewThatOnlyAnAnswerFindsRefittedKeepsTheWarning() throws {
        for skipped in [true, false] {
            for byTap in [true, false] {
                let name = "skipped \(skipped), tap \(byTap)"
                var session = try PolicySession()
                try session.play(skipped ? Array(toTheBattery.dropFirst()) : toTheBattery)
                try session.unplugBattery()
                try session.play(swapSteps)
                try session.receive(
                    gateOutput(changes: [update("battery_connector", "plugged")], unknown: ["ssd_screw"]))
                if byTap {
                    try session.tap(.confirmValue(fact("ssd_screw"), .present))
                } else {
                    try session.answer(vlm("ssd_screw", .present, .confirmed))
                }
                let label: Sequencer.Label = skipped ? .skipped : .expected
                XCTAssertEqual(session.reports.last?.labels, [label, label], name)
                try assertHazard(&session, name)
                try session.receive(gateOutput(changes: [update("cover", "attached", sources: ["depth"])]))
                XCTAssertEqual(session.reports.last?.questions.map(\.reason), [.hazardClear], name)
                try session.answer(vlm("cover", .attached, .rejected))
                try assertHazard(&session, name)
                try replug(&session, name)
            }
        }
    }

    /// A screw seen going in before the battery is no matter of doubt, though its slot is unseen when
    /// the battery goes in: nothing is asked and the reminder shows (5.9.1).
    func testAScrewSeenGoingInBeforeTheBatteryEarnsTheReminder() throws {
        var session = try swapDone()
        try session.receive(gateOutput(changes: [update("ssd_screw", "present", sources: ["crop"])]))
        try session.receive(
            gateOutput(changes: [update("battery_connector", "plugged")], unknown: ["ssd_screw"]))
        XCTAssertEqual(session.reports.last?.labels, [.expected])
        XCTAssertEqual(session.reports.last?.questions, [])
        try assertReminder(&session)
    }

    /// The other half of the rule: the cover comes off while a screw recorded as in is unseen. The
    /// battery is assumed plugged, so the W5 shows at once, and stays whatever the answer.
    func testACoverRemovedWhileAScrewIsUnseenWarnsAtOnce() throws {
        for outcome in [Outcome.confirmed, .rejected] {
            var session = try PolicySession()
            try session.play(["power_off", "flip_device", "peel_foot", "remove_screw_1", "remove_screw_2"])
            try session.receive(
                gateOutput(changes: [update("cover", "removed", sources: ["depth"])], unknown: ["screw_3"]))
            XCTAssertEqual(session.reports.last?.labels, [.verify])
            XCTAssertNil(session.sequencer.done[step("pry_cover")])
            try assertHazard(&session, outcome.rawValue)

            try session.answer(vlm("screw_3", .absent, outcome))
            XCTAssertEqual(
                session.reports.last?.labels, outcome == .confirmed ? [.expected, .expected] : [.outOfOrder])
            XCTAssertEqual(
                session.sequencer.done[step("pry_cover")], outcome == .confirmed ? .expected : .outOfOrder)
            XCTAssertEqual(session.sequencer.value("cover"), .removed)
            try assertHazard(&session, outcome.rawValue)
        }
    }

    /// Both halves of the hazard wait, each on its own question: the cover, closed over an unplugged
    /// battery and opened again while a refitted screw is unseen, then the battery. Neither starts the
    /// hazard alone; together they do, and answering one question at a time does not end it.
    func testTwoWaitingChangesThatStartAHazardTogetherWarnAtOnce() throws {
        var session = try swapDone()
        try session.receive(gateOutput(changes: [update("cover", "attached", sources: ["depth"])]))
        try session.receive(gateOutput(changes: [update("screw_3", "present", sources: ["crop"])]))
        try session.receive(
            gateOutput(changes: [update("cover", "removed", sources: ["depth"])], unknown: ["screw_3"]))
        XCTAssertEqual(session.reports.last?.labels, [.verify])
        XCTAssertTrue(try session.run().hazardBanners.isEmpty)
        try session.receive(
            gateOutput(changes: [update("battery_connector", "plugged")], unknown: ["screw_3", "ssd_screw"]))
        XCTAssertEqual(session.reports.last?.labels, [.verify])
        XCTAssertEqual(session.sequencer.questions.count, 2)
        try assertHazard(&session)
        try session.answer(vlm("screw_3", .absent, .confirmed))
        try assertHazard(&session)
        try session.answer(vlm("ssd_screw", .present, .rejected))
        try assertHazard(&session)
        XCTAssertEqual(session.sequencer.questions, [])
    }

    // MARK: - While the label waits

    /// The hazard ends as strictly as any other (invariant 5): the cover closed over it asks the VLM,
    /// whether it closes later or in the same gate output, and a rejected answer keeps the W5.
    func testClosingTheCoverOverAWaitingBatteryAsksTheVLM() throws {
        let closed = update("cover", "attached", sources: ["depth"])
        for together in [false, true] {
            var session = try swapDone()
            try session.receive(
                gateOutput(
                    changes: [update("battery_connector", "plugged")] + (together ? [closed] : []),
                    unknown: ["ssd_screw"]))
            if !together { try session.receive(gateOutput(changes: [closed], unknown: ["ssd_screw"])) }
            XCTAssertEqual(session.sequencer.questions.map(\.reason).filter { $0 == .hazardClear }.count, 1)
            XCTAssertEqual(session.sequencer.value("cover"), .removed)
            try assertHazard(&session)
            try session.answer(vlm("cover", .attached, .rejected))
            try assertHazard(&session)
            try session.answer(vlm("ssd_screw", .present, .rejected))
            XCTAssertEqual(session.sequencer.done[step("plug_battery")], .skipped)
            try assertHazard(&session)
        }
    }

    /// Work inside while the label waits is work over a live battery: it is warned about at once, and
    /// withdraws the reassembly exception as it would after the step (5.9.1, INC-46), so a
    /// confirmed answer does not turn the W5 into the reminder, even one about a part outside.
    func testWorkInsideWhileTheLabelWaitsKeepsTheWarning() throws {
        let attempt = gateOutput(contacts: [touch(1, .tool("screwdriver"), "slot:ssd_screw")])
        let ended = gateOutput(ended: [Gate.ContactEnd(track: 1, region: "slot:ssd_screw")])
        let offGraph = gateOutput(changes: [update("wifi_card", "out")])
        for (inputs, label) in [([attempt, ended], Sequencer.Label.outOfOrderAttempt), ([offGraph], .offGraph)] {
            var session = try PolicySession()
            try session.play(Array(toTheBattery.dropFirst()))
            try session.unplugBattery()
            try session.play(policySwapSteps)
            try session.receive(gateOutput(changes: [update("battery_connector", "plugged")], unknown: ["power"]))
            XCTAssertEqual(session.reports.last?.labels, [.verify], "\(label)")
            var labels: [Sequencer.Label?] = []
            for input in inputs {
                try session.receive(input)
                labels += session.reports.last?.labels ?? []
            }
            XCTAssertTrue(labels.contains(label), "\(label)")
            try session.answer(vlm("power", .off, .confirmed))
            XCTAssertEqual(session.sequencer.done[step("plug_battery")], .expected, "\(label)")
            try assertHazard(&session, "\(label)")

            try session.unplugBattery()
            try session.receive(plugged)
            try assertReminder(&session, "\(label)")
        }
    }

    // MARK: - Ties

    /// Two steps explain the cover's removal equally well. Algorithm 4 asks first; here the plan order
    /// breaks the tie at once, as it does after an answer (INC-35), since the question is only
    /// whether the camera is right, and a hazard does not wait for that.
    func testATieDoesNotDelayTheWarning() throws {
        let graph = try storageGraph([try appended("/steps", copying: 6, ["id": .string("pry_cover_again")])])
        var session = try PolicySession(graph: graph)
        try session.play(accessSteps.dropLast().map { $0 })
        try session.receive(gateOutput(changes: [update("cover", "removed", sources: ["depth"])]))
        XCTAssertEqual(session.reports.last?.questions, [])
        XCTAssertEqual(session.reports.last?.completed, [step("pry_cover")])
        try assertHazard(&session)
    }

    // MARK: - A question about the hazard's own fact

    /// Runs the real gate with the default configuration on frames that read one fact clearly, until
    /// the W5 shows. Returns the seconds it took, or nil after two.
    private func timeToWarning(_ session: inout PolicySession, _ reading: Gate.Reading) throws -> Double? {
        var gate = Gate(
            settings: try JSONDecoder().decode(
                Gate.Settings.self, from: Data(contentsOf: Repo.url("config/anchor.default.json"))))
        for i in 0...16 {
            let output = try gate.step(
                frame(i, [reading]), state: session.sequencer.gateState, waiting: session.sequencer.gateWaiting)
            try session.receive(output)
            if try !session.run().hazardBanners.isEmpty { return Double(i) / fps }
        }
        return nil
    }

    /// A half-lifted cover is asked about as a fine state, and comes off before the answer. A clear
    /// reading settles what the camera itself asked, so the W5 shows after `t_conf`; the answer,
    /// which is about an older image, comes too late to change anything.
    func testACoverAskedAboutIsStillSeenComingOff() throws {
        var session = try PolicySession()
        try session.play(accessSteps.dropLast().map { $0 })
        try session.receive(gateOutput(unknown: ["cover"], ambiguous: ["cover"]))
        XCTAssertEqual(session.sequencer.questions.map(\.reason), [.fineState])
        let removed = try Gate.Reading(
            fact: "cover", scores: ["attached": 0.05, "released": 0.05, "removed": 0.9], hidden: 0,
            sources: ["depth"])
        XCTAssertEqual(try timeToWarning(&session, removed), 0.5)
        XCTAssertEqual(session.sequencer.done[step("pry_cover")], .expected)
        XCTAssertEqual(session.sequencer.entry("cover")?.sources, ["depth"])
        XCTAssertEqual(session.sequencer.questions, [])

        try session.answer(vlm("cover", .attached, .confirmed))
        XCTAssertEqual(session.sequencer.value("cover"), .removed)
        try assertHazard(&session)
    }

    /// The battery, hidden by a hand that reaches for the SSD, is asked about; the user plugs it in
    /// before the answer.
    func testABatteryAskedAboutIsStillSeenPluggedIn() throws {
        var session = try PolicySession()
        try session.play(toTheBattery)
        try session.unplugBattery()
        try session.play(["remove_ssd_screw"])
        try session.receive(gateOutput(contacts: [touch(1, .hand, "part:ssd")], unknown: ["battery_connector"]))
        XCTAssertEqual(
            session.sequencer.questions.map(\.asked), [[fact("battery_connector"): [.unplugged]]])
        let plugged = try Gate.Reading(
            fact: "battery_connector", scores: ["plugged": 0.9, "unplugged": 0.05], hidden: 0, sources: ["crop"])
        XCTAssertEqual(try timeToWarning(&session, plugged), 0.5)
        XCTAssertEqual(session.sequencer.questions, [])
        XCTAssertEqual(session.sequencer.value("battery_connector"), .plugged)
    }

    /// Review R3 on #143: Done, tapped on a step whose own fact is asked about, starts the hazard at once
    /// and settles the question. It never ends one: Done on `unplug_battery` still waits for the VLM.
    func testDoneOnAStepAskedAboutWarnsAtOnce() throws {
        var cover = try PolicySession()
        try cover.play(accessSteps.dropLast().map { $0 })
        try cover.receive(gateOutput(unknown: ["cover"], ambiguous: ["cover"]))
        try cover.tap(.markDone(step("pry_cover")))
        XCTAssertEqual(cover.reports.last?.labels, [.expected])
        XCTAssertEqual(cover.sequencer.entry("cover")?.sources, ["tap"])
        XCTAssertEqual(cover.sequencer.questions, [])
        try assertHazard(&cover)

        try cover.receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
        try cover.tap(.markDone(step("unplug_battery")))
        XCTAssertEqual(cover.sequencer.questions.map(\.reason), [.hazardClear])
        XCTAssertEqual(cover.sequencer.value("battery_connector"), .plugged)
        try assertHazard(&cover)

        var battery = try PolicySession()
        try battery.play(toTheBattery)
        try battery.unplugBattery()
        try battery.play(["remove_ssd_screw"])
        try battery.receive(gateOutput(contacts: [touch(1, .hand, "part:ssd")], unknown: ["battery_connector"]))
        XCTAssertEqual(battery.sequencer.questions.count, 1)
        try battery.tap(.markDone(step("plug_battery")))
        XCTAssertEqual(battery.sequencer.questions, [])
        XCTAssertEqual(battery.sequencer.value("battery_connector"), .plugged)
        try assertHazard(&battery)
    }

    /// Review R4 on #143: the cover, closed over an unplugged battery, and the battery are both asked
    /// about. Done on `pry_cover`, then on `plug_battery`: neither starts the hazard alone, but each
    /// settles its question, so the second shows the W5.
    func testTwoDonesThatStartAHazardTogetherWarnAtOnce() throws {
        var session = try swapDone()
        try session.receive(gateOutput(changes: [update("cover", "attached", sources: ["depth"])]))
        let hidden = ["battery_connector", "cover"]
        try session.receive(gateOutput(unknown: hidden, ambiguous: hidden))
        XCTAssertEqual(session.sequencer.questions.count, 2)
        try session.tap(.markDone(step("pry_cover")))
        XCTAssertEqual(session.sequencer.value("cover"), .removed)
        XCTAssertTrue(try session.run().hazardBanners.isEmpty)
        try session.tap(.markDone(step("plug_battery")))
        XCTAssertEqual(session.sequencer.value("battery_connector"), .plugged)
        XCTAssertEqual(session.sequencer.questions, [])
        try assertHazard(&session)
    }

    /// The gate goes on leaving alone a hazard's fact at its dangerous value: a clear reading cannot
    /// answer the question that would end the hazard (invariant 5).
    func testTheGateLeavesAFactThatWouldEndAHazardAlone() throws {
        var session = try PolicySession()
        try session.play(toTheBattery)
        try session.receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
        XCTAssertEqual(session.sequencer.questions.map(\.reason), [.hazardClear])
        XCTAssertEqual(session.sequencer.gateWaiting, ["battery_connector"])

        var waiting = try waitingOnTheScrew()
        XCTAssertEqual(waiting.sequencer.gateWaiting, ["battery_connector", "ssd_screw"])
        try assertHazard(&waiting)
    }
}
