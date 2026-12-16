import Foundation

/// The hazard rules as the trigger policy shows them (report 5.2.4, 5.9.1, 5.9.3).
///
/// A rule is read from S every run, with no VLM call: while it holds, its W5 and the W1 on its
/// part are shown. S is written only by the sequencer, which lets no change end a rule until the
/// VLM confirms it (5.8.4, invariant 5), so a warning ends only on that evidence. Nothing here
/// writes S or ends a warning: this type only keeps which reassembly exceptions stand.
///
/// The reassembly exception replaces the warning with a W4 reminder, under three conditions
/// (5.9.1). The sequencer checks the first: the rule's reassembly step is done as an expected or
/// recovery step (INC-35). This type adds the other two (INC-39):
/// - no step inside the device remains: every step whose target is inside is done, when the
///   exception step is done and at every run after;
/// - no hand or tool has touched a part inside since: a contact the gate sent (E) on a slot or a
///   part of an inside fact. A contact the sequencer handled in the same input as the exception
///   step, or earlier, came before it.
/// An exception is granted only when its step is done. Once withdrawn, it stays withdrawn until
/// that step is done again, so a W5 on screen never gives way to the reminder.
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
    /// The rules whose reassembly exception stands.
    public private(set) var excepted: Set<HazardRuleID> = []

    private let inside: Set<FactID>

    public init(graph: ProcedureGraph) {
        self.graph = graph
        inside = Set(graph.facts.filter { $0.inside == true }.map(\.id))
    }

    /// Follows the sequencer's reports since the last run, in order: a touch inside withdraws
    /// every exception, and a rule's reassembly step done grants its exception.
    public mutating func follow(_ reports: [Sequencer.Report]) {
        for report in reports {
            // Algorithm 3 runs on E before Algorithm 4 on Δ, so a report's contacts come first.
            if report.outcomes.contains(where: { $0.contact.map(touchesInside) ?? false }) {
                excepted.removeAll()
            }
            for rule in graph.hazardRules {
                if let step = rule.reassemblyException, report.completed.contains(step) {
                    excepted.insert(rule.id)
                }
            }
        }
    }

    /// Withdraws each exception whose step is no longer done as an expected or recovery step, or
    /// that has an inside step left.
    public mutating func check(_ sequencer: Sequencer) {
        for rule in graph.hazardRules where excepted.contains(rule.id) {
            let label = rule.reassemblyException.flatMap { sequencer.done[$0] }
            if !(label == .expected || label == .recoveryStep) || insideStepLeft(sequencer) {
                excepted.remove(rule.id)
            }
        }
    }

    /// The rule's status in S (5.9.1, 5.9.3).
    public func status(of rule: HazardRule, in sequencer: Sequencer) -> Status {
        guard sequencer.state.holds(rule.when) else { return .clear }
        let entries = rule.when.keys.sorted { $0.rawValue < $1.rawValue }.compactMap { sequencer.state[$0] }
        let product = entries.reduce(1.0) { $0 * ($1.known == .assumed ? 1 : $1.confidence) }
        if excepted.contains(rule.id) { return .reminder(confidence: product) }
        if entries.contains(where: { $0.known == .assumed }) { return .warning(confidence: nil) }
        return .warning(confidence: product)
    }

    /// A step inside the device that is not done (5.9.1).
    func insideStepLeft(_ sequencer: Sequencer) -> Bool {
        graph.steps.contains { inside.contains($0.target) && sequencer.done[$0.id] == nil }
    }

    /// A contact on the slot or the part of a fact inside the device. Edges are not parts.
    func touchesInside(_ contact: Gate.ContactEvent) -> Bool {
        regionFact(contact.region).map(inside.contains) ?? false
    }
}

/// The fact of a `slot:<fact>` or `part:<fact>` region (report 5.3.3), or nil for an edge.
func regionFact(_ region: String) -> FactID? {
    for prefix in ["slot:", "part:"] where region.hasPrefix(prefix) {
        return FactID(String(region.dropFirst(prefix.count)))
    }
    return nil
}
