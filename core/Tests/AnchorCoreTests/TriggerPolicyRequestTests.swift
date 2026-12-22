import Foundation
import XCTest

@testable import AnchorCore

/// What the screen shows for a question the VLM could not settle (report 5.8.4) and at the second
/// stall (5.7.3), and when each goes away (INC-43).
final class TriggerPolicyRequestTests: XCTestCase {
    private func text(_ widget: WidgetCommand?) -> String? {
        guard case .information(let content)? = widget?.content, content.kind == .reminder else { return nil }
        return content.text
    }

    // MARK: - Moving the camera and tapping (5.8.4)

    /// No answer: a W4 asks for a clearer view, and stays, announced once, while the question is
    /// open. No answer twice: a W4 asks for the tap in its place. It ends with the question.
    func testAQuestionAsksForAClearerViewThenATap() throws {
        var session = try PolicySession()
        try session.pryWithHiddenScrews()
        let question = try XCTUnwrap(session.sequencer.questions.first)
        XCTAssertEqual(question.reason, .verify)
        let before = try session.run()
        let camera = "question.\(question.id).camera"
        let asked = try session.run(moveCamera: [question])
        XCTAssertEqual(asked.ids.filter { !before.ids.contains($0) }, [camera])
        let widget = try XCTUnwrap(asked.widget(camera))
        XCTAssertEqual(widget.widgetClass, .w4)
        XCTAssertTrue(widget.isNew)
        XCTAssertEqual(widget.step, StepID("pry_cover"))
        XCTAssertEqual(
            text(widget),
            "Move the camera for a clearer view of: screw 1. screw 2. screw 3, under the rear-left foot.")
        XCTAssertEqual(try session.run().widget(camera)?.isNew, false, "it stands, and is not announced again")

        let tap = "question.\(question.id).tap"
        let tapped = try session.run(askTap: [question])
        XCTAssertNil(tapped.widget(camera))
        XCTAssertEqual(tapped.widget(tap)?.isNew, true)
        XCTAssertEqual(
            text(tapped.widget(tap)),
            "The camera cannot confirm this. Check it, then confirm with a tap: screw 1 is absent. "
                + "screw 2 is absent. screw 3, under the rear-left foot is absent.")

        // A fact the user has settled is not asked about again.
        try session.tap(.confirmValue(FactID("screw_1"), .absent))
        XCTAssertEqual(
            text(try session.run().widget(tap)),
            "The camera cannot confirm this. Check it, then confirm with a tap: screw 2 is absent. "
                + "screw 3, under the rear-left foot is absent.")
        try session.tap(.confirmValue(FactID("screw_2"), .absent))
        try session.tap(.confirmValue(FactID("screw_3"), .absent))
        XCTAssertEqual(session.sequencer.questions, [])
        XCTAssertNil(try session.run().widget(tap))
    }

    /// The VLM's answer ends the request too, and a request about a question that closed before the
    /// run is not shown.
    func testAnAnswerEndsTheRequest() throws {
        var session = try PolicySession()
        try session.play(["power_off", "flip_device"])
        try session.receive(gateOutput(unknown: ["foot_rear_left"], ambiguous: ["foot_rear_left"]))
        let questions = session.sequencer.questions
        XCTAssertEqual(questions.map(\.reason), [.fineState])
        XCTAssertEqual(
            text(try session.run(askTap: questions).widget("question.\(questions[0].id).tap")),
            "The camera cannot confirm this. Check it, then confirm with a tap: "
                + "rear-left rubber foot is attached or peeled.")
        try session.answer(vlm("foot_rear_left", .attached, .confirmed))
        XCTAssertFalse(try session.run(moveCamera: questions).ids.contains { $0.hasPrefix("question.") })
    }

    /// While a hazard's end is being confirmed, the request is dimmed like any W4 and takes nothing
    /// from the warning, which only the VLM's answer ends (5.8.4, invariants 5 and 14).
    func testARequestNeverDisplacesAHazardWarning() throws {
        var session = try PolicySession()
        try session.play(toTheBattery)
        try session.receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
        let question = try XCTUnwrap(session.sequencer.questions.first)
        XCTAssertEqual(question.reason, .hazardClear)
        let before = try session.run()
        let asked = try session.run(moveCamera: [question])
        let id = "question.\(question.id).camera"
        XCTAssertEqual(asked.screenState, .hazard)
        XCTAssertEqual(asked.ids.filter { $0 != id }, before.ids, "every other widget stays, in its order")
        XCTAssertEqual(asked.widget(id)?.dimReasons.first, .hazard)
        XCTAssertEqual(asked.widgets.first?.id, "hazard.battery_live")

        try session.tap(.confirmValue(FactID("battery_connector"), .unplugged))
        let still = try session.run()
        XCTAssertEqual(still.screenState, .hazard)
        XCTAssertNotNil(still.widget(id), "the question is still open")
        try session.answer(vlm("battery_connector", .unplugged, .confirmed))
        let after = try session.run()
        XCTAssertEqual(after.screenState, .normal)
        XCTAssertNil(after.widget(id))
    }

