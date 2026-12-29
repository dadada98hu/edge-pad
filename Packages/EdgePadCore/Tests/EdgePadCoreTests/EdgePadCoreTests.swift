import Foundation
import Testing
@testable import EdgePadCore

@Suite("EdgePadCore Gesture Engine & Surface Geometry Tests")
struct EdgePadCoreTests {
    @Test(
        "MTTouchState 0-based mapping: only MakeTouch(3) and Touching(4) count as active contact",
        arguments: [
            (Int32(0), TouchPhase.notTracking, false),
            (Int32(1), TouchPhase.startInRange, false),
            (Int32(2), TouchPhase.hoverInRange, false),
            (Int32(3), TouchPhase.makeTouch, true),
            (Int32(4), TouchPhase.touching, true),
            (Int32(5), TouchPhase.breakTouch, false),
            (Int32(6), TouchPhase.lingerInRange, false),
            (Int32(7), TouchPhase.outOfRange, false),
            (Int32(99), TouchPhase.unknown, false),
        ]
    )
    func touchPhaseZeroBasedMapping(rawState: Int32, expectedPhase: TouchPhase, expectedActive: Bool) {
        let phase = TouchPhase(rawMTState: rawState)
        #expect(phase == expectedPhase)
        #expect(phase.isContactActive == expectedActive)
    }

    @Test("Hover over edge never arms or freezes cursor")
    func hoverNeverArms() {
        var engine = TrackpadGestureEngine()
        let hoverEval = engine.processFrame(
            touches: [TouchSample(id: 1, x: 0.96, y: 0.50, size: 1.0, phase: .hoverInRange, timestamp: 0.1)],
            timestamp: 0.1,
            configuration: .default
        )
        #expect(hoverEval.phase == .idle)
        #expect(hoverEval.shouldFreezeCursor == false)
    }

    @Test(
        "Trackpad surface filter accepts built-in/external trackpads and rejects Touch Bar & Magic Mouse",
        arguments: [
            // MacBook Pro Touch Bar (ratio ~28.6:1) -> reject
            (Int32(23212), Int32(810), false),
            // Magic Mouse portrait touch surface (~51.5 x 90.6 mm, ratio ~0.57:1) -> reject
            (Int32(5152), Int32(9056), false),
            // Built-in MacBook Pro trackpad (127.4 x 77.6 mm) -> accept
            (Int32(12740), Int32(7759), true),
            // Compact MacBook Air trackpad (~115 x 70 mm) -> accept
            (Int32(11500), Int32(7000), true),
            // External Magic Trackpad (160 x 114.9 mm) -> accept
            (Int32(16000), Int32(11490), true),
            // Degenerate zero sensor -> reject
            (Int32(0), Int32(0), false),
        ]
    )
    func trackpadSurfaceFilter(width: Int32, height: Int32, expectedValid: Bool) {
        #expect(TrackpadSurfaceDescriptor.isValidTrackpadSurface(widthHundredthsMM: width, heightHundredthsMM: height) == expectedValid)
    }

    @Test("Right edge vertical slide adjusts volume, freezes cursor, and ends on BreakTouch")
    func rightEdgeVerticalSlideAdjustsVolume() throws {
        var engine = TrackpadGestureEngine()
        let config = EdgePadConfiguration.default

        let f1 = engine.processFrame(
            touches: [TouchSample(id: 1, x: 0.96, y: 0.30, size: 1.0, phase: .makeTouch, timestamp: 1.00)],
            timestamp: 1.00,
            configuration: config
        )
        #expect(f1.phase == .edgeArmed(side: .right, touchID: 1))
        #expect(f1.shouldFreezeCursor == true)
        #expect(f1.outputs.isEmpty)

        // Move up past deadzone (dy = +0.05, dx = 0.002)
        let f2 = engine.processFrame(
            touches: [TouchSample(id: 1, x: 0.958, y: 0.35, size: 1.0, phase: .touching, timestamp: 1.04)],
            timestamp: 1.04,
            configuration: config
        )
        #expect(f2.phase == .edgeActive(side: .right, touchID: 1, action: .volume))
        #expect(f2.shouldFreezeCursor == true)
        let firstOutput = try #require(f2.outputs.first)
        if case .edgeSlideDelta(let side, let action, let delta) = firstOutput {
            #expect(side == .right)
            #expect(action == .volume)
            #expect(abs(delta - (0.05 * config.rightEdge.sensitivity)) < 0.0001)
        } else {
            Issue.record("Expected edgeSlideDelta output")
        }

        // BreakTouch(5) lifts finger -> ends slide and unfreezes cursor immediately
        let f3 = engine.processFrame(
            touches: [TouchSample(id: 1, x: 0.958, y: 0.36, size: 0.6, phase: .breakTouch, timestamp: 1.10)],
            timestamp: 1.10,
            configuration: config
        )
        #expect(f3.phase == .idle)
        #expect(f3.shouldFreezeCursor == false)
        #expect(f3.outputs == [.edgeSlideEnded(side: .right, action: .volume)])
    }

