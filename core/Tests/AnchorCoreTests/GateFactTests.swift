import XCTest

@testable import AnchorCore

/// Fact readings through the gate (report 5.5.1, 5.5.2, Algorithm 2), as synthetic score traces:
/// flicker, occlusion, slow change and skipped frames (PLAN.md CORE-03). Frame i is at i/8 s, so
/// a run that starts at frame i reaches t_conf = 0.5 s at frame i + 4.
final class GateFactTests: XCTestCase {
    func testLastingChangeIsSentOnceAtTConf() throws {
        let outs = try feed((0..<20).map { frame($0, [try clearAbsent()]) })
        XCTAssertEqual(outs.changeFrames, [4])
        XCTAssertEqual(
            outs.changes, [Gate.FactUpdate(fact: "screw_1", value: "absent", confidence: 0.9, sources: ["crop"])])
        XCTAssertTrue(outs.allSatisfy { $0.unknown.isEmpty && $0.confirmations.isEmpty })
    }

    /// One reading held for 2 s against S = present (observed): the two thresholds, the hidden
    /// share, and a missing detection that is never evidence (invariant 15).
    func testReadingTable() throws {
        enum Expect { case change, nothing, unknown(ambiguous: Bool) }
        let rows: [(String, Double, Double, Double, Expect)] = [
            ("clear absent", 0.05, 0.9, 0, .change),
            ("absent at c_high, present just below c_low", 0.29, 0.6, 0, .change),
            ("present at c_low blocks a clear absent", 0.3, 0.9, 0, .unknown(ambiguous: true)),
            ("absent just below c_high", 0.1, 0.59, 0, .unknown(ambiguous: true)),
            ("both values high", 0.9, 0.9, 0, .unknown(ambiguous: true)),
            ("no box at the slot: no evidence either way, not absent", 0, 0, 0, .unknown(ambiguous: true)),
            ("covered at occ_share", 0.05, 0.9, 0.5, .unknown(ambiguous: false)),
            ("D20 low visibility: no evidence, mostly hidden", 0, 0, 0.85, .unknown(ambiguous: false)),
            ("hidden just below occ_share", 0.05, 0.9, 0.49, .change),
            ("agrees with the observed state", 0.9, 0.05, 0, .nothing),
        ]
        for (name, present, absent, hidden, expect) in rows {
            let reading = try screw(present: present, absent: absent, hidden: hidden)
            let outs = try feed((0..<16).map { frame($0, [reading]) })
            XCTAssertTrue(outs.allSatisfy(\.confirmations.isEmpty), name)
            switch expect {
            case .change:
                XCTAssertEqual(outs.changeFrames, [4], name)
                XCTAssertEqual(outs.changes.map(\.value), ["absent"], name)
            case .nothing:
                XCTAssertTrue(outs.allSatisfy { $0 == Gate.Output() }, name)
            case .unknown(let ambiguous):
                XCTAssertTrue(outs.changes.isEmpty, name)
                XCTAssertTrue(outs.allSatisfy { $0.unknown == ["screw_1"] }, name)
                XCTAssertEqual(outs.ambiguousFrames, ambiguous ? [4] : [], name)
            }
        }
    }

    /// Flicker never confirms, under either reading of an unknown frame (INC-11).
    func testFlickerNeverConfirms() throws {
        let rows: [(String, (Int) throws -> Gate.Reading)] = [
            (
                "around one threshold",
                { try screw(present: $0 % 2 == 0 ? 0.35 : 0.65, absent: $0 % 2 == 0 ? 0.65 : 0.35) }
            ),
            ("clear and unclear in turn", { $0 % 2 == 0 ? try clearAbsent() : try unclear() }),
            ("absent and present in turn", { $0 % 2 == 0 ? try clearAbsent() : try screw(present: 0.9, absent: 0.1) }),
        ]
        for (name, reading) in rows {
            for mode in bothModes {
                let outs = try feed((0..<40).map { frame($0, [try reading($0)]) }, mode: mode)
                XCTAssertEqual(outs.changes, [], "\(name), \(mode)")
            }
        }
    }

