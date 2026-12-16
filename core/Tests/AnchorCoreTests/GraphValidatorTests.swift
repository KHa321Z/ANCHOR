import Foundation
import XCTest

@testable import AnchorCore

/// The validator, report Algorithm 1 (5.3.4), with the C1 rules decoding leaves to it and
/// the safety structure of invariant 3. `PLAN.md` CORE-02, Done when: the valid fixture
/// passes; one broken fixture per error kind fails with that error.
///
/// Steps of the storage fixture by index: 0 power_off, 1 flip_device, 2 peel_foot,
/// 3 to 5 remove_screw_1 to 3, 6 pry_cover, 7 unplug_battery, 8 remove_ssd_screw,
/// 9 remove_ssd, 10 insert_ssd, 11 confirm_replacement, 12 refit_ssd_screw,
/// 13 plug_battery, 14 refit_cover, 15 to 17 refit_screw_1 to 3, 18 refit_foot,
/// 19 flip_back, 20 power_on. Facts: 0 power, 1 orientation, 2 foot_rear_left,
/// 3 to 5 screw_1 to 3, 6 cover, 7 battery_connector, 8 wifi_card, 9 ssd_screw, 10 ssd,
/// 11 replacement, 12 pending_fixes.
final class GraphValidatorTests: XCTestCase {
    func testValidFixturesPass() throws {
        let fixtures = try Repo.graphFixtures()
        XCTAssertFalse(fixtures.isEmpty, "no graph fixtures found")
        for url in fixtures {
            let errors = GraphValidator.errors(inJSON: try Data(contentsOf: url))
            XCTAssertEqual(errors, [], url.lastPathComponent)
        }
    }

    /// One broken fixture per error kind: each fails with errors of its kind only, at the
    /// places named.
    func testOneBrokenFixturePerErrorKind() throws {
        let fixture = try storageFixture()
        XCTAssertEqual(Set(Self.brokenFixtures.map(\.kind)), Set(GraphValidationError.Kind.allCases))
        for broken in Self.brokenFixtures {
            let errors = try validationErrors(fixture.applying(broken.patch))
            let name = "\(broken.kind.rawValue): \(broken.rule)"
            XCTAssertFalse(errors.isEmpty, "\(name) passed")
            XCTAssertEqual(Set(errors.map(\.kind)), [broken.kind], "\(name): \(errors)")
            XCTAssertEqual(Set(errors.map(\.pointer)), broken.places, "\(name): \(errors)")
        }
    }

    /// Every case of the contract's `invalid.yaml` fails, at the place it names and nowhere
    /// else, as `contracts/validate.py` checks them: a decoding error, a C1 rule the
    /// validator checks, or one of validate.py's three `#check` rules.
    func testContractInvalidCasesFailAtTheirPlace() throws {
        let fixture = try storageFixture()
        let cases = try Repo.invalidGraphCases()
        XCTAssertGreaterThanOrEqual(cases.count, 27, "invalid.yaml lost cases")
        for invalid in cases {
            let errors = try validationErrors(fixture.applying(invalid.operations()))
            XCTAssertFalse(errors.isEmpty, "\(invalid.rule): passed; must fail at \(invalid.expect)")
            if invalid.expect.hasPrefix("#") {
                let check = String(invalid.expect.dropFirst())
                guard let expected = Self.contractChecks[check] else {
                    XCTFail("\(invalid.rule): no mapping for validate.py check \(check)")
                    continue
                }
                XCTAssertEqual(Set(errors.map { [$0.kind.rawValue, $0.pointer] }), [expected], invalid.rule)
            } else {
                XCTAssertTrue(errors.contains { isPlace($0.pointer, inside: invalid.expect) }, invalid.rule)
                let stray = errors.filter { !isPlace($0.pointer, inside: invalid.expect) }
                XCTAssertEqual(stray, [], "\(invalid.rule): failed elsewhere too")
            }
        }
    }