    @Test(
        "Left edge downward slide respects direction inversion",
        arguments: [
            (false, -0.08),
            (true, 0.08),
        ]
    )
    func leftEdgeBrightnessAndInversion(inverted: Bool, expectedDelta: Double) throws {
        var engine = TrackpadGestureEngine()
        var config = EdgePadConfiguration.default
        config.leftEdge = EdgeBinding(action: .brightness, inverted: inverted, sensitivity: 1.0)

        _ = engine.processFrame(
            touches: [TouchSample(id: 2, x: 0.04, y: 0.70, size: 1.0, phase: .makeTouch, timestamp: 2.00)],
            timestamp: 2.00,
            configuration: config
        )
        let slide = engine.processFrame(
            touches: [TouchSample(id: 2, x: 0.042, y: 0.62, size: 1.0, phase: .touching, timestamp: 2.04)],
            timestamp: 2.04,
            configuration: config
        )
        #expect(slide.phase == .edgeActive(side: .left, touchID: 2, action: .brightness))
        let out = try #require(slide.outputs.first)
        if case .edgeSlideDelta(let side, let action, let delta) = out {
            #expect(side == .left)
            #expect(action == .brightness)
            #expect(abs(delta - expectedDelta) < 0.0001)
        } else {
            Issue.record("Expected edgeSlideDelta output")
        }
    }

    @Test("Swiping inward past active hysteresis or disabling action mid-slide ends cleanly")
    func activeEdgeSlideDisengagesOnHysteresisOrConfigChange() {
        var engine = TrackpadGestureEngine()
        var config = EdgePadConfiguration.default

        _ = engine.processFrame(
            touches: [TouchSample(id: 7, x: 0.96, y: 0.40, size: 1.0, phase: .makeTouch, timestamp: 7.00)],
            timestamp: 7.00,
            configuration: config
        )
        let active = engine.processFrame(
            touches: [TouchSample(id: 7, x: 0.96, y: 0.48, size: 1.0, phase: .touching, timestamp: 7.04)],
            timestamp: 7.04,
            configuration: config
        )
        #expect(active.phase == .edgeActive(side: .right, touchID: 7, action: .volume))

        // Swiping far inward past edgeZoneWidth + edgeActiveHysteresisMargin disarms and emits edgeSlideEnded
        let exited = engine.processFrame(
            touches: [TouchSample(id: 7, x: 0.50, y: 0.52, size: 1.0, phase: .touching, timestamp: 7.08)],
            timestamp: 7.08,
            configuration: config
        )
        #expect(exited.phase == .disarmed)
        #expect(exited.shouldFreezeCursor == false)
        #expect(exited.outputs == [.edgeSlideEnded(side: .right, action: .volume)])

        // Start a fresh slide, then disable the binding mid-slide
        _ = engine.processFrame(touches: [], timestamp: 7.20, configuration: config)
        _ = engine.processFrame(
            touches: [TouchSample(id: 8, x: 0.96, y: 0.40, size: 1.0, phase: .makeTouch, timestamp: 7.30)],
            timestamp: 7.30,
            configuration: config
        )
        _ = engine.processFrame(
            touches: [TouchSample(id: 8, x: 0.96, y: 0.48, size: 1.0, phase: .touching, timestamp: 7.34)],
            timestamp: 7.34,
            configuration: config
        )
        config.rightEdge.action = .disabled
        let aborted = engine.processFrame(
            touches: [TouchSample(id: 8, x: 0.96, y: 0.55, size: 1.0, phase: .touching, timestamp: 7.38)],
            timestamp: 7.38,
            configuration: config
        )
        #expect(aborted.phase == .disarmed)
        #expect(aborted.shouldFreezeCursor == false)
        #expect(aborted.outputs == [.edgeSlideEnded(side: .right, action: .volume)])
    }

    @Test("Sliding from center toward edge never triggers or freezes cursor")
    func centerToEdgeNeverTriggersEdgeSlide() {
        var engine = TrackpadGestureEngine()
        let config = EdgePadConfiguration.default

        let f1 = engine.processFrame(
            touches: [TouchSample(id: 3, x: 0.50, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 3.00)],
            timestamp: 3.00,
            configuration: config
        )
        #expect(f1.phase == .disarmed)
        #expect(f1.shouldFreezeCursor == false)

        let f2 = engine.processFrame(
            touches: [TouchSample(id: 3, x: 0.96, y: 0.50, size: 1.0, phase: .touching, timestamp: 3.05)],
            timestamp: 3.05,
            configuration: config
        )
        let f3 = engine.processFrame(
            touches: [TouchSample(id: 3, x: 0.96, y: 0.75, size: 1.0, phase: .touching, timestamp: 3.12)],
            timestamp: 3.12,
            configuration: config
        )
        #expect(f2.phase == .disarmed)
        #expect(f3.phase == .disarmed)
        #expect(f3.outputs.isEmpty)
        #expect(f3.shouldFreezeCursor == false)
    }

    @Test("Horizontal swipe inward from edge immediately disarms to normal pointer movement")
    func edgeStartHorizontalSwipeDisarmsImmediately() {
        var engine = TrackpadGestureEngine()
        let config = EdgePadConfiguration.default

        _ = engine.processFrame(
            touches: [TouchSample(id: 4, x: 0.96, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 4.00)],
            timestamp: 4.00,
            configuration: config
        )
        let inward = engine.processFrame(
            touches: [TouchSample(id: 4, x: 0.90, y: 0.505, size: 1.0, phase: .touching, timestamp: 4.03)],
            timestamp: 4.03,
            configuration: config
        )
        #expect(inward.phase == .disarmed)
        #expect(inward.shouldFreezeCursor == false)
        #expect(inward.outputs.isEmpty)
    }

