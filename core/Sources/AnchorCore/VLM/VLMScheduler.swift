import Foundation

extension VLM {
    /// What the scheduler tells its caller to do, in order.
    public enum Event: Equatable, Sendable {
        /// Make this call now. The client (IOS-12) ends every call it makes with
        /// `Scheduler.end(_:_:at:)`, answered or not, within its timeout (6.7.4).
        case send(Request)
        /// The first stall: show the displayed step again with its widgets and a short reminder
        /// (W1, W3, W4). No call (5.7.3).
        case firstStall(steps: [StepID])
        /// The second stall: offer help (5.7.3). Its call is queued, or `reusing` names the heartbeat
        /// call whose answer stands in for it (`SecondStall.reuseHeartbeat`).
        case secondStall(steps: [StepID], reusing: Int?)
        /// No answer about these facts: ask the user to move the camera for a clearer view (W4).
        /// The question is asked again, with a new crop (5.8.4).
        case moveCamera(Sequencer.Question)
        /// No answer twice: ask the user to confirm the value with a tap (FR-07), which goes to
        /// `Sequencer.tap(.confirmValue(_:_:))`. Never for a hazard (5.8.4, invariant 5).
        case askTap(Sequencer.Question)
        /// A call of another reason got no answer. The scheduler does not ask it again (INC-40). For a
        /// recovery question, the caller passes it to `RecoveryPlanner.fix(unanswered:)`, which asks
        /// it once more or has the user pause (INC-38).
        case unanswered(Request)
    }

    /// A reply, once the scheduler has checked it.
    public struct Delivery: Equatable, Sendable {
        public enum Verdict: Equatable, Sendable {
            /// Answered within its allowed lists: the caller uses the reply.
            case accepted
            /// Inconclusive, timed out or refused (5.8.4).
            case noAnswer
            /// Answered outside its allowed lists, which counts as no answer (invariant 11).
            case outsideAllowedList(ReplyProblem)
            /// About a question the sequencer has closed meanwhile. Nothing is passed on: matched by
            /// fact, it could settle a newer question (INC-40).
            case questionClosed
        }

        public let request: Request
        public let verdict: Verdict
        /// For `Sequencer.answer(_:)`, in order: one answer for each fact the reply settles.
        public let answers: [Sequencer.Answer]
        public let events: [Event]
    }

    /// Input the scheduler refuses, before it changes anything.
    public enum InputError: Error, Equatable {
        /// Time is the session's monotonic clock, and never goes back.
        case timeWentBack(from: Double, to: Double)
        /// An end for a call that is not out.
        case notInFlight(Int)
    }

    /// When the VLM is called during a session (report 5.8): the heartbeat and the stall timer
    /// (5.8.2), the cooldown and the per-minute limit (5.8.5), the urgency order of waiting calls
    /// (5.8.5), and what a question does when no answer comes (5.8.4).
    ///
    /// A value type with no clock, randomness or I/O: every input passes the time, in seconds on the
    /// session's monotonic clock, and the same inputs give the same events (AGENTS.md Section 7).
    /// The caller, the app (IOS-12) or `anchor-replay` (CORE-09):
    /// - passes the sequencer's new questions to `ask` together, with any other subject, so that
    ///   those asked at one moment leave in urgency order;
    /// - after each input to the sequencer, passes its open questions to `retain`;
    /// - calls `show` when the displayed step changes, and `progress` when a change is confirmed;
    /// - calls `tick` as time passes, and `end` when a call ends, then gives `Delivery.answers` to
    ///   `Sequencer.answer(_:)`.
    public struct Scheduler: Sendable {
        public let settings: Settings
        /// The time of the last input.
        public private(set) var now: Double
        /// The calls waiting, in the order they will be made.
        public private(set) var queue: [Request] = []
        /// The calls out.
        public private(set) var inFlight: [Request] = []
        /// Questions the VLM could not settle twice, waiting for the user's tap (5.8.4).
        public private(set) var awaitingTap: [Sequencer.Question] = []
        public private(set) var stallTimer = StallTimer()
        public private(set) var heartbeat: HeartbeatTimer
        public private(set) var limiter: CallLimiter
        /// The sequencer's questions being asked, by id, with the facts still unsettled.
        private var open: [Int: Sequencer.Question] = [:]
        /// The last heartbeat answered within its allowed lists: its call and when it came.
        private var lastHeartbeat: (id: Int, at: Double)?
        private var lastID = 0
        private let facts: Set<FactID>
        private let steps: Set<StepID>
        private let durations: [StepID: Double]

