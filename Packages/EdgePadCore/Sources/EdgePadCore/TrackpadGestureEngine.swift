import Foundation

public enum EnginePhase: Equatable, Sendable {
    case idle
    case edgeArmed(side: EdgeSide, touchID: Int32)
    case edgeActive(side: EdgeSide, touchID: Int32, action: EdgeSlideAction)
    case cornerCandidate(corner: CornerPosition, touchID: Int32)
    case threeFingerCandidate
    case disarmed

    public var localizedLabel: String {
        switch self {
        case .idle:
            return String(localized: "Idle", bundle: .module)
        case .edgeArmed(let side, _):
            return String(localized: "\(side.localizedTitle) · Edge Armed", bundle: .module)
        case .edgeActive(let side, _, let action):
            return String(localized: "\(side.localizedTitle) · \(action.localizedTitle)", bundle: .module)
        case .cornerCandidate(let corner, _):
            return String(localized: "\(corner.localizedTitle) · Tap Detection", bundle: .module)
        case .threeFingerCandidate:
            return String(localized: "3-Finger Tap", bundle: .module)
        case .disarmed:
            return String(localized: "Pointer Pass-Through", bundle: .module)
        }
    }
}

public enum GestureOutput: Equatable, Sendable {
    case edgeSlideDelta(side: EdgeSide, action: EdgeSlideAction, delta: Double)
    case edgeSlideEnded(side: EdgeSide, action: EdgeSlideAction)
    case cornerTriggered(corner: CornerPosition, action: CornerAction)
    case threeFingerMiddleClick
}

public struct FrameEvaluation: Equatable, Sendable {
    public let phase: EnginePhase
    public let shouldFreezeCursor: Bool
    public let outputs: [GestureOutput]
    public let activeZone: TrackpadZone?
    public let filteredTouches: [TouchSample]

    public init(
        phase: EnginePhase,
        shouldFreezeCursor: Bool,
        outputs: [GestureOutput],
        activeZone: TrackpadZone?,
        filteredTouches: [TouchSample]
    ) {
        self.phase = phase
        self.shouldFreezeCursor = shouldFreezeCursor
        self.outputs = outputs
        self.activeZone = activeZone
        self.filteredTouches = filteredTouches
    }
}

/// Deterministic, zero-side-effect finite state machine for trackpad edge sliding, corner taps,
/// and three-finger middle click.
public struct TrackpadGestureEngine: Sendable {
    public static let maxTapDuration: Double = 0.25
    public static let maxTapTravel: Double = 0.042
    public static let doubleTapWindow: Double = 0.36
    public static let edgeArmedTimeout: Double = 0.42
    public static let edgeActiveHysteresisMargin: Double = 0.09
    public static let threeFingerMaxDuration: Double = 0.26
    public static let threeFingerMaxTravel: Double = 0.045

    private struct SingleFingerTrack: Equatable, Sendable {
        let touchID: Int32
        let startX: Double
        let startY: Double
        var lastX: Double
        var lastY: Double
        var maxTravel: Double
        let startTimestamp: Double
        let edgeCandidate: EdgeSide?
        let cornerCandidate: CornerPosition?
    }

    private struct PendingCornerTap: Equatable, Sendable {
        let corner: CornerPosition
        let timestamp: Double
    }

    private struct TouchPoint: Equatable, Sendable {
        let x: Double
        let y: Double
    }

    private struct ThreeFingerTrack: Equatable, Sendable {
        let startTimestamp: Double
        var origins: [Int32: TouchPoint]
        var maxFingerCount: Int
        var exceededTravel: Bool
    }

    public private(set) var phase: EnginePhase = .idle
    private var singleTrack: SingleFingerTrack?
    private var pendingCornerTap: PendingCornerTap?
    private var threeFingerTrack: ThreeFingerTrack?
    private var firstFingerTimestamp: Double?
    private var firstFingerOrigin: (id: Int32, point: TouchPoint)?

    public init() {}

    public mutating func reset() {
        phase = .idle
        singleTrack = nil
        pendingCornerTap = nil
        threeFingerTrack = nil
        firstFingerTimestamp = nil
        firstFingerOrigin = nil
    }

