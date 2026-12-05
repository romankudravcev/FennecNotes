import AppKit
import SwiftUI

/// Editor for a custom theme: base, accent, the gradient's four colors, buttons, recording,
/// background tint and speakers. Every color without an own value follows the base and the accent,
/// so a theme stays readable with as little as one choice.
struct ThemeEditor: View {
    @State var spec: CustomThemeSpec
    let onSave: (CustomThemeSpec) -> Void
    let onCancel: () -> Void
    @EnvironmentObject private var themes: ThemeStore

    init(spec: CustomThemeSpec, onSave: @escaping (CustomThemeSpec) -> Void, onCancel: @escaping () -> Void) {
        _spec = State(initialValue: spec)
        self.onSave = onSave
        self.onCancel = onCancel
    }

    private let swatches = ["#C6F432", "#4FD1C5", "#FFB547", "#FF6B8B", "#8B7BFF", "#3B82F6", "#2F7D6B", "#FF5A3C"]
    private static let frameTokens = ["frame-base", "frame-1", "frame-2", "frame-3"]

    private var baseTheme: Theme { themes.base(for: spec) }
    private var preview: Theme { ThemeCatalog.derive(spec, from: baseTheme) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ScrollView {
                    controls.padding(24)
                }
                .frame(width: 480)
                Divider()
                previewColumn
            }
            Divider()
            HStack(spacing: 10) {
                Text("Rechtsklick auf eine Farbe setzt sie zurück auf automatisch.")
                    .font(.caption).foregroundStyle(.tertiary)
                Spacer()
                Button("Abbrechen", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Speichern") { onSave(spec) }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22).padding(.vertical, 13)
        }
        .frame(width: 860, height: 700)
        .onDisappear { ColorPanelLink.shared.close() }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 2) {
                Eyebrow("Eigenes Theme")
                TextField("Name", text: $spec.name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .semibold))
            }

            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Basis", detail: Text("Flächen, Text und Linien"))
                HStack(alignment: .top, spacing: 8) {
                    ForEach(themes.builtIn) { theme in
                        BaseCard(theme: theme, selected: spec.base == theme.id) { spec.base = theme.id }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Akzentfarbe", detail: Text(verbatim: spec.accent.uppercased()).monospacedDigit())
                HStack(spacing: 10) {
                    ForEach(swatches, id: \.self) { hex in
                        Button { spec.accent = hex } label: {
                            Circle().fill(Color(hex: hex)).frame(width: 26, height: 26)
                                .overlay {
                                    if hex.lowercased() == spec.accent.lowercased() {
                                        Circle().stroke(Color.primary.opacity(0.9), lineWidth: 2).padding(-4)
                                    }
                                }
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(hex)
                    }
                    CustomColorDot(hex: spec.accent,
                                   isCustom: !swatches.contains { $0.lowercased() == spec.accent.lowercased() }) { spec.accent = $0 }
                }
                .padding(.leading, 4)
            }

            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Farbverlauf", detail: Text("Hinter Seitenleiste und Tabs"))
                gradientPad
                HStack(spacing: 8) {
                    ForEach(gradientChoices) { choice in
                        GradientChip(choice: choice, theme: theme(with: choice), selected: isSelected(choice)) {
                            for (token, value) in choice.values { spec[color: token] = value }
                        }
                    }
                }
                if !themes.frameEffect {
                    Text("Der Farbverlauf ist ausgeschaltet. Einschalten unter Darstellung › Hintergrund.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Farben")
                colorsCard
            }
        }
    }

    // MARK: Gradient

    private var gradientPad: some View {
        FrameBackground(theme: preview, grain: themes.frameGrain)
            .frame(height: 140)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08)))
            .overlay(alignment: .topLeading) { cornerHandle("Oben links", token: "frame-1", top: true, leading: true) }
            .overlay(alignment: .topTrailing) { cornerHandle("Oben rechts", token: "frame-3", top: true, leading: false) }
            .overlay(alignment: .bottomLeading) { cornerHandle("Unten links", token: "frame-2", top: false, leading: true) }
            .overlay(alignment: .bottomTrailing) { cornerHandle("Grundfarbe", token: "frame-base", top: false, leading: false) }
    }

    private func cornerHandle(_ title: LocalizedStringKey, token: String, top: Bool, leading: Bool) -> some View {
        let own = spec[color: token] != nil
        let dot = ColorDot(id: token, hex: effective(token), size: 30, ring: .onGradient(own: own),
                           onPick: { spec[color: token] = $0 },
                           onReset: own ? { spec[color: token] = nil } : nil)
        let label = HStack(spacing: 0) {
            Text(title)
            if !own { Text(verbatim: " · auto").opacity(0.65) }
        }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(.black.opacity(0.35), in: Capsule())
        return VStack(alignment: leading ? .leading : .trailing, spacing: 5) {
            if top { dot; label } else { label; dot }
        }
        .padding(14)
    }

    private var gradientChoices: [GradientChoice] {
        let base = baseTheme
        var result = [GradientChoice(title: "Automatisch", values: Dictionary(uniqueKeysWithValues: Self.frameTokens.map { ($0, String?.none) }))]
        for (title, spread) in [("Einfarbig", 0.0), ("Ähnlich", 35.0), ("Kontrast", 120.0)] {
            let colors = ThemeCatalog.gradient(for: spec, from: base, spread: spread)
            result.append(GradientChoice(title: title, values: ["frame-1": colors.frame1, "frame-2": colors.frame2, "frame-3": colors.frame3]))
        }
        return result
    }

    private func theme(with choice: GradientChoice) -> Theme {
        var s = spec
        for (token, value) in choice.values { s[color: token] = value }
        return ThemeCatalog.derive(s, from: baseTheme)
    }

    private func isSelected(_ choice: GradientChoice) -> Bool {
        choice.values.allSatisfy { spec[color: $0.key] == $0.value }
    }

    // MARK: Colors

    private var colorsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                labeledDot("Knöpfe", token: "primary")
                labeledDot("Aufnahme", token: "record")
                Divider().frame(height: 50).padding(.horizontal, 6)
                labeledDot("Ich", token: "speaker-me")
                labeledDot("Person 2", token: "speaker-2")
                labeledDot("Person 3", token: "speaker-3")
                labeledDot("Person 4", token: "speaker-4")
            }
            .padding(.vertical, 4)

            Divider().padding(.vertical, 12)

            HStack(spacing: 12) {
                Text("Hintergrund tönen")
                Slider(value: tintAmount, in: 0...ThemeCatalog.maxTint)
                Text(verbatim: "\(Int(((spec.tintAmount ?? 0) / ThemeCatalog.maxTint * 100).rounded())) %")
                    .monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
                ColorDot(id: "tint", hex: spec.tint ?? spec.accent, size: 22,
                         ring: spec.tint != nil ? .own : .automatic,
                         onPick: { spec.tint = $0 },
                         onReset: spec.tint != nil ? { spec.tint = nil } : nil)
            }

            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    Circle().stroke(Color.secondary, style: StrokeStyle(lineWidth: 1.2, dash: [2, 2])).frame(width: 10, height: 10)
                    Text("automatisch")
                }
                HStack(spacing: 5) {
                    Circle().fill(Color.secondary).frame(width: 7, height: 7)
                        .overlay(Circle().stroke(Color.primary.opacity(0.85), lineWidth: 1.2).padding(-2))
                    Text("eigene Farbe")
                }
            }
            .font(.caption)
            .foregroundStyle(.tertiary)
            .padding(.top, 12)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.06)))
    }

    private func labeledDot(_ title: LocalizedStringKey, token: String) -> some View {
        let own = spec[color: token] != nil
        return VStack(spacing: 9) {
            ColorDot(id: token, hex: effective(token), size: 30, ring: own ? .own : .automatic,
                     onPick: { spec[color: token] = $0 },
                     onReset: own ? { spec[color: token] = nil } : nil)
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    /// The color a token has in the preview, own or derived.
    private func effective(_ token: String) -> String {
        let frame = preview.frameHex
        switch token {
        case "frame-base": return frame.base
        case "frame-1": return frame.topLeading
        case "frame-2": return frame.bottomLeading
        case "frame-3": return frame.topTrailing
        default: return preview.hex[token] ?? "#000000"
        }
    }

    private var tintAmount: Binding<Double> {
        Binding(get: { spec.tintAmount ?? 0 }, set: { spec.tintAmount = $0 > 0.005 ? $0 : nil })
    }

    // MARK: Preview

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            Eyebrow("Vorschau")
            Group {
                if themes.frameEffect {
                    FramedThemePreview(theme: preview, grain: themes.frameGrain)
                } else {
                    ThemePreview(theme: preview)
                }
            }
            .frame(height: 280)
            .shadow(color: .black.opacity(0.25), radius: 14, y: 6)

            let checks = self.checks
            let warnings = checks.filter { !$0.good }.count
            HStack {
                Eyebrow("Lesbarkeit")
                Spacer()
                Group {
                    if warnings == 0 {
                        Text("Alles gut lesbar")
                    } else if warnings == 1 {
                        Text("1 Hinweis")
                    } else {
                        Text("\(warnings) Hinweise")
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(warnings == 0 ? Color.green : Color.orange)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background((warnings == 0 ? Color.green : Color.orange).opacity(0.15), in: Capsule())
            }
            .padding(.top, 6)

            VStack(spacing: 0) {
                ForEach(Array(checks.enumerated()), id: \.element.id) { index, check in
                    if index > 0 { Divider() }
                    ContrastRow(check: check)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.06)))

            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.025))
    }

    private var checks: [ContrastCheck] {
        let t = preview
        let bg = t.hex["bg-app"] ?? "#ffffff"
        func hex(_ token: String) -> String { t.hex[token] ?? bg }
        func ratio(_ a: String, _ b: String) -> Double { contrastRatio(hex(a), hex(b)) }
        let speakers = [ratio("speaker-me", "speaker-me-bg"), ratio("speaker-2", "speaker-2-bg"),
                        ratio("speaker-3", "speaker-3-bg"), ratio("speaker-4", "bg-app")].min() ?? 0
        let frame = t.frameHex
        let onFrame = [frame.base, frame.topLeading, frame.topTrailing, frame.bottomLeading]
            .map { contrastRatio(t.frameMutedHex, $0) }.min() ?? 0
        var result = [
            ContrastCheck(title: String(localized: "Akzenttext"), ratio: ratio("accent-text", "bg-app"), color: hex("accent-text")),
            ContrastCheck(title: String(localized: "Gedämpfter Text"), ratio: ratio("text-muted", "bg-app"), color: hex("text-muted")),
            ContrastCheck(title: String(localized: "Text auf Knöpfen"), ratio: ratio("on-primary", "primary"), color: hex("primary")),
            ContrastCheck(title: String(localized: "Sprecher"), ratio: speakers, color: hex("speaker-2")),
        ]
        if themes.frameEffect {
            result.append(ContrastCheck(title: String(localized: "Text auf dem Verlauf"), ratio: onFrame, color: frame.topLeading))
        }
        return result
    }
}

