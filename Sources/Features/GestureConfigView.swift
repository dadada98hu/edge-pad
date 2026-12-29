import EdgePadCore
import SwiftUI

/// Isolated child view subscribing to 120Hz touch telemetry so the parent `Form` never recomputes at 120Hz.
private struct TrackpadVisualizerSection: View {
    let coordinator: EdgePadCoordinator
    @Environment(\.appearsActive) private var appearsActive
    @State private var isAttachedToVisualizer = false

    var body: some View {
        TrackpadVisualizerView(
            configuration: coordinator.configuration,
            liveTouches: coordinator.liveTouches,
            currentPhase: coordinator.currentPhase,
            activeZone: coordinator.activeZone,
            onPreviewEdge: { side in
                switch coordinator.configuration.binding(for: side).action {
                case .brightness:
                    coordinator.previewBrightnessHUD()
                case .volume:
                    coordinator.previewVolumeHUD()
                case .scroll, .disabled:
                    break
                }
            },
            onPreviewCorner: { corner, action in
                coordinator.previewCornerAction(corner: corner, action: action)
            }
        )
        .onAppear {
            syncVisualizerSubscription(active: appearsActive)
        }
        .onChange(of: appearsActive) { _, isNowActive in
            syncVisualizerSubscription(active: isNowActive)
        }
        .onDisappear {
            syncVisualizerSubscription(active: false)
        }
    }

    private func syncVisualizerSubscription(active: Bool) {
        guard active != isAttachedToVisualizer else { return }
        isAttachedToVisualizer = active
        coordinator.setVisualizerVisible(active)
    }
}

private struct CornerConfigRow: View {
    let title: String
    @Binding var binding: CornerBinding

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 8)
            Picker("Trigger", selection: $binding.trigger) {
                ForEach(CornerTriggerMode.allCases) { mode in
                    Text(mode.localizedTitle).tag(mode)
                }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel(String(localized: "\(title) Trigger"))

            Picker("Action", selection: $binding.action) {
                ForEach(CornerAction.allCases) { action in
                    Text(action.localizedTitle).tag(action)
                }
            }
            .labelsHidden()
            .frame(minWidth: 164, maxWidth: 210, alignment: .trailing)
            .disabled(binding.trigger == .disabled)
            .accessibilityLabel(String(localized: "\(title) Action"))
        }
    }
}

private struct SliderConfigRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let formatted: String
    var onEditingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .accessibilityHidden(true)
            Spacer(minLength: 8)
            Slider(value: $value, in: range) {
                Text(title)
            } onEditingChanged: { editing in
                onEditingChanged(editing)
            }
            .labelsHidden()
            .frame(width: 164)
            .accessibilityLabel(title)
            .accessibilityValue(formatted)

            Text(formatted)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 52, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}

