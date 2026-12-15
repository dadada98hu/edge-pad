import EdgePadCore
import SwiftUI

struct DiagnosticsView: View {
    @Bindable var coordinator: EdgePadCoordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Trackpad Detection") {
                    LabeledContent("Monitor Status", value: coordinator.monitorStatusMessage)
                    LabeledContent("Processed Frames", value: "\(coordinator.totalFramesProcessed)")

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
                            Text(coordinator.isAccessibilityGranted ? String(localized: "Granted") : String(localized: "Not Granted"))
                                .foregroundStyle(coordinator.isAccessibilityGranted ? .green : .orange)
                            if !coordinator.isAccessibilityGranted {
                                Button("Open Settings") {
                                    coordinator.openAccessibilitySettings()
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                    LabeledContent("Cursor-Freeze Event Tap", value: coordinator.isEventTapActive ? String(localized: "Active") : String(localized: "Inactive"))
                    LabeledContent(
                        "Audio Output",
                        value: coordinator.audioStatus.isMuted
                            ? String(localized: "\(coordinator.audioStatus.deviceName) (\(Int((coordinator.audioStatus.volume * 100).rounded()))% · Muted)")
                            : "\(coordinator.audioStatus.deviceName) (\(Int((coordinator.audioStatus.volume * 100).rounded()))%)"
                    )
                    LabeledContent("Display Brightness", value: "\(coordinator.brightnessStatus.backendDescription) (\(Int((coordinator.brightnessStatus.brightness * 100).rounded()))%)")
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
            .navigationTitle("Hardware & Diagnostics")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    #if compiler(>=6.2)
                    if #available(macOS 26.0, *) {
                        Button(role: .close) {
                            dismiss()
                        }
                    } else {
                        Button("Close") {
                            dismiss()
                        }
                    }
                    #else
                    Button("Close") {
                        dismiss()
                    }
                    #endif
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        coordinator.refreshHardwareAndStatus()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
            }
        }
        .frame(minWidth: 500, idealWidth: 540, minHeight: 460, idealHeight: 540)
    }
}

#Preview("Diagnostics") {
    DiagnosticsView(coordinator: EdgePadCoordinator())
}
