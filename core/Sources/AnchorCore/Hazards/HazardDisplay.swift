import Foundation

/// The hazard rules as the trigger policy shows them (report 5.2.4, 5.9.1, 5.9.3).
///
/// A rule is read from S every run, with no VLM call: while it holds, its W5 and the W1 on its
/// part are shown. S is written only by the sequencer, which lets no change end a rule until the
/// VLM confirms it (5.8.4, invariant 5), so a warning ends only on that evidence. Nothing here
/// writes anything: this type only reads the sequencer.
///
/// The reassembly exception replaces the warning with a W4 reminder, under three conditions
/// (5.9.1), all kept by the sequencer, the one writer (`Sequencer.excepted(_:)`, INC-35, INC-39):
/// - the rule's reassembly step is done as an expected or recovery step, or as SKIPPED with only
///   access steps left at that moment (INC-46);
/// - no step inside the device remains: every step whose target is inside is done;
/// - no hand or tool touches a part inside, now or since that step was done: a contact the gate
///   sent (E) on a slot or a part of an inside fact. A contact sent in the same gate output as the
///   step, or before, came before it (Algorithm 3 runs on E before Algorithm 4 on Δ), but holds
///   the exception back while it is live, until the gate reports it ended.
/// A touch after the step, or a change inside labelled OUT OF ORDER or OFF GRAPH (INC-46), withdraws the exception until the step is done again, so the W5 it
/// brings back never gives way to the reminder; and while the exception does not stand, a change
/// that would end the rule waits for the VLM.
public struct HazardDisplay: Equatable, Sendable {
    /// What a rule shows now.
    public enum Status: Equatable, Sendable {
        /// The rule does not hold.
        case clear
        /// W5 and its W1, with p, the product of the confidences of the rule's facts, or nil for a
        /// safety override: the rule holds on an assumed value (5.9.3).
        case warning(confidence: Double?)
        /// The reassembly exception: a W4 reminder instead, with the same product.
        case reminder(confidence: Double)
    }

    public let graph: ProcedureGraph

    public init(graph: ProcedureGraph) {
        self.graph = graph
    }

    /// The rule's status in S (5.9.1, 5.9.3).
    public func status(of rule: HazardRule, in sequencer: Sequencer) -> Status {
        guard sequencer.state.holds(rule.when) else { return .clear }
        let entries = rule.when.keys.sorted { $0.rawValue < $1.rawValue }.compactMap { sequencer.state[$0] }
        let product = entries.reduce(1.0) { $0 * ($1.known == .assumed ? 1 : $1.confidence) }
        if sequencer.excepted(rule) { return .reminder(confidence: product) }
        if entries.contains(where: { $0.known == .assumed }) { return .warning(confidence: nil) }
        return .warning(confidence: product)
    }
}

/// The fact of a `slot:<fact>` or `part:<fact>` region (report 5.3.3), or nil for an edge.
func regionFact(_ region: String) -> FactID? {
    for prefix in ["slot:", "part:"] where region.hasPrefix(prefix) {
        return FactID(String(region.dropFirst(prefix.count)))
    }
    return nil
}
