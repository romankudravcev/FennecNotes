import SwiftUI

/// Einstellungen › Vorlagen: the templates on the left, the chosen one in the middle (folders as
/// chips, building blocks to drag into order) and a preview of the note it makes on the right.
/// Changes save by themselves shortly after you stop typing.
struct TemplateSettingsView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.theme) private var theme
    @State private var selectedID: String?
    /// The template being edited; saved to the library shortly after each change.
    @State private var draft: NoteTemplate?
    @State private var saved = true
    @State private var confirmDelete = false

    var body: some View {
        SettingsPageLayout(intro: Text("Wie neue Notizen aufgebaut sind. Jeder Ordner kann seine eigene Vorlage haben.")) {
            HStack(alignment: .top, spacing: 20) {
                templateList.frame(width: 190)
                if let binding = Binding($draft) {
                    TemplateEditor(template: binding, saved: saved,
                                   duplicate: duplicate,
                                   delete: { confirmDelete = true })
                } else {
                    Text("Wähle links eine Vorlage")
                        .font(.inter(13))
                        .foregroundStyle(theme.textMuted)
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .settingsAnchor("templates")
        } aside: {
            if let draft {
                TemplatePreview(template: draft)
            }
        }
        .onAppear {
            if draft == nil { select(library.templates.first?.id) }
        }
        .task(id: draft) {
            // Save shortly after the last change.
            guard let draft, draft != library.templates.first(where: { $0.id == draft.id }) else { saved = true; return }
            saved = false
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            library.saveTemplate(draft)
            saved = true
        }
        .confirmationDialog("Vorlage „\(draft?.name ?? "")“ löschen?", isPresented: $confirmDelete) {
            Button("Löschen", role: .destructive) { deleteSelected() }
        } message: {
            Text("Notizen, die schon damit angelegt wurden, bleiben, wie sie sind.")
        }
    }

    // MARK: List

    private var templateList: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(library.templates) { t in
                TemplateListRow(template: t, selected: t.id == selectedID, rule: ruleSummary(t)) { select(t.id) }
                    .contextMenu {
                        Button("Duplizieren") { select(t.id); duplicate() }
                        if t.id != NoteTemplate.defaultID {
                            Button("Löschen …", role: .destructive) { select(t.id); confirmDelete = true }
                        }
                    }
            }
            Button(action: addTemplate) {
                Label("Neue Vorlage", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .padding(.top, 10)
        }
    }

    private func ruleSummary(_ t: NoteTemplate) -> String {
        if !t.folders.isEmpty { return t.folders.map { $0.replacingOccurrences(of: "/", with: " › ") }.joined(separator: ", ") }
        return t.id == NoteTemplate.defaultID ? String(localized: "Alle übrigen Meetings") : String(localized: "Kein Ordner zugewiesen")
    }

    /// Switches templates; unsaved changes of the one left are saved right away.
    private func select(_ id: String?) {
        if let draft, draft != library.templates.first(where: { $0.id == draft.id }) {
            library.saveTemplate(draft)
        }
        selectedID = id
        draft = library.templates.first { $0.id == id }
        saved = true
    }

    private func addTemplate() {
        let t = NoteTemplate(id: "t-\(UUID().uuidString.prefix(8).lowercased())", name: String(localized: "Neue Vorlage"),
                             blocks: [.init(kind: .heading), .init(kind: .summary), .init(kind: .actionItems), .init(kind: .myNotes)])
        library.saveTemplate(t)
        select(t.id)
    }

    private func duplicate() {
        guard var copy = draft else { return }
        copy.id = "t-\(UUID().uuidString.prefix(8).lowercased())"
        copy.name += String(localized: " (Kopie)")
        copy.folders = []
        copy.blocks = copy.blocks.map { NoteTemplate.Block(kind: $0.kind, text: $0.text) }
        library.saveTemplate(copy)
        select(copy.id)
    }

    private func deleteSelected() {
        guard let t = draft, t.id != NoteTemplate.defaultID else { return }
        let index = library.templates.firstIndex { $0.id == t.id } ?? 0
        draft = nil
        library.deleteTemplate(t)
        let rest = library.templates.filter { $0.id != t.id }
        select(rest.isEmpty ? nil : rest[min(index, rest.count - 1)].id)
    }
}

private struct TemplateListRow: View {
    let template: NoteTemplate
    let selected: Bool
    let rule: String
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(template.name)
                        .font(.inter(13.5, selected ? .semibold : .regular))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    if template.id == NoteTemplate.defaultID { Pill(text: Text("Standard")) }
                }
                Text(rule)
                    .font(.inter(12))
                    .foregroundStyle(selected ? theme.textSecondary : theme.textMuted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? theme.color("surface-accent-strong") : (hovering ? theme.bgSubtle : .clear),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: Editor

private struct TemplateEditor: View {
    @Binding var template: NoteTemplate
    let saved: Bool
    let duplicate: () -> Void
    let delete: () -> Void
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.theme) private var theme
    @State private var endTargeted = false

    private var isDefault: Bool { template.id == NoteTemplate.defaultID }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                TextField("Name", text: $template.name)
                    .textFieldStyle(.plain)
                    .font(.display(18))
                    .padding(.bottom, 5)
                    .overlay(alignment: .bottom) { Rectangle().fill(theme.borderStrong).frame(height: 1) }
                Button("Duplizieren", action: duplicate)
                Button(action: delete) { Image(systemName: "trash") }
                    .disabled(isDefault)
                    .help(isDefault ? Text("Die Standardvorlage bleibt immer da.") : Text("Vorlage löschen"))
                    .accessibilityLabel(Text("Vorlage löschen"))
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Automatisch für").groupLabel(theme.textMuted)
                FlowLayout(spacing: 6) {
                    if isDefault && template.folders.isEmpty {
                        Text("Alle Meetings, für deren Ordner keine andere Vorlage gewählt ist.")
                            .font(.inter(12.5))
                            .foregroundStyle(theme.textSecondary)
                    }
                    ForEach(template.folders, id: \.self) { path in
                        FolderChip(path: path, missing: !folderPaths.contains(path)) {
                            template.folders.removeAll { $0 == path }
                        }
                    }
                    addFolderMenu
                }
                if !(isDefault && template.folders.isEmpty) {
                    Text("Neue Meetings in diesen Ordnern und ihren Unterordnern bekommen diese Vorlage.")
                        .font(.inter(12))
                        .foregroundStyle(theme.textMuted)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Aufbau").groupLabel(theme.textMuted)
                VStack(spacing: 6) {
                    ForEach($template.blocks) { $block in
                        let id = block.id
                        let index = template.blocks.firstIndex { $0.id == id } ?? 0
                        BlockRow(block: $block,
                                 canMoveUp: index > 0,
                                 canMoveDown: index < template.blocks.count - 1,
                                 move: { offset in move(id, by: offset) },
                                 dropBefore: { dragged in moveBlock(dragged, before: id) },
                                 remove: { withAnimation(.smooth(duration: 0.2)) { template.blocks.removeAll { $0.id == id } } })
                    }
                    if template.blocks.isEmpty {
                        Text("Noch keine Bausteine.")
                            .font(.inter(13))
                            .foregroundStyle(theme.textMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                // Dropping below the last block moves it to the end.
                Rectangle()
                    .fill(endTargeted ? theme.accent : .clear)
                    .frame(height: 2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle().inset(by: -6))
                    .dropDestination(for: String.self) { items, _ in
                        guard let dragged = items.first.flatMap(UUID.init) else { return false }
                        moveBlock(dragged, before: nil)
                        return true
                    } isTargeted: { endTargeted = $0 }
                FlowLayout(spacing: 6) {
                    Text("Hinzufügen:").font(.inter(12)).foregroundStyle(theme.textMuted)
                    ForEach(NoteTemplate.BlockKind.allCases) { kind in
                        Button(kind.label) {
                            withAnimation(.smooth(duration: 0.2)) { template.blocks.append(.init(kind: kind)) }
                        }
                        .buttonStyle(ChipButtonStyle())
                    }
                }
            }

            HStack(alignment: .firstTextBaseline) {
                Text("{title} und {date} werden ersetzt. Ziehen am Griff ändert die Reihenfolge.")
                Spacer(minLength: 12)
                (saved ? Text("Gespeichert") : Text("Wird gespeichert …")).fixedSize()
            }
            .font(.inter(12))
            .foregroundStyle(theme.textMuted)
            .padding(.top, 10)
            .overlay(alignment: .top) { Rectangle().fill(theme.color("divider")).frame(height: 1) }
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(theme.border))
    }

    /// Folders to pick from, as paths relative to the library.
    private var folderPaths: [String] {
        func walk(_ nodes: [FolderNode]) -> [String] {
            nodes.flatMap { [library.relativePath($0.url)] + walk($0.children) }
        }
        return walk(library.tree)
    }

    private var addFolderMenu: some View {
        let available = folderPaths.filter { !template.folders.contains($0) }
        return Menu {
            if available.isEmpty {
                folderPaths.isEmpty ? Text("Noch keine Ordner angelegt") : Text("Alle Ordner sind schon gewählt")
            }
            ForEach(available, id: \.self) { path in
                Button(path.replacingOccurrences(of: "/", with: " › ")) { template.folders.append(path) }
            }
        } label: {
            Text("+ Ordner")
                .font(.inter(12.5, .medium))
                .foregroundStyle(theme.textSecondary)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .overlay(Capsule().strokeBorder(theme.borderStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func move(_ id: UUID, by offset: Int) {
        guard let index = template.blocks.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard template.blocks.indices.contains(target) else { return }
        withAnimation(.smooth(duration: 0.2)) { template.blocks.swapAt(index, target) }
    }

    /// Drag and drop: puts a block in front of another one, or at the end (`target` nil).
    private func moveBlock(_ id: UUID, before target: UUID?) {
        guard id != target, let from = template.blocks.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.smooth(duration: 0.22)) {
            let block = template.blocks.remove(at: from)
            let to = target.flatMap { t in template.blocks.firstIndex { $0.id == t } } ?? template.blocks.count
            template.blocks.insert(block, at: to)
        }
    }
}

private struct FolderChip: View {
    let path: String
    let missing: Bool
    let remove: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 5) {
            if missing {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9)).foregroundStyle(.orange)
            }
            Text(verbatim: path.replacingOccurrences(of: "/", with: " › "))
                .font(.inter(12.5))
                .foregroundStyle(missing ? theme.textMuted : theme.text)
                .strikethrough(missing)
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.textMuted)
            .accessibilityLabel(Text("\(path) entfernen"))
        }
        .padding(.leading, 10).padding(.trailing, 5).padding(.vertical, 3)
        .background(theme.bgSubtle, in: Capsule())
        .overlay(Capsule().stroke(theme.borderStrong))
        .help(missing ? Text("Diesen Ordner gibt es nicht mehr.") : Text(verbatim: path))
    }
}

