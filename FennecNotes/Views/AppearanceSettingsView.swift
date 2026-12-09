import SwiftUI

/// Einstellungen › Darstellung: the themes as cards (light/dark right on Graphite & Lime, a card
/// for a new theme in the grid), the gradient frame, and a live preview of the window.
struct AppearanceSettingsView: View {
    @EnvironmentObject private var themes: ThemeStore
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var editing: CustomThemeSpec?

    private let presetIDs = ["graphite", "sage", "coral", "violet"]

    private func newThemeID() -> String { "custom-\(UUID().uuidString.prefix(8).lowercased())" }

    var body: some View {
        SettingsPageLayout(intro: Text("Farben und Hintergrund des Fensters. Eigene Themes liegen in der Bibliothek und synchronisieren mit.")) {
            SettingsSection("Theme") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 14)], spacing: 14) {
                    ForEach(presetIDs, id: \.self) { id in
                        if let preset = themes.builtIn.first(where: { $0.id == id }) {
                            presetCard(preset)
                        }
                    }
                    ForEach(themes.custom) { spec in
                        customCard(spec)
                    }
                    NewThemeCard { startNewTheme() }
                }
            }
            .settingsAnchor("theme")

            SettingsSection("Hintergrund") {
                VStack(alignment: .leading, spacing: 8) {
                    SettingsCard {
                        SettingsToggleRow("Farbverlauf mit Körnung",
                                          detail: "Seitenleiste und Tabs liegen auf einem weichen Verlauf, die Notiz schwebt als Karte darüber.",
                                          isOn: $themes.frameEffect)
                        CardDivider()
                        SettingsRow("Körnung") {
                            HStack(spacing: 8) {
                                Text("fein").font(.inter(12)).foregroundStyle(theme.textMuted)
                                Slider(value: $themes.frameGrain, in: 0...1)
                                    .frame(width: 220)
                                    .tint(theme.accent)
                                    .accessibilityLabel(Text("Körnung"))
                                Text("grob").font(.inter(12)).foregroundStyle(theme.textMuted)
                            }
                        }
                        .disabled(!themes.frameEffect)
                        .opacity(themes.frameEffect ? 1 : 0.5)
                    }
                    Text("Mit „Transparenz reduzieren“ (Bedienungshilfen) bleibt der Rahmen schlicht.")
                        .font(.inter(12))
                        .foregroundStyle(theme.textMuted)
                        .padding(.leading, 4)
                }
            }
            .settingsAnchor("frame")
        } aside: {
            AsideCard(title: "Vorschau") {
                Group {
                    if themes.frameEffect && !reduceTransparency {
                        FramedThemePreview(theme: themes.current, grain: themes.frameGrain)
                    } else {
                        ThemePreview(theme: themes.current)
                    }
                }
                .frame(height: 200)
                .animation(.smooth(duration: 0.3), value: themes.current.id)
                Text(verbatim: displayName(themes.current))
                    .font(.inter(13, .medium))
                    .foregroundStyle(theme.text)
                Text("Ändert sich sofort, während du auswählst.")
                    .font(.inter(12))
                    .foregroundStyle(theme.textMuted)
            }
        }
        .sheet(item: $editing) { spec in
            ThemeEditor(spec: spec) { saved in
                try? themes.save(saved)
                themes.selectedID = saved.id
                editing = nil
            } onCancel: { editing = nil }
            .environmentObject(themes)
        }
    }

    private func displayName(_ theme: Theme) -> String {
        localizedDynamic(theme.name)
    }

    // MARK: Cards

    @ViewBuilder
    private func presetCard(_ preset: Theme) -> some View {
        if preset.id == "graphite" {
            // Graphite & Lime comes in dark and light: the switch sits on its card.
            let light = themes.current.id == "graphite-light"
            let shown = light ? (themes.builtIn.first { $0.id == "graphite-light" } ?? preset) : preset
            ThemeCard(theme: shown, title: Text(verbatim: localizedDynamic(preset.name.replacingOccurrences(of: " (dunkel)", with: ""))),
                      selected: themes.current.id == "graphite" || light) {
                if !themes.current.id.hasPrefix("graphite") { themes.selectedID = "graphite" }
            } accessory: {
                Picker("Hell oder dunkel", selection: Binding(
                    get: { light ? "graphite-light" : "graphite" },
                    set: { themes.selectedID = $0 })) {
                    Text("Dunkel").tag("graphite")
                    Text("Hell").tag("graphite-light")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .fixedSize()
            }
        } else {
            ThemeCard(theme: preset, title: Text(verbatim: localizedDynamic(preset.name)),
                      selected: themes.current.id == preset.id) {
                themes.selectedID = preset.id
            } accessory: { EmptyView() }
        }
    }

    private func customCard(_ spec: CustomThemeSpec) -> some View {
        let derived = ThemeCatalog.derive(spec, from: themes.base(for: spec))
        return ThemeCard(theme: derived, title: Text(verbatim: spec.name), selected: themes.current.id == spec.id) {
            themes.selectedID = spec.id
        } accessory: {
            HStack(spacing: 6) {
                Pill(text: Text("eigenes"))
                Button { editing = spec } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(theme.bgSubtle, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("Bearbeiten …")
                .accessibilityLabel(Text("\(spec.name) bearbeiten"))
            }
        }
        .contextMenu {
            Button("Bearbeiten …") { editing = spec }
            Button("Duplizieren") {
                var copy = spec
                copy.id = newThemeID()
                copy.name += String(localized: " (Kopie)")
                editing = copy
            }
            Button("Löschen", role: .destructive) { themes.delete(spec) }
        }
    }

    /// Starts from the theme in use, so tweaking it is one step.
    private func startNewTheme() {
        let current = themes.current
        if var copy = themes.custom.first(where: { $0.id == current.id }) {
            copy.id = newThemeID()
            copy.name += String(localized: " (Kopie)")
            editing = copy
        } else {
            editing = CustomThemeSpec(id: newThemeID(), name: String(localized: "Mein Theme"),
                                      base: current.id, accent: current.hex["accent"]?.uppercased() ?? "#4FD1C5")
        }
    }
}

/// A theme to pick: a small window in its colors, its name, and room for a control.
private struct ThemeCard<Accessory: View>: View {
    let theme: Theme
    let title: Text
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let accessory: Accessory
    @Environment(\.theme) private var current

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: action) {
                ThemePreview(theme: theme)
                    .frame(height: 84)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityAddTraits(selected ? .isSelected : [])
            HStack(spacing: 6) {
                title
                    .font(.inter(13, .semibold))
                    .foregroundStyle(current.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                accessory
            }
            .frame(height: 24)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
        }
        .padding(8)
        .background(current.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(selected ? current.accent : current.border, lineWidth: selected ? 2 : 1))
    }
}

