import Foundation

/// The gate: decides which observations are clear and lasting enough to pass on to the
/// sequencer (report Section 5.5, Algorithm 2).
///
/// Each frame it sends changes Δ, confirmations Γ, contacts E, the unseen facts Unk and the
/// ambiguous facts. It reads the state S but never writes it: only the sequencer does
/// (invariant 1). Taps do not pass through it (5.5).
///
/// - Runs are measured in seconds, not frames, so the gate behaves the same at any frame rate.
///   A change counts only once it has been clear for `t_conf` (invariant 9).
/// - Time comes only from each frame's `t`. The gate has no clock, randomness or I/O, so the
///   same frames give the same outputs.
/// - A frame skipped by the change check repeats the last processed frame's registration,
///   readings and contacts, and its time still advances every run (5.5.1).
/// - When registration is not trusted, or no frame has been processed yet, no fact is read:
///   every fact is in Unk and every run ends, whatever `core.unknown_frame` says (5.5.2,
///   invariant 10; INC-33).
public struct Gate: Sendable {
    public let settings: Settings
    private var runs: [FactID: Run] = [:]
    private var clarity: [FactID: Clarity] = [:]
    private var touches: [TouchKey: Touch] = [:]
    private var lastObservation: Observation?
    private var lastTime: Double?

    public init(settings: Settings) {
        self.settings = settings
    }

    /// Algorithm 2 for one frame.
    ///
    /// - Parameters:
    ///   - state: the sequencer's state S, read only.
    ///   - waiting: facts waiting for the VLM's answer. The gate leaves them alone and reports them
    ///     in Unk (5.5.2).
    public mutating func step(_ frame: Frame, state: [FactID: Recorded], waiting: Set<FactID> = []) throws -> Output {
        guard frame.t.isFinite, frame.t >= 0 else { throw StepError.badTime(frame.t) }
        if let last = lastTime, frame.t < last { throw StepError.timeWentBack(previous: last, now: frame.t) }
        lastTime = frame.t
        if let observation = frame.observation { lastObservation = observation }

        var out = Output()
        var unknown = waiting
        let seen = lastObservation
        if let seen, seen.registrationTrusted {
            readFacts(seen.readings, at: frame.t, state: state, waiting: waiting, unknown: &unknown, out: &out)
        } else {
            unknown.formUnion(state.keys)
            unknown.formUnion(seen?.readings.map(\.fact) ?? [])
            runs.removeAll()
            clarity = clarity.mapValues { $0.interrupted() }
        }
        readContacts(seen?.contacts ?? [], trusted: seen?.registrationTrusted ?? false, at: frame.t, out: &out)
        out.unknown = unknown.sorted()
        return out
    }

    /// A clear reading agrees with the recorded value when they are equal, or when a screw head is
    /// seen in a slot recorded as `loosened`, since a captive screw never leaves its hole
    /// (5.5.2, 5.4.5; D20). An agreeing reading of an observed value sends nothing; of an assumed
    /// or inferred one, `core.unobserved_agreement` decides (INC-33).
    static func agrees(observed: Value, recorded: Value) -> Bool {
        observed == recorded || (observed == Vocabulary.present && recorded == Vocabulary.loosened)
    }

    /// Value words from C2. Once CORE-01's `FactValue` is on `main`, these become its raw values
    /// (notes/CORE-03.md, Follow-ups proposed).
    private enum Vocabulary {
        static let present: Value = "present"
        static let loosened: Value = "loosened"
    }

    // MARK: - Facts (5.5.2)

