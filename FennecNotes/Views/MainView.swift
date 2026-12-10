import AppKit
import SwiftUI

/// Sizes of the window chrome, shared by the sidebar, the tab bar and the traffic lights.
enum WindowChrome {
    /// Height of the top bar; the window buttons sit centred in it.
    static let barHeight: CGFloat = 44
    /// Distance of the close button from the window's left edge.
    static let lightsLeading: CGFloat = 16
    /// Room the three window buttons take, including a gap after them.
    static let lightsWidth: CGFloat = 86
    /// The main window, so tab shortcuts don't fire in Settings.
    static weak var mainWindow: NSWindow?
}

/// The main window: sidebar on the left (from the very top, with the window buttons),
/// tabs across the top of the right side, the open note below.
struct MainView: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var recording: RecordingController
    @EnvironmentObject private var themes: ThemeStore
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// In a narrow window the sidebar slides over the note instead of taking room next to it.
    @State private var overlayOpen = false
    /// Whether the window is wide enough for the sidebar next to the note (kept for ⌃⌘S).
    @State private var windowWide = true

    /// Below this window width the sidebar becomes an overlay.
    static let inlineSidebarWidth: CGFloat = 820
    static let sidebarWidth: CGFloat = 260

    var body: some View {
        GeometryReader { proxy in
            let inline = proxy.size.width >= Self.inlineSidebarWidth
            let showsInline = inline && app.sidebarVisible
            // Minus the sidebar (and its divider, or the card's gaps on the gradient frame).
            let detailWidth = proxy.size.width - (showsInline ? Self.sidebarWidth + (framed ? 0 : 1) : 0)
                - (framed ? (showsInline ? 8 : 16) : 0)
            let chrome = SidebarChrome(inline: showsInline, toggle: toggleSidebar)

            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    if showsInline {
                        sidebar(chrome)
                            .frame(width: Self.sidebarWidth)
                            .transition(.move(edge: .leading))
                        if !framed { Rectangle().fill(theme.border).frame(width: 1) }
                    }
                    detail(chrome, width: detailWidth)
                }

                if !inline && overlayOpen {
                    // Dim the note; a click next to the sidebar closes it.
                    Color.black.opacity(0.18)
                        .ignoresSafeArea()
                        .onTapGesture { overlayOpen = false }
                        .transition(.opacity)
                    sidebar(chrome)
                        .frame(width: min(Self.sidebarWidth + 20, proxy.size.width - 48))
                        .frame(maxHeight: .infinity)
                        .background {
                            Group {
                                if framed {
                                    // Laid out at window width, so it lines up with the gradient behind it.
                                    // Color.clear takes the sidebar's size; the gradient overflows it and is cut off.
                                    Color.clear
                                        .overlay(alignment: .leading) {
                                            FrameBackground(theme: theme, grain: themes.frameGrain)
                                                .frame(width: proxy.size.width)
                                        }
                                        .clipped()
                                } else {
                                    theme.bgSidebar
                                }
                            }
                            // Shadow of the panel only, not of every row inside it.
                            .compositingGroup()
                            .shadow(color: .black.opacity(0.18), radius: 18, x: 6)
                        }
                        .overlay(alignment: .trailing) { Rectangle().fill(theme.border).frame(width: 1) }
                        .transition(.move(edge: .leading))
                }
            }
            .animation(.smooth(duration: 0.25), value: showsInline)
            .animation(.smooth(duration: 0.25), value: overlayOpen)
            .onChange(of: inline, initial: true) { _, isInline in
                windowWide = isInline
                if isInline { overlayOpen = false }
            }
        }
        .onChange(of: app.sidebarToggleRequests) { _, _ in toggleSidebar() }
        // Picking a note (or a settings page) in the overlay closes it.
        .onChange(of: app.selectedMeetingID) { _, _ in overlayOpen = false }
        .onChange(of: app.frontTool) { _, _ in overlayOpen = false }
        .animation(.smooth(duration: 0.2), value: app.frontTool)
        .background { if framed { FrameBackground(theme: theme, grain: themes.frameGrain) } else { theme.bgApp } }
        .background(TrafficLights(barHeight: WindowChrome.barHeight, leading: WindowChrome.lightsLeading))
        .ignoresSafeArea(.container, edges: .top)
        .sheet(isPresented: $app.showsOnboarding, onDismiss: { app.finishOnboarding() }) {
            OnboardingView(models: app.models)
                .environmentObject(app)
                .environmentObject(recording)
                .environment(\.theme, theme)
                .preferredColorScheme(theme.colorScheme)
                .tint(theme.accentText)
                .font(.inter(14))
        }
        .task {
            // First launch: the tour comes up once the window has settled.
            guard app.needsOnboarding else { return }
            try? await Task.sleep(for: .milliseconds(450))
            app.showsOnboarding = true
        }
        .alert("Hinweis", isPresented: Binding(get: { library.lastError != nil || recording.statusMessage != nil },
                                               set: { if !$0 { library.lastError = nil; recording.statusMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(library.lastError ?? recording.statusMessage ?? "")
        }
    }

    /// Wide window: show or hide the sidebar next to the note. Narrow: slide it over the note.
    private func toggleSidebar() {
        if windowWide { app.sidebarVisible.toggle() } else { overlayOpen.toggle() }
    }

    /// Gradient frame on: sidebar and tab bar sit on the gradient, the note is a card on top.
    /// Off with "Reduce transparency" (Accessibility), whose frosted controls it relies on.
    private var framed: Bool { themes.frameEffect && !reduceTransparency }
    /// Colors for the controls on the frame (clear panels, frosted fields).
    private var chromeTheme: Theme { framed ? theme.onFrame : theme }

    private func sidebar(_ chrome: SidebarChrome) -> some View {
        VStack(spacing: 0) {
            SidebarTopBar(chrome: chrome)
            SidebarView()
        }
        .background(chromeTheme.bgSidebar)
        .environment(\.theme, chromeTheme)
    }

    private func detail(_ chrome: SidebarChrome, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            TabBar(chrome: chrome)
                .environment(\.theme, chromeTheme)
            ZStack(alignment: .top) {
                if app.showsSettings {
                    SettingsView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if app.showsAsk {
                    AskView(chat: app.assistant.libraryChat)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let document = app.document {
                    NoteWorkspace(document: document, compact: width < 640)
                        .id(document.info.id)
                } else {
                    EmptyDetail()
                }
                RecordingBanner().padding(.top, 10).padding(.horizontal, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.bgApp)
            .modifier(NoteCard(enabled: framed, leadingGap: !chrome.inline))
        }
    }
}

/// How the sidebar is shown right now, for the buttons that open and close it.
struct SidebarChrome {
    /// True when the sidebar sits next to the note (it then holds the window buttons).
    var inline: Bool
    var toggle: () -> Void
}

// MARK: Top bar

/// Top of the sidebar: room for the window buttons, then hide-sidebar and new-note.
private struct SidebarTopBar: View {
    let chrome: SidebarChrome
    @EnvironmentObject private var app: AppState

    var body: some View {
        HStack(spacing: 2) {
            Color.clear.frame(width: WindowChrome.lightsWidth, height: 1)
            Spacer(minLength: 0)
            ChromeButton(symbol: "sidebar.left", help: "Seitenleiste ausblenden (⌃⌘S)", action: chrome.toggle)
            ChromeButton(symbol: "square.and.pencil", help: "Neue Notiz (⌘N)") { app.newNote() }
        }
        .padding(.trailing, 8)
        .frame(height: WindowChrome.barHeight)
        .background(WindowDragArea())
    }
}

/// Tabs of the open notes and a + for a new one.
private struct TabBar: View {
    let chrome: SidebarChrome
    @EnvironmentObject private var app: AppState
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            if !chrome.inline {
                // The window buttons move over here when the sidebar isn't next to the note.
                Color.clear.frame(width: WindowChrome.lightsWidth - 10, height: 1)
                ChromeButton(symbol: "sidebar.left", help: "Seitenleiste einblenden (⌃⌘S)", action: chrome.toggle)
            }
            HStack(spacing: 2) {
                if app.askTabOpen {
                    ToolTabItem(symbol: "sparkles", title: "Fragen", help: "Fragen zu allen Meetings (⌘K)",
                                closeHelp: "Fragen schließen (⌘W)", active: app.showsAsk,
                                select: { app.selectAskTab() }, close: { app.closeAsk() })
                        .frame(minWidth: app.showsAsk ? 96 : 44, idealWidth: 130, maxWidth: 130)
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
                }
                ForEach(app.tabs, id: \.self) { id in
                    if let ref = app.ref(for: id) {
                        TabItem(meeting: ref, active: app.activeTab == id)
                            .frame(minWidth: app.activeTab == id ? 96 : 44, idealWidth: 190, maxWidth: 190)
                    }
                }
                if app.settingsTabOpen {
                    ToolTabItem(symbol: "gearshape", title: "Einstellungen", help: "Einstellungen (⌘,)",
                                closeHelp: "Einstellungen schließen (⌘W)", active: app.showsSettings,
                                select: { app.selectSettingsTab() }, close: { app.closeSettings() })
                        .frame(minWidth: app.showsSettings ? 120 : 44, idealWidth: 170, maxWidth: 170)
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: app.tabs)
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: app.toolTabs)
            // The tabs sit in the window's title bar area, where macOS moves the window on any
            // drag. While the pointer is over the tabs the window is held still, so dragging a
            // tab reorders it instead. The empty bar space still moves the window.
            .onHover { inside in WindowChrome.mainWindow?.isMovable = !inside }
            .onDisappear { WindowChrome.mainWindow?.isMovable = true }
            ChromeButton(symbol: "plus", help: "Neue Notiz in neuem Tab (⌘T)") { app.newNote() }
            Spacer(minLength: 12)
            // The record button lives bottom-left in the sidebar; with the sidebar hidden it comes up here.
            if !chrome.inline { RecordControl(compact: true) }
        }
        .padding(.leading, 8).padding(.trailing, 12)
        .frame(height: WindowChrome.barHeight)
        .clipped()
        .background(WindowDragArea())
        .background(theme.bgSidebar)
        .overlay(alignment: .bottom) {
            // On the gradient frame the note card below makes its own edge.
            if !theme.isOnFrame { Rectangle().fill(theme.border).frame(height: 1) }
        }
    }
}

/// A tab that isn't a note: the settings (⌘,) or the questions about all meetings (⌘K).
/// There is at most one of each; the shortcut or its button opens it or brings it to the front.
private struct ToolTabItem: View {
    let symbol: String
    let title: LocalizedStringKey
    let help: LocalizedStringKey
    let closeHelp: LocalizedStringKey
    let active: Bool
    let select: () -> Void
    let close: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? theme.color("accent-text-strong") : theme.textMuted)
            Text(title)
                .font(.inter(12.5, active ? .semibold : .regular))
                .foregroundStyle(active ? theme.text : theme.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 18, height: 18)
                    .background(hovering ? theme.bgSubtle : .clear, in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(active || hovering ? 1 : 0)
            .help(closeHelp)
        }
        .padding(.leading, 10).padding(.trailing, 5)
        .frame(height: 30)
        .background(active ? theme.bgApp : (hovering ? theme.bgSubtle : .clear),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(active ? theme.border : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .help(Text(help))
        .accessibilityAddTraits(active ? .isSelected : [])
        .contextMenu {
            Button("Tab schließen", action: close)
        }
    }
}

/// The open note as a card floating on the gradient frame: rounded, with a faint edge and a
/// soft shadow, and a small gap to the window edges.
private struct NoteCard: ViewModifier {
    var enabled: Bool
    /// The sidebar is hidden or slides over the note: keep a gap on the left too.
    var leadingGap: Bool
    @Environment(\.theme) private var theme

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            content
                .clipShape(shape)
                .overlay { shape.strokeBorder(theme.isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.06)) }
                // The shadow comes from a shape behind the card; on the content itself it would
                // be drawn under every piece of text.
                .background {
                    shape.fill(theme.bgApp)
                        .shadow(color: .black.opacity(theme.isDark ? 0.28 : 0.12), radius: 15, y: 10)
                }
                .padding(.trailing, 8).padding(.bottom, 8).padding(.leading, leadingGap ? 8 : 0)
        } else {
            content
        }
    }
}

