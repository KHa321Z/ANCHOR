import Foundation
import XCTest

@testable import AnchorCore

// Simulated-clock support for the VLM call scheduler and its timers (report 5.8, CORE-07). No
// test sleeps: time is a number the test advances, in steps that are exact in binary.

/// The timer and call settings of `config/anchor.default.json`, read by the report's names.
func defaultVLMSettings() throws -> VLM.Settings {
    try JSONDecoder().decode(VLM.Settings.self, from: Data(contentsOf: Repo.url("config/anchor.default.json")))
}

/// The default configuration's values, with the named options of INC-40 set.
func vlmSettings(cooldownFrom: VLM.CooldownFrom = .callEnd, secondStall: VLM.SecondStall = .newCall) throws
    -> VLM.Settings
{
    let base = try defaultVLMSettings()
    return try VLM.Settings(
        heartbeat: base.heartbeat, stallTimer: base.stallTimer, callLimit: base.callLimit, cooldown: base.cooldown,
        cooldownFrom: cooldownFrom, secondStall: secondStall)
}

/// A sequencer question, as the sequencer opens it (report Table 5.9).
func question(
    _ id: Int, _ reason: Sequencer.Question.Reason, _ asked: Condition, step: StepID? = nil
) -> Sequencer.Question {
    Sequencer.Question(id: id, reason: reason, asked: asked, step: step)
}

/// A recovery planner's question (CORE-05), as `VLM.Subject.recovery` carries it: OFF GRAPH about
/// the wireless card, or no path back to the cover removed.
func recoveryQuestion(_ reason: VLM.Reason) -> RecoveryPlanner.Question {
    let offGraph = reason == .offGraph
    return RecoveryPlanner.Question(
        reason: reason, attempt: 1, changed: offGraph ? [fact("wifi_card"): .out] : [:],
        restores: offGraph ? [:] : [fact("cover"): [.removed]],
        expected: [.init(step: step("unplug_battery"), targetUntouched: true)], context: [:],
        kinds: offGraph ? [.insertion, .substitution] : [], steps: [])
}

/// A reply that confirms the first value asked of each fact (C2 `vlm`, outcome confirmed).
func confirming(_ question: Sequencer.Question, confidence: Double = 0.9) -> VLM.Reply {
    VLM.Reply(
        outcome: .answered,
        results: question.asked.keys.sortedByID().compactMap { fact in
            question.asked[fact]?.first.map {
                Sequencer.Answer(fact: fact, value: $0, outcome: .confirmed, confidence: confidence)
            }
        })
}

/// The default reply of a simulation: a fact question is confirmed, anything else is answered
/// with nothing to show.
func plainReply(_ request: VLM.Request) -> VLM.Reply {
    if case .facts(let asked) = request.subject { return confirming(asked) }
    return VLM.Reply(outcome: .answered)
}

/// A session of the scheduler on a simulated clock. Each tick delivers the replies that are due,
/// then lets the scheduler act; every call it sends is answered `latency` seconds later.
struct SchedulerSimulation {
    var scheduler: VLM.Scheduler
    /// Seconds a reply takes.
    var latency = 1.0
    /// What the VLM replies to each request.
    var reply: (VLM.Request) -> VLM.Reply = plainReply
    private(set) var now = 0.0
    /// Every event, with the time it happened.
    private(set) var events: [(t: Double, event: VLM.Event)] = []
    /// Every delivery, with the time its reply arrived.
    private(set) var deliveries: [(t: Double, delivery: VLM.Delivery)] = []
    private var pending: [(id: Int, due: Double, reply: VLM.Reply)] = []

    init(_ settings: VLM.Settings? = nil, graph: ProcedureGraph? = nil) throws {
        scheduler = try VLM.Scheduler(
            settings: settings ?? defaultVLMSettings(), graph: graph ?? storageGraph(), start: 0)
    }

    /// The calls sent, with the time each left.
    var sent: [(t: Double, request: VLM.Request)] {
        events.compactMap { entry in
            if case .send(let request) = entry.event { return (entry.t, request) }
            return nil
        }
    }

    /// The times at which calls of this reason left.
    func sendTimes(_ reason: VLM.Reason) -> [Double] { sent.filter { $0.request.reason == reason }.map(\.t) }

    /// The events other than sends, with their times.
    var notices: [(t: Double, event: VLM.Event)] {
        events.filter { entry in
            if case .send = entry.event { return false }
            return true
        }
    }

    mutating func record(_ new: [VLM.Event], at t: Double) {
        for event in new {
            events.append((t, event))
            if case .send(let request) = event { pending.append((request.id, t + latency, reply(request))) }
        }
    }

    /// Ticks every `step` seconds up to and including `end`.
    mutating func run(until end: Double, step: Double = 0.5) throws {
        let ticks = Int(((end - now) / step).rounded(.down))
        let start = now
        for i in 0...max(ticks, 0) {
            let t = start + Double(i) * step
            guard t <= end else { break }
            try advance(to: t)
        }
    }

    /// Delivers the replies due by `t`, then ticks at `t`.
    mutating func advance(to t: Double) throws {
        try deliver(upTo: t)
        record(try scheduler.tick(at: t), at: t)
    }

    /// Delivers the replies due by `t`, earliest first, each at the time it is due.
    mutating func deliver(upTo t: Double) throws {
        now = t
        while let index = pending.indices.filter({ pending[$0].due <= t }).min(by: { pending[$0].due < pending[$1].due }
        ) {
            let (id, due, reply) = pending.remove(at: index)
            let delivery = try scheduler.end(id, reply, at: due)
            deliveries.append((due, delivery))
            record(delivery.events, at: due)
        }
    }

    // Inputs at `t`, after the replies due by then and without a tick first, so that an input at
    // the moment a timer falls due comes before it.

    mutating func ask(_ subjects: [VLM.Subject], at t: Double) throws {
        try deliver(upTo: t)
        record(try scheduler.ask(subjects, at: t), at: t)
    }

    mutating func show(_ steps: [String], at t: Double) throws {
        try deliver(upTo: t)
        record(try scheduler.show(steps.map { StepID($0) }, at: t), at: t)
    }

    mutating func progress(at t: Double) throws {
        try deliver(upTo: t)
        record(try scheduler.progress(at: t), at: t)
    }

    mutating func retain(_ open: [Sequencer.Question], at t: Double) throws {
        try deliver(upTo: t)
        record(try scheduler.retain(open, at: t), at: t)
    }
}

/// The start times of calls that fall in the half-open span [from, from + length).
func starts(_ times: [Double], from: Double, length: Double) -> Int {
    times.filter { $0 >= from && $0 < from + length }.count
}