/// The last card in the grid: a new theme, starting from the one in use.
private struct NewThemeCard: View {
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .medium))
                Text("Neues Theme").font(.inter(13, .medium))
                Text("startet vom aktiven Theme").font(.inter(11.5)).foregroundStyle(theme.textMuted)
            }
            .foregroundStyle(theme.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 132)
            .background(hovering ? theme.bgSubtle : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.borderStrong, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A tiny window drawn with the theme's tokens.
struct ThemePreview: View {
    let theme: Theme
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 3).fill(theme.color("surface-accent-strong")).frame(height: 8)
                RoundedRectangle(cornerRadius: 3).fill(theme.borderStrong).frame(width: 30, height: 5)
                RoundedRectangle(cornerRadius: 3).fill(theme.borderStrong).frame(width: 24, height: 5)
                Spacer()
            }
            .padding(6).frame(width: 52).background(theme.bgSidebar)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    RoundedRectangle(cornerRadius: 3).fill(theme.text).frame(width: 40, height: 6)
                    Spacer()
                    RoundedRectangle(cornerRadius: 3).fill(theme.primary).frame(width: 20, height: 9)
                }
                RoundedRectangle(cornerRadius: 4).fill(theme.surface).frame(height: 16)
                    .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 3).fill(theme.accent).frame(width: 24, height: 5).padding(.leading, 4) }
                HStack(spacing: 3) { Capsule().fill(theme.speakerColors[1]).frame(width: 12, height: 4); Capsule().fill(theme.color("text-faint")).frame(height: 4) }
                HStack(spacing: 3) { Capsule().fill(theme.speakerColors[0]).frame(width: 9, height: 4); Capsule().fill(theme.color("text-faint")).frame(width: 40, height: 4) }
                Spacer()
            }
            .padding(6)
        }
        .background(theme.bgApp)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.border))
    }
}