    /// Clear two frames in three: a run never lasts t_conf, but its clear time adds up when an
    /// unknown frame only pauses it. That is the trade-off Table 5.15 names (INC-11).
    func testShortDropoutsConfirmOnlyWhenUnknownFramesPause() throws {
        let frames = try (0..<40).map { frame($0, [$0 % 3 == 0 ? try unclear() : try clearAbsent()]) }
        XCTAssertEqual(try feed(frames, mode: .endsRun).changeFrames, [])
        // Segments 1-2, 4-5 and 7-8 bank 0.375 s; frame 11 adds the last 0.125 s.
        XCTAssertEqual(try feed(frames, mode: .pausesRun).changeFrames, [11])
    }

    /// A hand covers the slot for frames 3 to 7, inside a run that began at frame 0.
    func testOcclusionEndsOrPausesTheRun() throws {
        let frames = try (0..<20).map { frame($0, [(3...7).contains($0) ? try covered() : try clearAbsent()]) }
        for (mode, expected) in [(Gate.UnknownFrame.endsRun, [12]), (.pausesRun, [10])] {
            let outs = try feed(frames, mode: mode)
            XCTAssertEqual(outs.changeFrames, expected, "\(mode)")
            XCTAssertTrue((3...7).allSatisfy { outs[$0].unknown == ["screw_1"] }, "\(mode)")
            XCTAssertEqual(outs.ambiguousFrames, [], "covered is not ambiguous, \(mode)")
        }
    }

    /// The screw comes out slowly: absent rises from 0 to 1 over 4 s. It reads clear present
    /// up to frame 9, unclear from 10 to 22, and clear absent from frame 23.
    func testSlowChangeIsSentOnceItIsClearAndLasting() throws {
        let ramp = { (i: Int) in try screw(present: 1 - Double(min(i, 32)) / 32, absent: Double(min(i, 32)) / 32) }
        let outs = try feed((0..<40).map { frame($0, [try ramp($0)]) })
        XCTAssertEqual(outs.ambiguousFrames, [14])
        XCTAssertEqual(outs.changeFrames, [27])
        XCTAssertEqual(outs.changes.first?.confidence, 25.0 / 32, "the mean of frames 23 to 27")

        // The same change seen only on every fourth frame; the change check skips the rest.
        let sparse = try feed((0..<40).map { $0 % 4 == 0 ? frame($0, [try ramp($0)]) : skipped($0) })
        XCTAssertEqual(sparse.ambiguousFrames, [16])
        XCTAssertEqual(sparse.changeFrames, [28])
        XCTAssertEqual(sparse.changes.first?.confidence, (24.0 * 4 + 28) / 5 / 32, "frame 24 counts four times")
    }

    func testSkippedFramesStillAdvanceTime() throws {
        let still = try feed([frame(0, [try clearAbsent()])] + (1..<12).map(skipped))
        XCTAssertEqual(still.changeFrames, [4])
        // The hole is seen just before the scene goes still, once the hand has moved away.
        let handAway = try feed(
            (0..<4).map { frame($0, [try covered()]) } + [frame(4, [try clearAbsent()])] + (5..<12).map(skipped))
        XCTAssertEqual(handAway.changeFrames, [8])
    }

    func testNothingIsReadBeforeTheFirstProcessedFrame() throws {
        let outs = try feed(
            [skipped(0), skipped(1)], state: screwState().merging(["cover": .init("attached", .assumed)]) { $1 })
        XCTAssertEqual(outs.map(\.unknown), [["cover", "screw_1"], ["cover", "screw_1"]])
    }

    /// Runs are measured in seconds: 8 and 32 frames a second confirm at the same time.
    func testFrameRateDoesNotChangeWhenAChangeIsSent() throws {
        var gate = Gate(settings: try settings())
        let reading = try clearAbsent()
        var times: [Double] = []
        for t in (0..<64).map({ Double($0) / 32 }) {
            let seen = Gate.Observation(registrationTrusted: true, readings: [reading])
            if !(try gate.step(Gate.Frame(t: t, observation: seen), state: screwState()).changes.isEmpty) {
                times.append(t)
            }
        }
        XCTAssertEqual(times, [0.5])
        XCTAssertEqual(try feed((0..<8).map { frame($0, [reading]) }).changeFrames.map { Double($0) / fps }, [0.5])
    }