    private mutating func readFacts(
        _ readings: [Reading], at t: Double, state: [FactID: Recorded], waiting: Set<FactID>,
        unknown: inout Set<FactID>, out: inout Output
    ) {
        var read = Set<FactID>()
        for reading in readings where !waiting.contains(reading.fact) {
            let k = reading.fact
            read.insert(k)
            guard let clear = observe(reading, at: t, out: &out) else {
                unknown.insert(k)
                interruptRun(k)
                continue
            }
            let (obs, score) = clear
            let recorded = state[k]
            if let recorded, Gate.agrees(observed: obs, recorded: recorded.value),
                recorded.known == .observed
                    || (obs != recorded.value && settings.unobservedAgreement == .endsRun)
            {
                // Nothing to send: the value is already observed, or the reading agrees with an
                // assumed or inferred `loosened` that the camera cannot confirm (5.4.5; INC-33).
                runs[k] = nil
                continue
            }
            var run = runs[k].flatMap { $0.candidate == obs ? $0 : nil } ?? Run(candidate: obs)
            run.addClearFrame(at: t, score: score, sources: reading.sources)
            if !run.sent, run.clearTime(at: t) >= settings.tConf {
                run.sent = true
                let update = FactUpdate(
                    fact: k, value: obs, confidence: run.scoreSum / Double(run.frames), sources: run.sources.sorted()
                )
                if obs == recorded?.value { out.confirmations.append(update) } else { out.changes.append(update) }
            }
            runs[k] = run
        }
        // A fact not read in this frame, or a waiting fact whose run has not been sent, is not
        // seen clearly now, so its run is interrupted like an unknown frame's. Otherwise a run
        // could reach t_conf while unread and be sent on one frame (invariant 9; INC-33).
        // A waiting fact's sent run is left alone, so the same change is never sent twice (5.5.2).
        for (k, run) in runs where !read.contains(k) && !(waiting.contains(k) && run.sent) {
            interruptRun(k)
        }
        for k in clarity.keys where !read.contains(k) {
            clarity[k] = clarity[k]?.interrupted()
        }
    }

    /// This frame's reading of one fact: a clear value and its score, or nil for unknown.
    /// Also reports the fact once as ambiguous when it stays unclear, uncovered, for `t_conf`.
    private mutating func observe(_ reading: Reading, at t: Double, out: inout Output) -> (Value, Double)? {
        let k = reading.fact
        var c = clarity[k] ?? Clarity()
        defer { clarity[k] = c }
        // Covered: a hand mask or tool box hides at least occ_share of the part.
        guard reading.hidden < settings.occShare else {
            c = c.interrupted()
            return nil
        }
        // Clear: one value scores at least c_high and every other value below c_low. Two
        // thresholds make a score flickering around one threshold read as unknown.
        let high = reading.scores.filter { $0.value >= settings.cHigh }
        if high.count == 1, let best = high.first,
            reading.scores.allSatisfy({ $0.key == best.key || $0.value < settings.cLow })
        {
            c = Clarity()
            return (best.key, best.value)
        }
        let since = c.unclearSince ?? t
        c.unclearSince = since
        if !c.reported, t - since >= settings.tConf {
            c.reported = true
            out.ambiguous.append(k)
        }
        return nil
    }

    /// An unknown frame ends the run, or pauses it, as `core.unknown_frame` says (INC-11).
    private mutating func interruptRun(_ k: FactID) {
        switch settings.unknownFrame {
        case .endsRun: runs[k] = nil
        case .pausesRun: runs[k]?.pause()
        }
    }

    /// The candidate value of one fact and how long it has been clearly seen.
    private struct Run: Sendable {
        let candidate: Value
        /// Clear time of earlier segments, before a pause. Always 0 under `ends_run`.
        var banked: Double = 0
        /// When the current unbroken segment began: since[k] in Algorithm 2. nil while paused.
        var segmentStart: Double?
        var lastClear: Double = 0
        var scoreSum: Double = 0
        var frames = 0
        var sources = Set<String>()
        var sent = false

        init(candidate: Value) {
            self.candidate = candidate
        }

        mutating func addClearFrame(at t: Double, score: Double, sources: [String]) {
            if segmentStart == nil { segmentStart = t }
            lastClear = t
            scoreSum += score
            frames += 1
            self.sources.formUnion(sources)
        }

        /// Unknown frames add no time: the segment counts up to its last clear frame.
        mutating func pause() {
            guard let start = segmentStart else { return }
            banked += lastClear - start
            segmentStart = nil
        }

