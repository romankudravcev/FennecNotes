import AppKit
import SwiftUI

/// The library as a file tree, like Obsidian: folders open and close in place and show
/// their notes inside. Folders are real directories, so Finder and sync see the same thing.
struct SidebarView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.theme) private var theme

    @State private var search = ""
    @State private var newFolderParent: URL?? = nil
    @State private var renaming: FolderNode?
    @State private var renamingNote: MeetingRef?
    @State private var nameInput = ""
    /// Where a drag would land right now: a folder's path, or `rootDropID` for the top level.
    @State private var dropTarget: String?
    private static let rootDropID = "<root>"
    /// Open folders, as paths relative to the library, so it survives restarts and library moves.
    @AppStorage("expandedFolders") private var expandedRaw = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            searchField
                .padding(.horizontal, 12).padding(.top, 2).padding(.bottom, 6)
            SidebarAskRow()
                .padding(.horizontal, 12).padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    if search.isEmpty {
                        treeHeader
                        ForEach(treeItems) { item in
                            switch item {
                            case .folder(let node, let depth):
                                TreeFolderRow(name: node.name, count: node.totalCount, depth: depth,
                                              expanded: isExpanded(node.url),
                                              target: app.sidebarSelection == .folder(node.url),
                                              dropHighlight: dropTarget == dropID(node.url)) {
                                    toggle(node.url)
                                    app.sidebarSelection = .folder(node.url)
                                }
                                .draggable(node.url)
                                .contextMenu { folderMenu(node) }
                                .dropDestination(for: URL.self) { urls, _ in
                                    drop(urls, into: node.url)
                                } isTargeted: { trackDrop($0, dropID(node.url)) }
                            case .note(let meeting, let depth):
                                TreeNoteRow(meeting: meeting, depth: depth,
                                            selected: app.selectedMeetingID == meeting.url) {
                                    // ⌘-click opens the note in a new tab, like in a browser.
                                    app.open(meeting, newTab: NSEvent.modifierFlags.contains(.command))
                                    app.sidebarSelection = folderSelection(meeting.folderURL)
                                }
                                .draggable(meeting.url)
                                // Dropping on a note puts things next to it, in the same folder.
                                .dropDestination(for: URL.self) { urls, _ in
                                    drop(urls, into: folderOrRoot(meeting.folderURL))
                                } isTargeted: { trackDrop($0, dropID(folderOrRoot(meeting.folderURL))) }
                                .contextMenu {
                                    MeetingMenuItems(meeting: meeting) { nameInput = meeting.info.title; renamingNote = meeting }
                                }
                            }
                        }
                        if library.meetings.isEmpty && library.tree.isEmpty {
                            Text("Noch keine Notizen. Starte eine Aufnahme oder lege mit ⌘N eine Notiz an.")
                                .font(.inter(12)).foregroundStyle(theme.textMuted)
                                .padding(.horizontal, 10).padding(.vertical, 8)
                        }
                    } else {
                        MeetingListSection(search: search)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
            .background(dropTarget == Self.rootDropID ? theme.accent.opacity(0.06) : .clear)
            // Dropping on the empty space below the tree moves notes and folders to the top level.
            .dropDestination(for: URL.self) { urls, _ in
                drop(urls, into: nil)
            } isTargeted: { trackDrop($0, Self.rootDropID) }

            bottomLinks
        }
        .background(theme.bgSidebar)
        .onChange(of: app.selectedMeetingID) { _, url in
            if let url { reveal(url.deletingLastPathComponent()) }
        }
        .alert("Neuer Ordner", isPresented: Binding(get: { newFolderParent != nil }, set: { if !$0 { newFolderParent = nil } })) {
            TextField("Name", text: $nameInput)
            Button("Anlegen") {
                if let parent = newFolderParent, let url = library.createFolder(named: nameInput, in: parent) {
                    if let parent { setExpanded(parent, true) }
                    app.sidebarSelection = .folder(url)
                }
                newFolderParent = nil
            }
            Button("Abbrechen", role: .cancel) { newFolderParent = nil }
        }
        .alert("Ordner umbenennen", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $nameInput)
            Button("Umbenennen") {
                if let node = renaming, let url = library.renameFolder(node.url, to: nameInput) {
                    folderMoved(from: node.url, to: url)
                }
                renaming = nil
            }
            Button("Abbrechen", role: .cancel) { renaming = nil }
        }
        .alert("Notiz umbenennen", isPresented: Binding(get: { renamingNote != nil }, set: { if !$0 { renamingNote = nil } })) {
            TextField("Titel", text: $nameInput)
            Button("Umbenennen") {
                if let meeting = renamingNote { library.rename(meeting, to: nameInput) }
                renamingNote = nil
            }
            Button("Abbrechen", role: .cancel) { renamingNote = nil }
        }
    }

    /// "Notizen" with buttons for a new note, a new folder and closing all folders.
    /// Also the drop target for the top level, which is always visible, unlike empty space below a long tree.
    private var treeHeader: some View {
        HStack(spacing: 2) {
            Text("Notizen").groupLabel(dropTarget == Self.rootDropID ? theme.accentText : theme.textMuted)
            Spacer()
            headerButton("square.and.pencil", help: "Neue Notiz im ausgewählten Ordner (⌘N)") { app.newNote() }
            // Always top level: subfolders come from the folder's context menu, so a new folder
            // never ends up inside whatever folder happened to be clicked last.
            headerButton("folder.badge.plus", help: "Neuer Ordner (Unterordner per Rechtsklick auf einen Ordner)") { startNewFolder(in: nil) }
            headerButton("chevron.up.chevron.down", help: "Alle Ordner zuklappen") { expandedRaw = "" }
        }
        .padding(.leading, 8).padding(.bottom, 4)
        .background(dropTarget == Self.rootDropID ? theme.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture { app.sidebarSelection = .all }
        .dropDestination(for: URL.self) { urls, _ in
            drop(urls, into: nil)
        } isTargeted: { trackDrop($0, Self.rootDropID) }
    }

    private func headerButton(_ symbol: String, help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium)).frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(theme.textMuted).help(help)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(theme.textMuted)
            TextField("Meetings, Personen, Text …", text: $search)
                .textFieldStyle(.plain)
                .font(.inter(13))
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(theme.textMuted)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.borderStrong))
    }

    /// Bottom-left: the next calendar meeting (if any), then the record button and settings.
    private var bottomLinks: some View {
        VStack(spacing: 0) {
            NextMeetingLine()
            Rectangle().fill(theme.border).frame(height: 1)
            HStack(spacing: 6) {
                RecordControl()
                Button { app.openSettings() } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14))
                        .foregroundStyle(theme.textMuted)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Text("Einstellungen (⌘,)"))
            }
            .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 10)
        }
    }

    // MARK: Tree

    private enum TreeItem: Identifiable {
        case folder(FolderNode, depth: Int)
        case note(MeetingRef, depth: Int)

        var id: String {
            switch self {
            case .folder(let node, _): return "f:" + node.url.standardizedFileURL.path
            case .note(let meeting, _): return "n:" + meeting.url.standardizedFileURL.path
            }
        }
    }

    /// Folders first (alphabetical, as in Finder), then the notes in that folder, newest first.
    private var treeItems: [TreeItem] {
        let byFolder = Dictionary(grouping: library.meetings) { $0.folderURL.standardizedFileURL.path }
        func notes(in folder: URL, depth: Int) -> [TreeItem] {
            (byFolder[folder.standardizedFileURL.path] ?? [])
                .sorted { $0.info.createdAt > $1.info.createdAt }
                .map { .note($0, depth: depth) }
        }
        func walk(_ nodes: [FolderNode], parent: URL, depth: Int) -> [TreeItem] {
            nodes.flatMap { node -> [TreeItem] in
                let inside = isExpanded(node.url) ? walk(node.children, parent: node.url, depth: depth + 1) : []
                return [.folder(node, depth: depth)] + inside
            } + notes(in: parent, depth: depth)
        }
        return walk(library.tree, parent: library.root, depth: 0)
    }

    private var expanded: Set<String> {
        Set(expandedRaw.split(separator: "\n").map(String.init))
    }

    private func isExpanded(_ url: URL) -> Bool {
        expanded.contains(library.relativePath(url))
    }

    private func setExpanded(_ url: URL, _ open: Bool) {
        var set = expanded
        let key = library.relativePath(url)
        guard !key.isEmpty, !key.hasPrefix("/") else { return }
        if open { set.insert(key) } else { set.remove(key) }
        expandedRaw = set.sorted().joined(separator: "\n")
    }

    private func toggle(_ url: URL) {
        withAnimation(.smooth(duration: 0.25)) { setExpanded(url, !isExpanded(url)) }
    }

    /// Opens every folder above a note, so a note selected elsewhere (new recording, search)
    /// is visible in the tree.
    private func reveal(_ folder: URL) {
        let rootPath = library.root.standardizedFileURL.path
        var url = folder.standardizedFileURL
        var set = expanded
        while url.path.hasPrefix(rootPath + "/") {
            set.insert(library.relativePath(url))
            url = url.deletingLastPathComponent().standardizedFileURL
        }
        let raw = set.sorted().joined(separator: "\n")
        if raw != expandedRaw { expandedRaw = raw }
    }

    private func folderSelection(_ folder: URL) -> SidebarItem {
        folder.standardizedFileURL == library.root.standardizedFileURL ? .all : .folder(folder)
    }

    @ViewBuilder
    private func folderMenu(_ node: FolderNode) -> some View {
        Button("Neue Notiz hier") {
            app.sidebarSelection = .folder(node.url)
            setExpanded(node.url, true)
            app.newNote()
        }
        Button("Neuer Unterordner") { startNewFolder(in: node.url) }
        Button("Umbenennen …") { nameInput = node.name; renaming = node }
        Button("Im Finder zeigen") { library.revealInFinder(node.url) }
        Divider()
        Button("In den Papierkorb", role: .destructive) {
            if app.sidebarSelection == .folder(node.url) { app.sidebarSelection = .all }
            library.trash(node.url)
        }
    }

    private func startNewFolder(in parent: URL?) {
        nameInput = ""
        newFolderParent = .some(parent)
    }

    // MARK: Drag and drop

    /// nil for the library root, so drops on top-level notes land at the top level.
    private func folderOrRoot(_ folder: URL) -> URL? {
        folder.standardizedFileURL == library.root.standardizedFileURL ? nil : folder
    }

    private func dropID(_ folder: URL?) -> String {
        folder.map { $0.standardizedFileURL.path } ?? Self.rootDropID
    }

    private func trackDrop(_ targeted: Bool, _ id: String) {
        if targeted { dropTarget = id } else if dropTarget == id { dropTarget = nil }
    }

    /// Moves dragged notes and folders into `folder` (nil: top level). Anything that is not
    /// part of this library, or would move a folder into itself, is left alone.
    private func drop(_ urls: [URL], into folder: URL?) -> Bool {
        dropTarget = nil
        let folders = Set(allFolders(library.tree).map { $0.standardizedFileURL })
        var movedAny = false
        for url in urls.map(\.standardizedFileURL) {
            if let meeting = library.meetings.first(where: { $0.url.standardizedFileURL == url }) {
                movedAny = library.move(meeting, to: folder) || movedAny
            } else if folders.contains(url), let newURL = library.moveFolder(url, into: folder) {
                folderMoved(from: url, to: newURL)
                movedAny = true
            }
        }
        if let folder, movedAny { setExpanded(folder, true) }
        return movedAny
    }

    private func allFolders(_ nodes: [FolderNode]) -> [URL] {
        nodes.flatMap { [$0.url] + allFolders($0.children) }
    }

    /// Keeps open/closed state and the selected folder when a folder is moved or renamed.
    private func folderMoved(from old: URL, to new: URL) {
        let oldKey = library.relativePath(old), newKey = library.relativePath(new)
        let remapped = expanded.map { key -> String in
            if key == oldKey { return newKey }
            if key.hasPrefix(oldKey + "/") { return newKey + String(key.dropFirst(oldKey.count)) }
            return key
        }
        expandedRaw = Set(remapped).sorted().joined(separator: "\n")

        if let selected = app.sidebarSelection?.folderURL?.standardizedFileURL {
            let oldPath = old.standardizedFileURL.path
            if selected.path == oldPath {
                app.sidebarSelection = .folder(new)
            } else if selected.path.hasPrefix(oldPath + "/") {
                app.sidebarSelection = .folder(new.appending(path: String(selected.path.dropFirst(oldPath.count + 1)), directoryHint: .isDirectory))
            }
        }
    }
}

