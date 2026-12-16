import Foundation
import XCTest

@testable import AnchorCore

/// The priority order W5, W6, W3, W1, W2, W4 (invariant 8, report 6.6.1 step 4) and the screen
/// limit: the W5 banner always, at most one W6, and at most `widget_limit` widgets anchored to
/// parts, the markers of one displayed step counting as one (6.6.1 step 5). PLAN.md CORE-06,
/// Done when. The limit comes from the configuration or from settings made here.
final class TriggerPolicyPriorityTests: XCTestCase {
    // MARK: - Priority order

    /// Proposals in any order come out in priority order.
    func testProposalsComeOutInPriorityOrder() throws {
        let arrivals: [[WidgetClass]] = [
            [.w1, .w2, .w3, .w4, .w5, .w6],
            [.w4, .w2, .w1, .w3, .w6, .w5],
            [.w6, .w4, .w5, .w2, .w3, .w1],
            [.w3, .w5, .w1, .w6, .w4, .w2],
        ]
        for arrival in arrivals {
            var session = try PolicySession()
            let answer = try arrival.map { try proposal($0, 1) }
            let commands = try session.run(answer: answer)
            let fromAnswer = commands.widgets.filter { $0.origin == .vlm }.map(\.widgetClass)
            XCTAssertEqual(fromAnswer, priority, "arrived as \(arrival)")
        }
    }

    /// Two widgets of one class keep the order they were proposed in, so the order is stable.
    func testEqualClassesKeepTheirOrder() throws {
        var session = try PolicySession()
        let answer = try [proposal(.w4, 1), proposal(.w3, 1), proposal(.w4, 1, answer: 1)]
        let commands = try session.run(answer: answer)
        XCTAssertEqual(commands.widgets.filter { $0.origin == .vlm }.map(\.id), ["vlm.1.1", "vlm.1.0", "vlm.1.2"])
    }

    /// The whole hazard screen of Figure 4.6: the rule's W5 and its W1 first, then the step's W2.
    /// The unplug step's own W1 on the battery connector is the hazard's W1, so it is not drawn
    /// twice; the W2 that shows the way out is dimmed, as 6.6.1 says (INC-15).
    func testAHazardsW1RanksWithItsW5() throws {
        var session = try PolicySession()
        try session.play(toTheBattery)
        let commands = try session.run(answer: [try proposal(.w3, 1), try proposal(.w6, 1)])
        XCTAssertEqual(
            commands.ids,
            ["hazard.battery_live", "hazard.battery_live.W1", "vlm.1.1", "vlm.1.0", "unplug_battery.W2"])
        XCTAssertEqual(commands.screenState, .hazard)
        XCTAssertEqual(commands.widget("unplug_battery.W2")?.dimReasons, [.hazard])
        XCTAssertEqual(commands.widget("vlm.1.0")?.dimReasons, [.hazard])
        XCTAssertFalse(commands.widget("hazard.battery_live.W1")?.dimmed ?? true)
        XCTAssertFalse(commands.widget("vlm.1.1")?.dimmed ?? true, "the W6 is not dimmed")
    }

    // MARK: - The screen limit

    /// At, below and above the limit: part widgets beyond it are dropped, lowest priority first,
    /// and widgets on the face or the screen do not count. Each limit from the settings.
    func testThePartLimitAtBelowAndAbove() throws {
        let configured = try configPolicySettings().widgetLimit
        for limit in Set([1, 2, configured]).sorted() {
            for count in [limit - 1, limit, limit + 1] where count >= 0 {
                var session = try PolicySession(settings: policySettings(widgetLimit: limit))
                // Rank W3, W1, W2 in turn, so the last ones proposed are the lowest priority.
                let partClasses = (0..<count).map { [WidgetClass.w3, .w1, .w2][$0 % 3] }
                let answer = try partClasses.map { try proposal($0, 1) } + [proposal(.w4, 1), proposal(.w5, 1)]
                let commands = try session.run(answer: answer)
                let parts = commands.widgets.filter { $0.anchor == .part }
                XCTAssertEqual(parts.count, min(count, limit), "limit \(limit), \(count) proposed")
                let kept = partClasses.enumerated().sorted {
                    (rank($0.element), $0.offset) < (rank($1.element), $1.offset)
                }
                .prefix(limit).map { "vlm.1.\($0.offset)" }
                XCTAssertEqual(Set(parts.map(\.id)), Set(kept), "the highest priority kept")
                XCTAssertNotNil(commands.widget("vlm.1.\(count)"), "the W4 is not counted")
                XCTAssertNotNil(commands.widget("vlm.1.\(count + 1)"), "the W5 is not counted")
            }
        }
    }

