import Foundation
import XCTest

@testable import AnchorCore

/// The structure code adds to a graph, not the model (report 5.3.2, invariant 3): reversal
/// steps, the reassembly phase, the battery hazard rule and preconditions, pending fixes,
/// and each step's default widgets and engagement objects.
final class GraphStructureTests: XCTestCase {
    /// The storage fixture as the model would write it: the access and swap steps only,
    /// with no widgets, no system hazard rule, no pending fixes fact and no battery
    /// precondition on the inside steps. Forward steps keep the reversal names they give.
    static func modelOutput() throws -> ProcedureGraph {
        var graph = try storageGraph()
        let battery = FactID("battery_connector")
        graph.steps.removeAll { $0.phase == .reassembly }
        graph.plan = Array(1...10)
        graph.hazardRules = []
        graph.facts.removeAll { $0.kind == .pendingFixes }
        for index in graph.steps.indices {
            graph.steps[index].widgets = []
            if graph.steps[index].target != battery { graph.steps[index].pre[battery] = nil }
        }
        return graph
    }

    func testModelOutputFailsUntilStructureIsAdded() throws {
        let errors = GraphValidator.errors(in: try Self.modelOutput())
        XCTAssertTrue(errors.contains { $0.kind == .structure }, "\(errors)")
        XCTAssertEqual(GraphValidator.errors(in: try Self.modelOutput().addingStructure()), [])
    }

    /// Code rebuilds the fixture's structure: the same reassembly steps, groups, reversal
    /// links, hazard rule, pending fixes fact and preconditions.
    func testStructureRebuildsTheFixture() throws {
        let fixture = try storageGraph()
        let built = try Self.modelOutput().addingStructure()
        XCTAssertEqual(built.plan, fixture.plan)
        XCTAssertEqual(built.facts, fixture.facts)
        XCTAssertEqual(built.hazardRules, fixture.hazardRules)
        XCTAssertEqual(built.steps.map(\.id), fixture.steps.map(\.id))
        let forward = fixture.steps.filter { $0.phase != .reassembly }
        XCTAssertEqual(Array(built.steps.prefix(forward.count)), forward, "forward steps as the fixture has them")
        for (step, expected) in zip(built.steps, fixture.steps) where expected.phase == .reassembly {
            let name = step.id.rawValue
            XCTAssertEqual(step.type, expected.type, name)
            XCTAssertEqual(step.target, expected.target, name)
            XCTAssertEqual(step.eff, expected.eff, name)
            XCTAssertEqual(step.tool, expected.tool, name)
            XCTAssertEqual(step.reversal, expected.reversal, name)
            XCTAssertEqual(step.group, expected.group, name)
            XCTAssertEqual(step.phase, expected.phase, name)
            XCTAssertEqual(step.widgets, expected.widgets, name)
            XCTAssertEqual(step.motionSpec, expected.motionSpec, name)
            XCTAssertEqual(step.engagementCue?.region, expected.engagementCue?.region, name)
            XCTAssertEqual(step.expectedS, expected.expectedS, name)
            XCTAssertEqual(step.source, .system, name)
            XCTAssertFalse(step.text.isEmpty, name)
            // Preconditions: the type's starting values, the forward step's other
            // preconditions, and the safety rules (INC-34). The hand-written fixture
            // differs on two steps, and on one engagement cue (issue #122).
            switch name {
            case "refit_cover":
                var pre = expected.pre
                for screw in ["screw_1", "screw_2", "screw_3"] { pre[FactID(screw)] = [.absent] }
                XCTAssertEqual(step.pre, pre, name)
            case "refit_foot":
                XCTAssertEqual(step.pre, [FactID("foot_rear_left"): [.peeled]], name)
            default:
                XCTAssertEqual(step.pre, expected.pre, name)
            }
            if name == "plug_battery" {
                XCTAssertEqual(step.engagementCue?.objects, [.hand], "Table 5.4: plug connector is started by a hand")
            } else {
                XCTAssertEqual(step.engagementCue, expected.engagementCue, name)
            }
        }
    }

    func testAddingStructureIsIdempotent() throws {
        for graph in [try Self.modelOutput(), try storageGraph()] {
            let once = graph.addingStructure()
            XCTAssertEqual(once.addingStructure(), once)
            XCTAssertEqual(GraphValidator.errors(in: once), [])
        }
    }

    /// Reassembly undoes only what is still undone when the swap ends: the SSD taken out
    /// and put back is not taken out again, and confirm replacement has no reversal.
    func testOnlyEffectsStillInPlaceAreUndone() throws {
        let built = try Self.modelOutput().addingStructure()
        let reassembly = built.steps.filter { $0.phase == .reassembly }
        XCTAssertFalse(reassembly.contains { $0.target == FactID("ssd") || $0.target == FactID("replacement") })
        XCTAssertTrue(reassembly.allSatisfy { $0.type.isReversalType })
        let steps = Dictionary(uniqueKeysWithValues: built.steps.map { ($0.id, $0) })
        XCTAssertEqual(steps[StepID("remove_ssd")]?.reversal, StepID("insert_ssd"))
        XCTAssertEqual(steps[StepID("insert_ssd")]?.reversal, StepID("remove_ssd"))
        XCTAssertNil(steps[StepID("confirm_replacement")]?.reversal)
    }

