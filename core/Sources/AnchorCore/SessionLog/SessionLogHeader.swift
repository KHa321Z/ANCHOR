import Foundation

extension SessionLog {
    /// The first line of a session log (C6 `header`; report Table 4.10): which session,
    /// laptop, task and exact graph, when it started, whether frames were stored, and the
    /// configuration and app that ran it. `type` and `schema_version` are written by the
    /// writer.
    public struct Header: Encodable, Equatable, Sendable {
        /// An opaque code, never a person's name (NFR-07, report 6.7.5).
        public var sessionID: String
        /// Exact model number from the laptop label.
        public var modelID: String
        public var task: RepairTask
        /// The exact version of the graph used (C1 `graph_id`, report 6.7.3).
        public var graphID: String
        public var graph: GraphOrigin
        /// ISO 8601 with its UTC offset; see ``SessionLog/timestamp(_:in:)``.
        public var startedAt: String
        /// Camera frames stored, only with consent (NFR-07). Off by default.
        public var framesRecorded: Bool
        /// SHA-256 of the configuration document in use (C3), 64 lower-case hex digits.
        public var configHash: String
        public var app: App
        /// Present when `anchor-replay` produced the session from a recorded clip (C4).
        public var replay: Replay?

        enum CodingKeys: String, CodingKey {
            case sessionID = "session_id", modelID = "model_id", task, graphID = "graph_id", graph
            case startedAt = "started_at", framesRecorded = "frames_recorded", configHash = "config_hash"
            case app, replay
        }

        /// Where the graph came from, so sessions can be grouped by graph origin without
        /// fetching the graph (report 6.7.6: hand-built and hand-reviewed graphs are marked
        /// in the log).
        public struct GraphOrigin: Encodable, Equatable, Sendable {
            public var method: BuildMethod
            public var handReviewed: Bool
            public var confidence: GraphConfidence

            enum CodingKeys: String, CodingKey {
                case method, handReviewed = "hand_reviewed", confidence
            }

            /// The graph's own record: `built_by.method`, `built_by.hand_reviewed` (absent
            /// is false) and `confidence` (INC-36).
            public init(of graph: ProcedureGraph) {
                method = graph.builtBy.method
                handReviewed = graph.builtBy.handReviewed ?? false
                confidence = graph.confidence
            }

            init(method: BuildMethod, handReviewed: Bool, confidence: GraphConfidence) {
                self.method = method
                self.handReviewed = handReviewed
                self.confidence = confidence
            }
        }

        /// The app build that ran the session.
        public struct App: Encodable, Equatable, Sendable {
            public var version: String
            public var build: String?
            /// Device model, such as iPhone14,3.
            public var device: String?

            public init(version: String, build: String? = nil, device: String? = nil) {
                self.version = version
                self.build = build
                self.device = device
            }
        }

        /// The recorded clip a replayed session came from.
        public struct Replay: Encodable, Equatable, Sendable {
            public var clipID: String
            /// SHA-256 of the observations file (C2) that was replayed.
            public var observationsHash: String?

            enum CodingKeys: String, CodingKey {
                case clipID = "clip_id", observationsHash = "observations_hash"
            }

            public init(clipID: String, observationsHash: String? = nil) {
                self.clipID = clipID
                self.observationsHash = observationsHash
            }
        }
    }

    /// The header as one line: its fields, with `type` and `schema_version` added. The
    /// writer sorts the keys, so `type` is not the first key.
    struct HeaderLine: Encodable {
        let header: Header

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: JSONKey.self)
            try container.encode("header", forKey: JSONKey("type"))
            try container.encode(SessionLog.schemaVersion, forKey: JSONKey("schema_version"))
            try header.encode(to: encoder)
        }
    }
}

extension SessionLog.Header {
    /// The header of a session guided by `graph`: its model, task, id and origin are the
    /// graph's own.
    public init(
        sessionID: String, graph: ProcedureGraph, startedAt: String, framesRecorded: Bool,
        configHash: String, app: App, replay: Replay? = nil
    ) {
        self.init(
            sessionID: sessionID, modelID: graph.modelID, task: graph.task, graphID: graph.graphID,
            graph: GraphOrigin(of: graph), startedAt: startedAt, framesRecorded: framesRecorded,
            configHash: configHash, app: app, replay: replay)
    }

    /// C6 `header`: the patterns and lengths of its strings.
    func check() throws(SessionLog.LineError) {
        try LogCheck.require(
            LogCheck.isSessionID(sessionID), "/session_id", "a session id is 6 to 64 of A-Z a-z 0-9 _ -")
        try LogCheck.require(
            !modelID.isEmpty && modelID.unicodeScalars.count <= LogCheck.modelIDLength, "/model_id",
            "a model id has 1 to \(LogCheck.modelIDLength) characters")
        try LogCheck.require(!graphID.isEmpty, "/graph_id", "the graph id is empty")
        try LogCheck.require(LogCheck.isTimestamp(startedAt), "/started_at", "not ISO 8601 with a UTC offset")
        try LogCheck.require(LogCheck.isSHA256(configHash), "/config_hash", "not 64 lower-case hex digits")
        try LogCheck.require(!app.version.isEmpty, "/app/version", "the app version is empty")
        if let replay {
            try LogCheck.require(!replay.clipID.isEmpty, "/replay/clip_id", "the clip id is empty")
            if let hash = replay.observationsHash {
                try LogCheck.require(
                    LogCheck.isSHA256(hash), "/replay/observations_hash", "not 64 lower-case hex digits")
            }
        }
    }
}
