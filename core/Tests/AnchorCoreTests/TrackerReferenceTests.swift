import Foundation
import XCTest

@testable import AnchorCore

/// CORE-11's acceptance: on the synthetic clips of core/Tests/Tracker/, the tracker gives each
/// box the identity that Ultralytics' ByteTrack gave it. The clips are made up, so this says
/// nothing about real detections.
final class TrackerReferenceTests: XCTestCase {
    private struct Frame: Decodable {
        let boxes: [[Double]]
        let objects: [Int?]
    }

    private struct Reference: Decodable {
        struct Settings: Decodable {
            let track_high_thresh: Double
            let track_low_thresh: Double
            let new_track_thresh: Double
            let track_buffer: Int
            let match_thresh: Double
        }
        let settings: Settings
        let detections_sha256: [String: String]
    }

    private let folder = repoRoot.appendingPathComponent("core/Tests/Tracker")
    private let framesPerSecond = 30.0

    private func lines<T: Decodable>(_ file: String, as type: T.Type) throws -> [T] {
        try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
            .split(separator: "\n").map { try JSONDecoder().decode(type, from: Data($0.utf8)) }
    }

    func testIdentitiesMatchTheReferenceOnAtLeast95PercentOfFrames() throws {
        let data = try Data(contentsOf: folder.appendingPathComponent("reference.json"))
        let reference = try JSONDecoder().decode(Reference.self, from: data)
        // The last three are constants inside the reference's code, not in its settings.
        let settings = try Tracker.Settings(
            highScore: reference.settings.track_high_thresh, lowScore: reference.settings.track_low_thresh,
            newTrackScore: reference.settings.new_track_thresh, firstPassCost: reference.settings.match_thresh,
            secondPassCost: 0.5, tentativeCost: 0.7, duplicateCost: 0.15,
            hiddenUpdates: reference.settings.track_buffer)
        let clips = reference.detections_sha256.keys.sorted()
        XCTAssertEqual(clips, ["crossing", "low-confidence", "mixed", "occlusion"])

        var frames = 0
        var matched = 0
        var switches = (ours: 0, reference: 0)
        for clip in clips {
            let input = try lines("\(clip).detections.jsonl", as: Frame.self)
            let expected = try lines("\(clip).reference.jsonl", as: [Int?].self)
            XCTAssertEqual(input.count, expected.count)
            var tracker = Tracker(settings: settings)
            let actual = try input.map { try identities(tracker.update(detections($0.boxes)), count: $0.boxes.count) }

            let same = matchingFrames(actual, expected)
            let ours = identitySwitches(actual, objects: input.map(\.objects))
            let theirs = identitySwitches(expected, objects: input.map(\.objects))
            print("CORE-11 \(clip): \(same) of \(input.count) frames match; switches \(ours), reference \(theirs)")
            XCTAssertGreaterThanOrEqual(Double(same), 0.95 * Double(input.count), clip)
            frames += input.count
            matched += same
            switches.ours += ours
            switches.reference += theirs
        }
        let minutes = Double(frames) / framesPerSecond / 60
        print(
            "CORE-11 all clips: \(matched) of \(frames) frames match; switches per minute",
            Double(switches.ours) / minutes, "reference", Double(switches.reference) / minutes)
    }

    /// The measure itself: a swap, a new identity or a missing one must count against a frame.
    func testTheMeasureCountsMismatchesAndSwitches() {
        let expected: [[Int?]] = [[1, 2], [1, 2], [1, 2], [1, nil]]
        XCTAssertEqual(matchingFrames([[7, 5], [7, 5], [7, 5], [7, nil]], expected), 4)
        XCTAssertEqual(matchingFrames([[7, 5], [5, 7], [7, 5], [7, nil]], expected), 3)
        XCTAssertEqual(matchingFrames([[7, 5], [7, 6], [7, 6], [7, nil]], expected), 2)
        XCTAssertEqual(matchingFrames([[7, 5], [7, nil], [7, 5], [7, 5]], expected), 2)

        let objects: [[Int?]] = [[0, 1], [1, 0], [0, nil], [0, 1]]
        XCTAssertEqual(identitySwitches([[1, 2], [2, 1], [1, 9], [1, 2]], objects: objects), 0)
        XCTAssertEqual(identitySwitches([[1, 2], [1, 2], [2, nil], [2, 3]], objects: objects), 3)
    }

    private func detections(_ boxes: [[Double]]) throws -> [Tracker.Detection] {
        try boxes.map {
            try Tracker.Detection(box: Tracker.Box(x1: $0[0], y1: $0[1], x2: $0[2], y2: $0[3]), score: $0[4])
        }
    }

    private func identities(_ tracks: [Tracker.Track], count: Int) -> [Int?] {
        var ids = [Int?](repeating: nil, count: count)
        for track in tracks {
            if let d = track.detection { ids[d] = track.id }
        }
        return ids
    }

    /// Frames in which every box has the same identity in both runs. The numbers may differ: an
    /// identity stands for the one it first met, one to one, for the whole clip.
    private func matchingFrames(_ actual: [[Int?]], _ expected: [[Int?]]) -> Int {
        var toExpected: [Int: Int] = [:]
        var toActual: [Int: Int] = [:]
        return zip(actual, expected).filter { ours, theirs in
            var same = ours.count == theirs.count
            for (a, e) in zip(ours, theirs) {
                guard let a, let e else {
                    same = same && a == nil && e == nil
                    continue
                }
                if toExpected[a] == nil, toActual[e] == nil {
                    toExpected[a] = e
                    toActual[e] = a
                }
                same = same && toExpected[a] == e
            }
            return same
        }.count
    }

    /// Times a true object's identity differs from the last one it had.
    private func identitySwitches(_ ids: [[Int?]], objects: [[Int?]]) -> Int {
        var last: [Int: Int] = [:]
        var switches = 0
        for (id, object) in zip(ids.joined(), objects.joined()) {
            guard let id, let object else { continue }
            if let before = last[object], before != id { switches += 1 }
            last[object] = id
        }
        return switches
    }
}