    /// validate.py's `#check` rules, and the error the Swift validator gives for each.
    static let contractChecks: [String: [String]] = [
        "one_battery_connector": ["safety", "/facts"],
        "battery_hazard_rule_on_marked_fact": ["safety", "/hazard_rules"],
        "inside_steps_need_battery_unplugged": ["safety", "/steps/9/pre"],
    ]

    func testEveryErrorOfAlgorithm1IsReturnedAtOnce() throws {
        let broken = try storageFixture().applying([
            .add("/steps/6/pre/screw_9", ["absent"]),
            .add("/steps/1/pre/cover", ["removed"]),
            .replace("/goal/wifi_card", ["out"]),
        ])
        let errors = try validationErrors(broken)
        XCTAssertEqual(errors.map(\.kind), [.reference, .order, .goal])
        XCTAssertEqual(errors.map(\.pointer), ["/steps/6/pre/screw_9", "/steps/1/pre/cover", "/goal/wifi_card"])
        XCTAssertEqual(try validationErrors(broken), errors, "the same graph gives the same errors in the same order")
    }

    /// Algorithm 1's own wording: which step cannot start, which pair cannot be done in any
    /// order, and that the plan does not finish the task.
    func testAlgorithm1MessagesNameTheSteps() throws {
        let fixture = try storageFixture()
        let order = try validationErrors(fixture.applying([.add("/steps/1/pre/cover", ["removed"])]))
        XCTAssertTrue(order.first?.message.contains("flip_device cannot start") == true, "\(order)")
        let interference = try validationErrors(fixture.applying([.add("/steps/3/pre/screw_2", ["present"])]))
        let pair = "remove_screw_2 and remove_screw_1 cannot be done in any order"
        XCTAssertTrue(interference.first?.message.contains(pair) == true, "\(interference)")
        let goal = try validationErrors(fixture.applying([.replace("/goal/wifi_card", ["out"])]))
        XCTAssertTrue(goal.first?.message.contains("the plan does not finish the task") == true, "\(goal)")
    }

    /// Decoding errors come back as validation errors at their place: vocabulary as
    /// vocabulary, every other one as a C1 (schema) error.
    func testDecodingErrorsAreReported() throws {
        XCTAssertEqual(GraphValidator.errors(inJSON: Data("{".utf8)).map(\.kind), [.schema])
        let fixture = try storageFixture()
        let version = try validationErrors(fixture.applying([.replace("/schema_version", "0.2.0")]))
        XCTAssertEqual(version.map(\.kind), [.schema])
        XCTAssertEqual(version.map(\.pointer), ["/schema_version"])
        let missing = try validationErrors(fixture.applying([.remove("/steps/3/pre")]))
        XCTAssertEqual(missing.map(\.pointer), ["/steps/3"])
        let vocabulary = try validationErrors(fixture.applying([.replace("/steps/3/type", "unscrew")]))
        XCTAssertEqual(vocabulary.map(\.kind), [.vocabulary])
    }

    /// C1's objects are closed at every depth, so a misspelt field is caught even where
    /// decoding skips it; an unknown field and another C1 error are both returned.
    func testUnknownFieldsAreFoundAtEveryDepth() throws {
        let errors = try validationErrors(
            storageFixture().applying([
                .add("/steps/3/motion_spec/0/speed", "slow"),
                .add("/steps/6/engagement_cue/size", 3),
                .add("/built_by/temperature", 0),
                .replace("/layout/0/x", 1.2),
            ]))
        XCTAssertEqual(errors.map(\.kind), [.schema, .schema, .schema, .schema])
        XCTAssertEqual(
            Set(errors.map(\.pointer)),
            ["/steps/3/motion_spec/0", "/steps/6/engagement_cue", "/built_by", "/layout/0/x"])
    }

