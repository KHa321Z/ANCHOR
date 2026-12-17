import Foundation
import XCTest

@testable import AnchorCore

/// The three thresholds of report Table 5.10 and Equation 5.1 (PLAN.md CORE-06, Done when): a
/// widget of class c is shown only when its p reaches τ_c, read from the configuration (6.6.1
/// step 2). Each table puts p just below, at and just above a class's τ; every τ comes from
/// `config/anchor.default.json` or from settings made in the test, never from the code.
final class TriggerPolicyThresholdTests: XCTestCase {
    /// p just below τ is not enough; τ itself is (Equation 5.1: p ≥ τ_c).
    static let rows: [(String, (Double) -> Double, Bool)] = [
        ("just below", { $0.nextDown }, false),
        ("at", { $0 }, true),
        ("just above", { $0.nextUp }, true),
    ]

    /// The configuration has three thresholds: W5 lowest, then W6, then one for W1 to W4.
    func testTheConfigurationGivesThreeThresholds() throws {
        let tau = try configPolicySettings().tau
        let shared = try XCTUnwrap(tau[.w1])
        XCTAssertEqual([tau[.w2], tau[.w3], tau[.w4]], [shared, shared, shared], "one threshold for W1 to W4")
        let w5 = try XCTUnwrap(tau[.w5])
        let w6 = try XCTUnwrap(tau[.w6])
        XCTAssertLessThan(w5, w6, "a missed hazard costs most (Table 5.10)")
        XCTAssertLessThan(w6, shared)
    }

    /// Every class, through the VLM's proposals (Table 5.11, "any class").
    func testEachClassIsShownOnlyFromItsThreshold() throws {
        let tau = try configPolicySettings().tau
        for widgetClass in WidgetClass.allCases {
            let threshold = try XCTUnwrap(tau[widgetClass])
            for (name, p, shown) in Self.rows {
                var session = try PolicySession()
                let commands = try session.run(answer: [try proposal(widgetClass, p(threshold))])
                XCTAssertEqual(commands.widget("vlm.1.0") != nil, shown, "\(widgetClass) \(name) τ")
            }
        }
    }

    /// Each class has its own τ: one p against four different W1 to W4 thresholds, and the code
    /// reads them from the settings, not from Table 5.10.
    func testEachClassUsesItsOwnThreshold() throws {
        let tau: [WidgetClass: Double] = [.w1: 0.2, .w2: 0.4, .w3: 0.6, .w4: 0.8, .w5: 0.05, .w6: 0.7]
        let settings = try policySettings(tau: tau)
        for widgetClass in WidgetClass.allCases {
            var session = try PolicySession(settings: settings)
            let commands = try session.run(answer: [try proposal(widgetClass, 0.5)])
            XCTAssertEqual(commands.widget("vlm.1.0") != nil, 0.5 >= (tau[widgetClass] ?? 1), "\(widgetClass)")
        }
    }

    /// A hazard rule's W5 and its W1, at τ_W5 (5.9.1, Table 5.11): p is the product of the
    /// confidences of the rule's facts, here the cover (removed by tap, 1) and the battery
    /// connector, confirmed by the gate at p. The W1 goes with its W5 under the W5 threshold,
    /// below the W1 threshold.
    func testAHazardRuleUsesTheW5Threshold() throws {
        let settings = try configPolicySettings()
        let threshold = try XCTUnwrap(settings.tau[.w5])
        XCTAssertLessThan(threshold, try XCTUnwrap(settings.tau[.w1]))
        for (name, p, shown) in Self.rows {
            var session = try PolicySession()
            try session.play(toTheBattery)
            try session.receive(
                gateOutput(confirmations: [update("battery_connector", "plugged", confidence: p(threshold))]))
            let commands = try session.run()
            XCTAssertEqual(commands.hazardBanners.count, shown ? 1 : 0, "W5 \(name) τ_W5")
            XCTAssertEqual(commands.widget("hazard.battery_live.W1") != nil, shown, "its W1 \(name) τ_W5")
            if shown {
                XCTAssertEqual(commands.hazardBanners.first?.confidence, p(threshold))
                XCTAssertEqual(commands.widget("hazard.battery_live.W1")?.confidence, p(threshold))
                XCTAssertEqual(commands.screenState, .hazard)
            }
        }
    }