    @Test("Resting finger on edge auto-disarms after timeout")
    func restingFingerOnEdgeAutoDisarms() {
        var engine = TrackpadGestureEngine()
        let config = EdgePadConfiguration.default

        let f1 = engine.processFrame(
            touches: [TouchSample(id: 5, x: 0.96, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 5.00)],
            timestamp: 5.00,
            configuration: config
        )
        #expect(f1.shouldFreezeCursor == true)

        let f2 = engine.processFrame(
            touches: [TouchSample(id: 5, x: 0.96, y: 0.501, size: 1.0, phase: .touching, timestamp: 5.50)],
            timestamp: 5.50,
            configuration: config
        )
        #expect(f2.phase == .disarmed)
        #expect(f2.shouldFreezeCursor == false)
    }

    @Test("Palm rejection ignores oversized contacts")
    func palmRejectionIgnoresLargeContact() {
        var engine = TrackpadGestureEngine()
        let config = EdgePadConfiguration.default

        let f1 = engine.processFrame(
            touches: [TouchSample(id: 6, x: 0.95, y: 0.20, size: 4.2, phase: .touching, timestamp: 6.00)],
            timestamp: 6.00,
            configuration: config
        )
        #expect(f1.phase == .idle)
        #expect(f1.shouldFreezeCursor == false)
        #expect(f1.filteredTouches.isEmpty)
    }

    @Test("Corner single-tap, double-tap, timeout expiry, cross-corner rejection, and edge coexistence")
    func cornerTapsAndEdgeCoexistence() {
        var engine = TrackpadGestureEngine()
        var config = EdgePadConfiguration.default

        // Double tap top-left -> Play/Pause
        _ = engine.processFrame(
            touches: [TouchSample(id: 10, x: 0.05, y: 0.92, size: 1.0, phase: .makeTouch, timestamp: 10.00)],
            timestamp: 10.00,
            configuration: config
        )
        let lift1 = engine.processFrame(touches: [], timestamp: 10.08, configuration: config)
        #expect(lift1.outputs.isEmpty)

        _ = engine.processFrame(
            touches: [TouchSample(id: 11, x: 0.06, y: 0.91, size: 1.0, phase: .makeTouch, timestamp: 10.22)],
            timestamp: 10.22,
            configuration: config
        )
        let lift2 = engine.processFrame(touches: [], timestamp: 10.28, configuration: config)
        #expect(lift2.outputs == [.cornerTriggered(corner: .upperLeading, action: .playPause)])

        // Tap 1 top-left, then tap 2 top-right -> must NOT fire either double-tap
        _ = engine.processFrame(
            touches: [TouchSample(id: 13, x: 0.05, y: 0.92, size: 1.0, phase: .makeTouch, timestamp: 12.00)],
            timestamp: 12.00,
            configuration: config
        )
        _ = engine.processFrame(touches: [], timestamp: 12.05, configuration: config)
        _ = engine.processFrame(
            touches: [TouchSample(id: 14, x: 0.95, y: 0.92, size: 1.0, phase: .makeTouch, timestamp: 12.15)],
            timestamp: 12.15,
            configuration: config
        )
        let crossLift = engine.processFrame(touches: [], timestamp: 12.20, configuration: config)
        #expect(crossLift.outputs.isEmpty)

        // Single-tap mode triggers immediately on lift
        config.bottomLeftCorner = CornerBinding(trigger: .singleTap, action: .previousTrack)
        _ = engine.processFrame(
            touches: [TouchSample(id: 15, x: 0.05, y: 0.05, size: 1.0, phase: .makeTouch, timestamp: 13.00)],
            timestamp: 13.00,
            configuration: config
        )
        let singleLift = engine.processFrame(touches: [], timestamp: 13.08, configuration: config)
        #expect(singleLift.outputs == [.cornerTriggered(corner: .lowerLeading, action: .previousTrack)])

        // Slide down from top-left -> cleanly transitions to Left Edge Brightness
        _ = engine.processFrame(
            touches: [TouchSample(id: 12, x: 0.05, y: 0.90, size: 1.0, phase: .makeTouch, timestamp: 14.00)],
            timestamp: 14.00,
            configuration: config
        )
        let slideDown = engine.processFrame(
            touches: [TouchSample(id: 12, x: 0.052, y: 0.80, size: 1.0, phase: .touching, timestamp: 14.06)],
            timestamp: 14.06,
            configuration: config
        )
        #expect(slideDown.phase == .edgeActive(side: .left, touchID: 12, action: .brightness))
        #expect(slideDown.outputs.count == 1)
    }

