import EdgePadCore
import SwiftUI

struct TrackpadVisualizerView: View {
    let configuration: EdgePadConfiguration
    let liveTouches: [TouchSample]
    let currentPhase: EnginePhase
    let activeZone: TrackpadZone?
    var compact: Bool = false
    var onPreviewEdge: ((EdgeSide) -> Void)? = nil

    private let outerRadius: CGFloat = 16
    private let cornerInset: CGFloat = 4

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
                        .fill(.quaternary.opacity(0.45))
                        .overlay(
                            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                                .strokeBorder(.primary.opacity(0.14), lineWidth: 1)
                        )

                    if configuration.leftEdge.action != .disabled {
                        let isLit = activeZone == .edge(.left)
                        edgeRail(
                            side: .left,
                            action: configuration.leftEdge.action,
                            isLit: isLit,
                            color: color(for: configuration.leftEdge.action),
                            isLeading: true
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
                            isLeading: false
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
                                .foregroundStyle(activeZone == nil ? AnyShapeStyle(.secondary) : phaseCenterStyle)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.horizontal, edgeW + 16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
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
                                .overlay(
                                    Circle()
                                        .strokeBorder(.white.opacity(0.88), lineWidth: 1.5)
                                )
                        }
                        .position(x: px, y: py)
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
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "Live trackpad visualizer, current state: \(currentPhase.localizedLabel)"))
    }

    @ViewBuilder
    private func edgeRail(side: EdgeSide, action: EdgeSlideAction, isLit: Bool, color: Color, isLeading: Bool) -> some View {
        let content = ZStack {
            Rectangle()
                .fill(color.opacity(isLit ? 0.34 : 0.14))
            VStack(spacing: 4) {
                Image(systemName: action.symbolName)
                    .font(.caption.weight(.semibold))
                if !compact {
                    Text(shortLabel(for: action))
                        .font(.caption2.weight(.semibold))
                }
            }
            .foregroundStyle(color)
        }
        .overlay(alignment: isLeading ? .trailing : .leading) {
            Rectangle()
                .fill(color.opacity(isLit ? 0.85 : 0.32))
                .frame(width: isLit ? 2 : 1)
        }

        if let onPreviewEdge, action == .brightness || action == .volume {
            Button {
                onPreviewEdge(side)
            } label: {
                content
            }
            .buttonStyle(.plain)
            .help(String(localized: "Click to preview \(action.localizedTitle) HUD"))
            .accessibilityLabel(String(localized: "Preview \(side.localizedTitle) \(action.localizedTitle) HUD"))
        } else {
            content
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
            ZStack {
                RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                    .fill(isLit ? Color.accentColor.opacity(0.32) : Color.primary.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                            .strokeBorder(
                                isLit ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.18),
                                lineWidth: isLit ? 1.5 : 1
                            )
                    )
                VStack(spacing: 2) {
                    Image(systemName: binding.action.symbolName)
                        .font(.caption.weight(.semibold))
                    if !compact {
                        Text(binding.trigger == .doubleTap ? String(localized: "2× Tap") : String(localized: "1× Tap"))
                            .font(.caption2.weight(.semibold))
                    }
                }
                .foregroundStyle(.primary)
            }
            .frame(width: max(size.width - cornerInset * 2, 24), height: max(size.height - cornerInset * 2, 24))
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
            return String(localized: "Normal cursor movement (passed through)")
        case .idle:
            return String(localized: "Slide the left edge for brightness, right edge for volume")
        }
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
        case .edgeActive: return AnyShapeStyle(Color.accentColor)
        case .edgeArmed, .cornerCandidate, .threeFingerCandidate: return AnyShapeStyle(Color.orange)
        case .idle, .disarmed: return AnyShapeStyle(.tertiary)
        }
    }

    private func color(for action: EdgeSlideAction) -> Color {
        switch action {
        case .brightness: return .orange
        case .volume: return .blue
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
        case .idle, .disarmed: return .secondary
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
