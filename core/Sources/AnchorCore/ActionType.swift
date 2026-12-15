import Foundation

/// The action type of a step (report 5.2.2, Table 5.4): the access and swap types, then
/// the reversal types used in reassembly and recovery.
///
/// An action type fixes the change, what starts the step, the default widgets and the
/// reversal. The properties below are report Table 5.4, row by row.
public enum ActionType: String, VocabularyTerm {
    case powerOff = "power_off"
    case unplugCable = "unplug_cable"
    case flipDevice = "flip_device"
    case peelFoot = "peel_foot"
    case removeFastener = "remove_fastener"
    case loosenCaptiveFastener = "loosen_captive_fastener"
    case pryCover = "pry_cover"
    case unplugConnector = "unplug_connector"
    case releaseClip = "release_clip"
    case removeComponent = "remove_component"
    case insertComponent = "insert_component"
    case confirmReplacement = "confirm_replacement"
    case powerOn = "power_on"
    case plugCable = "plug_cable"
    case flipBack = "flip_back"
    case refitFoot = "refit_foot"
    case refitFastener = "refit_fastener"
    case tightenFastener = "tighten_fastener"
    case refitCover = "refit_cover"
    case plugConnector = "plug_connector"
    case engageClip = "engage_clip"

    /// True for the types of the table's second block, "Reversal types, used in
    /// reassembly and recovery".
    public var isReversalType: Bool {
        switch self {
        case .powerOn, .plugCable, .flipBack, .refitFoot, .refitFastener, .tightenFastener,
            .refitCover, .plugConnector, .engageClip:
            true
        default: false
        }
    }

    /// The change to the step's target ("Change"). The `from` values are also the one
    /// precondition the type fixes for every step of that type (report 5.2.2). Prying and
    /// refitting the cover pass through `released` (report 5.2.2, INC-23).
    public var change: FactChange {
        switch self {
        case .powerOff: FactChange(.power, from: [.on], to: .off)
        case .unplugCable: FactChange(.cable, from: [.plugged], to: .unplugged)
        case .flipDevice: FactChange(.orientation, from: [.lidUp], to: .undersideUp)
        case .peelFoot: FactChange(.foot, from: [.attached], to: .peeled)
        case .removeFastener: FactChange(.fastener, from: [.present], to: .absent)
        case .loosenCaptiveFastener: FactChange(.fastener, from: [.present], to: .loosened)
        case .pryCover: FactChange(.cover, from: [.attached, .released], to: .removed)
        case .unplugConnector: FactChange(.connector, from: [.plugged], to: .unplugged)
        case .releaseClip: FactChange(.clip, from: [.engaged], to: .released)
        case .removeComponent: FactChange(.component, from: [.seated, .raised], to: .out)
        case .insertComponent: FactChange(.component, from: [.out], to: .seated)
        case .confirmReplacement: FactChange(.replacement, from: [.pending], to: .installed)
        case .powerOn: FactChange(.power, from: [.off], to: .on)
        case .plugCable: FactChange(.cable, from: [.unplugged], to: .plugged)
        case .flipBack: FactChange(.orientation, from: [.undersideUp], to: .lidUp)
        case .refitFoot: FactChange(.foot, from: [.peeled], to: .attached)
        case .refitFastener: FactChange(.fastener, from: [.absent], to: .present)
        case .tightenFastener: FactChange(.fastener, from: [.loosened], to: .present)
        case .refitCover: FactChange(.cover, from: [.removed, .released], to: .attached)
        case .plugConnector: FactChange(.connector, from: [.unplugged], to: .plugged)
        case .engageClip: FactChange(.clip, from: [.released], to: .engaged)
        }
    }

    /// The second change of releasing a clip: the component it holds rises in its slot
    /// (report Table 5.4, 5.2.2). Nil for every other type.
    public var heldComponentChange: FactChange? {
        self == .releaseClip ? FactChange(.component, from: [.seated], to: .raised) : nil
    }

    /// What starts a step of this type ("Started by").
    public var startedBy: Starter {
        switch self {
        case .powerOff, .confirmReplacement, .powerOn: .userTap
        case .unplugCable, .flipDevice, .releaseClip, .removeComponent, .insertComponent,
            .plugCable, .flipBack, .refitFoot, .refitCover, .plugConnector, .engageClip:
            .hand
        case .peelFoot: .tool(.pickTool)
        case .removeFastener, .loosenCaptiveFastener, .refitFastener, .tightenFastener:
            .tool(.screwdriver)
        case .pryCover: .tool(.pryTool)
        case .unplugConnector: .handOrTool(.spudger)
        }
    }

    /// The widgets a step of this type shows by default ("Widgets").
    public var defaultWidgets: [WidgetClass] {
        switch self {
        case .powerOff, .confirmReplacement, .powerOn: [.w4]
        case .flipDevice, .flipBack: [.w2]
        case .peelFoot: [.w1, .w3]
        case .removeFastener, .refitFastener: [.w1, .w2, .w3, .w4]
        case .loosenCaptiveFastener, .tightenFastener, .pryCover: [.w1, .w2, .w3]
        case .unplugCable, .unplugConnector, .releaseClip, .removeComponent, .insertComponent,
            .plugCable, .refitFoot, .refitCover, .plugConnector, .engageClip:
            [.w1, .w2]
        }
    }

    /// The type of the step that undoes this one ("Reversal"); nil for confirm
    /// replacement, which has none.
    public var reversal: ActionType? {
        switch self {
        case .powerOff: .powerOn
        case .unplugCable: .plugCable
        case .flipDevice: .flipBack
        case .peelFoot: .refitFoot
        case .removeFastener: .refitFastener
        case .loosenCaptiveFastener: .tightenFastener
        case .pryCover: .refitCover
        case .unplugConnector: .plugConnector
        case .releaseClip: .engageClip
        case .removeComponent: .insertComponent
        case .insertComponent: .removeComponent
        case .confirmReplacement: nil
        case .powerOn: .powerOff
        case .plugCable: .unplugCable
        case .flipBack: .flipDevice
        case .refitFoot: .peelFoot
        case .refitFastener: .removeFastener
        case .tightenFastener: .loosenCaptiveFastener
        case .refitCover: .pryCover
        case .plugConnector: .unplugConnector
        case .engageClip: .releaseClip
        }
    }
}

/// A change of one fact: the values it starts from, and the one value it ends at.
public struct FactChange: Hashable, Sendable {
    public let kind: FactKind
    public let from: [FactValue]
    public let to: FactValue

    public init(_ kind: FactKind, from: [FactValue], to: FactValue) {
        self.kind = kind
        self.from = from
        self.to = to
    }
}

/// What starts a step (report Table 5.4, "Started by").
public enum Starter: Hashable, Sendable {
    /// The user's tap. Such a step has no engagement cue and no tool (C1).
    case userTap
    /// The user's hand or hands; the table writes both.
    case hand
    /// A tool of this kind.
    case tool(ToolKind)
    /// A hand, or a tool of this kind.
    case handOrTool(ToolKind)

    /// The objects of the step's engagement cue: the cue's object comes from the action
    /// type (report 5.2.2). Empty for a tap.
    public var engagementObjects: [EngagementObject] {
        switch self {
        case .userTap: []
        case .hand: [.hand]
        case .tool: [.tool]
        case .handOrTool: [.hand, .tool]
        }
    }
}

/// The kind of tool report Table 5.4 names. Not a tool name, which comes from the asset
/// manifest (C8), and not a detector class (C9).
public enum ToolKind: Hashable, Sendable {
    case screwdriver, pickTool, pryTool, spudger
}