private struct ChipButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ChipBody(configuration: configuration)
    }

    private struct ChipBody: View {
        let configuration: Configuration
        @Environment(\.theme) private var theme
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.inter(12, .medium))
                .foregroundStyle(theme.textSecondary)
                .padding(.horizontal, 10).padding(.vertical, 3)
                .background(hovering || configuration.isPressed ? theme.bgSubtle : .clear, in: Capsule())
                .overlay(Capsule().stroke(theme.borderStrong))
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }
    }
}

/// One building block: a grip to drag it, its kind, its text where it has one.
private struct BlockRow: View {
    @Binding var block: NoteTemplate.Block
    let canMoveUp: Bool
    let canMoveDown: Bool
    let move: (Int) -> Void
    let dropBefore: (UUID) -> Void
    let remove: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                grip
                Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(theme.textMuted).frame(width: 16)
                Text(block.kind.label).font(.inter(13.5)).foregroundStyle(theme.text)
                if block.kind.isAutomatic {
                    Pill(text: Text("automatisch"), tint: theme.color("accent-text-strong"))
                }
                Spacer(minLength: 4)
                Button(action: remove) { Image(systemName: "trash").font(.system(size: 11.5)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.textMuted)
                    .opacity(hovering ? 1 : 0)
                    .help("Entfernen")
                    .accessibilityLabel(Text("\(block.kind.label) entfernen"))
            }
            if block.kind == .heading || block.kind == .text {
                TextField(block.kind == .heading ? "{title} · {date}" : String(localized: "Markdown, z. B. ## Agenda"), text: $block.text, axis: .vertical)
                    .font(.mono(12.5))
                    .lineLimit(1...6)
                    .textFieldStyle(.roundedBorder)
                    .padding(.leading, 26)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(block.kind.isAutomatic ? theme.surfaceAuto : theme.bgApp.opacity(0.5),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(block.kind.isAutomatic ? theme.borderAuto : theme.color("divider")))
        .overlay(alignment: .top) {
            if targeted { Capsule().fill(theme.accent).frame(height: 2).offset(y: -4) }
        }
        .onHover { hovering = $0 }
        .dropDestination(for: String.self) { items, _ in
            guard let dragged = items.first.flatMap(UUID.init) else { return false }
            dropBefore(dragged)
            return true
        } isTargeted: { targeted = $0 }
        .contextMenu {
            Button("Nach oben") { move(-1) }.disabled(!canMoveUp)
            Button("Nach unten") { move(1) }.disabled(!canMoveDown)
            Divider()
            Button("Entfernen", role: .destructive, action: remove)
        }
        .accessibilityAction(named: Text("Nach oben")) { if canMoveUp { move(-1) } }
        .accessibilityAction(named: Text("Nach unten")) { if canMoveDown { move(1) } }
    }

