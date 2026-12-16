import Foundation

/// A graph's elements by id and its steps by group, for the validator and for the code that
/// adds structure. Where an id is used twice, the first element counts; the validator
/// reports the second.
struct GraphIndex {
    let graph: ProcedureGraph
    let facts: [FactID: Fact]
    let stepIndex: [StepID: Int]
    /// The indexes of each group's steps, in the order of `steps`.
    let members: [Int: [Int]]

    init(_ graph: ProcedureGraph) {
        self.graph = graph
        var facts: [FactID: Fact] = [:]
        for fact in graph.facts where facts[fact.id] == nil { facts[fact.id] = fact }
        self.facts = facts
        var stepIndex: [StepID: Int] = [:]
        var members: [Int: [Int]] = [:]
        for (index, step) in graph.steps.enumerated() {
            if stepIndex[step.id] == nil { stepIndex[step.id] = index }
            members[step.group, default: []].append(index)
        }
        self.stepIndex = stepIndex
        self.members = members
    }

    func step(_ id: StepID) -> Step? { stepIndex[id].map { graph.steps[$0] } }

    /// The plan's groups in order, each once, with the indexes of their steps.
    var planGroups: [(group: Int, steps: [Int])] {
        var seen: Set<Int> = []
        return graph.plan.filter { seen.insert($0).inserted }.map { ($0, members[$0] ?? []) }
    }

    /// The starting state S0: each fact's starting value (report 5.2.1).
    var initialState: [FactID: FactValue] { facts.mapValues(\.initial) }

    /// Whether `fact` is in the graph and its kind allows every one of `values`, at least one
    /// (Table 5.3). The simulation skips anything else, which the validator reports as a
    /// reference or vocabulary error, so one mistake does not show up again as another.
    func usable(_ fact: FactID, _ values: [FactValue]) -> Bool {
        guard let kind = facts[fact]?.kind else { return false }
        return !values.isEmpty && values.allSatisfy(kind.allows)
    }
}

extension Dictionary where Key == FactID {
    /// The entries in order of fact id, so errors come out in the same order every time.
    var byFact: [(key: FactID, value: Value)] { sorted { $0.key.rawValue < $1.key.rawValue } }
}

/// Values as the messages write them: "attached or released".
func words(_ values: [FactValue]) -> String { values.map(\.rawValue).joined(separator: " or ") }