/// One tab: icon, title, close button. Drag to reorder.
private struct TabItem: View {
    let meeting: MeetingRef
    let active: Bool
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var recording: RecordingController
    @Environment(\.theme) private var theme
    @State private var hovering = false
    @State private var dropTarget = false

    private var isRecording: Bool {
        if case .recording = recording.phase { return recording.meeting?.info.id == meeting.info.id }
        return false
    }

    var body: some View {
        HStack(spacing: 6) {
            if isRecording {
                Circle().fill(theme.record).frame(width: 7, height: 7).padding(.horizontal, 2)
            } else {
                Image(systemName: meeting.info.source == "manual" ? "doc.text" : "waveform")
                    .font(.system(size: 11))
                    .foregroundStyle(active ? theme.color("accent-text-strong") : theme.textMuted)
            }
            Text(meeting.info.title)
                .font(.inter(12.5, active ? .semibold : .regular))
                .foregroundStyle(active ? theme.text : theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            Button { app.closeTab(meeting.info.id) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 18, height: 18)
                    .background(hovering ? theme.bgSubtle : .clear, in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(active || hovering ? 1 : 0)
            .help("Tab schließen (⌘W)")
        }
        .padding(.leading, 10).padding(.trailing, 5)
        .frame(height: 30)
        .background(background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(active ? theme.border : .clear))
        .overlay(alignment: .leading) {
            if dropTarget { Capsule().fill(theme.accent).frame(width: 2).padding(.vertical, 6).offset(x: -2) }
        }
        .contentShape(Rectangle())
        .onTapGesture { app.selectTab(meeting.info.id) }
        .onHover { hovering = $0 }
        .help(meeting.info.title)
        .draggable(meeting.info.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap(UUID.init) else { return false }
            app.moveTab(id, before: meeting.info.id)
            return true
        } isTargeted: { dropTarget = $0 }
        .contextMenu {
            Button("Tab schließen") { app.closeTab(meeting.info.id) }
            Button("Andere Tabs schließen") { app.closeOtherTabs(than: meeting.info.id) }
        }
    }

    private var background: Color {
        if active { return theme.bgApp }
        return hovering ? theme.bgSubtle : .clear
    }
}

/// Empty bar space that behaves like a title bar: drag moves the window, double-click
/// zooms (or minimises, as set in System Settings). Tabs and buttons on top keep their own clicks.
private struct WindowDragArea: View {
    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
            .simultaneousGesture(TapGesture(count: 2).onEnded { titleBarDoubleClick() })
            .allowsWindowActivationEvents(true)
    }

    private func titleBarDoubleClick() {
        guard let window = WindowChrome.mainWindow else { return }
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize": window.performMiniaturize(nil)
        case "None": break
        default: window.performZoom(nil)
        }
    }
}

