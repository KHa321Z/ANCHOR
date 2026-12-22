import Foundation

// Report 5.7.2, Algorithm 5 (PlanRecovery): breadth-first search over the graph's steps,
// reversal steps included, from the state S to one where the broken preconditions U hold,
// at most L steps long, so the first path found is the shortest. Every step's
// preconditions are checked as the search goes, so a path never asks the user to break a
// hard rule. Readings the report leaves open are in the register as INC-38.

/// One step as the search and the fix check see it. A step of the graph has its identifier;
/// a step the VLM proposes in the fixed vocabulary has none (report 5.8.3).
struct Move: Hashable, Sendable {
    let id: StepID?
    let type: ActionType
    let target: FactID
    let pre: Condition
    let eff: Assignment

    init(_ step: Step) {
        id = step.id
        type = step.type
        target = step.target
        pre = step.pre
        eff = step.eff
    }

    init(type: ActionType, target: FactID, pre: Condition, eff: Assignment) {
        id = nil
        self.type = type
        self.target = target
        self.pre = pre
        self.eff = eff
    }
}

/// The part of the sequencer's record a path changes as it goes, read once from the
/// sequencer and never written back (invariant 1): S's values, the done flags the refit rule
/// and the pending list look at, and the pending entries still open. The sequencer updates
/// the done flags and `pending fixes` after every step (Table 5.7, 5.6.1), so the search does
/// too: without that, a path could refit the cover before a missing step, which the sequencer
/// refuses as a deletion (INC-12, INC-38).
struct Simulation: Sendable {
    struct Node: Hashable, Sendable {
        var values: [FactID: FactValue]
        /// The done flags that matter to the search: those set in the record, and the tracked
        /// steps the path has done.
        var done: Set<StepID>
        /// For each entry of the pending list, whether it is still open. An entry once resolved
        /// leaves the list (5.6.1).
        var open: [Bool]

        func holds(_ condition: Condition) -> Bool {
            condition.allSatisfy { fact, allowed in values[fact].map { allowed.contains($0) } ?? false }
        }
    }

    /// The graph's steps in plan order π: the order the search tries them in, so that between
    /// paths of the same length the one whose steps come first in the plan is found.
    let moves: [Move]
    let start: Node
    private let groupRank: [StepID: Int]
    private let pending: [Sequencer.PendingEntry]
    private let pendingFacts: [FactID]
    /// The steps whose done flag the search keeps: the steps the refit rule needs, and the skipped
    /// steps on the pending list. Keeping only these keeps nodes that differ in nothing else equal,
    /// so the search stays small.
    private let tracked: Set<StepID>
    /// The tracked steps whose done flag each step clears when it is done on a path (INC-41).
    private let clears: [StepID: Set<StepID>]

    init(_ sequencer: Sequencer) {
        let ordered = sequencer.inPlanOrder(sequencer.graph.steps)
        moves = ordered.map(Move.init)
        groupRank = Dictionary(
            ordered.map { ($0.id, sequencer.planOrder($0).0) }, uniquingKeysWith: { first, _ in first })
        pending = sequencer.pending
        pendingFacts = sequencer.graph.facts.filter { $0.kind == .pendingFixes }.map(\.id)
        var tracked = Set<StepID>()
        for refit in ordered where refit.type == .refitCover {
            let place = sequencer.planOrder(refit).0
            tracked.formUnion(ordered.filter { sequencer.planOrder($0).0 < place }.map(\.id))
        }
        for case .skipped(let id) in sequencer.pending { tracked.insert(id) }
        self.tracked = tracked
        clears = Dictionary(
            ordered.map { ($0.id, tracked.intersection(sequencer.laterSteps(reversedBy: $0.id))) },
            uniquingKeysWith: { first, _ in first })
        start = Node(
            values: sequencer.state.entries.mapValues(\.value), done: Set(sequencer.done.keys),
            open: Array(repeating: true, count: sequencer.pending.count))
    }

    /// Whether `move` may be done in `node`: every precondition holds, and refitting the cover
    /// has every step before it in π done (report 5.2.3; INC-12).
    func allows(_ move: Move, in node: Node) -> Bool {
        guard node.holds(move.pre) else { return false }
        guard move.type == .refitCover else { return true }
        let rank = move.id.flatMap { groupRank[$0] } ?? Int.max
        return moves.allSatisfy { other in
            guard let id = other.id, let otherRank = groupRank[id], otherRank < rank else { return true }
            return node.done.contains(id)
        }
    }

    /// `node` with eff(move) applied, then the record brought up to date as the sequencer does
    /// after a RECOVERY STEP: the step done, the later steps it reverses undone (INC-41), resolved
    /// pending entries removed, `pending fixes` set.
    func applying(_ move: Move, to node: Node) -> Node {
        var next = node
        for (fact, value) in move.eff { next.values[fact] = value }
        if let id = move.id {
            if tracked.contains(id) { next.done.insert(id) }
            next.done.subtract(clears[id] ?? [])
        }
        for index in pending.indices where next.open[index] {
            switch pending[index] {
            case .skipped(let id): if next.done.contains(id) { next.open[index] = false }
            case .fix(let condition): if next.holds(condition) { next.open[index] = false }
            }
        }
        let fixes: FactValue = next.open.contains(true) ? .outstanding : .noFixes
        for fact in pendingFacts { next.values[fact] = fixes }
        return next
    }

    /// `node` after each move in turn, or nil if one of them may not be done when it is reached.
    func walking(_ path: [Move], from node: Node) -> Node? {
        var node = node
        for move in path {
            guard allows(move, in: node) else { return nil }
            node = applying(move, to: node)
        }
        return node
    }

    /// Algorithm 5: the shortest path from `node` to one where `goal` holds, at most `limit`
    /// steps long, or nil if there is none. A goal that already holds gives the empty path.
    func path(from node: Node, limit: Int, until goal: (Node) -> Bool) -> [Move]? {
        var queue: [(node: Node, path: [Move])] = [(node, [])]
        var seen: Set<Node> = [node]
        var head = 0
        while head < queue.count {
            let (current, path) = queue[head]
            head += 1
            if goal(current) { return path }
            if path.count >= limit { continue }
            for move in moves where allows(move, in: current) {
                let next = applying(move, to: current)
                if seen.insert(next).inserted { queue.append((next, path + [move])) }
            }
        }
        return nil
    }
}
