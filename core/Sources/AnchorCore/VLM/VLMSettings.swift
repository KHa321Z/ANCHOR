import Foundation

extension VLM {
    /// When the cooldown starts: report 5.8.5 has "a short cooldown after each call", Table 6.3 "pause
    /// after a call", and neither says whether calls may overlap (INC-40, open).
    public enum CooldownFrom: String, Codable, CaseIterable, Sendable {
        /// The default: the pause runs from the end of a call (an answer, a timeout or a failure),
        /// so one call is out at a time.
        case callEnd = "call_end"
        /// The pause runs from the start of a call, so calls may overlap.
        case callStart = "call_start"
    }

    /// What the second stall does. 5.8.2 says the stall timer calls the VLM only at the second stall
    /// and also that a recent heartbeat answer "is reused instead of making a new call" (INC-40,
    /// open).
    public enum SecondStall: String, Codable, CaseIterable, Sendable {
        /// The default: the second stall asks its own question (Table 5.9, 5.7.3), since the
        /// heartbeat's question does not ask what holds the step back.
        case newCall = "new_call"
        /// A heartbeat answered since the stall timer last restarted is reused, and no call is made.
        case reuseHeartbeat = "reuse_heartbeat"
    }

    /// The timers' lengths and the call limits, under the report's names in
    /// `config/anchor.default.json` (C3, report Table 6.3, Sections 5.8.2 and 5.8.5).
    public struct Settings: Equatable, Sendable {
        /// `heartbeat`: seconds after the last call at which the heartbeat calls (5.8.2).
        public let heartbeat: Double
        /// `stall_timer`: the stall timer's length for a step with no expected duration of its own
        /// (5.8.2). Graph steps carry their own (C1 `expected_s`).
        public let stallTimer: Double
        /// `vlm_call_limit`: calls a minute, on average (5.8.5, NFR-09).
        public let callLimit: Double
        /// `vlm_cooldown`: seconds of pause after a call (5.8.5).
        public let cooldown: Double
        /// INC-40's options. They have no C3 key: a configuration file gives the defaults.
        public let cooldownFrom: CooldownFrom
        public let secondStall: SecondStall

        /// Checks the ranges C3 gives, so the scheduler never runs on settings the schema rejects.
        public init(
            heartbeat: Double, stallTimer: Double, callLimit: Double, cooldown: Double,
            cooldownFrom: CooldownFrom = .callEnd, secondStall: SecondStall = .newCall
        ) throws {
            let positives = [("heartbeat", heartbeat), ("stall_timer", stallTimer), ("vlm_call_limit", callLimit)]
            for (name, value) in positives where !(value.isFinite && value > 0) {
                throw SettingsError.outOfRange(name: name, value: value)
            }
            guard cooldown.isFinite, cooldown >= 0 else {
                throw SettingsError.outOfRange(name: "vlm_cooldown", value: cooldown)
            }
            self.heartbeat = heartbeat
            self.stallTimer = stallTimer
            self.callLimit = callLimit
            self.cooldown = cooldown
            self.cooldownFrom = cooldownFrom
            self.secondStall = secondStall
        }
    }

    /// Settings that C3 would reject.
    public enum SettingsError: Error, Equatable {
        case outOfRange(name: String, value: Double)
    }
}

extension VLM.Settings: Decodable {
    private enum Key: String, CodingKey {
        case heartbeat, stallTimer = "stall_timer", callLimit = "vlm_call_limit", cooldown = "vlm_cooldown"
    }

    /// Reads the scheduler's keys from the whole configuration file (C3) and ignores the rest.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        try self.init(
            heartbeat: c.decode(Double.self, forKey: .heartbeat),
            stallTimer: c.decode(Double.self, forKey: .stallTimer),
            callLimit: c.decode(Double.self, forKey: .callLimit),
            cooldown: c.decode(Double.self, forKey: .cooldown)
        )
    }
}
