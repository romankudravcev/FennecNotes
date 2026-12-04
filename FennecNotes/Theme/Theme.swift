import AppKit
import SwiftUI

/// A color theme: every design token name mapped to a hex color.
/// Built-in themes come from the design system's tokens.json; custom themes derive from a base theme.
struct Theme: Identifiable, Equatable {
    let id: String
    var name: String
    var hex: [String: String]
    var isCustom = false
    /// True for the variant used on the gradient frame (see `onFrame`).
    var isOnFrame = false

    var isDark: Bool { luminance(hex["bg-app"] ?? "#ffffff") < 0.3 }
    var colorScheme: ColorScheme { isDark ? .dark : .light }

    func color(_ token: String) -> Color {
        Color(hex: hex[token] ?? "#ff00ff")
    }

    /// CSS custom properties for the web editor.
    var cssVariables: [String: String] { hex }

    // Common tokens as properties, so views read nicely.
    var bgApp: Color { color("bg-app") }
    var bgSidebar: Color { color("bg-sidebar") }
    var bgSubtle: Color { color("bg-subtle") }
    var surface: Color { color("surface") }
    var surfaceAuto: Color { color("surface-auto") }
    var surfaceAccent: Color { color("surface-accent") }
    var border: Color { color("border") }
    var borderStrong: Color { color("border-strong") }
    var borderAuto: Color { color("border-auto") }
    var text: Color { color("text") }
    var textSecondary: Color { color("text-secondary") }
    var textMuted: Color { color("text-muted") }
    var accent: Color { color("accent") }
    var onAccent: Color { color("on-accent") }
    var accentText: Color { color("accent-text") }
    var primary: Color { color("primary") }
    var onPrimary: Color { color("on-primary") }
    var record: Color { color("record") }

    /// Speaker colors in a fixed order: "me" first, then the others.
    var speakerColors: [Color] { ["speaker-me", "speaker-2", "speaker-3", "speaker-4"].map(color) }

    // MARK: Gradient frame

    /// Base and three corner colors of the gradient behind the sidebar and tab bar.
    /// Built-in themes set them in tokens.json; anything else (custom themes) derives them.
    var frameHex: (base: String, topLeading: String, bottomLeading: String, topTrailing: String) {
        let accent = hex["accent"] ?? "#c6f432"
        let base = hex["frame-base"] ?? (isDark ? mix(hex["bg-app"] ?? "#141517", "#000000", 0.25)
                                                : mix(hex["bg-sidebar"] ?? "#eeeeee", accent, 0.08))
        return (base,
                hex["frame-1"] ?? readableTint(of: base, with: accent, amount: isDark ? 0.3 : 0.45),
                hex["frame-2"] ?? readableTint(of: base, with: hex["speaker-3"] ?? accent, amount: 0.25),
                hex["frame-3"] ?? readableTint(of: base, with: hex["speaker-me"] ?? accent, amount: 0.22))
    }

    /// Muted text on the gradient: a little stronger than `text-muted`, so small labels keep
    /// WCAG AA contrast (4.5:1) on every gradient color.
    var frameMutedHex: String {
        mix(hex["text-muted"] ?? "#9a9da5", hex["text"] ?? "#edeef0", 0.4)
    }

    /// `base` tinted towards `color`, but only so far that muted text stays readable on it.
    private func readableTint(of base: String, with color: String, amount: Double) -> String {
        var amount = amount
        var tint = mix(base, color, amount)
        while amount > 0.05, contrastRatio(frameMutedHex, tint) < 4.5 {
            amount -= 0.05
            tint = mix(base, color, amount)
        }
        return tint
    }

    /// The same theme for controls that sit on the gradient frame: panels become clear,
    /// fields and buttons frosted, lines faint, muted text a little stronger.
    var onFrame: Theme {
        var t = self
        t.hex["text-muted"] = frameMutedHex
        let glass = isDark ? withAlpha(hex["bg-app"] ?? "#141517", 0.72) : "#ffffffb8"
        t.hex["bg-sidebar"] = "#00000000"
        t.hex["bg-app"] = glass        // active tab
        t.hex["surface"] = glass       // search field, record button, selected note
        t.hex["bg-subtle"] = isDark ? "#ffffff12" : "#ffffff73"
        t.hex["border"] = isDark ? "#ffffff14" : "#0000000f"
        t.hex["border-strong"] = isDark ? "#ffffff1f" : "#00000017"
        t.hex["divider"] = t.hex["border"]
        t.isOnFrame = true
        return t
    }
}