        /// Starts at the session's start: the heartbeat runs from then.
        public init(settings: Settings, graph: ProcedureGraph, start: Double) {
            self.settings = settings
            now = start
            heartbeat = HeartbeatTimer(interval: settings.heartbeat, start: start)
            limiter = CallLimiter(settings: settings)
            facts = Set(graph.facts.map(\.id))
            steps = Set(graph.steps.map(\.id))
            durations = Dictionary(graph.steps.map { ($0.id, $0.expectedS) }, uniquingKeysWith: { first, _ in first })
        }

        // MARK: - Inputs

        /// Time passes.
        public mutating func tick(at t: Double) throws -> [Event] {
            let events = try advance(to: t)
            return events + settle()
        }

        /// Queues calls, all at once: VERIFY, hazard and fine-state questions from a sequencer
        /// report, a change to type, a missing recovery path, a user question. A question already
        /// being asked or waiting for a tap is not queued again, nor a second heartbeat or second
        /// stall call.
        public mutating func ask(_ subjects: [Subject], at t: Double) throws -> [Event] {
            let events = try advance(to: t)
            for subject in subjects { enqueue(subject) }
            return events + settle()
        }

        /// The displayed step changed: the stall timer restarts with its length, the longest
        /// expected duration among its actions (C1 `expected_s`), or `stall_timer` for an action the
        /// graph does not have (INC-40). No steps stops the timer. A second-stall call still waiting
        /// is dropped.
        public mutating func show(_ shown: [StepID], at t: Double) throws -> [Event] {
            let events = try advance(to: t)
            if shown != stallTimer.steps {
                let length = shown.map { durations[$0] ?? settings.stallTimer }.max() ?? settings.stallTimer
                stallTimer.show(shown, length: length, at: t)
                queue.removeAll { $0.reason == .secondStall }
            }
            return events + settle()
        }

        /// A change was confirmed: the stall timer restarts (5.7.3), and a second-stall call still
        /// waiting is dropped.
        public mutating func progress(at t: Double) throws -> [Event] {
            let events = try advance(to: t)
            stallTimer.restart(at: t)
            queue.removeAll { $0.reason == .secondStall }
            return events + settle()
        }

        /// The sequencer's open questions (`Sequencer.questions`). Any other question it was asked
        /// has been closed, by an answer or a tap: it leaves the queue and the taps awaited, and a
        /// reply to it still out is not passed on.
        public mutating func retain(_ questions: [Sequencer.Question], at t: Double) throws -> [Event] {
            let events = try advance(to: t)
            let kept = Set(questions.map(\.id))
            open = open.filter { kept.contains($0.key) }
            queue.removeAll { request in
                if case .facts(let asked) = request.subject { return !kept.contains(asked.id) }
                return false
            }
            awaitingTap.removeAll { !kept.contains($0.id) }
            return events + settle()
        }

