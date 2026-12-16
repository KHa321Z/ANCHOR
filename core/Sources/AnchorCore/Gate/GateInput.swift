import Foundation

extension Gate {
    /// A fact's identifier from the graph (C1), as C2 writes it.
    public typealias FactID = String
    /// A fact value word from the closed list (`fact_value` in `contracts/vocabulary.schema.json`).
    /// The gate never makes one up: it passes on the values perception scored, and the C2 schema
    /// checks they belong to the fact's kind. CORE-04 maps them onto CORE-01's value type.
    public typealias Value = String

    /// How a value in the state is known (report 5.2.1; `known` in the vocabulary).
    public enum Known: String, Codable, CaseIterable, Equatable, Sendable {
        case observed, assumed, inferred
    }

    /// A fact's entry in the state S, as the gate reads it. Only the sequencer writes S
    /// (invariant 1); the gate gets a read-only copy each frame.
    public struct Recorded: Equatable, Sendable {
        public var value: Value
        public var known: Known

        public init(_ value: Value, _ known: Known) {
            self.value = value
            self.known = known
        }
    }

    /// One fact reading (C2 `reading`, report 5.4.2): how strongly the frame shows each value,
    /// and the share of the part that is hidden. A value with no evidence scores 0, and a
    /// missing detection is never evidence (invariant 15). For a screw slot, `hidden` is
    /// 1 minus D20's visible fraction.
    public struct Reading: Equatable, Sendable {
        public let fact: FactID
        public let scores: [Value: Double]
        public let hidden: Double
        /// The signals the scores came from (C9 names), passed on for the log (C6).
        public let sources: [String]

        public init(fact: FactID, scores: [Value: Double], hidden: Double, sources: [String]) throws {
            for (value, score) in scores { try Gate.checkScore(score, "scores.\(value)") }
            try Gate.checkScore(hidden, "hidden")
            guard !sources.isEmpty else { throw InputError.noSources(fact: fact) }
            self.fact = fact
            self.scores = scores
            self.hidden = hidden
            self.sources = sources
        }
    }

    /// A hand or tool on a target region in one frame (C2 `contact`, report 5.4.4).
    public struct Contact: Equatable, Sendable {
        public enum Object: Equatable, Sendable {
            /// `overlap`: the share of the region the hand mask covers.
            case hand(overlap: Double)
            /// `className`: the tool class (C9); `tipIn`: the tip lies inside the region.
            case tool(className: String, classConf: Double, tipIn: Bool)
        }

        /// The tracker's identity (report 5.4.3).
        public let track: Int
        public let object: Object
        /// A C2 region string, such as `slot:screw_1` or `edge:front`.
        public let region: String
        /// Contact confidence (5.4.4).
        public let conf: Double
        /// Height of the tip or hand above the face, in metres, from depth.
        public let heightM: Double
        /// The region's part was found by its appearance, so it counts while registration is
        /// not trusted (5.5.3).
        public let byAppearance: Bool

        public init(
            track: Int, object: Object, region: String, conf: Double, heightM: Double, byAppearance: Bool = false
        ) throws {
            guard track >= 0 else { throw InputError.negativeTrack(track) }
            try Gate.checkScore(conf, "conf")
            guard heightM.isFinite else { throw InputError.notFinite(field: "height_m") }
            switch object {
            case .hand(let overlap): try Gate.checkScore(overlap, "overlap")
            case .tool(_, let classConf, _): try Gate.checkScore(classConf, "class_conf")
            }
            self.track = track
            self.object = object
            self.region = region
            self.conf = conf
            self.heightM = heightM
            self.byAppearance = byAppearance
        }
    }

    /// What perception measured on a processed frame.
    public struct Observation: Equatable, Sendable {
        /// Registration is trusted (report 5.4.1). When it is not, no fact is read (invariant 10).
        public var registrationTrusted: Bool
        public var readings: [Reading]
        public var contacts: [Contact]

        public init(registrationTrusted: Bool, readings: [Reading], contacts: [Contact] = []) {
            self.registrationTrusted = registrationTrusted
            self.readings = readings
            self.contacts = contacts
        }
    }

