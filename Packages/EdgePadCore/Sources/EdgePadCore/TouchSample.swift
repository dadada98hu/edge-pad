import Foundation

/// Matches Apple's 0-based `MTTouchState` enum in `MultitouchSupport.framework`:
/// `0=NotTracking`, `1=StartInRange`, `2=HoverInRange`, `3=MakeTouch`,
/// `4=Touching`, `5=BreakTouch`, `6=LingerInRange`, `7=OutOfRange`.
public enum TouchPhase: Int32, Codable, Equatable, Sendable {
    case notTracking = 0
    case startInRange = 1
    case hoverInRange = 2
    case makeTouch = 3
    case touching = 4
    case breakTouch = 5
    case lingerInRange = 6
    case outOfRange = 7
    case unknown = -1

    public init(rawMTState: Int32) {
        self = TouchPhase(rawValue: rawMTState) ?? .unknown
    }

    /// Only true physical glass contact (`makeTouch = 3` and `touching = 4`).
    /// Hover (`2`), start-in-range (`1`), and break-touch (`5`) are never treated as active contact.
    public var isContactActive: Bool {
        switch self {
        case .makeTouch, .touching:
            return true
        case .notTracking, .startInRange, .hoverInRange, .breakTouch, .lingerInRange, .outOfRange, .unknown:
            return false
        }
    }
}

public struct TouchSample: Equatable, Hashable, Identifiable, Sendable {
    public let id: Int32
    /// Normalized horizontal coordinate in [0.0, 1.0] (left -> right).
    public let x: Double
    /// Normalized vertical coordinate in [0.0, 1.0] (bottom -> top).
    public let y: Double
    /// Contact patch size reported by MultitouchSupport (typically ~0.4...2.0 for fingers, larger for palms).
    public let size: Double
    public let phase: TouchPhase
    public let timestamp: Double

    public init(
        id: Int32,
        x: Double,
        y: Double,
        size: Double = 1.0,
        phase: TouchPhase = .touching,
        timestamp: Double = 0
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.size = size
        self.phase = phase
        self.timestamp = timestamp
    }

    public var isContactActive: Bool {
        phase.isContactActive
    }
}

public struct TrackpadSurfaceDescriptor: Equatable, Hashable, Identifiable, Sendable {
    public let deviceID: UInt64
    /// Sensor surface width reported by `MTDeviceGetSensorSurfaceDimensions` in hundredths of a millimeter (0.01 mm).
    public let widthHundredthsMM: Int32
    /// Sensor surface height reported by `MTDeviceGetSensorSurfaceDimensions` in hundredths of a millimeter (0.01 mm).
    public let heightHundredthsMM: Int32
    public let isBuiltIn: Bool

    public var id: UInt64 { deviceID }

    public init(
        deviceID: UInt64,
        widthHundredthsMM: Int32,
        heightHundredthsMM: Int32,
        isBuiltIn: Bool
    ) {
        self.deviceID = deviceID
        self.widthHundredthsMM = widthHundredthsMM
        self.heightHundredthsMM = heightHundredthsMM
        self.isBuiltIn = isBuiltIn
    }

    public var widthMillimeters: Double {
        Double(widthHundredthsMM) / 100.0
    }

    public var heightMillimeters: Double {
        Double(heightHundredthsMM) / 100.0
    }

    public var aspectRatio: Double {
        guard heightHundredthsMM > 0 else { return .infinity }
        return Double(widthHundredthsMM) / Double(heightHundredthsMM)
    }

    /// Rejects non-trackpad sensors such as MacBook Pro Touch Bar (e.g. 23212 x 810, ratio ~28.6:1)
    /// and Magic Mouse touch surfaces (e.g. 5152 x 9056, portrait ratio ~0.57:1).
    /// All built-in MacBook trackpads and external Magic Trackpads are landscape (width >= height).
    public static func isValidTrackpadSurface(widthHundredthsMM: Int32, heightHundredthsMM: Int32) -> Bool {
        guard widthHundredthsMM >= 7500, heightHundredthsMM >= 4500 else {
            return false
        }
        let ratio = Double(widthHundredthsMM) / Double(heightHundredthsMM)
        return ratio >= 1.0 && ratio <= 3.0
    }

    public var isValidTrackpad: Bool {
        Self.isValidTrackpadSurface(widthHundredthsMM: widthHundredthsMM, heightHundredthsMM: heightHundredthsMM)
    }
}