    /// Under a W6 the request is dimmed, and the card stays.
    func testARequestIsDimmedUnderACorrectiveCard() throws {
        var session = try PolicySession()
        try session.play(["power_off", "flip_device", "peel_foot"])
        try session.receive(gateOutput(contacts: [touch(4, .tool("plastic_pry_tool"), "edge:front")]))
        try session.receive(gateOutput(unknown: ["foot_rear_left"], ambiguous: ["foot_rear_left"]))
        let question = try XCTUnwrap(session.sequencer.questions.first)
        let commands = try session.run(moveCamera: [question])
        XCTAssertEqual(commands.screenState, .corrective)
        XCTAssertEqual(commands.widgets.first?.widgetClass, .w6)
        XCTAssertEqual(commands.widget("question.\(question.id).camera")?.dimReasons, [.corrective])
    }

    // MARK: - The second stall (5.7.3)

    private static let check = "pry_cover.check"

    /// 5.7.3 (a): the cover was pried at and has not come off, so the screws only a tap marked out
    /// are to be checked, those the camera saw out are not. It stays until the cover is off.
    func testTheSecondStallAsksToCheckWhatOnlyATapConfirmed() throws {
        var session = try PolicySession()
        try session.play(["power_off", "flip_device", "peel_foot", "remove_screw_1", "remove_screw_2"])
        try session.receive(gateOutput(changes: [update("screw_3", "absent", sources: ["crop"])]))
        try session.receive(gateOutput(contacts: [touch(1, .tool("plastic_pry_tool"), "edge:front")]))
        XCTAssertNil(try session.run(firstStall: true).widget(Self.check))
        let stalled = try session.run(secondStall: true)
        let widget = try XCTUnwrap(stalled.widget(Self.check))
        XCTAssertEqual(widget.widgetClass, .w4)
        XCTAssertTrue(widget.isNew)
        XCTAssertEqual(text(widget), "Still stuck? First check: screw 1 is absent. screw 2 is absent.")
        XCTAssertEqual(try session.run().widget(Self.check)?.isNew, false)

        // The camera now sees one of them out: only the other is left to check.
        try session.receive(gateOutput(confirmations: [update("screw_1", "absent", sources: ["crop"])]))
        XCTAssertEqual(text(try session.run().widget(Self.check)), "Still stuck? First check: screw 2 is absent.")

        try session.receive(gateOutput(changes: [update("cover", "removed")]))
        XCTAssertNil(try session.run().widget(Self.check))
    }

    /// Any confirmed change is progress and ends it, on the same step too.
    func testProgressEndsTheSecondStall() throws {
        var session = try PolicySession()
        try session.tryToPry()
        XCTAssertNotNil(try session.run(secondStall: true).widget(Self.check))
        try session.receive(gateOutput(changes: [update("wifi_card", "raised", sources: ["depth"])]))
        let after = try session.run()
        XCTAssertEqual(after.step, StepID("pry_cover"))
        XCTAssertNil(after.widget(Self.check))
    }

    /// The report names no widget for a cover nobody has tried yet, for one whose fasteners the
    /// camera all saw out, or for another step: nothing is added (INC-43).
    func testTheSecondStallAddsNothingElsewhere() throws {
        var untried = try PolicySession()
        try untried.play([
            "power_off", "flip_device", "peel_foot", "remove_screw_1", "remove_screw_2", "remove_screw_3",
        ])
        XCTAssertEqual(try untried.run().ids, try untried.run(secondStall: true).ids)

        var seen = try PolicySession()
        try seen.play(["power_off", "flip_device", "peel_foot"])
        let screws = ["screw_1", "screw_2", "screw_3"].map { update($0, "absent", sources: ["crop"]) }
        try seen.receive(gateOutput(changes: screws))
        try seen.receive(gateOutput(contacts: [touch(1, .tool("plastic_pry_tool"), "edge:front")]))
        XCTAssertEqual(try seen.run().ids, try seen.run(secondStall: true).ids)

        var other = try PolicySession()
        try other.play(["power_off", "flip_device", "peel_foot"])
        XCTAssertEqual(try other.run().ids, try other.run(secondStall: true).ids)
    }
}

extension PolicySession {
    /// The cover pried at while its screws cannot be seen: a VERIFY about all three (Algorithm 3).
    mutating func pryWithHiddenScrews() throws {
        try play(["power_off", "flip_device", "peel_foot"])
        try receive(
            gateOutput(
                contacts: [touch(4, .tool("plastic_pry_tool"), "edge:front")],
                unknown: ["screw_1", "screw_2", "screw_3"]))
    }

    /// The screws marked out by taps, then the cover pried at as the plan allows.
    mutating func tryToPry() throws {
        try play(["power_off", "flip_device", "peel_foot", "remove_screw_1", "remove_screw_2", "remove_screw_3"])
        try receive(gateOutput(contacts: [touch(1, .tool("plastic_pry_tool"), "edge:front")]))
    }
}
