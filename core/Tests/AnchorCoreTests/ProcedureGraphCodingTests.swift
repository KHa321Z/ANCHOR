import Foundation
import XCTest

@testable import AnchorCore

/// Reading and writing C1 documents: the contract fixtures, the contract's fields, and
/// the errors a reader must give (ADR-BOOT-03-contract-conventions).
final class ProcedureGraphCodingTests: XCTestCase {
    /// PLAN.md CORE-01, Done when: fixture graphs round-trip through JSON unchanged.
    func testFixtureGraphsRoundTripUnchanged() throws {
        let fixtures = try Repo.graphFixtures()
        XCTAssertFalse(fixtures.isEmpty, "no graph fixtures found")
        for url in fixtures {
            let original = try Data(contentsOf: url)
            let graph = try ProcedureGraph(jsonData: original)
            let written = try graph.jsonData()
            XCTAssertEqual(try JSON(data: written), try JSON(data: original), url.lastPathComponent)
            XCTAssertEqual(try ProcedureGraph(jsonData: written), graph, url.lastPathComponent)
            XCTAssertEqual(try graph.jsonData(), written, "writing is deterministic")
        }
    }

    func testFixtureIsReadIntoTypedValues() throws {
        let graph = try ProcedureGraph(jsonData: Data(contentsOf: Repo.url(Repo.storageFixture)))
        XCTAssertEqual(graph.task, .replaceStorage)
        XCTAssertEqual(graph.goal[FactID("replacement")], [.installed])
        let battery = graph.facts.first { $0.hazardRole == .batteryConnector }
        XCTAssertEqual(battery?.initial, .plugged)
        XCTAssertEqual(battery?.known, .assumed)
        let pry = graph.steps.first { $0.type == .pryCover }
        XCTAssertEqual(pry?.engagementCue?.region, .edge(.front))
        XCTAssertEqual(pry?.pre[FactID("cover")], [.attached, .released])
        XCTAssertEqual(pry?.motionSpec.first?.edge, .front)
        let confirm = graph.steps.first { $0.type == .confirmReplacement }
        XCTAssertNil(confirm?.reversal)
        XCTAssertNil(confirm?.tool)
        XCTAssertEqual(confirm?.source, .system)
        XCTAssertEqual(
            graph.steps.first { $0.id == StepID("remove_screw_1") }?.engagementCue?.region, .slot(FactID("screw_1")))
        XCTAssertEqual(graph.layout.first { $0.fact == FactID("screw_3") }?.relativeTo, FactID("foot_rear_left"))
        XCTAssertEqual(graph.facts.first?.source, .system)
        XCTAssertEqual(graph.fasteners.first?.source, .resource(ResourceID("manual_1")))
    }

    /// The fixture, read through the model, agrees with report Table 5.4: each step's
    /// widgets, change, precondition on its target, reversal and phase.
    func testFixtureStepsAgreeWithTable5_4() throws {
        let graph = try ProcedureGraph(jsonData: Data(contentsOf: Repo.url(Repo.storageFixture)))
        let facts = Dictionary(uniqueKeysWithValues: graph.facts.map { ($0.id, $0) })
        let steps = Dictionary(uniqueKeysWithValues: graph.steps.map { ($0.id, $0) })
        for step in graph.steps {
            let name = step.id.rawValue
            XCTAssertEqual(step.widgets, step.type.defaultWidgets, name)
            XCTAssertEqual(facts[step.target]?.kind, step.type.change.kind, name)
            XCTAssertEqual(step.eff[step.target], step.type.change.to, name)
            XCTAssertEqual(Set(step.pre[step.target] ?? []), Set(step.type.change.from), name)
            XCTAssertEqual(step.reversal.flatMap { steps[$0] }?.type, step.type.reversal, name)
            XCTAssertEqual(step.phase == .reassembly, step.type.isReversalType, name)
            if step.type.startedBy == .userTap {
                XCTAssertNil(step.engagementCue, name)
                XCTAssertNil(step.tool, name)
            }
        }
    }

