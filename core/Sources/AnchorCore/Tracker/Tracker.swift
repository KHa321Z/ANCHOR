import Foundation

/// The track list of report 5.4.3: hands, tools and removed parts keep their identity from frame
/// to frame by tracking-by-detection in the style of ByteTrack [33].
///
/// Each update predicts where every track is, matches the high-scoring detections to all tracks,
/// then the low-scoring ones to the active tracks still unmatched, so that a partly hidden tool
/// keeps its identity. A low score alone never starts a track. Matching uses boxes and scores
/// only: it knows no classes. The same calls always give the same tracks.
public struct Tracker: Equatable, Sendable {
    private struct Entry: Equatable, Sendable {
        let id: Int
        var motion: MotionModel
        /// Seen twice, or born in the first update. Only a confirmed track is reported.
        var confirmed: Bool
        let born: Int
        var lastSeen: Int
        var hidden = false
        var detection: Int?
    }

    public let settings: Settings
    private var entries: [Entry] = []
    private var updates = 0
    private var nextID = 1

    public init(settings: Settings) {
        self.settings = settings
    }

    /// Takes one frame's detections and returns the tracks in order of identity: the active and
    /// hidden ones, and once each those that were lost in this update.
    public mutating func update(_ detections: [Detection]) -> [Track] {
        updates += 1
        for i in entries.indices {
            entries[i].detection = nil
            if entries[i].confirmed { entries[i].motion.predict(hidden: entries[i].hidden) }
        }
        var high = detections.indices.filter { detections[$0].score >= settings.highScore }
        var low = detections.indices.filter {
            detections[$0].score > settings.lowScore && detections[$0].score < settings.highScore
        }
        let tentative = entries.indices.filter { !entries[$0].confirmed }

        // First pass: the high scores, against active and hidden tracks.
        let unmatched = match(
            entries.indices.filter { entries[$0].confirmed }, with: &high, of: detections,
            limit: settings.firstPassCost, weighsScore: true)
        // Second pass: the low scores, against the active tracks that are left.
        let unseen = match(
            unmatched.filter { !entries[$0].hidden }, with: &low, of: detections,
            limit: settings.secondPassCost, weighsScore: false)
        for i in unseen { entries[i].hidden = true }
        // A tentative track that is not seen a second time was a false detection.
        var ended = Set(
            match(tentative, with: &high, of: detections, limit: settings.tentativeCost, weighsScore: true))

        for d in high where detections[d].score >= settings.newTrackScore {
            entries.append(
                Entry(
                    id: nextID, motion: MotionModel(detections[d].box), confirmed: updates == 1, born: updates,
                    lastSeen: updates, detection: d))
            nextID += 1
        }
        for i in entries.indices where updates - entries[i].lastSeen > settings.hiddenUpdates { ended.insert(i) }
        ended.formUnion(duplicates(leavingOut: ended))

        let tracks = entries.indices.filter { entries[$0].confirmed }.map { i in
            let entry = entries[i]
            return Track(
                id: entry.id, state: ended.contains(i) ? .lost : entry.hidden ? .hidden : .active,
                box: entry.motion.box, velocityX: entry.motion.velocity.x, velocityY: entry.motion.velocity.y,
                detection: ended.contains(i) ? nil : entry.detection)
        }
        entries = entries.indices.filter { !ended.contains($0) }.map { entries[$0] }
        return tracks
    }

    /// Matches tracks to the candidate detections, takes the matched ones out of `candidates` and
    /// returns the tracks left over.
    private mutating func match(
        _ tracks: [Int], with candidates: inout [Int], of detections: [Detection], limit: Double, weighsScore: Bool
    ) -> [Int] {
        let cost = tracks.map { i -> [Double] in
            let box = entries[i].motion.box
            return candidates.map { d in
                1 - box.iou(detections[d].box) * (weighsScore ? detections[d].score : 1)
            }
        }
        let pairs = cheapestPairs(cost, limit: limit)
        for (row, column) in pairs {
            let i = tracks[row]
            entries[i].motion.update(detections[candidates[column]].box)
            entries[i].confirmed = true
            entries[i].hidden = false
            entries[i].lastSeen = updates
            entries[i].detection = candidates[column]
        }
        let matchedTracks = Set(pairs.map(\.row))
        let matchedCandidates = Set(pairs.map(\.column))
        candidates = candidates.indices.filter { !matchedCandidates.contains($0) }.map { candidates[$0] }
        return tracks.indices.filter { !matchedTracks.contains($0) }.map { tracks[$0] }
    }

    /// Of an active and a hidden track on the same box, the one seen for the shorter time.
    private func duplicates(leavingOut ended: Set<Int>) -> [Int] {
        let live = entries.indices.filter { !ended.contains($0) }
        return live.filter { !entries[$0].hidden }.flatMap { a in
            live.filter { entries[$0].hidden }.compactMap { h -> Int? in
                guard 1 - entries[a].motion.box.iou(entries[h].motion.box) < settings.duplicateCost else { return nil }
                let activeSpan = entries[a].lastSeen - entries[a].born
                let hiddenSpan = entries[h].lastSeen - entries[h].born
                return activeSpan > hiddenSpan ? h : a
            }
        }
    }
}
