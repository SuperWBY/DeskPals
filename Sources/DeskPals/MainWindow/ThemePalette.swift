import AppKit
import DeskPalsCore
import SwiftUI

struct ThemePalette {
    var background: Color
    var cardBackground: Color
    var elevatedBackground: Color
    var selectedFill: Color
    var border: Color
    var primaryText: Color
    var secondaryText: Color
    var accent: Color
    var success: Color
    var nsBackground: NSColor
    var nsBorder: NSColor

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

    static let warmPaperPalette = ThemePalette(
        background: Color(red: 0.969, green: 0.961, blue: 0.941),      // #F7F5F0
        cardBackground: Color.white,
        elevatedBackground: Color(red: 0.945, green: 0.937, blue: 0.914),
        selectedFill: Color(red: 0.918, green: 0.902, blue: 0.875),    // #EAE6DF
        border: Color(red: 0.847, green: 0.827, blue: 0.784),          // #D8D3C8
        primaryText: Color(red: 0.173, green: 0.169, blue: 0.157),     // #2C2B28
        secondaryText: Color(red: 0.471, green: 0.459, blue: 0.431),   // #78756E
        accent: Color(red: 0.851, green: 0.467, blue: 0.212),          // #D97736
        success: Color(red: 0.357, green: 0.549, blue: 0.416),         // #5B8C6A
        nsBackground: NSColor(red: 0.969, green: 0.961, blue: 0.941, alpha: 0.98),
        nsBorder: NSColor(red: 0.847, green: 0.827, blue: 0.784, alpha: 1.0)
    )

    static let darkPalette = ThemePalette(
        background: Color(red: 0.110, green: 0.110, blue: 0.118),      // #1C1C1E
        cardBackground: Color(red: 0.149, green: 0.149, blue: 0.161),  // #262629
        elevatedBackground: Color(red: 0.18, green: 0.18, blue: 0.20),
        selectedFill: Color(red: 0.196, green: 0.196, blue: 0.212),    // #323236
        border: Color(red: 0.267, green: 0.267, blue: 0.290),          // #44444A
        primaryText: Color(red: 0.949, green: 0.941, blue: 0.922),     // #F2F0EB
        secondaryText: Color(red: 0.620, green: 0.612, blue: 0.588),   // #9E9C96
        accent: Color(red: 0.902, green: 0.541, blue: 0.278),          // #E68A47
        success: Color(red: 0.435, green: 0.639, blue: 0.498),         // #6FA37F
        nsBackground: NSColor(red: 0.149, green: 0.149, blue: 0.161, alpha: 0.97),
        nsBorder: NSColor(red: 0.267, green: 0.267, blue: 0.290, alpha: 1.0)
    )
}