    @Test("Second finger aborts active edge slide immediately")
    func secondFingerAbortsActiveEdgeSlide() {
        var engine = TrackpadGestureEngine()
        let config = EdgePadConfiguration.default

        _ = engine.processFrame(
            touches: [TouchSample(id: 20, x: 0.96, y: 0.40, size: 1.0, phase: .makeTouch, timestamp: 20.00)],
            timestamp: 20.00,
            configuration: config
        )
        let active = engine.processFrame(
            touches: [TouchSample(id: 20, x: 0.96, y: 0.46, size: 1.0, phase: .touching, timestamp: 20.04)],
            timestamp: 20.04,
            configuration: config
        )
        #expect(active.phase == .edgeActive(side: .right, touchID: 20, action: .volume))

        let twoFinger = engine.processFrame(
            touches: [
                TouchSample(id: 20, x: 0.96, y: 0.46, size: 1.0, phase: .touching, timestamp: 20.08),
                TouchSample(id: 21, x: 0.60, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 20.08)
            ],
            timestamp: 20.08,
            configuration: config
        )
        #expect(twoFinger.phase == .disarmed)
        #expect(twoFinger.shouldFreezeCursor == false)
        #expect(twoFinger.outputs == [.edgeSlideEnded(side: .right, action: .volume)])
    }

    @Test("Three-finger tap dispatches middle click and ignores three-finger drag")
    func threeFingerMiddleClick() {
        var engine = TrackpadGestureEngine()
        var config = EdgePadConfiguration.default
        config.threeFingerMiddleClickEnabled = true

        let down = engine.processFrame(
            touches: [
                TouchSample(id: 30, x: 0.40, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 30.00),
                TouchSample(id: 31, x: 0.50, y: 0.52, size: 1.0, phase: .makeTouch, timestamp: 30.00),
                TouchSample(id: 32, x: 0.60, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 30.00)
            ],
            timestamp: 30.00,
            configuration: config
        )
        #expect(down.phase == .threeFingerCandidate)

        let up = engine.processFrame(touches: [], timestamp: 30.10, configuration: config)
        #expect(up.outputs == [.threeFingerMiddleClick])

        // Three-finger drag should NOT fire middle click
        _ = engine.processFrame(
            touches: [
                TouchSample(id: 33, x: 0.40, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 31.00),
                TouchSample(id: 34, x: 0.50, y: 0.52, size: 1.0, phase: .makeTouch, timestamp: 31.00),
                TouchSample(id: 35, x: 0.60, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 31.00)
            ],
            timestamp: 31.00,
            configuration: config
        )
        _ = engine.processFrame(
            touches: [
                TouchSample(id: 33, x: 0.55, y: 0.50, size: 1.0, phase: .touching, timestamp: 31.06),
                TouchSample(id: 34, x: 0.65, y: 0.52, size: 1.0, phase: .touching, timestamp: 31.06),
                TouchSample(id: 35, x: 0.75, y: 0.50, size: 1.0, phase: .touching, timestamp: 31.06)
            ],
            timestamp: 31.06,
            configuration: config
        )
        let dragUp = engine.processFrame(touches: [], timestamp: 31.12, configuration: config)
        #expect(dragUp.outputs.isEmpty)

        // Realistic staggered 1 -> 2 -> 3 -> 1 -> 0 human three-finger tap
        _ = engine.processFrame(
            touches: [TouchSample(id: 40, x: 0.45, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 32.00)],
            timestamp: 32.00,
            configuration: config
        )
        _ = engine.processFrame(
            touches: [
                TouchSample(id: 40, x: 0.45, y: 0.50, size: 1.0, phase: .touching, timestamp: 32.01),
                TouchSample(id: 41, x: 0.52, y: 0.52, size: 1.0, phase: .makeTouch, timestamp: 32.01)
            ],
            timestamp: 32.01,
            configuration: config
        )
        let peak3 = engine.processFrame(
            touches: [
                TouchSample(id: 40, x: 0.45, y: 0.50, size: 1.0, phase: .touching, timestamp: 32.02),
                TouchSample(id: 41, x: 0.52, y: 0.52, size: 1.0, phase: .touching, timestamp: 32.02),
                TouchSample(id: 42, x: 0.59, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 32.02)
            ],
            timestamp: 32.02,
            configuration: config
        )
        #expect(peak3.phase == .threeFingerCandidate)
        _ = engine.processFrame(
            touches: [TouchSample(id: 40, x: 0.45, y: 0.50, size: 1.0, phase: .touching, timestamp: 32.09)],
            timestamp: 32.09,
            configuration: config
        )
        let staggeredUp = engine.processFrame(touches: [], timestamp: 32.11, configuration: config)
        #expect(staggeredUp.outputs == [.threeFingerMiddleClick])
    }

    @Test("Configuration clamping sanitizes NaN/Inf scalars and round-trips UserDefaults")
    func configurationClampingAndPersistence() throws {
        let suiteName = "io.github.dadada98hu.edgepad.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var raw = EdgePadConfiguration.default
        raw.edgeZoneWidth = .nan
        raw.cornerWidth = .infinity
        raw.leftEdge.sensitivity = .nan
        raw.rightEdge.sensitivity = 99.0
        raw.excludedBundleIDs = ["  com.apple.Safari ", "", "com.apple.Safari", "org.blenderfoundation.blender"]

        let clampedScalars = raw.clampedScalarsOnly()
        #expect(clampedScalars.edgeZoneWidth == 0.11)
        #expect(clampedScalars.cornerWidth == 0.16)
        #expect(clampedScalars.leftEdge.sensitivity == 1.25)
        #expect(clampedScalars.rightEdge.sensitivity == 3.0)

        EdgePadConfigStorage.save(raw, to: defaults)
        let loaded = EdgePadConfigStorage.load(from: defaults)
        #expect(loaded.edgeZoneWidth == 0.11)
        #expect(loaded.rightEdge.sensitivity == 3.0)
        #expect(loaded.excludedBundleIDs == ["com.apple.Safari", "org.blenderfoundation.blender"])
    }

