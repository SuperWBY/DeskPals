import AppKit
import DeskPalsCore
import SwiftUI

struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .active

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

struct HoverHighlightModifier: ViewModifier {
    let hoverColor: Color
    var cornerRadius: CGFloat = 8
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(isHovered ? hoverColor : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovered = hovering
                }
            }
    }
}

struct AppleIconButton: View {
    let systemName: String
    let tint: Color
    let hoverFill: Color
    var iconSize: CGFloat = 13
    /// Apple HIG minimum tappable size is 28×28 pt.
    var buttonSize: CGFloat = 28
    var helpText: String? = nil
    let action: () -> Void

    @State private var isHovered = false

    private var hitSize: CGFloat { max(28, buttonSize) }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundColor(tint)
                .frame(width: hitSize, height: hitSize)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(isHovered ? hoverFill : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .frame(minWidth: 28, minHeight: 28)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .help(helpText ?? "")
    }
}

struct ApplePillButton: View {
    let title: String
    var systemImage: String? = nil
    var textColor: Color
    var fill: Color
    var hoverFill: Color
    var horizontalPadding: CGFloat = 11
    var verticalPadding: CGFloat = 5
    var fontSize: CGFloat = 11.5
    var minHeight: CGFloat = 28
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: fontSize - 1, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: fontSize, weight: .semibold))
            }
            .foregroundColor(textColor)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(minHeight: max(28, minHeight))
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isHovered ? hoverFill : fill)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .frame(minHeight: 28)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}

struct AppleCollapsibleSection<Content: View>: View {
    let title: String
    var count: Int? = nil
    @Binding var isExpanded: Bool
    let palette: ThemePalette
    @ViewBuilder let content: () -> Content

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.snappy(duration: 0.22)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(palette.secondaryText)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 14)

                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(palette.primaryText)

                    if let count {
                        Text("\(count)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(palette.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(palette.selectedFill))
                    }

                    Spacer()

                    Text(isExpanded ? "收起" : "展开")
                        .font(.system(size: 10.5))
                        .foregroundColor(palette.secondaryText.opacity(isHovered ? 0.95 : 0.6))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isHovered ? palette.selectedFill : palette.selectedFill.opacity(0.45))
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }

            if isExpanded {
                content()
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

struct ThemePalette {
    var background: Color
    var cardBackground: Color
    var elevatedBackground: Color
    var selectedFill: Color
    var hoverFill: Color
    var border: Color
    var primaryText: Color
    var secondaryText: Color
    var accent: Color
    var success: Color
    var nsBackground: NSColor
    var nsBorder: NSColor

    static func preferredColorScheme(for mode: ThemeMode) -> ColorScheme? {
        switch mode {
        case .system: return nil
        case .warmPaper: return .light
        case .dark: return .dark
        }
    }

    static func nsAppearance(for mode: ThemeMode) -> NSAppearance? {
        switch mode {
        case .system: return nil
        case .warmPaper: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    static func resolve(_ mode: ThemeMode, systemAppearance: NSAppearance? = NSApp?.effectiveAppearance) -> ThemePalette {
        let isDark: Bool
        switch mode {
        case .warmPaper: isDark = false
        case .dark: isDark = true
        case .system:
            let match = systemAppearance?.bestMatch(from: [.darkAqua, .aqua])
            isDark = (match == .darkAqua)
        }
        return isDark ? .darkPalette : .warmPaperPalette
    }

    // Apple macOS Light HIG palette
    static let warmPaperPalette = ThemePalette(
        background: Color(red: 0.961, green: 0.961, blue: 0.969),      // #F5F5F7
        cardBackground: Color.white,                                   // #FFFFFF
        elevatedBackground: Color(red: 0.937, green: 0.937, blue: 0.949), // #EFEFF2
        selectedFill: Color.black.opacity(0.06),
        hoverFill: Color.black.opacity(0.09),
        border: Color.black.opacity(0.09),
        primaryText: Color(red: 0.114, green: 0.114, blue: 0.122),     // #1D1D1F
        secondaryText: Color(red: 0.431, green: 0.431, blue: 0.451),   // #6E6E73
        accent: Color(red: 0.878, green: 0.478, blue: 0.220),          // #E07A38
        success: Color(red: 0.180, green: 0.545, blue: 0.341),         // #2E8B57
        nsBackground: NSColor(red: 0.961, green: 0.961, blue: 0.969, alpha: 0.96),
        nsBorder: NSColor.black.withAlphaComponent(0.10)
    )

    // Apple macOS Dark HIG palette (neutral graphite, clean hairline borders)
    static let darkPalette = ThemePalette(
        background: Color(red: 0.110, green: 0.110, blue: 0.118),      // #1C1C1E
        cardBackground: Color(red: 0.149, green: 0.149, blue: 0.161),  // #262629
        elevatedBackground: Color(red: 0.180, green: 0.180, blue: 0.196), // #2E2E32
        selectedFill: Color.white.opacity(0.10),
        hoverFill: Color.white.opacity(0.15),
        border: Color.white.opacity(0.11),
        primaryText: Color(red: 0.961, green: 0.961, blue: 0.969),     // #F5F5F7
        secondaryText: Color(red: 0.596, green: 0.596, blue: 0.616),   // #98989D
        accent: Color(red: 0.941, green: 0.541, blue: 0.294),          // #F08A4B
        success: Color(red: 0.188, green: 0.820, blue: 0.345),         // #30D158
        nsBackground: NSColor(red: 0.149, green: 0.149, blue: 0.161, alpha: 0.96),
        nsBorder: NSColor.white.withAlphaComponent(0.12)
    )
}
