import AnchorCore
import Foundation
import XCTest

@testable import AnchorValidate

/// The `anchor-validate` command, run on files held in memory.
final class ValidateCommandTests: XCTestCase {
    static let fixturePath = "contracts/fixtures/graph/valid/fixture-storage.json"
    static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // AnchorValidateTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // core
        .deletingLastPathComponent()

    final class Files: @unchecked Sendable {
        var contents: [String: Data] = [:]
    }

    var files = Files()

    var command: ValidateCommand {
        let files = self.files
        return ValidateCommand(
            read: { path in
                guard let data = files.contents[path] else { throw CocoaError(.fileNoSuchFile) }
                return data
            },
            write: { data, path in files.contents[path] = data })
    }

    override func setUpWithError() throws {
        let fixture = try Data(contentsOf: Self.repo.appendingPathComponent(Self.fixturePath))
        files.contents["valid.json"] = fixture
        // flip_device needs the cover removed, before the cover can be removed.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        var steps = try XCTUnwrap(object["steps"] as? [[String: Any]])
        var pre = try XCTUnwrap(steps[1]["pre"] as? [String: Any])
        pre["cover"] = ["removed"]
        steps[1]["pre"] = pre
        object["steps"] = steps
        files.contents["broken.json"] = try JSONSerialization.data(withJSONObject: object)
        // The model's part: no reassembly, no system hazard rule, no widgets.
        object = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture) as? [String: Any])
        object["steps"] = try XCTUnwrap(object["steps"] as? [[String: Any]])
            .filter { $0["phase"] as? String != "reassembly" }
            .map { step in step.merging(["widgets": [String]()]) { $1 } }
        object["hazard_rules"] = [Any]()
        object["plan"] = Array(1...10)
        files.contents["model.json"] = try JSONSerialization.data(withJSONObject: object)
    }

    func testValidGraphPasses() {
        let result = command.run(["valid.json"])
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output, "valid.json: valid\n")
        XCTAssertEqual(result.errorOutput, "")
    }

    func testBrokenGraphFailsWithItsErrors() {
        let result = command.run(["valid.json", "broken.json"])
        XCTAssertEqual(result.status, 1)
        XCTAssertEqual(
            result.output.split(separator: "\n").first, "valid.json: valid")
        XCTAssertTrue(result.output.contains("broken.json: order at \"/steps/1/pre/cover\": "), result.output)
    }

    func testJSONOutputIsOneLinePerFile() throws {
        let result = command.run(["--json", "valid.json", "broken.json"])
        XCTAssertEqual(result.status, 1)
        let lines = result.output.split(separator: "\n").map { Data($0.utf8) }
        XCTAssertEqual(lines.count, 2)
        let reports = try lines.map { try JSONDecoder().decode(ValidateCommand.FileReport.self, from: $0) }
        XCTAssertEqual(reports.map(\.file), ["valid.json", "broken.json"])
        XCTAssertEqual(reports.map(\.valid), [true, false])
        XCTAssertEqual(reports[1].errors.map(\.kind), [.order])
        XCTAssertEqual(reports[1].errors.map(\.pointer), ["/steps/1/pre/cover"])
    }

    func testAddStructureWritesAValidatedGraph() throws {
        let result = command.run(["--add-structure", "--output", "built.json", "model.json"])
        XCTAssertEqual(result.status, 0, result.output + result.errorOutput)
        let written = try XCTUnwrap(files.contents["built.json"])
        XCTAssertEqual(GraphValidator.errors(inJSON: written), [])
        let graph = try ProcedureGraph(jsonData: written)
        XCTAssertTrue(graph.validated)
        XCTAssertEqual(graph.plan, Array(1...17))
    }

    /// INC-34's reading of reversal preconditions is chosen by name; `copy` is the default.
    func testReversalPreconditionsOption() throws {
        func plugBattery(_ arguments: [String]) throws -> Condition? {
            let result = command.run(arguments + ["--output", "built.json", "model.json"])
            XCTAssertEqual(result.status, 0, result.output + result.errorOutput)
            let graph = try ProcedureGraph(jsonData: try XCTUnwrap(files.contents["built.json"]))
            return graph.steps.first { $0.id == StepID("plug_battery") }?.pre
        }
        let ssdScrew = FactID("ssd_screw")
        XCTAssertNil(try plugBattery(["--add-structure"])?[ssdScrew])
        XCTAssertNil(try plugBattery(["--add-structure", "--reversal-preconditions", "copy"])?[ssdScrew])
        XCTAssertEqual(
            try plugBattery(["--add-structure", "--reversal-preconditions", "mirror"])?[ssdScrew], [.present])
        for arguments in [
            ["--add-structure", "--reversal-preconditions", "both", "--output", "built.json", "model.json"],
            ["--reversal-preconditions", "mirror", "valid.json"],
            ["--add-structure", "--output", "built.json", "model.json", "--reversal-preconditions"],
        ] {
            XCTAssertEqual(command.run(arguments).status, 2, "\(arguments)")
        }
    }

    func testAddStructureWritesNothingWhenTheGraphStillFails() {
        files.contents["model.json"] = files.contents["broken.json"]
        let result = command.run(["--add-structure", "--output", "built.json", "model.json"])
        XCTAssertEqual(result.status, 1)
        XCTAssertNil(files.contents["built.json"])
        XCTAssertTrue(result.output.contains("order at \"/steps/1/pre/cover\""), result.output)
    }

    func testUsageErrors() {
        for arguments in [[], ["--frobnicate", "valid.json"], ["--add-structure", "model.json"], ["--output"]] {
            let result = command.run(arguments)
            XCTAssertEqual(result.status, 2, "\(arguments)")
            XCTAssertTrue(result.errorOutput.contains("usage: anchor-validate"), "\(arguments)")
        }
        XCTAssertEqual(command.run(["--help"]).status, 0)
    }

    func testUnreadableFileIsReported() {
        let result = command.run(["missing.json", "valid.json"])
        XCTAssertEqual(result.status, 2)
        XCTAssertTrue(result.errorOutput.hasPrefix("missing.json: cannot read"), result.errorOutput)
        XCTAssertEqual(result.output, "valid.json: valid\n")
    }

    /// With `--json`, every file named gets its line, even one that cannot be read or
    /// written, so a caller can pair the lines with its files.
    func testJSONHasALineForEveryFileEvenOnAFileError() throws {
        func reports(_ result: ValidateCommand.Result) throws -> [ValidateCommand.FileReport] {
            try result.output.split(separator: "\n").map {
                try JSONDecoder().decode(ValidateCommand.FileReport.self, from: Data($0.utf8))
            }
        }
        var result = command.run(["--json", "missing.json", "valid.json"])
        XCTAssertEqual(result.status, 2)
        var lines = try reports(result)
        XCTAssertEqual(lines.map(\.file), ["missing.json", "valid.json"])
        XCTAssertEqual(lines.map(\.valid), [false, true])
        XCTAssertEqual(lines[0].errors, [])
        XCTAssertEqual(lines[0].fileError, "missing.json: cannot read")
        XCTAssertNil(lines[1].fileError)
        XCTAssertFalse(result.output.contains("file_error\":null"), result.output)

        result = command.run(["--json", "--add-structure", "--output", "built.json", "missing.json"])
        XCTAssertEqual(result.status, 2)
        lines = try reports(result)
        XCTAssertEqual(lines.map(\.file), ["missing.json"])
        XCTAssertEqual(lines.first?.fileError, "missing.json: cannot read")

        let readOnly = ValidateCommand(
            read: command.read, write: { _, _ in throw CocoaError(.fileWriteNoPermission) })
        result = readOnly.run(["--json", "--add-structure", "--output", "built.json", "model.json"])
        XCTAssertEqual(result.status, 2)
        lines = try reports(result)
        XCTAssertEqual(lines.map(\.file), ["model.json"])
        XCTAssertEqual(lines.first?.valid, true)
        XCTAssertEqual(lines.first?.fileError?.hasPrefix("built.json: cannot write"), true)
        XCTAssertNil(files.contents["built.json"])
    }
}