    /// Drag here to change the order (the text fields keep their own mouse handling).
    private var grip: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(hovering ? theme.textSecondary : theme.color("text-faint"))
            .frame(width: 16, height: 22)
            .contentShape(Rectangle())
            .pointerStyle(.grabIdle)
            .draggable(block.id.uuidString) {
                Text(block.kind.label)
                    .font(.inter(13, .medium))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 8))
            }
            .help("Ziehen, um die Reihenfolge zu ändern")
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch block.kind {
        case .heading: return "textformat.size"
        case .summary: return "text.alignleft"
        case .decisions: return "checkmark.seal"
        case .actionItems: return "checklist"
        case .openQuestions: return "questionmark.bubble"
        case .participants: return "person.2"
        case .text: return "text.quote"
        case .myNotes: return "square.and.pencil"
        }
    }
}

// MARK: Preview

/// The note a new meeting would start with, drawn from the template as it is being edited.
private struct TemplatePreview: View {
    let template: NoteTemplate
    @Environment(\.theme) private var theme

    private var sampleTitle: String { String(localized: "Beispiel-Meeting") }
    private var sampleDate: String { Date().formatted(date: .abbreviated, time: .omitted) }

    private func fill(_ text: String) -> String {
        text.replacingOccurrences(of: "{title}", with: sampleTitle).replacingOccurrences(of: "{date}", with: sampleDate)
    }

