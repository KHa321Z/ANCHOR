import Foundation

extension Tracker {
    /// An upright box in full-resolution frame pixels, `(x1, y1)` its top-left corner.
    public struct Box: Equatable, Sendable {
        public let x1: Double
        public let y1: Double
        public let x2: Double
        public let y2: Double

        public init(x1: Double, y1: Double, x2: Double, y2: Double) {
            self.x1 = x1
            self.y1 = y1
            self.x2 = x2
            self.y2 = y2
        }

        /// Intersection over union, 0 to 1.
        func iou(_ other: Box) -> Double {
            let width = min(x2, other.x2) - max(x1, other.x1)
            let height = min(y2, other.y2) - max(y1, other.y1)
            guard width > 0, height > 0 else { return 0 }
            let shared = width * height
            return shared / ((x2 - x1) * (y2 - y1) + (other.x2 - other.x1) * (other.y2 - other.y1) - shared)
        }
    }

    /// One detected hand, tool or removed part in one frame.
    public struct Detection: Equatable, Sendable {
        public let box: Box
        public let score: Double

        public init(box: Box, score: Double) throws {
            guard [box.x1, box.y1, box.x2, box.y2].allSatisfy(\.isFinite), box.x1 < box.x2, box.y1 < box.y2 else {
                throw InputError.badBox(box)
            }
            guard (0...1).contains(score) else { throw InputError.notAScore(score) }
            self.box = box
            self.score = score
        }
    }

    /// Input no detector should give.
    public enum InputError: Error, Equatable {
        case badBox(Box)
        case notAScore(Double)
    }

    /// A track's state (report 5.4.3). ByteTrack calls the three tracked, lost and removed.
    public enum State: Equatable, Sendable {
        /// Matched to a detection in this frame.
        case active
        /// Not matched in this frame, but its identity is kept.
        case hidden
        /// Its identity has ended. Reported once, in the frame it ends.
        case lost
    }

    /// One moving object (report 5.4.3).
    public struct Track: Equatable, Sendable {
        /// The identity, never used again after the track is lost (C2 `track`).
        public let id: Int
        public let state: State
        /// The filtered box, or the predicted one while the track is not active.
        public let box: Box
        /// Pixels per update that the centre moves.
        public let velocityX: Double
        public let velocityY: Double
        /// The index of the matched detection in this frame's list, nil unless active.
        public let detection: Int?
    }

    /// ByteTrack's settings. Not in `config/anchor.default.json` yet, so the caller gives every
    /// value and there are no defaults here (notes/CORE-11.md). A cost is 1 - IoU, and in the
    /// first pass and for tentative tracks 1 - IoU x score.
    public struct Settings: Equatable, Sendable {
        /// A detection scoring at least this joins the first pass.
        public let highScore: Double
        /// One between this and `highScore` joins the second pass; one at or below it is dropped.
        public let lowScore: Double
        /// An unmatched detection scoring at least this starts a track.
        public let newTrackScore: Double
        /// The highest cost at which the first pass matches.
        public let firstPassCost: Double
        /// The same for the second pass.
        public let secondPassCost: Double
        /// The same for a tentative track's second detection.
        public let tentativeCost: Double
        /// Below this cost, an active and a hidden track are the same object.
        public let duplicateCost: Double
        /// Updates a track stays hidden before it is lost.
        public let hiddenUpdates: Int

        public init(
            highScore: Double, lowScore: Double, newTrackScore: Double, firstPassCost: Double,
            secondPassCost: Double, tentativeCost: Double, duplicateCost: Double, hiddenUpdates: Int
        ) throws {
            let shares = [
                highScore, lowScore, newTrackScore, firstPassCost, secondPassCost, tentativeCost, duplicateCost,
            ]
            guard shares.allSatisfy((0...1).contains), lowScore < highScore, hiddenUpdates >= 0 else {
                throw SettingsError.outOfRange
            }
            self.highScore = highScore
            self.lowScore = lowScore
            self.newTrackScore = newTrackScore
            self.firstPassCost = firstPassCost
            self.secondPassCost = secondPassCost
            self.tentativeCost = tentativeCost
            self.duplicateCost = duplicateCost
            self.hiddenUpdates = hiddenUpdates
        }
    }

    public enum SettingsError: Error, Equatable {
        /// A score or cost outside 0 to 1, `lowScore` not below `highScore`, or a negative count.
        case outOfRange
    }
}