    /// Every field of every C1 object, field for field: the Swift keys are the schema's
    /// properties; a required field cannot be left out and an optional one can; and null
    /// is read only where the schema allows it, and refused at the field everywhere else.
    func testFieldsMatchTheContract() throws {
        let fixture = try Repo.json(Repo.storageFixture)
        let graphSchema = try Repo.json("contracts/graph.schema.json")
        let vocabulary = try Repo.json("contracts/vocabulary.schema.json")
        let objects: [(schema: JSON?, keys: [String], instance: String)] = [
            (graphSchema, keys(ProcedureGraph.CodingKeys.self), ""),
            (graphSchema["/properties/built_by"], keys(BuiltBy.CodingKeys.self), "/built_by"),
            (graphSchema["/$defs/resource"], keys(RepairResource.CodingKeys.self), "/sources/0"),
            (graphSchema["/$defs/fact"], keys(Fact.CodingKeys.self), "/facts/7"),
            (graphSchema["/$defs/fastener_group"], keys(FastenerGroup.CodingKeys.self), "/fasteners/0"),
            (graphSchema["/$defs/step"], keys(Step.CodingKeys.self), "/steps/3"),
            (graphSchema["/$defs/engagement_cue"], keys(EngagementCue.CodingKeys.self), "/steps/3/engagement_cue"),
            (vocabulary["/$defs/motion"], keys(Motion.CodingKeys.self), "/steps/10/motion_spec/0"),
            (graphSchema["/$defs/hazard_rule"], keys(HazardRule.CodingKeys.self), "/hazard_rules/0"),
            (graphSchema["/$defs/layout_entry"], keys(LayoutEntry.CodingKeys.self), "/layout/0"),
        ]
        for object in objects {
            let properties = object.schema?["/properties"]?.keys ?? []
            let required = Set(object.schema?["/required"]?.strings ?? [])
            XCTAssertEqual(Set(object.keys), properties, "fields of \(object.instance)")
            for field in properties.sorted() {
                let place = "\(object.instance)/\(field)"
                let left = try decodeGraph(fixture.patched(place, nil))
                if required.contains(field) {
                    XCTAssertEqual(failure(left)?.kind, .missingField, place)
                    XCTAssertEqual(failure(left)?.pointer, object.instance, place)
                } else {
                    XCTAssertNil(failure(left), place)
                }
                let null = try decodeGraph(fixture.patched(place, .null))
                if allowsNull(object.schema?["/properties/\(field)"]) {
                    XCTAssertNil(failure(null), "\(place) = null")
                } else {
                    XCTAssertEqual(failure(null)?.kind, .wrongType, "\(place) = null")
                    XCTAssertEqual(failure(null)?.pointer, place, "\(place) = null")
                }
            }
        }
    }

