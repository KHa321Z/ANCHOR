import XCTest

@testable import AnchorCore

/// The closed lists, against report Tables 5.3 and 5.4 as printed, and against the
/// contract files they must match (`contracts/vocabulary.schema.json`, C1).
final class GraphVocabularyTests: XCTestCase {
    /// Report Table 5.3: each fact kind and its values, in the table's order.
    func testFactKindsAndValuesAreTable5_3() {
        let table: [(kind: String, values: [String])] = [
            ("power", ["on", "off"]),
            ("cable", ["plugged", "unplugged"]),
            ("orientation", ["lid_up", "underside_up"]),
            ("foot", ["attached", "peeled"]),
            ("fastener", ["present", "absent", "loosened"]),
            ("cover", ["attached", "released", "removed"]),
            ("connector", ["plugged", "unplugged"]),
            ("clip", ["engaged", "released"]),
            ("component", ["seated", "raised", "out"]),
            ("pending_fixes", ["none", "outstanding"]),
            ("replacement", ["pending", "installed"]),
        ]
        XCTAssertEqual(FactKind.allCases.map(\.rawValue), table.map(\.kind))
        for row in table {
            let kind = FactKind(rawValue: row.kind)
            XCTAssertEqual(kind?.values.map(\.rawValue), row.values, row.kind)
            for value in FactValue.allCases {
                XCTAssertEqual(kind?.allows(value), row.values.contains(value.rawValue), "\(row.kind) \(value)")
            }
        }
        XCTAssertEqual(Set(table.flatMap(\.values)), Set(FactValue.allCases.map(\.rawValue)))
    }

    /// Report Table 5.4, row by row: change, started by, widgets, reversal.
    func testActionTypesAreTable5_4() {
        typealias Row = (
            type: String, kind: FactKind, from: [FactValue], to: FactValue, startedBy: Starter,
            widgets: [WidgetClass], reversal: String?
        )
        let accessAndSwap: [Row] = [
            ("power_off", .power, [.on], .off, .userTap, [.w4], "power_on"),
            ("unplug_cable", .cable, [.plugged], .unplugged, .hand, [.w1, .w2], "plug_cable"),
            ("flip_device", .orientation, [.lidUp], .undersideUp, .hand, [.w2], "flip_back"),
            ("peel_foot", .foot, [.attached], .peeled, .tool(.pickTool), [.w1, .w3], "refit_foot"),
            (
                "remove_fastener", .fastener, [.present], .absent, .tool(.screwdriver),
                [.w1, .w2, .w3, .w4], "refit_fastener"
            ),
            (
                "loosen_captive_fastener", .fastener, [.present], .loosened, .tool(.screwdriver),
                [.w1, .w2, .w3], "tighten_fastener"
            ),
            ("pry_cover", .cover, [.attached, .released], .removed, .tool(.pryTool), [.w1, .w2, .w3], "refit_cover"),
            (
                "unplug_connector", .connector, [.plugged], .unplugged, .handOrTool(.spudger), [.w1, .w2],
                "plug_connector"
            ),
            ("release_clip", .clip, [.engaged], .released, .hand, [.w1, .w2], "engage_clip"),
            ("remove_component", .component, [.seated, .raised], .out, .hand, [.w1, .w2], "insert_component"),
            ("insert_component", .component, [.out], .seated, .hand, [.w1, .w2], "remove_component"),
            ("confirm_replacement", .replacement, [.pending], .installed, .userTap, [.w4], nil),
        ]
        let reversalTypes: [Row] = [
            ("power_on", .power, [.off], .on, .userTap, [.w4], "power_off"),
            ("plug_cable", .cable, [.unplugged], .plugged, .hand, [.w1, .w2], "unplug_cable"),
            ("flip_back", .orientation, [.undersideUp], .lidUp, .hand, [.w2], "flip_device"),
            ("refit_foot", .foot, [.peeled], .attached, .hand, [.w1, .w2], "peel_foot"),
            (
                "refit_fastener", .fastener, [.absent], .present, .tool(.screwdriver), [.w1, .w2, .w3, .w4],
                "remove_fastener"
            ),
            (
                "tighten_fastener", .fastener, [.loosened], .present, .tool(.screwdriver), [.w1, .w2, .w3],
                "loosen_captive_fastener"
            ),
            ("refit_cover", .cover, [.removed, .released], .attached, .hand, [.w1, .w2], "pry_cover"),
            ("plug_connector", .connector, [.unplugged], .plugged, .hand, [.w1, .w2], "unplug_connector"),
            ("engage_clip", .clip, [.released], .engaged, .hand, [.w1, .w2], "release_clip"),
        ]
        let table = accessAndSwap + reversalTypes
        XCTAssertEqual(ActionType.allCases.map(\.rawValue), table.map(\.type))
        for (index, row) in table.enumerated() {
            guard let type = ActionType(rawValue: row.type) else {
                XCTFail("\(row.type) is not an action type")
                continue
            }
            XCTAssertEqual(type.change, FactChange(row.kind, from: row.from, to: row.to), row.type)
            XCTAssertEqual(type.startedBy, row.startedBy, row.type)
            XCTAssertEqual(type.defaultWidgets, row.widgets, row.type)
            XCTAssertEqual(type.reversal?.rawValue, row.reversal, row.type)
            XCTAssertEqual(type.isReversalType, index >= accessAndSwap.count, row.type)
            XCTAssertEqual(type.heldComponentChange == nil, type != .releaseClip, row.type)
        }
        // Releasing a clip also raises the component it holds (report 5.2.2).
        XCTAssertEqual(ActionType.releaseClip.heldComponentChange, FactChange(.component, from: [.seated], to: .raised))
    }

