import SwiftUI

struct HUDPayload: Equatable, Sendable {
    enum Style: Equatable, Sendable {
        case meter(value: Double, isMuted: Bool)
        case badge(subtitle: String)
    }

    let id: UUID
    let symbolName: String
    let title: String
    let accentColorName: String
    let style: Style

    init(
        id: UUID = UUID(),
        symbolName: String,
        title: String,
        accentColorName: String = "accent",
        style: Style
    ) {
        self.id = id
        self.symbolName = symbolName
        self.title = title
        self.accentColorName = accentColorName
        self.style = style
    }
}

struct PillHUDView: View {
    let payload: HUDPayload
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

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
                .contentTransition(.symbolEffect(.replace))

            switch payload.style {
            case .meter(let value, let isMuted):
                meterContent(value: value, isMuted: isMuted)
            case .badge(let subtitle):
                badgeContent(subtitle: subtitle)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(minWidth: 236, maxWidth: 300, minHeight: 46)
        .modifier(HUDGlassSurfaceModifier(reduceTransparency: reduceTransparency || colorSchemeContrast == .increased))
        .padding(8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        switch payload.style {
        case .meter(let value, let isMuted):
            let pct = Int(((value.isFinite ? min(max(value, 0), 1) : 0) * 100).rounded())
            return isMuted
                ? String(localized: "\(payload.title), Muted")
                : String(localized: "\(payload.title), \(pct)%")
        case .badge(let subtitle):
            return subtitle.isEmpty ? payload.title : "\(payload.title), \(subtitle)"
        }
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

        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(payload.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(isMuted ? String(localized: "Muted") : "\(Int((clamped * 100).rounded()))%")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.primary)
            }

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.primary.opacity(0.14))
                    .frame(height: 6)

                Capsule()
                    .fill(accentColor)
                    .frame(width: max(6, 152 * displayed), height: 6)
                    .opacity(displayed > 0.005 ? 1 : 0)
            }
            .frame(width: 152, height: 6, alignment: .leading)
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
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        Spacer(minLength: 4)
    }
}

private struct HUDGlassSurfaceModifier: ViewModifier {
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(.regularMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(.primary.opacity(0.16), lineWidth: 1)
                )
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                content
                    .glassEffect(.regular, in: .capsule)
            } else {
                content
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(.primary.opacity(0.14), lineWidth: 1)
                    )
            }
            #else
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(.primary.opacity(0.14), lineWidth: 1)
                )
            #endif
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