    public mutating func processFrame(
        touches rawTouches: [TouchSample],
        timestamp: Double,
        configuration rawConfig: EdgePadConfiguration
    ) -> FrameEvaluation {
        let config = rawConfig.clampedScalarsOnly()
        guard config.isEnabled, timestamp.isFinite else {
            var outputs: [GestureOutput] = []
            if case .edgeActive(let side, _, let action) = phase {
                outputs.append(.edgeSlideEnded(side: side, action: action))
            }
            reset()
            return FrameEvaluation(
                phase: .idle,
                shouldFreezeCursor: false,
                outputs: outputs,
                activeZone: nil,
                filteredTouches: []
            )
        }

        // 1. Filter out non-active contacts, malformed non-finite samples, and obvious palm rests.
        let activeTouches = rawTouches.filter { sample in
            sample.isContactActive &&
            sample.x.isFinite &&
            sample.y.isFinite &&
            sample.size.isFinite &&
            sample.size >= 0 &&
            sample.size <= config.maxPalmSize
        }

        // Expire stale (or clock-reversed) pending double-tap if window elapsed.
        if let pending = pendingCornerTap {
            let delta = timestamp - pending.timestamp
            if delta < 0 || delta > Self.doubleTapWindow {
                pendingCornerTap = nil
            }
        }

        // 2. No active fingers on pad -> finalize any in-flight gesture and return to idle.
        if activeTouches.isEmpty {
            return handleAllFingersLifted(timestamp: timestamp, config: config)
        }

        // 3. Multi-touch handling (2+ fingers) -> abort edge/corner gestures immediately.
        if activeTouches.count >= 2 {
            return handleMultiTouch(activeTouches: activeTouches, timestamp: timestamp, config: config)
        }

        // 4. Single active finger.
        let finger = activeTouches[0]
        return handleSingleFinger(finger: finger, timestamp: timestamp, config: config)
    }

    // MARK: - Private Transition Handlers

    private mutating func handleAllFingersLifted(
        timestamp: Double,
        config: EdgePadConfiguration
    ) -> FrameEvaluation {
        var outputs: [GestureOutput] = []

        switch phase {
        case .edgeActive(let side, _, let action):
            outputs.append(.edgeSlideEnded(side: side, action: action))

        case .edgeArmed, .cornerCandidate:
            if let track = singleTrack,
               let corner = track.cornerCandidate {
                let duration = timestamp - track.startTimestamp
                let binding = config.binding(for: corner)
                let stillInCorner = detectCorner(x: track.lastX, y: track.lastY, config: config) == corner
                if binding.isActive,
                   stillInCorner,
                   duration >= 0,
                   duration <= Self.maxTapDuration,
                   track.maxTravel <= Self.maxTapTravel {
                    switch binding.trigger {
                    case .disabled:
                        break
                    case .singleTap:
                        pendingCornerTap = nil
                        outputs.append(.cornerTriggered(corner: corner, action: binding.action))
                    case .doubleTap:
                        if let pending = pendingCornerTap,
                           pending.corner == corner,
                           (timestamp - pending.timestamp) >= 0,
                           (timestamp - pending.timestamp) <= Self.doubleTapWindow {
                            pendingCornerTap = nil
                            outputs.append(.cornerTriggered(corner: corner, action: binding.action))
                        } else {
                            pendingCornerTap = PendingCornerTap(corner: corner, timestamp: timestamp)
                        }
                    }
                }
            }

        case .threeFingerCandidate:
            if config.threeFingerMiddleClickEnabled,
               let tf = threeFingerTrack,
               tf.maxFingerCount == 3,
               !tf.exceededTravel,
               (timestamp - tf.startTimestamp) >= 0,
               (timestamp - tf.startTimestamp) <= Self.threeFingerMaxDuration {
                outputs.append(.threeFingerMiddleClick)
            }

        case .idle, .disarmed:
            break
        }

        phase = .idle
        singleTrack = nil
        threeFingerTrack = nil
        firstFingerTimestamp = nil
        firstFingerOrigin = nil

        return FrameEvaluation(
            phase: .idle,
            shouldFreezeCursor: false,
            outputs: outputs,
            activeZone: nil,
            filteredTouches: []
        )
    }

