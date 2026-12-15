import AppKit
import EdgePadCore
import SwiftUI

private struct TrackpadZoneButtonStyle: ButtonStyle {
    let highlightColor: Color
    let cornerRadius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.06 : 0)
            .overlay {
                if configuration.isPressed {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(highlightColor.opacity(0.18))
                }
            }
    }
}

struct TrackpadVisualizerView: View {
    let configuration: EdgePadConfiguration
    let liveTouches: [TouchSample]
    let currentPhase: EnginePhase
    let activeZone: TrackpadZone?
    var compact: Bool = false
    var onPreviewEdge: ((EdgeSide) -> Void)? = nil
    var onPreviewCorner: ((CornerPosition, CornerAction) -> Void)? = nil

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private let outerRadius: CGFloat = 16
    private let cornerInset: CGFloat = 4

    private var increasedContrast: Bool {
        colorSchemeContrast == .increased
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            GeometryReader { proxy in
                let width = proxy.size.width
                let height = proxy.size.height
                let edgeW = width * configuration.edgeZoneWidth
                let cornerW = width * configuration.cornerWidth
                let cornerH = height * configuration.cornerHeight

                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                        .fill(reduceTransparency || increasedContrast
                              ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor))
                              : AnyShapeStyle(.quaternary.opacity(0.45)))
                        .overlay {
                            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                                .strokeBorder(
                                    .primary.opacity(increasedContrast ? 0.42 : 0.16),
                                    lineWidth: increasedContrast ? 1.5 : 1
                                )
                        }
                        .accessibilityHidden(true)

                    if configuration.leftEdge.action != .disabled {
                        let isLit = activeZone == .edge(.left)
                        edgeRail(
                            side: .left,
                            action: configuration.leftEdge.action,
                            isLit: isLit,
                            color: color(for: configuration.leftEdge.action),
                            isLeading: true,
                            railWidth: edgeW
                        )
                        .frame(width: edgeW, height: height)
                    }

                    if configuration.rightEdge.action != .disabled {
                        let isLit = activeZone == .edge(.right)
                        edgeRail(
                            side: .right,
                            action: configuration.rightEdge.action,
                            isLit: isLit,
                            color: color(for: configuration.rightEdge.action),
                            isLeading: false,
                            railWidth: edgeW
                        )
                        .frame(width: edgeW, height: height)
                        .offset(x: width - edgeW, y: 0)
                    }

                    cornerOverlay(
                        corner: .upperLeading,
                        binding: configuration.topLeftCorner,
                        size: CGSize(width: cornerW, height: cornerH),
                        offset: CGPoint(x: 0, y: 0)
                    )
                    cornerOverlay(
                        corner: .upperTrailing,
                        binding: configuration.topRightCorner,
                        size: CGSize(width: cornerW, height: cornerH),
                        offset: CGPoint(x: width - cornerW, y: 0)
                    )
                    cornerOverlay(
                        corner: .lowerLeading,
                        binding: configuration.bottomLeftCorner,
                        size: CGSize(width: cornerW, height: cornerH),
                        offset: CGPoint(x: 0, y: height - cornerH)
                    )
                    cornerOverlay(
                        corner: .lowerTrailing,
                        binding: configuration.bottomRightCorner,
                        size: CGSize(width: cornerW, height: cornerH),
                        offset: CGPoint(x: width - cornerW, y: height - cornerH)
                    )

