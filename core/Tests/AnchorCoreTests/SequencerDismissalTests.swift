import XCTest

@testable import AnchorCore

/// Dismissing a corrective warning (report 5.6.5, FR-11, UC alternative flow 1-A): the W6 goes,
/// the dismissal is logged as a disputed warning, and the same warning is not raised again until
/// the contact that caused it has ended. A hazard warning (W5) cannot be dismissed.
final class SequencerDismissalTests: XCTestCase {
    /// Screws 1 and 2 out, screw 3 still in: a pry tool at the seam is an out-of-order attempt.
    private func screwThreeIn() throws -> Sequencer {
        var seq = try makeSequencer()
        try seq.play(["power_off", "flip_device", "peel_foot", "remove_screw_1", "remove_screw_2"])
        return seq
    }

    /// End to end through the gate, at 8 frames a second with the default configuration: the pry
    /// tool touches the seam for 2 s, lifts for 1 s, and touches again. The warning is dismissed
    /// while the first contact lasts (frame 6), or after it has ended (frame 21, review R2): either
    /// way the second contact raises it again.
    func testADismissedWarningReturnsOnlyAfterItsContactEnds() throws {
        for dismissedAt in [6, 21] {
            var seq = try screwThreeIn()
            var gate = Gate(
                settings: try JSONDecoder().decode(
                    Gate.Settings.self, from: Data(contentsOf: Repo.url("config/anchor.default.json"))))
            let touching: Set<Int> = Set(0...15).union(24...31)
            var raised: [Int] = []
            var disputed: [Int] = []
            var ended: [Int] = []
            for i in 0...31 {
                let contacts = touching.contains(i) ? [try tool(track: 1, "plastic_pry_tool")] : []
                let out = try gate.step(
                    frame(i, [], contacts: contacts), state: seq.gateState, waiting: seq.gateWaiting)
                if !out.endedContacts.isEmpty { ended.append(i) }
                let report = try seq.receive(out)
                if !report.raised.isEmpty { raised.append(i) }
                if i == dismissedAt {
                    let dismissal = try seq.tap(.dismissWarning(track: 1))
                    XCTAssertEqual(dismissal.disputed.map(\.label), [.outOfOrderAttempt], "\(dismissedAt)")
                    XCTAssertEqual(seq.warnings, [], "\(dismissedAt)")
                    // A contact that has already ended cannot hold a dismissal (5.6.5).
                    let held: [Sequencer.Label] = touching.contains(i) ? [.outOfOrderAttempt] : []
                    XCTAssertEqual(seq.dismissals.map(\.warning.label), held, "\(dismissedAt)")
                    disputed.append(i)
                }
            }
            XCTAssertEqual(raised, [4, 28], "\(dismissedAt)")
            XCTAssertEqual(disputed, [dismissedAt], "\(dismissedAt)")
            XCTAssertEqual(ended, [19], "\(dismissedAt)")
            XCTAssertEqual(seq.dismissals, [], "\(dismissedAt)")
            XCTAssertEqual(seq.warnings.map(\.label), [.outOfOrderAttempt], "\(dismissedAt)")
        }
    }

    /// While its contact lasts, the same warning from the same track is not raised again, though
    /// the attempt is still reported; another track's contact is another contact.
    func testTheSameWarningIsSuppressedWhileItsContactLasts() throws {
        var seq = try screwThreeIn()
        let pry = touch(1, .tool("plastic_pry_tool"), "edge:front")
        _ = try seq.receive(gateOutput(contacts: [pry]))
        _ = try seq.tap(.dismissWarning(track: 1))

        let repeated = try seq.receive(gateOutput(contacts: [pry]))
        XCTAssertEqual(repeated.labels, [.outOfOrderAttempt])
        XCTAssertEqual(repeated.raised, [])
        XCTAssertEqual(seq.warnings, [])

        let otherTrack = try seq.receive(gateOutput(contacts: [touch(5, .tool("plastic_pry_tool"), "edge:front")]))
        XCTAssertEqual(otherTrack.raised.map(\.contact?.track), [5])

        _ = try seq.receive(gateOutput(ended: [Gate.ContactEnd(track: 1, region: "edge:front")]))
        XCTAssertEqual(seq.dismissals, [])
        XCTAssertEqual(try seq.receive(gateOutput(contacts: [pry])).raised.map(\.contact?.track), [1])
    }

    /// Dismissal does not block the action: if the warning was right, the change is still caught
    /// when it happens (5.6.5).
    func testADismissedAttemptIsStillCaughtWhenItFinishes() throws {
        var seq = try screwThreeIn()
        _ = try seq.receive(gateOutput(contacts: [touch(1, .tool("plastic_pry_tool"), "edge:front")]))
        _ = try seq.tap(.dismissWarning(track: 1))
        let forced = try seq.receive(gateOutput(changes: [update("cover", "removed")]))
        XCTAssertEqual(forced.labels, [.outOfOrder])
        XCTAssertEqual(forced.raised.map(\.label), [.outOfOrder])
    }

    /// A dismissal changes nothing in S, so a hazard rule that holds keeps holding: only evidence
    /// ends it (5.9.1). A dismissal naming a track with no W6 disputes nothing.
    func testAHazardIsNotDismissed() throws {
        var seq = try makeSequencer()
        try seq.play(accessSteps)
        let rule = try XCTUnwrap(seq.graph.hazardRules.first)
        XCTAssertTrue(seq.state.holds(rule.when))
        _ = try seq.receive(gateOutput(contacts: [touch(3, .tool("screwdriver"), "slot:ssd_screw")]))
        let before = seq.state
        let dismissal = try seq.tap(.dismissWarning(track: 3))
        XCTAssertEqual(dismissal.disputed.map(\.label), [.outOfOrderAttempt])
        XCTAssertEqual(seq.state, before)
        XCTAssertTrue(seq.state.holds(rule.when))
        XCTAssertEqual(try seq.tap(.dismissWarning(track: 9)), Sequencer.Report())
    }
}