    /// A reversal undoes its type, and every reversal type undoes an access or swap type.
    func testReversalsPairUp() {
        for type in ActionType.allCases {
            guard let reversal = type.reversal else {
                XCTAssertEqual(type, .confirmReplacement)
                continue
            }
            XCTAssertEqual(reversal.reversal, type, type.rawValue)
            XCTAssertEqual(reversal.change.kind, type.change.kind, type.rawValue)
            XCTAssertTrue(reversal.change.from.contains(type.change.to), type.rawValue)
            if type.isReversalType { XCTAssertFalse(reversal.isReversalType, type.rawValue) }
        }
    }

    /// The engagement cue's objects come from what starts the step (report 5.2.2).
    func testEngagementObjectsComeFromTheStarter() {
        XCTAssertEqual(Starter.userTap.engagementObjects, [])
        XCTAssertEqual(Starter.hand.engagementObjects, [.hand])
        XCTAssertEqual(Starter.tool(.screwdriver).engagementObjects, [.tool])
        XCTAssertEqual(Starter.handOrTool(.spudger).engagementObjects, [.hand, .tool])
    }

    /// Every closed list holds exactly the terms of its list in the contract.
    func testClosedListsMatchTheContract() throws {
        let vocabulary = try Repo.json("contracts/vocabulary.schema.json")
        let graph = try Repo.json("contracts/graph.schema.json")
        let lists: [(JSON, String, [String])] = [
            (vocabulary, "/$defs/task/enum", names(RepairTask.self)),
            (vocabulary, "/$defs/fact_kind/enum", names(FactKind.self)),
            (vocabulary, "/$defs/fact_value/enum", names(FactValue.self)),
            (vocabulary, "/$defs/action_type/enum", names(ActionType.self)),
            (vocabulary, "/$defs/phase/enum", names(Phase.self)),
            (vocabulary, "/$defs/face/enum", names(Face.self)),
            (vocabulary, "/$defs/edge/enum", names(FaceEdge.self)),
            (vocabulary, "/$defs/widget_class/enum", names(WidgetClass.self)),
            (vocabulary, "/$defs/motion/properties/kind/enum", names(MotionKind.self)),
            (vocabulary, "/$defs/motion/properties/direction/enum", names(MotionDirection.self)),
            (vocabulary, "/$defs/motion/properties/axis/enum", names(MotionAxis.self)),
            (graph, "/$defs/fact/properties/known/enum", names(Fact.Known.self)),
            (graph, "/$defs/fact/properties/hazard_role/enum", names(HazardRole.self)),
            (graph, "/$defs/fastener_group/properties/head/enum", names(FastenerHead.self)),
            (graph, "/$defs/resource/properties/type/enum", names(ResourceType.self)),
            (graph, "/$defs/engagement_cue/properties/objects/items/enum", names(EngagementObject.self)),
            (graph, "/properties/confidence/enum", names(GraphConfidence.self)),
            (graph, "/properties/built_by/properties/method/enum", names(BuildMethod.self)),
        ]
        for (schema, pointer, swift) in lists {
            let contract = schema[pointer]?.strings ?? []
            XCTAssertFalse(contract.isEmpty, "no list at \(pointer)")
            XCTAssertEqual(Set(swift), Set(contract), pointer)
            XCTAssertEqual(swift.count, contract.count, pointer)
        }
    }

    /// `value_for_kind` is the one place the contract writes Table 5.3 down.
    func testValuesForKindMatchTheContract() throws {
        let vocabulary = try Repo.json("contracts/vocabulary.schema.json")
        guard case .array(let rules)? = vocabulary["/$defs/value_for_kind/allOf"] else {
            return XCTFail("no value_for_kind in the vocabulary")
        }
        var contract: [String: [String]] = [:]
        for rule in rules {
            if case .string(let kind)? = rule["/if/properties/kind/const"] {
                contract[kind] = rule["/then/properties/initial/enum"]?.strings
            }
        }
        let swift = Dictionary(uniqueKeysWithValues: FactKind.allCases.map { ($0.rawValue, $0.values.map(\.rawValue)) })
        XCTAssertEqual(swift, contract)
    }

    /// This build reads the C1 MAJOR.MINOR that the schema declares.
    func testReadableVersionIsTheContractVersion() throws {
        guard case .string(let version)? = try Repo.json("contracts/graph.schema.json")["/x-version"] else {
            return XCTFail("no x-version in the graph schema")
        }
        XCTAssertTrue(version.hasPrefix(GraphSchemaVersion.readable + "."), version)
    }

    private func names<T: VocabularyTerm>(_: T.Type) -> [String] { T.allCases.map(\.rawValue) }
}
