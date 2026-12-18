import SwiftUI

// MARK: - Theme

/// Semantic color tokens derived from a named palette.
struct MauriceTheme {
    let isDark: Bool
    let bg: Color
    let surface: Color
    let surfaceAlt: Color
    let ink: Color
    let inkSoft: Color
    let inkMute: Color
    let rule: Color
    let ruleHard: Color
    let codeBg: Color
    let codeInk: Color

    /// Auto theme based on system color scheme.
    static func current(for colorScheme: ColorScheme) -> MauriceTheme {
        colorScheme == .dark ? palette("studio") : palette("cream")
    }

    /// Resolve a palette by name, falling back to auto (system color scheme).
    static func named(_ id: String, colorScheme: ColorScheme) -> MauriceTheme {
        if id == "auto" {
            return current(for: colorScheme)
        }
        return palette(id)
    }

    /// The color scheme a palette implies (nil = follow system).
    static func colorSchemeOverride(for id: String) -> ColorScheme? {
        switch normalized(id) {
        case "auto": return nil
        case dark.id: return .dark
        default: return .light
        }
    }
}

// MARK: - Palettes

/// A palette defines three surface colors; ink/rule tokens are derived from whether it's dark.
struct Palette {
    let id: String
    let label: String
    let isDark: Bool
    let bg: Color
    let surface: Color
    let surfaceAlt: Color

    func resolve() -> MauriceTheme {
        if isDark {
            let ink = Color(red: 0xf0/255, green: 0xeb/255, blue: 0xe2/255)
            return MauriceTheme(
                isDark: true,
                bg: bg,
                surface: surface,
                surfaceAlt: surfaceAlt,
                ink: ink,
                inkSoft: ink.opacity(0.65),
                inkMute: ink.opacity(0.40),
                rule: ink.opacity(0.10),
                ruleHard: ink.opacity(0.18),
                codeBg: surfaceAlt,
                codeInk: ink.opacity(0.85)
            )
        } else {
            let ink = Color(red: 0x26/255, green: 0x23/255, blue: 0x20/255)
            return MauriceTheme(
                isDark: false,
                bg: bg,
                surface: surface,
                surfaceAlt: surfaceAlt,
                ink: ink,
                inkSoft: ink.opacity(0.62),
                inkMute: ink.opacity(0.42),
                rule: ink.opacity(0.10),
                ruleHard: ink.opacity(0.18),
                codeBg: surfaceAlt,
                codeInk: ink.opacity(0.85)
            )
        }
    }
}

extension MauriceTheme {

    // One light palette and one dark one: the member chooses between light,
    // dark and following the device, nothing finer.

    static let light = Palette(id: "cream", label: "Cream", isDark: false,
                               bg: c(0xf5,0xef,0xe6), surface: c(0xfb,0xf7,0xf0), surfaceAlt: c(0xf0,0xe9,0xdc))
    static let dark = Palette(id: "studio", label: "Studio", isDark: true,
                              bg: c(0x1f,0x1c,0x19), surface: c(0x26,0x23,0x20), surfaceAlt: c(0x18,0x16,0x14))

    /// The dark palettes there used to be: a stored choice of one of them
    /// still means dark. Every other former name was a light one.
    private static let formerDark: Set<String> = ["slate", "forest", "plum", "espresso"]

    /// "auto", "cream" or "studio" for any stored value, the palettes that
    /// are gone included.
    static func normalized(_ id: String) -> String {
        if id == "auto" || id == light.id || id == dark.id { return id }
        return formerDark.contains(id) ? dark.id : light.id
    }

    static func palette(_ id: String) -> MauriceTheme {
        (normalized(id) == dark.id ? dark : light).resolve()
    }
    private static func c(_ r: Int, _ g: Int, _ b: Int) -> Color {
        Color(red: Double(r)/255, green: Double(g)/255, blue: Double(b)/255)
    }
}

// MARK: - Theme Environment Key

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = MauriceTheme.palette("cream")
}

extension EnvironmentValues {
    var mauriceTheme: MauriceTheme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}