struct GestureConfigView: View {
    @Bindable var coordinator: EdgePadCoordinator
    @Environment(\.undoManager) private var undoManager
    @State private var showAdvancedTuning = false
    @State private var showResetConfirmation = false

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 12) {
                        Label(statusSummaryText, systemImage: statusSummarySymbol)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(statusSummaryColor)
                        Spacer()
                        Toggle("Enable Trackpad Edge Gestures", isOn: $coordinator.configuration.isEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .accessibilityLabel("Enable Trackpad Edge Gestures")
                    }

                    TrackpadVisualizerSection(coordinator: coordinator)
                }
                .padding(.vertical, 4)

                if !coordinator.isAccessibilityGranted {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "lock.shield.fill")
                            .font(.title3)
                            .foregroundStyle(.orange)
                            .frame(width: 24)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Enable Accessibility to prevent pointer jitter")
                                .font(.callout.weight(.medium))
                            Text("Freezes the pointer during edge slides and enables Clean Mode lock.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("Grant Access") {
                            coordinator.requestAccessibilityPermission()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("Edges & Corners") {
                Picker("Left Edge Slide", selection: $coordinator.configuration.leftEdge.action) {
                    ForEach(EdgeSlideAction.allCases) { action in
                        Label(action.localizedTitle, systemImage: action.symbolName).tag(action)
                    }
                }

                Picker("Right Edge Slide", selection: $coordinator.configuration.rightEdge.action) {
                    ForEach(EdgeSlideAction.allCases) { action in
                        Label(action.localizedTitle, systemImage: action.symbolName).tag(action)
                    }
                }

                CornerConfigRow(title: CornerPosition.upperLeading.localizedTitle, binding: $coordinator.configuration.topLeftCorner)
                CornerConfigRow(title: CornerPosition.upperTrailing.localizedTitle, binding: $coordinator.configuration.topRightCorner)

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("3-Finger Tap for Middle Click", isOn: $coordinator.configuration.threeFingerMiddleClickEnabled)
                    if coordinator.configuration.threeFingerMiddleClickEnabled {
                        Text("Tip: Disable “Look up & data detectors” (3-finger tap) in System Settings > Trackpad to avoid duplicate actions.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                DisclosureGroup("Fine-Tuning & Advanced Options", isExpanded: $showAdvancedTuning) {
                    CornerConfigRow(title: CornerPosition.lowerLeading.localizedTitle, binding: $coordinator.configuration.bottomLeftCorner)
                    CornerConfigRow(title: CornerPosition.lowerTrailing.localizedTitle, binding: $coordinator.configuration.bottomRightCorner)

                    if coordinator.configuration.leftEdge.action != .disabled {
                        edgeAdvancedRows(title: EdgeSide.left.localizedTitle, binding: $coordinator.configuration.leftEdge)
                    }
                    if coordinator.configuration.rightEdge.action != .disabled {
                        edgeAdvancedRows(title: EdgeSide.right.localizedTitle, binding: $coordinator.configuration.rightEdge)
                    }

                    SliderConfigRow(
                        title: String(localized: "Edge Zone Width"),
                        value: $coordinator.configuration.edgeZoneWidth,
                        range: 0.06...0.20,
                        formatted: coordinator.configuration.edgeZoneWidth.formatted(.percent.precision(.fractionLength(0)))
                    )
                    SliderConfigRow(
                        title: String(localized: "Corner Zone Width"),
                        value: $coordinator.configuration.cornerWidth,
                        range: 0.10...0.24,
                        formatted: coordinator.configuration.cornerWidth.formatted(.percent.precision(.fractionLength(0)))
                    )
                    SliderConfigRow(
                        title: String(localized: "Corner Zone Height"),
                        value: $coordinator.configuration.cornerHeight,
                        range: 0.14...0.30,
                        formatted: coordinator.configuration.cornerHeight.formatted(.percent.precision(.fractionLength(0)))
                    )
                    SliderConfigRow(
                        title: String(localized: "Activation Deadzone"),
                        value: $coordinator.configuration.activationDeadzone,
                        range: 0.012...0.060,
                        formatted: coordinator.configuration.activationDeadzone.formatted(.percent.precision(.fractionLength(1)))
                    )
                    SliderConfigRow(
                        title: String(localized: "Palm Rejection Threshold"),
                        value: $coordinator.configuration.maxPalmSize,
                        range: 1.5...5.0,
                        formatted: coordinator.configuration.maxPalmSize.formatted(.number.precision(.fractionLength(1)))
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Freeze Pointer During Edge Slide", isOn: $coordinator.configuration.freezeCursorDuringEdgeSlide)
                        if coordinator.configuration.freezeCursorDuringEdgeSlide && !coordinator.isAccessibilityGranted {
                            Text("Requires Accessibility permission to freeze pointer movement.")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    Toggle("Subtle Haptic Detents", isOn: $coordinator.configuration.hapticFeedbackEnabled)
                    if coordinator.configuration.hapticFeedbackEnabled {
                        SliderConfigRow(
                            title: String(localized: "Haptic Intensity"),
                            value: $coordinator.configuration.hapticStrength,
                            range: EdgePadConfiguration.hapticStrengthRange,
                            formatted: coordinator.configuration.hapticStrength.formatted(.percent.precision(.fractionLength(0))),
                            onEditingChanged: { editing in
                                if !editing {
                                    coordinator.previewHapticDetent()
                                }
                            }
                        )
                    }
                    Toggle("Show Floating Pill HUD", isOn: $coordinator.configuration.showFloatingHUD)

                    if coordinator.configuration.showFloatingHUD {
                        SliderConfigRow(
                            title: String(localized: "HUD Display Duration"),
                            value: $coordinator.configuration.hudAutoHideDelay,
                            range: 0.5...3.0,
                            formatted: Measurement(value: coordinator.configuration.hudAutoHideDelay, unit: UnitDuration.seconds)
                                .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1))))
                        )
                    }

                    HStack {
                        Spacer()
                        Button("Reset to Defaults", role: .destructive) {
                            showResetConfirmation = true
                        }
                        .controlSize(.small)
                    }
                    .padding(.top, 4)
                }
            } footer: {
                Text("Defaults are tuned for everyday use. Expand above to adjust corner actions, sensitivity, or anti-misfire thresholds.")
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "Reset all EdgePad settings to defaults?",
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset to Defaults", role: .destructive) {
                coordinator.resetConfigurationToDefaults(undoManager: undoManager)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This resets all gesture bindings, sensitivity thresholds, and your excluded apps list. You can undo this change with ⌘Z.")
        }
    }

    private var statusSummaryText: String {
        if !coordinator.configuration.isEnabled {
            return String(localized: "Edge gestures paused globally")
        }
        if coordinator.isPausedByExcludedApp, let app = coordinator.frontmostApp {
            return String(localized: "Auto-paused while using \(app.name)")
        }
        if coordinator.detectedTrackpads.isEmpty {
            return coordinator.monitorStatusMessage
        }
        return String(localized: "Trackpad gestures active · Try sliding along either edge")
    }

    private var statusSummarySymbol: String {
        if !coordinator.configuration.isEnabled || coordinator.isPausedByExcludedApp {
            return "pause.circle.fill"
        }
        if coordinator.detectedTrackpads.isEmpty {
            return "exclamationmark.triangle.fill"
        }
        return "checkmark.circle.fill"
    }

    private var statusSummaryColor: Color {
        if !coordinator.configuration.isEnabled || coordinator.isPausedByExcludedApp || coordinator.detectedTrackpads.isEmpty {
            return .orange
        }
        return .primary
    }

    @ViewBuilder
    private func edgeAdvancedRows(title: String, binding: Binding<EdgeBinding>) -> some View {
        SliderConfigRow(
            title: String(localized: "\(title) Sensitivity"),
            value: binding.sensitivity,
            range: 0.4...3.0,
            formatted: "\(binding.wrappedValue.sensitivity.formatted(.number.precision(.fractionLength(2))))×"
        )
        Toggle(String(localized: "Invert \(title) Direction"), isOn: binding.inverted)
    }
}

#Preview("Gesture Config") {
    GestureConfigView(coordinator: EdgePadCoordinator())
        .frame(width: 600, height: 600)
}