    /// One camera frame (a C2 `frame` line).
    public struct Frame: Equatable, Sendable {
        /// Seconds on the monotonic clock: the gate's only time source.
        public var t: Double
        /// What perception measured, or nil for a frame the change check skipped (report 5.5.1).
        public var observation: Observation?

        public init(t: Double, observation: Observation?) {
            self.t = t
            self.observation = observation
        }
    }

    /// Input that C2 would reject.
    public enum InputError: Error, Equatable {
        case notAFrame(type: String)
        case processedFrameLacks(field: String)
        case skippedFrameCarries(field: String)
        case notAScore(field: String, value: Double)
        case notFinite(field: String)
        case noSources(fact: FactID)
        case unknownContactObject(String)
        case negativeTrack(Int)
    }

    static func checkScore(_ value: Double, _ field: String) throws {
        guard (0...1).contains(value) else { throw InputError.notAScore(field: field, value: value) }
    }
}

// MARK: - Decoding C2 (contracts/observations.schema.json, version 0.1)

extension Gate.Frame: Decodable {
    private enum Key: String, CodingKey {
        case type, t, processed, registration, readings, contacts, tray
    }

    private enum RegistrationKey: String, CodingKey {
        case trusted
    }

    /// Decodes one C2 `frame` line. The gate needs only registration trust, readings and
    /// contacts; the other fields are for the log and the overlay.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let type = try c.decode(String.self, forKey: .type)
        guard type == "frame" else { throw Gate.InputError.notAFrame(type: type) }
        let t = try c.decode(Double.self, forKey: .t)
        let fields: [Key] = [.registration, .readings, .contacts]
        guard try c.decode(Bool.self, forKey: .processed) else {
            // C2 also keeps the tray count off a skipped frame, though the gate does not read it.
            if let field = (fields + [.tray]).first(where: { c.contains($0) }) {
                throw Gate.InputError.skippedFrameCarries(field: field.rawValue)
            }
            self.init(t: t, observation: nil)
            return
        }
        if let field = fields.first(where: { !c.contains($0) }) {
            throw Gate.InputError.processedFrameLacks(field: field.rawValue)
        }
        let registration = try c.nestedContainer(keyedBy: RegistrationKey.self, forKey: .registration)
        let observation = Gate.Observation(
            registrationTrusted: try registration.decode(Bool.self, forKey: .trusted),
            readings: try c.decode([Gate.Reading].self, forKey: .readings),
            contacts: try c.decode([Gate.Contact].self, forKey: .contacts)
        )
        self.init(t: t, observation: observation)
    }
}

extension Gate.Reading: Decodable {
    private enum Key: String, CodingKey {
        case fact, scores, hidden, sources
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        try self.init(
            fact: c.decode(String.self, forKey: .fact),
            scores: c.decode([String: Double].self, forKey: .scores),
            hidden: c.decode(Double.self, forKey: .hidden),
            sources: c.decode([String].self, forKey: .sources)
        )
    }
}

extension Gate.Contact: Decodable {
    private enum Key: String, CodingKey {
        case track, object, region, conf, overlap
        case className = "class", classConf = "class_conf", heightM = "height_m", tipIn = "tip_in"
        case byAppearance = "by_appearance"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let kind = try c.decode(String.self, forKey: .object)
        let object: Object
        switch kind {
        case "hand":
            object = .hand(overlap: try c.decode(Double.self, forKey: .overlap))
        case "tool":
            object = .tool(
                className: try c.decode(String.self, forKey: .className),
                classConf: try c.decode(Double.self, forKey: .classConf),
                tipIn: try c.decode(Bool.self, forKey: .tipIn)
            )
        default:
            throw Gate.InputError.unknownContactObject(kind)
        }
        try self.init(
            track: c.decode(Int.self, forKey: .track),
            object: object,
            region: c.decode(String.self, forKey: .region),
            conf: c.decode(Double.self, forKey: .conf),
            heightM: c.decode(Double.self, forKey: .heightM),
            byAppearance: c.decodeIfPresent(Bool.self, forKey: .byAppearance) ?? false
        )
    }
}