    /// A forward step that names no reversal gets one named after it.
    func testReversalNamedAfterItsStepWhenTheModelGivesNone() throws {
        var graph = try Self.modelOutput()
        for index in graph.steps.indices { graph.steps[index].reversal = nil }
        let built = graph.addingStructure()
        let steps = Dictionary(uniqueKeysWithValues: built.steps.map { ($0.id, $0) })
        XCTAssertEqual(steps[StepID("remove_screw_1")]?.reversal, StepID("undo_remove_screw_1"))
        XCTAssertEqual(steps[StepID("undo_remove_screw_1")]?.type, .refitFastener)
        XCTAssertEqual(steps[StepID("undo_remove_screw_1")]?.reversal, StepID("remove_screw_1"))
        XCTAssertEqual(steps[StepID("remove_ssd")]?.reversal, StepID("insert_ssd"))
        XCTAssertEqual(built.hazardRules.first?.reassemblyException, StepID("undo_unplug_battery"))
        XCTAssertEqual(GraphValidator.errors(in: built), [])
    }

    /// The model cannot remove or weaken the safety structure (invariant 3): a weakened
    /// battery precondition is restored, a forged system rule is replaced, and the model's
    /// own hazard rule is kept.
    func testModelCannotWeakenTheSafetyStructure() throws {
        var graph = try Self.modelOutput()
        let battery = FactID("battery_connector")
        let removeSSD = try XCTUnwrap(graph.steps.firstIndex { $0.id == StepID("remove_ssd") })
        graph.steps[removeSSD].pre[battery] = [.plugged, .unplugged]
        let forged = HazardRule(
            id: HazardRuleID("battery_live"), when: [battery: [.plugged], FactID("power"): [.on]], part: battery,
            text: "Careful.", reassemblyException: nil, source: .system)
        let ownRule = HazardRule(
            id: HazardRuleID("fan_sharp"), when: [FactID("cover"): [.removed]], part: FactID("wifi_card"),
            text: "The fan blades are sharp.", reassemblyException: nil, source: .resource(ResourceID("manual_1")))
        graph.hazardRules = [forged, ownRule]
        let built = graph.addingStructure()
        let fixture = try storageGraph()
        XCTAssertEqual(built.steps.first { $0.id == StepID("remove_ssd") }?.pre[battery], [.unplugged])
        XCTAssertEqual(built.hazardRules, [ownRule] + fixture.hazardRules)
        XCTAssertEqual(GraphValidator.errors(in: built), [])
    }

    /// Code deletes only what it rebuilds: the reversal steps in reassembly and the system's
    /// battery rules. A step of another type that the model put in reassembly stays, so the
    /// validator reports it, and a hazard the model marked `system` stays, so its warning
    /// is shown (report 5.3.2: "The model may add further hazards").
    func testWhatCodeDoesNotRebuildIsKept() throws {
        var graph = try Self.modelOutput()
        var stray = graph.steps[0]
        stray.id = StepID("stray")
        stray.phase = .reassembly
        stray.group = 11
        graph.steps.append(stray)
        let fan = HazardRule(
            id: HazardRuleID("fan_sharp"), when: [FactID("cover"): [.removed]], part: FactID("wifi_card"),
            text: "The fan blades are sharp.", reassemblyException: nil, source: .system)
        graph.hazardRules = [fan]
        let built = graph.addingStructure()
        let position = try XCTUnwrap(built.steps.firstIndex { $0.id == StepID("stray") })
        XCTAssertTrue(built.hazardRules.contains(fan))
        let errors = GraphValidator.errors(in: built)
        XCTAssertTrue(
            errors.contains { $0.kind == .structure && $0.pointer == "/steps/\(position)/phase" }, "\(errors)")
        graph.steps.removeLast()
        XCTAssertEqual(GraphValidator.errors(in: graph.addingStructure()), [])
    }

