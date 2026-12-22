import XCTest

@testable import AnchorCore

/// Report 5.4.3: a track's birth, its states and its end.
final class TrackerTests: XCTestCase {
    private func makeTracker(hiddenUpdates: Int = 5) throws -> Tracker {
        Tracker(
            settings: try Tracker.Settings(
                highScore: 0.5, lowScore: 0.1, newTrackScore: 0.6, firstPassCost: 0.8, secondPassCost: 0.5,
                tentativeCost: 0.7, duplicateCost: 0.15, hiddenUpdates: hiddenUpdates))
    }

    private func seen(_ x: Double, score: Double = 0.9, y: Double = 0) throws -> Tracker.Detection {
        try Tracker.Detection(box: Tracker.Box(x1: x, y1: y, x2: x + 100, y2: y + 100), score: score)
    }

    func testATrackIsReportedFromItsSecondDetectionOnly() throws {
        var tracker = try makeTracker()
        XCTAssertEqual(tracker.update([]), [])
        XCTAssertEqual(tracker.update([try seen(0)]), [])
        let tracks = tracker.update([try seen(2)])
        XCTAssertEqual(tracks.map(\.state), [.active])
        XCTAssertEqual(tracks.map(\.detection), [0])

        // Seen once only: dropped without a word, and its identity is not used again.
        XCTAssertEqual(tracker.update([try seen(4), try seen(900)]).map(\.id), tracks.map(\.id))
        XCTAssertEqual(tracker.update([try seen(6)]).map(\.id), tracks.map(\.id))
        _ = tracker.update([try seen(8), try seen(900)])
        XCTAssertEqual(tracker.update([try seen(10), try seen(900)]).map(\.id), [1, 3])
    }

    func testTheFirstUpdateReportsItsTracksAtOnce() throws {
        var tracker = try makeTracker()
        XCTAssertEqual(tracker.update([try seen(0), try seen(500)]).map(\.id), [1, 2])
    }

    func testALowScoreKeepsATrackButNeverStartsOne() throws {
        var tracker = try makeTracker()
        _ = tracker.update([try seen(0)])
        let tracks = tracker.update([try seen(500, score: 0.3), try seen(0, score: 0.3)])
        XCTAssertEqual(tracks.map(\.id), [1])
        XCTAssertEqual(tracks.map(\.detection), [1])
        // High enough to match, too low to start a track.
        for _ in 0..<3 {
            XCTAssertEqual(tracker.update([try seen(500, score: 0.55), try seen(0, score: 0.55)]).map(\.id), [1])
        }
        // At or below the low score a detection is dropped.
        XCTAssertEqual(tracker.update([try seen(0, score: 0.1)]).map(\.state), [.hidden])
        // A hidden track comes back only on a high score.
        XCTAssertEqual(tracker.update([try seen(0, score: 0.3)]).map(\.state), [.hidden])
        XCTAssertEqual(tracker.update([try seen(0)]).map(\.state), [.active])
    }

    func testAHiddenToolKeepsItsIdentityWhileItMoves() throws {
        var tracker = try makeTracker()
        for frame in 0..<30 { _ = tracker.update([try seen(Double(frame) * 10)]) }
        for _ in 30..<35 {
            let tracks = tracker.update([])
            XCTAssertEqual(tracks.map(\.id), [1])
            XCTAssertEqual(tracks.map(\.state), [.hidden])
            XCTAssertNil(tracks[0].detection)
            XCTAssertEqual(tracks[0].velocityX, 10, accuracy: 0.5)
            XCTAssertEqual(tracks[0].velocityY, 0, accuracy: 1e-9)
        }
        let back = tracker.update([try seen(350)])
        XCTAssertEqual(back.map(\.id), [1])
        XCTAssertEqual(back.map(\.state), [.active])
        XCTAssertEqual(back[0].box.x1, 350, accuracy: 5)
    }

    func testAHiddenTrackStopsGrowing() throws {
        var tracker = try makeTracker()
        for side in stride(from: 100.0, through: 200, by: 5) {
            let box = Tracker.Box(x1: 0, y1: 0, x2: side, y2: side)
            _ = tracker.update([try Tracker.Detection(box: box, score: 0.9)])
        }
        // The update that hides it still predicts with the last velocity (ByteTrack's order).
        let heights = (0..<4).flatMap { _ in tracker.update([]).map { $0.box.y2 - $0.box.y1 } }
        XCTAssertGreaterThan(heights[0], 200)
        for height in heights { XCTAssertEqual(height, heights[0], accuracy: 1e-9) }
    }

