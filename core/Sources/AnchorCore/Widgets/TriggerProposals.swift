import Foundation

// Step 1 of the trigger policy (report 6.6.1): the proposals, from the events of Table 5.13, each
// with its class, anchor (Table 5.14) and confidence p (Table 5.11). The rest of the run is in
// TriggerPolicy.swift.

extension TriggerPolicy {
    /// One proposal on its way to the screen.
    struct Candidate: Equatable, Sendable {
        var id: String
        var origin: WidgetCommand.Origin
        var step: StepID?
        var anchor: WidgetCommand.Anchor
        var targets: [FactID] = []
        var face: Face?
        /// p, or nil for a safety override (5.9.3).
        var confidence: Double?
        var forHazard: String?
        var content: WidgetCommand.Content
        /// Shown as new even if on screen: the first-stall reminder (6.6.1 step 3).
        var forceNew = false

        var widgetClass: WidgetClass { content.widgetClass }

        /// Invariant 8 and 6.6.1 step 4: W5, W6, W3, W1, W2, W4. A hazard's W1 ranks with its W5.
        var rank: Int {
            if forHazard != nil { return 0 }
            switch widgetClass {
            case .w5: return 0
            case .w6: return 1
            case .w3: return 2
            case .w1: return 3
            case .w2: return 4
            case .w4: return 5
            }
        }
    }

    // MARK: - Hazard rules (5.9.1, Table 5.13)

    /// While a rule holds: its W5 and the W1 on its part, or, under the reassembly exception, a W4
    /// reminder to do the next step, such as refitting the cover.
    func hazardProposals(_ sequencer: Sequencer) -> [Candidate] {
        graph.hazardRules.flatMap { rule -> [Candidate] in
            let id = "hazard.\(rule.id.rawValue)"
            switch hazards.status(of: rule, in: sequencer) {
            case .clear:
                return []
            case .warning(let p):
                let banner = WidgetCommand.Hazard(text: WidgetText.clip(rule.text), rule: rule.id, part: rule.part)
                let highlight = WidgetCommand.Highlight(shape: shape([rule.part]))
                return [
                    Candidate(
                        id: id, origin: .hazardRule, anchor: .screen, confidence: p, content: .hazard(banner)),
                    Candidate(
                        id: "\(id).W1", origin: .hazardRule, anchor: .part, targets: [rule.part], confidence: p,
                        forHazard: id, content: .highlight(highlight)),
                ]
            case .reminder(let p):
                let next = sequencer.next.first.flatMap { steps[$0] }
                let text = WidgetText.clip(next?.text ?? rule.text)
                return [
                    Candidate(
                        id: "\(id).reminder", origin: .reassemblyException, step: next?.id, anchor: .face,
                        face: face(of: next?.target, sequencer), confidence: p,
                        content: .information(WidgetCommand.Information(kind: .reminder, text: text)))
                ]
            }
        }
    }

    /// A step's own hazard note, as a W5 while the step is under way (5.9.1): from its allowed
    /// start, with that contact's confidence, or, for a step started by a tap, while it is current,
    /// with confidence 1 (ADR-BOOT-03-widget-commands, INC-10). Never an override.
    func noteProposals(_ current: Step?) -> [Candidate] {
        guard let current, let note = current.hazard, !note.isEmpty else { return [] }
        let p: Double
        if current.engagementCue == nil {
            p = 1
        } else if let underWay, underWay.step == current.id {
            p = underWay.confidence
        } else {
            return []
        }
        let content = WidgetCommand.Hazard(text: WidgetText.clip(note), part: current.target)
        return [
            Candidate(
                id: "\(current.id.rawValue).note", origin: .stepNote, step: current.id, anchor: .screen,
                confidence: p, content: .hazard(content))
        ]
    }

    // MARK: - The sequencer's warnings (Table 5.13)