    /// Only the validator's own run makes a graph validated (invariant 4): `validated: true`
    /// in the document proves nothing, and `false` does not stop a graph that passes.
    func testOnlyAPassingGraphBecomesValidated() throws {
        let fixture = try storageFixture()
        let forged = try fixture.applying([.add("/steps/1/pre/cover", ["removed"])])
        XCTAssertThrowsError(try ValidatedGraph(jsonData: forged.data())) { error in
            XCTAssertEqual((error as? GraphValidationFailure)?.errors.map(\.kind), [.order])
        }
        let unmarked = try fixture.applying([.replace("/validated", false)])
        let validated = try ValidatedGraph(jsonData: unmarked.data())
        XCTAssertTrue(validated.graph.validated)
        XCTAssertEqual(try ValidatedGraph(storageGraph()).graph, try storageGraph())
    }

    /// A graph that breaks C1 is not simulated, as validate.py runs its checks only on a
    /// document that meets the schema: the battery connector started unplugged would
    /// otherwise also make `unplug_battery` unable to start.
    func testPlanIsCheckedOnlyOnAGraphThatMeetsC1() throws {
        let errors = try validationErrors(storageFixture().applying([.replace("/facts/7/initial", "unplugged")]))
        XCTAssertEqual(errors.map(\.kind), [.safety])
        XCTAssertEqual(errors.map(\.pointer), ["/facts/7/initial"])
    }

    func testDuplicateIdentifiersAreReferenceErrors() throws {
        let errors = try validationErrors(storageFixture().applying([.replace("/steps/4/id", "remove_screw_1")]))
        XCTAssertTrue(errors.contains { $0.kind == .reference && $0.pointer == "/steps/4/id" }, "\(errors)")
    }

    /// The reassembly is the reversal steps in reverse order (report 5.2.3, 5.3.2).
    func testReassemblyOutOfReverseOrderIsAStructureError() throws {
        // Refit the screws (group 14) before the SSD screw (group 11): the screws came out first.
        let errors = try validationErrors(
            storageFixture().applying([
                .replace("/steps/15/group", 11), .replace("/steps/16/group", 11), .replace("/steps/17/group", 11),
                .replace("/plan", [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 15, 16, 17]),
            ]))
        XCTAssertTrue(errors.contains { $0.kind == .structure }, "\(errors)")
    }

