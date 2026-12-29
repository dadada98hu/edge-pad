import Foundation

public enum EdgeSide: String, Codable, CaseIterable, Identifiable, Sendable {
    case left
    case right

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .left:
            return String(localized: "Left Edge", bundle: .module)
        case .right:
            return String(localized: "Right Edge", bundle: .module)
        }
    }
}

public enum CornerPosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case upperLeading
    case upperTrailing
    case lowerLeading
    case lowerTrailing

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .upperLeading:
            return String(localized: "Top Left", bundle: .module)
        case .upperTrailing:
            return String(localized: "Top Right", bundle: .module)
        case .lowerLeading:
            return String(localized: "Bottom Left", bundle: .module)
        case .lowerTrailing:
            return String(localized: "Bottom Right", bundle: .module)
        }
    }
}

public enum TrackpadZone: Equatable, Hashable, Sendable {
    case edge(EdgeSide)
    case corner(CornerPosition)
    case center
}

public enum EdgeSlideAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case disabled
    case brightness
    case volume
    case scroll

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .disabled:
            return String(localized: "Off", bundle: .module)
        case .brightness:
            return String(localized: "Display Brightness", bundle: .module)
        case .volume:
            return String(localized: "System Volume", bundle: .module)
        case .scroll:
            return String(localized: "Precision Scroll", bundle: .module)
        }
    }

    public var symbolName: String {
        switch self {
        case .disabled:
            return "nosign"
        case .brightness:
            return "sun.max.fill"
        case .volume:
            return "speaker.wave.2.fill"
        case .scroll:
            return "arrow.up.arrow.down"
        }
    }
}

public enum CornerTriggerMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case disabled
    case singleTap
    case doubleTap

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .disabled:
            return String(localized: "Off", bundle: .module)
        case .singleTap:
            return String(localized: "Single Tap", bundle: .module)
        case .doubleTap:
            return String(localized: "Double Tap", bundle: .module)
        }
    }
}

public enum CornerAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case disabled
    case playPause
    case toggleMute
    case nextTrack
    case previousTrack
    case toggleKeepAwake
    case startCleanMode
    case toggleDimScreen

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .disabled:
            return String(localized: "None", bundle: .module)
        case .playPause:
            return String(localized: "Play / Pause", bundle: .module)
        case .toggleMute:
            return String(localized: "Toggle Mute", bundle: .module)
        case .nextTrack:
            return String(localized: "Next Track", bundle: .module)
        case .previousTrack:
            return String(localized: "Previous Track", bundle: .module)
        case .toggleKeepAwake:
            return String(localized: "Toggle Keep Awake", bundle: .module)
        case .startCleanMode:
            return String(localized: "Clean Mode Lock", bundle: .module)
        case .toggleDimScreen:
            return String(localized: "Quick Dim / Restore", bundle: .module)
        }
    }

    public var symbolName: String {
        switch self {
        case .disabled:
            return "nosign"
        case .playPause:
            return "playpause.fill"
        case .toggleMute:
            return "speaker.slash.fill"
        case .nextTrack:
            return "forward.end.fill"
        case .previousTrack:
            return "backward.end.fill"
        case .toggleKeepAwake:
            return "cup.and.saucer.fill"
        case .startCleanMode:
            return "keyboard.badge.ellipsis"
        case .toggleDimScreen:
            return "moon.stars.fill"
        }
    }
}

public struct EdgeBinding: Codable, Equatable, Sendable {
    public var action: EdgeSlideAction
    public var inverted: Bool
    public var sensitivity: Double

    public init(action: EdgeSlideAction, inverted: Bool = false, sensitivity: Double = 1.25) {
        self.action = action
        self.inverted = inverted
        self.sensitivity = sensitivity
    }

    public func clamped() -> EdgeBinding {
        EdgeBinding(
            action: action,
            inverted: inverted,
            sensitivity: Self.clampFinite(sensitivity, min: 0.4, max: 3.0, fallback: 1.25)
        )
    }

    private static func clampFinite(_ value: Double, min lower: Double, max upper: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return Swift.min(Swift.max(value, lower), upper)
    }
}

public struct CornerBinding: Codable, Equatable, Sendable {
    public var trigger: CornerTriggerMode
    public var action: CornerAction

    public init(trigger: CornerTriggerMode, action: CornerAction) {
        self.trigger = trigger
        self.action = action
    }

    public var isActive: Bool {
        trigger != .disabled && action != .disabled
    }
}

