import Foundation
import XCTest

@testable import AnchorCore

// Support for the trigger policy's tests (CORE-06): the policy's settings as the configuration
// gives them, the C8 motion assets, and a session that feeds the sequencer's reports to the
// policy, as the app and `anchor-replay` will (report 6.6.1).

/// The policy's settings from `config/anchor.default.json`: every threshold and the limit are
/// read from there, never written in a test.
func configPolicySettings() throws -> TriggerPolicy.Settings {
    try JSONDecoder().decode(
        TriggerPolicy.Settings.self, from: Data(contentsOf: Repo.url("config/anchor.default.json")))
}

/// The configured settings with some values replaced.
func policySettings(
    tau: [WidgetClass: Double] = [:], widgetLimit: Int? = nil, stepNoteDimsOthers: Bool? = nil
) throws -> TriggerPolicy.Settings {
    let base = try configPolicySettings()
    return try TriggerPolicy.Settings(
        tau: base.tau.merging(tau) { _, new in new }, widgetLimit: widgetLimit ?? base.widgetLimit,
        stepNoteDimsOthers: stepNoteDimsOthers ?? base.stepNoteDimsOthers)
}

/// The motion asset for each motion kind, from the C8 fixture: the first asset that lists it.
func fixtureMotionAssets() throws -> [MotionKind: AssetName] {
    let manifest = try Repo.json("contracts/fixtures/asset-manifest/valid/fixture-manifest.json")
    guard case .array(let assets)? = manifest["/assets"] else { return [:] }
    var map: [MotionKind: AssetName] = [:]
    for asset in assets {
        guard case .string("motion")? = asset["/kind"], case .string(let name)? = asset["/name"] else { continue }
        for kind in asset["/motions"]?.strings.compactMap(MotionKind.init(rawValue:)) ?? [] where map[kind] == nil {
            map[kind] = AssetName(name)
        }
    }
    return map
}

/// The sequencer and the policy of one session. Each input's report is kept until the next run,
/// which takes them all, as 6.6.1 has it.
struct PolicySession {
    var sequencer: Sequencer
    var policy: TriggerPolicy
    var reports: [Sequencer.Report] = []
    var t = 0.0
    /// Every run's commands, in order.
    var runs: [WidgetCommands] = []

    init(graph: ProcedureGraph? = nil, settings: TriggerPolicy.Settings? = nil) throws {
        let graph = try graph ?? storageGraph()
        sequencer = try makeSequencer(graph)
        policy = try TriggerPolicy(
            graph: graph, settings: settings ?? configPolicySettings(), motionAssets: fixtureMotionAssets())
    }

    mutating func tap(_ tap: Sequencer.Tap) throws { reports.append(try sequencer.tap(tap)) }
    mutating func receive(_ output: Gate.Output) throws { reports.append(try sequencer.receive(output)) }
    mutating func answer(_ answer: Sequencer.Answer) throws { reports.append(try sequencer.answer(answer)) }
    mutating func follow(_ recovery: Sequencer.Recovery) throws { reports.append(try sequencer.follow(recovery)) }

    /// Taps Mark done on each step in turn (report 5.6.4).
    mutating func play(_ steps: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        for id in steps {
            try tap(.markDone(StepID(id)))
            XCTAssertNotNil(sequencer.done[StepID(id)], id, file: file, line: line)
        }
    }

    /// The battery unplugged as the gate sees it and the VLM confirms (5.8.4).
    mutating func unplugBattery(file: StaticString = #filePath, line: UInt = #line) throws {
        try receive(gateOutput(changes: [update("battery_connector", "unplugged")]))
        try answer(vlm("battery_connector", .unplugged, .confirmed))
        XCTAssertEqual(sequencer.value("battery_connector"), .unplugged, file: file, line: line)
    }

    /// One run of the policy, one second after the last.
    @discardableResult
    mutating func run(
        answer: [TriggerPolicy.Proposal] = [], fixes: [Int: [StepID]] = [:], firstStall: Bool = false,
        secondStall: Bool = false, moveCamera: [Sequencer.Question] = [], askTap: [Sequencer.Question] = [],
        registrationTrusted: Bool = true, notVisible: Set<FactID> = []
    ) throws -> WidgetCommands {
        t += 1
        let events = TriggerPolicy.Events(
            t: t, reports: reports, answer: answer, fixes: fixes, firstStall: firstStall,
            secondStall: secondStall, moveCamera: moveCamera, askTap: askTap, registrationTrusted: registrationTrusted,
            notVisible: notVisible)
        reports = []
        let commands = try policy.run(sequencer, events)
        assertC10Rules(commands, settings: policy.settings)
        runs.append(commands)
        return commands
    }
}

/// The steps of the fixture from the start up to the swap, all done by tap but the battery.
let toTheBattery = accessSteps
let policySwapSteps = ["remove_ssd_screw", "remove_ssd", "insert_ssd", "confirm_replacement", "refit_ssd_screw"]

extension WidgetCommands {
    func widget(_ id: String) -> WidgetCommand? { widgets.first { $0.id == id } }
    var ids: [String] { widgets.map(\.id) }
    var classes: [WidgetClass] { widgets.map(\.widgetClass) }
    func of(_ widgetClass: WidgetClass) -> [WidgetCommand] { widgets.filter { $0.widgetClass == widgetClass } }
    var hazardBanners: [WidgetCommand] { widgets.filter { $0.widgetClass == .w5 && $0.origin == .hazardRule } }
}