    /// The broken fixtures, one or more per kind: a rule, the patch on the storage fixture,
    /// and the places where the errors must be.
    static let brokenFixtures:
        [(kind: GraphValidationError.Kind, rule: String, patch: [PatchOp], places: Set<String>)] = [
            (
                .schema, "a step's expected duration is above 0 (C1)",
                [.replace("/steps/3/expected_s", 0)], ["/steps/3/expected_s"]
            ),
            (
                .schema, "C1 objects are closed (misspelt field)",
                [.add("/steps/3/tools", "precision_screwdriver")], ["/steps/3"]
            ),
            (
                .vocabulary, "a precondition's value is one its fact's kind allows (Table 5.3)",
                [.replace("/steps/9/pre/ssd_screw", ["plugged"])], ["/steps/9/pre/ssd_screw/0"]
            ),
            (
                .vocabulary, "action types come from the closed list (decoding)",
                [.replace("/steps/3/type", "unscrew")], ["/steps/3/type"]
            ),
            (
                .missingDetail, "a step started by a tool names it: peel foot, pick tool (Table 5.4)",
                [.replace("/steps/2/tool", .null)], ["/steps/2/tool"]
            ),
            (
                .missingDetail, "a remove fastener step ends with the fastener absent (Table 5.4)",
                [
                    .replace("/steps/3/eff/screw_1", "loosened"),
                    .replace("/steps/6/pre/screw_1", ["absent", "loosened"]),
                    .replace("/steps/15/pre/screw_1", ["absent", "loosened"]),
                ],
                ["/steps/3/eff/screw_1", "/steps/15/pre/screw_1"]
            ),
            (
                .missingDetail, "a fastener group names its bit, Algorithm 1's own example (Table 5.5)",
                [.replace("/fasteners/0/bit", "")], ["/fasteners/0/bit"]
            ),
            (
                .reference, "a fact named in a precondition is in the graph",
                [.add("/steps/6/pre/screw_9", ["absent"])], ["/steps/6/pre/screw_9"]
            ),
            (
                .order, "every step can start when its group comes",
                [.add("/steps/1/pre/cover", ["removed"])], ["/steps/1/pre/cover"]
            ),
            (
                .interference, "a step's effect does not break another's precondition in its group",
                [.add("/steps/3/pre/screw_2", ["present"])], ["/steps/4/eff/screw_2"]
            ),
            (
                .conflict, "two steps of one group do not set a fact to different values", clipConflict,
                ["/steps/10/eff/ssd"]
            ),
            (
                .goal, "the goal holds at the end of the plan", [.replace("/goal/wifi_card", ["out"])],
                ["/goal/wifi_card"]
            ),
            (
                .safety, "refitting the cover needs pending fixes: none (report 5.2.3, 5.3.2)",
                [.remove("/steps/14/pre/pending_fixes")], ["/steps/14/pre"]
            ),
            (
                .structure, "a step shows its action type's default widgets (Table 5.4)",
                [.replace("/steps/3/widgets", ["W1"])], ["/steps/3/widgets"]
            ),
            (
                .structure, "a reassembly step is of a reversal type (Table 5.4, report 5.2.3)",
                [.replace("/steps/11/phase", "reassembly")], ["/steps/11/phase"]
            ),
        ]

    /// Releasing the SSD's clip raises the SSD (Table 5.4), while removing it in the same
    /// group takes it out: one group, two values for `ssd`. Inserted before `remove_ssd`,
    /// so the conflict is reported at `remove_ssd`, now `/steps/10`.
    static let clipConflict: [PatchOp] = [
        .add(
            "/facts/-",
            [
                "id": "ssd_clip", "kind": "clip", "name": "SSD clip", "initial": "engaged", "known": "assumed",
                "inside": true, "source": "vlm",
            ]),
        .add(
            "/steps/9",
            step(
                "release_ssd_clip", "release_clip", target: "ssd_clip",
                pre: ["ssd_clip": ["engaged"], "battery_connector": ["unplugged"]],
                eff: ["ssd_clip": "released", "ssd": "raised"], reversal: "engage_ssd_clip", group: 8, phase: "swap")),
        .add(
            "/steps/-",
            step(
                "engage_ssd_clip", "engage_clip", target: "ssd_clip",
                pre: ["ssd_clip": ["released"], "battery_connector": ["unplugged"]],
                eff: ["ssd_clip": "engaged"], reversal: "release_ssd_clip", group: 11, phase: "reassembly")),
    ]

    /// A hand-started step on a part, with the fields every step needs.
    static func step(
        _ id: String, _ type: String, target: String, pre: JSON, eff: JSON, reversal: String, group: Int,
        phase: String
    ) -> JSON {
        [
            "id": .string(id), "text": "Do it.", "type": .string(type), "target": .string(target), "pre": pre,
            "eff": eff, "tool": .null, "motion": "", "motion_spec": [], "hazard": .null, "completion_cue": "",
            "engagement_cue": ["objects": ["hand"], "region": .string("part:\(target)")],
            "reversal": .string(reversal), "expected_s": 45, "group": .number(Double(group)),
            "phase": .string(phase), "widgets": ["W1", "W2"], "source": "vlm",
        ]
    }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral
{
    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int) { self = .number(Double(value)) }
    init(floatLiteral value: Double) { self = .number(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(arrayLiteral elements: JSON...) { self = .array(elements) }
    init(dictionaryLiteral elements: (String, JSON)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { $1 }))
    }
}
