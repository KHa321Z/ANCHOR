import Foundation

// Contract C10, widget commands (`contracts/widget-commands.schema.json`): what the trigger policy
// hands the renderer after each run (report 6.6.1, Tables 5.12 and 5.14; ADR-BOOT-03-widget-
// commands). Field names follow C10 one for one. `encoded()` writes sorted keys and leaves out
// absent optional fields, so the same commands always give the same bytes.

/// A C8 asset name, such as a W2 arrow (`contracts/asset-manifest.schema.json`).
public typealias AssetName = GraphIdentifier<AssetNameTag>
public enum AssetNameTag {}

/// One run of the trigger policy: every widget to show, in priority order, and the screen state.
/// A snapshot, not a delta, so a lost message cannot leave a stale hazard on screen.
public struct WidgetCommands: Codable, Equatable, Sendable {
    /// The C10 version this code writes. It reads any 0.1.x.
    public static let version = "0.1.0"

    public let schemaVersion: String
    /// Seconds since the session started.
    public let t: Double
    /// The policy's run number, from 0, one more each run.
    public let seq: Int
    /// The current step; nil once no step is left.
    public let step: StepID?
    /// The displayed step: the current step's plan group (report 5.2.3).
    public let group: Int?
    public let screenState: ScreenState
    /// In priority order: W5, W6, W3, W1, W2, W4 (invariant 8). A hazard's W1 ranks with its W5.
    public let widgets: [WidgetCommand]

    /// Report 4.8: normal (S4), corrective (S5) while a W6 is shown, hazard (S6) while a hazard
    /// rule's or the VLM's W5 is shown.
    public enum ScreenState: String, VocabularyTerm {
        case normal, corrective, hazard
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version", t, seq, step, group, screenState = "screen_state", widgets
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(String.self, forKey: .schemaVersion)
        guard schemaVersion.hasPrefix("0.1.") else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion, in: c, debugDescription: "C10 \(schemaVersion) is not 0.1.x")
        }
        t = try c.decode(Double.self, forKey: .t)
        seq = try c.decode(Int.self, forKey: .seq)
        step = try c.decodeIfPresent(StepID.self, forKey: .step)
        group = try c.decodeIfPresent(Int.self, forKey: .group)
        screenState = try c.decode(ScreenState.self, forKey: .screenState)
        widgets = try c.decode([WidgetCommand].self, forKey: .widgets)
    }

    init(t: Double, seq: Int, step: StepID?, group: Int?, screenState: ScreenState, widgets: [WidgetCommand]) {
        schemaVersion = Self.version
        self.t = t
        self.seq = seq
        self.step = step
        self.group = group
        self.screenState = screenState
        self.widgets = widgets
    }

    /// The commands as C10 JSON: sorted keys, two-space indents, and a final line feed.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(self) + Data("\n".utf8)
    }
}

/// One widget to draw (C10 `command`).
public struct WidgetCommand: Codable, Equatable, Sendable {
    /// Stable while the widget stays on screen, so the renderer updates it in place.
    public let id: String
    public let origin: Origin
    /// The step it belongs to.
    public let step: StepID?
    public let anchor: Anchor
    /// The facts it is drawn on; empty unless it is anchored to a part. The markers of one
    /// displayed step are one W1 with several targets (report 6.6.1 step 5).
    public let targets: [FactID]
    public let face: Face?
    /// p (Table 5.11), or nil for a safety override.
    public let confidence: Double?
    /// Shown without a threshold test, because its rule holds on an assumed value (5.9.3).
    public let override: Bool
    /// On a W1: the id of the W5 it goes with; it uses the W5 threshold (5.9.1).
    public let forHazard: String?
    /// Why it is dimmed, in C10's order; dimmed when not empty.
    public let dimReasons: [DimReason]
    /// Announce it: false for a widget kept from the last run (6.6.1 step 3).
    public let isNew: Bool
    public let content: Content

    public var widgetClass: WidgetClass { content.widgetClass }
    public var dimmed: Bool { !dimReasons.isEmpty }
    /// Only a W6 can be dismissed (invariant 14, FR-11).
    public var dismissible: Bool { widgetClass == .w6 }

    /// The proposal's source (Tables 5.11 and 5.13).
    public enum Origin: String, VocabularyTerm {
        case step
        case hazardRule = "hazard_rule"
        case stepNote = "step_note"
        case sequencer, vlm, stall
        case reassemblyException = "reassembly_exception"
    }

    /// Table 5.14.
    public enum Anchor: String, VocabularyTerm {
        case part, face, screen
    }

