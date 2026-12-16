import Foundation
import XCTest

@testable import AnchorCore

/// Each safety and structure rule of the validator (report 5.2.3, 5.2.4, 5.3.2, Table 5.4,
/// invariants 3 and 16), broken on its own in the storage fixture. Every row lists all the
/// errors the patch must give, by kind, place and a part of the message, so deleting or
/// inverting any one rule fails its row, even where two rules report at the same place.
/// Step and fact indices are listed in `GraphValidatorTests`.
final class SafetyStructureRuleTests: XCTestCase {
    struct Expected: Hashable, CustomStringConvertible {
        let kind: GraphValidationError.Kind
        let pointer: String
        let says: String
        var description: String { "\(kind.rawValue) at \"\(pointer)\" saying \"\(says)\"" }
    }

    static func expect(_ kind: GraphValidationError.Kind, _ pointer: String, _ says: String) -> Expected {
        Expected(kind: kind, pointer: pointer, says: says)
    }

    static let rules: [(rule: String, patch: [PatchOp], errors: [Expected])] = [
        (
            "the battery rule's reassembly exception is the step that plugs the battery back in (5.2.4)",
            [.replace("/hazard_rules/0/reassembly_exception", "refit_cover")],
            [expect(.safety, "/hazard_rules/0/reassembly_exception", "plugs the battery back in: plug_battery")]
        ),
        (
            "the battery rule has a reassembly exception (5.2.4)",
            [.replace("/hazard_rules/0/reassembly_exception", .null)],
            [expect(.safety, "/hazard_rules/0/reassembly_exception", "plugs the battery back in: plug_battery")]
        ),
        (
            "the system's battery rule is there (5.3.2)",
            [.remove("/hazard_rules/0")],
            [expect(.safety, "/hazard_rules", "is missing")]
        ),
        (
            "the battery rule shows the system's warning (5.3.2, W5)",
            [.replace("/hazard_rules/0/text", "Mind the fan.")],
            [expect(.safety, "/hazard_rules/0/text", "The battery is live")]
        ),
        (
            "pending fixes starts none (5.2.1)",
            [.replace("/facts/12/initial", "outstanding")],
            [
                expect(.safety, "/facts/12/initial", "pending fixes starts none"),
                expect(.order, "/steps/14/pre/pending_fixes", "refit_cover cannot start"),
            ]
        ),
        (
            "a graph has exactly one pending fixes fact: not two (5.3.2)",
            [
                .add(
                    "/facts/-",
                    [
                        "id": "more_fixes", "kind": "pending_fixes", "name": "more fixes", "initial": "none",
                        "known": "observed", "source": "system",
                    ])
            ],
            [expect(.safety, "/facts", "one pending fixes fact; found 2")]
        ),
        (
            "a graph has exactly one pending fixes fact: not none (5.3.2)",
            [.remove("/facts/12"), .remove("/steps/14/pre/pending_fixes")],
            [expect(.safety, "/facts", "one pending fixes fact; found 0")]
        ),
        (
            "the battery connector starts assumed (5.2.1, invariant 16)",
            [.replace("/facts/7/known", "observed")],
            [expect(.safety, "/facts/7/known", "starts assumed")]
        ),
        (
            "the battery connector is inside the device (5.3.2)",
            [.replace("/facts/7/inside", false)],
            [expect(.safety, "/facts/7/inside", "the battery connector is inside")]
        ),
        (
            "a step's reversal acts on the same target (Table 5.4)",
            [.replace("/steps/3/reversal", "refit_screw_2")],
            [expect(.structure, "/steps/3/reversal", "is undone by a refit_fastener step on it")]
        ),
        (
            "a step's reversal is of its type's reversal type (Table 5.4)",
            [.replace("/steps/3/reversal", "refit_foot")],
            [expect(.structure, "/steps/3/reversal", "is undone by a refit_fastener step on it")]
        ),
        (
            "a reassembly step undoes an access or swap step, not a reassembly step (5.2.3)",
            [.replace("/steps/15/reversal", "refit_screw_1")],
            [
                expect(
                    .structure, "/steps/15/reversal", "undoes an access or swap step; refit_screw_1 is in reassembly"),
                expect(.structure, "/steps/15/reversal", "is undone by a remove_fastener step on it"),
            ]
        ),
        (
            "a step still in effect when the swap ends is undone in reassembly (5.2.3)",
            [.replace("/steps/12/phase", "swap"), .replace("/steps/12/group", 99)],
            [
                expect(.structure, "/steps/8/reversal", "still in effect when the swap ends"),
                expect(.structure, "/steps/12/phase", "is a reversal step, so it is in reassembly"),
                expect(.reference, "/steps/12/group", "99"),
                expect(.reference, "/plan/10", "11"),
                expect(.goal, "/goal/ssd_screw", "does not finish the task"),
            ]
        ),
        (
            "a reversal step is in reassembly (Table 5.4, 5.2.3)",
            [.replace("/steps/12/phase", "swap")],
            [expect(.structure, "/steps/12/phase", "is a reversal step, so it is in reassembly")]
        ),
        (
            "the steps of a group share a phase (5.2.3)",
            [.replace("/steps/4/phase", "swap")],
            [expect(.structure, "/steps/4/phase", "the steps of group 4 share a phase")]
        ),
        (
            "the plan runs access, swap, reassembly (5.2.3)",
            [.replace("/plan", [1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 10, 12, 13, 14, 15, 16, 17])],
            [expect(.structure, "/plan/10", "group 10 is swap, after reassembly")]
        ),
    ]

    func testEachRuleFailsOnItsOwn() throws {
        let fixture = try storageFixture()
        for (rule, patch, expected) in Self.rules {
            let errors = try validationErrors(fixture.applying(patch))
            for want in expected {
                XCTAssertTrue(
                    errors.contains {
                        $0.kind == want.kind && $0.pointer == want.pointer && $0.message.contains(want.says)
                    },
                    "\(rule): no \(want); got \(errors)")
            }
            let places = Set(expected.map { "\($0.kind.rawValue) \($0.pointer)" })
            let stray = errors.filter { !places.contains("\($0.kind.rawValue) \($0.pointer)") }
            XCTAssertEqual(stray, [], "\(rule): errors no rule of this row gives")
        }
    }
}
