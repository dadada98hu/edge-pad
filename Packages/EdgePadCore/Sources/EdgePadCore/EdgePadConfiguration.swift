import Foundation

public enum EdgeSide: String, Codable, CaseIterable, Identifiable, Sendable {
    case left
    case right

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .left:
            return String(localized: "左边缘", bundle: .module)
        case .right:
            return String(localized: "右边缘", bundle: .module)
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
            return String(localized: "左上角", bundle: .module)
        case .upperTrailing:
            return String(localized: "右上角", bundle: .module)
        case .lowerLeading:
            return String(localized: "左下角", bundle: .module)
        case .lowerTrailing:
            return String(localized: "右下角", bundle: .module)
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
            return String(localized: "关闭", bundle: .module)
        case .brightness:
            return String(localized: "屏幕亮度", bundle: .module)
        case .volume:
            return String(localized: "系统音量", bundle: .module)
        case .scroll:
            return String(localized: "精细滚动", bundle: .module)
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
            return String(localized: "关闭", bundle: .module)
        case .singleTap:
            return String(localized: "单击", bundle: .module)
        case .doubleTap:
            return String(localized: "双击", bundle: .module)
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
            return String(localized: "无动作", bundle: .module)
        case .playPause:
            return String(localized: "播放 / 暂停", bundle: .module)
        case .toggleMute:
            return String(localized: "静音切换", bundle: .module)
        case .nextTrack:
            return String(localized: "下一曲", bundle: .module)
        case .previousTrack:
            return String(localized: "上一曲", bundle: .module)
        case .toggleKeepAwake:
            return String(localized: "防休眠开关", bundle: .module)
        case .startCleanMode:
            return String(localized: "键鼠擦拭锁", bundle: .module)
        case .toggleDimScreen:
            return String(localized: "快速调暗 / 恢复亮度", bundle: .module)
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
            sensitivity: min(max(sensitivity, 0.4), 3.0)
        )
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
    public var showFloatingHUD: Bool
    public var freezeCursorDuringEdgeSlide: Bool
    public var hudAutoHideDelay: Double
    public var excludedBundleIDs: [String]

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
        self.showFloatingHUD = showFloatingHUD
        self.freezeCursorDuringEdgeSlide = freezeCursorDuringEdgeSlide
        self.hudAutoHideDelay = hudAutoHideDelay
        self.excludedBundleIDs = excludedBundleIDs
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
    public func clampedScalarsOnly() -> EdgePadConfiguration {
        var copy = self
        copy.leftEdge = leftEdge.clamped()
        copy.rightEdge = rightEdge.clamped()
        copy.edgeZoneWidth = min(max(edgeZoneWidth, 0.06), 0.20)
        copy.cornerWidth = min(max(cornerWidth, 0.10), 0.24)
        copy.cornerHeight = min(max(cornerHeight, 0.14), 0.30)
        copy.activationDeadzone = min(max(activationDeadzone, 0.012), 0.060)
        copy.verticalDominanceRatio = min(max(verticalDominanceRatio, 1.0), 2.5)
        copy.maxPalmSize = min(max(maxPalmSize, 1.5), 5.0)
        copy.hudAutoHideDelay = min(max(hudAutoHideDelay, 0.5), 3.0)
        return copy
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