    /// A W6 for each standing warning; for a wrong tool, also the W3 of the tool the step needs.
    /// p is the product of the confidences in S of the facts involved, the broken preconditions
    /// and, for a finished change, the step's effects, and of the contact (Table 5.11).
    func warningProposals(_ sequencer: Sequencer, _ events: Events) -> [Candidate] {
        sequencer.warnings.flatMap { warning -> [Candidate] in
            let step = warning.step.flatMap { steps[$0] }
            let candidates = warning.candidates.compactMap { steps[$0] }
            var involved = Set(warning.unmet.keys)
            if warning.label == .outOfOrder, let step { involved.formUnion(step.eff.keys) }
            let p =
                involved.sortedByID().reduce(1.0) { $0 * confidence(of: $1, sequencer) }
                * (warning.contact?.confidence ?? 1)
            let fix =
                events.fixes[warning.id] ?? sequencer.recovery?.path
                ?? (warning.label == .outOfOrderAttempt && warning.missing.isEmpty
                    ? establishing(warning.unmet, sequencer) : warning.missing)
            let damage = warning.label == .outOfOrder ? step.map { [$0.target] } : nil
            let text = WidgetText.corrective(
                warning.label, fix: fix.compactMap { steps[$0]?.text },
                damage: damage?.compactMap { name(of: $0) } ?? [])
            let id = "warning.\(warning.id)"
            let content = WidgetCommand.Corrective(
                label: warning.label, mistake: warning.mistake, text: text, fix: fix, checkDamage: damage)
            var proposals = [
                Candidate(
                    id: id, origin: .sequencer, step: step?.id ?? candidates.first?.id, anchor: .face,
                    face: face(of: step?.target ?? candidates.first?.target, sequencer), confidence: p,
                    content: .corrective(content))
            ]
            let expected = expected(sequencer)
            if warning.label == .wrongExecution, case .tool(let seen)? = warning.contact?.object,
                let right = candidates.first(where: { $0.tool != nil && expected.contains($0.id) })
                    ?? candidates.first(where: { $0.tool != nil }),
                let tool = right.tool
            {
                let content = WidgetCommand.Tool(tool: tool, bit: bit(for: right), wrongTool: ClassName(seen))
                proposals.append(
                    Candidate(
                        id: "\(id).W3", origin: .sequencer, step: right.id, anchor: .part, targets: [right.target],
                        confidence: p, content: .tool(content)))
            }
            return proposals
        }
    }

    // MARK: - The VLM's latest answer (Table 5.13)

    /// Each widget the answer proposes, with its stated confidence, anchored by its class.
    func answerProposals(_ events: Events, _ sequencer: Sequencer) -> [Candidate] {
        events.answer.enumerated().map { index, proposal in
            let anchor: WidgetCommand.Anchor
            switch proposal.content.widgetClass {
            case .w1, .w3: anchor = .part
            case .w2: anchor = proposal.targets.isEmpty ? .screen : .part
            case .w4, .w6: anchor = .face
            case .w5: anchor = .screen
            }
            return Candidate(
                id: "vlm.\(proposal.answer).\(index)", origin: .vlm, step: proposal.step, anchor: anchor,
                targets: anchor == .part ? proposal.targets : [],
                face: anchor == .face ? face(of: proposal.targets.first, sequencer) : nil,
                confidence: proposal.confidence, content: proposal.content)
        }
    }

    // MARK: - Questions the VLM could not settle (5.8.4)

