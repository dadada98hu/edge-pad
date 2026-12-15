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
                            Section("正在运行") {
                                ForEach(running, id: \.bundleIdentifier) { app in
                                    Button(app.name) {
                                        coordinator.addExcludedBundleID(app.bundleIdentifier)
                                    }
                                }
                            }
                        }

                        Section("常见全屏与创作软件") {
                            ForEach(quickExcludePresets, id: \.bundleID) { preset in
                                Button(preset.name) {
                                    coordinator.addExcludedBundleID(preset.bundleID)
                                }
                                .disabled(coordinator.configuration.excludedBundleIDs.contains(preset.bundleID))
                            }
                        }

                        Divider()

                        Button("手动输入应用标识…") {
                            showManualBundleIDEntry.toggle()
                        }
                    } label: {
                        Label("添加应用", systemImage: "plus")
                    }
                    .fixedSize()

                    if let current = coordinator.frontmostApp,
                       current.isRegularApp,
                       current.bundleIdentifier != Bundle.main.bundleIdentifier {
                        Button("加入「\(current.name)」") {
                            coordinator.addExcludedBundleID(current.bundleIdentifier)
                        }
                        .disabled(coordinator.configuration.excludedBundleIDs.contains(current.bundleIdentifier))
                    }

                    Spacer()
                }

                if showManualBundleIDEntry {
                    HStack(spacing: 8) {
                        TextField("例如 com.adobe.Photoshop", text: $customBundleID)
                            .textFieldStyle(.roundedBorder)
                        Button("添加") {
                            coordinator.addExcludedBundleID(customBundleID)
                            customBundleID = ""
                            showManualBundleIDEntry = false
                        }
                        .disabled(customBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if coordinator.configuration.excludedBundleIDs.isEmpty {
                    Text("暂未排除任何应用，边缘手势在所有软件内均保持开启。")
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
                            .accessibilityLabel("移除 \(coordinator.displayName(forExcludedBundleID: bundleID))")
                        }
                    }
                }
            } header: {
                Text("在这些应用内自动暂停")
            } footer: {
                Text("切换到排除列表中的应用时，触边将自动暂停响应并在切回后立即恢复。")
            }

            Section("轻工具") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("防休眠")
                        if let expiry = coordinator.keepAwakeExpiryDate {
                            Text("保持屏幕常亮至 \(expiry, style: .time)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.teal)
                        } else if coordinator.isKeepAwakeActive {
                            Text("持续保持屏幕唤醒")
                                .font(.caption)
                                .foregroundStyle(.teal)
                        } else {
                            Text("临时阻止 Mac 息屏，也可在顶部菜单栏随时切换")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Menu(coordinator.isKeepAwakeActive ? "已开启" : "开启") {
                        ForEach(KeepAwakeDuration.allCases) { preset in
                            Button(preset.localizedTitle) {
                                coordinator.activateKeepAwake(duration: preset)
                            }
                        }
                        if coordinator.isKeepAwakeActive {
                            Divider()
                            Button("立即关闭", role: .destructive) {
                                coordinator.deactivateKeepAwake()
                            }
                        }
                    }
                    .fixedSize()
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("键鼠擦拭锁")
                        Text("临时锁定键盘与触控板，支持连按 3 次 Esc 或 ⌘⌥Q 解锁。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(coordinator.isCleanModeActive ? "解锁 (\(coordinator.cleanModeRemainingSeconds)s)" : "锁定 60 秒") {
                        if coordinator.isCleanModeActive {
                            coordinator.stopCleanMode(showHUD: true)
                        } else {
                            coordinator.startCleanMode(durationSeconds: 60)
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }

            Section("系统与状态") {
                Toggle(
                    isOn: Binding(
                        get: { coordinator.isLoginItemEnabled },
                        set: { coordinator.setLoginItemEnabled($0) }
                    )
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("登录 macOS 时静默启动")
                        if coordinator.loginItemStatusDescription != "已开启",
                           coordinator.loginItemStatusDescription != "未开启",
                           !coordinator.loginItemStatusDescription.isEmpty {
                            Text(coordinator.loginItemStatusDescription)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }

                HStack {
                    Text("设备识别与触发记录")
                    Spacer()
                    Button("查看详情…") {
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