    @Test("EnginePhase localizedLabel formats non-empty descriptions across all cases")
    func enginePhaseLabels() {
        let phases: [EnginePhase] = [
            .idle,
            .edgeArmed(side: .left, touchID: 1),
            .edgeActive(side: .right, touchID: 1, action: .volume),
            .cornerCandidate(corner: .upperLeading, touchID: 1),
            .threeFingerCandidate,
            .disarmed,
        ]
        for phase in phases {
            #expect(!phase.localizedLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @Test("Three-finger drag, 4-finger tap, and fast single-finger swipe cannot resurrect a 3-finger middle click")
    func threeFingerCannotResurrectAfterDragOrFourFingers() {
        var engine = TrackpadGestureEngine()
        var config = EdgePadConfiguration.default
        config.threeFingerMiddleClickEnabled = true

        // 1) Fast 3-finger drag within 0.12s -> cancelled on frame 3 -> frame 4 still 3 fingers MUST NOT resurrect!
        _ = engine.processFrame(
            touches: [TouchSample(id: 1, x: 0.40, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 1.00)],
            timestamp: 1.00,
            configuration: config
        )
        _ = engine.processFrame(
            touches: [
                TouchSample(id: 1, x: 0.40, y: 0.50, size: 1.0, phase: .touching, timestamp: 1.01),
                TouchSample(id: 2, x: 0.50, y: 0.52, size: 1.0, phase: .makeTouch, timestamp: 1.01),
                TouchSample(id: 3, x: 0.60, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 1.01),
            ],
            timestamp: 1.01,
            configuration: config
        )
        let dragged = engine.processFrame(
            touches: [
                TouchSample(id: 1, x: 0.40, y: 0.50, size: 1.0, phase: .touching, timestamp: 1.04),
                TouchSample(id: 2, x: 0.59, y: 0.52, size: 1.0, phase: .touching, timestamp: 1.04),
                TouchSample(id: 3, x: 0.60, y: 0.50, size: 1.0, phase: .touching, timestamp: 1.04),
            ],
            timestamp: 1.04,
            configuration: config
        )
        #expect(dragged.phase == .disarmed)
        let afterDrag = engine.processFrame(
            touches: [
                TouchSample(id: 1, x: 0.40, y: 0.50, size: 1.0, phase: .touching, timestamp: 1.05),
                TouchSample(id: 2, x: 0.59, y: 0.52, size: 1.0, phase: .touching, timestamp: 1.05),
                TouchSample(id: 3, x: 0.60, y: 0.50, size: 1.0, phase: .touching, timestamp: 1.05),
            ],
            timestamp: 1.05,
            configuration: config
        )
        #expect(afterDrag.phase == .disarmed)
        #expect(engine.processFrame(touches: [], timestamp: 1.07, configuration: config).outputs.isEmpty)

        // 2) 4-finger tap lifting 4th finger first within 0.12s MUST NOT fire middle click
        _ = engine.processFrame(
            touches: [TouchSample(id: 10, x: 0.30, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 2.00)],
            timestamp: 2.00,
            configuration: config
        )
        let fourDown = engine.processFrame(
            touches: [
                TouchSample(id: 10, x: 0.30, y: 0.50, size: 1.0, phase: .touching, timestamp: 2.01),
                TouchSample(id: 11, x: 0.40, y: 0.52, size: 1.0, phase: .makeTouch, timestamp: 2.01),
                TouchSample(id: 12, x: 0.50, y: 0.52, size: 1.0, phase: .makeTouch, timestamp: 2.01),
                TouchSample(id: 13, x: 0.60, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 2.01),
            ],
            timestamp: 2.01,
            configuration: config
        )
        #expect(fourDown.phase == .disarmed)
        let threeLeft = engine.processFrame(
            touches: [
                TouchSample(id: 10, x: 0.30, y: 0.50, size: 1.0, phase: .touching, timestamp: 2.04),
                TouchSample(id: 11, x: 0.40, y: 0.52, size: 1.0, phase: .touching, timestamp: 2.04),
                TouchSample(id: 12, x: 0.50, y: 0.52, size: 1.0, phase: .touching, timestamp: 2.04),
            ],
            timestamp: 2.04,
            configuration: config
        )
        #expect(threeLeft.phase == .disarmed)
        #expect(engine.processFrame(touches: [], timestamp: 2.07, configuration: config).outputs.isEmpty)

        // 3) Single finger swipes 0.18 across pad before 2 more fingers touch down -> MUST NOT fire middle click
        _ = engine.processFrame(
            touches: [TouchSample(id: 20, x: 0.30, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 3.00)],
            timestamp: 3.00,
            configuration: config
        )
        let swipePlusTwo = engine.processFrame(
            touches: [
                TouchSample(id: 20, x: 0.48, y: 0.50, size: 1.0, phase: .touching, timestamp: 3.03),
                TouchSample(id: 21, x: 0.58, y: 0.52, size: 1.0, phase: .makeTouch, timestamp: 3.03),
                TouchSample(id: 22, x: 0.68, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 3.03),
            ],
            timestamp: 3.03,
            configuration: config
        )
        #expect(swipePlusTwo.phase == .disarmed)
        #expect(engine.processFrame(touches: [], timestamp: 3.06, configuration: config).outputs.isEmpty)

        // 4) Single finger drags out and back before 2 more fingers land -> MUST NOT fire middle click
        _ = engine.processFrame(
            touches: [TouchSample(id: 25, x: 0.40, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 3.50)],
            timestamp: 3.50,
            configuration: config
        )
        _ = engine.processFrame(
            touches: [TouchSample(id: 25, x: 0.52, y: 0.50, size: 1.0, phase: .touching, timestamp: 3.52)],
            timestamp: 3.52,
            configuration: config
        )
        let backAndLand = engine.processFrame(
            touches: [
                TouchSample(id: 25, x: 0.40, y: 0.50, size: 1.0, phase: .touching, timestamp: 3.54),
                TouchSample(id: 26, x: 0.50, y: 0.52, size: 1.0, phase: .makeTouch, timestamp: 3.54),
                TouchSample(id: 27, x: 0.60, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 3.54),
            ],
            timestamp: 3.54,
            configuration: config
        )
        #expect(backAndLand.phase == .disarmed)
        #expect(engine.processFrame(touches: [], timestamp: 3.57, configuration: config).outputs.isEmpty)

        // 5) 3 -> 1 lift with an unrelated new touch ID disarms immediately
        _ = engine.processFrame(
            touches: [
                TouchSample(id: 30, x: 0.40, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 4.00),
                TouchSample(id: 31, x: 0.50, y: 0.52, size: 1.0, phase: .makeTouch, timestamp: 4.00),
                TouchSample(id: 32, x: 0.60, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 4.00),
            ],
            timestamp: 4.00,
            configuration: config
        )
        let stranger = engine.processFrame(
            touches: [TouchSample(id: 99, x: 0.45, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 4.04)],
            timestamp: 4.04,
            configuration: config
        )
        #expect(stranger.phase == .disarmed)
        #expect(engine.processFrame(touches: [], timestamp: 4.08, configuration: config).outputs.isEmpty)

        // 6) Disabling 3-finger middle click mid-lift (3 -> 1 -> 0) disarms cleanly
        _ = engine.processFrame(
            touches: [
                TouchSample(id: 40, x: 0.40, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 5.00),
                TouchSample(id: 41, x: 0.50, y: 0.52, size: 1.0, phase: .makeTouch, timestamp: 5.00),
                TouchSample(id: 42, x: 0.60, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 5.00),
            ],
            timestamp: 5.00,
            configuration: config
        )
        config.threeFingerMiddleClickEnabled = false
        let disabledLift = engine.processFrame(
            touches: [TouchSample(id: 40, x: 0.40, y: 0.50, size: 1.0, phase: .touching, timestamp: 5.04)],
            timestamp: 5.04,
            configuration: config
        )
        #expect(disabledLift.phase == .disarmed)
        #expect(engine.processFrame(touches: [], timestamp: 5.08, configuration: config).outputs.isEmpty)
    }

    @Test("Intervening center touch or multi-touch invalidates pending corner double-tap")
    func interveningGestureInvalidatesPendingDoubleTap() {
        var engine = TrackpadGestureEngine()
        let config = EdgePadConfiguration.default

        // First tap in top-left corner
        _ = engine.processFrame(
            touches: [TouchSample(id: 1, x: 0.05, y: 0.92, size: 1.0, phase: .makeTouch, timestamp: 10.00)],
            timestamp: 10.00,
            configuration: config
        )
        _ = engine.processFrame(touches: [], timestamp: 10.05, configuration: config)

        // Intervening center touch
        _ = engine.processFrame(
            touches: [TouchSample(id: 2, x: 0.50, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 10.10)],
            timestamp: 10.10,
            configuration: config
        )
        _ = engine.processFrame(touches: [], timestamp: 10.15, configuration: config)

        // Single tap in top-left within 0.36s of the first tap MUST NOT fire playPause
        _ = engine.processFrame(
            touches: [TouchSample(id: 3, x: 0.05, y: 0.92, size: 1.0, phase: .makeTouch, timestamp: 10.22)],
            timestamp: 10.22,
            configuration: config
        )
        let lift = engine.processFrame(touches: [], timestamp: 10.26, configuration: config)
        #expect(lift.outputs.isEmpty)

        // Intervening multi-touch invalidates the pending tap set at 10.26
        _ = engine.processFrame(
            touches: [
                TouchSample(id: 4, x: 0.45, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 10.30),
                TouchSample(id: 5, x: 0.55, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 10.30),
            ],
            timestamp: 10.30,
            configuration: config
        )
        _ = engine.processFrame(touches: [], timestamp: 10.34, configuration: config)
        _ = engine.processFrame(
            touches: [TouchSample(id: 6, x: 0.05, y: 0.92, size: 1.0, phase: .makeTouch, timestamp: 10.40)],
            timestamp: 10.40,
            configuration: config
        )
        let liftAfterMulti = engine.processFrame(touches: [], timestamp: 10.44, configuration: config)
        #expect(liftAfterMulti.outputs.isEmpty)

        // Intervening same-corner drag to center (.cornerCandidate -> .disarmed) invalidates the pending tap set at 10.44
        _ = engine.processFrame(
            touches: [TouchSample(id: 7, x: 0.14, y: 0.92, size: 1.0, phase: .makeTouch, timestamp: 10.50)],
            timestamp: 10.50,
            configuration: config
        )
        let draggedOut = engine.processFrame(
            touches: [TouchSample(id: 7, x: 0.55, y: 0.50, size: 1.0, phase: .touching, timestamp: 10.55)],
            timestamp: 10.55,
            configuration: config
        )
        #expect(draggedOut.phase == .disarmed)
        _ = engine.processFrame(touches: [], timestamp: 10.58, configuration: config)
        _ = engine.processFrame(
            touches: [TouchSample(id: 8, x: 0.05, y: 0.92, size: 1.0, phase: .makeTouch, timestamp: 10.65)],
            timestamp: 10.65,
            configuration: config
        )
        let liftAfterCornerDrag = engine.processFrame(touches: [], timestamp: 10.69, configuration: config)
        #expect(liftAfterCornerDrag.outputs.isEmpty)

        // Intervening opposite-edge horizontal inward swipe (.edgeArmed -> .disarmed) invalidates the pending tap set at 10.69
        _ = engine.processFrame(
            touches: [TouchSample(id: 9, x: 0.95, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 10.74)],
            timestamp: 10.74,
            configuration: config
        )
        let inwardSwipe = engine.processFrame(
            touches: [TouchSample(id: 9, x: 0.70, y: 0.50, size: 1.0, phase: .touching, timestamp: 10.78)],
            timestamp: 10.78,
            configuration: config
        )
        #expect(inwardSwipe.phase == .disarmed)
        _ = engine.processFrame(touches: [], timestamp: 10.80, configuration: config)
        _ = engine.processFrame(
            touches: [TouchSample(id: 10, x: 0.05, y: 0.92, size: 1.0, phase: .makeTouch, timestamp: 10.88)],
            timestamp: 10.88,
            configuration: config
        )
        let liftAfterOppositeEdge = engine.processFrame(touches: [], timestamp: 10.92, configuration: config)
        #expect(liftAfterOppositeEdge.outputs.isEmpty)
    }

    @Test("Global disable mid-slide emits edgeSlideEnded and non-finite/clock-reversed frames fail safely")
    func globalDisableMidSlideAndMalformedFrames() {
        var engine = TrackpadGestureEngine()
        var config = EdgePadConfiguration.default

        _ = engine.processFrame(
            touches: [TouchSample(id: 1, x: 0.96, y: 0.40, size: 1.0, phase: .makeTouch, timestamp: 5.00)],
            timestamp: 5.00,
            configuration: config
        )
        let active = engine.processFrame(
            touches: [TouchSample(id: 1, x: 0.96, y: 0.50, size: 1.0, phase: .touching, timestamp: 5.04)],
            timestamp: 5.04,
            configuration: config
        )
        #expect(active.phase == .edgeActive(side: .right, touchID: 1, action: .volume))

        // Disabling globally mid-slide must emit edgeSlideEnded so downstream scroll/haptics close cleanly
        config.isEnabled = false
        let disabled = engine.processFrame(
            touches: [TouchSample(id: 1, x: 0.96, y: 0.55, size: 1.0, phase: .touching, timestamp: 5.08)],
            timestamp: 5.08,
            configuration: config
        )
        #expect(disabled.phase == .idle)
        #expect(disabled.shouldFreezeCursor == false)
        #expect(disabled.outputs == [.edgeSlideEnded(side: .right, action: .volume)])

        // Re-enable: non-finite touch coordinates and negative size are ignored; NaN timestamp resets safely
        config.isEnabled = true
        let badTouch = engine.processFrame(
            touches: [
                TouchSample(id: 2, x: .nan, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 6.00),
                TouchSample(id: 3, x: 0.96, y: .infinity, size: 1.0, phase: .makeTouch, timestamp: 6.00),
                TouchSample(id: 4, x: 0.96, y: 0.50, size: -0.5, phase: .makeTouch, timestamp: 6.00),
            ],
            timestamp: 6.00,
            configuration: config
        )
        #expect(badTouch.phase == .idle)
        #expect(badTouch.filteredTouches.isEmpty)

        // Backward timestamp jump invalidates stale pending double-tap instead of matching negative delta
        _ = engine.processFrame(
            touches: [TouchSample(id: 5, x: 0.05, y: 0.92, size: 1.0, phase: .makeTouch, timestamp: 100.00)],
            timestamp: 100.00,
            configuration: config
        )
        _ = engine.processFrame(touches: [], timestamp: 100.05, configuration: config)
        _ = engine.processFrame(
            touches: [TouchSample(id: 6, x: 0.05, y: 0.92, size: 1.0, phase: .makeTouch, timestamp: 1.00)],
            timestamp: 1.00,
            configuration: config
        )
        let afterClockJump = engine.processFrame(touches: [], timestamp: 1.05, configuration: config)
        #expect(afterClockJump.outputs.isEmpty)

        // Non-finite timestamp during an active slide emits edgeSlideEnded and resets cleanly
        _ = engine.processFrame(
            touches: [TouchSample(id: 7, x: 0.96, y: 0.40, size: 1.0, phase: .makeTouch, timestamp: 2.00)],
            timestamp: 2.00,
            configuration: config
        )
        _ = engine.processFrame(
            touches: [TouchSample(id: 7, x: 0.96, y: 0.48, size: 1.0, phase: .touching, timestamp: 2.04)],
            timestamp: 2.04,
            configuration: config
        )
        let nanTs = engine.processFrame(
            touches: [TouchSample(id: 7, x: 0.96, y: 0.52, size: 1.0, phase: .touching, timestamp: .nan)],
            timestamp: .nan,
            configuration: config
        )
        #expect(nanTs.phase == .idle)
        #expect(nanTs.outputs == [.edgeSlideEnded(side: .right, action: .volume)])
    }

    @Test("Corner-only zone outside edge band handles tap, travel cancellation, and timeout; corrupt UserDefaults falls back cleanly")
    func cornerOnlyZoneAndCorruptDefaultsFallback() throws {
        var engine = TrackpadGestureEngine()
        let config = EdgePadConfiguration.default

        // x=0.14 is outside edgeZoneWidth (0.11) but inside cornerWidth (0.16)
        let down = engine.processFrame(
            touches: [TouchSample(id: 1, x: 0.14, y: 0.92, size: 1.0, phase: .makeTouch, timestamp: 1.00)],
            timestamp: 1.00,
            configuration: config
        )
        #expect(down.phase == .cornerCandidate(corner: .upperLeading, touchID: 1))
        #expect(down.shouldFreezeCursor == true)

        // Exceeding maxTapDuration disarms corner candidate
        let timedOut = engine.processFrame(
            touches: [TouchSample(id: 1, x: 0.14, y: 0.92, size: 1.0, phase: .touching, timestamp: 1.35)],
            timestamp: 1.35,
            configuration: config
        )
        #expect(timedOut.phase == .disarmed)
        #expect(timedOut.shouldFreezeCursor == false)
        _ = engine.processFrame(touches: [], timestamp: 1.40, configuration: config)

        // Corrupt JSON in UserDefaults falls back to .default cleanly
        let suiteName = "io.github.dadada98hu.edgepad.corrupt.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(Data("{not-valid-json".utf8), forKey: EdgePadConfigStorage.defaultsKey)
        #expect(EdgePadConfigStorage.load(from: defaults) == .default)
    }

    @Test("Legacy v1.2.3 configuration JSON without hapticStrength decodes cleanly and clamps non-finite/out-of-range strength")
    func legacyConfigMigrationAndHapticStrengthClamping() throws {
        // Simulates a persisted v1.2.3 payload missing `hapticStrength`
        let legacyJSON = """
        {
          "isEnabled": true,
          "leftEdge": { "action": "volume", "inverted": true, "sensitivity": 1.8 },
          "rightEdge": { "action": "brightness", "inverted": false, "sensitivity": 1.1 },
          "topLeftCorner": { "trigger": "singleTap", "action": "toggleMute" },
          "topRightCorner": { "trigger": "doubleTap", "action": "playPause" },
          "bottomLeftCorner": { "trigger": "disabled", "action": "previousTrack" },
          "bottomRightCorner": { "trigger": "disabled", "action": "nextTrack" },
          "threeFingerMiddleClickEnabled": true,
          "edgeZoneWidth": 0.14,
          "cornerWidth": 0.16,
          "cornerHeight": 0.22,
          "activationDeadzone": 0.024,
          "verticalDominanceRatio": 1.35,
          "maxPalmSize": 2.8,
          "hapticFeedbackEnabled": true,
          "showFloatingHUD": true,
          "freezeCursorDuringEdgeSlide": true,
          "hudAutoHideDelay": 1.5,
          "excludedBundleIDs": ["org.blenderfoundation.blender"]
        }
        """

        let decoded = try JSONDecoder().decode(EdgePadConfiguration.self, from: Data(legacyJSON.utf8)).clamped()
        #expect(decoded.leftEdge.action == .volume)
        #expect(decoded.leftEdge.inverted == true)
        #expect(decoded.rightEdge.action == .brightness)
        #expect(decoded.threeFingerMiddleClickEnabled == true)
        #expect(decoded.excludedBundleIDs == ["org.blenderfoundation.blender"])
        #expect(decoded.hapticStrength == EdgePadConfiguration.defaultHapticStrength)

        var extreme = EdgePadConfiguration.default
        extreme.hapticStrength = 0.01
        #expect(extreme.clamped().hapticStrength == EdgePadConfiguration.hapticStrengthRange.lowerBound)
        extreme.hapticStrength = 5.0
        #expect(extreme.clamped().hapticStrength == EdgePadConfiguration.hapticStrengthRange.upperBound)
        extreme.hapticStrength = .nan
        #expect(extreme.clamped().hapticStrength == EdgePadConfiguration.defaultHapticStrength)
        extreme.hapticStrength = .infinity
        #expect(extreme.clamped().hapticStrength == EdgePadConfiguration.defaultHapticStrength)
    }
}
