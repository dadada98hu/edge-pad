import AppKit
import QuartzCore
import SwiftUI

@MainActor
enum EdgePadAccessibilityAnnouncer {
    private static var lastMeterAnnouncementTime: CFTimeInterval = 0

    static func announce(_ message: String, priority: NSAccessibilityPriorityLevel = .high) {
        guard !message.isEmpty else { return }
        let userInfo: [NSAccessibility.NotificationUserInfoKey: Any] = [
            .announcement: message,
            .priority: priority.rawValue
        ]
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: userInfo)
    }

    static func announceThrottledMeter(_ message: String, minInterval: CFTimeInterval = 0.45) {
        let now = CACurrentMediaTime()
        guard (now - lastMeterAnnouncementTime) >= minInterval else { return }
        lastMeterAnnouncementTime = now
        announce(message, priority: .medium)
    }
}

@MainActor
@Observable
private final class HUDContainerModel {
    var payload: HUDPayload = HUDPayload(
        symbolName: "speaker.wave.2.fill",
        title: String(localized: "System Volume"),
        style: .meter(value: 0.5, isMuted: false)
    )
}

private struct FloatingHUDHostView: View {
    let model: HUDContainerModel

    var body: some View {
        PillHUDView(payload: model.payload)
    }
}

@MainActor
final class FloatingHUDPanelController {
    private let model = HUDContainerModel()
    private var panel: NSPanel?
    private var hostingView: NSHostingView<FloatingHUDHostView>?
    private var dismissTask: Task<Void, Never>?
    private var showGeneration: UInt64 = 0
    private var isFadingOut = false

    func show(_ payload: HUDPayload, autoHideAfter delay: Double, announce: Bool = true) {
        showGeneration &+= 1
        if model.payload != payload {
            model.payload = payload
        }
        let panel = ensurePanel()
        positionPanel(panel)

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !panel.isVisible {
            isFadingOut = false
            if reduceMotion {
                panel.alphaValue = 1
                panel.orderFrontRegardless()
            } else {
                panel.alphaValue = 0
                panel.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.14
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().alphaValue = 1
                }
            }
        } else if isFadingOut || panel.alphaValue < 0.99 {
            isFadingOut = false
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0
                panel.animator().alphaValue = 1
            }
            panel.orderFrontRegardless()
        }

        if announce {
            switch payload.style {
            case .badge:
                EdgePadAccessibilityAnnouncer.announce(payload.accessibilitySummary, priority: .high)
            case .meter:
                EdgePadAccessibilityAnnouncer.announceThrottledMeter(payload.accessibilitySummary)
            }
        }

        dismissTask?.cancel()
        let clampedDelay = delay.isFinite ? min(max(delay, 0.5), 4.0) : 1.25
        dismissTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(clampedDelay))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        dismissTask?.cancel()
        dismissTask = nil
        guard let panel, panel.isVisible else { return }
        let capturedGeneration = showGeneration
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            isFadingOut = false
            panel.alphaValue = 0
            panel.orderOut(nil)
            return
        }
        isFadingOut = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self, weak panel] in
            Task { @MainActor in
                guard let self, self.showGeneration == capturedGeneration else { return }
                self.isFadingOut = false
                panel?.orderOut(nil)
            }
        }
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }

        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 316, height: 64),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .statusBar
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        newPanel.ignoresMouseEvents = true
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.isMovable = false
        newPanel.hidesOnDeactivate = false

        let host = NSHostingView(rootView: FloatingHUDHostView(model: model))
        newPanel.contentView = host
        hostingView = host
        panel = newPanel
        return newPanel
    }

    private func positionPanel(_ panel: NSPanel) {
        let mousePoint = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mousePoint, $0.frame, false) })
            ?? NSScreen.screens.first
        guard let screen = targetScreen else { return }

        var targetSize = NSSize(width: 316, height: 64)
        if let host = hostingView {
            host.layoutSubtreeIfNeeded()
            let fit = host.fittingSize
            if fit.width.isFinite && fit.height.isFinite && fit.width > 0 && fit.height > 0 {
                targetSize = NSSize(
                    width: min(max(ceil(fit.width), 252), 380),
                    height: min(max(ceil(fit.height), 56), 96)
                )
            }
        }

        let visible = screen.visibleFrame
        // Respect camera housing / notch safe area in fullscreen or auto-hidden menu bar spaces.
        let topSafeY = min(visible.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
        let rawOriginX = visible.midX - (targetSize.width / 2.0)
        let clampedOriginX = min(
            max(rawOriginX, visible.minX + 12.0),
            max(visible.minX + 12.0, visible.maxX - targetSize.width - 12.0)
        )
        let originY = max(visible.minY + 14.0, topSafeY - targetSize.height - 14.0)
        let targetFrame = NSRect(origin: NSPoint(x: clampedOriginX, y: originY), size: targetSize).integral
        if panel.frame != targetFrame {
            panel.setFrame(targetFrame, display: false)
        }
    }
}

@MainActor
@Observable
private final class CleanModeOverlayModel {
    var remainingSeconds: Int = 60
    var escPressCount: Int = 0
}

