import SwiftUI

/// Meetings of the selected folder, shown under the folders in the sidebar (as in the design).
struct MeetingListSection: View {
    let search: String
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.theme) private var theme
    @State private var renaming: MeetingRef?
    @State private var nameInput = ""

    private var title: String {
        if !search.isEmpty { return String(localized: "Suchergebnisse") }
        return app.sidebarSelection?.folderURL?.lastPathComponent ?? String(localized: "Alle Meetings")
    }

    private var meetings: [MeetingRef] {
        // Search looks through the whole library, not just the selected folder.
        guard !search.isEmpty else { return app.visibleMeetings }
        return library.meetings.filter { library.matches($0, query: search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).groupLabel(theme.textMuted)
                Spacer()
                Button { app.newNote() } label: {
                    Image(systemName: "square.and.pencil").font(.system(size: 12)).frame(width: 24, height: 24)
                }
                .buttonStyle(.plain).foregroundStyle(theme.textMuted).help("Neue Notiz (⌘N)")
            }
            .padding(.horizontal, 8)

            if meetings.isEmpty {
                (search.isEmpty ? Text("Noch keine Meetings in diesem Ordner.") : Text("Keine Treffer."))
                    .font(.inter(12)).foregroundStyle(theme.textMuted)
                    .padding(.horizontal, 10).padding(.vertical, 6)
            }
            ForEach(meetings) { meeting in
                MeetingRow(meeting: meeting,
                           snippet: search.isEmpty ? nil : library.snippet(meeting, query: search),
                           selected: app.selectedMeetingID == meeting.url) {
                    app.selectedMeetingID = meeting.url
                }
                .draggable(meeting.url)
                .contextMenu { MeetingMenuItems(meeting: meeting) { nameInput = meeting.info.title; renaming = meeting } }
            }
        }
        .alert("Meeting umbenennen", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Titel", text: $nameInput)
            Button("Umbenennen") {
                if let meeting = renaming { library.rename(meeting, to: nameInput) }
                renaming = nil
            }
            Button("Abbrechen", role: .cancel) { renaming = nil }
        }
    }

}

/// Right-click menu of a note, shared by the tree and the search results.
struct MeetingMenuItems: View {
    let meeting: MeetingRef
    let rename: () -> Void
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        Button("In neuem Tab öffnen") { app.open(meeting, newTab: true) }
        Button("Umbenennen …", action: rename)
        Menu("Verschieben nach") {
            Button("Bibliothek (oberste Ebene)") { library.move(meeting, to: nil) }
            Divider()
            ForEach(flatFolders(library.tree)) { folder in
                Button(String(repeating: "   ", count: folder.depth) + folder.name) { library.move(meeting, to: folder.url) }
            }
        }
        Toggle("Audio dauerhaft behalten", isOn: Binding(get: { meeting.info.keepAudio },
                                                          set: { value in library.updateInfo(meeting) { $0.keepAudio = value } }))
        Button("Im Finder zeigen") { library.revealInFinder(meeting.url) }
        Divider()
        Button("In den Papierkorb", role: .destructive) {
            app.closeTab(meeting.info.id)
            library.trash(meeting.url)
        }
    }

    private struct FolderChoice: Identifiable {
        var url: URL
        var name: String
        var depth: Int
        var id: URL { url }
    }

    private func flatFolders(_ nodes: [FolderNode], depth: Int = 0) -> [FolderChoice] {
        nodes.flatMap { [FolderChoice(url: $0.url, name: $0.name, depth: depth)] + flatFolders($0.children, depth: depth + 1) }
    }
}

private struct MeetingRow: View {
    let meeting: MeetingRef
    let snippet: String?
    let selected: Bool
    let select: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 2) {
                Text(meeting.info.title)
                    .font(.inter(14, selected ? .semibold : .medium))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Text(subtitle).font(.inter(12)).foregroundStyle(theme.textMuted).lineLimit(1)
                if let snippet {
                    Text(snippet).font(.inter(12)).foregroundStyle(theme.textSecondary).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .contentShape(Rectangle())
            .background(selected ? theme.surface : (hovering ? theme.bgSubtle : .clear), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? theme.border : .clear))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var subtitle: String {
        let date = meeting.info.createdAt
        let calendar = Calendar.current
        let day: String
        if calendar.isDateInToday(date) { day = date.formatted(date: .omitted, time: .shortened) }
        else if calendar.isDateInYesterday(date) { day = String(localized: "Gestern") }
        else { day = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
        var parts = [sourceName, day]
        if meeting.info.durationSeconds > 0 { parts.append(String(localized: "\(Int(meeting.info.durationSeconds / 60)) Min")) }
        return parts.joined(separator: " · ")
    }

    private var sourceName: String {
        switch meeting.info.source {
        case "teams": return "Teams"
        case "slack": return "Slack Huddle"
        case "mic": return String(localized: "Mikrofon")
        default: return String(localized: "Notiz")
        }
    }
}
