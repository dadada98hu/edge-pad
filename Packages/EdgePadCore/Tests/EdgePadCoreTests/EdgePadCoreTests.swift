import Foundation
import Testing
@testable import EdgePadCore

@Suite("EdgePadCore 手势引擎与几何过滤器测试")
struct EdgePadCoreTests {
    @Test("MTTouchState 0 起始映射：仅 MakeTouch(3) 与 Touching(4) 为有效接触，悬停(2)与离手(5)必须过滤")
    func touchPhaseZeroBasedMapping() {
        #expect(TouchPhase(rawMTState: 0) == .notTracking)
        #expect(TouchPhase(rawMTState: 1) == .startInRange)
        #expect(TouchPhase(rawMTState: 2) == .hoverInRange)
        #expect(TouchPhase(rawMTState: 3) == .makeTouch)
        #expect(TouchPhase(rawMTState: 4) == .touching)
        #expect(TouchPhase(rawMTState: 5) == .breakTouch)
        #expect(TouchPhase(rawMTState: 6) == .lingerInRange)
        #expect(TouchPhase(rawMTState: 7) == .outOfRange)

        #expect(!TouchPhase.notTracking.isContactActive)
        #expect(!TouchPhase.startInRange.isContactActive)
        #expect(!TouchPhase.hoverInRange.isContactActive)
        #expect(TouchPhase.makeTouch.isContactActive)
        #expect(TouchPhase.touching.isContactActive)
        #expect(!TouchPhase.breakTouch.isContactActive)
        #expect(!TouchPhase.lingerInRange.isContactActive)
        #expect(!TouchPhase.outOfRange.isContactActive)

        // Hover over edge must NOT arm or freeze cursor.
        var engine = TrackpadGestureEngine()
        let hoverEval = engine.processFrame(
            touches: [TouchSample(id: 1, x: 0.96, y: 0.50, size: 1.0, phase: .hoverInRange, timestamp: 0.1)],
            timestamp: 0.1,
            configuration: .default
        )
        #expect(hoverEval.phase == .idle)
        #expect(hoverEval.shouldFreezeCursor == false)
    }

    @Test("真实触控板过滤器拒绝 Touch Bar 并接受内置与外接妙控板")
    func trackpadSurfaceFilter() {
        // Real MacBook Pro Touch Bar dimensions observed on hardware (23212 x 810 in 0.01mm units)
        #expect(!TrackpadSurfaceDescriptor.isValidTrackpadSurface(widthHundredthsMM: 23212, heightHundredthsMM: 810))
        // Real built-in MacBook Pro trackpad dimensions observed on hardware (12740 x 7759)
        #expect(TrackpadSurfaceDescriptor.isValidTrackpadSurface(widthHundredthsMM: 12740, heightHundredthsMM: 7759))
        // External Magic Trackpad typical dimensions
        #expect(TrackpadSurfaceDescriptor.isValidTrackpadSurface(widthHundredthsMM: 16000, heightHundredthsMM: 11490))
        // Degenerate zero/tiny sensor
        #expect(!TrackpadSurfaceDescriptor.isValidTrackpadSurface(widthHundredthsMM: 0, heightHundredthsMM: 0))
    }