    private func rank(_ widgetClass: WidgetClass) -> Int { priority.firstIndex(of: widgetClass) ?? priority.count }

    /// The markers of one displayed step, the rings on its three screws, are one W1 (6.6.1 step 5,
    /// INC-08): with a limit of two, the W3 and that W1 fit, and the W2 does not.
    func testTheMarkersOfOneStepCountAsOne() throws {
        let configured = try configPolicySettings().widgetLimit
        for limit in [2, configured] {
            var session = try PolicySession(settings: policySettings(widgetLimit: limit))
            try session.play(["power_off", "flip_device", "peel_foot", "remove_screw_1"])
            let commands = try session.run()
            XCTAssertEqual(commands.step, StepID("remove_screw_2"))
            let ring = try XCTUnwrap(commands.widget("group4.W1"))
            XCTAssertEqual(ring.targets.map(\.rawValue), ["screw_1", "screw_2", "screw_3"])
            XCTAssertEqual(ring.content, .highlight(.init(shape: .ring, done: [FactID("screw_1")])))
            let parts =
                limit >= 3
                ? ["remove_screw_2.W3", "group4.W1", "remove_screw_2.W2"] : ["remove_screw_2.W3", "group4.W1"]
            XCTAssertEqual(commands.ids, parts + ["group4.W4"], "limit \(limit)")
        }
    }

    /// The W5 banner is always shown, and its W1 goes with it even past the limit; the other part
    /// widgets get what places are left (5.9.1, 6.6.1 step 5; INC-39).
    func testTheHazardIsShownWhateverTheLimit() throws {
        for limit in [1, 2] {
            var session = try PolicySession(settings: policySettings(widgetLimit: limit))
            try session.play(toTheBattery)
            let answer = try [proposal(.w5, 1), proposal(.w3, 1), proposal(.w1, 1, target: "ssd")]
            let commands = try session.run(answer: answer)
            XCTAssertEqual(commands.of(.w5).count, 2, "every banner, limit \(limit)")
            XCTAssertNotNil(commands.widget("hazard.battery_live.W1"))
            let others = commands.widgets.filter { $0.anchor == .part && $0.forHazard == nil }.map(\.id)
            XCTAssertEqual(others, Array(["vlm.1.1", "vlm.1.2"].prefix(limit - 1)), "limit \(limit)")
        }
    }

    /// At most one W6 card: the oldest standing warning (INC-39), then the VLM's.
    func testAtMostOneCorrectiveCard() throws {
        var session = try PolicySession()
        try session.play(["power_off", "flip_device", "peel_foot"])
        try session.receive(gateOutput(contacts: [touch(4, .tool("plastic_pry_tool"), "edge:front")]))
        try session.receive(gateOutput(contacts: [touch(5, .tool("screwdriver"), "part:battery_connector")]))
        XCTAssertEqual(session.sequencer.warnings.count, 2)
        let first = try XCTUnwrap(session.sequencer.warnings.first)
        let commands = try session.run(answer: [try proposal(.w6, 1)])
        XCTAssertEqual(commands.of(.w6).map(\.id), ["warning.\(first.id)"])
        XCTAssertEqual(commands.screenState, .corrective)
    }
}