/// Small borderless icon button for the top bars.
private struct ChromeButton: View {
    let symbol: String
    let help: LocalizedStringKey
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovering ? theme.text : theme.textMuted)
                .frame(width: 28, height: 28)
                .background(hovering ? theme.bgSubtle : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

// MARK: Document header

/// The open note: its title bar on top, notes and transcript drawer below.
/// Owns the editor's controller, so the title bar can switch the preview.
private struct NoteWorkspace: View {
    @ObservedObject var document: MeetingDocument
    var compact: Bool
    @EnvironmentObject private var app: AppState
    @StateObject private var editor = EditorController()

    var body: some View {
        VStack(spacing: 0) {
            DocumentHeader(document: document, editor: editor, compact: compact)
            MeetingDetailView(document: document, editor: editor)
        }
        .onChange(of: app.previewToggleRequests) { _, _ in
            editor.preview.toggle()
        }
    }
}

/// Above the open note: the title (editable), the edit/read switch and quiet icon actions.
/// The facts (folder, template, source, time, length, people, language) sit behind the ⓘ button.
private struct DocumentHeader: View {
    @ObservedObject var document: MeetingDocument
    @ObservedObject var editor: EditorController
    var compact: Bool
    @EnvironmentObject private var recording: RecordingController
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.theme) private var theme
    @State private var title = ""
    @State private var showInfo = false
    @State private var editingTitle = false
    @FocusState private var titleFocused: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            // A plain text field draws its text higher when it isn't being edited, so the title
            // is shown as text and only becomes a field while you edit it (click to rename).
            ZStack(alignment: .leading) {
                if editingTitle {
                    TextField("Titel", text: $title)
                        .textFieldStyle(.plain)
                        .focused($titleFocused)
                        .onSubmit { titleFocused = false }
                        .onExitCommand { title = document.info.title; titleFocused = false }
                } else {
                    (title.isEmpty ? Text("Ohne Titel") : Text(title))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .contentShape(Rectangle())
                        .onTapGesture { editingTitle = true }
                        .help("Zum Umbenennen klicken")
                }
            }
            .font(.display(compact ? 18 : 20))
            .foregroundStyle(theme.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: editingTitle) { _, editing in
                // Focus once the field exists.
                if editing { DispatchQueue.main.async { titleFocused = true } }
            }
            .onChange(of: titleFocused) { _, focused in
                if !focused { rename(); editingTitle = false }
            }

            ModeSwitch(reading: editor.preview) { editor.preview = $0 }
                .padding(.trailing, 6)
            if !document.segments.isEmpty {
                IconAction(symbol: "sparkles", help: "Zusammenfassung neu erstellen") {
                    recording.regenerateSummary(for: document)
                }
                .disabled(recording.phase != .idle)
            }
            ShareLink(item: document.notesURL) {
                IconActionLabel(symbol: "square.and.arrow.up")
            }
            .buttonStyle(.plain)
            .help("Exportieren")
            IconAction(symbol: "info.circle", help: "Details") { showInfo.toggle() }
                .popover(isPresented: $showInfo, arrowEdge: .bottom) {
                    MeetingFacts(document: document)
                        .environmentObject(library)
                        .environment(\.theme, theme)
                }
        }
        .padding(.leading, compact ? 16 : 24)
        .padding(.trailing, compact ? 10 : 18)
        // Fixed height with the row centred in it, so title and icons sit in the middle.
        .frame(height: compact ? 48 : 56, alignment: .center)
        .onAppear { title = document.info.title }
        .onChange(of: document.info.title) { _, new in title = new }
    }

    private func rename() {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { title = document.info.title; return }
        if trimmed != document.info.title { library.rename(document.ref, to: trimmed) }
    }
}

