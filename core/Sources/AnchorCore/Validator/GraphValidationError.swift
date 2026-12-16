import Foundation

/// One error the validator found in a procedure graph (report 5.3.4, Algorithm 1): its
/// kind, its place as a JSON Pointer (RFC 6901) into the C1 document, and a message for
/// the VLM that corrects the graph or the person who wrote it.
public struct GraphValidationError: Error, Codable, Hashable, Sendable, CustomStringConvertible {
    /// The kinds of error. Algorithm 1 names seven; `schema` holds C1's own rules, and
    /// `safety` and `structure` the structure code adds (report 5.3.2, invariant 3).
    public enum Kind: String, Codable, CaseIterable, Hashable, Sendable {
        /// A rule of C1 (`contracts/graph.schema.json`): the JSON itself, types, required
        /// fields, patterns, ranges, sizes, closed objects and C1's conditional rules. A
        /// field C1 requires that the document leaves out is a `schema` error, found by
        /// decoding, even where the field is a detail such as a fastener's bit; the same
        /// field present but empty is a missing detail.
        case schema
        /// A term outside the fixed lists, or a value its fact's kind does not allow
        /// (Table 5.3).
        case vocabulary
        /// A step lacks what its action type needs (Table 5.4, 5.2.2): its target of the
        /// type's kind, the type's starting values as its precondition, the type's change
        /// as its effect, and a tool when a tool starts it. Also a fastener group with an
        /// empty bit, Algorithm 1's own example (Table 5.5).
        case missingDetail = "missing_detail"
        /// A name that is not in the graph, or one used twice.
        case reference
        /// A step cannot start when its group comes in the plan.
        case order
        /// One step of a group breaks another's precondition, so the group cannot be done
        /// in any order.
        case interference
        /// Two steps of a group set one fact to different values.
        case conflict
        /// The plan does not finish the task.
        case goal
        /// A standard safety rule is missing or weakened (report 5.3.2; invariants 3, 16).
        case safety
        /// Other structure code adds is missing or wrong: reversal steps, the reassembly
        /// phase, phases in plan order, default widgets (report 5.2.3, 5.3.2, Table 5.4).
        case structure
    }

    public let kind: Kind
    /// The place, as a JSON Pointer into the document; "" is the root.
    public let pointer: String
    public let message: String

    public init(_ kind: Kind, at pointer: String, _ message: String) {
        self.kind = kind
        self.pointer = pointer
        self.message = message
    }

    /// A decoding error as a validation error at the same place: a term outside a closed
    /// list is Algorithm 1's vocabulary error, everything else breaks C1.
    init(_ error: GraphDecodingError) {
        self.init(error.kind == .vocabulary ? .vocabulary : .schema, at: error.pointer, error.detail)
    }

    public var description: String { "\(kind.rawValue) at \"\(pointer)\": \(message)" }
}

/// A graph failed the validator; every error found is here.
public struct GraphValidationFailure: Error, Hashable, Sendable {
    public let errors: [GraphValidationError]
}

/// A procedure graph that has passed the validator. Only the validator makes one, so code
/// that guides from a `ValidatedGraph` cannot be handed a graph that merely claims to be
/// valid (invariant 4): a document's own `validated` field is never trusted.
public struct ValidatedGraph: Hashable, Sendable {
    /// The graph, with `validated` set, since it passed.
    public let graph: ProcedureGraph

    /// Reads and validates a C1 document.
    public init(jsonData: Data) throws(GraphValidationFailure) {
        let (graph, errors) = GraphValidator.check(jsonData: jsonData)
        guard let graph, errors.isEmpty else { throw GraphValidationFailure(errors: errors) }
        self.init(passed: graph)
    }

    /// Validates a graph already read, such as one with structure just added.
    public init(_ graph: ProcedureGraph) throws(GraphValidationFailure) {
        let errors = GraphValidator.errors(in: graph)
        guard errors.isEmpty else { throw GraphValidationFailure(errors: errors) }
        self.init(passed: graph)
    }

    private init(passed graph: ProcedureGraph) {
        var graph = graph
        graph.validated = true
        self.graph = graph
    }
}

/// The errors found so far, in the order found.
struct ErrorList {
    private(set) var errors: [GraphValidationError] = []

    mutating func add(_ kind: GraphValidationError.Kind, _ pointer: String, _ message: String) {
        errors.append(GraphValidationError(kind, at: pointer, message))
    }
}

/// A JSON Pointer from its reference tokens, each escaped (RFC 6901).
func jsonPointer(_ tokens: CustomStringConvertible...) -> String {
    tokens.map { "/" + "\($0)".replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1") }
        .joined()
}
