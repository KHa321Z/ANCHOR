import Foundation

/// The validator of procedure graphs: report 5.3.4, Algorithm 1 (ValidateGraph), with the
/// rules of contract C1 that decoding leaves to it, and the structure code adds (report
/// 5.3.2, invariant 3).
///
/// It checks in two stages, as `contracts/validate.py` does: first C1 (decoding, closed
/// objects and the rules decoding skips); then, on a graph that meets C1, Algorithm 1 and
/// the code-added structure. Each stage returns every error it finds, but a graph that
/// breaks C1 gets no plan or structure errors until its C1 errors are fixed, where
/// Algorithm 1 runs in one pass (INC-34). Simulating a graph that breaks C1 would often
/// only repeat its errors: a battery connector that starts unplugged also makes the unplug
/// step unable to start.
public enum GraphValidator {
    /// Every error in a C1 document; empty if it passes.
    public static func errors(inJSON jsonData: Data) -> [GraphValidationError] {
        check(jsonData: jsonData).errors
    }

    /// Every error in a graph already read. Decoding has dropped any unknown field, so
    /// C1's closed objects are checked only by ``errors(inJSON:)``.
    public static func errors(in graph: ProcedureGraph) -> [GraphValidationError] {
        let contract = contractErrors(graph)
        return contract.isEmpty ? planErrors(graph) + structureErrors(graph) : contract
    }

    /// Reads a C1 document as decoding does, but also refuses unknown fields, which
    /// decoding skips (ADR-BOOT-03-contract-conventions). It does not validate the graph.
    public static func read(jsonData: Data) throws(GraphValidationFailure) -> ProcedureGraph {
        let (graph, errors) = reading(jsonData)
        guard let graph, errors.isEmpty else { throw GraphValidationFailure(errors: errors) }
        return graph
    }

    /// The graph, if it decodes, and every error.
    static func check(jsonData: Data) -> (graph: ProcedureGraph?, errors: [GraphValidationError]) {
        let (graph, unknown) = reading(jsonData)
        guard let graph else { return (nil, unknown) }
        let contract = unknown + contractErrors(graph)
        return (graph, contract.isEmpty ? planErrors(graph) + structureErrors(graph) : contract)
    }

    /// Decodes the document and finds its unknown fields.
    private static func reading(_ data: Data) -> (ProcedureGraph?, [GraphValidationError]) {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else {
            return (nil, [GraphValidationError(.schema, at: "", "the document is not JSON")])
        }
        let unknown = unknownFields(in: object)
        do throws(GraphDecodingError) {
            return (try ProcedureGraph(jsonData: data), unknown)
        } catch {
            return (nil, unknown + [GraphValidationError(error)])
        }
    }

    /// C1's objects are closed (`"additionalProperties": false`), so a misspelt field is an
    /// error, reported at the object that holds it. Conditions and effects are open maps
    /// from fact ids.
    private static func unknownFields(in document: Any) -> [GraphValidationError] {
        var list = ErrorList()
        func closed<Key: CodingKey & CaseIterable>(_ value: Any?, _: Key.Type, _ place: String) -> [String: Any]? {
            guard let object = value as? [String: Any] else { return nil }
            let known = Set(Key.allCases.map(\.stringValue))
            for key in object.keys.sorted() where !known.contains(key) {
                list.add(.schema, place, "unknown field \"\(key)\"; C1 objects are closed")
            }
            return object
        }
        func each<Key: CodingKey & CaseIterable>(
            _ value: Any?, _ type: Key.Type, _ place: String, _ inside: ([String: Any], String) -> Void = { _, _ in }
        ) {
            for (index, item) in (value as? [Any] ?? []).enumerated() {
                let itemPlace = place + jsonPointer(index)
                if let object = closed(item, type, itemPlace) { inside(object, itemPlace) }
            }
        }
        guard let root = closed(document, ProcedureGraph.CodingKeys.self, "") else { return [] }
        _ = closed(root["built_by"], BuiltBy.CodingKeys.self, "/built_by")
        each(root["sources"], RepairResource.CodingKeys.self, "/sources")
        each(root["facts"], Fact.CodingKeys.self, "/facts")
        each(root["fasteners"], FastenerGroup.CodingKeys.self, "/fasteners")
        each(root["steps"], Step.CodingKeys.self, "/steps") { step, place in
            _ = closed(step["engagement_cue"], EngagementCue.CodingKeys.self, place + "/engagement_cue")
            each(step["motion_spec"], Motion.CodingKeys.self, place + "/motion_spec")
        }
        each(root["hazard_rules"], HazardRule.CodingKeys.self, "/hazard_rules")
        each(root["layout"], LayoutEntry.CodingKeys.self, "/layout")
        return list.errors
    }
}