/// Switches the note between editing and reading. At rest it is one icon for the current
/// mode (pencil or book). On hover, and for a moment after switching, it opens into a
/// labelled "Bearbeiten | Lesen" switch whose thumb slides to the new mode, then folds back.
private struct ModeSwitch: View {
    var reading: Bool
    let set: (Bool) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var flashing = false
    @State private var flashTask: Task<Void, Never>?
    /// Each segment is as wide as its icon and word plus even padding; measured once laid out.
    @State private var editWidth: CGFloat = 100
    @State private var readWidth: CGFloat = 70

    /// Padding left and right inside a segment, and the icon's box.
    static let pad: CGFloat = 10
    static let icon: CGFloat = 14
    /// The folded control: a 28 pt square inside 2 pt of padding.
    static let folded: CGFloat = 28
    /// How long it stays open after a switch, so the new mode can be read.
    static let flashDuration: Duration = .milliseconds(1400)

    private var open: Bool { hovering || flashing }
    private var motion: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.86)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        // Folded, the row shifts so the current mode's icon sits in the middle of the square.
        let activeStart = reading ? editWidth : 0
        let rowOffset = open ? 0 : Self.folded / 2 - (activeStart + Self.pad + Self.icon / 2)
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(reading ? theme.surfaceAccent : theme.surface)
                .shadow(color: .black.opacity(theme.isDark ? 0.35 : 0.12), radius: 1, y: 0.5)
                .frame(width: open ? (reading ? readWidth : editWidth) : Self.folded, height: 28)
                .offset(x: open ? activeStart : 0)
            HStack(spacing: 0) {
                segment("Bearbeiten", symbol: "pencil", on: !reading) { set(false) }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { editWidth = $0 }
                segment("Lesen", symbol: "book", on: reading) { set(true) }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { readWidth = $0 }
            }
            .offset(x: rowOffset)
        }
        .padding(2)
        .frame(width: open ? editWidth + readWidth + 4 : Self.folded + 4, height: 32, alignment: .leading)
        .background(open ? theme.bgSubtle : .clear, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(theme.color("border-accent").opacity(flashing ? 1 : 0)) }
        .contentShape(shape)
        .onHover { hovering = $0 }
        .animation(motion, value: open)
        .animation(motion, value: reading)
        .animation(.smooth(duration: 0.3), value: flashing)
        .onChange(of: reading) { _, _ in flash() }
        .onDisappear { flashTask?.cancel() }
        .help(reading ? LocalizedStringKey("Lesemodus – zum Bearbeiten klicken (⌘E)") : "Bearbeiten – zum Lesen klicken (⌘E)")
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Ansicht"))
    }

    private func segment(_ title: LocalizedStringKey, symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(width: Self.icon, height: Self.icon)
                Text(title)
                    // Semibold in both states so the width doesn't change when selected.
                    .font(.inter(12, .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .opacity(open ? 1 : 0)
            }
            .padding(.horizontal, Self.pad)
            .frame(height: 28)
            .foregroundStyle(color(on: on))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func color(on: Bool) -> Color {
        if !on { return theme.textMuted }
        return reading ? theme.color("accent-text-strong") : theme.text
    }

    /// Opens for a moment so the new mode can be read, also after ⌘E.
    private func flash() {
        flashTask?.cancel()
        flashing = true
        flashTask = Task { @MainActor in
            try? await Task.sleep(for: Self.flashDuration)
            if !Task.isCancelled { flashing = false }
        }
    }
}

/// A borderless icon button that shows a soft background on hover.
private struct IconAction: View {
    let symbol: String
    let help: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) { IconActionLabel(symbol: symbol) }
            .buttonStyle(.plain)
            .help(help)
    }
}