    func testAssumedOrInferredValueIsConfirmedNotChanged() throws {
        let present = try screw(present: 0.9, absent: 0.05)
        for known in [Gate.Known.assumed, .inferred] {
            let outs = try feed((0..<10).map { frame($0, [present]) }, state: screwState("present", known))
            XCTAssertEqual(outs.confirmationFrames, [4])
            XCTAssertEqual(outs.flatMap(\.confirmations).map(\.value), ["present"])
            XCTAssertEqual(outs.changes, [])
            // A different clear value is still a change.
            XCTAssertEqual(
                try feed((0..<10).map { frame($0, [try clearAbsent()]) }, state: screwState("present", known))
                    .changeFrames, [4])
        }
    }

    /// A captive screw's head stays in its hole: present agrees with loosened (5.5.2, D20). An
    /// observed `loosened` is never changed by it. An assumed or inferred one is left alone under
    /// the prose reading, the default, and changed to present under Algorithm 2's `=` (INC-33).
    func testHeadInItsHoleAgreesWithLoosened() throws {
        let present = try screw(present: 0.9, absent: 0.05)
        let rows: [(Gate.Known, Gate.UnobservedAgreement, [Int])] = [
            (.observed, .endsRun, []),
            (.observed, .sendsChange, []),
            (.assumed, .endsRun, []),
            (.inferred, .endsRun, []),
            (.assumed, .sendsChange, [4]),
            (.inferred, .sendsChange, [4]),
        ]
        for (known, agreement, changeFrames) in rows {
            let name = "\(known) loosened, \(agreement.rawValue)"
            let custom = try settings(agreement: agreement)
            let state = screwState("loosened", known)
            let outs = try feed((0..<10).map { frame($0, [present]) }, state: state, with: custom)
            XCTAssertEqual(outs.changeFrames, changeFrames, name)
            XCTAssertEqual(outs.changes.map(\.value), changeFrames.map { _ in "present" }, name)
            XCTAssertEqual(outs.confirmationFrames, [], name)
            XCTAssertTrue(outs.allSatisfy { $0.unknown.isEmpty && $0.ambiguous.isEmpty }, name)
            // An empty hole is a change whichever the reading.
            let absent = try feed((0..<10).map { frame($0, [try clearAbsent()]) }, state: state, with: custom)
            XCTAssertEqual(absent.changeFrames, [4], name)
        }
    }

    func testConfidenceIsTheMeanScoreAndSourcesAreMerged() throws {
        let scores = [0.7, 0.8, 0.9, 0.6, 1.0]
        let outs = try feed(
            scores.indices.map {
                frame($0, [try screw(present: 0, absent: scores[$0], source: $0 == 2 ? "detector" : "crop")])
            })
        let change = try XCTUnwrap(outs.changes.first)
        XCTAssertEqual(change.confidence, 0.8, accuracy: 1e-12)
        XCTAssertEqual(change.sources, ["crop", "detector"])
    }

    /// One untrusted frame ends every run, under either option (5.5.2; INC-33), and makes every
    /// fact in S unknown (invariant 10).
    func testUntrustedRegistrationReadsNothingAndEndsEveryRun() throws {
        let state = screwState().merging(["battery_connector": .init("plugged", .assumed)]) { $1 }
        let frames = try (0..<12).map { frame($0, [try clearAbsent()], trusted: $0 != 3) }
        for mode in bothModes {
            let outs = try feed(frames, state: state, mode: mode)
            XCTAssertEqual(outs.changeFrames, [8], "\(mode)")
            XCTAssertEqual(outs[3].unknown, ["battery_connector", "screw_1"], "\(mode)")
        }
    }

    /// The change is sent at frame 4; the sequencer then waits for the VLM, which rejects it, so
    /// S stays present. The same change is never sent twice (5.5.2).
    func testWaitingFactIsLeftAloneAndAChangeIsNeverSentTwice() throws {
        for mode in bothModes {
            let outs = try feed((0..<24).map { frame($0, [try clearAbsent()]) }, mode: mode) {
                (5...10).contains($0) ? ["screw_1"] : []
            }
            XCTAssertEqual(outs.changeFrames, [4], "\(mode)")
            XCTAssertTrue((5...10).allSatisfy { outs[$0].unknown == ["screw_1"] }, "\(mode)")
        }
    }