    private mutating func handleMultiTouch(
        activeTouches: [TouchSample],
        timestamp: Double,
        config: EdgePadConfiguration
    ) -> FrameEvaluation {
        var outputs: [GestureOutput] = []

        if case .edgeActive(let side, _, let action) = phase {
            outputs.append(.edgeSlideEnded(side: side, action: action))
        }
        singleTrack = nil
        pendingCornerTap = nil

        if config.threeFingerMiddleClickEnabled && (activeTouches.count == 2 || activeTouches.count == 3) {
            let canStartFreshThreeFinger = isFreshMultiTouchCandidate(phase) || (
                phase == .disarmed &&
                firstFingerTimestamp.map {
                    let dt = timestamp - $0
                    return dt >= 0 && dt <= 0.12
                } == true
            )

            if var tf = threeFingerTrack {
                tf.maxFingerCount = max(tf.maxFingerCount, activeTouches.count)
                for sample in activeTouches {
                    if let origin = tf.origins[sample.id] {
                        if hypot(sample.x - origin.x, sample.y - origin.y) > Self.threeFingerMaxTravel {
                            tf.exceededTravel = true
                        }
                    } else {
                        tf.origins[sample.id] = TouchPoint(x: sample.x, y: sample.y)
                    }
                }
                let elapsed = timestamp - tf.startTimestamp
                if tf.exceededTravel || elapsed < 0 || elapsed > Self.threeFingerMaxDuration {
                    threeFingerTrack = nil
                    phase = .disarmed
                } else {
                    threeFingerTrack = tf
                    phase = .threeFingerCandidate
                }
            } else if canStartFreshThreeFinger {
                let startTimestamp = firstFingerTimestamp ?? timestamp
                var origins: [Int32: TouchPoint] = [:]
                if let first = firstFingerOrigin {
                    origins[first.id] = first.point
                }
                var exceededTravel = false
                for sample in activeTouches {
                    if let origin = origins[sample.id] {
                        if hypot(sample.x - origin.x, sample.y - origin.y) > Self.threeFingerMaxTravel {
                            exceededTravel = true
                        }
                    } else {
                        origins[sample.id] = TouchPoint(x: sample.x, y: sample.y)
                    }
                }
                let elapsed = timestamp - startTimestamp
                if exceededTravel || elapsed < 0 || elapsed > Self.threeFingerMaxDuration {
                    threeFingerTrack = nil
                    phase = .disarmed
                } else {
                    threeFingerTrack = ThreeFingerTrack(
                        startTimestamp: startTimestamp,
                        origins: origins,
                        maxFingerCount: activeTouches.count,
                        exceededTravel: false
                    )
                    phase = .threeFingerCandidate
                }
            } else {
                threeFingerTrack = nil
                phase = .disarmed
            }
        } else {
            // 4+ fingers or feature disabled -> cancel 3-finger candidate.
            threeFingerTrack = nil
            phase = .disarmed
        }
        // Consume staggered-entry seed so a cancelled drag or 4-finger gesture can never resurrect.
        firstFingerTimestamp = nil
        firstFingerOrigin = nil

        return FrameEvaluation(
            phase: phase,
            shouldFreezeCursor: false,
            outputs: outputs,
            activeZone: nil,
            filteredTouches: activeTouches
        )
    }

    private func isFreshMultiTouchCandidate(_ current: EnginePhase) -> Bool {
        switch current {
        case .idle, .edgeArmed, .cornerCandidate, .threeFingerCandidate:
            return true
        case .edgeActive, .disarmed:
            return false
        }
    }

