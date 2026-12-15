import CoreGraphics
import EdgePadCore
import Foundation
import os
import Testing
@testable import EdgePad

@Suite("EdgePad 应用层 ABI、多设备隔离与 EventTap 安全门禁测试")
struct EdgePadAppTests {
    @Test("RawMTTouchDecoder 按字面量 64 位 C-ABI 偏移与 0 起始 MTTouchState 精确解码")
    func rawMTTouchDecoderReadsLiteralCABILayout() {
        // Literal 64-bit Apple MultitouchSupport MTTouch offsets (stride=96):
        // id=+16, state=+20 (2=hover, 3=makeTouch, 4=touching, 5=breakTouch), posX=+32, posY=+36, size=+48
        var buffer = [UInt8](repeating: 0, count: 96 * 3)
        buffer.withUnsafeMutableBytes { rawBuf in
            // Touch 0: hover (state=2) -> must NOT be active contact
            rawBuf.storeBytes(of: Int32(5), toByteOffset: 16, as: Int32.self)
            rawBuf.storeBytes(of: Int32(2), toByteOffset: 20, as: Int32.self)
            rawBuf.storeBytes(of: Float(0.95), toByteOffset: 32, as: Float.self)
            rawBuf.storeBytes(of: Float(0.42), toByteOffset: 36, as: Float.self)
            rawBuf.storeBytes(of: Float(1.10), toByteOffset: 48, as: Float.self)

            // Touch 1 (stride 96): makeTouch (state=3) -> active contact
            rawBuf.storeBytes(of: Int32(7), toByteOffset: 96 + 16, as: Int32.self)
            rawBuf.storeBytes(of: Int32(3), toByteOffset: 96 + 20, as: Int32.self)
            rawBuf.storeBytes(of: Float(0.05), toByteOffset: 96 + 32, as: Float.self)
            rawBuf.storeBytes(of: Float(0.88), toByteOffset: 96 + 36, as: Float.self)
            rawBuf.storeBytes(of: Float(0.90), toByteOffset: 96 + 48, as: Float.self)

            // Touch 2 (stride 192): breakTouch (state=5) -> must NOT be active contact
            rawBuf.storeBytes(of: Int32(9), toByteOffset: 192 + 16, as: Int32.self)
            rawBuf.storeBytes(of: Int32(5), toByteOffset: 192 + 20, as: Int32.self)
            rawBuf.storeBytes(of: Float(0.96), toByteOffset: 192 + 32, as: Float.self)
            rawBuf.storeBytes(of: Float(0.50), toByteOffset: 192 + 36, as: Float.self)
            rawBuf.storeBytes(of: Float(0.60), toByteOffset: 192 + 48, as: Float.self)
        }

        let decoded: [TouchSample] = buffer.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return [] }
            return RawMTTouchDecoder.decode(from: base, count: 3, timestamp: 12.5)
        }
        #expect(decoded.count == 3)
        #expect(decoded[0].id == 5 && decoded[0].phase == .hoverInRange && !decoded[0].isContactActive)
        #expect(decoded[1].id == 7 && decoded[1].phase == .makeTouch && decoded[1].isContactActive)
        #expect(abs(decoded[1].x - 0.05) < 0.0001 && abs(decoded[1].y - 0.88) < 0.0001)
        #expect(decoded[2].id == 9 && decoded[2].phase == .breakTouch && !decoded[2].isContactActive)
    }

    @Test("GestureRuntimeBridge 按设备指针隔离双触控板状态并同步冻结/释放光标")
    func runtimeBridgeIsolatesMultipleTrackpads() {
        let freezeHistory = OSAllocatedUnfairLock<[Bool]>(initialState: [])
        let outputCount = OSAllocatedUnfairLock<Int>(initialState: 0)

        let bridge = GestureRuntimeBridge(
            onFreezeChanged: { frozen, _ in
                freezeHistory.withLock { $0.append(frozen) }
            },
            onEvaluation: { eval, _ in
                outputCount.withLock { $0 += eval.outputs.count }
            }
        )

        let builtInPad: UInt = 0x1000
        let magicPad: UInt = 0x2000

        // Built-in pad starts right-edge slide
        bridge.handleRawTouches(
            deviceKey: builtInPad,
            [TouchSample(id: 1, x: 0.96, y: 0.40, size: 1.0, phase: .makeTouch, timestamp: 1.0)],
            timestamp: 1.0
        )
        bridge.handleRawTouches(
            deviceKey: builtInPad,
            [TouchSample(id: 1, x: 0.96, y: 0.48, size: 1.0, phase: .touching, timestamp: 1.04)],
            timestamp: 1.04
        )
        #expect(freezeHistory.withLock { $0.last } == true)
        #expect(outputCount.withLock { $0 } == 1)

        // Idle empty frame from external Magic Trackpad must NOT abort built-in pad's active slide!
        bridge.handleRawTouches(deviceKey: magicPad, [], timestamp: 1.05)
        #expect(freezeHistory.withLock { $0.last } == true)

        // Built-in pad continues sliding smoothly
        bridge.handleRawTouches(
            deviceKey: builtInPad,
            [TouchSample(id: 1, x: 0.96, y: 0.55, size: 1.0, phase: .touching, timestamp: 1.08)],
            timestamp: 1.08
        )
        #expect(outputCount.withLock { $0 } == 2)

        // Pausing for excluded app immediately releases global cursor freeze
        bridge.setPausedByExcludedApp(true)
        #expect(freezeHistory.withLock { $0.last } == false)
    }

    @Test("CursorFreezeTapState 看门狗自动解冻、拦截轻点来点按、擦拭锁截止时间与防误解逃生路径")
    func tapStateSafetyInvariants() {
        let state = CursorFreezeTapState(onCleanModeUnlockRequested: {})
        let anchor = CGPoint(x: 420, y: 310)

        // 1) Frozen cursor locks at anchor & suppresses Tap-to-Click down+up even if unfreeze happens between down and up
        state.setCursorFrozen(true, timestamp: 10.0)
        #expect(state.evaluateEvent(type: .mouseMoved, now: 10.02, location: anchor) == .freezeCursorAt(anchor))
        #expect(state.evaluateEvent(type: .mouseMoved, now: 10.05, location: CGPoint(x: 500, y: 400)) == .freezeCursorAt(anchor))
        #expect(state.evaluateEvent(type: .leftMouseDown, now: 10.06) == .suppress)
        state.setCursorFrozen(false, timestamp: 10.07)
        // Paired leftMouseUp must still be swallowed so no orphaned click hits underneath app
        #expect(state.evaluateEvent(type: .leftMouseUp, now: 10.08) == .suppress)
        #expect(state.evaluateEvent(type: .mouseMoved, now: 10.09, location: CGPoint(x: 500, y: 400)) == .passThrough)

        // 2) Watchdog expiry (>160ms without touch update) auto-releases cursor freeze
        state.setCursorFrozen(true, timestamp: 20.0)
        #expect(state.evaluateEvent(type: .mouseMoved, now: 20.25, location: anchor) == .passThrough)

        // 3) Clean Mode suppresses input, ignores autorepeat Esc, unlocks on 3 distinct Esc presses
        state.setCleanModeActive(true, durationSeconds: 60, now: 30.0)
        #expect(state.evaluateEvent(type: .keyDown, now: 30.1, keyCode: 53, isAutorepeat: false) == .suppress)
        #expect(state.evaluateEvent(type: .keyDown, now: 30.2, keyCode: 53, isAutorepeat: true) == .suppress)
        #expect(state.evaluateEvent(type: .keyDown, now: 30.3, keyCode: 53, isAutorepeat: false) == .suppress)
        #expect(state.evaluateEvent(type: .keyDown, now: 30.5, keyCode: 53, isAutorepeat: false) == .unlockCleanModeAndSuppress)

        // 4) Clean Mode Cmd+Opt+Q immediate unlock
        state.setCleanModeActive(true, durationSeconds: 60, now: 40.0)
        #expect(
            state.evaluateEvent(
                type: .keyDown,
                now: 40.2,
                keyCode: 12,
                isAutorepeat: false,
                flags: [.maskCommand, .maskAlternate]
            ) == .unlockCleanModeAndSuppress
        )

        // 5) Clean Mode tap-level deadline auto-unlocks even on tapDisabledByTimeout (e.g. Secure Event Input)
        state.setCleanModeActive(true, durationSeconds: 10, now: 50.0)
        #expect(state.evaluateEvent(type: .mouseMoved, now: 55.0) == .suppress)
        #expect(state.evaluateEvent(type: .tapDisabledByTimeout, now: 61.0) == .unlockCleanModeAndPassThrough)
        #expect(state.evaluateEvent(type: .mouseMoved, now: 61.1) == .passThrough)
    }

    @Test("协调器使用隔离 UserDefaults 进行排除列表增删与默认预设重置，零污染宿主配置")
    @MainActor
    func coordinatorIsolatedPersistenceAndReset() {
        let suiteName = "io.github.dadada98hu.edgepad.apptests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            Issue.record("Failed to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let coord = EdgePadCoordinator(userDefaults: defaults)
        coord.addExcludedBundleID("org.blenderfoundation.blender")
        #expect(coord.configuration.excludedBundleIDs == ["org.blenderfoundation.blender"])

        // Verify persisted into isolated suite, reloadable by a second coordinator instance
        let reloaded = EdgePadCoordinator(userDefaults: defaults)
        #expect(reloaded.configuration.excludedBundleIDs == ["org.blenderfoundation.blender"])

        coord.removeExcludedBundleID("org.blenderfoundation.blender")
        #expect(coord.configuration.excludedBundleIDs.isEmpty)

        coord.configuration.leftEdge.action = .disabled
        coord.resetConfigurationToDefaults()
        #expect(coord.configuration.leftEdge.action == .brightness)
        #expect(coord.configuration.rightEdge.action == .volume)

        #expect(!coord.hasCompletedInitialSetup)
        coord.markInitialSetupCompleted()
        #expect(coord.hasCompletedInitialSetup)
        #expect(EdgePadCoordinator(userDefaults: defaults).hasCompletedInitialSetup)

        #expect(coord.displayName(forExcludedBundleID: "com.apple.dt.Xcode") == "Xcode")
        #expect(coord.displayName(forExcludedBundleID: "org.blenderfoundation.blender") == "Blender")
    }

    @Test("MultitouchCallbackRouter 连续 10,000 帧派发保持恒定调用栈深度（零重抽象 thunk 堆叠）")
    func routerMaintainsConstantStackDepthOverTenThousandFrames() {
        final class StackDepthProbe: MultitouchFrameReceiver {
            struct Metrics {
                var count = 0
                var firstDepth = 0
                var hundredthDepth = 0
                var lastDepth = 0
            }

            let lock = OSAllocatedUnfairLock(initialState: Metrics())

            func receiveRawTouches(deviceKey: UInt, samples: [TouchSample], timestamp: Double) {
                let currentCount = lock.withLock { m -> Int in
                    m.count += 1
                    return m.count
                }
                if currentCount == 1 || currentCount == 100 || currentCount == 10_000 {
                    let depth = Thread.callStackSymbols.count
                    lock.withLock { m in
                        if currentCount == 1 { m.firstDepth = depth }
                        if currentCount == 100 { m.hundredthDepth = depth }
                        if currentCount == 10_000 { m.lastDepth = depth }
                    }
                }
            }
        }

        let router = MultitouchCallbackRouter()
        let probe = StackDepthProbe()
        router.setReceiver(probe)

        let sample = [TouchSample(id: 1, x: 0.96, y: 0.50, size: 1.0, phase: .touching, timestamp: 1.0)]
        for idx in 1...10_000 {
            router.dispatch(deviceKey: 0x1000, touches: sample, timestamp: Double(idx) * 0.008)
        }

        let metrics = probe.lock.withLock { $0 }
        #expect(metrics.count == 10_000)
        #expect(metrics.firstDepth > 0)
        #expect(metrics.firstDepth == metrics.hundredthDepth)
        #expect(metrics.firstDepth == metrics.lastDepth)
    }

    @Test("RawMTTouchDecoder 自动丢弃 NaN / Inf 畸形传感器帧防止下游数值陷阱")
    func rawMTTouchDecoderRejectsNonFiniteSensorSamples() {
        var buffer = [UInt8](repeating: 0, count: 96 * 2)
        buffer.withUnsafeMutableBytes { rawBuf in
            // Touch 0: NaN x coordinate -> must be rejected
            rawBuf.storeBytes(of: Int32(1), toByteOffset: 16, as: Int32.self)
            rawBuf.storeBytes(of: Int32(4), toByteOffset: 20, as: Int32.self)
            rawBuf.storeBytes(of: Float.nan, toByteOffset: 32, as: Float.self)
            rawBuf.storeBytes(of: Float(0.5), toByteOffset: 36, as: Float.self)
            rawBuf.storeBytes(of: Float(1.0), toByteOffset: 48, as: Float.self)

            // Touch 1: valid finite sample -> must survive
            rawBuf.storeBytes(of: Int32(2), toByteOffset: 96 + 16, as: Int32.self)
            rawBuf.storeBytes(of: Int32(4), toByteOffset: 96 + 20, as: Int32.self)
            rawBuf.storeBytes(of: Float(0.95), toByteOffset: 96 + 32, as: Float.self)
            rawBuf.storeBytes(of: Float(0.50), toByteOffset: 96 + 36, as: Float.self)
            rawBuf.storeBytes(of: Float(1.0), toByteOffset: 96 + 48, as: Float.self)
        }

        let decoded: [TouchSample] = buffer.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return [] }
            return RawMTTouchDecoder.decode(from: base, count: 2, timestamp: 1.0)
        }
        #expect(decoded.count == 1)
        #expect(decoded[0].id == 2)
    }
}