    /// Report 6.6.1 step 6 and Table 5.14, and invariant 10.
    public enum DimReason: String, VocabularyTerm {
        case hazard, corrective
        case stepNote = "step_note"
        case notVisible = "not_visible"
        case unregistered
    }

    /// What the widget shows, by class (Table 5.12).
    public enum Content: Equatable, Sendable {
        case highlight(Highlight)
        case movement(Movement)
        case tool(Tool)
        case information(Information)
        case hazard(Hazard)
        case corrective(Corrective)

        public var widgetClass: WidgetClass {
            switch self {
            case .highlight: .w1
            case .movement: .w2
            case .tool: .w3
            case .information: .w4
            case .hazard: .w5
            case .corrective: .w6
            }
        }
    }

    /// W1: an outline or mask on a part, or a ring on a screw (INC-08).
    public struct Highlight: Codable, Equatable, Sendable {
        public enum Shape: String, VocabularyTerm {
            case outline, mask, ring, box
        }

        public let shape: Shape
        /// Targets whose action is done, drawn with a tick. Left out when empty.
        public let done: [FactID]

        public init(shape: Shape, done: [FactID] = []) {
            self.shape = shape
            self.done = done
        }

        enum CodingKeys: String, CodingKey { case shape, done }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            shape = try c.decode(Shape.self, forKey: .shape)
            done = try c.decodeIfPresent([FactID].self, forKey: .done) ?? []
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(shape, forKey: .shape)
            if !done.isEmpty { try c.encode(done, forKey: .done) }
        }
    }

    /// W2: the step's structured motion, drawn with a C8 motion asset.
    public struct Movement: Codable, Equatable, Sendable {
        public let motion: [Motion]
        public let asset: AssetName
        /// Draw the faint outline of the expected end position (the completion cue, Table 5.12).
        public let endCue: Bool

        public init(motion: [Motion], asset: AssetName, endCue: Bool) {
            self.motion = motion
            self.asset = asset
            self.endCue = endCue
        }

        enum CodingKeys: String, CodingKey { case motion, asset, endCue = "end_cue" }
    }

    /// W3: the tool, with the screwdriver bit from the fastener group.
    public struct Tool: Codable, Equatable, Sendable {
        public let tool: ToolName
        /// Written as null when the step has no bit.
        public let bit: String?
        /// The C9 tool class seen instead, for a wrong-tool warning.
        public let wrongTool: ClassName?

        public init(tool: ToolName, bit: String?, wrongTool: ClassName? = nil) {
            self.tool = tool
            self.bit = bit
            self.wrongTool = wrongTool
        }

        enum CodingKeys: String, CodingKey { case tool, bit, wrongTool = "wrong_tool" }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tool = try c.decode(ToolName.self, forKey: .tool)
            bit = try c.decodeIfPresent(String.self, forKey: .bit)
            wrongTool = try c.decodeIfPresent(ClassName.self, forKey: .wrongTool)
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(tool, forKey: .tool)
            try c.encode(bit, forKey: .bit)
            try c.encodeIfPresent(wrongTool, forKey: .wrongTool)
        }
    }

    /// W4: short text (Table 5.12).
    public struct Information: Codable, Equatable, Sendable {
        public enum Kind: String, VocabularyTerm {
            case step, reminder, pending
            case screwMap = "screw_map"
            case answer
        }

        /// One fastener group's length and the slots it goes in.
        public struct ScrewLength: Codable, Equatable, Sendable {
            public let fastener: FastenerGroupID
            public let lengthMM: Double
            public let targets: [FactID]

            enum CodingKeys: String, CodingKey { case fastener, lengthMM = "length_mm", targets }
        }

        public let kind: Kind
        public let text: String
        /// For `pending`: the skipped steps and the facts of the deferred fixes, as graph ids.
        public let pending: [String]?
        public let screwMap: [ScrewLength]?

        public init(kind: Kind, text: String, pending: [String]? = nil, screwMap: [ScrewLength]? = nil) {
            self.kind = kind
            self.text = text
            self.pending = pending
            self.screwMap = screwMap
        }

        enum CodingKeys: String, CodingKey { case kind, text, pending, screwMap = "screw_map" }
    }

    /// W5: a warning that the device is in a dangerous state, or a step's own hazard note.
    public struct Hazard: Codable, Equatable, Sendable {
        public let text: String
        /// The C1 hazard rule, for a rule's warning.
        public let rule: HazardRuleID?
        /// The fact the warning is about.
        public let part: FactID?

        public init(text: String, rule: HazardRuleID? = nil, part: FactID? = nil) {
            self.text = text
            self.rule = rule
            self.part = part
        }
    }

    /// W6: a detected mistake and the steps that fix it (Table 5.13).
    public struct Corrective: Codable, Equatable, Sendable {
        public let label: Sequencer.Label
        public let mistake: Sequencer.MistakeKind?
        public let text: String
        /// The recovery path, as graph step ids; empty when the fix is deferred to reassembly.
        public let fix: [StepID]
        /// Parts to check for damage.
        public let checkDamage: [FactID]?

        public init(
            label: Sequencer.Label, mistake: Sequencer.MistakeKind?, text: String, fix: [StepID],
            checkDamage: [FactID]? = nil
        ) {
            self.label = label
            self.mistake = mistake
            self.text = text
            self.fix = fix
            self.checkDamage = checkDamage
        }

        enum CodingKeys: String, CodingKey { case label, mistake, text, fix, checkDamage = "check_damage" }
    }

    init(
        id: String, origin: Origin, step: StepID?, anchor: Anchor, targets: [FactID], face: Face?,
        confidence: Double?, forHazard: String?, dimReasons: [DimReason], isNew: Bool, content: Content
    ) {
        self.id = id
        self.origin = origin
        self.step = step
        self.anchor = anchor
        self.targets = targets
        self.face = face
        self.confidence = confidence
        override = confidence == nil
        self.forHazard = forHazard
        self.dimReasons = dimReasons
        self.isNew = isNew
        self.content = content
    }

    enum CodingKeys: String, CodingKey {
        case id, widgetClass = "class", origin, step, anchor, targets, face, confidence, override
        case forHazard = "for_hazard", dimmed, dimReasons = "dim_reasons", dismissible, isNew = "new", content
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        origin = try c.decode(Origin.self, forKey: .origin)
        step = try c.decodeIfPresent(StepID.self, forKey: .step)
        anchor = try c.decode(Anchor.self, forKey: .anchor)
        targets = try c.decodeIfPresent([FactID].self, forKey: .targets) ?? []
        face = try c.decodeIfPresent(Face.self, forKey: .face)
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence)
        override = try c.decode(Bool.self, forKey: .override)
        // A safety override has no confidence, and only an override (5.9.3; review R4 on #132).
        guard override == (confidence == nil) else {
            throw DecodingError.dataCorruptedError(
                forKey: .override, in: c, debugDescription: "override must be true exactly when confidence is null")
        }
        forHazard = try c.decodeIfPresent(String.self, forKey: .forHazard)
        dimReasons = try c.decodeIfPresent([DimReason].self, forKey: .dimReasons) ?? []
        isNew = try c.decode(Bool.self, forKey: .isNew)
        switch try c.decode(WidgetClass.self, forKey: .widgetClass) {
        case .w1: content = .highlight(try c.decode(Highlight.self, forKey: .content))
        case .w2: content = .movement(try c.decode(Movement.self, forKey: .content))
        case .w3: content = .tool(try c.decode(Tool.self, forKey: .content))
        case .w4: content = .information(try c.decode(Information.self, forKey: .content))
        case .w5: content = .hazard(try c.decode(Hazard.self, forKey: .content))
        case .w6: content = .corrective(try c.decode(Corrective.self, forKey: .content))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(widgetClass, forKey: .widgetClass)
        try c.encode(origin, forKey: .origin)
        try c.encodeIfPresent(step, forKey: .step)
        try c.encode(anchor, forKey: .anchor)
        if !targets.isEmpty { try c.encode(targets, forKey: .targets) }
        try c.encodeIfPresent(face, forKey: .face)
        try c.encode(confidence, forKey: .confidence)  // null for an override
        try c.encode(override, forKey: .override)
        try c.encodeIfPresent(forHazard, forKey: .forHazard)
        try c.encode(dimmed, forKey: .dimmed)
        if !dimReasons.isEmpty { try c.encode(dimReasons, forKey: .dimReasons) }
        try c.encode(dismissible, forKey: .dismissible)
        try c.encode(isNew, forKey: .isNew)
        switch content {
        case .highlight(let value): try c.encode(value, forKey: .content)
        case .movement(let value): try c.encode(value, forKey: .content)
        case .tool(let value): try c.encode(value, forKey: .content)
        case .information(let value): try c.encode(value, forKey: .content)
        case .hazard(let value): try c.encode(value, forKey: .content)
        case .corrective(let value): try c.encode(value, forKey: .content)
        }
    }
}
