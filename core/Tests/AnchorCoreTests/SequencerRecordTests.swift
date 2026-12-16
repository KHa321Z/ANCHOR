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
