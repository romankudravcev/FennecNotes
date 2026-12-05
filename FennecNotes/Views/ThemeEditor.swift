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

    private let swatches = ["#C6F432", "#4FD1C5", "#FFB547", "#FF6B8B", "#8B7BFF", "#3B82F6", "#2F7D6B", "#FF5A3C"]

    private var baseTheme: Theme { themes.base(for: spec) }
    private var preview: Theme { ThemeCatalog.derive(spec, from: baseTheme) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Eigenes Theme").font(.title3.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 4)

            HStack(alignment: .top, spacing: 0) {
                form.frame(width: 450)
                Divider()
                previewColumn.frame(maxWidth: .infinity)
            }

            Divider()
            HStack {
                Text("Farben ohne eigene Wahl folgen der Basis und der Akzentfarbe.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Abbrechen", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Speichern") { onSave(spec) }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 820, height: 660)
    }

    // MARK: Form

    private var form: some View {
        Form {
            Section {
                TextField("Name", text: $spec.name)
                Picker("Basis", selection: $spec.base) {
                    ForEach(themes.builtIn) { theme in
                        Text(localizedDynamic(theme.name)).tag(theme.id)
                    }
                }
            }

            Section("Akzentfarbe") {
                HStack(spacing: 6) {
                    ForEach(swatches, id: \.self) { hex in
                        Button { spec.accent = hex } label: {
                            Circle().fill(Color(hex: hex)).frame(width: 20, height: 20)
                                .overlay(Circle().stroke(Color.primary, lineWidth: spec.accent.lowercased() == hex.lowercased() ? 2 : 0))
                        }
                        .buttonStyle(.plain)
                        .help(hex)
                    }
                    Spacer()
                    ColorPicker("", selection: colorBinding(get: { spec.accent }, set: { spec.accent = $0 }), supportsOpacity: false)
                        .labelsHidden()
                }
            }

            Section {
                colorRow("Oben links", token: "frame-1")
                colorRow("Oben rechts", token: "frame-3")
                colorRow("Unten links", token: "frame-2")
                colorRow("Grundfarbe", token: "frame-base")
            } header: {
                HStack {
                    Text("Farbverlauf")
                    Spacer()
                    Menu("Vorschläge") {
                        Button("Aus der Akzentfarbe") { resetGradient() }
                        Divider()
                        Button("Einfarbig") { suggestGradient(spread: 0) }
                        Button("Ähnliche Farbtöne") { suggestGradient(spread: 35) }
                        Button("Kräftige Kontraste") { suggestGradient(spread: 120) }
                    }
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .fixedSize()
                }
            } footer: {
                if !themes.frameEffect {
                    Text("Der Farbverlauf ist ausgeschaltet. Einschalten unter Darstellung › Hintergrund.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            Section("Weitere Farben") {
                colorRow("Primäre Knöpfe", token: "primary")
                colorRow("Aufnahme", token: "record")
                LabeledContent("Hintergrund tönen") {
                    HStack(spacing: 8) {
                        Slider(value: tintAmount, in: 0...ThemeCatalog.maxTint)
                            .frame(width: 120)
                        if spec.tint != nil {
                            resetButton { spec.tint = nil }
                        }
                        ColorPicker("", selection: colorBinding(get: { spec.tint ?? spec.accent }, set: { spec.tint = $0 }), supportsOpacity: false)
                            .labelsHidden()
                    }
                }
            }

            Section("Sprecher") {
                colorRow("Ich", token: "speaker-me")
                colorRow("Person 2", token: "speaker-2")
                colorRow("Person 3", token: "speaker-3")
                colorRow("Person 4", token: "speaker-4")
            }
        }
        .formStyle(.grouped)
    }

    /// One color: the own value or the derived one, with a way back to derived.
    private func colorRow(_ title: LocalizedStringKey, token: String) -> some View {
        let isOwn = spec[color: token] != nil
        return LabeledContent(title) {
            HStack(spacing: 8) {
                if isOwn {
                    resetButton { spec[color: token] = nil }
                } else {
                    Text("Automatisch").font(.callout).foregroundStyle(.secondary)
                }
                ColorPicker("", selection: colorBinding(get: { effective(token) }, set: { spec[color: token] = $0 }), supportsOpacity: false)
                    .labelsHidden()
            }
        }
    }

    private func resetButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "arrow.uturn.backward") }
            .buttonStyle(.borderless)
            .help("Zurück auf automatisch")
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

    private func colorBinding(get: @escaping () -> String, set: @escaping (String) -> Void) -> Binding<Color> {
        Binding(get: { Color(hex: get()) }, set: { color in
            if let hex = hexString(color) { set(hex) }
        })
    }

    private var tintAmount: Binding<Double> {
        Binding(get: { spec.tintAmount ?? 0 }, set: { spec.tintAmount = $0 > 0.005 ? $0 : nil })
    }

    private func resetGradient() {
        for token in ["frame-base", "frame-1", "frame-2", "frame-3"] { spec[color: token] = nil }
    }

    private func suggestGradient(spread: Double) {
        let colors = ThemeCatalog.gradient(for: spec, from: baseTheme, spread: spread)
        spec[color: "frame-1"] = colors.frame1
        spec[color: "frame-2"] = colors.frame2
        spec[color: "frame-3"] = colors.frame3
    }

    // MARK: Preview

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Vorschau").font(.caption).foregroundStyle(.secondary)
            if themes.frameEffect {
                FramedThemePreview(theme: preview, grain: themes.frameGrain).frame(height: 200)
            } else {
                ThemePreview(theme: preview).frame(height: 200)
            }

            Text("Lesbarkeit").font(.caption).foregroundStyle(.secondary).padding(.top, 8)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(checks) { check in
                    ContrastRow(title: check.title, ratio: check.ratio)
                }
            }
            Spacer()
        }
        .padding(20)
    }

    private var checks: [ContrastCheck] {
        let t = preview
        let bg = t.hex["bg-app"] ?? "#ffffff"
        func ratio(_ a: String, _ b: String) -> Double { contrastRatio(t.hex[a] ?? "#000000", t.hex[b] ?? bg) }
        let speakers = [ratio("speaker-me", "speaker-me-bg"), ratio("speaker-2", "speaker-2-bg"),
                        ratio("speaker-3", "speaker-3-bg"), ratio("speaker-4", "bg-app")].min() ?? 0
        let frame = t.frameHex
        let onFrame = [frame.base, frame.topLeading, frame.topTrailing, frame.bottomLeading]
            .map { contrastRatio(t.frameMutedHex, $0) }.min() ?? 0
        var result = [
            ContrastCheck(title: String(localized: "Akzenttext"), ratio: ratio("accent-text", "bg-app")),
            ContrastCheck(title: String(localized: "Gedämpfter Text"), ratio: ratio("text-muted", "bg-app")),
            ContrastCheck(title: String(localized: "Text auf Knöpfen"), ratio: ratio("on-primary", "primary")),
            ContrastCheck(title: String(localized: "Sprecher"), ratio: speakers),
        ]
        if themes.frameEffect {
            result.append(ContrastCheck(title: String(localized: "Text auf dem Verlauf"), ratio: onFrame))
        }
        return result
    }
}

