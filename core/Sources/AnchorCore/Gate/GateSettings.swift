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

        /// Checks the ranges C3 gives, so a gate never runs on settings the schema would reject.
        public init(
            cHigh: Double, cLow: Double, occShare: Double, touchShare: Double, hTouch: Double,
            tConf: Double, minTime: Double, unknownFrame: UnknownFrame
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
        case unknownFrame = "unknown_frame"
    }

    /// Reads the gate's keys from the whole configuration file (C3) and ignores the rest.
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
            unknownFrame: core.decode(Gate.UnknownFrame.self, forKey: .unknownFrame)
        )
    }
}
