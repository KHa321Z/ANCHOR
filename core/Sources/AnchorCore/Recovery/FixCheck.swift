import Foundation

// Report 5.8.4: the VLM's fixes are checked like everything else. A fix written as graph
// steps is simulated from the current state with their preconditions and effects; a fix
// that would break a hard rule is rejected and the VLM is asked once more. New steps are
// checked in the same way, and a fix that cannot be written as checkable steps is not shown:
// the user is asked to pause, and the case is logged. Readings left open are INC-38.

extension RecoveryPlanner {
    /// The fix for the VLM's answer to one of the planner's questions, once checked against the
    /// graph (5.8.4). The answer passes when every step can be read, each step's preconditions
    /// hold when it is reached (the refit rule included), and the fix does what was asked: for
    /// `off_graph`, a kind the question allows and every changed fact changed back; for
    /// `no_recovery_path`, the facts it was asked to restore. A passing answer to `off_graph`
    /// becomes a pending entry for an insertion and a fix shown now for a substitution (Table
    /// 5.8). A failing one asks the question once more, then gives up: the user pauses.
    public func fix(answering question: Question, with answer: ProposedFix, in sequencer: Sequencer) -> Fix {
        guard let typed = checked(answer, question, sequencer) else { return askedAgainOrPause(question) }
        if question.reason == .offGraph, typed.mistake == .insertion {
            // Harmless or risky, an insertion can wait until the cover goes back (Table 5.8).
            return .pending(typed.restores)
        }
        if question.reason == .noRecoveryPath, let recovery = typed.recovery { return .path(recovery) }
        return .typed(typed)
    }

    /// A question of the planner's that got no answer: timed out, inconclusive, refused, or
    /// answered outside its allowed lists (`VLM.Event.unanswered`). The scheduler does not ask it
    /// again by itself (INC-40). It counts like a rejected fix, on the question's own `attempt`:
    /// asked once more, then the user is asked to pause and the case is logged (5.8.4, INC-38).
    public func fix(unanswered question: Question) -> Fix {
        askedAgainOrPause(question)
    }

    /// The question asked once more, or, once it has been asked `VLM.asksBeforeUser` times, the
    /// user asked to pause (5.8.4).
    private func askedAgainOrPause(_ question: Question) -> Fix {
        question.attempt < VLM.asksBeforeUser ? .ask(question.again()) : .pause(question)
    }

    /// The answer as a checked fix, or nil if it fails the check.
    private func checked(_ answer: ProposedFix, _ question: Question, _ sequencer: Sequencer) -> TypedFix? {
        let mistake: Sequencer.MistakeKind?
        switch question.reason {
        case .offGraph:
            guard let kind = answer.mistake, question.kinds.contains(kind) else { return nil }
            mistake = kind
        case .noRecoveryPath:
            mistake = nil
        default:
            // Not one of the planner's reasons (`Question.reasons`): nothing to check it against.
            return nil
        }
        let moves = answer.steps.map { move(for: $0, sequencer) }
        guard !moves.isEmpty, moves.allSatisfy({ $0 != nil }) else { return nil }
        let path = moves.compactMap { $0 }
        let simulation = Simulation(sequencer)
        guard let end = simulation.walking(path, from: simulation.start) else { return nil }

        let restores: Condition
        switch question.reason {
        case .offGraph:
            // Every change no step explained is changed back: the part goes back where it was.
            var back: Condition = [:]
            for (fact, value) in question.changed {
                guard let now = end.values[fact], now != value else { return nil }
                back[fact] = [now]
            }
            restores = back
        case .noRecoveryPath:
            guard end.holds(question.restores) else { return nil }
            restores = question.restores
        default:
            return nil
        }
        let steps = path.map { $0.id.map(FixStep.graph) ?? .new($0.type, target: $0.target) }
        let ids = path.compactMap(\.id)
        let recovery = ids.count == path.count ? Sequencer.Recovery(path: ids, restores: restores) : nil
        return TypedFix(mistake: mistake, steps: steps, restores: restores, recovery: recovery)
    }

    /// A step of the answer as the search sees it. A graph step by its identifier; a new step from
    /// its action type: the type's starting value on the target as its precondition and the
    /// type's end value as its effect (report 5.2.2, Table 5.4), with *battery connector
    /// unplugged* when the target is inside the device (report 5.3.2, invariant 3). A new step
    /// that is a graph step's type on that step's target is that graph step. Nil when the step
    /// names nothing in the graph, or a type that cannot act on its target's kind.
    private func move(for step: FixStep, _ sequencer: Sequencer) -> Move? {
        switch step {
        case .graph(let id):
            return sequencer.step(id).map(Move.init)
        case .new(let type, let target):
            guard let fact = sequencer.facts[target], fact.kind == type.change.kind else { return nil }
            if let known = sequencer.inPlanOrder(sequencer.graph.steps).first(where: {
                $0.type == type && $0.target == target
            }) {
                return Move(known)
            }
            var pre: Condition = [target: type.change.from]
            if fact.inside == true, let battery = StandardStructure.battery(sequencer.graph), battery != target {
                pre[battery] = [.unplugged]
            }
            return Move(type: type, target: target, pre: pre, eff: [target: type.change.to])
        }
    }
}
