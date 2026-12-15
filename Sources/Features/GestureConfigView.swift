import EdgePadCore
import SwiftUI

struct GestureConfigView: View {
    @Bindable var coordinator: EdgePadCoordinator
    @State private var showAdvancedTuning = false

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 12) {
                        Text(statusSummaryText)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(statusSummaryColor)
                        Spacer()
                        Toggle("Enable Trackpad Edge Gestures", isOn: $coordinator.configuration.isEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .accessibilityLabel("Enable Trackpad Edge Gestures")
                    }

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
                        }
                    )
                }
                .padding(.vertical, 4)

                if !coordinator.isAccessibilityGranted {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "lock.shield.fill")
                            .font(.title3)
                            .foregroundStyle(.orange)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Enable Accessibility to prevent cursor jitter")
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

                cornerConfigRow(title: String(localized: "Top Left"), binding: $coordinator.configuration.topLeftCorner)
                cornerConfigRow(title: String(localized: "Top Right"), binding: $coordinator.configuration.topRightCorner)

                Toggle("3-Finger Tap for Middle Click", isOn: $coordinator.configuration.threeFingerMiddleClickEnabled)
            }

            Section {
                DisclosureGroup("Fine-Tuning & Advanced Options", isExpanded: $showAdvancedTuning) {
                    cornerConfigRow(title: String(localized: "Bottom Left"), binding: $coordinator.configuration.bottomLeftCorner)
                    cornerConfigRow(title: String(localized: "Bottom Right"), binding: $coordinator.configuration.bottomRightCorner)

                    if coordinator.configuration.leftEdge.action != .disabled {
                        edgeAdvancedRows(title: String(localized: "Left Edge"), binding: $coordinator.configuration.leftEdge)
                    }
                    if coordinator.configuration.rightEdge.action != .disabled {
                        edgeAdvancedRows(title: String(localized: "Right Edge"), binding: $coordinator.configuration.rightEdge)
                    }

                    sliderRow(
                        title: String(localized: "Edge Zone Width"),
                        value: $coordinator.configuration.edgeZoneWidth,
                        range: 0.06...0.20,
                        formatted: coordinator.configuration.edgeZoneWidth.formatted(.percent.precision(.fractionLength(0)))
                    )
                    sliderRow(
                        title: String(localized: "Corner Zone Width"),
                        value: $coordinator.configuration.cornerWidth,
                        range: 0.10...0.24,
                        formatted: coordinator.configuration.cornerWidth.formatted(.percent.precision(.fractionLength(0)))
                    )
                    sliderRow(
                        title: String(localized: "Corner Zone Height"),
                        value: $coordinator.configuration.cornerHeight,
                        range: 0.14...0.30,
                        formatted: coordinator.configuration.cornerHeight.formatted(.percent.precision(.fractionLength(0)))
                    )
                    sliderRow(
                        title: String(localized: "Activation Deadzone"),
                        value: $coordinator.configuration.activationDeadzone,
                        range: 0.012...0.060,
                        formatted: coordinator.configuration.activationDeadzone.formatted(.percent.precision(.fractionLength(1)))
                    )
                    sliderRow(
                        title: String(localized: "Palm Rejection Threshold"),
                        value: $coordinator.configuration.maxPalmSize,
                        range: 1.5...5.0,
                        formatted: coordinator.configuration.maxPalmSize.formatted(.number.precision(.fractionLength(1)))
                    )

                    Toggle("Freeze Pointer During Edge Slide", isOn: $coordinator.configuration.freezeCursorDuringEdgeSlide)
                    Toggle("Subtle Haptic Detents", isOn: $coordinator.configuration.hapticFeedbackEnabled)
                    Toggle("Show Floating Pill HUD", isOn: $coordinator.configuration.showFloatingHUD)

                    if coordinator.configuration.showFloatingHUD {
                        sliderRow(
                            title: String(localized: "HUD Display Duration"),
                            value: $coordinator.configuration.hudAutoHideDelay,
                            range: 0.5...3.0,
                            formatted: String(localized: "\(coordinator.configuration.hudAutoHideDelay.formatted(.number.precision(.fractionLength(1))))s")
                        )
                    }

                    HStack {
                        Spacer()
                        Button("Reset to Defaults", role: .destructive) {
                            coordinator.resetConfigurationToDefaults()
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
        .onAppear { coordinator.setVisualizerVisible(true) }
        .onDisappear { coordinator.setVisualizerVisible(false) }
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

    private var statusSummaryColor: Color {
        if !coordinator.configuration.isEnabled || coordinator.isPausedByExcludedApp {
            return .orange
        }
        return .primary
    }

    @ViewBuilder
    private func edgeAdvancedRows(title: String, binding: Binding<EdgeBinding>) -> some View {
        sliderRow(
            title: String(localized: "\(title) Sensitivity"),
            value: binding.sensitivity,
            range: 0.4...3.0,
            formatted: "\(binding.wrappedValue.sensitivity.formatted(.number.precision(.fractionLength(2))))×"
        )
        Toggle(String(localized: "Invert \(title) Direction"), isOn: binding.inverted)
    }

    @ViewBuilder
    private func cornerConfigRow(title: String, binding: Binding<CornerBinding>) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer()
            Picker("Trigger", selection: binding.trigger) {
                ForEach(CornerTriggerMode.allCases) { mode in
                    Text(mode.localizedTitle).tag(mode)
                }
            }
            .labelsHidden()
            .fixedSize()

            Picker("Action", selection: binding.action) {
                ForEach(CornerAction.allCases) { action in
                    Text(action.localizedTitle).tag(action)
                }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(binding.wrappedValue.trigger == .disabled)
        }
    }

    private func sliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        formatted: String
    ) -> some View {
        HStack(spacing: 12) {
            Text(title)
            Spacer()
            Slider(value: value, in: range)
                .frame(width: 164)
            Text(formatted)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .trailing)
        }
    }
}

#Preview("Gesture Config") {
    GestureConfigView(coordinator: EdgePadCoordinator())
        .frame(width: 600, height: 600)
}
