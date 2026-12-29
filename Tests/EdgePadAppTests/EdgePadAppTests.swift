import CoreGraphics
import EdgePadCore
import Foundation
import os
import Testing
@testable import EdgePad

@Suite("EdgePad App ABI, Multi-Device Isolation, EventTap Safety & Concurrency Tests")
struct EdgePadAppTests {
    @Test("RawMTTouchDecoder reads literal 64-bit C-ABI offsets and rejects malformed counts/timestamps")
    func rawMTTouchDecoderReadsLiteralCABILayout() throws {
        // Literal 64-bit Apple MultitouchSupport MTTouch offsets (stride=96):
        // id=+16, state=+20 (2=hover, 3=makeTouch, 4=touching, 5=breakTouch), posX=+32, posY=+36, size=+48
        var buffer = [UInt8](repeating: 0, count: 96 * 3)
        buffer.withUnsafeMutableBytes { rawBuf in
            rawBuf.storeBytes(of: Int32(5), toByteOffset: 16, as: Int32.self)
            rawBuf.storeBytes(of: Int32(2), toByteOffset: 20, as: Int32.self)
            rawBuf.storeBytes(of: Float(0.95), toByteOffset: 32, as: Float.self)
            rawBuf.storeBytes(of: Float(0.42), toByteOffset: 36, as: Float.self)
            rawBuf.storeBytes(of: Float(1.10), toByteOffset: 48, as: Float.self)

            rawBuf.storeBytes(of: Int32(7), toByteOffset: 96 + 16, as: Int32.self)
            rawBuf.storeBytes(of: Int32(3), toByteOffset: 96 + 20, as: Int32.self)
            rawBuf.storeBytes(of: Float(0.05), toByteOffset: 96 + 32, as: Float.self)
            rawBuf.storeBytes(of: Float(0.88), toByteOffset: 96 + 36, as: Float.self)
            rawBuf.storeBytes(of: Float(0.90), toByteOffset: 96 + 48, as: Float.self)

            rawBuf.storeBytes(of: Int32(9), toByteOffset: 192 + 16, as: Int32.self)
            rawBuf.storeBytes(of: Int32(5), toByteOffset: 192 + 20, as: Int32.self)
            rawBuf.storeBytes(of: Float(0.96), toByteOffset: 192 + 32, as: Float.self)
            rawBuf.storeBytes(of: Float(0.50), toByteOffset: 192 + 36, as: Float.self)
            rawBuf.storeBytes(of: Float(0.60), toByteOffset: 192 + 48, as: Float.self)
        }

        let decoded: [TouchSample] = try buffer.withUnsafeBytes { rawBuf in
            let base = try #require(rawBuf.baseAddress)
            #expect(RawMTTouchDecoder.decode(from: base, count: -1, timestamp: 12.5).isEmpty)
            #expect(RawMTTouchDecoder.decode(from: base, count: 3, timestamp: .nan).isEmpty)
            return RawMTTouchDecoder.decode(from: base, count: 3, timestamp: 12.5)
        }
        #expect(decoded.count == 3)
        #expect(decoded[0].id == 5 && decoded[0].phase == .hoverInRange && !decoded[0].isContactActive)
        #expect(decoded[1].id == 7 && decoded[1].phase == .makeTouch && decoded[1].isContactActive)
        #expect(abs(decoded[1].x - 0.05) < 0.0001 && abs(decoded[1].y - 0.88) < 0.0001)
        #expect(decoded[2].id == 9 && decoded[2].phase == .breakTouch && !decoded[2].isContactActive)
    }

