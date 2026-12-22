import Foundation
import XCTest

@testable import AnchorCore

/// The widget commands, contract C10 (`contracts/widget-commands.schema.json`).
///
/// Two halves, both in CI, as for C6 (CORE-08). Here: the Swift types read and write the
/// contract's own fixtures value for value, their closed lists are the schema's, and the trigger
/// policy writes `core/Tests/WidgetCommands/*.json` byte for byte. There:
/// `core/Tests/WidgetCommands/check_schema.py` validates those files against the schema and
/// `contracts/validate.py`'s cross-field checks, with the widget limit from C3.
final class WidgetCommandsCodingTests: XCTestCase {
    static let fixtures = "contracts/fixtures/widget-commands/valid"

    /// Every valid fixture decodes, and encodes back to the same JSON value.
    func testReadsAndWritesTheContractFixtures() throws {
        let folder = Repo.url(Self.fixtures)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }
        XCTAssertEqual(Set(names).intersection(Self.known), Self.known, "the fixtures this test was written with")
        for name in names.sorted() {
            let data = try Data(contentsOf: folder.appendingPathComponent(name))
            let commands = try JSONDecoder().decode(WidgetCommands.self, from: data)
            let written = try commands.encoded()
            XCTAssertEqual(try JSON(data: written), try JSON(data: data), name)
            XCTAssertEqual(try JSONDecoder().decode(WidgetCommands.self, from: written), commands, name)
        }
    }

    static let known: Set<String> = ["corrective.json", "hazard.json", "normal.json", "step-note.json"]

    /// The Swift closed lists are the schema's, in the schema's order.
    func testClosedListsAreTheSchemas() throws {
        let schema = try Repo.json("contracts/widget-commands.schema.json")
        let lists: [(String, [String])] = [
            ("/properties/screen_state/enum", WidgetCommands.ScreenState.allCases.map(\.rawValue)),
            ("/$defs/command/properties/origin/enum", WidgetCommand.Origin.allCases.map(\.rawValue)),
            ("/$defs/command/properties/anchor/enum", WidgetCommand.Anchor.allCases.map(\.rawValue)),
            ("/$defs/command/properties/dim_reasons/items/enum", WidgetCommand.DimReason.allCases.map(\.rawValue)),
            ("/$defs/highlight/properties/shape/enum", WidgetCommand.Highlight.Shape.allCases.map(\.rawValue)),
            ("/$defs/information/properties/kind/enum", WidgetCommand.Information.Kind.allCases.map(\.rawValue)),
        ]
        for (pointer, swift) in lists {
            XCTAssertEqual(swift, schema[pointer]?.strings, pointer)
            XCTAssertFalse(swift.isEmpty, pointer)
        }
        XCTAssertEqual(schema["/$defs/text/maxLength"], .number(Double(WidgetText.limit)))
        XCTAssertEqual(schema["/x-version"], .string(WidgetCommands.version))
    }

    /// A word outside a closed list, or another minor version, is refused when read (invariant 2).
    func testRefusesWordsOutsideTheClosedLists() throws {
        let normal = try Repo.json("\(Self.fixtures)/normal.json")
        let cases: [(String, JSON)] = [
            ("/widgets/3/class", .string("W7")),
            ("/widgets/2/content/motion/0/kind", .string("twist")),
            ("/screen_state", .string("calm")),
            ("/widgets/0/origin", .string("guess")),
            ("/widgets/1/content/shape", .string("star")),
            ("/schema_version", .string("0.2.0")),
            ("/schema_version", .string("1.0.0")),
        ]
        XCTAssertNoThrow(try JSONDecoder().decode(WidgetCommands.self, from: normal.data()))
        for (pointer, value) in cases {
            XCTAssertThrowsError(
                try JSONDecoder().decode(WidgetCommands.self, from: normal.patched(pointer, value).data()),
                "\(pointer) = \(value)")
        }
        let patch = try JSONDecoder().decode(
            WidgetCommands.self, from: normal.patched("/schema_version", .string("0.1.7")).data())
        XCTAssertEqual(patch.schemaVersion, "0.1.7", "any 0.1.x reads under schema 0.1")
    }

    /// A command is an override exactly when it has no confidence (5.9.3): reading refuses one that
    /// says otherwise (review R4 on #132).
    func testRefusesAnOverrideThatDisagreesWithItsConfidence() throws {
        let cases: [(String, String, JSON)] = [
            ("normal.json", "/widgets/0/override", .bool(true)),
            ("hazard.json", "/widgets/0/override", .bool(false)),
            ("hazard.json", "/widgets/1/confidence", .number(0.9)),
            ("normal.json", "/widgets/0/confidence", .null),
        ]
        for (file, pointer, value) in cases {
            let fixture = try Repo.json("\(Self.fixtures)/\(file)")
            XCTAssertNoThrow(try JSONDecoder().decode(WidgetCommands.self, from: fixture.data()), file)
            XCTAssertThrowsError(
                try JSONDecoder().decode(WidgetCommands.self, from: fixture.patched(pointer, value).data()),
                "\(file) \(pointer) = \(value)")
        }
    }

    /// The checked files are exactly what the policy writes, and writing is deterministic.
    /// `ANCHOR_WRITE_WIDGET_FILES=1 swift test` rewrites them after a deliberate change.
    func testWritesTheFilesTheSchemaCheckValidates() throws {
        let rewrite = ProcessInfo.processInfo.environment["ANCHOR_WRITE_WIDGET_FILES"] == "1"
        let written = try WidgetScreens.written()
        XCTAssertEqual(try WidgetScreens.written().map(\.data), written.map(\.data), "the same input, the same bytes")
        for (name, data) in written {
            let url = Repo.url("\(WidgetScreens.folder)/\(name).json")
            if rewrite { try data.write(to: url) }
            XCTAssertEqual(
                try Data(contentsOf: url), data,
                "\(name).json is not what the policy writes; rewrite it with ANCHOR_WRITE_WIDGET_FILES=1")
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: Repo.url(WidgetScreens.folder).path)
        XCTAssertEqual(
            Set(files.filter { $0.hasSuffix(".json") }), Set(written.map { "\($0.name).json" }),
            "every file the schema check reads comes from this test")
    }

    /// Between them the written files hold every class, origin, anchor, dim reason and screen state
    /// the policy can write, so the schema check sees each.
    func testTheFilesCoverTheClosedLists() throws {
        let widgets = try WidgetScreens.screens().flatMap(\.commands.widgets)
        let screens = try WidgetScreens.screens().map(\.commands.screenState)
        XCTAssertEqual(Set(widgets.map(\.widgetClass)), Set(WidgetClass.allCases))
        XCTAssertEqual(Set(widgets.map(\.origin)), Set(WidgetCommand.Origin.allCases))
        XCTAssertEqual(Set(widgets.map(\.anchor)), Set(WidgetCommand.Anchor.allCases))
        XCTAssertEqual(Set(widgets.flatMap(\.dimReasons)), Set(WidgetCommand.DimReason.allCases))
        XCTAssertEqual(Set(screens), Set(WidgetCommands.ScreenState.allCases))
        XCTAssertTrue(widgets.contains { $0.override }, "a safety override")
        XCTAssertTrue(widgets.contains { !$0.isNew }, "a widget kept from the run before")
    }
}

