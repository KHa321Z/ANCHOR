import AnchorCore
import Foundation

/// The `anchor-replay` command (CORE-09; report 6.7.6): a graph and an observation stream in, the
/// session log and the widget timeline out. `run` takes its arguments and its file access as
/// values, so the tests call it directly.
struct ReplayCommand {
    static let usage = """
        usage: anchor-replay --graph <file> --observations <file> --config <file> --assets <file>
                             --log <file> --widgets <file>

        Replays one session without a device, a clock or a VLM. All six files are needed:
          --graph         the procedure graph (C1); it must pass the validator
          --observations  the observation stream (C2): frames, taps and VLM answers
          --config        the configuration (C3), config/anchor.default.json
          --assets        the asset manifest (C8), for tool classes and motion arrows
          --log           written: the session log (C6), JSON Lines
          --widgets       written: the widget timeline, JSON Lines, one C10 snapshot per line,
                          each standing until the next

        The same inputs always give the same two files. A VLM answer that no call was waiting
        for, or that the scheduler does not accept, is not used and is named on standard error.

        Exit status: 0 the session was replayed, 1 the graph fails or the input is refused,
        2 usage or file error. Nothing is written at 1; a write error can leave the log
        without its widget timeline.

        """

    let read: (String) throws -> Data
    let write: (Data, String) throws -> Void

    struct Result: Equatable {
        var status: Int32
        var output = ""
        var errorOutput = ""
    }

    private static let options = ["--graph", "--observations", "--config", "--assets", "--log", "--widgets"]

    func run(_ arguments: [String]) -> Result {
        if arguments.contains("--help") { return Result(status: 0, output: Self.usage) }
        var paths: [String: String] = [:]
        var rest = arguments[...]
        while let option = rest.popFirst() {
            guard Self.options.contains(option) else { return Self.misuse("unknown argument \(option)") }
            guard let path = rest.popFirst() else { return Self.misuse("\(option) needs a file") }
            guard paths.updateValue(path, forKey: option) == nil else { return Self.misuse("\(option) given twice") }
        }
        if let missing = Self.options.first(where: { paths[$0] == nil }) { return Self.misuse("\(missing) is missing") }
        func path(_ option: String) -> String { paths[option] ?? "" }

        var inputs: [String: Data] = [:]
        for option in Self.options.prefix(4) {
            guard let data = try? read(path(option)) else {
                return Result(status: 2, errorOutput: "\(path(option)): cannot read\n")
            }
            inputs[option] = data
        }
        func input(_ option: String) -> Data { inputs[option] ?? Data() }

        let graph: ValidatedGraph
        do throws(GraphValidationFailure) {
            graph = try ValidatedGraph(jsonData: input("--graph"))
        } catch {
            return Result(status: 1, errorOutput: error.errors.map { "\(path("--graph")): \($0)\n" }.joined())
        }
        let replayed: ReplaySession.Output
        do {
            let stream = try ObservationStream(jsonLines: input("--observations"))
            guard stream.header.graphID == graph.graph.graphID else {
                throw ObservationStream.LineError(
                    line: 1, problem: "read against graph \(stream.header.graphID), not \(graph.graph.graphID)")
            }
            guard let startedAt = stream.header.createdAt else {
                throw ObservationStream.LineError(line: 1, problem: "no created_at, which the log's started_at needs")
            }
            let setup = try ReplaySession.Setup(config: input("--config"), assets: input("--assets"))
            let hashes = Self.options.prefix(4).map { sha256Hex(input($0)) }
            let header = SessionLog.Header(
                // An opaque code (NFR-07) that the inputs alone decide.
                sessionID: "replay-" + sha256Hex(Data(hashes.joined().utf8)).prefix(16), graph: graph.graph,
                startedAt: startedAt, framesRecorded: false, configHash: sha256Hex(input("--config")),
                app: SessionLog.Header.App(version: AnchorCoreInfo.version),
                replay: SessionLog.Header.Replay(
                    clipID: stream.header.clipID, observationsHash: sha256Hex(input("--observations"))))
            replayed = try ReplaySession.run(graph: graph, stream: stream, setup: setup, header: header)
        } catch let error as ObservationStream.LineError {
            return Result(status: 1, errorOutput: "\(path("--observations")):\(error)\n")
        } catch {
            return Result(status: 1, errorOutput: "anchor-replay: \(error)\n")
        }
        for (option, data) in [("--log", replayed.log), ("--widgets", replayed.widgets)] {
            do {
                try write(data, path(option))
            } catch {
                return Result(status: 2, errorOutput: "\(path(option)): cannot write: \(error)\n")
            }
        }
        return Result(status: 0, errorOutput: replayed.unused.map { "\(path("--observations")):\($0)\n" }.joined())
    }

    private static func misuse(_ problem: String) -> Result {
        Result(status: 2, errorOutput: "anchor-replay: \(problem)\n\n" + usage)
    }
}

extension ReplaySession.Setup {
    /// Reads each module's settings from the configuration (C3) and the two maps from the asset
    /// manifest (C8): each tool's detector class, and the first motion asset that draws each kind.
    init(config: Data, assets: Data) throws {
        let decoder = JSONDecoder()
        let manifest = try decoder.decode(Manifest.self, from: assets)
        var toolClasses: [ToolName: String] = [:]
        var motionAssets: [MotionKind: AssetName] = [:]
        for asset in manifest.assets {
            if asset.kind == "tool", let detectorClass = asset.detectorClass {
                toolClasses[ToolName(asset.name)] = detectorClass
            } else if asset.kind == "motion" {
                for kind in asset.motions ?? [] where motionAssets[kind] == nil {
                    motionAssets[kind] = AssetName(asset.name)
                }
            }
        }
        self.init(
            gate: try decoder.decode(Gate.Settings.self, from: config),
            sequencer: try decoder.decode(Sequencer.Settings.self, from: config),
            planner: try decoder.decode(RecoveryPlanner.Settings.self, from: config),
            vlm: try decoder.decode(VLM.Settings.self, from: config),
            policy: try decoder.decode(TriggerPolicy.Settings.self, from: config),
            provider: try decoder.decode(Provider.self, from: config).vlm.inSession,
            toolClasses: toolClasses, motionAssets: motionAssets)
    }

    private struct Provider: Decodable {
        struct Keys: Decodable {
            let inSession: String
            enum CodingKeys: String, CodingKey { case inSession = "in_session" }
        }
        let vlm: Keys
    }

    private struct Manifest: Decodable {
        struct Asset: Decodable {
            let name: String
            let kind: String
            let detectorClass: String?
            let motions: [MotionKind]?
            enum CodingKeys: String, CodingKey { case name, kind, detectorClass = "detector_class", motions }
        }
        let assets: [Asset]
    }
}

extension ReplayCommand {
    /// The command on the file system.
    static let files = ReplayCommand(
        read: { try Data(contentsOf: URL(fileURLWithPath: $0)) },
        write: { try $0.write(to: URL(fileURLWithPath: $1)) })
}
