import AnchorCore
import Foundation

/// `anchor-validate`: checks procedure graphs with the validator of report Algorithm 1, or
/// adds the structure code adds (report 5.3.2) and writes the graph only if it then passes.
/// Reading and writing are injected, so the command is tested without files.
struct ValidateCommand {
    var read: (String) throws -> Data
    var write: (Data, String) throws -> Void

    static let usage = """
        usage: anchor-validate [--json] <graph.json>...
               anchor-validate --add-structure --output <out.json> [--json]
                               [--reversal-preconditions copy|mirror] <graph.json>

        Checks C1 procedure graphs: contract C1, report Algorithm 1, and the safety structure
        of AGENTS.md invariant 3. Prints "<file>: valid", or one line per error:
        "<file>: <kind> at \"<JSON Pointer>\": <message>".

          --json           one JSON object per file named: {"file", "valid", "errors"}, and
                           "file_error" if the file could not be read or the output written
          --add-structure  add the reversal steps, reassembly phase, safety rules and pending
                           fixes to a graph as the model wrote it, then validate it; write it
                           to --output, marked validated, only if it passes
          --reversal-preconditions copy|mirror
                           what else a reversal step needs (INC-34): copy the forward
                           step's preconditions (the default), or also mirror the later
                           steps that depended on it

        Exit status: 0 every graph passes, 1 a graph fails, 2 a usage or file error.

        """

    /// What a run prints and returns.
    struct Result: Equatable {
        var status: Int32
        var output = ""
        var errorOutput = ""
    }

    /// One file's result, as `--json` writes it. A file that cannot be read, or whose
    /// built graph cannot be written, still gets its line, with `file_error` saying why
    /// (`valid` is about the graph: false when it was not read).
    struct FileReport: Codable, Equatable {
        var file: String
        var valid: Bool
        var errors: [GraphValidationError]
        var fileError: String?

        enum CodingKeys: String, CodingKey {
            case file, valid, errors
            case fileError = "file_error"
        }
    }

    func run(_ arguments: [String]) -> Result {
        var json = false
        var addStructure = false
        var output: String?
        var reversalPreconditions: ReversalPreconditions?
        var files: [String] = []
        var remaining = arguments[...]
        while let argument = remaining.popFirst() {
            switch argument {
            case "--help", "-h": return Result(status: 0, output: Self.usage)
            case "--json": json = true
            case "--add-structure": addStructure = true
            case "--output":
                guard let path = remaining.popFirst() else { return Self.misuse("--output needs a file") }
                output = path
            case "--reversal-preconditions":
                guard let name = remaining.popFirst(), let reading = ReversalPreconditions(rawValue: name) else {
                    return Self.misuse("--reversal-preconditions takes copy or mirror")
                }
                reversalPreconditions = reading
            case let flag where flag.hasPrefix("-"): return Self.misuse("unknown option \(flag)")
            default: files.append(argument)
            }
        }
        if files.isEmpty { return Self.misuse("no graph given") }
        if addStructure {
            guard let output, files.count == 1, let file = files.first else {
                return Self.misuse("--add-structure takes one graph and --output")
            }
            return complete(file, output: output, json: json, reversalPreconditions: reversalPreconditions ?? .copy)
        }
        if output != nil { return Self.misuse("--output goes with --add-structure") }
        if reversalPreconditions != nil { return Self.misuse("--reversal-preconditions goes with --add-structure") }
        var result = Result(status: 0)
        for file in files {
            guard let data = try? read(file) else {
                result.errorOutput += "\(file): cannot read\n"
                if json {
                    result.output += report(file, [], json: true, valid: false, fileError: "\(file): cannot read")
                }
                result.status = 2
                continue
            }
            let errors = GraphValidator.errors(inJSON: data)
            result.output += report(file, errors, json: json)
            if !errors.isEmpty { result.status = max(result.status, 1) }
        }
        return result
    }

    /// Adds the structure to one graph and writes it if it then passes.
    private func complete(
        _ file: String, output: String, json: Bool, reversalPreconditions: ReversalPreconditions
    ) -> Result {
        guard let data = try? read(file) else {
            let problem = "\(file): cannot read"
            let line = json ? report(file, [], json: true, valid: false, fileError: problem) : ""
            return Result(status: 2, output: line, errorOutput: problem + "\n")
        }
        let validated: ValidatedGraph
        do throws(GraphValidationFailure) {
            let graph = try GraphValidator.read(jsonData: data)
            validated = try ValidatedGraph(graph.addingStructure(reversalPreconditions: reversalPreconditions))
        } catch {
            return Result(status: 1, output: report(file, error.errors, json: json))
        }
        do {
            try write(validated.graph.jsonData(), output)
        } catch {
            let problem = "\(output): cannot write: \(error)"
            let line = json ? report(file, [], json: true, fileError: problem) : ""
            return Result(status: 2, output: line, errorOutput: problem + "\n")
        }
        return Result(status: 0, output: report(file, [], json: json))
    }

    private func report(
        _ file: String, _ errors: [GraphValidationError], json: Bool, valid: Bool? = nil, fileError: String? = nil
    ) -> String {
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let line = FileReport(file: file, valid: valid ?? errors.isEmpty, errors: errors, fileError: fileError)
            return ((try? encoder.encode(line)).flatMap { String(data: $0, encoding: .utf8) } ?? "") + "\n"
        }
        if errors.isEmpty { return "\(file): valid\n" }
        return errors.map { "\(file): \($0)\n" }.joined()
    }

    private static func misuse(_ problem: String) -> Result {
        Result(status: 2, errorOutput: "anchor-validate: \(problem)\n\n" + usage)
    }
}

extension ValidateCommand {
    /// The command on the file system.
    static let files = ValidateCommand(
        read: { try Data(contentsOf: URL(fileURLWithPath: $0)) },
        write: { try $0.write(to: URL(fileURLWithPath: $1)) })
}