/// The screens the policy writes to `core/Tests/WidgetCommands/`, one snapshot a file, each the
/// last run of a session on the fixture storage graph.
enum WidgetScreens {
    static let folder = "core/Tests/WidgetCommands"

    static func written() throws -> [(name: String, data: Data)] {
        try screens().map { ($0.name, try $0.commands.encoded()) }
    }

    static func screens() throws -> [(name: String, commands: WidgetCommands)] {
        [
            ("step", try step()), ("stall", try stall()), ("corrective", try corrective()),
            ("wrong-tool", try wrongTool()), ("pending", try pending()), ("hazard", try hazard()),
            ("untrusted", try untrusted()), ("step-note", try stepNote()), ("reminder", try reminder()),
            ("answer", try answer()), ("move-camera", try moveCamera()), ("ask-tap", try askTap()),
            ("second-stall", try secondStall()),
        ]
    }

    /// The step view, run twice so the second keeps every widget (none new).
    static func step() throws -> WidgetCommands {
        var session = try PolicySession()
        try session.play(["power_off", "flip_device", "peel_foot", "remove_screw_1"])
        try session.run()
        return try session.run()
    }

    static func stall() throws -> WidgetCommands {
        var session = try PolicySession()
        try session.play(["power_off", "flip_device", "peel_foot"])
        try session.run()
        return try session.run(firstStall: true)
    }

