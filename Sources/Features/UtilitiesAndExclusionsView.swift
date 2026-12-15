import EdgePadCore
import SwiftUI

struct UtilitiesAndExclusionsView: View {
    @Bindable var coordinator: EdgePadCoordinator
    @Binding var showDiagnosticsSheet: Bool
    @Environment(\.undoManager) private var undoManager
    @State private var showManualBundleIDEntry = false
    @State private var customBundleID = ""
    @State private var runningAppCandidates: [FrontmostAppInfo] = []
    @FocusState private var isBundleIDFieldFocused: Bool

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
                        if !runningAppCandidates.isEmpty {
                            Section("Running Apps") {
                                ForEach(runningAppCandidates, id: \.bundleIdentifier) { app in
                                    Button(app.name) {
                                        coordinator.addExcludedBundleID(app.bundleIdentifier, undoManager: undoManager)
                                        refreshRunningAppCandidates()
                                    }
                                }
                            }
                        }

                        Section("Popular Creative & Full-Screen Apps") {
                            ForEach(quickExcludePresets, id: \.bundleID) { preset in
                                Button(preset.name) {
                                    coordinator.addExcludedBundleID(preset.bundleID, undoManager: undoManager)
                                    refreshRunningAppCandidates()
                                }
                                .disabled(coordinator.configuration.excludedBundleIDs.contains(preset.bundleID))
                            }
                        }

                        Divider()

                        Button("Enter Bundle ID Manually…") {
                            showManualBundleIDEntry = true
                            isBundleIDFieldFocused = true
                        }
                    } label: {
                        Label("Add App", systemImage: "plus")
                    }
                    .fixedSize()

                    if let current = coordinator.frontmostApp,
                       current.isRegularApp,
                       current.bundleIdentifier != Bundle.main.bundleIdentifier {
                        Button(String(localized: "Add \"\(current.name)\"")) {
                            coordinator.addExcludedBundleID(current.bundleIdentifier, undoManager: undoManager)
                            refreshRunningAppCandidates()
                        }
                        .disabled(coordinator.configuration.excludedBundleIDs.contains(current.bundleIdentifier))
                    }

                    Spacer()
                }

                if showManualBundleIDEntry {
                    HStack(spacing: 8) {
                        TextField(
                            "Bundle ID",
                            text: $customBundleID,
                            prompt: Text("For example, com.adobe.Photoshop")
                        )
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .focused($isBundleIDFieldFocused)
                        .accessibilityLabel("Bundle ID")
                        .onSubmit {
                            submitManualBundleID()
                        }
                        .onExitCommand {
                            cancelManualBundleID()
                        }

                        Button("Add") {
                            submitManualBundleID()
                        }
                        .disabled(customBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Button("Cancel", role: .cancel) {
                            cancelManualBundleID()
                        }
                    }
                }

                if coordinator.configuration.excludedBundleIDs.isEmpty {
                    Text("No excluded apps yet. Edge gestures stay active in all apps.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(coordinator.configuration.excludedBundleIDs, id: \.self) { bundleID in
                        let appName = coordinator.displayName(forExcludedBundleID: bundleID)
                        HStack(spacing: 10) {
                            if let icon = coordinator.appIcon(forExcludedBundleID: bundleID) {
                                Image(nsImage: icon)
                                    .resizable()
                                    .frame(width: 20, height: 20)
                                    .accessibilityHidden(true)
                            } else {
                                Image(systemName: "app.dashed")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20, height: 20)
                                    .accessibilityHidden(true)
                            }

                            VStack(alignment: .leading, spacing: 1) {
                                Text(appName)
                                    .font(.callout)
                                if appName != bundleID {
                                    Text(bundleID)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            Spacer()
                            Button(role: .destructive) {
                                coordinator.removeExcludedBundleID(bundleID, undoManager: undoManager)
                                refreshRunningAppCandidates()
                            } label: {
                                Image(systemName: "trash")
                                    .frame(width: 28, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .help(String(localized: "Remove \(appName)"))
                            .accessibilityLabel(String(localized: "Remove \(appName)"))
                        }
                    }
                }
            } header: {
                Text("Auto-Pause in These Apps")
            } footer: {
                Text("EdgePad pauses automatically when switching to an excluded app and resumes immediately when you leave it.")
            }

            Section("Utilities") {
                LabeledContent {
                    Menu(coordinator.isKeepAwakeActive ? String(localized: "Active") : String(localized: "Turn On")) {
                        ForEach(KeepAwakeDuration.allCases) { preset in
                            Button {
                                coordinator.activateKeepAwake(duration: preset)
                            } label: {
                                if coordinator.isKeepAwakeActive && coordinator.activeKeepAwakeDuration == preset {
                                    Label(preset.localizedTitle, systemImage: "checkmark")
                                } else {
                                    Text(preset.localizedTitle)
                                }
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
                    .accessibilityLabel("Keep Awake")
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keep Awake")
                        if let expiry = coordinator.keepAwakeExpiryDate {
                            Label {
                                Text("Keeping display awake until \(expiry, style: .time)")
                                    .font(.caption.monospacedDigit())
                            } icon: {
                                Image(systemName: "cup.and.saucer.fill")
                                    .font(.caption)
                            }
                            .foregroundStyle(.teal)
                        } else if coordinator.isKeepAwakeActive {
                            Label("Keeping display awake indefinitely", systemImage: "cup.and.saucer.fill")
                                .font(.caption)
                                .foregroundStyle(.teal)
                        } else {
                            Text("Temporarily prevent display sleep; also available from the menu bar.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                LabeledContent {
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
                    .monospacedDigit()
                    .buttonStyle(.bordered)
                    .accessibilityLabel(CornerAction.startCleanMode.localizedTitle)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(CornerAction.startCleanMode.localizedTitle)
                        Text("Temporarily blocks keyboard and trackpad input. Press Esc 3× or ⌘⌥Q to unlock.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("System & Status") {
                Toggle(isOn: $coordinator.launchAtLogin) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Launch Silently at Login")
                        if let warning = coordinator.loginItemStatusWarning {
                            HStack(spacing: 8) {
                                Label(warning, systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                if coordinator.loginItemRequiresApproval {
                                    Button("Open Settings") {
                                        coordinator.openLoginItemsSettings()
                                    }
                                    .controlSize(.mini)
                                }
                            }
                        }
                    }
                }

                LabeledContent("Hardware & Gesture Diagnostics") {
                    Button("Inspect…") {
                        showDiagnosticsSheet = true
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Inspect Hardware & Gesture Diagnostics")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            refreshRunningAppCandidates()
        }
        .onChange(of: coordinator.frontmostApp) { _, _ in
            refreshRunningAppCandidates()
        }
    }

    private func refreshRunningAppCandidates() {
        runningAppCandidates = coordinator.runningAppExclusionCandidates()
    }

    private func submitManualBundleID() {
        let trimmed = customBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        coordinator.addExcludedBundleID(trimmed, undoManager: undoManager)
        customBundleID = ""
        showManualBundleIDEntry = false
        isBundleIDFieldFocused = false
        refreshRunningAppCandidates()
    }

    private func cancelManualBundleID() {
        customBundleID = ""
        showManualBundleIDEntry = false
        isBundleIDFieldFocused = false
    }
}

#Preview("Utilities & Exclusions") {
    UtilitiesAndExclusionsView(
        coordinator: EdgePadCoordinator(),
        showDiagnosticsSheet: .constant(false)
    )
    .frame(width: 600, height: 560)
}