        /// A call ended: answered, inconclusive, timed out or refused (5.8.4). The reply is checked
        /// against the call's allowed lists; one outside them counts as no answer (invariant 11).
        /// For a question about facts with facts left unsettled, the user is asked to move the
        /// camera and the question is asked again about those facts; a VERIFY or fine state asked
        /// twice goes to a tap instead, a hazard question never does.
        public mutating func end(_ id: Int, _ reply: Reply, at t: Double) throws -> Delivery {
            try check(t)
            guard let index = inFlight.firstIndex(where: { $0.id == id }) else { throw InputError.notInFlight(id) }
            var events = try advance(to: t)
            let request = inFlight.remove(at: index)
            limiter.ended(id, at: t)

            var verdict = Delivery.Verdict.accepted
            if reply.outcome != .answered {
                verdict = .noAnswer
            } else if let problem = reply.problem(for: request.subject, facts: facts, steps: steps) {
                verdict = .outsideAllowedList(problem)
            }
            var answers: [Sequencer.Answer] = []
            switch request.subject {
            case .facts(let asked):
                guard open[asked.id] != nil else {
                    verdict = .questionClosed
                    break
                }
                if verdict == .accepted { answers = reply.settling(asked) }
                let settled = Set(answers.map(\.fact))
                let rest = asked.asked.filter { !settled.contains($0.key) }
                guard !rest.isEmpty else {
                    open[asked.id] = nil
                    break
                }
                let unsettled = Sequencer.Question(id: asked.id, reason: asked.reason, asked: rest, step: asked.step)
                open[asked.id] = unsettled
                if asked.reason == .hazardClear || request.attempt < VLM.asksBeforeUser {
                    events.append(.moveCamera(unsettled))
                    add(.facts(unsettled), attempt: request.attempt + 1)
                } else {
                    events.append(.askTap(unsettled))
                    awaitingTap.append(unsettled)
                }
            default:
                if request.reason == .heartbeat, verdict == .accepted { lastHeartbeat = (request.id, t) }
                if verdict != .accepted { events.append(.unanswered(request)) }
            }
            events += settle()
            return Delivery(request: request, verdict: verdict, answers: answers, events: events)
        }

        // MARK: - Time

        private func check(_ t: Double) throws {
            guard t >= now else { throw InputError.timeWentBack(from: now, to: t) }
        }

        /// Moves time to `t` and fires the stalls due before it. One due exactly at `t` waits for
        /// `settle`, so that an input at `t` that restarts the timer comes first.
        private mutating func advance(to t: Double) throws -> [Event] {
            try check(t)
            now = t
            return stallTimer.fire(upTo: t, including: false).flatMap { handle($0) }
        }

        /// After an input: the stalls due now, the heartbeat, and every call that may start now, in
        /// urgency order.
        private mutating func settle() -> [Event] {
            var events = stallTimer.fire(upTo: now, including: true).flatMap { handle($0) }
            // A heartbeat that falls due while other calls wait is skipped: they restart it (5.8.5).
            if heartbeat.isDue(at: now), queue.isEmpty, inFlight.isEmpty { add(.heartbeat, attempt: 1) }
            while let next = queue.first, limiter.mayStart(at: now) {
                queue.removeFirst()
                limiter.started(next.id, at: now)
                inFlight.append(next)
                // Every call restarts the heartbeat (5.8.2), so one still queued is no longer due.
                heartbeat.restart(at: now)
                if next.reason != .heartbeat { queue.removeAll { $0.reason == .heartbeat } }
                events.append(.send(next))
            }
            return events
        }

        private mutating func handle(_ stall: StallTimer.Stall) -> [Event] {
            switch stall {
            case .first(let shown):
                return [.firstStall(steps: shown)]
            case .second(let shown, let since):
                if settings.secondStall == .reuseHeartbeat, let last = lastHeartbeat, last.at >= since {
                    return [.secondStall(steps: shown, reusing: last.id)]
                }
                enqueue(.secondStall(steps: shown))
                return [.secondStall(steps: shown, reusing: nil)]
            }
        }

        // MARK: - The queue

        private mutating func enqueue(_ subject: Subject) {
            switch subject {
            case .facts(let asked):
                guard open[asked.id] == nil else { return }
                open[asked.id] = asked
            case .heartbeat, .secondStall:
                guard !(queue + inFlight).contains(where: { $0.reason == subject.reason }) else { return }
            case .recovery(let question):
                // The planner counts a recovery question's attempts, no answers and rejected fixes
                // alike (`RecoveryPlanner.fix(unanswered:)`, INC-38): the request carries its count.
                add(subject, attempt: question.attempt)
                return
            case .user:
                break
            }
            add(subject, attempt: 1)
        }

        /// Puts a call behind every waiting call at least as urgent: urgency order, then first asked,
        /// first sent (5.8.5). A question asked again joins the end of its urgency.
        private mutating func add(_ subject: Subject, attempt: Int) {
            lastID += 1
            let request = Request(id: lastID, subject: subject, attempt: attempt)
            let index = queue.firstIndex { $0.urgency > request.urgency } ?? queue.endIndex
            queue.insert(request, at: index)
        }
    }
}
