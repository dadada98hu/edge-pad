import EdgePadCore
import SwiftUI

struct DiagnosticsView: View {
    @Bindable var coordinator: EdgePadCoordinator
    @Environment(\.dismiss) private var dismiss
    @State private var copiedDiagnosticsFeedback = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Trackpad Detection") {
                    LabeledContent("Monitor Status", value: coordinator.monitorStatusMessage)
                    LabeledContent("Processed Frames") {
                        Text(coordinator.totalFramesProcessed.formatted(.number))
                            .monospacedDigit()
                    }

                    if coordinator.detectedTrackpads.isEmpty {
                        Text("No compatible trackpad detected.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(coordinator.detectedTrackpads) { pad in
                            LabeledContent(pad.isBuiltIn ? String(localized: "Built-in Trackpad") : String(localized: "External Magic Trackpad")) {
                                Text(
                                    "\(pad.widthMillimeters.formatted(.number.precision(.fractionLength(1)))) × \(pad.heightMillimeters.formatted(.number.precision(.fractionLength(1)))) mm"
                                )
                                .font(.callout.monospacedDigit())
                            }
                        }
                    }

                    if !coordinator.ignoredSensors.isEmpty {
                        ForEach(coordinator.ignoredSensors) { sensor in
                            LabeledContent("Filtered Non-Trackpad Sensor") {
                                Text(
                                    "\(sensor.widthMillimeters.formatted(.number.precision(.fractionLength(1)))) × \(sensor.heightMillimeters.formatted(.number.precision(.fractionLength(1)))) mm"
                                )
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Permissions & System Control") {
                    LabeledContent("Accessibility Permission") {
                        HStack(spacing: 8) {
                            Label(
                                coordinator.isAccessibilityGranted ? String(localized: "Granted") : String(localized: "Not Granted"),
                                systemImage: coordinator.isAccessibilityGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                            )
                            .foregroundStyle(coordinator.isAccessibilityGranted ? .green : .orange)
                            if !coordinator.isAccessibilityGranted {
                                Button("Open Settings") {
                                    coordinator.openAccessibilitySettings()
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                    LabeledContent("Pointer-Freeze Event Tap") {
                        Label(
                            coordinator.isEventTapActive ? String(localized: "Active") : String(localized: "Inactive"),
                            systemImage: coordinator.isEventTapActive ? "checkmark.circle.fill" : "minus.circle"
                        )
                        .foregroundStyle(coordinator.isEventTapActive ? .green : .secondary)
                    }
                    LabeledContent("Audio Output") {
                        Text(formattedAudioSummary)
                            .monospacedDigit()
                    }
                    LabeledContent("Display Brightness") {
                        Text(formattedBrightnessSummary)
                            .monospacedDigit()
                    }
                    LabeledContent("Haptic Actuator", value: coordinator.hapticBackendStatus.localizedDescription)
                }

                Section {
                    if coordinator.recentEvents.isEmpty {
                        Text("No gesture events recorded yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(coordinator.recentEvents) { entry in
                            HStack(spacing: 10) {
                                Image(systemName: entry.symbolName)
                                    .foregroundStyle(.tint)
                                    .frame(width: 20)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.title)
                                        .font(.callout.weight(.medium))
                                    Text(entry.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(entry.timestamp, style: .time)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                } header: {
                    HStack {
                        Text("Recent Gesture Events (Last 30)")
                        Spacer()
                        if !coordinator.recentEvents.isEmpty {
                            Button("Clear") {
                                coordinator.clearLogs()
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .textSelection(.enabled)
            .navigationTitle("Hardware & Diagnostics")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    #if compiler(>=6.2)
                    if #available(macOS 26.0, *) {
                        Button(role: .close) {
                            dismiss()
                        }
                        .keyboardShortcut(.cancelAction)
                    } else {
                        Button("Close") {
                            dismiss()
                        }
                        .keyboardShortcut(.cancelAction)
                    }
                    #else
                    Button("Close") {
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                    #endif
                }
                ToolbarItem(placement: .automatic) {
                    Button {
                        coordinator.copyDiagnosticsToPasteboard()
                        copiedDiagnosticsFeedback = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.8))
                            copiedDiagnosticsFeedback = false
                        }
                    } label: {
                        Label(
                            copiedDiagnosticsFeedback ? String(localized: "Copied") : String(localized: "Copy Diagnostics"),
                            systemImage: copiedDiagnosticsFeedback ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .help("Copy hardware and recent log summary")
                }
                ToolbarItem(placement: .automatic) {
                    Button {
                        coordinator.refreshHardwareAndStatus()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .keyboardShortcut("r", modifiers: [.command])
                    .help("Refresh hardware and permission status")
                }
            }
        }
        .frame(minWidth: 500, idealWidth: 540, minHeight: 460, idealHeight: 540)
        .onAppear {
            coordinator.refreshDiagnosticsSnapshot()
        }
    }

    private var formattedAudioSummary: String {
        let pct = Double(coordinator.audioStatus.volume).formatted(.percent.precision(.fractionLength(0)))
        if coordinator.audioStatus.isMuted {
            return String(localized: "\(coordinator.audioStatus.deviceName) (\(pct) · Muted)")
        }
        return String(localized: "\(coordinator.audioStatus.deviceName) (\(pct))")
    }

    private var formattedBrightnessSummary: String {
        let pct = Double(coordinator.brightnessStatus.brightness).formatted(.percent.precision(.fractionLength(0)))
        return String(localized: "\(coordinator.brightnessStatus.backendDescription) (\(pct))")
    }
}

#Preview("Diagnostics") {
    DiagnosticsView(coordinator: EdgePadCoordinator())
}