    /// A W4 for each question the user is asked to help with: move the camera, then, for a question
    /// asked twice, confirm with a tap. It names the facts still unsettled, but not `pending fixes`,
    /// the sequencer's own record, which cannot be seen on the device. The request is about the
    /// sequencer's own open question, so p is 1, like the pending list's (INC-39, INC-43).
    func requestProposals(_ sequencer: Sequencer) -> [Candidate] {
        sequencer.inquiries.compactMap { inquiry in
            let question = inquiry.question
            let unsettled = question.asked.filter {
                inquiry.answers[$0.key] == nil && facts[$0.key]?.kind != .pendingFixes
            }
            guard let request = requests[question.id], !unsettled.isEmpty else { return nil }
            let asked = unsettled.keys.sortedByID()
            let text: String
            switch request {
            case .camera: text = WidgetText.moveCamera(asked.map { name(of: $0) })
            case .tap: text = WidgetText.askTap(asked.map { (name(of: $0), unsettled[$0] ?? []) })
            }
            return Candidate(
                id: "question.\(question.id).\(request.rawValue)", origin: .sequencer, step: question.step,
                anchor: .face, face: face(of: asked.first, sequencer), confidence: 1,
                content: .information(WidgetCommand.Information(kind: .reminder, text: text)))
        }
    }

    // MARK: - The second stall (5.7.3)

    /// 5.7.3 (a), for a cover the user has tried to pry and that has not come off: a W4 with the
    /// facts its step waits for that only a tap confirmed or that were inferred, to be checked
    /// again. The step's preconditions hold, so every fastener in the way is out or loosened. What
    /// the VLM finds (b) comes as its answer. For any other step the report names no widget (INC-43).
    func secondStallProposals(_ current: Step?, _ sequencer: Sequencer) -> [Candidate] {
        guard let current, secondStall != nil, triedPry == current.id, sequencer.unmet(current).isEmpty else {
            return []
        }
        let unseen = current.pre.keys.sortedByID().filter { fact in
            guard fact != current.target, let entry = sequencer.state[fact] else { return false }
            return entry.known == .inferred || entry.sources == ["tap"]
        }
        guard !unseen.isEmpty else { return [] }
        let text = WidgetText.checkAgain(
            unseen.compactMap { fact in
                sequencer.state[fact].map { (name(of: fact), $0.value) }
            })
        return [
            Candidate(
                id: "\(current.id.rawValue).check", origin: .sequencer, step: current.id, anchor: .face,
                face: face(of: current.target, sequencer), confidence: 1,
                content: .information(WidgetCommand.Information(kind: .reminder, text: text)))
        ]
    }

    // MARK: - The current step (Table 5.13)

    /// The current step's W1, W2, W3 and W4, as its action type's widgets list them, with p the
    /// confidence of its target's reading. The markers of the displayed step are one W1 on every
    /// target of its group, with ticks on those done (6.6.1 step 5, INC-08); the W4 gives the step's
    /// text. At the first stall, its W1, W3 and W4 are shown again as new (5.7.3).
    func stepProposals(_ current: Step?, _ sequencer: Sequencer, stalled: Bool) -> [Candidate] {
        guard let current else { return [] }
        let p = confidence(of: current.target, sequencer)
        let origin: WidgetCommand.Origin = stalled ? .stall : .step
        let group = "group\(current.group)"
        var proposals: [Candidate] = []
        if current.widgets.contains(.w3), let tool = current.tool, isPart(current.target) {
            proposals.append(
                Candidate(
                    id: "\(current.id.rawValue).W3", origin: origin, step: current.id, anchor: .part,
                    targets: [current.target], confidence: p,
                    content: .tool(WidgetCommand.Tool(tool: tool, bit: bit(for: current))), forceNew: stalled))
        }
        if current.widgets.contains(.w1) {
            let marked = graph.steps.filter {
                $0.group == current.group && $0.widgets.contains(.w1) && isPart($0.target)
            }
            let targets = unique(marked.map(\.target))
            let done = unique(marked.filter { sequencer.done[$0.id] != nil }.map(\.target))
            if !targets.isEmpty {
                proposals.append(
                    Candidate(
                        id: "\(group).W1", origin: origin, step: current.id, anchor: .part, targets: targets,
                        confidence: p, content: .highlight(WidgetCommand.Highlight(shape: shape(targets), done: done)),
                        forceNew: stalled))
            }
        }
        if current.widgets.contains(.w2), let first = current.motionSpec.first, let asset = motionAssets[first.kind] {
            // A step that turns its part in place has no end position to outline (Table 5.12).
            let endCue = !current.completionCue.isEmpty && !current.motionSpec.contains { $0.kind == .rotate }
            let part = isPart(current.target)
            proposals.append(
                Candidate(
                    id: "\(current.id.rawValue).W2", origin: .step, step: current.id, anchor: part ? .part : .screen,
                    targets: part ? [current.target] : [], confidence: p,
                    content: .movement(WidgetCommand.Movement(motion: current.motionSpec, asset: asset, endCue: endCue))
                ))
        }
        if current.widgets.contains(.w4) {
            proposals.append(
                Candidate(
                    id: "\(group).W4", origin: origin, step: current.id, anchor: .face,
                    face: face(of: current.target, sequencer), confidence: p,
                    content: .information(WidgetCommand.Information(kind: .step, text: WidgetText.clip(current.text))),
                    forceNew: stalled))
        }
        return proposals
    }