    /// The names code gives never clash with the model's, and stay within C1's 64
    /// characters: hazard rules, the pending fixes fact, and reversal steps.
    func testNamesCodeGivesAreFreshAndShort() throws {
        var graph = try Self.modelOutput()
        let battery = FactID("battery_connector")
        let own = HazardRule(
            id: HazardRuleID("battery_live"), when: [battery: [.plugged]], part: battery,
            text: "Unplug the battery first.", reassemblyException: nil, source: .resource(ResourceID("manual_1")))
        graph.hazardRules = [own]
        var namesake = try XCTUnwrap(graph.facts.first { $0.id == FactID("wifi_card") })
        namesake.id = FactID("pending_fixes")
        graph.facts.append(namesake)
        let long = String(repeating: "a", count: 64)
        let position = try XCTUnwrap(graph.steps.firstIndex { $0.id == StepID("remove_screw_1") })
        graph.steps[position].id = StepID(long)
        graph.steps[position].reversal = nil
        let built = graph.addingStructure()
        XCTAssertEqual(GraphValidator.errors(in: built), [])
        XCTAssertTrue(built.hazardRules.contains(own))
        XCTAssertEqual(built.facts.filter { $0.kind == .pendingFixes }.count, 1)
        let undo = try XCTUnwrap(built.steps.first { $0.reversal == StepID(long) })
        XCTAssertEqual(built.steps[position].reversal, undo.id)
        XCTAssertEqual(built.addingStructure(), built)

        var covers = try Self.modelOutput()
        var door = try XCTUnwrap(covers.facts.first { $0.kind == .cover })
        door.id = FactID(String(repeating: "d", count: 60))
        covers.facts.append(door)
        let rules = covers.addingStructure().hazardRules
        XCTAssertEqual(Set(rules.map(\.id)).count, 2)
        for id in rules.map(\.id.rawValue) { XCTAssertTrue(isIdentifier(id), id) }
    }

    /// INC-34's two readings of a reversal step's preconditions. Under `copy`, the default, it
    /// takes the forward step's other preconditions. Under `mirror`, it also waits for the
    /// reversals of the later steps that needed its forward step's effect: the foot goes back
    /// once screw 3 is in, and the battery is plugged in once the SSD screw is back.
    func testReversalPreconditionsUnderEachReading() throws {
        func pre(_ graph: ProcedureGraph, _ id: String) -> Condition? {
            graph.steps.first { $0.id == StepID(id) }?.pre
        }
        let battery = FactID("battery_connector")
        let copy = try Self.modelOutput().addingStructure()
        XCTAssertEqual(try Self.modelOutput().addingStructure(reversalPreconditions: .copy), copy)
        XCTAssertEqual(pre(copy, "plug_battery"), [battery: [.unplugged]])
        XCTAssertEqual(pre(copy, "refit_foot"), [FactID("foot_rear_left"): [.peeled]])
        XCTAssertEqual(pre(copy, "refit_screw_1"), [FactID("screw_1"): [.absent]])

        let mirror = try Self.modelOutput().addingStructure(reversalPreconditions: .mirror)
        XCTAssertEqual(pre(mirror, "plug_battery"), [battery: [.unplugged], FactID("ssd_screw"): [.present]])
        XCTAssertEqual(
            pre(mirror, "refit_foot"), [FactID("foot_rear_left"): [.peeled], FactID("screw_3"): [.present]])
        XCTAssertEqual(pre(mirror, "refit_screw_1"), [FactID("screw_1"): [.absent], FactID("cover"): [.attached]])
        XCTAssertEqual(pre(mirror, "refit_cover"), pre(copy, "refit_cover"))
        XCTAssertEqual(pre(mirror, "power_on"), pre(copy, "power_on"))

        XCTAssertEqual(mirror.plan, copy.plan)
        XCTAssertEqual(mirror.steps.map(\.id), copy.steps.map(\.id))
        XCTAssertEqual(mirror.addingStructure(reversalPreconditions: .mirror), mirror)
        XCTAssertEqual(mirror.addingStructure(), copy)
        XCTAssertEqual(GraphValidator.errors(in: copy), [])
        XCTAssertEqual(GraphValidator.errors(in: mirror), [])

        // A later step that works either way up did not depend on the flip, so turning
        // the laptop back over need not wait for it.
        var either = try Self.modelOutput()
        let position = try XCTUnwrap(either.steps.firstIndex { $0.id == StepID("remove_ssd_screw") })
        either.steps[position].pre[FactID("orientation")] = [.lidUp, .undersideUp]
        XCTAssertEqual(
            pre(either.addingStructure(reversalPreconditions: .mirror), "flip_back"), pre(copy, "flip_back"))
    }

    /// A graph code has changed is no longer validated: only ``ValidatedGraph`` marks one.
    func testAddingStructureDropsTheValidatedMark() throws {
        let graph = try ValidatedGraph(storageGraph()).graph
        XCTAssertTrue(graph.validated)
        XCTAssertFalse(graph.addingStructure().validated)
    }

    /// Every cover fact gets its own battery rule: the hazard holds once any cover over the
    /// inside is off (report 5.2.4).
    func testOneBatteryRulePerCover() throws {
        var graph = try Self.modelOutput()
        var door = try XCTUnwrap(graph.facts.first { $0.kind == .cover })
        door.id = FactID("door")
        graph.facts.append(door)
        let rules = graph.addingStructure().hazardRules
        XCTAssertEqual(rules.map(\.id.rawValue), ["battery_live_cover", "battery_live_door"])
        XCTAssertEqual(rules.last?.when, [FactID("door"): [.removed], FactID("battery_connector"): [.plugged]])
    }
}