                    if !compact {
                        VStack(spacing: 5) {
                            Image(systemName: phaseCenterSymbol)
                                .font(.title3)
                                .foregroundStyle(phaseCenterStyle)
                            Text(liveHintText)
                                .font(.caption)
                                .foregroundStyle(activeZone == nil
                                                 ? AnyShapeStyle(increasedContrast ? .primary : .secondary)
                                                 : phaseCenterStyle)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.horizontal, edgeW + 16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }

                    ForEach(liveTouches) { touch in
                        let px = min(max(touch.x, 0), 1) * width
                        let py = (1.0 - min(max(touch.y, 0), 1)) * height
                        let isPalm = touch.size > configuration.maxPalmSize
                        let dotDiameter = min(max(CGFloat(touch.size) * 16, 16), 42)

                        ZStack {
                            Circle()
                                .fill((isPalm ? Color.red : Color.accentColor).opacity(0.24))
                                .frame(width: dotDiameter + 10, height: dotDiameter + 10)
                            Circle()
                                .fill(isPalm ? Color.red : Color.accentColor)
                                .frame(width: dotDiameter, height: dotDiameter)
                                .overlay {
                                    if isPalm {
                                        Circle()
                                            .strokeBorder(
                                                .white.opacity(0.95),
                                                style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])
                                            )
                                    } else {
                                        Circle()
                                            .strokeBorder(.white.opacity(0.88), lineWidth: 1.5)
                                    }
                                }
                            if isPalm {
                                Image(systemName: "hand.raised.fill")
                                    .font(.system(size: max(10, dotDiameter * 0.45), weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .position(x: px, y: py)
                        .accessibilityHidden(true)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: outerRadius, style: .continuous))
            }
            .aspectRatio(1.70, contentMode: .fit)
            .frame(maxHeight: compact ? 140 : 172)
            .frame(maxWidth: .infinity, alignment: .center)

            HStack(spacing: 12) {
                Label(currentPhase.localizedLabel, systemImage: phaseSymbol)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(phaseColor)
                Spacer()
                Text("Touches \(liveTouches.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(increasedContrast ? .primary : .secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(String(localized: "Live trackpad visualizer, current state: \(currentPhase.localizedLabel)"))
            .accessibilityValue(String(localized: "Touches \(liveTouches.count)"))
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func edgeRail(
        side: EdgeSide,
        action: EdgeSlideAction,
        isLit: Bool,
        color: Color,
        isLeading: Bool,
        railWidth: CGFloat
    ) -> some View {
        let showText = !compact && railWidth >= 42
        let content = ZStack {
            Rectangle()
                .fill(color.opacity(isLit ? 0.34 : (increasedContrast ? 0.22 : 0.14)))
            VStack(spacing: 4) {
                Image(systemName: action.symbolName)
                    .font(.caption.weight(.semibold))
                if showText {
                    Text(shortLabel(for: action))
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .foregroundStyle(color)
            .padding(.horizontal, 2)
        }
        .overlay(alignment: isLeading ? .trailing : .leading) {
            Rectangle()
                .fill(color.opacity(isLit ? 0.88 : (increasedContrast ? 0.55 : 0.32)))
                .frame(width: isLit ? 2 : 1)
        }

        if let onPreviewEdge, action == .brightness || action == .volume {
            Button {
                onPreviewEdge(side)
            } label: {
                content
            }
            .buttonStyle(TrackpadZoneButtonStyle(highlightColor: color, cornerRadius: 0))
            .help(String(localized: "Click to preview \(action.localizedTitle) HUD"))
            .accessibilityLabel(String(localized: "Preview \(side.localizedTitle) \(action.localizedTitle) HUD"))
            .accessibilityHint(String(localized: "Shows the floating HUD preview without changing system settings."))
        } else {
            content
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func cornerOverlay(
        corner: CornerPosition,
        binding: CornerBinding,
        size: CGSize,
        offset: CGPoint
    ) -> some View {
        if binding.isActive {
            let isLit = activeZone == .corner(corner)
            let innerRadius = max(outerRadius - cornerInset, 6)
            let boxW = max(size.width - cornerInset * 2, 24)
            let boxH = max(size.height - cornerInset * 2, 24)
            let showTapText = !compact && boxW >= 54 && boxH >= 36

            let tile = ZStack {
                if reduceTransparency || increasedContrast {
                    RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor))
                } else {
                    RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                        .fill(.regularMaterial)
                }
                RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                    .fill(isLit ? Color.accentColor.opacity(0.32) : Color.primary.opacity(0.06))
                    .overlay {
                        RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                            .strokeBorder(
                                isLit
                                    ? Color.accentColor.opacity(0.90)
                                    : Color.primary.opacity(increasedContrast ? 0.42 : 0.18),
                                lineWidth: isLit || increasedContrast ? 1.5 : 1
                            )
                    }
                VStack(spacing: 2) {
                    Image(systemName: binding.action.symbolName)
                        .font(.caption.weight(.semibold))
                    if showTapText {
                        Text(binding.trigger == .doubleTap ? String(localized: "2× Tap") : String(localized: "1× Tap"))
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 2)
            }
            .frame(width: boxW, height: boxH)

            Group {
                if let onPreviewCorner {
                    Button {
                        onPreviewCorner(corner, binding.action)
                    } label: {
                        tile
                    }
                    .buttonStyle(TrackpadZoneButtonStyle(highlightColor: .accentColor, cornerRadius: innerRadius))
                    .help(String(localized: "Click to preview \(binding.action.localizedTitle) HUD"))
                    .accessibilityLabel(String(localized: "\(corner.localizedTitle), \(binding.trigger.localizedTitle), \(binding.action.localizedTitle)"))
                    .accessibilityHint(String(localized: "Shows a non-destructive HUD preview for this corner action."))
                } else {
                    tile
                        .accessibilityHidden(true)
                }
            }
            .offset(x: offset.x + cornerInset, y: offset.y + cornerInset)
        }
    }

    private var liveHintText: String {
        switch currentPhase {
        case .edgeActive(let side, _, let action):
            return String(localized: "Adjusting \(action.localizedTitle) on \(side.localizedTitle)")
        case .edgeArmed(let side, _):
            return String(localized: "Resting on \(side.localizedTitle) — slide up or down")
        case .cornerCandidate(let corner, _):
            return String(localized: "\(corner.localizedTitle) touched")
        case .threeFingerCandidate:
            return String(localized: "Detecting 3-finger tap")
        case .disarmed:
            return String(localized: "Normal pointer movement (passed through)")
        case .idle:
            return dynamicIdleHint
        }
    }

    private var dynamicIdleHint: String {
        let left = configuration.leftEdge.action
        let right = configuration.rightEdge.action
        if left == .brightness && right == .volume {
            return String(localized: "Slide the left edge for brightness, right edge for volume")
        }
        if left == .disabled && right == .disabled {
            return String(localized: "Enable an edge or corner action below to try live gestures")
        }
        return String(localized: "Slide an active edge band or click it to preview the HUD")
    }

    private var phaseCenterSymbol: String {
        switch currentPhase {
        case .edgeActive:
            return "checkmark.circle.fill"
        case .edgeArmed, .cornerCandidate, .threeFingerCandidate:
            return "hand.draw.fill"
        case .idle, .disarmed:
            return "hand.point.up.left.fill"
        }
    }

    private var phaseCenterStyle: AnyShapeStyle {
        switch currentPhase {
        case .edgeActive:
            return AnyShapeStyle(Color.accentColor)
        case .edgeArmed, .cornerCandidate, .threeFingerCandidate:
            return AnyShapeStyle(Color.orange)
        case .idle, .disarmed:
            return AnyShapeStyle(increasedContrast || differentiateWithoutColor ? .secondary : .tertiary)
        }
    }

    private func color(for action: EdgeSlideAction) -> Color {
        switch action {
        case .brightness: return .orange
        case .volume: return .accentColor
        case .scroll: return .teal
        case .disabled: return .secondary
        }
    }

    private func shortLabel(for action: EdgeSlideAction) -> String {
        switch action {
        case .brightness: return String(localized: "Bright")
        case .volume: return String(localized: "Vol")
        case .scroll: return String(localized: "Scroll")
        case .disabled: return ""
        }
    }

    private var phaseSymbol: String {
        switch currentPhase {
        case .idle: return "circle.dotted"
        case .edgeArmed, .cornerCandidate, .threeFingerCandidate: return "hand.tap.fill"
        case .edgeActive: return "slider.vertical.3"
        case .disarmed: return "cursorarrow"
        }
    }

    private var phaseColor: Color {
        switch currentPhase {
        case .edgeActive: return .accentColor
        case .edgeArmed, .cornerCandidate, .threeFingerCandidate: return .orange
        case .idle, .disarmed: return increasedContrast ? .primary : .secondary
        }
    }
}

#Preview("Trackpad Visualizer") {
    TrackpadVisualizerView(
        configuration: .default,
        liveTouches: [TouchSample(id: 1, x: 0.95, y: 0.62, size: 1.0, phase: .touching, timestamp: 0)],
        currentPhase: .edgeActive(side: .right, touchID: 1, action: .volume),
        activeZone: .edge(.right)
    )
    .padding()
    .frame(width: 460)
}