    var body: some View {
        AsideCard(title: "Vorschau der Notiz") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(template.blocks) { block in
                    blockView(block)
                }
                if template.blocks.isEmpty {
                    Text("Die Notiz beginnt leer.")
                        .font(.inter(12.5))
                        .foregroundStyle(theme.textMuted)
                }
            }
            .animation(.smooth(duration: 0.2), value: template.blocks)
        }
    }

    @ViewBuilder
    private func blockView(_ block: NoteTemplate.Block) -> some View {
        switch block.kind {
        case .heading:
            Text(verbatim: fill(block.text.isEmpty ? "{title} · {date}" : block.text))
                .font(.display(17))
                .foregroundStyle(theme.text)
                .fixedSize(horizontal: false, vertical: true)
        case .text:
            MarkdownSketch(text: fill(block.text))
        case .myNotes:
            VStack(alignment: .leading, spacing: 6) {
                Text(NoteTemplate.BlockKind.myNotes.label).font(.display(14)).foregroundStyle(theme.text)
                Rectangle().fill(theme.accent).frame(width: 2, height: 18)
            }
        default:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(block.kind == .actionItems ? String(localized: "Aufgaben") : block.kind.label)
                        .font(.inter(12.5, .semibold))
                        .foregroundStyle(theme.text)
                    Spacer(minLength: 4)
                    Pill(text: Text("automatisch"), tint: theme.color("accent-text-strong"))
                }
                placeholder(for: block.kind)
            }
            .padding(10)
            .background(theme.surfaceAuto, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme.borderAuto, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        }
    }

    @ViewBuilder
    private func placeholder(for kind: NoteTemplate.BlockKind) -> some View {
        switch kind {
        case .participants:
            Text("aus dem Kalender").font(.inter(11.5)).foregroundStyle(theme.textMuted)
        case .actionItems:
            VStack(alignment: .leading, spacing: 5) {
                ForEach([0.7, 0.5], id: \.self) { width in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).stroke(theme.borderStrong).frame(width: 9, height: 9)
                        skeleton(width)
                    }
                }
            }
        default:
            VStack(alignment: .leading, spacing: 5) {
                skeleton(0.95)
                skeleton(0.75)
            }
        }
    }

    private func skeleton(_ fraction: CGFloat) -> some View {
        GeometryReader { proxy in
            Capsule().fill(theme.border).frame(width: proxy.size.width * fraction, height: 5)
        }
        .frame(height: 5)
    }
}

/// A rough rendering of a fixed text block: headings, bullets, tables, plain lines.
private struct MarkdownSketch: View {
    let text: String
    @Environment(\.theme) private var theme

    var body: some View {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                lineView(line)
            }
        }
    }

    @ViewBuilder
    private func lineView(_ line: String) -> some View {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("#") {
            Text(verbatim: trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))
                .font(.display(14)).foregroundStyle(theme.text)
        } else if trimmed.hasPrefix("- ") || trimmed == "-" {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "•").foregroundStyle(theme.textMuted)
                Text(verbatim: String(trimmed.dropFirst(1)).trimmingCharacters(in: .whitespaces))
                    .foregroundStyle(theme.textSecondary)
            }
            .font(.inter(12.5))
        } else if trimmed.hasPrefix("|") {
            Text(verbatim: trimmed).font(.mono(11)).foregroundStyle(theme.textMuted).lineLimit(1)
        } else if !trimmed.isEmpty {
            Text(verbatim: trimmed).font(.inter(12.5)).foregroundStyle(theme.textSecondary)
        }
    }
}
