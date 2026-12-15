import AppKit
import SwiftUI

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
    private var dismissTask: Task<Void, Never>?
    private var showGeneration: UInt64 = 0

    func show(_ payload: HUDPayload, autoHideAfter delay: Double) {
        showGeneration &+= 1
        model.payload = payload
        let panel = ensurePanel()
        positionPanel(panel)

        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }

        dismissTask?.cancel()
        let clampedDelay = delay.isFinite ? min(max(delay, 0.5), 4.0) : 1.25
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(clampedDelay))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        dismissTask?.cancel()
        dismissTask = nil
        guard let panel, panel.isVisible else { return }
        let capturedGeneration = showGeneration
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self, weak panel] in
            Task { @MainActor in
                guard let self, self.showGeneration == capturedGeneration else { return }
                panel?.orderOut(nil)
            }
        }
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }

        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 292, height: 64),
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

        let hostingView = NSHostingView(rootView: FloatingHUDHostView(model: model))
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        newPanel.contentView = hostingView
        panel = newPanel
        return newPanel
    }

    private func positionPanel(_ panel: NSPanel) {
        let mousePoint = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mousePoint, $0.frame, false) })
            ?? NSScreen.screens.first
        guard let screen = targetScreen else { return }

        let size = NSSize(width: 292, height: 64)
        let visible = screen.visibleFrame
        let originX = visible.midX - (size.width / 2.0)
        // Sit gracefully below menu bar / notch without crowding top chrome.
        let originY = visible.maxY - size.height - 14.0
        panel.setFrame(NSRect(origin: NSPoint(x: originX, y: originY), size: size), display: true)
    }
}

@MainActor
@Observable
private final class CleanModeOverlayModel {
    var remainingSeconds: Int = 60
}

private struct CleanModeOverlayView: View {
    let model: CleanModeOverlayModel

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "keyboard.badge.ellipsis")
                .font(.largeTitle.weight(.semibold))
                .foregroundStyle(.tint)

            Text("Clean Mode Active")
                .font(.title3.weight(.semibold))

            Text("Keyboard and trackpad input are temporarily blocked so you can safely wipe your Mac.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 12) {
                Label("Press Esc 3× to unlock", systemImage: "escape")
                Text("·")
                    .foregroundStyle(.tertiary)
                Label("⌘⌥Q to exit now", systemImage: "command")
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.primary)

            Text("Auto-unlocks in \(model.remainingSeconds)s")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .frame(width: 390)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.primary.opacity(0.14), lineWidth: 1)
        )
        .padding(16)
    }
}

@MainActor
final class CleanModeOverlayController {
    private let model = CleanModeOverlayModel()
    private var panel: NSPanel?

    func show(remainingSeconds: Int) {
        model.remainingSeconds = remainingSeconds
        let panel = ensurePanel()
        let mousePoint = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mousePoint, $0.frame, false) })
            ?? NSScreen.screens.first
        if let screen = targetScreen {
            let size = NSSize(width: 422, height: 220)
            let frame = screen.visibleFrame
            let origin = NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2)
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
        }
        panel.orderFrontRegardless()
    }

    func update(remainingSeconds: Int) {
        model.remainingSeconds = remainingSeconds
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }
        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 422, height: 220),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .screenSaver
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        newPanel.ignoresMouseEvents = true
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.contentView = NSHostingView(rootView: CleanModeOverlayView(model: model))
        panel = newPanel
        return newPanel
    }
}