/// A user-made theme as stored in the library (`_FennecNotes/themes/<id>.json`).
struct CustomThemeSpec: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var base: String          // id of a built-in theme, e.g. "graphite" or "graphite-light"
    var accent: String        // hex
}

enum ThemeCatalog {
    static let defaultID = "graphite"

    /// Loads all built-in themes from the bundled tokens.json (copied from the FennecNotes design system).
    static func builtIn() -> [Theme] {
        guard let url = Bundle.main.url(forResource: "tokens", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let color = json["color"] as? [String: Any],
              let themes = color["themes"] as? [[String: Any]],
              let tokens = color["tokens"] as? [[String: Any]]
        else { return [fallback] }

        return themes.compactMap { theme in
            guard let id = theme["id"] as? String else { return nil }
            var map: [String: String] = [:]
            for token in tokens {
                guard let name = token["name"] as? String, let values = token["value"] as? [String: String] else { continue }
                map[name] = values[id] ?? values.values.first
            }
            return Theme(id: id, name: theme["name"] as? String ?? id, hex: map)
        }
    }

    /// Derives a full theme from a base theme plus one accent color, keeping contrast readable.
    static func derive(_ spec: CustomThemeSpec, from base: Theme) -> Theme {
        var hex = base.hex
        let accent = spec.accent
        let bg = base.hex["bg-app"] ?? "#141517"
        let accentIsBright = luminance(accent) > 0.35
        hex["accent"] = accent
        hex["on-accent"] = accentIsBright ? "#141517" : "#ffffff"
        if base.isDark {
            hex["accent-text"] = luminance(accent) > 0.25 ? accent : mix(accent, "#ffffff", 0.45)
            hex["accent-text-strong"] = mix(accent, "#ffffff", 0.35)
        } else {
            hex["accent-text"] = luminance(accent) < 0.18 ? accent : mix(accent, "#000000", 0.45)
            hex["accent-text-strong"] = mix(accent, "#000000", 0.6)
        }
        hex["surface-accent"] = mix(bg, accent, 0.10)
        hex["surface-accent-strong"] = mix(bg, accent, 0.20)
        hex["border-accent"] = mix(bg, accent, 0.40)
        hex["hud-accent-text"] = luminance(accent) > 0.25 ? accent : mix(accent, "#ffffff", 0.45)
        // The gradient's main color follows the accent (`frameHex` derives it); the other two
        // stay from the base theme.
        hex.removeValue(forKey: "frame-1")
        return Theme(id: spec.id, name: spec.name, hex: hex, isCustom: true)
    }

    static let fallback = Theme(id: "graphite", name: "Graphite & Lime", hex: [
        "bg-app": "#141517", "bg-sidebar": "#1b1c1f", "bg-subtle": "#24262a", "surface": "#202226",
        "text": "#edeef0", "text-muted": "#9a9da5", "accent": "#c6f432", "on-accent": "#141517",
        "accent-text": "#d4f76a", "primary": "#edeef0", "on-primary": "#141517", "record": "#ff5d5d",
        "border": "#2e3035",
    ])
}

// MARK: - Theme store

@MainActor
final class ThemeStore: ObservableObject {
    @Published private(set) var builtIn: [Theme] = ThemeCatalog.builtIn()
    @Published private(set) var custom: [CustomThemeSpec] = []
    @Published var selectedID: String = UserDefaults.standard.string(forKey: "themeID") ?? ThemeCatalog.defaultID {
        didSet { UserDefaults.standard.set(selectedID, forKey: "themeID") }
    }
    /// Soft gradient with grain behind the sidebar and tab bar; the note floats on it as a card.
    @Published var frameEffect: Bool = UserDefaults.standard.object(forKey: "frameEffect") as? Bool ?? true {
        didSet { UserDefaults.standard.set(frameEffect, forKey: "frameEffect") }
    }
    /// Strength of the grain, 0 (none) to 1.
    @Published var frameGrain: Double = UserDefaults.standard.object(forKey: "frameGrain") as? Double ?? 0.5 {
        didSet { UserDefaults.standard.set(frameGrain, forKey: "frameGrain") }
    }