    @Test("GestureRuntimeBridge isolates multiple trackpads, expires disconnected pads with edgeSlideEnded, and emits zero visualizer wakeups when hidden")
    func runtimeBridgeIsolatesMultipleTrackpadsAndExpiresStaleFreeze() {
        let freezeHistory = OSAllocatedUnfairLock<[Bool]>(initialState: [])
        let recordedOutputs = OSAllocatedUnfairLock<[GestureOutput]>(initialState: [])
        let visualCount = OSAllocatedUnfairLock<Int>(initialState: 0)

        let bridge = GestureRuntimeBridge(
            onFreezeChanged: { frozen, _ in
                freezeHistory.withLock { $0.append(frozen) }
            },
            onOutputs: { outputs in
                recordedOutputs.withLock { $0.append(contentsOf: outputs) }
            },
            onVisualizerFrame: { _ in
                visualCount.withLock { $0 += 1 }
            }
        )

        let builtInPad: UInt = 0x1000
        let magicPad: UInt = 0x2000

        // Visualizer hidden: normal center movement must emit ZERO visualizer wakeups and ZERO freeze callbacks
        bridge.setVisualizerVisible(false)
        bridge.handleRawTouches(
            deviceKey: builtInPad,
            [TouchSample(id: 99, x: 0.50, y: 0.50, size: 1.0, phase: .makeTouch, timestamp: 0.1)],
            timestamp: 0.1,
            now: 0.1
        )
        bridge.handleRawTouches(deviceKey: builtInPad, [], timestamp: 0.2, now: 0.2)
        #expect(visualCount.withLock { $0 } == 0)
        #expect(freezeHistory.withLock { $0.isEmpty })

        // Built-in pad starts right-edge slide at now = 1.00
        bridge.handleRawTouches(
            deviceKey: builtInPad,
            [TouchSample(id: 1, x: 0.96, y: 0.40, size: 1.0, phase: .makeTouch, timestamp: 1.0)],
            timestamp: 1.0,
            now: 1.0
        )
        bridge.handleRawTouches(
            deviceKey: builtInPad,
            [TouchSample(id: 1, x: 0.96, y: 0.48, size: 1.0, phase: .touching, timestamp: 1.04)],
            timestamp: 1.04,
            now: 1.04
        )
        #expect(freezeHistory.withLock { $0.last } == true)
        #expect(recordedOutputs.withLock { $0.count } == 1)

        // Idle empty frame from external Magic Trackpad 10ms later must NOT abort built-in pad's active slide
        bridge.handleRawTouches(deviceKey: magicPad, [], timestamp: 1.05, now: 1.05)
        #expect(freezeHistory.withLock { $0.last } == true)

        // Simulate built-in pad abruptly disappearing (e.g., Bluetooth disconnect) for > 0.25s
        // while external pad continues emitting idle frames -> stale freeze MUST auto-expire AND emit edgeSlideEnded!
        bridge.handleRawTouches(deviceKey: magicPad, [], timestamp: 1.40, now: 1.40)
        #expect(freezeHistory.withLock { $0.last } == false)
        #expect(recordedOutputs.withLock { $0.last } == .edgeSlideEnded(side: .right, action: .volume))

        // Start a new left-edge slide, then pause for an excluded app mid-slide -> must emit edgeSlideEnded & unfreeze
        bridge.handleRawTouches(
            deviceKey: builtInPad,
            [TouchSample(id: 2, x: 0.04, y: 0.40, size: 1.0, phase: .makeTouch, timestamp: 2.0)],
            timestamp: 2.0,
            now: 2.0
        )
        bridge.handleRawTouches(
            deviceKey: builtInPad,
            [TouchSample(id: 2, x: 0.04, y: 0.50, size: 1.0, phase: .touching, timestamp: 2.04)],
            timestamp: 2.04,
            now: 2.04
        )
        bridge.setPausedByExcludedApp(true)
        #expect(freezeHistory.withLock { $0.last } == false)
        #expect(recordedOutputs.withLock { $0.last } == .edgeSlideEnded(side: .left, action: .brightness))
    }