    /// A rule that holds on an assumed value is a safety override: no threshold test, no p
    /// (5.9.3). Even τ_W5 = 1 does not hold it back, while the same rule on observed values does
    /// not pass that threshold.
    func testARuleOnAnAssumedValueIsAnOverride() throws {
        let settings = try policySettings(tau: [.w5: 1])
        var assumed = try PolicySession(settings: settings)
        try assumed.play(toTheBattery)
        let commands = try assumed.run()
        XCTAssertEqual(commands.ids.prefix(2), ["hazard.battery_live", "hazard.battery_live.W1"])
        XCTAssertEqual(commands.widgets.prefix(2).map(\.override), [true, true])
        XCTAssertEqual(commands.widgets.prefix(2).map(\.confidence), [nil, nil])

        var observed = try PolicySession(settings: settings)
        try observed.play(toTheBattery)
        try observed.receive(gateOutput(confirmations: [update("battery_connector", "plugged", confidence: 0.9)]))
        XCTAssertTrue(try observed.run().hazardBanners.isEmpty)
    }

    /// A step's hazard note is a W5 at τ_W5, with the confidence of the contact that started the
    /// step (ADR-BOOT-03-widget-commands, INC-10).
    func testAStepNoteUsesTheW5Threshold() throws {
        let threshold = try XCTUnwrap(configPolicySettings().tau[.w5])
        for (name, p, shown) in Self.rows {
            var session = try PolicySession()
            try session.play([
                "power_off", "flip_device", "peel_foot", "remove_screw_1", "remove_screw_2", "remove_screw_3",
            ])
            try session.receive(
                gateOutput(contacts: [touch(1, .tool("plastic_pry_tool"), "edge:front", confidence: p(threshold))]))
            let note = try session.run().widget("pry_cover.note")
            XCTAssertEqual(note != nil, shown, "note \(name) τ_W5")
            XCTAssertEqual(note?.confidence, shown ? p(threshold) : nil)
        }
    }

    /// The sequencer's W6, at τ_W6: an attempt to pry the cover with its screws in (Algorithm 3),
    /// p the contact's confidence times the screws' (assumed, so 1) (Table 5.11).
    func testASequencerWarningUsesTheW6Threshold() throws {
        let threshold = try XCTUnwrap(configPolicySettings().tau[.w6])
        for (name, p, shown) in Self.rows {
            var session = try PolicySession()
            try session.play(["power_off", "flip_device", "peel_foot"])
            try session.receive(
                gateOutput(contacts: [touch(4, .tool("plastic_pry_tool"), "edge:front", confidence: p(threshold))]))
            XCTAssertEqual(session.sequencer.warnings.count, 1)
            let commands = try session.run()
            XCTAssertEqual(commands.of(.w6).count, shown ? 1 : 0, "W6 \(name) τ_W6")
            XCTAssertEqual(commands.screenState, shown ? .corrective : .normal)
        }
    }

    /// The current step's W1 to W4 at their own τ, with p the confidence of its target's reading
    /// (Table 5.11): screw 1, confirmed by the gate at p.
    func testTheStepWidgetsUseTheirThresholds() throws {
        let tau = try configPolicySettings().tau
        let ids: [WidgetClass: String] = [
            .w1: "group4.W1", .w2: "remove_screw_1.W2", .w3: "remove_screw_1.W3", .w4: "group4.W4",
        ]
        for widgetClass in [WidgetClass.w1, .w2, .w3, .w4] {
            let threshold = try XCTUnwrap(tau[widgetClass])
            for (name, p, shown) in Self.rows {
                var session = try PolicySession()
                try session.play(["power_off", "flip_device", "peel_foot"])
                try session.receive(gateOutput(confirmations: [update("screw_1", "present", confidence: p(threshold))]))
                let commands = try session.run()
                XCTAssertEqual(commands.step, StepID("remove_screw_1"))
                XCTAssertEqual(commands.widget(ids[widgetClass] ?? "") != nil, shown, "\(widgetClass) \(name) τ")
            }
        }
    }
}
