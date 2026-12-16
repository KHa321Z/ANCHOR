import Foundation
import XCTest

@testable import AnchorCore

// Scenarios for the recovery planner (report 5.7) on the C1 fixture graph, as in
// SequencerTestSupport.swift. L is read from `config/anchor.default.json`, never written here.

/// The planner with the configuration's settings (C3 `L`), and optionally another reading of
/// INC-38's `disturbed`.
func makePlanner(disturbed: RecoveryPlanner.Disturbed = .restored) throws -> RecoveryPlanner {
    let configured = try configuredSettings()
    return RecoveryPlanner(
        settings: try RecoveryPlanner.Settings(lengthLimit: configured.lengthLimit, disturbed: disturbed))
}

/// The planner's settings as `config/anchor.default.json` gives them.
func configuredSettings() throws -> RecoveryPlanner.Settings {
    try JSONDecoder().decode(
        RecoveryPlanner.Settings.self, from: Data(contentsOf: Repo.url("config/anchor.default.json")))
}

/// The fixture's steps of the swap, after the access steps and the battery.
let swapSteps = ["remove_ssd_screw", "remove_ssd", "insert_ssd", "confirm_replacement"]

/// The fixture with its reassembly and safety structure built by code under one reading of
/// INC-34's reversal preconditions, and validated (CORE-02).
func builtGraph(_ reading: ReversalPreconditions) throws -> ProcedureGraph {
    try ValidatedGraph(GraphStructureTests.modelOutput().addingStructure(reversalPreconditions: reading)).graph
}

/// A graph whose only steps form a chain: `remove_link_i` removes fastener `link_i` and needs
/// `link_(i-1)` out first, so making `link_n` absent takes exactly n steps.
func chainGraph(_ length: Int) throws -> ProcedureGraph {
    var graph = try storageGraph()
    guard let fastener = graph.facts.first(where: { $0.id == fact("screw_1") }),
        let pending = graph.facts.first(where: { $0.kind == .pendingFixes }),
        let template = graph.steps.first(where: { $0.id == step("remove_screw_1") })
    else { throw CocoaError(.coderReadCorrupt) }
    graph.facts =
        (1...length).map { index in
            var link = fastener
            link.id = fact("link_\(index)")
            return link
        } + [pending]
    graph.steps = (1...length).map { index in
        var remove = template
        remove.id = step("remove_link_\(index)")
        remove.target = fact("link_\(index)")
        remove.pre = [fact("link_\(index)"): [.present]]
        if index > 1 { remove.pre[fact("link_\(index - 1)")] = [.absent] }
        remove.eff = [fact("link_\(index)"): .absent]
        remove.engagementCue = nil
        remove.reversal = nil
        remove.group = index
        return remove
    }
    graph.plan = Array(1...length)
    graph.hazardRules = []
    graph.fasteners = []
    graph.layout = []
    graph.goal = [:]
    return graph
}

/// The fixture with a fact no step acts on, copied from one of its facts (for an insertion).
func graphWith(_ id: String, copying index: Int, _ members: [String: JSON] = [:]) throws -> ProcedureGraph {
    var changed = members
    changed["id"] = .string(id)
    return try storageGraph([try appended("/facts", copying: index, changed)])
}

/// The fixture's facts by place in `/facts`.
enum FixtureFact {
    static let batteryConnector = 7
    static let ssdScrew = 9
}

extension Sequencer {
    /// The steps of the access phase, the battery unplugged, and the swap, done as expected.
    mutating func playThroughSwap(file: StaticString = #filePath, line: UInt = #line) throws {
        try play(accessSteps, file: file, line: line)
        try unplugBattery(file: file, line: line)
        try play(swapSteps, file: file, line: line)
    }

    /// The first warning standing, which a test expects there to be.
    func warning(_ label: Label, file: StaticString = #filePath, line: UInt = #line) throws -> Warning {
        try XCTUnwrap(warnings.first { $0.label == label }, "no \(label) warning", file: file, line: line)
    }
}

/// Fails unless each step of `path` can be done when it is reached from S: its preconditions
/// hold in S as the steps before it leave it (Algorithm 5 never asks the user to break a hard
/// rule). Returns the values at the end.
@discardableResult
func assertKeepsHardRules(
    _ path: [StepID], from sequencer: Sequencer, file: StaticString = #filePath, line: UInt = #line
) -> [FactID: FactValue] {
    var values = sequencer.state.entries.mapValues(\.value)
    for id in path {
        guard let step = sequencer.step(id) else {
            XCTFail("\(id) is not a step of the graph", file: file, line: line)
            return values
        }
        for (fact, allowed) in step.pre {
            XCTAssertTrue(
                values[fact].map(allowed.contains) ?? false, "\(id) needs \(fact) in \(allowed)", file: file,
                line: line)
        }
        for (fact, value) in step.eff { values[fact] = value }
    }
    return values
}

extension RecoveryPlanner.Fix {
    /// The path of a `.path` fix.
    var path: [StepID]? {
        if case .path(let recovery) = self { return recovery.path }
        return nil
    }

    /// The question of an `.ask` fix.
    var question: RecoveryPlanner.Question? {
        if case .ask(let question) = self { return question }
        return nil
    }
}
