import Foundation

extension SessionLog {
    /// One in-session VLM call (C6 `vlm_call`), written by the app, which calls the hosted
    /// VLM directly (D10 rejected, INC-06). Report Table 4.10 and 6.7.3 ask for the model,
    /// the prompt version and the latency; the rest says what was asked and answered, so
    /// calls can be audited against invariant 11. Never the API key, and no image: C6 has
    /// no field for either.
    public struct VLMCall: Encodable, Equatable, Sendable {
        public var reason: Reason
        /// The provider configured in C3 `vlm.in_session`.
        public var provider: String
        /// The provider's model name, as the reply states it.
        public var model: String
        /// Version of the prompt file used (report 6.7.3).
        public var promptVersion: String
        /// From sending the request to receiving the whole reply.
        public var latencyMS: Double
        public var outcome: Outcome
        public var requestID: String?
        /// What was sent: crops of named facts, or the whole frame (report 5.8.3).
        public var image: Image?
        /// The facts the question was about.
        public var facts: [FactID]?
        /// For a verify, hazard_clear or fine_state call: the answer per value asked.
        /// Required when such a call was answered.
        public var results: [Answer]?
        /// For an off_graph call: the mistake kind the VLM gave (report Table 5.8).
        public var mistake: MistakeKind?
        public var tokens: Tokens?

        enum CodingKeys: String, CodingKey {
            case reason, provider, model, promptVersion = "prompt_version", latencyMS = "latency_ms"
            case outcome, requestID = "request_id", image, facts, results, mistake, tokens
        }

        public init(
            reason: Reason, provider: String, model: String, promptVersion: String, latencyMS: Double,
            outcome: Outcome, requestID: String? = nil, image: Image? = nil, facts: [FactID]? = nil,
            results: [Answer]? = nil, mistake: MistakeKind? = nil, tokens: Tokens? = nil
        ) {
            self.reason = reason
            self.provider = provider
            self.model = model
            self.promptVersion = promptVersion
            self.latencyMS = latencyMS
            self.outcome = outcome
            self.requestID = requestID
            self.image = image
            self.facts = facts
            self.results = results
            self.mistake = mistake
            self.tokens = tokens
        }

        /// The reasons for an in-session call (report Table 5.9).
        public enum Reason: String, VocabularyTerm {
            case verify
            case hazardClear = "hazard_clear"
            case fineState = "fine_state"
            case offGraph = "off_graph"
            case noRecoveryPath = "no_recovery_path"
            case secondStall = "second_stall"
            case heartbeat
            case userQuestion = "user_question"
        }

        /// How the call ended (report 5.8.4): answered; inconclusive, the VLM could not see
        /// the part; timed out; or refused or rate-limited by the provider.
        public enum Outcome: String, VocabularyTerm {
            case answered, inconclusive
            case timedOut = "timed_out"
            case refused
        }

        /// What was sent with the question.
        public enum Image: String, VocabularyTerm {
            case crops, frame
            /// No image. Not named `none`, so it is never confused with `Optional.none`.
            case noImage = "none"
        }

        /// The answer for one value asked, with the VLM's stated confidence before
        /// calibration.
        public struct Answer: Encodable, Equatable, Sendable {
            public var fact: FactID
            /// Never `loosened`: only a tap sets it (D20, INC-02).
            public var value: FactValue
            public var result: Verdict
            public var confidence: Double

            public init(fact: FactID, value: FactValue, result: Verdict, confidence: Double) {
                self.fact = fact
                self.value = value
                self.result = result
                self.confidence = confidence
            }
        }

        public enum Verdict: String, VocabularyTerm {
            case confirmed, rejected, inconclusive
        }

        /// Token use as the provider reports it, for the cost record (`docs/vlm-costs.md`).
        public struct Tokens: Encodable, Equatable, Sendable {
            public var input: Int
            public var output: Int

            public init(input: Int, output: Int) {
                self.input = input
                self.output = output
            }
        }
    }
}

extension SessionLog.VLMCall {
    /// C6 `vlm_call`.
    func check() throws(SessionLog.LineError) {
        try LogCheck.require(!provider.isEmpty, "/vlm/provider", "the provider is empty")
        try LogCheck.require(!model.isEmpty, "/vlm/model", "the model is empty")
        try LogCheck.require(!promptVersion.isEmpty, "/vlm/prompt_version", "the prompt version is empty")
        try LogCheck.require(latencyMS.isFinite && latencyMS >= 0, "/vlm/latency_ms", "a latency is finite, 0 or more")
        if let requestID { try LogCheck.require(!requestID.isEmpty, "/vlm/request_id", "the request id is empty") }
        for (index, fact) in (facts ?? []).enumerated() { try LogCheck.id(fact.rawValue, "/vlm/facts/\(index)") }
        for (index, answer) in (results ?? []).enumerated() {
            let place = "/vlm/results/\(index)"
            try LogCheck.id(answer.fact.rawValue, place + "/fact")
            try LogCheck.require(answer.value != .loosened, place + "/value", "a VLM never confirms loosened (D20)")
            try LogCheck.unit(answer.confidence, place + "/confidence")
        }
        if let tokens {
            try LogCheck.require(tokens.input >= 0, "/vlm/tokens/input", "a token count is 0 or more")
            try LogCheck.require(tokens.output >= 0, "/vlm/tokens/output", "a token count is 0 or more")
        }
        if [.verify, .hazardClear, .fineState].contains(reason), outcome == .answered, results == nil {
            throw SessionLog.LineError(
                .missingField, pointer: "/vlm", "an answered \(reason.rawValue) call logs its results (report 5.8.1)")
        }
    }
}

/// The patterns and ranges of C6, written once (`contracts/log.schema.json` and the
/// definitions it takes from `contracts/vocabulary.schema.json`).
enum LogCheck {
    /// C6 `model_id`: at most this many characters.
    static let modelIDLength = 64

    static func require(_ condition: Bool, _ pointer: String, _ detail: String) throws(SessionLog.LineError) {
        if !condition { throw SessionLog.LineError(.invalidValue, pointer: pointer, detail) }
    }

    /// Vocabulary `id`: `^[a-z][a-z0-9_]{0,63}$`.
    static func id(_ text: String, _ pointer: String) throws(SessionLog.LineError) {
        try require(
            text.wholeMatch(of: #/[a-z][a-z0-9_]{0,63}/#) != nil, pointer, "\"\(text)\" is not lower snake case")
    }

    /// Vocabulary `unit_interval`.
    static func unit(_ value: Double, _ pointer: String) throws(SessionLog.LineError) {
        try require((0...1).contains(value), pointer, "\(value) is not from 0 to 1")
    }

    /// Vocabulary `session_id`: `^[A-Za-z0-9_-]{6,64}$`.
    static func isSessionID(_ text: String) -> Bool { text.wholeMatch(of: #/[A-Za-z0-9_\-]{6,64}/#) != nil }

    /// Vocabulary `sha256`: `^[0-9a-f]{64}$`.
    static func isSHA256(_ text: String) -> Bool { text.wholeMatch(of: #/[0-9a-f]{64}/#) != nil }

    /// Vocabulary `timestamp`: ISO 8601 with its UTC offset.
    static func isTimestamp(_ text: String) -> Bool {
        text.wholeMatch(
            of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})/#)
            != nil
    }

    /// One reference token of a JSON Pointer (RFC 6901).
    static func token(_ text: String) -> String {
        text.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
    }
}