    /// A run not yet sent when its fact starts waiting, or when its fact is not read, must not
    /// reach t_conf unseen and be sent on one frame (invariant 9; INC-33).
    func testUnreadOrWaitingFactInterruptsAnUnsentRun() throws {
        let other = try screw("screw_2", present: 0.9, absent: 0.05)
        let state = screwState().merging(["screw_2": .init("present", .observed)]) { $1 }
        let unread = try (0..<20).map { frame($0, (3...9).contains($0) ? [other] : [try clearAbsent()]) }
        let waitingFrames = try (0..<20).map { frame($0, [try clearAbsent()]) }
        for (mode, expected) in [(Gate.UnknownFrame.endsRun, [14]), (.pausesRun, [12])] {
            let outs = try feed(unread, state: state, mode: mode)
            XCTAssertEqual(outs.changeFrames, expected, "unread, \(mode)")
            XCTAssertTrue((3...9).allSatisfy { outs[$0].unknown.isEmpty }, "an unread fact is not in Unk, \(mode)")
            let waited = try feed(waitingFrames, mode: mode) { (3...9).contains($0) ? ["screw_1"] : [] }
            XCTAssertEqual(waited.changeFrames, expected, "waiting, \(mode)")
        }
    }

    /// Reported once when unclear and uncovered for t_conf; a covering hand restarts the count, and
    /// the fact is reported again only after it has read clear.
    func testAmbiguousIsReportedOnceUntilItReadsClear() throws {
        let reading = { (i: Int) -> Gate.Reading in
            switch i {
            case 3, 13: return try covered()
            case 31: return try screw(present: 0.9, absent: 0.05)
            default: return try unclear()
            }
        }
        XCTAssertEqual(try feed((0..<41).map { frame($0, [try reading($0)]) }).ambiguousFrames, [8, 36])
    }

    func testFactsAreReadIndependently() throws {
        let state = screwState().merging(["screw_2": .init("present", .observed)]) { $1 }
        let readings = [try clearAbsent(), try screw("screw_2", present: 0.05, absent: 0.9, hidden: 0.9)]
        let outs = try feed((0..<8).map { frame($0, readings) }, state: state)
        XCTAssertEqual(outs.changes.map(\.fact), ["screw_1"])
        XCTAssertTrue(outs.allSatisfy { $0.unknown == ["screw_2"] })
    }

    func testTimeComesFromTheFrameAndNeverGoesBack() throws {
        var gate = Gate(settings: try settings())
        _ = try gate.step(skipped(8), state: [:])
        XCTAssertThrowsError(try gate.step(skipped(4), state: [:])) {
            XCTAssertEqual($0 as? Gate.StepError, .timeWentBack(previous: 1, now: 0.5))
        }
        for t in [-1, Double.nan, .infinity] {
            XCTAssertThrowsError(try gate.step(Gate.Frame(t: t, observation: nil), state: [:])) {
                XCTAssertNotNil($0 as? Gate.StepError)
            }
        }
    }

    /// Two frames with the same time are accepted: the second adds its score to the average but
    /// no time to the run (INC-33).
    func testEqualTimesAddScoreButNoTime() throws {
        let strong = try screw(present: 0.05, absent: 0.9)
        let weak = try screw(present: 0.05, absent: 0.7)
        let frames = [frame(0, [strong]), frame(0, [weak])] + (1...4).map { frame($0, [strong]) }
        let outs = try feed(frames)
        XCTAssertEqual(outs.changeFrames, [5])
        XCTAssertEqual(outs.changes.map(\.confidence), [(0.9 * 5 + 0.7) / 6])
    }

    /// No clock, randomness or I/O: the same frames give the same outputs.
    func testSameInputsGiveSameOutputs() throws {
        let frames = try (0..<40).map { i in
            frame(
                i, [i % 5 == 0 ? try unclear() : try clearAbsent(), try screw("screw_2", present: 0.4, absent: 0.4)],
                contacts: [try tool(height: i % 7 == 0 ? 0.04 : 0.005)]
            )
        }
        for mode in bothModes {
            XCTAssertEqual(try feed(frames, mode: mode), try feed(frames, mode: mode))
        }
    }
}