private struct IconActionLabel: View {
    let symbol: String
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .regular))
            .foregroundStyle(hovering ? theme.text : theme.textMuted)
            .frame(width: 32, height: 32)
            .background(hovering ? theme.bgSubtle : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { hovering = $0 }
    }
}

/// The ⓘ popover: the meeting's facts as a small table.
private struct MeetingFacts: View {
    @ObservedObject var document: MeetingDocument
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.theme) private var theme

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
            let items = rows
            ForEach(items.indices, id: \.self) { index in
                let row = items[index]
                GridRow {
                    Text(row.0).foregroundStyle(theme.textMuted)
                    Text(row.1).foregroundStyle(theme.text).textSelection(.enabled)
                }
            }
        }
        .font(.inter(12.5))
        .padding(14)
        .frame(minWidth: 240, alignment: .leading)
    }

    private var rows: [(LocalizedStringKey, String)] {
        let info = document.info
        var rows: [(LocalizedStringKey, String)] = []
        let folder = library.relativePath(document.ref.folderURL)
        rows.append(("Ordner", folder.isEmpty ? String(localized: "Oberste Ebene") : folder.replacingOccurrences(of: "/", with: " › ")))
        if let id = info.templateID, let template = library.templates.first(where: { $0.id == id }) {
            rows.append(("Vorlage", template.name))
        }
        let source: String
        switch info.source {
        case "teams": source = "Microsoft Teams"
        case "slack": source = "Slack Huddle"
        case "mic": source = String(localized: "Mikrofon")
        default: source = String(localized: "Notiz")
        }
        rows.append(("Quelle", source))
        rows.append(("Erstellt", info.createdAt.formatted(date: .abbreviated, time: .shortened)))
        if info.durationSeconds >= 60 {
            let minutes = Int(info.durationSeconds / 60)
            rows.append(("Dauer", minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"))
        } else if info.durationSeconds > 0 {
            rows.append(("Dauer", String(localized: "unter 1 min")))
        }
        let people = max(Set(document.segments.map(\.speaker)).count, info.participants.count)
        if people > 0 { rows.append(("Personen", people == 1 ? String(localized: "1 Person") : String(localized: "\(people) Personen"))) }
        if let lang = info.language, let language = LanguageRegistry.all.first(where: { $0.id == lang }) {
            rows.append(("Sprache", language.displayName))
        }
        return rows
    }
}

/// Start / stop recording. One control in three states:
/// idle — "Aufnehmen" plus a source picker (mic, Teams, Slack) that remembers the choice;
/// recording — red, with the running time and stop; processing — progress while it's evaluated.
/// `compact` is the small round version for the tab bar when the sidebar is hidden.
struct RecordControl: View {
    var compact = false
    @EnvironmentObject private var recording: RecordingController
    @Environment(\.theme) private var theme
    @AppStorage("recordSource") private var sourceID = "mic"
    @State private var hovering = false

    private var source: RecordingSource {
        switch sourceID {
        case "teams": return .app(.teams)
        case "slack": return .app(.slack)
        default: return .micOnly
        }
    }

    var body: some View {
        switch recording.phase {
        case .idle, .countdown:
            idle
        case let .recording(_, since):
            running(since: since)
        case let .processing(text):
            processing(text)
        }
    }

    // MARK: Idle

    @ViewBuilder
    private var idle: some View {
        if compact {
            Button { recording.start(source) } label: {
                RecordDot(size: 10, ring: theme.onPrimary.opacity(0.25), fill: theme.record)
                    .frame(width: 30, height: 30)
                    .background(theme.primary, in: Circle())
            }
            .buttonStyle(PressableStyle())
            .help("Aufnahme starten · \(source.label) (⇧⌘R)")
        } else {
            // Light, like the other sidebar controls: a white button with a red record dot,
            // and the source as a small chip inside it.
            HStack(spacing: 0) {
                Button { recording.start(source) } label: {
                    HStack(spacing: 10) {
                        Circle().fill(theme.record).frame(width: 9, height: 9)
                            .background(Circle().fill(theme.record.opacity(hovering ? 0.28 : 0.16)).frame(width: 20, height: 20))
                            .frame(width: 20, height: 20)
                        Text("Aufnehmen")
                            .font(.inter(13, .semibold))
                            .foregroundStyle(theme.text)
                            .lineLimit(1)
                            .fixedSize()
                        Spacer(minLength: 6)
                    }
                    .padding(.leading, 9)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .help("Aufnahme starten · \(source.label) (⇧⌘R)")

                Menu {
                    Section("Was aufnehmen?") {
                        sourceOption("mic", "Nur Mikrofon", symbol: "mic")
                        sourceOption("teams", "Microsoft Teams + Mikrofon", symbol: "video")
                        sourceOption("slack", "Slack Huddle + Mikrofon", symbol: "headphones")
                    }
                } label: {
                    // Just a chevron; the menu shows which source is picked.
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(theme.textMuted)
                        .frame(width: 24, height: 24)
                        .background(theme.bgSubtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.trailing, 6)
                .help("Quelle: \(source.label)")
            }
            .frame(height: 34)
            .frame(maxWidth: .infinity)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(hovering ? theme.record.opacity(0.45) : theme.borderStrong))
            .shadow(color: .black.opacity(hovering ? 0.07 : 0.04), radius: hovering ? 4 : 2, y: 1)
            .onHover { hovering = $0 }
            .animation(.smooth(duration: 0.25), value: hovering)
        }
    }

    private func shortName(for id: String) -> String {
        switch id {
        case "teams": return "Teams"
        case "slack": return "Slack"
        default: return String(localized: "Mikro")
        }
    }

    private func sourceOption(_ id: String, _ title: LocalizedStringKey, symbol: String) -> some View {
        Button { sourceID = id } label: {
            if sourceID == id {
                Label(title, systemImage: "checkmark")
            } else {
                Label(title, systemImage: symbol)
            }
        }
    }

    private func symbol(for id: String) -> String {
        switch id {
        case "teams": return "video"
        case "slack": return "headphones"
        default: return "mic"
        }
    }

    // MARK: Recording

    @ViewBuilder
    private func running(since: Date) -> some View {
        Button { recording.stop() } label: {
            HStack(spacing: 8) {
                PulsingRecordDot(color: theme.color("on-record"))
                Text(timerInterval: since...Date.distantFuture, countsDown: false)
                    .font(.mono(13, .medium)).monospacedDigit()
                if !compact {
                    Spacer(minLength: 4)
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).frame(width: 8, height: 8)
                        Text("Stopp").font(.inter(12, .semibold)).lineLimit(1).fixedSize()
                    }
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(theme.color("on-record").opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            .padding(.horizontal, compact ? 10 : 12)
            .frame(height: compact ? 30 : 34)
            .frame(maxWidth: compact ? nil : .infinity)
            .foregroundStyle(theme.color("on-record"))
            .background(theme.record, in: RoundedRectangle(cornerRadius: compact ? 15 : 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .help("Aufnahme stoppen (⌘.)")
    }

    // MARK: Processing

    @ViewBuilder
    private func processing(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            if !compact {
                Text(text).font(.inter(12)).foregroundStyle(theme.textSecondary)
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: compact ? 30 : 34)
        .frame(maxWidth: compact ? nil : .infinity)
        .background(theme.bgSubtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .help(text)
    }
}

/// Red dot with a soft ring, the "record" sign.
private struct RecordDot: View {
    var size: CGFloat
    var ring: Color
    var fill: Color
    var body: some View {
        Circle().fill(fill).frame(width: size, height: size)
            .padding(3)
            .background(ring, in: Circle())
    }
}

/// White dot that breathes while recording.
private struct PulsingRecordDot: View {
    var color: Color
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle().fill(color).frame(width: 8, height: 8)
            .opacity(on ? 0.35 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { on = true }
            }
    }
}

/// Slight press-down feedback for custom buttons.
private struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}

private struct EmptyDetail: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 14) {
            FennecMark().frame(width: 56, height: 56).foregroundStyle(theme.accent)
            Text("Kein Meeting ausgewählt").font(.display(20)).foregroundStyle(theme.text)
            Text("Wähle links ein Meeting, starte eine Aufnahme oder lege eine Notiz an.")
                .font(.inter(14)).foregroundStyle(theme.textMuted)
            HStack(spacing: 10) {
                Button("Neue Notiz") { app.newNote() }
                    .buttonStyle(PrimaryButtonStyle())
                if !library.meetings.isEmpty {
                    Button { app.openAsk() } label: { Label("Meetings fragen", systemImage: "sparkles") }
                        .buttonStyle(SecondaryButtonStyle())
                        .help("In allen Meetings suchen und fragen (⌘K)")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The in-window version of the overlay's "meeting detected" card (used when the overlay is off).
struct RecordingBanner: View {
    @EnvironmentObject private var recording: RecordingController
    @EnvironmentObject private var overlay: OverlayController
    @Environment(\.theme) private var theme

    var body: some View {
        if !overlay.enabled, case let .countdown(app, seconds) = recording.phase {
            HStack(spacing: 14) {
                FennecMark().frame(width: 22, height: 22).foregroundStyle(theme.onAccent)
                    .padding(7).background(theme.accent, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(app.displayName)-Meeting erkannt").font(.inter(14, .semibold))
                    Text("Aufnahme startet in \(seconds) s").font(.inter(12)).foregroundStyle(theme.color("hud-muted"))
                }
                Spacer(minLength: 20)
                Button("Nicht aufnehmen") { recording.cancelCountdown() }.buttonStyle(HUDButtonStyle(kind: .secondary)).fixedSize()
                Button("Jetzt starten") { recording.recordNow() }.buttonStyle(HUDButtonStyle(kind: .accent)).fixedSize()
                    .keyboardShortcut(.defaultAction)
            }
            .foregroundStyle(theme.color("hud-text"))
            .padding(14)
            .frame(maxWidth: 560)
            .background(theme.color("hud-bg"), in: RoundedRectangle(cornerRadius: 16))
            .shadow(color: .black.opacity(0.3), radius: 18, y: 10)
        }
    }
}

// MARK: Shared pieces

/// The FennecNotes logo: two ears on a waveform.
struct FennecMark: View {
    var body: some View {
        Canvas { context, size in
            let s = min(size.width, size.height) / 64
            func pill(_ x: Double, _ y: Double, _ w: Double, _ h: Double, angle: Double = 0) {
                var path = Path(roundedRect: CGRect(x: x * s, y: y * s, width: w * s, height: h * s), cornerRadius: w * s / 2)
                if angle != 0 {
                    let cx = (x + w / 2) * s, cy = (y + h / 2) * s
                    path = path.applying(CGAffineTransform(translationX: -cx, y: -cy)
                        .concatenating(CGAffineTransform(rotationAngle: angle * .pi / 180))
                        .concatenating(CGAffineTransform(translationX: cx, y: cy)))
                }
                context.fill(path, with: .foreground)
            }
            pill(13, 5, 11, 30, angle: -16)
            pill(40, 5, 11, 30, angle: 16)
            pill(18, 44, 7, 12)
            pill(28.5, 39, 7, 22)
            pill(39, 44, 7, 12)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel("FennecNotes")
    }
}

/// Dark primary button ("Aufnahme starten", "Speichern").
struct PrimaryButtonStyle: ButtonStyle {
    var accent = false
    var trailingFlat = false
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.inter(13, .semibold))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .foregroundStyle(accent ? theme.onAccent : theme.onPrimary)
            .background(accent ? theme.accent : theme.primary,
                        in: UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 8,
                                                   bottomTrailingRadius: trailingFlat ? 0 : 8, topTrailingRadius: trailingFlat ? 0 : 8))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Outlined button on surface ("Zusammenfassung neu", "Exportieren").
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.inter(13))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .foregroundStyle(theme.text)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.borderStrong))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

struct Chip: View {
    var text: String
    var color: Color
    var background: Color
    var body: some View {
        Text(text)
            .font(.inter(12, .semibold))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(color)
            .background(background, in: Capsule())
    }
}

// MARK: Window buttons

/// Moves the window's close / minimise / zoom buttons into the middle of our top bar,
/// instead of the top edge of the standard (shorter) title bar.
private struct TrafficLights: NSViewRepresentable {
    var barHeight: CGFloat
    var leading: CGFloat

    func makeNSView(context: Context) -> TrafficLightAnchor {
        let view = TrafficLightAnchor()
        view.barHeight = barHeight
        view.leading = leading
        return view
    }

    func updateNSView(_ view: TrafficLightAnchor, context: Context) {
        view.barHeight = barHeight
        view.leading = leading
        view.apply()
    }
}

final class TrafficLightAnchor: NSView {
    var barHeight: CGFloat = 44
    var leading: CGFloat = 16
    private var observers: [NSObjectProtocol] = []

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        guard let window else { return }
        WindowChrome.mainWindow = window
        // AppKit puts the buttons back after these, so they are placed again each time.
        let names: [Notification.Name] = [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                                          NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification,
                                          NSWindow.didResignKeyNotification, NSWindow.didChangeScreenNotification]
        for name in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.apply()
            })
        }
        DispatchQueue.main.async { [weak self] in self?.apply() }
    }

    override func layout() {
        super.layout()
        apply()
    }

    func apply() {
        guard let window, !window.styleMask.contains(.fullScreen),
              let close = window.standardWindowButton(.closeButton),
              let mini = window.standardWindowButton(.miniaturizeButton),
              let zoom = window.standardWindowButton(.zoomButton),
              let titlebar = close.superview,
              let container = titlebar.superview,
              let frameView = container.superview else { return }

        // Make the title bar area as tall as our bar, so the buttons can sit in its middle.
        let containerFrame = NSRect(x: container.frame.minX, y: frameView.bounds.height - barHeight,
                                    width: container.frame.width, height: barHeight)
        if container.frame != containerFrame { container.frame = containerFrame }
        let titlebarFrame = NSRect(x: 0, y: 0, width: containerFrame.width, height: barHeight)
        if titlebar.frame != titlebarFrame { titlebar.frame = titlebarFrame }

        let measured = mini.frame.minX - close.frame.minX
        let spacing = measured > 10 && measured < 40 ? measured : 20
        for (index, button) in [close, mini, zoom].enumerated() {
            let origin = NSPoint(x: leading + CGFloat(index) * spacing,
                                 y: ((barHeight - button.frame.height) / 2).rounded())
            if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }
}