    @Test("CursorFreezeTapState watchdog, synthetic pass-through, AZERTY Cmd+Opt+Q, Esc sliding-window progress & deadline unlock")
    func tapStateSafetyInvariants() {
        let escExpiriesHistory = OSAllocatedUnfairLock<[[CFTimeInterval]]>(initialState: [])
        let state = CursorFreezeTapState(
            onCleanModeUnlockRequested: {},
            onCleanModeEscProgress: { expiries in
                escExpiriesHistory.withLock { $0.append(expiries) }
            }
        )
        let anchor = CGPoint(x: 420, y: 310)

        // 1) Frozen cursor locks at anchor & suppresses Tap-to-Click down+up even if unfreeze happens between down and up
        state.setCursorFrozen(true, timestamp: 10.0)
        #expect(state.evaluateEvent(type: .mouseMoved, now: 10.02, location: anchor) == .freezeCursorAt(anchor))
        #expect(state.evaluateEvent(type: .mouseMoved, now: 10.05, location: CGPoint(x: 500, y: 400)) == .freezeCursorAt(anchor))
        #expect(state.evaluateEvent(type: .leftMouseDown, now: 10.06) == .suppress)
        state.setCursorFrozen(false, timestamp: 10.07)
        #expect(state.evaluateEvent(type: .leftMouseUp, now: 10.08) == .suppress)
        #expect(state.evaluateEvent(type: .mouseMoved, now: 10.09, location: CGPoint(x: 500, y: 400)) == .passThrough)

        // 2) EdgePad's own synthetic events always pass through
        state.setCursorFrozen(true, timestamp: 15.0)
        #expect(
            state.evaluateEvent(
                type: .otherMouseDown,
                now: 15.01,
                sourceUserData: MediaKeyDispatcher.syntheticEventMagic
            ) == .passThrough
        )

        // 3) Watchdog expiry (>160ms without touch update) auto-releases cursor freeze
        state.setCursorFrozen(true, timestamp: 20.0)
        #expect(state.evaluateEvent(type: .mouseMoved, now: 20.25, location: anchor) == .passThrough)

        // 4) Clean Mode suppresses input, ignores autorepeat Esc, expires slow Esc presses, unlocks on 3 distinct Esc presses
        state.setCleanModeActive(true, durationSeconds: 60, now: 30.0)
        #expect(state.evaluateEvent(type: .keyDown, now: 30.1, keyCode: 53, isAutorepeat: false) == .suppress)
        // Wait > 2.0s so first Esc expires
        #expect(state.evaluateEvent(type: .keyDown, now: 33.0, keyCode: 53, isAutorepeat: false) == .suppress)
        #expect(state.evaluateEvent(type: .keyDown, now: 33.2, keyCode: 53, isAutorepeat: true) == .suppress)
        #expect(state.evaluateEvent(type: .keyDown, now: 33.4, keyCode: 53, isAutorepeat: false) == .suppress)
        #expect(state.evaluateEvent(type: .keyDown, now: 33.8, keyCode: 53, isAutorepeat: false) == .unlockCleanModeAndSuppress)
        let recordedExpiries = escExpiriesHistory.withLock { $0 }
        #expect(recordedExpiries.map(\.count) == [1, 1, 2])
        #expect(abs(recordedExpiries[2][0] - 1.6) < 0.01 && abs(recordedExpiries[2][1] - 2.0) < 0.01)

        // Slow 1.2s-spaced Esc presses: press 1 expires at 37.0 so press 3 at 37.4 reports [0.8, 2.0] (never stale 2/3 forever)
        escExpiriesHistory.withLock { $0.removeAll() }
        state.setCleanModeActive(true, durationSeconds: 60, now: 35.0)
        #expect(state.evaluateEvent(type: .keyDown, now: 35.0, keyCode: 53, isAutorepeat: false) == .suppress)
        #expect(state.evaluateEvent(type: .keyDown, now: 36.2, keyCode: 53, isAutorepeat: false) == .suppress)
        #expect(state.evaluateEvent(type: .keyDown, now: 37.4, keyCode: 53, isAutorepeat: false) == .suppress)
        let slowExpiries = escExpiriesHistory.withLock { $0 }
        #expect(slowExpiries.count == 3)
        #expect(abs(slowExpiries[2][0] - 0.8) < 0.01 && abs(slowExpiries[2][1] - 2.0) < 0.01)

