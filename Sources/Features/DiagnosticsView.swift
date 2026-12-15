import EdgePadCore
import SwiftUI

struct DiagnosticsView: View {
    @Bindable var coordinator: EdgePadCoordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("触控板识别") {
                    LabeledContent("监测状态", value: coordinator.monitorStatusMessage)
                    LabeledContent("已处理触控帧", value: "\(coordinator.totalFramesProcessed)")

                    if coordinator.detectedTrackpads.isEmpty {
                        Text("未发现可用的触控板设备。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(coordinator.detectedTrackpads) { pad in
                            LabeledContent(pad.isBuiltIn ? "内建触控板" : "外接妙控板") {
                                Text(
                                    "\(pad.widthMillimeters.formatted(.number.precision(.fractionLength(1)))) × \(pad.heightMillimeters.formatted(.number.precision(.fractionLength(1)))) mm"
                                )
                                .font(.callout.monospacedDigit())
                            }
                        }
                    }

                    if !coordinator.ignoredSensors.isEmpty {
                        ForEach(coordinator.ignoredSensors) { sensor in
                            LabeledContent("已自动忽略非触控板区域") {
                                Text(
                                    "\(sensor.widthMillimeters.formatted(.number.precision(.fractionLength(1)))) × \(sensor.heightMillimeters.formatted(.number.precision(.fractionLength(1)))) mm"
                                )
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("权限与系统控制") {
                    LabeledContent("辅助功能权限") {
                        HStack(spacing: 8) {
                            Text(coordinator.isAccessibilityGranted ? "已授权" : "未授权")
                                .foregroundStyle(coordinator.isAccessibilityGranted ? .green : .orange)
                            if !coordinator.isAccessibilityGranted {
                                Button("前往设置") {
                                    coordinator.openAccessibilitySettings()
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                    LabeledContent("防鼠标乱飘拦截", value: coordinator.isEventTapActive ? "已启用" : "未启用")
                    LabeledContent("音频输出", value: "\(coordinator.audioStatus.deviceName)（\(Int((coordinator.audioStatus.volume * 100).rounded()))%\(coordinator.audioStatus.isMuted ? " · 静音" : "")）")
                    LabeledContent("屏幕亮度", value: "\(coordinator.brightnessStatus.backendDescription)（\(Int((coordinator.brightnessStatus.brightness * 100).rounded()))%）")
                }

                Section {
                    if coordinator.recentEvents.isEmpty {
                        Text("暂无触发记录。")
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
                        Text("最近触发记录（最多 30 条）")
                        Spacer()
                        if !coordinator.recentEvents.isEmpty {
                            Button("清空") {
                                coordinator.clearLogs()
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("硬件与触发记录")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    #if compiler(>=6.2)
                    if #available(macOS 26.0, *) {
                        Button(role: .close) {
                            dismiss()
                        }
                    } else {
                        Button("关闭") {
                            dismiss()
                        }
                    }
                    #else
                    Button("关闭") {
                        dismiss()
                    }
                    #endif
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        coordinator.refreshHardwareAndStatus()
                    } label: {
                        Label("重新检测", systemImage: "arrow.clockwise")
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