    /// A 210-pixel-tall tool leaves the bottom of the frame, so its box is cut shorter in each
    /// frame until it is gone (review R1 on #133). The height must not go below zero.
    func testAnObjectCutOffByTheFrameEdgeKeepsAnUprightBox() throws {
        let edge = 1440.0
        for (start, speed) in [(771.0, 36.0), (933.0, 44.0)] {
            var tracker = try makeTracker()
            var hidden = 0
            for update in 0..<30 {
                let top = start + speed * Double(update)
                let box = Tracker.Box(x1: 500, y1: top, x2: 650, y2: min(top + 210, edge))
                for track in tracker.update(top < edge ? [try Tracker.Detection(box: box, score: 0.9)] : []) {
                    XCTAssertLessThan(track.box.x1, track.box.x2, "start \(start), update \(update)")
                    XCTAssertLessThan(track.box.y1, track.box.y2, "start \(start), update \(update)")
                    if track.state == .hidden { hidden += 1 }
                }
            }
            XCTAssertGreaterThan(hidden, 0)
        }
    }

    func testATrackIsLostOnceAndItsIdentityIsNotUsedAgain() throws {
        var tracker = try makeTracker(hiddenUpdates: 2)
        _ = tracker.update([try seen(0)])
        XCTAssertEqual(tracker.update([]).map(\.state), [.hidden])
        XCTAssertEqual(tracker.update([]).map(\.state), [.hidden])
        XCTAssertEqual(tracker.update([]).map(\.state), [.lost])
        XCTAssertEqual(tracker.update([]), [])
        _ = tracker.update([try seen(0)])
        XCTAssertEqual(tracker.update([try seen(0)]).map(\.id), [2])
    }

    func testOfTwoTracksOnOneBoxTheShorterLivedIsLost() throws {
        // The object jumps away, gets a second track, and drifts back onto its hidden first one.
        for (updatesBefore, lost) in [(20, 2), (3, 1)] {
            var tracker = try makeTracker(hiddenUpdates: 50)
            for _ in 0..<updatesBefore { _ = tracker.update([try seen(0)]) }
            var ends: [Int] = []
            for x in stride(from: 84.0, through: 4, by: -10) {
                ends += tracker.update([try seen(x)]).filter { $0.state == .lost }.map(\.id)
            }
            XCTAssertEqual(ends, [lost])
        }
    }

    func testBadInputIsRefused() {
        XCTAssertThrowsError(try seen(.nan))
        XCTAssertThrowsError(try seen(0, score: 1.1))
        XCTAssertThrowsError(try Tracker.Detection(box: Tracker.Box(x1: 5, y1: 0, x2: 5, y2: 9), score: 0.5))
        XCTAssertThrowsError(
            try Tracker.Settings(
                highScore: 0.1, lowScore: 0.1, newTrackScore: 0.6, firstPassCost: 0.8, secondPassCost: 0.5,
                tentativeCost: 0.7, duplicateCost: 0.15, hiddenUpdates: 5))
    }

    /// Every table of up to 4 by 4, against trying every pairing.
    func testTheAssignmentIsTheCheapest() {
        var seed: UInt64 = 42
        func next() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 40) / Double(1 << 24)
        }
        func best(_ cost: [[Double]], _ row: Int, _ used: Set<Int>) -> Double {
            guard row < cost.count else { return 0 }
            return cost[row].indices.filter { !used.contains($0) }
                .map { cost[row][$0] - 0.6 + best(cost, row + 1, used.union([$0])) }
                .reduce(best(cost, row + 1, used), min)
        }
        for rows in 0...4 {
            for columns in 0...4 {
                for _ in 0..<50 {
                    let cost = (0..<rows).map { _ in (0..<columns).map { _ in next() } }
                    let pairs = cheapestPairs(cost, limit: 0.6)
                    XCTAssertEqual(Set(pairs.map(\.row)).count, pairs.count)
                    XCTAssertEqual(Set(pairs.map(\.column)).count, pairs.count)
                    XCTAssertTrue(pairs.allSatisfy { cost[$0.row][$0.column] < 0.6 })
                    let total = pairs.reduce(0) { $0 + cost[$1.row][$1.column] - 0.6 }
                    XCTAssertEqual(total, best(cost, 0, []), accuracy: 1e-9)
                }
            }
        }
    }
}
