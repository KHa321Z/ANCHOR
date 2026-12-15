import Foundation

extension Gate {
    /// What an unknown reading does to a run: report Table 5.15 leaves it open, and
    /// `core.unknown_frame` chooses (INC-11, ADR-BOOT-03-configuration).
    public enum UnknownFrame: String, Codable, Equatable, Sendable {
        /// Algorithm 2 as written: an unknown reading ends the run.
        case endsRun = "ends_run"
        /// The candidate and the clear time it has are kept, and unknown frames add no time.
        case pausesRun = "pauses_run"
    }

    /// What a clear reading does when it agrees with a recorded value that is only assumed or
    /// inferred but is not equal to it: a screw head seen in a slot recorded as `loosened`. The
    /// prose of 5.5.2, 5.4.5 and 5.2.1 and Algorithm 2's `=` disagree here (INC-33, open).
    public enum UnobservedAgreement: String, Codable, Equatable, Sendable {
        /// The prose reading, the default: nothing is sent and the run ends, as for an observed
        /// value. The camera cannot confirm `loosened`; only a tap does (5.4.5).
        case endsRun = "ends_run"
        /// Algorithm 2 as written: the reading is not equal to S[k], so it is sent in Δ once it has
        /// lasted `t_conf`.
        case sendsChange = "sends_change"
    }

    /// What an absence does to a contact not yet sent. 5.5.3 asks for `min_time` below `h_touch`
    /// and ends a contact only after `t_conf` of absence; it does not say which rule holds before
    /// the contact is sent (INC-33, open).
    public enum ContactOnset: String, Codable, Equatable, Sendable {
        /// The literal reading, the default: any absence before the contact is sent restarts
        /// `min_time`. Once sent, only `t_conf` of absence ends it.
        case restartsOnAbsence = "restarts_on_absence"
        /// pyref v0: an absence shorter than `t_conf` keeps the contact's start, so two touching
        /// frames `min_time` apart make a contact.
        case keepsStart = "keeps_start"
    }

    /// The gate's settings, under the report's names in `config/anchor.default.json` (C3,
    /// report Table 6.3, Section 5.5).
    ///
    /// `tau_ssim` is not here: the change check that uses it runs in perception, which marks each
    /// C2 frame as processed or skipped (report 5.5.1). The gate only reuses a skipped frame's
    /// readings.
    public struct Settings: Equatable, Sendable {
        /// A value reads clear only if it scores at least this (5.5.2).
        public let cHigh: Double
        /// ... and every other value scores below this (5.5.2).
        public let cLow: Double
        /// Share of a part hidden by a hand mask or tool box at which its reading is unknown (5.5.2).
        public let occShare: Double
        /// Share of a target region a hand mask must cover to make a contact (5.5.3).
        public let touchShare: Double
        /// Metres above the face below which a hand or tool counts as touching (5.4.4).
        public let hTouch: Double
        /// Seconds a clear reading must last, and the absence that ends a contact (5.5.2, 5.5.3).
        public let tConf: Double
        /// Seconds a contact must last (5.5.3).
        public let minTime: Double
        /// `core.unknown_frame` (INC-11).
        public let unknownFrame: UnknownFrame
        /// `core.unobserved_agreement` (INC-33). Not yet in C3; see `init(from:)`.
        public let unobservedAgreement: UnobservedAgreement
        /// `core.contact_onset` (INC-33). Not yet in C3; see `init(from:)`.
        public let contactOnset: ContactOnset

        /// Checks the ranges C3 gives, so a gate never runs on settings the schema would reject.
        public init(
            cHigh: Double, cLow: Double, occShare: Double, touchShare: Double, hTouch: Double,
            tConf: Double, minTime: Double, unknownFrame: UnknownFrame,
            unobservedAgreement: UnobservedAgreement = .endsRun, contactOnset: ContactOnset = .restartsOnAbsence
        ) throws {
            let shares = [("c_high", cHigh), ("c_low", cLow), ("occ_share", occShare), ("touch_share", touchShare)]
            for (name, value) in shares where !(0...1).contains(value) {
                throw SettingsError.outOfRange(name: name, value: value)
            }
            let positives = [("h_touch", hTouch), ("t_conf", tConf), ("min_time", minTime)]
            for (name, value) in positives where !(value.isFinite && value > 0) {
                throw SettingsError.outOfRange(name: name, value: value)
            }
            guard cLow < cHigh else { throw SettingsError.cLowNotBelowCHigh(cLow: cLow, cHigh: cHigh) }
            self.cHigh = cHigh
            self.cLow = cLow
            self.occShare = occShare
            self.touchShare = touchShare
            self.hTouch = hTouch
            self.tConf = tConf
            self.minTime = minTime
            self.unknownFrame = unknownFrame
            self.unobservedAgreement = unobservedAgreement
            self.contactOnset = contactOnset
        }
    }

    /// Settings that C3 would reject.
    public enum SettingsError: Error, Equatable {
        case outOfRange(name: String, value: Double)
        case cLowNotBelowCHigh(cLow: Double, cHigh: Double)
    }
}

extension Gate.Settings: Decodable {
    private enum Key: String, CodingKey {
        case cHigh = "c_high", cLow = "c_low", occShare = "occ_share", touchShare = "touch_share"
        case hTouch = "h_touch", tConf = "t_conf", minTime = "min_time", core
    }

    private enum CoreKey: String, CodingKey {
        case unknownFrame = "unknown_frame", unobservedAgreement = "unobserved_agreement"
        case contactOnset = "contact_onset"
    }

    /// Reads the gate's keys from the whole configuration file (C3) and ignores the rest.
    ///
    /// `core.unobserved_agreement` and `core.contact_onset` are not in C3 yet: adding a key to the
    /// contract needs the lane owner's approval (AGENTS.md Section 5). Until it is added, the
    /// defaults hold; once it is, the file's value is read with no code change.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let core = try c.nestedContainer(keyedBy: CoreKey.self, forKey: .core)
        try self.init(
            cHigh: c.decode(Double.self, forKey: .cHigh),
            cLow: c.decode(Double.self, forKey: .cLow),
            occShare: c.decode(Double.self, forKey: .occShare),
            touchShare: c.decode(Double.self, forKey: .touchShare),
            hTouch: c.decode(Double.self, forKey: .hTouch),
            tConf: c.decode(Double.self, forKey: .tConf),
            minTime: c.decode(Double.self, forKey: .minTime),
            unknownFrame: core.decode(Gate.UnknownFrame.self, forKey: .unknownFrame),
            unobservedAgreement: core.decodeIfPresent(Gate.UnobservedAgreement.self, forKey: .unobservedAgreement)
                ?? .endsRun,
            contactOnset: core.decodeIfPresent(Gate.ContactOnset.self, forKey: .contactOnset) ?? .restartsOnAbsence
        )
    }
}