    private mutating func handleSingleFinger(
        finger: TouchSample,
        timestamp: Double,
        config: EdgePadConfiguration
    ) -> FrameEvaluation {
        // If we are lifting from a 3-finger tap (3 -> 2 -> 1 -> 0), keep tracking until 0 fingers.
        if phase == .threeFingerCandidate, let tf = threeFingerTrack, tf.maxFingerCount == 3 {
            let elapsed = timestamp - tf.startTimestamp
            if !config.threeFingerMiddleClickEnabled || elapsed < 0 || elapsed > Self.threeFingerMaxDuration {
                threeFingerTrack = nil
                phase = .disarmed
            } else if let origin = tf.origins[finger.id] {
                if hypot(finger.x - origin.x, finger.y - origin.y) > Self.threeFingerMaxTravel {
                    threeFingerTrack = nil
                    phase = .disarmed
                }
            } else {
                threeFingerTrack = nil
                phase = .disarmed
            }
            return FrameEvaluation(
                phase: phase,
                shouldFreezeCursor: false,
                outputs: [],
                activeZone: nil,
                filteredTouches: [finger]
            )
        }

        switch phase {
        case .idle:
            firstFingerTimestamp = timestamp
            firstFingerOrigin = (finger.id, TouchPoint(x: finger.x, y: finger.y))

            let edge = detectEnabledEdge(x: finger.x, config: config)
            let corner = detectEnabledCorner(x: finger.x, y: finger.y, config: config)

            if edge != nil || corner != nil {
                singleTrack = SingleFingerTrack(
                    touchID: finger.id,
                    startX: finger.x,
                    startY: finger.y,
                    lastX: finger.x,
                    lastY: finger.y,
                    maxTravel: 0,
                    startTimestamp: timestamp,
                    edgeCandidate: edge,
                    cornerCandidate: corner
                )
                if let edge {
                    phase = .edgeArmed(side: edge, touchID: finger.id)
                    return FrameEvaluation(
                        phase: phase,
                        shouldFreezeCursor: config.freezeCursorDuringEdgeSlide,
                        outputs: [],
                        activeZone: corner.map { .corner($0) } ?? .edge(edge),
                        filteredTouches: [finger]
                    )
                } else if let corner {
                    phase = .cornerCandidate(corner: corner, touchID: finger.id)
                    return FrameEvaluation(
                        phase: phase,
                        shouldFreezeCursor: config.freezeCursorDuringEdgeSlide,
                        outputs: [],
                        activeZone: .corner(corner),
                        filteredTouches: [finger]
                    )
                }
            }

            // Finger started in normal center area -> disarm for the entire stroke.
            pendingCornerTap = nil
            phase = .disarmed
            return FrameEvaluation(
                phase: .disarmed,
                shouldFreezeCursor: false,
                outputs: [],
                activeZone: .center,
                filteredTouches: [finger]
            )

        case .edgeArmed(let side, let touchID):
            guard touchID == finger.id, var track = singleTrack else {
                phase = .disarmed
                singleTrack = nil
                firstFingerTimestamp = nil
                firstFingerOrigin = nil
                return FrameEvaluation(
                    phase: .disarmed,
                    shouldFreezeCursor: false,
                    outputs: [],
                    activeZone: nil,
                    filteredTouches: [finger]
                )
            }

            let dxFromStart = finger.x - track.startX
            let dyFromStart = finger.y - track.startY
            let travel = hypot(dxFromStart, dyFromStart)
            track.lastX = finger.x
            track.lastY = finger.y
            track.maxTravel = max(track.maxTravel, travel)
            singleTrack = track

            let elapsed = timestamp - track.startTimestamp
            if travel >= config.activationDeadzone {
                let absDx = abs(dxFromStart)
                let absDy = abs(dyFromStart)
                let binding = config.binding(for: side)
                if binding.action != .disabled && absDy >= absDx * config.verticalDominanceRatio {
                    pendingCornerTap = nil
                    firstFingerTimestamp = nil
                    firstFingerOrigin = nil
                    phase = .edgeActive(side: side, touchID: finger.id, action: binding.action)
                    let signedDelta = (binding.inverted ? -dyFromStart : dyFromStart) * binding.sensitivity
                    let outputs: [GestureOutput] = abs(signedDelta) > 0.0001
                        ? [.edgeSlideDelta(side: side, action: binding.action, delta: signedDelta)]
                        : []
                    return FrameEvaluation(
                        phase: phase,
                        shouldFreezeCursor: config.freezeCursorDuringEdgeSlide,
                        outputs: outputs,
                        activeZone: .edge(side),
                        filteredTouches: [finger]
                    )
                } else {
                    // User moved horizontally inward -> immediately release to normal cursor motion.
                    phase = .disarmed
                    singleTrack = nil
                    firstFingerTimestamp = nil
                    firstFingerOrigin = nil
                    return FrameEvaluation(
                        phase: .disarmed,
                        shouldFreezeCursor: false,
                        outputs: [],
                        activeZone: .center,
                        filteredTouches: [finger]
                    )
                }
            }

            if elapsed < 0 || elapsed > Self.edgeArmedTimeout {
                // Resting finger on edge without sliding -> auto-release cursor freeze.
                phase = .disarmed
                singleTrack = nil
                firstFingerTimestamp = nil
                firstFingerOrigin = nil
                return FrameEvaluation(
                    phase: .disarmed,
                    shouldFreezeCursor: false,
                    outputs: [],
                    activeZone: .center,
                    filteredTouches: [finger]
                )
            }

            return FrameEvaluation(
                phase: phase,
                shouldFreezeCursor: config.freezeCursorDuringEdgeSlide,
                outputs: [],
                activeZone: .edge(side),
                filteredTouches: [finger]
            )

        case .edgeActive(let side, let touchID, let action):
            guard touchID == finger.id, var track = singleTrack else {
                phase = .disarmed
                singleTrack = nil
                return FrameEvaluation(
                    phase: .disarmed,
                    shouldFreezeCursor: false,
                    outputs: [.edgeSlideEnded(side: side, action: action)],
                    activeZone: nil,
                    filteredTouches: [finger]
                )
            }

            // Allow generous horizontal hysteresis once locked in, but disengage if user swipes far inward.
            let insideHysteresis: Bool = switch side {
            case .left:
                finger.x <= (config.edgeZoneWidth + Self.edgeActiveHysteresisMargin)
            case .right:
                finger.x >= (1.0 - config.edgeZoneWidth - Self.edgeActiveHysteresisMargin)
            }

            guard insideHysteresis else {
                phase = .disarmed
                singleTrack = nil
                return FrameEvaluation(
                    phase: .disarmed,
                    shouldFreezeCursor: false,
                    outputs: [.edgeSlideEnded(side: side, action: action)],
                    activeZone: .center,
                    filteredTouches: [finger]
                )
            }

            let binding = config.binding(for: side)
            guard binding.action == action && binding.action != .disabled else {
                phase = .disarmed
                singleTrack = nil
                return FrameEvaluation(
                    phase: .disarmed,
                    shouldFreezeCursor: false,
                    outputs: [.edgeSlideEnded(side: side, action: action)],
                    activeZone: .center,
                    filteredTouches: [finger]
                )
            }

            let dy = finger.y - track.lastY
            track.lastX = finger.x
            track.lastY = finger.y
            singleTrack = track

            let scaledDelta = (binding.inverted ? -dy : dy) * binding.sensitivity
            let outputs: [GestureOutput] = abs(scaledDelta) > 0.0001
                ? [.edgeSlideDelta(side: side, action: action, delta: scaledDelta)]
                : []

            return FrameEvaluation(
                phase: phase,
                shouldFreezeCursor: config.freezeCursorDuringEdgeSlide,
                outputs: outputs,
                activeZone: .edge(side),
                filteredTouches: [finger]
            )

        case .cornerCandidate(let corner, let touchID):
            guard touchID == finger.id, var track = singleTrack else {
                phase = .disarmed
                singleTrack = nil
                firstFingerTimestamp = nil
                firstFingerOrigin = nil
                return FrameEvaluation(
                    phase: .disarmed,
                    shouldFreezeCursor: false,
                    outputs: [],
                    activeZone: nil,
                    filteredTouches: [finger]
                )
            }

            let travel = hypot(finger.x - track.startX, finger.y - track.startY)
            track.lastX = finger.x
            track.lastY = finger.y
            track.maxTravel = max(track.maxTravel, travel)
            singleTrack = track

            let elapsed = timestamp - track.startTimestamp
            if travel > Self.maxTapTravel || elapsed < 0 || elapsed > Self.maxTapDuration {
                phase = .disarmed
                singleTrack = nil
                firstFingerTimestamp = nil
                firstFingerOrigin = nil
                return FrameEvaluation(
                    phase: .disarmed,
                    shouldFreezeCursor: false,
                    outputs: [],
                    activeZone: .center,
                    filteredTouches: [finger]
                )
            }

            return FrameEvaluation(
                phase: phase,
                shouldFreezeCursor: config.freezeCursorDuringEdgeSlide,
                outputs: [],
                activeZone: .corner(corner),
                filteredTouches: [finger]
            )

        case .threeFingerCandidate, .disarmed:
            phase = .disarmed
            threeFingerTrack = nil
            if let first = firstFingerOrigin, let firstTS = firstFingerTimestamp {
                let elapsed = timestamp - firstTS
                let dist = first.id == finger.id
                    ? hypot(finger.x - first.point.x, finger.y - first.point.y)
                    : .infinity
                if elapsed < 0 || elapsed > 0.12 || dist > Self.threeFingerMaxTravel {
                    firstFingerTimestamp = nil
                    firstFingerOrigin = nil
                }
            }
            return FrameEvaluation(
                phase: .disarmed,
                shouldFreezeCursor: false,
                outputs: [],
                activeZone: .center,
                filteredTouches: [finger]
            )
        }
    }

    // MARK: - Zone Detection

    private func detectEnabledEdge(x: Double, config: EdgePadConfiguration) -> EdgeSide? {
        if x <= config.edgeZoneWidth && config.leftEdge.action != .disabled {
            return .left
        }
        if x >= (1.0 - config.edgeZoneWidth) && config.rightEdge.action != .disabled {
            return .right
        }
        return nil
    }

    private func detectCorner(x: Double, y: Double, config: EdgePadConfiguration) -> CornerPosition? {
        let isLeft = x <= config.cornerWidth
        let isRight = x >= (1.0 - config.cornerWidth)
        let isTop = y >= (1.0 - config.cornerHeight)
        let isBottom = y <= config.cornerHeight

        if isLeft && isTop { return .upperLeading }
        if isRight && isTop { return .upperTrailing }
        if isLeft && isBottom { return .lowerLeading }
        if isRight && isBottom { return .lowerTrailing }
        return nil
    }

    private func detectEnabledCorner(x: Double, y: Double, config: EdgePadConfiguration) -> CornerPosition? {
        guard let corner = detectCorner(x: x, y: y, config: config) else {
            return nil
        }
        return config.binding(for: corner).isActive ? corner : nil
    }
}