private struct CleanModeOverlayView: View {
    let model: CleanModeOverlayModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var increasedContrast: Bool {
        colorSchemeContrast == .increased
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "keyboard.badge.ellipsis")
                .font(.largeTitle.weight(.semibold))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)

            Text("Clean Mode Active")
                .font(.title3.weight(.semibold))

            Text("Keyboard and trackpad input are temporarily blocked so you can safely wipe your Mac.")
                .font(.callout)
                .foregroundStyle(increasedContrast || reduceTransparency ? .primary : .secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    Label("Press Esc 3× to unlock", systemImage: "escape")
                    Text(verbatim: "·")
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                    Label("⌘⌥Q to exit now", systemImage: "command")
                }
                VStack(spacing: 4) {
                    Label("Press Esc 3× to unlock", systemImage: "escape")
                    Label("⌘⌥Q to exit now", systemImage: "command")
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.primary)

            if model.escPressCount > 0 {
                Text("Esc progress: \(model.escPressCount)/3")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.tint)
            }

            Text("Auto-unlocks in \(model.remainingSeconds)s")
                .font(.caption.monospacedDigit())
                .foregroundStyle(increasedContrast || reduceTransparency ? .primary : .secondary)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .frame(minWidth: 390, maxWidth: 440)
        .modifier(
            AdaptiveGlassSurfaceModifier(
                shape: RoundedRectangle(cornerRadius: 22, style: .continuous),
                reduceTransparency: reduceTransparency,
                increasedContrast: increasedContrast
            )
        )
        .padding(16)
    }
}

@MainActor
final class CleanModeOverlayController {
    private let model = CleanModeOverlayModel()
    private var panel: NSPanel?
    private var hostingView: NSHostingView<CleanModeOverlayView>?
    private var escResetTask: Task<Void, Never>?

    func show(remainingSeconds: Int) {
        escResetTask?.cancel()
        escResetTask = nil
        model.remainingSeconds = remainingSeconds
        model.escPressCount = 0
        let panel = ensurePanel()
        positionPanel(panel)
        panel.orderFrontRegardless()
        EdgePadAccessibilityAnnouncer.announce(
            String(localized: "Clean Mode Active. Press Escape 3 times or Command Option Q to unlock. Auto-unlocks in \(remainingSeconds) seconds."),
            priority: .high
        )
    }

    func update(remainingSeconds: Int) {
        model.remainingSeconds = remainingSeconds
        if remainingSeconds == 10 {
            EdgePadAccessibilityAnnouncer.announce(
                String(localized: "Clean Mode auto-unlocks in 10 seconds."),
                priority: .medium
            )
        }
    }

    func updateEscProgress(remainingExpiries: [CFTimeInterval]) {
        escResetTask?.cancel()
        escResetTask = nil
        let sortedExpiries = remainingExpiries.filter { $0.isFinite && $0 > 0 }.sorted()
        let count = sortedExpiries.count
        model.escPressCount = count
        if let panel, panel.isVisible {
            positionPanel(panel)
        }
        if count > 0 && count < 3 {
            EdgePadAccessibilityAnnouncer.announce(
                String(localized: "Escape \(count) of 3"),
                priority: .high
            )
            escResetTask = Task { [weak self] in
                var elapsed: CFTimeInterval = 0
                for (index, expiry) in sortedExpiries.enumerated() {
                    let waitSeconds = max(0, expiry - elapsed)
                    if waitSeconds > 0 {
                        do {
                            try await Task.sleep(for: .seconds(waitSeconds))
                        } catch {
                            return
                        }
                    }
                    guard !Task.isCancelled, let self else { return }
                    elapsed = expiry
                    self.model.escPressCount = sortedExpiries.count - (index + 1)
                    if let panel = self.panel, panel.isVisible {
                        self.positionPanel(panel)
                    }
                }
                self?.escResetTask = nil
            }
        }
    }

    func hide() {
        escResetTask?.cancel()
        escResetTask = nil
        model.escPressCount = 0
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }
        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 432, height: 248),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .screenSaver
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        newPanel.ignoresMouseEvents = true
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.isMovable = false
        newPanel.hidesOnDeactivate = false

        let host = NSHostingView(rootView: CleanModeOverlayView(model: model))
        newPanel.contentView = host
        hostingView = host
        panel = newPanel
        return newPanel
    }

    private func positionPanel(_ panel: NSPanel) {
        let mousePoint = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mousePoint, $0.frame, false) })
            ?? NSScreen.screens.first
        guard let screen = targetScreen else { return }

        var size = NSSize(width: 432, height: 248)
        if let host = hostingView {
            host.layoutSubtreeIfNeeded()
            let fit = host.fittingSize
            if fit.width.isFinite && fit.height.isFinite && fit.width > 0 && fit.height > 0 {
                size = NSSize(
                    width: min(max(ceil(fit.width), 422), 480),
                    height: min(max(ceil(fit.height), 220), 360)
                )
            }
        }
        let frame = screen.visibleFrame
        let origin = NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2)
        let targetFrame = NSRect(origin: origin, size: size).integral
        if panel.frame != targetFrame {
            panel.setFrame(targetFrame, display: false)
        }
    }
}
