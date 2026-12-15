import Foundation
import XCTest

@testable import AnchorCore

/// Report Table 6.3's starting values (t_conf, min_time) and pyref v0's for the bench values
/// (INC-14), fixed here so that retuning config/anchor.default.json does not change what the
/// tests check. Traces run at 8 frames a second, so every time is exact in binary.
func settings(
    _ unknownFrame: Gate.UnknownFrame = .endsRun, agreement: Gate.UnobservedAgreement = .endsRun,
    onset: Gate.ContactOnset = .restartsOnAbsence
) throws -> Gate.Settings {
    try Gate.Settings(
        cHigh: 0.6, cLow: 0.3, occShare: 0.5, touchShare: 0.3, hTouch: 0.015, tConf: 0.5, minTime: 0.5,
        unknownFrame: unknownFrame, unobservedAgreement: agreement, contactOnset: onset
    )
}

let fps = 8.0
let bothModes: [Gate.UnknownFrame] = [.endsRun, .pausesRun]

/// The repository root, from this file's path (core/Tests/AnchorCoreTests/).
let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

func screw(
    _ fact: String = "screw_1", present: Double, absent: Double, hidden: Double = 0, source: String = "crop"
) throws -> Gate.Reading {
    try Gate.Reading(fact: fact, scores: ["present": present, "absent": absent], hidden: hidden, sources: [source])
}

let clearAbsent = { try screw(present: 0.05, absent: 0.9) }
let covered = { try screw(present: 0.05, absent: 0.9, hidden: 0.8) }
let unclear = { try screw(present: 0.5, absent: 0.45) }

func tool(
    track: Int = 1, _ className: String = "metal_pry_tool", classConf: Double = 0.9, height: Double = 0.005,
    tipIn: Bool = true, region: String = "edge:front", byAppearance: Bool = false
) throws -> Gate.Contact {
    try Gate.Contact(
        track: track, object: .tool(className: className, classConf: classConf, tipIn: tipIn), region: region,
        conf: classConf, heightM: height, byAppearance: byAppearance
    )
}

func hand(track: Int = 2, overlap: Double = 0.7, height: Double = 0.005, region: String = "slot:screw_1") throws
    -> Gate.Contact
{
    try Gate.Contact(track: track, object: .hand(overlap: overlap), region: region, conf: 0.8, heightM: height)
}

func frame(
    _ i: Int, _ readings: [Gate.Reading], contacts: [Gate.Contact] = [], trusted: Bool = true
) -> Gate.Frame {
    Gate.Frame(
        t: Double(i) / fps,
        observation: Gate.Observation(registrationTrusted: trusted, readings: readings, contacts: contacts)
    )
}

func skipped(_ i: Int) -> Gate.Frame {
    Gate.Frame(t: Double(i) / fps, observation: nil)
}

func screwState(_ value: String = "present", _ known: Gate.Known = .observed) -> [String: Gate.Recorded] {
    ["screw_1": Gate.Recorded(value, known)]
}

/// Runs frames through one gate. `waiting` gives the waiting facts per frame index; `custom`
/// replaces the settings that `mode` picks.
func feed(
    _ frames: [Gate.Frame], state: [String: Gate.Recorded] = screwState(), mode: Gate.UnknownFrame = .endsRun,
    with custom: Gate.Settings? = nil, waiting: (Int) -> Set<String> = { _ in [] }
) throws -> [Gate.Output] {
    var gate = Gate(settings: try custom ?? settings(mode))
    return try frames.enumerated().map { i, f in try gate.step(f, state: state, waiting: waiting(i)) }
}

extension Array where Element == Gate.Output {
    /// Frame indices at which a change was sent, with its value.
    var changeFrames: [Int] { indices.filter { !self[$0].changes.isEmpty } }
    var confirmationFrames: [Int] { indices.filter { !self[$0].confirmations.isEmpty } }
    var ambiguousFrames: [Int] { indices.filter { !self[$0].ambiguous.isEmpty } }
    var contactFrames: [Int] { indices.filter { !self[$0].contacts.isEmpty } }
    var changes: [Gate.FactUpdate] { flatMap(\.changes) }
    var contacts: [Gate.ContactEvent] { flatMap(\.contacts) }
}
