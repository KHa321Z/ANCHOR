import Foundation

/// The session log, contract C6 (`contracts/log.schema.json`): one JSON Lines file per
/// session, a header line first, then one line per event (report 4.9.1, Table 4.10; the
/// "Log event" message of report 6.6; FR-18). Fields beyond Table 4.10 are C6's
/// (`docs/report-deltas.md`, Contracts v0).
///
/// ``Writer`` turns a ``Header`` and ``Event``s into lines. It refuses any line C6 would
/// reject, and keeps the two rules C6 leaves to it: the header comes first, and `t` never
/// decreases. It does no I/O and reads no clock: the caller appends each line to the
/// file, and gives every time. Questions C6 and the report leave open are register entry
/// INC-36.
///
/// Every type of the log is nested here, so that the sequencer's and the VLM's own types
/// (CORE-04, CORE-07) can take the plain names.
public enum SessionLog {
    /// The version of C6 this build writes: `x-version` in `contracts/log.schema.json`
    /// (ADR-BOOT-03-contract-conventions, writers).
    public static let schemaVersion = "0.1.0"

    /// A date and time in ISO 8601 with its UTC offset, as `started_at` needs it (report
    /// Table 4.10), such as `2026-12-08T14:02:11+05:00`. The offset is the zone's at that
    /// moment; UTC is written `Z`.
    public static func timestamp(_ date: Date, in zone: TimeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = zone
        return formatter.string(from: date)
    }

    /// The whole log of one session: the header line, then each event's line.
    public static func document(header: Header, events: [Event]) throws(LineError) -> Data {
        var writer = try Writer(header: header)
        var data = writer.headerLine
        for event in events {
            data += try writer.line(for: event)
        }
        return data
    }

    /// Writes one session's lines in order.
    public struct Writer: Sendable {
        /// The header line, to be written first.
        public let headerLine: Data
        /// The time of the last event written; nil before the first.
        public private(set) var lastTime: Double?
        /// The number of the next line; the header is line 0.
        public private(set) var nextLine = 1

        /// Checks the header and writes its line.
        public init(header: Header) throws(LineError) {
            try LineError.stamp(line: 0) { () throws(LineError) in try header.check() }
            headerLine = try SessionLog.line(HeaderLine(header: header), number: 0)
        }

        /// Checks an event and writes its line. An event earlier than the last one written
        /// is refused, and nothing is written.
        public mutating func line(for event: Event) throws(LineError) -> Data {
            let number = nextLine
            try LineError.stamp(line: number) { () throws(LineError) in try event.check() }
            if let lastTime, event.t < lastTime {
                throw LineError(
                    .timeWentBack, line: number, pointer: "/t",
                    "t \(event.t) is before the last event's \(lastTime); t never decreases (C6)")
            }
            let data = try SessionLog.line(event, number: number)
            lastTime = event.t
            nextLine += 1
            return data
        }
    }

    /// Why a line was refused, and where: the line's number (the header is 0) and a JSON
    /// Pointer into it, as `contracts/validate.py` names the places of C6 errors.
    public struct LineError: Error, Hashable, Sendable, CustomStringConvertible {
        public enum Kind: String, Hashable, Sendable {
            /// A value C6 does not allow there: out of range, not finite, not matching its
            /// pattern, or not allowed with the line's other values.
            case invalidValue
            /// A field the line's type requires is absent. Reported at the object.
            case missingField
            /// A field the line's type, or its other values, rule out. Reported at the object.
            case fieldNotAllowed
            /// An event earlier than the one before it.
            case timeWentBack
        }

        public let kind: Kind
        public let line: Int
        public let pointer: String
        public let detail: String

        public init(_ kind: Kind, line: Int = 0, pointer: String, _ detail: String) {
            self.kind = kind
            self.line = line
            self.pointer = pointer
            self.detail = detail
        }

        /// The place as `validate.py` writes it: the line number, then the pointer.
        public var place: String { "/\(line)\(pointer)" }

        public var description: String { "\(kind.rawValue) at \"\(place)\": \(detail)" }

        static func stamp(line: Int, _ body: () throws(LineError) -> Void) throws(LineError) {
            do throws(LineError) {
                try body()
            } catch {
                throw LineError(error.kind, line: line, pointer: error.pointer, error.detail)
            }
        }
    }

    /// One line: sorted keys, so the same input always gives the same bytes, and a line
    /// feed at the end. JSON escapes every control character, so a text never breaks the
    /// line; the three other characters that Python's `str.splitlines` breaks on are
    /// escaped as well, so a reader that splits that way reads the same lines.
    static func line(_ value: some Encodable, number: Int) throws(LineError) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json: Data
        do {
            json = try encoder.encode(value)
        } catch {
            throw LineError(.invalidValue, line: number, pointer: "", "not encodable as JSON: \(error)")
        }
        var text = ""
        for scalar in String(decoding: json, as: UTF8.self).unicodeScalars {
            if let escape = lineBreakEscapes[scalar] {
                text += escape
            } else {
                text.unicodeScalars.append(scalar)
            }
        }
        return Data((text + "\n").utf8)
    }

    private static let lineBreakEscapes: [Unicode.Scalar: String] = [
        "\u{85}": "\\u0085", "\u{2028}": "\\u2028", "\u{2029}": "\\u2029",
    ]
}
