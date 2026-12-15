import EdgePadCore
import SwiftUI

struct UtilitiesAndExclusionsView: View {
    @Bindable var coordinator: EdgePadCoordinator
    @Binding var showDiagnosticsSheet: Bool
    @State private var showManualBundleIDEntry = false
    @State private var customBundleID = ""

    private let quickExcludePresets: [(name: String, bundleID: String)] = [
        ("Blender", "org.blenderfoundation.blender"),
        ("Adobe Photoshop", "com.adobe.Photoshop"),
        ("Steam", "com.valvesoftware.steam"),
        ("Xcode", "com.apple.dt.Xcode")
    ]

    var body: some View {
        Form {
            Section {
                HStack(spacing: 10) {
                    Menu {
                        let running = coordinator.runningAppExclusionCandidates()
                        if !running.isEmpty {
                            Section("Running Apps") {
                                ForEach(running, id: \.bundleIdentifier) { app in
                                    Button(app.name) {
                                        coordinator.addExcludedBundleID(app.bundleIdentifier)
                                    }
                                }
                            }
                        }

                        Section("Popular Creative & Full-Screen Apps") {
                            ForEach(quickExcludePresets, id: \.bundleID) { preset in
                                Button(preset.name) {
                                    coordinator.addExcludedBundleID(preset.bundleID)
                                }
                                .disabled(coordinator.configuration.excludedBundleIDs.contains(preset.bundleID))
                            }
                        }

                        Divider()

                        Button("Enter Bundle ID Manually…") {
                            showManualBundleIDEntry.toggle()
                        }
                    } label: {
                        Label("Add App", systemImage: "plus")
                    }
                    .fixedSize()

                    if let current = coordinator.frontmostApp,
                       current.isRegularApp,
                       current.bundleIdentifier != Bundle.main.bundleIdentifier {
                        Button(String(localized: "Add \"\(current.name)\"")) {
                            coordinator.addExcludedBundleID(current.bundleIdentifier)
                        }
                        .disabled(coordinator.configuration.excludedBundleIDs.contains(current.bundleIdentifier))
                    }

                    Spacer()
                }

                if showManualBundleIDEntry {
                    HStack(spacing: 8) {
                        TextField("e.g. com.adobe.Photoshop", text: $customBundleID)
                            .textFieldStyle(.roundedBorder)
                        Button("Add") {
                            coordinator.addExcludedBundleID(customBundleID)
                            customBundleID = ""
                            showManualBundleIDEntry = false
                        }
                        .disabled(customBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if coordinator.configuration.excludedBundleIDs.isEmpty {
                    Text("No excluded apps yet. Edge gestures stay active in all apps.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(coordinator.configuration.excludedBundleIDs, id: \.self) { bundleID in
                        HStack(spacing: 10) {
                            if let icon = coordinator.appIcon(forExcludedBundleID: bundleID) {
                                Image(nsImage: icon)
                                    .resizable()
                                    .frame(width: 20, height: 20)
                            } else {
                                Image(systemName: "app.dashed")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20, height: 20)
                            }

                            VStack(alignment: .leading, spacing: 1) {
                                Text(coordinator.displayName(forExcludedBundleID: bundleID))
                                    .font(.callout)
                                if coordinator.displayName(forExcludedBundleID: bundleID) != bundleID {
                                    Text(bundleID)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            Spacer()
                            Button(role: .destructive) {
                                coordinator.removeExcludedBundleID(bundleID)
                            } label: {
                                Image(systemName: "trash")
                                    .frame(width: 28, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(String(localized: "Remove \(coordinator.displayName(forExcludedBundleID: bundleID))"))
                        }
                    }
                }
            } header: {
                Text("Auto-Pause in These Apps")
            } footer: {
                Text("EdgePad pauses automatically when switching to an excluded app and resumes immediately when you leave it.")
            }

            Section("Utilities") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keep Awake")
                        if let expiry = coordinator.keepAwakeExpiryDate {
                            Text("Keeping display awake until \(expiry, style: .time)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.teal)
                        } else if coordinator.isKeepAwakeActive {
                            Text("Keeping display awake indefinitely")
                                .font(.caption)
                                .foregroundStyle(.teal)
                        } else {
                            Text("Temporarily prevent display sleep; also toggleable from the menu bar.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Menu(coordinator.isKeepAwakeActive ? String(localized: "Active") : String(localized: "Turn On")) {
                        ForEach(KeepAwakeDuration.allCases) { preset in
                            Button(preset.localizedTitle) {
                                coordinator.activateKeepAwake(duration: preset)
                            }
                        }
                        if coordinator.isKeepAwakeActive {
                            Divider()
                            Button("Turn Off Now", role: .destructive) {
                                coordinator.deactivateKeepAwake()
                            }
                        }
                    }
                    .fixedSize()
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Clean Mode Lock")
                        Text("Temporarily blocks keyboard and trackpad input. Press Esc 3× or ⌘⌥Q to unlock.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(
                        coordinator.isCleanModeActive
                            ? String(localized: "Unlock (\(coordinator.cleanModeRemainingSeconds)s)")
                            : String(localized: "Lock for 60s")
                    ) {
                        if coordinator.isCleanModeActive {
                            coordinator.stopCleanMode(showHUD: true)
                        } else {
                            coordinator.startCleanMode(durationSeconds: 60)
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }

            Section("System & Status") {
                Toggle(
                    isOn: Binding(
                        get: { coordinator.isLoginItemEnabled },
                        set: { coordinator.setLoginItemEnabled($0) }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Launch Silently at Login")
                        if let warning = coordinator.loginItemStatusWarning {
                            Text(warning)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }

                HStack {
                    Text("Hardware & Gesture Diagnostics")
                    Spacer()
                    Button("Inspect…") {
                        showDiagnosticsSheet = true
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .formStyle(.grouped)
    }
}

#Preview("Utilities & Exclusions") {
    UtilitiesAndExclusionsView(
        coordinator: EdgePadCoordinator(),
        showDiagnosticsSheet: .constant(false)
    )
    .frame(width: 600, height: 560)
}