private struct ContrastCheck: Identifiable {
    let title: String
    let ratio: Double
    var id: String { title }
}

private struct ContrastRow: View {
    let title: String
    let ratio: Double

    var body: some View {
        let good = ratio >= 4.5
        HStack(spacing: 6) {
            Image(systemName: good ? "checkmark.circle" : "exclamationmark.triangle")
                .foregroundStyle(good ? Color.secondary : Color.orange)
            Text(title)
            Spacer()
            Text(String(format: "%.1f : 1", ratio)).monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.callout)
        .help(good ? String(localized: "gut lesbar") : String(localized: "zu schwach"))
    }
}

/// The window as it looks with the gradient frame: sidebar and tabs on the gradient,
/// the note floating on it as a card.
struct FramedThemePreview: View {
    let theme: Theme
    var grain: Double = 0.5

    private static let lineWidths: [CGFloat] = [70, 110, 54, 90]

    var body: some View {
        let frame = theme.onFrame
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 4).fill(frame.surface).frame(height: 14)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(frame.border))
                RoundedRectangle(cornerRadius: 4).fill(theme.color("surface-accent-strong")).frame(height: 12)
                    .overlay(alignment: .leading) { Capsule().fill(theme.accentText).frame(width: 30, height: 4).padding(.leading, 5) }
                ForEach([44, 36, 50, 30], id: \.self) { width in
                    Capsule().fill(frame.textMuted).frame(width: CGFloat(width), height: 4).padding(.leading, 5)
                }
                Spacer()
            }
            .padding(10)
            .frame(width: 92)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 5).fill(frame.bgApp).frame(width: 56, height: 16)
                        .overlay(alignment: .leading) { Capsule().fill(frame.text).frame(width: 30, height: 4).padding(.leading, 7) }
                    Capsule().fill(frame.textMuted).frame(width: 34, height: 4)
                    Spacer()
                    Circle().fill(theme.record).frame(width: 10, height: 10)
                }
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        RoundedRectangle(cornerRadius: 3).fill(theme.text).frame(width: 70, height: 7)
                        Spacer()
                        RoundedRectangle(cornerRadius: 4).fill(theme.primary).frame(width: 30, height: 12)
                            .overlay { Capsule().fill(theme.onPrimary).frame(width: 16, height: 3) }
                    }
                    Capsule().fill(theme.textMuted).frame(width: 90, height: 4)
                    RoundedRectangle(cornerRadius: 4).fill(theme.surfaceAccent).frame(height: 16)
                        .overlay(alignment: .leading) { Capsule().fill(theme.accent).frame(width: 28, height: 5).padding(.leading, 5) }
                    ForEach(0..<4, id: \.self) { index in
                        HStack(spacing: 4) {
                            Capsule().fill(theme.speakerColors[index]).frame(width: 14, height: 5)
                            Capsule().fill(theme.color("text-faint")).frame(width: Self.lineWidths[index], height: 4)
                        }
                    }
                    Spacer()
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(theme.bgApp)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.border))
                .shadow(color: .black.opacity(theme.isDark ? 0.35 : 0.08), radius: 6, y: 2)
            }
            .padding([.top, .trailing, .bottom], 10)
        }
        .background { FrameBackground(theme: theme, grain: grain) }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.25)))
    }
}