        func clearTime(at t: Double) -> Double {
            banked + (segmentStart.map { t - $0 } ?? 0)
        }
    }

    /// How long a fact has stayed unclear while uncovered, and whether that was reported.
    private struct Clarity: Sendable {
        var unclearSince: Double?
        var reported = false

        /// Covered, unread or untrusted: the unclear stretch is broken. A fact is reported once
        /// as ambiguous until it next reads clear.
        func interrupted() -> Clarity {
            Clarity(unclearSince: nil, reported: reported)
        }
    }

    // MARK: - Contacts (5.5.3)

    private mutating func readContacts(_ contacts: [Contact], trusted: Bool, at t: Double, out: inout Output) {
        let sentKeys = Set(touches.filter(\.value.sent).keys)
        var seen = Set<TouchKey>()
        // When registration is not trusted, only targets found by their appearance are checked.
        for contact in contacts where (trusted || contact.byAppearance) && isTouching(contact) {
            let key = TouchKey(contact)
            seen.insert(key)
            var touch = touches[key] ?? Touch(start: t, contact: contact)
            touch.add(contact, at: t, cHigh: settings.cHigh)
            if !touch.sent, t - touch.start >= settings.minTime {
                touch.sent = true
                out.contacts.append(
                    ContactEvent(
                        track: contact.track, object: touch.object, region: contact.region, duration: t - touch.start,
                        confidence: touch.confSum / Double(touch.frames)
                    )
                )
            }
            touches[key] = touch
        }
        // A sent contact ends only after it has been absent for t_conf, so a brief absence (depth
        // noise, a finger lifted) does not send it again. Before it is sent, an absence restarts
        // min_time, or keeps its start as in pyref v0 (report 7.1.5.4): core.contact_onset (INC-33).
        touches = touches.filter { key, touch in
            if seen.contains(key) { return true }
            if !touch.sent, settings.contactOnset == .restartsOnAbsence { return false }
            return t - touch.lastSeen < settings.tConf
        }
        // A sent contact that has gone is reported as ended (5.6.5).
        let ended = seen.union(touches.keys)
        out.endedContacts = sentKeys.subtracting(ended)
            .map { ContactEnd(track: $0.track, region: $0.region) }
            .sorted { ($0.track, $0.region) < ($1.track, $1.region) }
    }

    /// Below `h_touch`, and a tool's tip in the region or a hand mask over `touch_share` of it (5.4.4).
    private func isTouching(_ contact: Contact) -> Bool {
        guard contact.heightM < settings.hTouch else { return false }
        switch contact.object {
        case .hand(let overlap): return overlap >= settings.touchShare
        case .tool(_, _, let tipIn): return tipIn
        }
    }

    private struct TouchKey: Hashable, Sendable {
        let track: Int
        let isTool: Bool
        let region: String

        init(_ contact: Contact) {
            track = contact.track
            region = contact.region
            if case .tool = contact.object { isTool = true } else { isTool = false }
        }
    }

    private struct Touch: Sendable {
        let start: Double
        var lastSeen: Double
        /// The tool's class in its first frame; nil for a hand.
        let toolClass: String?
        /// The class stayed the same, at or above c_high, in every frame so far.
        var classSteady = true
        var confSum: Double = 0
        var frames = 0
        var sent = false

        init(start: Double, contact: Contact) {
            self.start = start
            lastSeen = start
            if case .tool(let name, _, _) = contact.object { toolClass = name } else { toolClass = nil }
        }

        mutating func add(_ contact: Contact, at t: Double, cHigh: Double) {
            lastSeen = t
            confSum += contact.conf
            frames += 1
            if case .tool(let name, let classConf, _) = contact.object {
                classSteady = classSteady && name == toolClass && classConf >= cHigh
            }
        }

        var object: ContactEvent.Object {
            guard let toolClass else { return .hand }
            return classSteady ? .tool(toolClass) : .unknownTool
        }
    }
}