        // 5) Clean Mode Cmd+Opt+Q unlocks on ANSI QWERTY (keyCode 12) AND international layouts (e.g. French AZERTY keyCode 0, char "q")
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
        state.setCleanModeActive(true, durationSeconds: 60, now: 45.0)
        #expect(
            state.evaluateEvent(
                type: .keyDown,
                now: 45.2,
                keyCode: 0,
                unicodeKeyChar: "q",
                isAutorepeat: false,
                flags: [.maskCommand, .maskAlternate]
            ) == .unlockCleanModeAndSuppress
        )

        // 6) Clean Mode tap-level deadline auto-unlocks even on tapDisabledByTimeout
        state.setCleanModeActive(true, durationSeconds: 10, now: 50.0)
        #expect(state.evaluateEvent(type: .mouseMoved, now: 55.0) == .suppress)
        #expect(state.evaluateEvent(type: .tapDisabledByTimeout, now: 61.0) == .unlockCleanModeAndPassThrough)
        #expect(state.evaluateEvent(type: .mouseMoved, now: 61.1) == .passThrough)

        // 7) An orphaned suppressed leftMouseDown (e.g. lost leftMouseUp or swallowed during Clean Mode)
        // must NEVER swallow the subsequent real click's leftMouseUp.
        state.setCursorFrozen(true, timestamp: 70.0)
        #expect(state.evaluateEvent(type: .leftMouseDown, now: 70.02) == .suppress)
        state.setCursorFrozen(false, timestamp: 70.04)
        // Suppose the orphaned leftMouseUp never arrived, and user clicks normally later:
        #expect(state.evaluateEvent(type: .leftMouseDown, now: 71.00) == .passThrough)
        #expect(state.evaluateEvent(type: .leftMouseUp, now: 71.05) == .passThrough)

        // Same invariant across Clean Mode transition:
        state.setCursorFrozen(true, timestamp: 75.0)
        #expect(state.evaluateEvent(type: .leftMouseDown, now: 75.02) == .suppress)
        state.setCleanModeActive(true, durationSeconds: 10, now: 75.03)
        #expect(state.evaluateEvent(type: .leftMouseUp, now: 75.04) == .suppress)
        state.setCleanModeActive(false, now: 76.0)
        state.setCursorFrozen(false, timestamp: 76.0)
        #expect(state.evaluateEvent(type: .leftMouseDown, now: 76.10) == .passThrough)
        #expect(state.evaluateEvent(type: .leftMouseUp, now: 76.15) == .passThrough)
    }

    @Test("Coordinator isolated persistence, undo manager reset, and exclusion lookup")
    @MainActor
    func coordinatorIsolatedPersistenceAndReset() throws {
        let suiteName = "io.github.dadada98hu.edgepad.apptests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        let coord = EdgePadCoordinator(userDefaults: defaults)
        undoManager.beginUndoGrouping()
        coord.addExcludedBundleID("org.blenderfoundation.blender", undoManager: undoManager)
        undoManager.endUndoGrouping()
        #expect(coord.configuration.excludedBundleIDs == ["org.blenderfoundation.blender"])

        let reloaded = EdgePadCoordinator(userDefaults: defaults)
        #expect(reloaded.configuration.excludedBundleIDs == ["org.blenderfoundation.blender"])

        coord.configuration.leftEdge.action = .disabled
        undoManager.beginUndoGrouping()
        coord.resetConfigurationToDefaults(undoManager: undoManager)
        undoManager.endUndoGrouping()
        #expect(coord.configuration.leftEdge.action == .brightness)
        #expect(coord.configuration.excludedBundleIDs.isEmpty)

        // Undo restores pre-reset configuration including excluded apps; Redo re-applies reset
        undoManager.undo()
        #expect(coord.configuration.leftEdge.action == .disabled)
        #expect(coord.configuration.excludedBundleIDs == ["org.blenderfoundation.blender"])
        undoManager.redo()
        #expect(coord.configuration.leftEdge.action == .brightness)
        #expect(coord.configuration.excludedBundleIDs.isEmpty)
        undoManager.undo()
        #expect(coord.configuration.excludedBundleIDs == ["org.blenderfoundation.blender"])

        // Targeted exclusion Undo must NOT clobber unrelated gesture tuning
        undoManager.undo()
        #expect(coord.configuration.excludedBundleIDs.isEmpty)
        #expect(coord.configuration.leftEdge.action == .disabled)
        undoManager.redo()
        #expect(coord.configuration.excludedBundleIDs == ["org.blenderfoundation.blender"])
        #expect(coord.configuration.leftEdge.action == .disabled)

        // Repeated add/remove (including whitespace-padded remove) + multi-round Undo/Redo consistency
        undoManager.beginUndoGrouping()
        coord.removeExcludedBundleID("  org.blenderfoundation.blender  ", undoManager: undoManager)
        undoManager.endUndoGrouping()
        #expect(coord.configuration.excludedBundleIDs.isEmpty)
        undoManager.undo()
        #expect(coord.configuration.excludedBundleIDs == ["org.blenderfoundation.blender"])
        undoManager.redo()
        #expect(coord.configuration.excludedBundleIDs.isEmpty)

        // Cold-start Keep Awake state binding works before coordinator.start() is ever called
        coord.toggleKeepAwake()
        #expect(coord.isKeepAwakeActive)
        coord.toggleKeepAwake()
        #expect(!coord.isKeepAwakeActive)

        #expect(!coord.hasCompletedInitialSetup)
        coord.markInitialSetupCompleted()
        #expect(coord.hasCompletedInitialSetup)
        #expect(EdgePadCoordinator(userDefaults: defaults).hasCompletedInitialSetup)

        #expect(coord.displayName(forExcludedBundleID: "com.apple.dt.Xcode") == "Xcode")
        #expect(coord.displayName(forExcludedBundleID: "org.blenderfoundation.blender") == "Blender")
    }

    @Test("MultitouchCallbackRouter maintains constant stack depth over 10,000 frames")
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

    @Test("RawMTTouchDecoder discards NaN/Inf sensor samples")
    func rawMTTouchDecoderRejectsNonFiniteSensorSamples() throws {
        var buffer = [UInt8](repeating: 0, count: 96 * 2)
        buffer.withUnsafeMutableBytes { rawBuf in
            rawBuf.storeBytes(of: Int32(1), toByteOffset: 16, as: Int32.self)
            rawBuf.storeBytes(of: Int32(4), toByteOffset: 20, as: Int32.self)
            rawBuf.storeBytes(of: Float.nan, toByteOffset: 32, as: Float.self)
            rawBuf.storeBytes(of: Float(0.5), toByteOffset: 36, as: Float.self)
            rawBuf.storeBytes(of: Float(1.0), toByteOffset: 48, as: Float.self)

            rawBuf.storeBytes(of: Int32(2), toByteOffset: 96 + 16, as: Int32.self)
            rawBuf.storeBytes(of: Int32(4), toByteOffset: 96 + 20, as: Int32.self)
            rawBuf.storeBytes(of: Float(0.95), toByteOffset: 96 + 32, as: Float.self)
            rawBuf.storeBytes(of: Float(0.50), toByteOffset: 96 + 36, as: Float.self)
            rawBuf.storeBytes(of: Float(1.0), toByteOffset: 96 + 48, as: Float.self)
        }

        let decoded: [TouchSample] = try buffer.withUnsafeBytes { rawBuf in
            let base = try #require(rawBuf.baseAddress)
            return RawMTTouchDecoder.decode(from: base, count: 2, timestamp: 1.0)
        }
        #expect(decoded.count == 1)
        #expect(decoded[0].id == 2)
    }

    @Test("SystemAudioController.resolveToggleMute protects nil volume and unmutes 0% USB DACs without hardware Mute")
    @MainActor
    func audioToggleMuteResolutionEdgeCases() {
        // 1) Transient nil readVolume during unmute MUST NOT overwrite user's real volume with 1/16
        var wroteFloor = false
        let nilVolRes = SystemAudioController.resolveToggleMute(
            currentVolume: nil,
            nextMuted: false,
            hasVolumeTarget: true,
            hardwareMuteChanged: true,
            writeFloorVolume: {
                wroteFloor = true
                return 1.0 / 16.0
            },
            queryFallbackMuted: { _ in false }
        )
        #expect(!wroteFloor)
        #expect(!nilVolRes.shouldPostHIDMuteKey)
        #expect(!nilVolRes.effectiveMuted)

        // 2) USB DAC without hardware Mute at 0% lifts to 1/16 directly via CoreAudio without HID fallback
        wroteFloor = false
        let usbDacRes = SystemAudioController.resolveToggleMute(
            currentVolume: 0.0,
            nextMuted: false,
            hasVolumeTarget: true,
            hardwareMuteChanged: false,
            writeFloorVolume: {
                wroteFloor = true
                return 1.0 / 16.0
            },
            queryFallbackMuted: { ($0 ?? 1.0) <= 0.001 }
        )
        #expect(wroteFloor)
        #expect(!usbDacRes.shouldPostHIDMuteKey)
        #expect(!usbDacRes.effectiveMuted)
        #expect(abs(usbDacRes.resolvedVolume - (1.0 / 16.0)) < 0.0001)

        // 3) If CoreAudio write fails at 0% on a device without hardware Mute, report still-muted honestly
        let failedWriteRes = SystemAudioController.resolveToggleMute(
            currentVolume: 0.0,
            nextMuted: false,
            hasVolumeTarget: true,
            hardwareMuteChanged: false,
            writeFloorVolume: { nil },
            queryFallbackMuted: { ($0 ?? 1.0) <= 0.001 }
        )
        #expect(failedWriteRes.shouldPostHIDMuteKey)
        #expect(failedWriteRes.effectiveMuted)
        #expect(failedWriteRes.resolvedVolume == 0.0)
    }

    @Test("Concurrent HID scroll frames & pause transitions preserve strict slide-end ordering and zero stale cursor freeze")
    func concurrentBridgeAndTapStressTest() async {
        struct OrderingMetrics {
            var isBridgePausedForAssertion = false
            var openSlide = false
            var deltaWhilePaused = 0
            var duplicateEndWithoutSlide = 0
            var frozenWhilePaused = 0
            var totalDeltas = 0
            var totalEnds = 0
            var lastFreezeTimestamp: CFTimeInterval = 0
        }

        let metrics = OSAllocatedUnfairLock(initialState: OrderingMetrics())
        let tapState = CursorFreezeTapState(onCleanModeUnlockRequested: {})
        let bridge = GestureRuntimeBridge(
            onFreezeChanged: { frozen, ts in
                tapState.setCursorFrozen(frozen, timestamp: ts)
                metrics.withLock { $0.lastFreezeTimestamp = ts }
            },
            onOutputs: { outputs in
                metrics.withLock { m in
                    for output in outputs {
                        switch output {
                        case .edgeSlideDelta:
                            m.totalDeltas += 1
                            if m.isBridgePausedForAssertion {
                                m.deltaWhilePaused += 1
                            }
                            m.openSlide = true
                        case .edgeSlideEnded:
                            m.totalEnds += 1
                            if !m.openSlide {
                                m.duplicateEndWithoutSlide += 1
                            }
                            m.openSlide = false
                        default:
                            break
                        }
                    }
                }
            }
        )

        var scrollConfig = EdgePadConfiguration.default
        scrollConfig.rightEdge.action = .scroll
        bridge.updateConfiguration(scrollConfig)

        let anchor = CGPoint(x: 100, y: 200)
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for i in 0..<600 {
                    let t = Double(i) * 0.008
                    let step = i % 40
                    if step == 39 {
                        bridge.handleRawTouches(deviceKey: 0x1000, [], timestamp: t, now: t)
                    } else {
                        let phase: TouchPhase = (step == 0) ? .makeTouch : .touching
                        let y = 0.25 + Double(step) * 0.015
                        bridge.handleRawTouches(
                            deviceKey: 0x1000,
                            [TouchSample(id: Int32(1 + i / 40), x: 0.96, y: y, size: 1.0, phase: phase, timestamp: t)],
                            timestamp: t,
                            now: t
                        )
                    }
                }
            }
            group.addTask {
                for _ in 0..<60 {
                    bridge.setPausedByExcludedApp(true)
                    let probeNow = metrics.withLock { m -> CFTimeInterval in
                        m.isBridgePausedForAssertion = true
                        return m.lastFreezeTimestamp
                    }
                    if tapState.evaluateEvent(type: .mouseMoved, now: probeNow, location: anchor) != .passThrough {
                        metrics.withLock { $0.frozenWhilePaused += 1 }
                    }
                    await Task.yield()
                    let probeNowAfterYield = metrics.withLock { $0.lastFreezeTimestamp }
                    if tapState.evaluateEvent(type: .mouseMoved, now: probeNowAfterYield, location: anchor) != .passThrough {
                        metrics.withLock { $0.frozenWhilePaused += 1 }
                    }
                    metrics.withLock { $0.isBridgePausedForAssertion = false }
                    bridge.setPausedByExcludedApp(false)
                }
            }
        }

        // Final pause must close any in-flight slide and guarantee unfrozen pointer state
        bridge.setPausedByExcludedApp(true)
        let finalMetrics = metrics.withLock { $0 }
        #expect(bridge.totalFramesProcessed == 600)
        #expect(finalMetrics.totalDeltas > 0)
        #expect(finalMetrics.totalEnds > 0)
        #expect(!finalMetrics.openSlide)
        #expect(finalMetrics.deltaWhilePaused == 0)
        #expect(finalMetrics.duplicateEndWithoutSlide == 0)
        #expect(finalMetrics.frozenWhilePaused == 0)
        #expect(tapState.evaluateEvent(type: .mouseMoved, now: finalMetrics.lastFreezeTimestamp, location: anchor) == .passThrough)
    }

    @Test("HapticStepTracker distinguishes engage catch, mechanical notches, end-stop bounds, and suppresses duplicate buckets")
    func hapticStepTrackerDetentsAndBounds() {
        var tracker = HapticStepTracker()

        // Non-finite readings never emit or corrupt bucket state
        #expect(tracker.evaluate(normalizedValue: .nan) == nil)
        #expect(tracker.lastBucket == nil)

        // First active slide frame near 50% (bucket 8) -> subtle .engage catch
        #expect(tracker.evaluate(normalizedValue: 0.50) == .engage)
        #expect(tracker.lastBucket == 8)

        // Small jitter inside same bucket -> silent
        #expect(tracker.evaluate(normalizedValue: 0.51) == nil)

        // Crossing into next interior bucket -> crisp .notch
        #expect(tracker.evaluate(normalizedValue: 0.5625) == .notch)
        #expect(tracker.lastBucket == 9)

        // Crossing all the way to 100% bound -> .firm end-stop, then silent while pinned
        #expect(tracker.evaluate(normalizedValue: 1.0) == .firm)
        #expect(tracker.evaluate(normalizedValue: 1.0) == nil)

        // Crossing all the way to 0% bound -> .firm end-stop, then silent while pinned
        #expect(tracker.evaluate(normalizedValue: 0.0) == .firm)
        #expect(tracker.evaluate(normalizedValue: 0.0) == nil)

        // After reset, starting a downward slide near 100% emits subtle .engage (not a false wall-stop .firm)
        tracker.reset()
        #expect(tracker.evaluate(normalizedValue: 0.99) == .engage)
        #expect(tracker.evaluate(normalizedValue: 0.93) == .notch)
    }

    @Test("HapticThrottleGate prevents rapid tick buzzing while never dropping boundary firm detents")
    @MainActor
    func hapticThrottleGateAndStrengthSanitization() {
        var gate = HapticThrottleGate()

        #expect(gate.shouldEmit(.engage, now: 1.000) == true)
        // 5ms later (< 14ms) -> throttled so rapid slides never blur into a buzz
        #expect(gate.shouldEmit(.notch, now: 1.005) == false)
        // 15ms later (>= 14ms) -> allowed
        #expect(gate.shouldEmit(.notch, now: 1.015) == true)
        // 2ms later hitting 100% end-stop (.firm) -> MUST pass immediately!
        #expect(gate.shouldEmit(.firm, now: 1.017) == true)
        // Duplicate same-frame firm 2ms later (< 6ms) -> guarded
        #expect(gate.shouldEmit(.firm, now: 1.019) == false)
        // Distinct firm 8ms later -> allowed
        #expect(gate.shouldEmit(.firm, now: 1.025) == true)

        gate.reset()
        #expect(gate.shouldEmit(.notch, now: 1.026) == true)

        #expect(TrackpadHapticEngine.clampedStrength(0.05) == Float(EdgePadConfiguration.hapticStrengthRange.lowerBound))
        #expect(TrackpadHapticEngine.clampedStrength(1.50) == Float(EdgePadConfiguration.hapticStrengthRange.upperBound))
        #expect(TrackpadHapticEngine.clampedStrength(.nan) == Float(EdgePadConfiguration.defaultHapticStrength))
    }

    @Test("GestureRuntimeBridge tracks the active trackpad deviceKey for multi-pad haptic targeting")
    func runtimeBridgeTracksLastOutputDeviceKey() {
        let bridge = GestureRuntimeBridge(onFreezeChanged: { _, _ in }, onOutputs: { _ in })
        let builtInPad: UInt = 0x1111
        let externalMagicPad: UInt = 0x2222

        #expect(bridge.lastOutputDeviceKey == nil)

        // Slide on external Magic Trackpad
        bridge.handleRawTouches(
            deviceKey: externalMagicPad,
            [TouchSample(id: 1, x: 0.96, y: 0.40, size: 1.0, phase: .makeTouch, timestamp: 1.00)],
            timestamp: 1.00,
            now: 1.00
        )
        bridge.handleRawTouches(
            deviceKey: externalMagicPad,
            [TouchSample(id: 1, x: 0.96, y: 0.48, size: 1.0, phase: .touching, timestamp: 1.04)],
            timestamp: 1.04,
            now: 1.04
        )
        #expect(bridge.lastOutputDeviceKey == externalMagicPad)

        // Idle frames from built-in pad do NOT steal the active haptic target
        bridge.handleRawTouches(deviceKey: builtInPad, [], timestamp: 1.05, now: 1.05)
        #expect(bridge.lastOutputDeviceKey == externalMagicPad)

        // Slide on built-in pad switches active haptic target to built-in pad
        bridge.handleRawTouches(
            deviceKey: builtInPad,
            [TouchSample(id: 2, x: 0.04, y: 0.40, size: 1.0, phase: .makeTouch, timestamp: 2.00)],
            timestamp: 2.00,
            now: 2.00
        )
        bridge.handleRawTouches(
            deviceKey: builtInPad,
            [TouchSample(id: 2, x: 0.04, y: 0.48, size: 1.0, phase: .touching, timestamp: 2.04)],
            timestamp: 2.04,
            now: 2.04
        )
        #expect(bridge.lastOutputDeviceKey == builtInPad)

        bridge.resetEngine()
        #expect(bridge.lastOutputDeviceKey == nil)
    }
}