// MARK: - Pieces

/// Small uppercase caption above a block.
private struct Eyebrow: View {
    let key: LocalizedStringKey
    init(_ key: LocalizedStringKey) { self.key = key }
    var body: some View {
        Text(key)
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.4)
            .textCase(.uppercase)
            .foregroundStyle(.tertiary)
    }
}

private struct SectionHeader: View {
    let title: LocalizedStringKey
    var detail: Text?
    init(_ title: LocalizedStringKey, detail: Text? = nil) {
        self.title = title
        self.detail = detail
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).fontWeight(.semibold)
            Spacer()
            if let detail {
                detail.font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// A built-in theme as a tiny window: sidebar, two lines of text and the accent.
private struct BaseCard: View {
    let theme: Theme
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                HStack(spacing: 0) {
                    theme.bgSidebar.frame(width: 20)
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().fill(theme.text).frame(width: 28, height: 4)
                        Capsule().fill(theme.color("text-faint")).frame(width: 34, height: 4)
                        Capsule().fill(theme.accent).frame(width: 16, height: 4)
                    }
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 46)
                .background(theme.bgApp)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.12)))
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor, lineWidth: 2).padding(-3)
                    }
                }
                Text(localizedDynamic(theme.name))
                    .font(.system(size: 10.5))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct GradientChoice: Identifiable {
    let title: String
    /// The gradient tokens this choice sets; nil = derived.
    let values: [String: String?]
    var id: String { title }
}