    /// A term outside its closed list is refused where it stands (AGENTS.md invariant 2),
    /// and so is a starting value its fact kind does not allow (report Table 5.3).
    func testTermsOutsideTheClosedListsAreRefused() throws {
        let fixture = try Repo.json(Repo.storageFixture)
        // Copied by hand from contracts/fixtures/graph/invalid.yaml, each with the rule it
        // mirrors there. The rule must still be there with the same patch and place.
        let mirrored: [(rule: String, place: String, value: JSON, fails: String)] = [
            (
                "Fact kinds come from the closed list (Table 5.3, invariant 2)",
                "/facts/8/kind", .string("screw"), "/facts/8/kind"
            ),
            (
                "A fact's starting value is one its kind allows (Table 5.3)",
                "/facts/3/initial", .string("plugged"), "/facts/3/initial"
            ),
            (
                "A starting value is observed or assumed, never inferred (Table 4.10)",
                "/facts/0/known", .string("inferred"), "/facts/0/known"
            ),
            (
                "Action types come from the closed list (Table 5.4, invariant 2)",
                "/steps/3/type", .string("unscrew"), "/steps/3/type"
            ),
            (
                "A target region is a slot, a part or a named edge (report 5.3.3)",
                "/steps/6/engagement_cue/region", .string("seam:front"), "/steps/6/engagement_cue/region"
            ),
            (
                "Condition values come from the closed list of fact values",
                "/goal/ssd", .array([.string("working")]), "/goal/ssd/0"
            ),
            (
                "Graph confidence is normal or lower (FR-03)",
                "/confidence", .string("high"), "/confidence"
            ),
        ]
        // Only here: more terms outside the same closed lists.
        let others: [(place: String, value: JSON, fails: String)] = [
            ("/facts/3/initial", .string("covered"), "/facts/3/initial"),
            ("/facts/7/hazard_role", .string("battery"), "/facts/7/hazard_role"),
            ("/steps/3/eff/screw_1", .string("unscrewed"), "/steps/3/eff/screw_1"),
            ("/steps/3/phase", .string("teardown"), "/steps/3/phase"),
            ("/steps/3/widgets/0", .string("W7"), "/steps/3/widgets/0"),
            ("/steps/3/engagement_cue/objects/0", .string("finger"), "/steps/3/engagement_cue/objects/0"),
            ("/steps/6/engagement_cue/region", .string("edge:middle"), "/steps/6/engagement_cue/region"),
            ("/steps/6/engagement_cue/region", .string("slot"), "/steps/6/engagement_cue/region"),
            ("/steps/3/motion_spec/0/kind", .string("twist"), "/steps/3/motion_spec/0/kind"),
            ("/steps/3/motion_spec/0/direction", .string("up"), "/steps/3/motion_spec/0/direction"),
            ("/hazard_rules/0/when/cover", .array([.string("open")]), "/hazard_rules/0/when/cover/0"),
            ("/task", .string("replace_screen"), "/task"),
            ("/built_by/method", .string("human"), "/built_by/method"),
            ("/sources/0/type", .string("forum"), "/sources/0/type"),
            ("/fasteners/0/head", .string("flat"), "/fasteners/0/head"),
            ("/layout/0/face", .string("top"), "/layout/0/face"),
        ]
        for item in mirrored {
            try assertMirrors(item.rule, place: item.place, value: item.value, expect: item.fails)
        }
        for item in mirrored.map({ ($0.place, $0.value, $0.fails) }) + others {
            let error = failure(try decodeGraph(fixture.patched(item.0, item.1)))
            XCTAssertEqual(error?.kind, .vocabulary, "\(item.0) = \(item.1)")
            XCTAssertEqual(error?.pointer, item.2, "\(item.0) = \(item.1)")
        }
    }

    /// A reader takes any 0.1 patch and refuses another MAJOR.MINOR, naming both
    /// (ADR-BOOT-03-contract-conventions).
    func testOnlyTheReadableSchemaVersionIsRead() throws {
        let fixture = try Repo.json(Repo.storageFixture)
        for version in ["0.1.0", "0.1.7", "0.1.12"] {
            let result = try decodeGraph(fixture.patched("/schema_version", .string(version)))
            XCTAssertEqual(success(result)?.schemaVersion.rawValue, version)
        }
        for version in ["0.2.0", "1.1.0", "0.10.0", "0.1", "0.1.", "0.1.x", "v0.1.0"] {
            let error = failure(try decodeGraph(fixture.patched("/schema_version", .string(version))))
            XCTAssertEqual(error?.kind, .unsupportedVersion, version)
            XCTAssertEqual(error?.pointer, "/schema_version", version)
            XCTAssertTrue(error?.detail.contains(version) ?? false, version)
            XCTAssertTrue(error?.detail.contains(GraphSchemaVersion.readable) ?? false, version)
        }
    }

