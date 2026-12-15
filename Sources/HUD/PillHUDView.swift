import AppKit
import SwiftUI

struct HUDPayload: Equatable, Sendable {
    enum Style: Equatable, Sendable {
        case meter(value: Double, isMuted: Bool)
        case badge(subtitle: String)
    }

    let symbolName: String
    let title: String
    let accentColorName: String
    let style: Style

    init(
        symbolName: String,
        title: String,
        accentColorName: String = "accent",
        style: Style
    ) {
        self.symbolName = symbolName
        self.title = title
        self.accentColorName = accentColorName
        self.style = style
    }

    var accessibilitySummary: String {
        switch style {
        case .meter(let value, let isMuted):
            let clamped = value.isFinite ? min(max(value, 0), 1) : 0
            let pctString = clamped.formatted(.percent.precision(.fractionLength(0)))
            return isMuted
                ? String(localized: "\(title), Muted")
                : String(localized: "\(title), \(pctString)")
        case .badge(let subtitle):
            return subtitle.isEmpty
                ? title
                : String(localized: "\(title), \(subtitle)")
        }
    }
}

/// Unified adaptive surface for floating HUD and Clean Mode overlay panels:
/// - Reduce Transparency / Increase Contrast -> opaque window surface with stronger border
/// - macOS 26+ normal -> native Liquid Glass
/// - macOS 15 normal -> ultraThinMaterial fallback
struct AdaptiveGlassSurfaceModifier<SurfaceShape: InsettableShape>: ViewModifier {
    let shape: SurfaceShape
    let reduceTransparency: Bool
    let increasedContrast: Bool

    func body(content: Content) -> some View {
        if reduceTransparency || increasedContrast {
            content
                .background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay {
                    shape.strokeBorder(
                        .primary.opacity(increasedContrast ? 0.38 : 0.24),
                        lineWidth: increasedContrast ? 1.5 : 1
                    )
                }
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                content
                    .glassEffect(.regular, in: shape)
            } else {
                content
                    .background(.ultraThinMaterial, in: shape)
                    .overlay {
                        shape.strokeBorder(.primary.opacity(0.16), lineWidth: 1)
                    }
            }
            #else
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay {
                    shape.strokeBorder(.primary.opacity(0.16), lineWidth: 1)
                }
            #endif
        }
    }
}

struct PillHUDView: View {
    let payload: HUDPayload
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var increasedContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var accentColor: Color {
        switch payload.accentColorName {
        case "amber":
            return .orange
        case "teal":
            return .teal
        case "red":
            return .red
        default:
            return .accentColor
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: payload.symbolName)
                .font(.title3.weight(.semibold))
                .foregroundStyle(iconForeground)
                .frame(width: 24, height: 24)
                .modifier(SymbolReplaceTransitionModifier(reduceMotion: reduceMotion))
                .accessibilityHidden(true)

            switch payload.style {
            case .meter(let value, let isMuted):
                meterContent(value: value, isMuted: isMuted)
            case .badge(let subtitle):
                badgeContent(subtitle: subtitle)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(minWidth: 236, maxWidth: 360, minHeight: 46)
        .modifier(
            AdaptiveGlassSurfaceModifier(
                shape: Capsule(),
                reduceTransparency: reduceTransparency,
                increasedContrast: increasedContrast
            )
        )
        .padding(8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(payload.accessibilitySummary)
    }

    private var iconForeground: Color {
        if case .meter(_, true) = payload.style {
            return .secondary
        }
        return accentColor
    }

    @ViewBuilder
    private func meterContent(value: Double, isMuted: Bool) -> some View {
        let clamped = value.isFinite ? min(max(value, 0), 1) : 0
        let displayed = isMuted ? 0 : clamped
        let pctText = isMuted
            ? String(localized: "Muted")
            : clamped.formatted(.percent.precision(.fractionLength(0)))

        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(payload.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(increasedContrast || reduceTransparency ? .primary : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(pctText)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize()
                    .layoutPriority(1)
            }

            GeometryReader { geo in
                let trackWidth = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.primary.opacity(increasedContrast || reduceTransparency ? 0.28 : 0.14))
                        .frame(height: 6)

                    Capsule()
                        .fill(accentColor)
                        .frame(width: max(6, trackWidth * displayed), height: 6)
                        .opacity(displayed > 0.005 ? 1 : 0)
                }
            }
            .frame(minWidth: 152, maxWidth: .infinity, minHeight: 6, maxHeight: 6)
        }
    }

    @ViewBuilder
    private func badgeContent(subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(payload.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(increasedContrast || reduceTransparency ? .primary : .secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        Spacer(minLength: 4)
    }
}

private struct SymbolReplaceTransitionModifier: ViewModifier {
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        if reduceMotion {
            content.contentTransition(.identity)
        } else {
            content.contentTransition(.symbolEffect(.replace))
        }
    }
}

#Preview("Volume HUD") {
    PillHUDView(
        payload: HUDPayload(
            symbolName: "speaker.wave.2.fill",
            title: String(localized: "System Volume"),
            accentColorName: "accent",
            style: .meter(value: 0.68, isMuted: false)
        )
    )
    .padding()
}

#Preview("Brightness HUD") {
    PillHUDView(
        payload: HUDPayload(
            symbolName: "sun.max.fill",
            title: String(localized: "Display Brightness"),
            accentColorName: "amber",
            style: .meter(value: 0.45, isMuted: false)
        )
    )
    .padding()
}