/// A suggestion for the gradient, drawn as a strip of its colors.
private struct GradientChip: View {
    let choice: GradientChoice
    let theme: Theme
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let f = theme.frameHex
        Button(action: action) {
            VStack(spacing: 5) {
                LinearGradient(stops: [.init(color: Color(hex: f.topLeading), location: 0),
                                       .init(color: Color(hex: f.bottomLeading), location: 0.45),
                                       .init(color: Color(hex: f.topTrailing), location: 0.75),
                                       .init(color: Color(hex: f.base), location: 1)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(height: 26)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                Text(LocalizedStringKey(choice.title))
                    .font(.caption)
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
            }
            .padding(5)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(selected ? Color.accentColor : Color.primary.opacity(0.06), lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }
}

private struct ContrastCheck: Identifiable {
    let title: String
    let ratio: Double
    let color: String
    var id: String { title }
    var good: Bool { ratio >= 4.5 }
}

private struct ContrastRow: View {
    let check: ContrastCheck

    var body: some View {
        HStack(spacing: 9) {
            Circle().fill(Color(hex: check.color)).frame(width: 8, height: 8)
                .overlay(Circle().stroke(Color.primary.opacity(0.15)))
            Text(check.title)
            Spacer()
            Text(String(format: "%.1f : 1", check.ratio)).monospacedDigit().foregroundStyle(.secondary)
            Image(systemName: check.good ? "checkmark" : "exclamationmark")
                .font(.caption.weight(.bold))
                .foregroundStyle(check.good ? Color.green : Color.orange)
                .frame(width: 14)
        }
        .font(.callout)
        .padding(.vertical, 7)
        .help(check.good ? String(localized: "gut lesbar") : String(localized: "zu schwach"))
    }
}

// MARK: - Color dots

/// A round color that opens the system color panel; right click resets it to derived.
private struct ColorDot: View {
    enum Ring { case own, automatic, onGradient(own: Bool) }

    let id: String
    let hex: String
    var size: CGFloat = 28
    let ring: Ring
    let onPick: (String) -> Void
    var onReset: (() -> Void)?
    @ObservedObject var panel = ColorPanelLink.shared

    var body: some View {
        Button { panel.open(id, color: hex, onChange: onPick) } label: {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: size, height: size)
                .overlay(Circle().stroke(Color.black.opacity(0.12), lineWidth: 0.5))
                .overlay { ringView }
                .shadow(color: shadow, radius: 5, y: 2)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let onReset {
                Button("Zurück auf automatisch", action: onReset)
            }
        }
    }

    private var active: Bool { panel.activeID == id }

    private var shadow: Color {
        if case .onGradient = ring { return .black.opacity(0.3) }
        return .clear
    }

    @ViewBuilder private var ringView: some View {
        switch ring {
        case .own:
            Circle().stroke(active ? Color.accentColor : Color.primary.opacity(0.85), lineWidth: 2).padding(-4)
        case .automatic:
            Circle().stroke(active ? Color.accentColor : Color.secondary.opacity(0.7),
                            style: StrokeStyle(lineWidth: 1.5, dash: active ? [] : [3, 3]))
                .padding(-4)
        case .onGradient(let own):
            Circle().stroke(active ? Color.accentColor : Color.white.opacity(own ? 0.95 : 0.55), lineWidth: 2.5)
        }
    }
}

/// The last accent dot: a color wheel that opens the color panel, filled with the accent once it is
/// not one of the swatches.
private struct CustomColorDot: View {
    let hex: String
    let isCustom: Bool
    let onPick: (String) -> Void
    @ObservedObject var panel = ColorPanelLink.shared

    var body: some View {
        Button { panel.open("accent", color: hex, onChange: onPick) } label: {
            Circle()
                .fill(AngularGradient(colors: ["#FF5A5A", "#FFB547", "#C6F432", "#4FD1C5", "#3B82F6", "#8B7BFF", "#FF6B8B", "#FF5A5A"].map { Color(hex: $0) },
                                      center: .center))
                .frame(width: 26, height: 26)
                .overlay {
                    Circle().fill(isCustom ? Color(hex: hex) : Color(nsColor: .windowBackgroundColor)).padding(7)
                }
                .overlay {
                    if isCustom || panel.activeID == "accent" {
                        Circle().stroke(panel.activeID == "accent" ? Color.accentColor : Color.primary.opacity(0.9), lineWidth: 2).padding(-4)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Eigene Farbe")
    }
}

/// Connects the shared system color panel to one color dot at a time.
@MainActor
final class ColorPanelLink: NSObject, ObservableObject {
    static let shared = ColorPanelLink()

    /// The dot the panel is editing, so it can show that.
    @Published private(set) var activeID: String?
    private var onChange: ((String) -> Void)?

    func open(_ id: String, color hex: String, onChange: @escaping (String) -> Void) {
        let panel = NSColorPanel.shared
        // Disconnect first: setting the color must not write into the previous dot.
        self.onChange = nil
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.showsAlpha = false
        panel.isContinuous = true
        let c = parseHex(hex)
        panel.color = NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        self.onChange = onChange
        activeID = id
        panel.orderFront(nil)
    }

    func close() {
        guard activeID != nil else { return }
        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.orderOut(nil)
        onChange = nil
        activeID = nil
    }

    @objc private func colorChanged(_ sender: NSColorPanel) {
        guard let hex = hexString(sender.color) else { return }
        onChange?(hex)
    }
}

// MARK: - Framed preview

/// The window as it looks with the gradient frame: sidebar and tabs on the gradient,
/// the note floating on it as a card.
struct FramedThemePreview: View {
    let theme: Theme
    var grain: Double = 0.5

    private static let lineWidths: [CGFloat] = [74, 118, 58, 96]
    private static let speakerChips = ["speaker-me-bg", "speaker-2-bg", "speaker-3-bg", "speaker-4-border"]

    var body: some View {
        let frame = theme.onFrame
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 4) {
                    ForEach(["#FF5F57", "#FEBC2E", "#28C840"], id: \.self) { Circle().fill(Color(hex: $0)).frame(width: 7, height: 7) }
                }
                .padding(.bottom, 2)
                RoundedRectangle(cornerRadius: 5).fill(frame.surface).frame(height: 15)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(frame.border))
                RoundedRectangle(cornerRadius: 4).fill(theme.color("surface-accent-strong")).frame(height: 13)
                    .overlay(alignment: .leading) { Capsule().fill(theme.accentText).frame(width: 32, height: 4).padding(.leading, 6) }
                ForEach([46, 38, 52, 30, 42], id: \.self) { width in
                    Capsule().fill(frame.textMuted).frame(width: CGFloat(width), height: 4).padding(.leading, 6)
                }
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 12)
            .frame(width: 96)

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 6).fill(frame.bgApp).frame(width: 62, height: 18)
                        .overlay(alignment: .leading) { Capsule().fill(frame.text).frame(width: 32, height: 4).padding(.leading, 8) }
                    Capsule().fill(frame.textMuted).frame(width: 36, height: 4)
                    Spacer()
                    Circle().fill(theme.record).frame(width: 11, height: 11)
                        .background(Circle().fill(theme.record.opacity(0.2)).padding(-3))
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        RoundedRectangle(cornerRadius: 3).fill(theme.text).frame(width: 84, height: 8)
                        Spacer()
                        RoundedRectangle(cornerRadius: 5).fill(theme.primary).frame(width: 34, height: 14)
                            .overlay { Capsule().fill(theme.onPrimary).frame(width: 18, height: 3) }
                    }
                    Capsule().fill(theme.textMuted).frame(width: 100, height: 4)
                    RoundedRectangle(cornerRadius: 5).fill(theme.surfaceAccent).frame(height: 18)
                        .overlay(alignment: .leading) { Capsule().fill(theme.accent).frame(width: 30, height: 5).padding(.leading, 6) }
                    ForEach(0..<4, id: \.self) { index in
                        HStack(spacing: 5) {
                            Capsule().fill(theme.speakerColors[index]).frame(width: 14, height: 4)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(theme.color(Self.speakerChips[index]).opacity(index == 3 ? 0.35 : 1),
                                            in: RoundedRectangle(cornerRadius: 5))
                            Capsule().fill(theme.color("text-faint")).frame(width: Self.lineWidths[index], height: 4)
                        }
                    }
                    Spacer()
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(theme.bgApp)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(theme.border))
                .shadow(color: .black.opacity(theme.isDark ? 0.4 : 0.1), radius: 7, y: 3)
            }
            .padding([.top, .trailing, .bottom], 10)
        }
        .background { FrameBackground(theme: theme, grain: grain) }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08)))
    }
}