// MARK: - Proposals

/// A content of each class, for proposals that differ only in class.
func content(_ widgetClass: WidgetClass) throws -> WidgetCommand.Content {
    switch widgetClass {
    case .w1: .highlight(.init(shape: .outline))
    case .w2:
        .movement(
            .init(
                motion: try JSONDecoder().decode([Motion].self, from: Data(#"[{"kind": "lift"}]"#.utf8)),
                asset: AssetName("lift_arrow"), endCue: false))
    case .w3: .tool(.init(tool: ToolName("precision_screwdriver"), bit: "PH0"))
    case .w4: .information(.init(kind: .answer, text: "The SSD sits under the fan."))
    case .w5: .hazard(.init(text: "The battery looks swollen.", part: FactID("battery_connector")))
    case .w6: .corrective(.init(label: .offGraph, mistake: .insertion, text: "Put the card back.", fix: []))
    }
}

/// A VLM proposal of a class, on screw 1 when it needs a part.
func proposal(_ widgetClass: WidgetClass, _ p: Double, answer: Int = 1, target: String = "screw_1") throws
    -> TriggerPolicy.Proposal
{
    let onPart = widgetClass == .w1 || widgetClass == .w2 || widgetClass == .w3
    return TriggerPolicy.Proposal(
        answer: answer, content: try content(widgetClass), targets: onPart ? [FactID(target)] : [], confidence: p)
}

// MARK: - C10's rules, checked in Swift

/// Invariant 8 and 6.6.1 step 4: W5, W6, W3, W1, W2, W4, a hazard's W1 with its W5.
let priority: [WidgetClass] = [.w5, .w6, .w3, .w1, .w2, .w4]

func rank(_ widget: WidgetCommand) -> Int {
    priority.firstIndex(of: widget.forHazard == nil ? widget.widgetClass : .w5) ?? priority.count
}

/// The rules of `contracts/widget-commands.schema.json` and `contracts/validate.py`'s
/// `check_widget_commands` that the Swift types do not already make impossible, on every run
/// (the Python check validates the committed files against the schema itself).
func assertC10Rules(
    _ commands: WidgetCommands, settings: TriggerPolicy.Settings, file: StaticString = #filePath, line: UInt = #line
) {
    let widgets = commands.widgets
    XCTAssertEqual(Set(widgets.map(\.id)).count, widgets.count, "ids unique", file: file, line: line)
    let ranks = widgets.map(rank)
    XCTAssertEqual(ranks, ranks.sorted(), "priority order \(commands.ids)", file: file, line: line)
    XCTAssertLessThanOrEqual(
        widgets.filter { $0.anchor == .part && $0.forHazard == nil }.count,
        max(0, settings.widgetLimit - widgets.filter { $0.forHazard != nil }.count), "part limit", file: file,
        line: line)
    XCTAssertLessThanOrEqual(widgets.filter { $0.widgetClass == .w6 }.count, 1, "one W6", file: file, line: line)
    let w5 = Set(widgets.filter { $0.widgetClass == .w5 }.map(\.id))
    for widget in widgets {
        if let banner = widget.forHazard {
            XCTAssertTrue(w5.contains(banner), "\(widget.id) names a W5 on screen", file: file, line: line)
        }
        if widget.widgetClass == .w5 {
            XCTAssertEqual(widget.anchor, .screen, file: file, line: line)
            XCTAssertFalse(widget.dimmed, "a W5 is never dimmed", file: file, line: line)
        }
        XCTAssertEqual(widget.dismissible, widget.widgetClass == .w6, file: file, line: line)
        if widget.override {
            XCTAssertTrue(
                widget.origin == .hazardRule && (widget.widgetClass == .w5 || widget.forHazard != nil),
                "only a hazard rule's W5 and its W1 are overrides", file: file, line: line)
        }
        if let p = widget.confidence {
            let tau = settings.tau[widget.forHazard == nil ? widget.widgetClass : .w5] ?? 1
            XCTAssertGreaterThanOrEqual(p, tau, "\(widget.id) passed its threshold", file: file, line: line)
        }
        XCTAssertEqual(widget.anchor == .part, !widget.targets.isEmpty, widget.id, file: file, line: line)
        XCTAssertEqual(widget.anchor == .face, widget.face != nil, widget.id, file: file, line: line)
    }
    for banner in widgets where banner.widgetClass == .w5 && banner.origin == .hazardRule {
        XCTAssertTrue(
            widgets.contains { $0.forHazard == banner.id }, "\(banner.id) has its W1", file: file, line: line)
    }
    let hazard = widgets.contains { $0.widgetClass == .w5 && ($0.origin == .hazardRule || $0.origin == .vlm) }
    let corrective = widgets.contains { $0.widgetClass == .w6 }
    XCTAssertEqual(
        commands.screenState, hazard ? .hazard : corrective ? .corrective : .normal, file: file, line: line)
    for widget in widgets where widget.widgetClass != .w5 && widget.widgetClass != .w6 {
        if hazard, widget.forHazard == nil {
            XCTAssertTrue(widget.dimReasons.contains(.hazard), widget.id, file: file, line: line)
        } else if !hazard, corrective {
            XCTAssertTrue(widget.dimReasons.contains(.corrective), widget.id, file: file, line: line)
        }
    }
}