public struct EdgePadConfiguration: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var leftEdge: EdgeBinding
    public var rightEdge: EdgeBinding
    public var topLeftCorner: CornerBinding
    public var topRightCorner: CornerBinding
    public var bottomLeftCorner: CornerBinding
    public var bottomRightCorner: CornerBinding
    public var threeFingerMiddleClickEnabled: Bool
    public var edgeZoneWidth: Double
    public var cornerWidth: Double
    public var cornerHeight: Double
    public var activationDeadzone: Double
    public var verticalDominanceRatio: Double
    public var maxPalmSize: Double
    public var hapticFeedbackEnabled: Bool
    public var hapticStrength: Double
    public var showFloatingHUD: Bool
    public var freezeCursorDuringEdgeSlide: Bool
    public var hudAutoHideDelay: Double
    public var excludedBundleIDs: [String]

    public static let defaultHapticStrength: Double = 0.75
    public static let hapticStrengthRange: ClosedRange<Double> = 0.2...1.0

    public init(
        isEnabled: Bool = true,
        leftEdge: EdgeBinding = EdgeBinding(action: .brightness, inverted: false, sensitivity: 1.25),
        rightEdge: EdgeBinding = EdgeBinding(action: .volume, inverted: false, sensitivity: 1.25),
        topLeftCorner: CornerBinding = CornerBinding(trigger: .doubleTap, action: .playPause),
        topRightCorner: CornerBinding = CornerBinding(trigger: .doubleTap, action: .toggleMute),
        bottomLeftCorner: CornerBinding = CornerBinding(trigger: .disabled, action: .previousTrack),
        bottomRightCorner: CornerBinding = CornerBinding(trigger: .disabled, action: .nextTrack),
        threeFingerMiddleClickEnabled: Bool = false,
        edgeZoneWidth: Double = 0.11,
        cornerWidth: Double = 0.16,
        cornerHeight: Double = 0.22,
        activationDeadzone: Double = 0.024,
        verticalDominanceRatio: Double = 1.35,
        maxPalmSize: Double = 2.8,
        hapticFeedbackEnabled: Bool = true,
        hapticStrength: Double = EdgePadConfiguration.defaultHapticStrength,
        showFloatingHUD: Bool = true,
        freezeCursorDuringEdgeSlide: Bool = true,
        hudAutoHideDelay: Double = 1.25,
        excludedBundleIDs: [String] = []
    ) {
        self.isEnabled = isEnabled
        self.leftEdge = leftEdge
        self.rightEdge = rightEdge
        self.topLeftCorner = topLeftCorner
        self.topRightCorner = topRightCorner
        self.bottomLeftCorner = bottomLeftCorner
        self.bottomRightCorner = bottomRightCorner
        self.threeFingerMiddleClickEnabled = threeFingerMiddleClickEnabled
        self.edgeZoneWidth = edgeZoneWidth
        self.cornerWidth = cornerWidth
        self.cornerHeight = cornerHeight
        self.activationDeadzone = activationDeadzone
        self.verticalDominanceRatio = verticalDominanceRatio
        self.maxPalmSize = maxPalmSize
        self.hapticFeedbackEnabled = hapticFeedbackEnabled
        self.hapticStrength = hapticStrength
        self.showFloatingHUD = showFloatingHUD
        self.freezeCursorDuringEdgeSlide = freezeCursorDuringEdgeSlide
        self.hudAutoHideDelay = hudAutoHideDelay
        self.excludedBundleIDs = excludedBundleIDs
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case leftEdge
        case rightEdge
        case topLeftCorner
        case topRightCorner
        case bottomLeftCorner
        case bottomRightCorner
        case threeFingerMiddleClickEnabled
        case edgeZoneWidth
        case cornerWidth
        case cornerHeight
        case activationDeadzone
        case verticalDominanceRatio
        case maxPalmSize
        case hapticFeedbackEnabled
        case hapticStrength
        case showFloatingHUD
        case freezeCursorDuringEdgeSlide
        case hudAutoHideDelay
        case excludedBundleIDs
    }

    /// Backwards-compatible decoder so persisted v1.x configurations missing newly added keys
    /// preserve all user bindings instead of resetting to defaults.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = EdgePadConfiguration.default
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? fallback.isEnabled
        self.leftEdge = try container.decodeIfPresent(EdgeBinding.self, forKey: .leftEdge) ?? fallback.leftEdge
        self.rightEdge = try container.decodeIfPresent(EdgeBinding.self, forKey: .rightEdge) ?? fallback.rightEdge
        self.topLeftCorner = try container.decodeIfPresent(CornerBinding.self, forKey: .topLeftCorner) ?? fallback.topLeftCorner
        self.topRightCorner = try container.decodeIfPresent(CornerBinding.self, forKey: .topRightCorner) ?? fallback.topRightCorner
        self.bottomLeftCorner = try container.decodeIfPresent(CornerBinding.self, forKey: .bottomLeftCorner) ?? fallback.bottomLeftCorner
        self.bottomRightCorner = try container.decodeIfPresent(CornerBinding.self, forKey: .bottomRightCorner) ?? fallback.bottomRightCorner
        self.threeFingerMiddleClickEnabled = try container.decodeIfPresent(Bool.self, forKey: .threeFingerMiddleClickEnabled) ?? fallback.threeFingerMiddleClickEnabled
        self.edgeZoneWidth = try container.decodeIfPresent(Double.self, forKey: .edgeZoneWidth) ?? fallback.edgeZoneWidth
        self.cornerWidth = try container.decodeIfPresent(Double.self, forKey: .cornerWidth) ?? fallback.cornerWidth
        self.cornerHeight = try container.decodeIfPresent(Double.self, forKey: .cornerHeight) ?? fallback.cornerHeight
        self.activationDeadzone = try container.decodeIfPresent(Double.self, forKey: .activationDeadzone) ?? fallback.activationDeadzone
        self.verticalDominanceRatio = try container.decodeIfPresent(Double.self, forKey: .verticalDominanceRatio) ?? fallback.verticalDominanceRatio
        self.maxPalmSize = try container.decodeIfPresent(Double.self, forKey: .maxPalmSize) ?? fallback.maxPalmSize
        self.hapticFeedbackEnabled = try container.decodeIfPresent(Bool.self, forKey: .hapticFeedbackEnabled) ?? fallback.hapticFeedbackEnabled
        self.hapticStrength = try container.decodeIfPresent(Double.self, forKey: .hapticStrength) ?? fallback.hapticStrength
        self.showFloatingHUD = try container.decodeIfPresent(Bool.self, forKey: .showFloatingHUD) ?? fallback.showFloatingHUD
        self.freezeCursorDuringEdgeSlide = try container.decodeIfPresent(Bool.self, forKey: .freezeCursorDuringEdgeSlide) ?? fallback.freezeCursorDuringEdgeSlide
        self.hudAutoHideDelay = try container.decodeIfPresent(Double.self, forKey: .hudAutoHideDelay) ?? fallback.hudAutoHideDelay
        self.excludedBundleIDs = try container.decodeIfPresent([String].self, forKey: .excludedBundleIDs) ?? fallback.excludedBundleIDs
    }

    public static let `default` = EdgePadConfiguration()

    public func binding(for side: EdgeSide) -> EdgeBinding {
        switch side {
        case .left:
            return leftEdge
        case .right:
            return rightEdge
        }
    }

    public func binding(for corner: CornerPosition) -> CornerBinding {
        switch corner {
        case .upperLeading:
            return topLeftCorner
        case .upperTrailing:
            return topRightCorner
        case .lowerLeading:
            return bottomLeftCorner
        case .lowerTrailing:
            return bottomRightCorner
        }
    }

    /// Zero-allocation scalar clamping for real-time 120Hz HID touch frames (skips string/Set sorting).
    /// Also sanitizes IEEE-754 NaN/Inf values so malformed inputs can never bypass bounds checks.
    public func clampedScalarsOnly() -> EdgePadConfiguration {
        var copy = self
        copy.leftEdge = leftEdge.clamped()
        copy.rightEdge = rightEdge.clamped()
        copy.edgeZoneWidth = Self.clampFinite(edgeZoneWidth, min: 0.06, max: 0.20, fallback: 0.11)
        copy.cornerWidth = Self.clampFinite(cornerWidth, min: 0.10, max: 0.24, fallback: 0.16)
        copy.cornerHeight = Self.clampFinite(cornerHeight, min: 0.14, max: 0.30, fallback: 0.22)
        copy.activationDeadzone = Self.clampFinite(activationDeadzone, min: 0.012, max: 0.060, fallback: 0.024)
        copy.verticalDominanceRatio = Self.clampFinite(verticalDominanceRatio, min: 1.0, max: 2.5, fallback: 1.35)
        copy.maxPalmSize = Self.clampFinite(maxPalmSize, min: 1.5, max: 5.0, fallback: 2.8)
        copy.hapticStrength = Self.clampFinite(
            hapticStrength,
            min: Self.hapticStrengthRange.lowerBound,
            max: Self.hapticStrengthRange.upperBound,
            fallback: Self.defaultHapticStrength
        )
        copy.hudAutoHideDelay = Self.clampFinite(hudAutoHideDelay, min: 0.5, max: 3.0, fallback: 1.25)
        return copy
    }

    private static func clampFinite(_ value: Double, min lower: Double, max upper: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return Swift.min(Swift.max(value, lower), upper)
    }

    public func clamped() -> EdgePadConfiguration {
        var copy = clampedScalarsOnly()
        copy.excludedBundleIDs = Array(
            Set(
                excludedBundleIDs
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            )
        ).sorted()
        return copy
    }
}

public enum EdgePadConfigStorage {
    public static let defaultsKey = "io.github.dadada98hu.edgepad.configuration.v1"

    public static func load(from userDefaults: UserDefaults = .standard) -> EdgePadConfiguration {
        guard let data = userDefaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(EdgePadConfiguration.self, from: data) else {
            return .default
        }
        return decoded.clamped()
    }

    public static func save(_ configuration: EdgePadConfiguration, to userDefaults: UserDefaults = .standard) {
        let clamped = configuration.clamped()
        if let data = try? JSONEncoder().encode(clamped) {
            userDefaults.set(data, forKey: defaultsKey)
        }
    }
}