    // MARK: - The pending list (Table 5.13)

    /// A W4 with the pending list while it is not empty: the skipped steps and the facts of the
    /// deferred fixes (5.6.1). The list is the sequencer's own record, so p is 1 (INC-39).
    func pendingProposals(_ sequencer: Sequencer) -> [Candidate] {
        guard !sequencer.pending.isEmpty else { return [] }
        var ids: [String] = []
        var texts: [String] = []
        for entry in sequencer.pending {
            switch entry {
            case .skipped(let id):
                ids.append(id.rawValue)
                if let text = steps[id]?.text { texts.append(text) }
            case .fix(let condition):
                ids += condition.keys.sortedByID().map(\.rawValue)
            }
        }
        let content = WidgetCommand.Information(kind: .pending, text: WidgetText.pending(texts), pending: unique(ids))
        return [
            Candidate(
                id: "pending.W4", origin: .sequencer, anchor: .face, face: face(of: nil, sequencer), confidence: 1,
                content: .information(content))
        ]
    }

    // MARK: - Helpers

    /// The confidence of a fact's entry in S; a starting value has 1 (5.9.3).
    func confidence(of fact: FactID, _ sequencer: Sequencer) -> Double {
        sequencer.state[fact]?.confidence ?? 1
    }

    /// A fact a widget can be drawn on: a part, not a session fact such as power or orientation.
    func isPart(_ fact: FactID) -> Bool {
        guard let kind = facts[fact]?.kind else { return false }
        return ![.power, .orientation, .pendingFixes, .replacement].contains(kind)
    }

    /// Rings on screws (INC-08); an outline on anything else, until segmentation gives a mask.
    func shape(_ targets: [FactID]) -> WidgetCommand.Highlight.Shape {
        targets.allSatisfy { facts[$0]?.kind == .fastener } ? .ring : .outline
    }

    /// The screwdriver bit of a step on a fastener, from its fastener group (C1).
    func bit(for step: Step) -> String? {
        guard let group = facts[step.target]?.fastener else { return nil }
        return graph.fasteners.first { $0.id == group }?.bit
    }

    /// The face a widget on the device is drawn on: the fact's own, from the layout or because it
    /// is inside; otherwise the inside while a cover is off, else the underside (Table 5.14).
    func face(of fact: FactID?, _ sequencer: Sequencer) -> Face {
        if let fact {
            if let entry = graph.layout.first(where: { $0.fact == fact }) { return entry.face }
            if facts[fact]?.inside == true { return .inside }
        }
        let open = graph.facts.contains { $0.kind == .cover && sequencer.state[$0.id]?.value == .removed }
        return open ? .inside : .underside
    }

    func name(of fact: FactID) -> String { facts[fact]?.name ?? fact.rawValue.replacingOccurrences(of: "_", with: " ") }

    /// Table 5.13's "do U first" before the planner's path is given: the steps not done whose
    /// effects make a broken precondition hold, in graph order.
    func establishing(_ unmet: Condition, _ sequencer: Sequencer) -> [StepID] {
        graph.steps.filter { step in
            sequencer.done[step.id] == nil
                && step.eff.contains { fact, value in unmet[fact]?.contains(value) ?? false }
        }.map(\.id)
    }

