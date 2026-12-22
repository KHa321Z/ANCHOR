import AnchorCore
import Foundation

/// An observation stream (contract C2, `contracts/observations.schema.json`): its header, then what
/// perception reported per frame, the user's taps and the VLM's answers, in order of time.
struct ObservationStream {
    struct Header: Decodable, Equatable {
        let schemaVersion: String
        let clipID: String
        let graphID: String
        let createdAt: String?

        enum CodingKeys: String, CodingKey {
            case schemaVersion = "schema_version", clipID = "clip_id", graphID = "graph_id", createdAt = "created_at"
        }
    }

    enum Input: Equatable {
        case frame(Gate.Frame)
        case tap(Sequencer.Tap)
        /// The answers of one call: `vlm` lines that follow each other with one time and one reason.
        case answers(SessionLog.VLMCall.Reason, [Sequencer.Answer])
    }

    /// One input, with its time and the number of its (first) line, from 1.
    struct Entry: Equatable {
        let line: Int
        let t: Double
        let input: Input
    }

    /// A line that cannot be read, or that the session refused.
    struct LineError: Error, CustomStringConvertible {
        let line: Int
        let problem: String
        var description: String { "\(line): \(problem)" }
    }

    let header: Header
    let entries: [Entry]

    init(jsonLines data: Data) throws(LineError) {
        let lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        func decode<T: Decodable>(_ type: T.Type, _ index: Int) throws(LineError) -> T {
            do {
                return try JSONDecoder().decode(type, from: Data(lines[index]))
            } catch {
                throw LineError(line: index + 1, problem: "not a C2 line: \(error)")
            }
        }
        guard try decode(Kind.self, 0).type == .header else {
            throw LineError(line: 1, problem: "the header comes first")
        }
        header = try decode(Header.self, 0)
        // C2 0.2 only adds a dismissal by the warning's id, so a 0.1 stream reads as before (INC-42).
        guard header.schemaVersion.hasPrefix("0.1.") || header.schemaVersion.hasPrefix("0.2.") else {
            throw LineError(line: 1, problem: "C2 \(header.schemaVersion) is not 0.1.x or 0.2.x")
        }
        var entries: [Entry] = []
        for index in lines.indices.dropFirst() where !lines[index].isEmpty {
            switch try decode(Kind.self, index).type {
            case .header:
                throw LineError(line: index + 1, problem: "a second header")
            case .frame:
                let frame = try decode(Gate.Frame.self, index)
                entries.append(Entry(line: index + 1, t: frame.t, input: .frame(frame)))
            case .tap:
                let tap = try decode(Tap.self, index)
                entries.append(Entry(line: index + 1, t: tap.t, input: .tap(tap.tap)))
            case .vlm:
                let line = try decode(Answer.self, index)
                if let last = entries.last, last.t == line.t, case .answers(line.reason, let earlier) = last.input {
                    entries[entries.count - 1] = Entry(
                        line: last.line, t: last.t, input: .answers(line.reason, earlier + [line.answer]))
                } else {
                    entries.append(Entry(line: index + 1, t: line.t, input: .answers(line.reason, [line.answer])))
                }
            }
        }
        self.entries = entries
    }

    private struct Kind: Decodable {
        enum LineType: String, Decodable { case header, frame, tap, vlm }
        let type: LineType
    }

    /// A C2 `tap` line.
    private struct Tap: Decodable {
        let t: Double
        let tap: Sequencer.Tap

        private enum Key: String, CodingKey { case t, action, step, fact, value, track, warning }
        private enum Action: String, Decodable {
            case markDone = "mark_done", confirmValue = "confirm_value", dismissWarning = "dismiss_warning"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            t = try c.decode(Double.self, forKey: .t)
            switch try c.decode(Action.self, forKey: .action) {
            case .markDone: tap = .markDone(try c.decode(StepID.self, forKey: .step))
            case .confirmValue:
                tap = .confirmValue(
                    try c.decode(FactID.self, forKey: .fact), try c.decode(FactValue.self, forKey: .value))
            case .dismissWarning:
                // The id names one W6; the track, every W6 of its contact. With both, the id counts.
                if let id = try c.decodeIfPresent(String.self, forKey: .warning) {
                    tap = .dismissWidget(id)
                } else {
                    tap = .dismissWarning(track: try c.decode(Int.self, forKey: .track))
                }
            }
        }
    }

    /// A C2 `vlm` line.
    private struct Answer: Decodable {
        let t: Double
        let reason: SessionLog.VLMCall.Reason
        let answer: Sequencer.Answer

        private enum Key: String, CodingKey { case t, reason, fact, value, outcome, confidence }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            t = try c.decode(Double.self, forKey: .t)
            reason = try c.decode(SessionLog.VLMCall.Reason.self, forKey: .reason)
            answer = Sequencer.Answer(
                fact: try c.decode(FactID.self, forKey: .fact), value: try c.decode(FactValue.self, forKey: .value),
                outcome: try c.decode(Sequencer.Answer.Outcome.self, forKey: .outcome),
                confidence: try c.decodeIfPresent(Double.self, forKey: .confidence))
        }
    }
}