    @Test("右边缘起手向上滑动触发音量递增且冻结光标，BreakTouch(5) 立即结束并解冻")
    func rightEdgeVerticalSlideAdjustsVolume() {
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
        #expect(f2.outputs.count == 1)
        if case .edgeSlideDelta(let side, let action, let delta) = f2.outputs[0] {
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

    @Test("左边缘向下滑动：默认关闭反转输出负亮度增量，开启反转输出正亮度增量")
    func leftEdgeBrightnessAndInversion() {
        // 1) inverted == false -> downward slide yields negative delta
        var engineNormal = TrackpadGestureEngine()
        var normalConfig = EdgePadConfiguration.default
        normalConfig.leftEdge = EdgeBinding(action: .brightness, inverted: false, sensitivity: 1.0)

        _ = engineNormal.processFrame(
            touches: [TouchSample(id: 2, x: 0.04, y: 0.70, size: 1.0, phase: .makeTouch, timestamp: 2.00)],
            timestamp: 2.00,
            configuration: normalConfig
        )
        let normalSlide = engineNormal.processFrame(
            touches: [TouchSample(id: 2, x: 0.042, y: 0.62, size: 1.0, phase: .touching, timestamp: 2.04)],
            timestamp: 2.04,
            configuration: normalConfig
        )
        #expect(normalSlide.phase == .edgeActive(side: .left, touchID: 2, action: .brightness))
        if case .edgeSlideDelta(let side, let action, let delta) = normalSlide.outputs.first {
            #expect(side == .left)
            #expect(action == .brightness)
            #expect(abs(delta - (-0.08)) < 0.0001)
        } else {
            Issue.record("Expected non-inverted negative brightness delta")
        }

        // 2) inverted == true -> downward slide yields positive delta
        var engineInverted = TrackpadGestureEngine()
        var invertedConfig = EdgePadConfiguration.default
        invertedConfig.leftEdge = EdgeBinding(action: .brightness, inverted: true, sensitivity: 1.0)

        _ = engineInverted.processFrame(
            touches: [TouchSample(id: 3, x: 0.04, y: 0.70, size: 1.0, phase: .makeTouch, timestamp: 2.20)],
            timestamp: 2.20,
            configuration: invertedConfig
        )
        let invertedSlide = engineInverted.processFrame(
            touches: [TouchSample(id: 3, x: 0.045, y: 0.62, size: 1.0, phase: .touching, timestamp: 2.24)],
            timestamp: 2.24,
            configuration: invertedConfig
        )
        #expect(invertedSlide.phase == .edgeActive(side: .left, touchID: 3, action: .brightness))
        if case .edgeSlideDelta(let side, let action, let delta) = invertedSlide.outputs.first {
            #expect(side == .left)
            #expect(action == .brightness)
            #expect(abs(delta - 0.08) < 0.0001)
        } else {
            Issue.record("Expected inverted positive brightness delta")
        }
    }

    @Test("从触控板中部滑入右边缘绝不误触且不冻结光标")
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

    @Test("边缘起手后横向往中部滑动立刻放行给正常鼠标")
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

    @Test("边缘起手静置超过超时自动解冻光标防止卡死")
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

    @Test("手掌误触（超大接触面积）被直接过滤")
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

    @Test("左上角双击触发播放/暂停，单次点按不会误触发；同角落竖滑平滑切入左边缘调亮度")
    func topLeftCornerDoubleTapAndEdgeSlideCoexistence() {
        var engine = TrackpadGestureEngine()
        let config = EdgePadConfiguration.default

        // Tap 1 in top-left corner
        _ = engine.processFrame(
            touches: [TouchSample(id: 10, x: 0.05, y: 0.92, size: 1.0, phase: .makeTouch, timestamp: 10.00)],
            timestamp: 10.00,
            configuration: config
        )
        let lift1 = engine.processFrame(touches: [], timestamp: 10.08, configuration: config)
        #expect(lift1.outputs.isEmpty)

        // Tap 2 within doubleTapWindow -> triggers Play/Pause
        _ = engine.processFrame(
            touches: [TouchSample(id: 11, x: 0.06, y: 0.91, size: 1.0, phase: .makeTouch, timestamp: 10.22)],
            timestamp: 10.22,
            configuration: config
        )
        let lift2 = engine.processFrame(touches: [], timestamp: 10.28, configuration: config)
        #expect(lift2.outputs == [.cornerTriggered(corner: .upperLeading, action: .playPause)])

        // Now land in top-left corner and slide DOWN -> cleanly becomes Left Edge Brightness!
        _ = engine.processFrame(
            touches: [TouchSample(id: 12, x: 0.05, y: 0.90, size: 1.0, phase: .makeTouch, timestamp: 11.00)],
            timestamp: 11.00,
            configuration: config
        )
        let slideDown = engine.processFrame(
            touches: [TouchSample(id: 12, x: 0.052, y: 0.80, size: 1.0, phase: .touching, timestamp: 11.06)],
            timestamp: 11.06,
            configuration: config
        )
        #expect(slideDown.phase == .edgeActive(side: .left, touchID: 12, action: .brightness))
        #expect(slideDown.outputs.count == 1)
    }

    @Test("滑动中第二根手指落地立刻终止边缘控制并交还光标")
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

    @Test("开启三指中键时三指快速点按（含交错落指）触发中键，移动过大不触发")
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

    @Test("配置边界裁剪与 UserDefaults 持久化往返一致")
    func configurationClampingAndPersistence() {
        let suiteName = "io.github.dadada98hu.edgepad.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            Issue.record("Failed to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var raw = EdgePadConfiguration.default
        raw.edgeZoneWidth = 0.99
        raw.leftEdge.sensitivity = 99.0
        raw.excludedBundleIDs = ["  com.apple.Safari ", "", "com.apple.Safari", "org.blenderfoundation.blender"]

        EdgePadConfigStorage.save(raw, to: defaults)
        let loaded = EdgePadConfigStorage.load(from: defaults)
        #expect(loaded.edgeZoneWidth == 0.20)
        #expect(loaded.leftEdge.sensitivity == 3.0)
        #expect(loaded.excludedBundleIDs == ["com.apple.Safari", "org.blenderfoundation.blender"])
    }
}
