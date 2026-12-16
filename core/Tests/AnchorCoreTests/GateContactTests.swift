import XCTest

@testable import AnchorCore

/// Contacts through the gate (report 5.5.3, Algorithm 2). Frame i is at i/8 s, and min_time is
/// 0.5 s, so a contact that starts at frame i is sent at frame i + 4.
final class GateContactTests: XCTestCase {
    private func feedContacts(
        _ contacts: (Int) throws -> [Gate.Contact], frames n: Int, trusted: Bool = true,
        onset: Gate.ContactOnset = .restartsOnAbsence
    ) throws -> [Gate.Output] {
        try feed(
            (0..<n).map { frame($0, [], contacts: try contacts($0), trusted: trusted) }, state: [:],
            with: try settings(onset: onset))
    }

    func testHoverIsNoContactAndATouchIsSentOnce() throws {
        let outs = try feedContacts({ [try tool(height: $0 < 10 ? 0.04 : 0.005)] }, frames: 30)
        XCTAssertEqual(outs.contactFrames, [14])
        XCTAssertEqual(
            outs.contacts,
            [
                Gate.ContactEvent(
                    track: 1, object: .tool("metal_pry_tool"), region: "edge:front", duration: 0.5, confidence: 0.9)
            ]
        )
    }

    /// One contact held for 2 s.
    func testContactTable() throws {
        let rows: [(String, Gate.Contact, Gate.ContactEvent.Object?)] = [
            ("tool tip in the region, below h_touch", try tool(), .tool("metal_pry_tool")),
            ("tool tip outside the region", try tool(tipIn: false), nil),
            ("tool tip at h_touch is not below it", try tool(height: 0.015), nil),
            ("hand mask over touch_share", try hand(overlap: 0.3), .hand),
            ("hand mask just under touch_share", try hand(overlap: 0.29), nil),
            ("hand hovering over the slot", try hand(overlap: 0.72, height: 0.03), nil),
            ("class confidence at c_high throughout", try tool(classConf: 0.6), .tool("metal_pry_tool")),
            ("class confidence just under c_high", try tool(classConf: 0.59), .unknownTool),
        ]
        for (name, contact, expected) in rows {
            let outs = try feedContacts({ _ in [contact] }, frames: 16)
            XCTAssertEqual(outs.contactFrames, expected == nil ? [] : [4], name)
            XCTAssertEqual(outs.contacts.map(\.object), expected.map { [$0] } ?? [], name)
        }
    }

    /// A tool is a known tool only if its class stayed confident, and the same, throughout; a
    /// plastic tool half hidden by a hand is never later called the wrong tool (5.5.3).
    func testAToolEverUnsureIsAnUnknownTool() throws {
        let dip = try feedContacts({ [try tool(classConf: $0 == 2 ? 0.4 : 0.9)] }, frames: 8)
        XCTAssertEqual(dip.contacts.map(\.object), [.unknownTool])
        let flip = try feedContacts({ [try tool($0 == 2 ? "screwdriver" : "metal_pry_tool")] }, frames: 8)
        XCTAssertEqual(flip.contacts.map(\.object), [.unknownTool])
    }

    /// A wrong action quicker than min_time produces no contact (5.5.3).
    func testShortActionGivesNoContact() throws {
        XCTAssertEqual(try feedContacts({ $0 < 4 ? [try tool()] : [] }, frames: 16).contactFrames, [])
    }

    /// Sent once; ends only after t_conf of absence, so a brief absence neither ends it nor sends
    /// it again. This holds under both readings of `core.contact_onset` (INC-33).
    func testContactEndsOnlyAfterTConfOfAbsence() throws {
        let touching: Set<Int> = Set(0...5).union(9...12).union(18...30)
        for onset in [Gate.ContactOnset.restartsOnAbsence, .keepsStart] {
            XCTAssertEqual(
                try feedContacts({ touching.contains($0) ? [try tool()] : [] }, frames: 31, onset: onset)
                    .contactFrames, [4, 22], onset.rawValue)
        }
    }

    /// Before a contact is sent, an absence restarts min_time under the literal reading of 5.5.3,
    /// the default. Under pyref v0's reading it keeps its start, so two touching frames min_time
    /// apart, with nothing between them, make a contact (INC-33).
    func testAbsenceBeforeAContactIsSent() throws {
        let rows: [(String, Set<Int>, Gate.ContactOnset, [Int])] = [
            ("one-frame gap", Set(0...7).subtracting([2]), .restartsOnAbsence, [7]),
            ("one-frame gap", Set(0...7).subtracting([2]), .keepsStart, [4]),
            ("two frames min_time apart", [0, 4], .restartsOnAbsence, []),
            ("two frames min_time apart", [0, 4], .keepsStart, [4]),
        ]
        for (name, touching, onset, expected) in rows {
            let outs = try feedContacts({ touching.contains($0) ? [try tool()] : [] }, frames: 8, onset: onset)
            XCTAssertEqual(outs.contactFrames, expected, "\(name), \(onset.rawValue)")
            XCTAssertEqual(outs.contacts.map(\.duration), expected.map { _ in 0.5 }, "\(name), \(onset.rawValue)")
        }
    }

    /// While registration is not trusted, only targets found by their appearance are checked.
    func testUntrustedRegistrationChecksOnlyTargetsFoundByAppearance() throws {
        let contacts = [
            try tool(track: 1, "plastic_pry_tool", region: "part:battery_connector", byAppearance: true),
            try tool(track: 2, "screwdriver", region: "slot:screw_1"),
        ]
        let outs = try feedContacts({ _ in contacts }, frames: 8, trusted: false)
        XCTAssertEqual(outs.contacts.map(\.track), [1])
    }

    func testSkippedFramesRepeatTheLastContacts() throws {
        let outs = try feed([frame(0, [], contacts: [try tool()])] + (1..<8).map(skipped), state: [:])
        XCTAssertEqual(outs.contactFrames, [4])
    }

    func testEachTrackAndRegionIsItsOwnContact() throws {
        let contacts = [try tool(track: 1), try tool(track: 1, region: "edge:left"), try hand(track: 2)]
        let outs = try feedContacts({ _ in contacts }, frames: 8)
        XCTAssertEqual(outs.contactFrames, [4])
        XCTAssertEqual(outs.contacts.map(\.region), ["edge:front", "edge:left", "slot:screw_1"])
        XCTAssertEqual(outs.contacts.last?.object, .hand)
    }

    /// A sent contact is reported as ended once it has been absent for t_conf, so the sequencer can
    /// keep a dismissed W6 suppressed until then (5.6.5, FR-11). A contact never sent never ends.
    func testASentContactIsReportedOnceWhenItEnds() throws {
        let touching: Set<Int> = Set(0...5).union(18...19)
        for onset in [Gate.ContactOnset.restartsOnAbsence, .keepsStart] {
            let outs = try feedContacts({ touching.contains($0) ? [try tool()] : [] }, frames: 31, onset: onset)
            XCTAssertEqual(outs.contactFrames, [4], onset.rawValue)
            // Last seen at frame 5 (0.625 s); t_conf of absence is reached at frame 9 (1.125 s).
            XCTAssertEqual(outs.indices.filter { !outs[$0].endedContacts.isEmpty }, [9], onset.rawValue)
            XCTAssertEqual(outs.flatMap(\.endedContacts), [Gate.ContactEnd(track: 1, region: "edge:front")])
        }
    }
}
