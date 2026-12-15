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
                        Toggle("启用触控板边缘手势", isOn: $coordinator.configuration.isEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .accessibilityLabel("启用触控板边缘手势")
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
                            Text("开启「辅助功能」防止滑动时光标乱飘")
                                .font(.callout.weight(.medium))
                            Text("授权后可在边缘滑动时定住鼠标指针，并支持键鼠擦拭锁。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button("前往授权") {
                            coordinator.requestAccessibilityPermission()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("边缘与角落") {
                Picker("左边缘上下滑", selection: $coordinator.configuration.leftEdge.action) {
                    ForEach(EdgeSlideAction.allCases) { action in
                        Label(action.localizedTitle, systemImage: action.symbolName).tag(action)
                    }
                }

                Picker("右边缘上下滑", selection: $coordinator.configuration.rightEdge.action) {
                    ForEach(EdgeSlideAction.allCases) { action in
                        Label(action.localizedTitle, systemImage: action.symbolName).tag(action)
                    }
                }

                cornerConfigRow(title: "左上角", binding: $coordinator.configuration.topLeftCorner)
                cornerConfigRow(title: "右上角", binding: $coordinator.configuration.topRightCorner)

                Toggle("三指轻点模拟鼠标中键", isOn: $coordinator.configuration.threeFingerMiddleClickEnabled)
            }

            Section {
                DisclosureGroup("微调手感与高级选项", isExpanded: $showAdvancedTuning) {
                    cornerConfigRow(title: "左下角", binding: $coordinator.configuration.bottomLeftCorner)
                    cornerConfigRow(title: "右下角", binding: $coordinator.configuration.bottomRightCorner)

                    if coordinator.configuration.leftEdge.action != .disabled {
                        edgeAdvancedRows(title: "左边缘", binding: $coordinator.configuration.leftEdge)
                    }
                    if coordinator.configuration.rightEdge.action != .disabled {
                        edgeAdvancedRows(title: "右边缘", binding: $coordinator.configuration.rightEdge)
                    }

                    sliderRow(
                        title: "边缘感应宽度",
                        value: $coordinator.configuration.edgeZoneWidth,
                        range: 0.06...0.20,
                        formatted: coordinator.configuration.edgeZoneWidth.formatted(.percent.precision(.fractionLength(0)))
                    )
                    sliderRow(
                        title: "角落区域宽度",
                        value: $coordinator.configuration.cornerWidth,
                        range: 0.10...0.24,
                        formatted: coordinator.configuration.cornerWidth.formatted(.percent.precision(.fractionLength(0)))
                    )
                    sliderRow(
                        title: "角落区域高度",
                        value: $coordinator.configuration.cornerHeight,
                        range: 0.14...0.30,
                        formatted: coordinator.configuration.cornerHeight.formatted(.percent.precision(.fractionLength(0)))
                    )
                    sliderRow(
                        title: "滑动起手防误触阈值",
                        value: $coordinator.configuration.activationDeadzone,
                        range: 0.012...0.060,
                        formatted: coordinator.configuration.activationDeadzone.formatted(.percent.precision(.fractionLength(1)))
                    )
                    sliderRow(
                        title: "手掌误触面积过滤",
                        value: $coordinator.configuration.maxPalmSize,
                        range: 1.5...5.0,
                        formatted: coordinator.configuration.maxPalmSize.formatted(.number.precision(.fractionLength(1)))
                    )

                    Toggle("边缘滑动时定住鼠标指针", isOn: $coordinator.configuration.freezeCursorDuringEdgeSlide)
                    Toggle("触控板细腻刻度触感", isOn: $coordinator.configuration.hapticFeedbackEnabled)
                    Toggle("显示顶部悬浮胶囊提示", isOn: $coordinator.configuration.showFloatingHUD)

                    if coordinator.configuration.showFloatingHUD {
                        sliderRow(
                            title: "浮层停留时长",
                            value: $coordinator.configuration.hudAutoHideDelay,
                            range: 0.5...3.0,
                            formatted: "\(coordinator.configuration.hudAutoHideDelay.formatted(.number.precision(.fractionLength(1)))) 秒"
                        )
                    }

                    HStack {
                        Spacer()
                        Button("恢复默认设置", role: .destructive) {
                            coordinator.resetConfigurationToDefaults()
                        }
                        .controlSize(.small)
                    }
                    .padding(.top, 4)
                }
            } footer: {
                Text("系统默认参数已适配常见使用习惯；需要调整角落、灵敏度或防误触边界时可展开微调。")
            }
        }
        .formStyle(.grouped)
        .onAppear { coordinator.setVisualizerVisible(true) }
        .onDisappear { coordinator.setVisualizerVisible(false) }
    }

    private var statusSummaryText: String {
        if !coordinator.configuration.isEnabled {
            return "全局边缘手势已暂停"
        }
        if coordinator.isPausedByExcludedApp, let app = coordinator.frontmostApp {
            return "当前为「\(app.name)」，已自动让权"
        }
        if coordinator.detectedTrackpads.isEmpty {
            return coordinator.monitorStatusMessage
        }
        return "触控板手势运行中 · 可直接在触控板边缘试滑"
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
            title: "\(title)灵敏度",
            value: binding.sensitivity,
            range: 0.4...3.0,
            formatted: "\(binding.wrappedValue.sensitivity.formatted(.number.precision(.fractionLength(2))))×"
        )
        Toggle("\(title)反转滑动方向", isOn: binding.inverted)
    }

    @ViewBuilder
    private func cornerConfigRow(title: String, binding: Binding<CornerBinding>) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer()
            Picker("触发方式", selection: binding.trigger) {
                ForEach(CornerTriggerMode.allCases) { mode in
                    Text(mode.localizedTitle).tag(mode)
                }
            }
            .labelsHidden()
            .fixedSize()

            Picker("执行动作", selection: binding.action) {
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