/// A folder in the tree: click opens or closes it.
private struct TreeFolderRow: View {
    let name: String
    let count: Int
    let depth: Int
    let expanded: Bool
    /// New notes and recordings land here.
    let target: Bool
    /// Something is being dragged over this folder.
    let dropHighlight: Bool
    let action: () -> Void

    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(theme.textMuted)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 12)
                Image(systemName: expanded ? "folder.fill" : "folder")
                    .font(.system(size: 12))
                    .foregroundStyle(target ? theme.accentText : theme.textMuted)
                    .frame(width: 16)
                Text(name)
                    .font(.inter(13, .medium))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if count > 0 && (hovering || !expanded) {
                    Text("\(count)").font(.inter(11)).foregroundStyle(theme.textMuted).monospacedDigit()
                }
            }
            .padding(.leading, 6 + CGFloat(depth) * 16)
            .padding(.trailing, 8)
            .frame(height: 28)
            .contentShape(Rectangle())
            .background(dropHighlight ? theme.accent.opacity(0.15) : hovering ? theme.bgSubtle : .clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                if dropHighlight { RoundedRectangle(cornerRadius: 6).stroke(theme.accent.opacity(0.6)) }
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A note in the tree, indented under its folder.
private struct TreeNoteRow: View {
    let meeting: MeetingRef
    let depth: Int
    let selected: Bool
    let action: () -> Void

    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Color.clear.frame(width: 12)   // lines up with the folder chevrons
                Image(systemName: meeting.info.source == "manual" ? "doc.text" : "waveform")
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? theme.accentText : theme.textMuted)
                    .frame(width: 16)
                Text(meeting.info.title)
                    .font(.inter(13, selected ? .semibold : .regular))
                    .foregroundStyle(selected ? theme.text : theme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(shortDate).font(.inter(11)).foregroundStyle(theme.textMuted).monospacedDigit()
                    .opacity(hovering || selected ? 1 : 0)
            }
            .padding(.leading, 6 + CGFloat(depth) * 16)
            .padding(.trailing, 8)
            .frame(height: 28)
            .contentShape(Rectangle())
            .background {
                // Selected: a raised card with a small accent bar, like the active tab.
                if selected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(theme.surface)
                        .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(theme.border))
                        .overlay(alignment: .leading) {
                            Capsule().fill(theme.accent).frame(width: 3).padding(.vertical, 7).padding(.leading, 3)
                        }
                } else if hovering {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.bgSubtle)
                }
            }
            .animation(.smooth(duration: 0.25), value: selected)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(meeting.info.title)
    }

    private var shortDate: String {
        let date = meeting.info.createdAt
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

/// "Als Nächstes · in 12 Min — Daily Standup", only when the calendar is on and something is coming up today.
private struct NextMeetingLine: View {
    @EnvironmentObject private var calendar: CalendarService
    @Environment(\.theme) private var theme

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if let next = calendar.nextEvent(now: context.date) {
                HStack(spacing: 8) {
                    Image(systemName: "calendar").font(.system(size: 11)).foregroundStyle(theme.accentText)
                    Text(next.isRunning ? String(localized: "Läuft gerade") : relative(next.start, now: context.date))
                        .font(.inter(11, .semibold)).foregroundStyle(theme.textMuted)
                        .fixedSize()
                    Text(next.title).font(.inter(12)).foregroundStyle(theme.text)
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .help("\(next.title), \(next.start.formatted(date: .omitted, time: .shortened))–\(next.end.formatted(date: .omitted, time: .shortened))")
            }
        }
    }

    private func relative(_ date: Date, now: Date) -> String {
        let minutes = Int(date.timeIntervalSince(now) / 60)
        if minutes < 1 { return String(localized: "Gleich") }
        if minutes < 60 { return String(localized: "In \(minutes) Min") }
        return date.formatted(date: .omitted, time: .shortened)
    }
}

/// "Meetings fragen" above the tree: opens the questions about all meetings (⌘K).
private struct SidebarAskRow: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button { app.openAsk() } label: {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.accentText)
                    .frame(width: 16)
                Text("Meetings fragen")
                    .font(.inter(13, app.showsAsk ? .semibold : .regular))
                    .foregroundStyle(theme.text)
                Spacer(minLength: 4)
                Text(verbatim: "⌘K")
                    .font(.inter(11))
                    .foregroundStyle(theme.textMuted)
                    .opacity(hovering ? 1 : 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(app.showsAsk ? theme.surfaceAccent : (hovering ? theme.bgSubtle : .clear),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("In allen Meetings suchen und fragen, z. B. in welchem Meeting etwas gesagt wurde (⌘K)")
    }
}