    /// A reader skips a field it does not know (ADR-BOOT-03-contract-conventions); the
    /// validator is what catches a misspelt one.
    func testUnknownFieldsAreSkipped() throws {
        // The misspelt field is copied by hand from invalid.yaml, which the validator fails.
        try assertMirrors(
            "Objects are closed, so a misspelt field is caught",
            place: "/steps/3/tools", value: .string("precision_screwdriver"), expect: "/steps/3")
        let fixture = try Repo.json(Repo.storageFixture)
        let plain = try ProcedureGraph(jsonData: fixture.data())
        let extended =
            fixture
            .patched("/steps/3/tools", .string("precision_screwdriver"))
            .patched("/future_field", .bool(true))
        XCTAssertEqual(success(try decodeGraph(extended)), plain)
    }

    func testMalformedInputIsReported() throws {
        let fixture = try Repo.json(Repo.storageFixture)
        do throws(GraphDecodingError) {
            _ = try ProcedureGraph(jsonData: Data("{\"schema_version\": ".utf8))
            XCTFail("truncated JSON was read")
        } catch {
            XCTAssertEqual(error.kind, .notJSON)
            XCTAssertEqual(error.pointer, "")
        }
        // Foundation names no place for a number that does not fit an integer field.
        let fraction = failure(try decodeGraph(fixture.patched("/steps/3/group", .number(1.5))))
        XCTAssertEqual(fraction?.kind, .wrongType)
        let cases: [(place: String, value: JSON, fails: String)] = [
            ("/steps/3/group", .string("one"), "/steps/3/group"),
            ("/steps/3/expected_s", .null, "/steps/3/expected_s"),
            ("/steps/3/text", .null, "/steps/3/text"),
            ("/facts", .object([:]), "/facts"),
        ]
        for item in cases {
            let error = failure(try decodeGraph(fixture.patched(item.place, item.value)))
            XCTAssertEqual(error?.kind, .wrongType, "\(item.place) = \(item.value)")
            XCTAssertEqual(error?.pointer, item.fails, "\(item.place) = \(item.value)")
        }
    }

    func testErrorPointersAreEscaped() {
        let path: [CodingKey] = [JSONKey("goal"), JSONKey("a/b~c"), JSONKey(intValue: 0)]
        XCTAssertEqual(GraphDecodingError.pointer(path), "/goal/a~1b~0c/0")
    }

    private func keys<K: CodingKey & CaseIterable>(_: K.Type) -> [String] { K.allCases.map(\.stringValue) }

    /// Whether a property's schema allows null: it says `"type": "null"` somewhere.
    private func allowsNull(_ schema: JSON?) -> Bool {
        switch schema {
        case .object(let members):
            members["type"] == .string("null") || members.values.contains { allowsNull($0) }
        case .array(let items): items.contains { allowsNull($0) }
        default: false
        }
    }

    private func failure(_ result: Result<ProcedureGraph, GraphDecodingError>) -> GraphDecodingError? {
        if case .failure(let error) = result { error } else { nil }
    }

    private func success(_ result: Result<ProcedureGraph, GraphDecodingError>) -> ProcedureGraph? {
        if case .success(let graph) = result { graph } else { nil }
    }

    /// Checks that a case copied from `invalid.yaml` still matches the rule it mirrors
    /// there: one patch at the same place, with the same value, failing at the same place.
    private func assertMirrors(
        _ rule: String, place: String, value: JSON, expect: String,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let matches = try Repo.invalidGraphCases().filter { $0.rule == rule }
        XCTAssertEqual(matches.count, 1, "rule in invalid.yaml: \(rule)", file: file, line: line)
        guard let mirrored = matches.first else { return }
        let spelt: String? =
            switch value {
            case .string(let text): text
            case .array: "[" + value.strings.joined(separator: ", ") + "]"
            default: nil
            }
        XCTAssertEqual(mirrored.paths, [place], rule, file: file, line: line)
        XCTAssertEqual(mirrored.value, spelt, rule, file: file, line: line)
        XCTAssertEqual(mirrored.expect, expect, rule, file: file, line: line)
    }
}
