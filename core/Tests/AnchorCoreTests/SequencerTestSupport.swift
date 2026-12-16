import Foundation
import XCTest

@testable import AnchorCore

// Scripted scenarios for the sequencer (report 5.6) run on the C1 fixture graph,
// `contracts/fixtures/graph/valid/fixture-storage.json`: replace the storage drive, one hazard
// rule (`battery_live`: cover removed and battery connector plugged). Its plan is groups 1 to 17,
// one step each, except the three cover screws (group 4) and their refits (group 14).

func fact(_ id: String) -> FactID { FactID(id) }
func step(_ id: String) -> StepID { StepID(id) }

/// The fixture graph, or a patched copy of it.
func storageGraph(_ patches: [(String, JSON?)] = []) throws -> ProcedureGraph {
    var document = try Repo.json(Repo.storageFixture)
    for (pointer, value) in patches { document = document.patched(pointer, value) }
    return try ProcedureGraph(jsonData: document.data())
}

/// The asset manifest fixture (C8): each tool's name and its detector class, for the wrong-tool
/// check (AGENTS.md Section 7).
func fixtureToolClasses() throws -> [ToolName: String] {
    let manifest = try Repo.json("contracts/fixtures/asset-manifest/valid/fixture-manifest.json")
    guard case .array(let assets)? = manifest["/assets"] else { return [:] }
    var classes: [ToolName: String] = [:]
    for asset in assets {
        if case .string("tool")? = asset["/kind"], case .string(let name)? = asset["/name"],
            case .string(let detectorClass)? = asset["/detector_class"]
        {
            classes[ToolName(name)] = detectorClass
        }
    }
    return classes
}

func makeSequencer(_ graph: ProcedureGraph? = nil, theta: Double = 1) throws -> Sequencer {
    try Sequencer(
        graph: graph ?? storageGraph(), settings: Sequencer.Settings(theta: theta), toolClasses: fixtureToolClasses())
}

/// A change or confirmation as the gate sends it.
func update(_ fact: String, _ value: String, confidence: Double = 0.9, sources: [String] = ["change"])
    -> Gate.FactUpdate
{
    Gate.FactUpdate(fact: fact, value: value, confidence: confidence, sources: sources)
}

func touch(_ track: Int, _ object: Gate.ContactEvent.Object, _ region: String, confidence: Double = 0.8)
    -> Gate.ContactEvent
{
    Gate.ContactEvent(track: track, object: object, region: region, duration: 0.5, confidence: confidence)
}

/// One gate output (Algorithm 2's Δ, Γ, E, Unk and ambiguous facts).
func gateOutput(
    changes: [Gate.FactUpdate] = [], confirmations: [Gate.FactUpdate] = [], contacts: [Gate.ContactEvent] = [],
    unknown: [String] = [], ambiguous: [String] = [], ended: [Gate.ContactEnd] = []
) -> Gate.Output {
    var out = Gate.Output()
    out.changes = changes
    out.confirmations = confirmations
    out.contacts = contacts
    out.unknown = unknown
    out.ambiguous = ambiguous
    out.endedContacts = ended
    return out
}

/// A VLM answer about one fact (C2 `vlm` line).
func vlm(_ fact: String, _ value: FactValue, _ outcome: Sequencer.Answer.Outcome, confidence: Double = 0.86)
    -> Sequencer.Answer
{
    Sequencer.Answer(fact: FactID(fact), value: value, outcome: outcome, confidence: confidence)
}

/// The steps of the fixture in plan order, up to the given one.
let accessSteps = [
    "power_off", "flip_device", "peel_foot", "remove_screw_1", "remove_screw_2", "remove_screw_3", "pry_cover",
]

extension Sequencer {
    func value(_ id: String) -> FactValue? { state[FactID(id)]?.value }
    func entry(_ id: String) -> State.Entry? { state[FactID(id)] }

    /// Taps Mark done on each step in turn; each must be labelled expected (report 5.6.4).
    mutating func play(_ steps: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        for id in steps {
            let report = try tap(.markDone(StepID(id)))
            XCTAssertEqual(report.outcomes.map(\.label), [.expected], id, file: file, line: line)
            XCTAssertNotNil(done[StepID(id)], id, file: file, line: line)
            XCTAssertEqual(report.completed, [StepID(id)], id, file: file, line: line)
        }
    }

    /// Unplugs the battery as the gate sees it and as the VLM confirms (report 5.8.4).
    mutating func unplugBattery(file: StaticString = #filePath, line: UInt = #line) throws {
        _ = try receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
        let report = try answer(vlm("battery_connector", .unplugged, .confirmed))
        XCTAssertEqual(report.outcomes.map(\.label), [.expected], file: file, line: line)
        XCTAssertEqual(value("battery_connector"), .unplugged, file: file, line: line)
    }
}

extension Sequencer.Report {
    var labels: [Sequencer.Label?] { outcomes.map(\.label) }
    func only(_ label: Sequencer.Label) -> [Sequencer.Outcome] { outcomes.filter { $0.label == label } }
}

/// A patch that appends a copy of the fixture's item at `index` of the array at `pointer`
/// (`/facts` or `/steps`), changed by the given members: for graphs with a fact or step the
/// fixture lacks. It replaces the whole array, so it goes before patches inside that array.
func appended(_ pointer: String, copying index: Int, _ members: [String: JSON]) throws -> (String, JSON?) {
    let document = try Repo.json(Repo.storageFixture)
    guard case .array(var items)? = document[pointer], case .object(var copy)? = document["\(pointer)/\(index)"]
    else { throw CocoaError(.coderReadCorrupt) }
    copy.merge(members) { _, new in new }
    items.append(.object(copy))
    return (pointer, .array(items))
}