    static func corrective() throws -> WidgetCommands {
        var session = try PolicySession()
        try session.play(["power_off", "flip_device", "peel_foot"])
        try session.receive(gateOutput(contacts: [touch(4, .tool("plastic_pry_tool"), "edge:front")]))
        return try session.run()
    }

    static func wrongTool() throws -> WidgetCommands {
        var session = try PolicySession()
        try session.play(["power_off", "flip_device", "peel_foot"])
        try session.receive(gateOutput(contacts: [touch(6, .tool("plastic_pry_tool"), "slot:screw_2")]))
        return try session.run()
    }

    static func pending() throws -> WidgetCommands {
        var session = try PolicySession()
        try session.play(["power_off"])
        try session.tap(.markDone(StepID("peel_foot")))
        return try session.run()
    }

    static func hazard() throws -> WidgetCommands {
        var session = try PolicySession()
        try session.play(toTheBattery)
        return try session.run()
    }

    static func untrusted() throws -> WidgetCommands {
        var session = try PolicySession()
        try session.play(toTheBattery)
        return try session.run(registrationTrusted: false, notVisible: [FactID("battery_connector")])
    }

    static func stepNote() throws -> WidgetCommands {
        var session = try PolicySession()
        try session.play([
            "power_off", "flip_device", "peel_foot", "remove_screw_1", "remove_screw_2", "remove_screw_3",
        ])
        try session.receive(gateOutput(contacts: [touch(1, .tool("plastic_pry_tool"), "edge:front", confidence: 0.86)]))
        return try session.run()
    }

    static func reminder() throws -> WidgetCommands {
        var session = try PolicySession()
        try session.play(toTheBattery)
        try session.unplugBattery()
        try session.play(policySwapSteps)
        try session.receive(gateOutput(changes: [update("battery_connector", "plugged")]))
        return try session.run()
    }

    /// The battery's unplugging, which the VLM could not confirm, under its hazard banner.
    static func moveCamera() throws -> WidgetCommands {
        var session = try PolicySession()
        try session.play(toTheBattery)
        try session.receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
        return try session.run(moveCamera: session.sequencer.questions)
    }

    /// The cover pried at while its screws cannot be seen, and the VLM asked twice.
    static func askTap() throws -> WidgetCommands {
        var session = try PolicySession()
        try session.pryWithHiddenScrews()
        return try session.run(askTap: session.sequencer.questions)
    }

    static func secondStall() throws -> WidgetCommands {
        var session = try PolicySession()
        try session.tryToPry()
        return try session.run(secondStall: true)
    }

    /// A VLM answer that proposes one widget of each class.
    static func answer() throws -> WidgetCommands {
        var session = try PolicySession()
        try session.play(["power_off", "flip_device", "peel_foot"])
        let proposals = try [WidgetClass.w4, .w2, .w1, .w3, .w6, .w5].map { try proposal($0, 0.9, answer: 3) }
        return try session.run(answer: proposals)
    }
}