    func unique<T: Hashable>(_ items: [T]) -> [T] {
        var seen = Set<T>()
        return items.filter { seen.insert($0).inserted }
    }
}

/// The few words the policy writes itself: the corrective card, the pending list, the requests
/// about a question and the second stall's check. Everything else is the graph's own text (report
/// 5.10.2). C10 allows 240 characters; C1 sets no limit, so a longer text is cut (INC-39).
enum WidgetText {
    static let limit = 240  // allow-literal: C10's maxLength for text, not a tunable value

    static func corrective(_ label: Sequencer.Label, fix: [String], damage: [String]) -> String {
        switch label {
        case .outOfOrderAttempt:
            return fix.isEmpty ? "Stop: this step cannot be done yet." : join("Stop. First:", fix)
        case .outOfOrder:
            let check = damage.isEmpty ? "Check for damage." : "Check the \(damage.joined(separator: ", ")) for damage."
            return fix.isEmpty ? join("Done out of order.", [check]) : join("Done out of order. \(check) Then:", fix)
        case .wrongExecution:
            return "Wrong tool for this step."
        default:
            return join("Stop: check this step.", fix)
        }
    }

    static func pending(_ texts: [String]) -> String {
        texts.isEmpty ? "A fix is still to do before the device is closed." : join("Still to do:", texts)
    }

    static func moveCamera(_ names: [String]) -> String {
        list(names) { "Move the camera for a clearer view of: " + $0.map { "\($0)." }.joined(separator: " ") }
    }

    static func askTap(_ asked: [(name: String, values: [FactValue])]) -> String {
        list(asked) { shown in
            "The camera cannot confirm this. Check it, then confirm with a tap: "
                + shown.map { "\($0.name) is \($0.values.map(words).joined(separator: " or "))." }
                .joined(separator: " ")
        }
    }

    /// The facts to check, each value named once.
    static func checkAgain(_ facts: [(name: String, value: FactValue)]) -> String {
        list(facts) { shown in
            var values: [FactValue] = []
            for fact in shown where !values.contains(fact.value) { values.append(fact.value) }
            let groups = values.map { value in
                let names = shown.filter { $0.value == value }.map(\.name).joined(separator: "; ")
                return "\(words(value).prefix(1).uppercased())\(words(value).dropFirst()): \(names)."
            }
            return "Still stuck? First check these. " + groups.joined(separator: " ")
        }
    }

    /// A text on as many of the items as fit, which says how many more there are: a list cut in
    /// silence would read as complete. The first item is cut if it alone is too long.
    private static func list<Item>(_ items: [Item], _ text: (ArraySlice<Item>) -> String) -> String {
        for shown in stride(from: items.count, to: 0, by: -1) {
            let rest = shown < items.count ? " And \(items.count - shown) more." : ""
            let room = limit - rest.unicodeScalars.count
            let out = text(items.prefix(shown))
            if shown == 1 || out.unicodeScalars.count <= room { return clip(out, to: room) + rest }
        }
        return clip(text([]))
    }

    private static func words(_ value: FactValue) -> String {
        value == .loosened ? "fully loose" : value.rawValue.replacingOccurrences(of: "_", with: " ")
    }

    /// A lead and as many whole texts after it as fit; the first text is cut if it alone is too long.
    static func join(_ lead: String, _ texts: [String]) -> String {
        var out = lead
        for text in texts {
            let next = "\(out) \(text)"
            if next.unicodeScalars.count > limit { return out == lead ? clip(next) : out }
            out = next
        }
        return out
    }

    /// A text cut to C10's limit, with an ellipsis where it was cut.
    static func clip(_ text: String, to limit: Int = limit) -> String {
        guard text.unicodeScalars.count > limit else { return text }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.prefix(limit - 1))
        return String(scalars) + "…"
    }
}