    private var customFolder: URL?

    var all: [Theme] {
        builtIn + custom.map { spec in ThemeCatalog.derive(spec, from: base(for: spec)) }
    }

    var current: Theme {
        all.first { $0.id == selectedID } ?? builtIn.first ?? ThemeCatalog.fallback
    }

    func base(for spec: CustomThemeSpec) -> Theme {
        builtIn.first { $0.id == spec.base } ?? builtIn.first ?? ThemeCatalog.fallback
    }

    /// Custom themes live in the library, so they sync along with the notes.
    func attach(libraryRoot: URL) {
        customFolder = libraryRoot.appending(path: "_FennecNotes/themes", directoryHint: .isDirectory)
        reloadCustom()
    }

    func reloadCustom() {
        guard let folder = customFolder,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { custom = []; return }
        custom = files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(CustomThemeSpec.self, from: Data(contentsOf: $0)) }
            .sorted { $0.name < $1.name }
    }

    func save(_ spec: CustomThemeSpec) throws {
        guard let folder = customFolder else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try JSONEncoder.pretty.encode(spec)
        try FileIO.write(data, to: folder.appending(path: "\(spec.id).json"))
        reloadCustom()
    }

    func delete(_ spec: CustomThemeSpec) {
        guard let folder = customFolder else { return }
        try? FileManager.default.trashItem(at: folder.appending(path: "\(spec.id).json"), resultingItemURL: nil)
        if selectedID == spec.id { selectedID = ThemeCatalog.defaultID }
        reloadCustom()
    }
}

// MARK: - Environment

private struct ThemeKey: EnvironmentKey {
    static let defaultValue: Theme = ThemeCatalog.fallback
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

// MARK: - Color helpers

extension Color {
    init(hex: String) {
        let rgb = parseHex(hex)
        self.init(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: rgb.a)
    }
}

func parseHex(_ hex: String) -> (r: Double, g: Double, b: Double, a: Double) {
    var s = hex.trimmingCharacters(in: .whitespaces).lowercased()
    if s.hasPrefix("#") { s.removeFirst() }
    if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
    guard s.count == 6 || s.count == 8, let value = UInt64(s, radix: 16) else { return (1, 0, 1, 1) }
    if s.count == 8 {
        return (Double((value >> 24) & 0xff) / 255, Double((value >> 16) & 0xff) / 255,
                Double((value >> 8) & 0xff) / 255, Double(value & 0xff) / 255)
    }
    return (Double((value >> 16) & 0xff) / 255, Double((value >> 8) & 0xff) / 255, Double(value & 0xff) / 255, 1)
}

func luminance(_ hex: String) -> Double {
    let c = parseHex(hex)
    func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
}

func contrastRatio(_ a: String, _ b: String) -> Double {
    let l1 = luminance(a), l2 = luminance(b)
    return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
}

/// `#rrggbb` with an alpha channel added (`#rrggbbaa`).
func withAlpha(_ hex: String, _ alpha: Double) -> String {
    let c = parseHex(hex)
    func ch(_ v: Double) -> Int { Int((v * 255).rounded()) }
    return String(format: "#%02x%02x%02x%02x", ch(c.r), ch(c.g), ch(c.b), ch(min(max(alpha, 0), 1)))
}

/// Mixes two hex colors; `amount` = share of `b`.
func mix(_ a: String, _ b: String, _ amount: Double) -> String {
    let x = parseHex(a), y = parseHex(b)
    func ch(_ p: Double, _ q: Double) -> Int { Int(((p * (1 - amount) + q * amount) * 255).rounded()) }
    return String(format: "#%02x%02x%02x", ch(x.r, y.r), ch(x.g, y.g), ch(x.b, y.b))
}
