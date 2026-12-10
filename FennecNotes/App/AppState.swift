import AppKit
import Combine
import Foundation

enum SidebarItem: Hashable {
    case all
    case folder(URL)

    var folderURL: URL? {
        if case .folder(let url) = self { return url }
        return nil
    }
}

/// Ties the library, themes, recording and the open meeting together.
@MainActor
final class AppState: ObservableObject {
    let library: LibraryStore
    let themes: ThemeStore
    let player = MeetingAudioPlayer()
    let calendar = CalendarService()
    let models = ModelSetup()
    let assistant = AssistantStore()
    private(set) var recording: RecordingController!
    private(set) var overlay: OverlayController!

    @Published var sidebarSelection: SidebarItem? = .all
    @Published var selectedMeetingID: URL? {
        didSet { openSelected() }
    }
    @Published private(set) var document: MeetingDocument?

    /// Open notes as tabs (by meeting id, so renaming or moving a note keeps its tab).
    @Published private(set) var tabs: [UUID] = [] {
        didSet { UserDefaults.standard.set(tabs.map(\.uuidString), forKey: "openTabs") }
    }
    @Published var sidebarVisible = UserDefaults.standard.object(forKey: "sidebarVisible") as? Bool ?? true {
        didSet { UserDefaults.standard.set(sidebarVisible, forKey: "sidebarVisible") }
    }
    /// Bumped by ⌃⌘S; the main view decides whether that hides the sidebar or slides it in.
    @Published var sidebarToggleRequests = 0
    /// Bumped by ⌥⌘T / ⌘E; the open note shows or hides its transcript drawer / switches to reading.
    @Published var transcriptToggleRequests = 0
    /// Bumped by ⌘J; the open note shows or hides its questions window (the AI button bottom right).
    @Published var meetingAskToggleRequests = 0
    @Published var previewToggleRequests = 0
    /// The settings are a tab of their own next to the note tabs (at most one). This is the
    /// page it shows; it is remembered for the next time the settings open.
    @Published var settingsPage: SettingsPage = SettingsPage(rawValue: UserDefaults.standard.string(forKey: "settingsPage") ?? "") ?? .recording {
        didSet { UserDefaults.standard.set(settingsPage.rawValue, forKey: "settingsPage") }
    }
    /// Tabs that aren't notes, at most one of each: "Fragen" (questions about all meetings) and the settings.
    enum ToolTab: Hashable { case ask, settings }
    /// The tool tabs in the tab bar.
    @Published private(set) var toolTabs: Set<ToolTab> = []
    /// The tool tab in front, if any (the open note stays loaded behind it).
    @Published private(set) var frontTool: ToolTab?
    var settingsTabOpen: Bool { toolTabs.contains(.settings) }
    var showsSettings: Bool { frontTool == .settings }
    var askTabOpen: Bool { toolTabs.contains(.ask) }
    var showsAsk: Bool { frontTool == .ask }
    /// A setting picked in the settings search: its page scrolls to it and marks it briefly.
    @Published var settingsHighlight: String?
    /// The welcome tour is open (shown once on first launch, again from Hilfe › Einführung).
    @Published var showsOnboarding = false
    /// Set by `open(_:newTab:)` for the next selection.
    private var openInNewTab = false
    private var keyMonitor: Any?

    private var cancellables: Set<AnyCancellable> = []

    init() {
        library = LibraryStore()
        themes = ThemeStore()
        themes.attach(libraryRoot: library.root)
        recording = RecordingController(library: library) { [unowned self] ref in self.document(for: ref) }
        recording.targetFolder = { [unowned self] in self.sidebarSelection?.folderURL }
        recording.calendar = calendar

        // Changes arriving through the sync service update the open meeting.
        library.$diskRevision.dropFirst().sink { [weak self] _ in
            guard let self else { return }
            self.themes.reloadCustom()
            // Notes deleted elsewhere (Finder, another Mac) lose their tab.
            for id in self.tabs where self.ref(for: id) == nil { self.closeTab(id) }
            self.document?.diskChanged()
            if let doc = self.document, self.selectedMeetingID != doc.ref.url { self.keepingSettings { self.selectedMeetingID = doc.ref.url } }
        }.store(in: &cancellables)

        // A new recording opens its meeting right away.
        recording.$meeting.compactMap { $0 }.sink { [weak self] ref in
            self?.open(ref, newTab: true)
        }.store(in: &cancellables)

        // Audio only exists after processing; reload the player for the open meeting then.
        recording.$phase.removeDuplicates().sink { [weak self] phase in
            guard let self, case .idle = phase, let doc = self.document else { return }
            DispatchQueue.main.async { self.reloadAudio(for: doc.ref) }
        }.store(in: &cancellables)

        overlay = OverlayController(app: self)
        restoreTabs()
        installTabShortcuts()
    }

    var visibleMeetings: [MeetingRef] {
        library.meetings(in: sidebarSelection?.folderURL, recursive: true)
    }

    func document(for ref: MeetingRef) -> MeetingDocument {
        if let document, document.info.id == ref.info.id { return document }
        return MeetingDocument(ref, library: library)
    }

    private func openSelected() {
        guard let url = selectedMeetingID,
              let ref = library.meetings.first(where: { $0.url == url }) ?? library.meetings.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL })
        else {
            openInNewTab = false
            document?.saveNotes()
            document = nil
            player.load([])
            return
        }
        // Shown in the current tab, unless it already has a tab or a new one was asked for.
        // With a tool tab (settings, questions) in front, a note that isn't open yet gets a tab
        // of its own, so the note that was open behind it keeps its tab.
        if frontTool != nil && !keepToolInFront { openInNewTab = true }
        let id = ref.info.id
        if !tabs.contains(id) {
            if let previous = document?.info.id, let index = tabs.firstIndex(of: previous) {
                if openInNewTab { tabs.insert(id, at: index + 1) } else { tabs[index] = id }
            } else {
                tabs.append(id)
            }
        }
        openInNewTab = false
        if !keepToolInFront { frontTool = nil }
        UserDefaults.standard.set(id.uuidString, forKey: "activeTab")
        if document?.info.id == ref.info.id { return }
        document?.saveNotes()
        document = MeetingDocument(ref, library: library)
        player.load(library.audioFiles(for: ref))
    }

    func reloadAudio(for ref: MeetingRef) {
        guard document?.info.id == ref.info.id, !player.isPlaying else { return }
        player.load(library.audioFiles(for: ref))
    }

    func changeLibrary(to url: URL, moveExisting: Bool) {
        document?.saveNotes()
        document = nil
        selectedMeetingID = nil
        library.changeLocation(to: url, moveExisting: moveExisting)
        themes.attach(libraryRoot: library.root)
    }

    func newNote() {
        do {
            let ref = try library.createMeeting(title: String(localized: "Neue Notiz"), source: "manual", in: sidebarSelection?.folderURL)
            open(ref, newTab: true)
        } catch {
            library.lastError = error.localizedDescription
        }
    }

    // MARK: Welcome tour

    /// Raise it when the tour gets something everyone should see again.
    private static let onboardingVersion = 1

    var needsOnboarding: Bool {
        UserDefaults.standard.integer(forKey: "onboardingVersion") < Self.onboardingVersion
    }

    func finishOnboarding() {
        UserDefaults.standard.set(Self.onboardingVersion, forKey: "onboardingVersion")
        showsOnboarding = false
    }

    // MARK: Settings and questions

    /// Set while a note is switched behind a tool tab (its tab closed, a sync change):
    /// the tool tab stays in front.
    private var keepToolInFront = false

    private func keepingSettings(_ change: () -> Void) {
        keepToolInFront = frontTool != nil
        change()
        keepToolInFront = false
    }

    /// ⌘, and the gear: opens the settings tab (or brings it to the front), on the given page
    /// or the one used last.
    func openSettings(_ page: SettingsPage? = nil) {
        if let page { settingsPage = page }
        openTool(.settings)
    }

    /// Clicking the settings tab.
    func selectSettingsTab() {
        selectTool(.settings)
    }

    /// × on the settings tab or ⌘W while it is in front. The note behind it comes back.
    func closeSettings() {
        closeTool(.settings)
        settingsHighlight = nil
    }

    /// ⌘K and "Fragen" in the sidebar: the questions about all meetings, as a tab of its own.
    /// Bumped each time, so the tab can put the cursor into its input field.
    @Published private(set) var askFocusRequests = 0

    func openAsk() {
        openTool(.ask)
        askFocusRequests += 1
    }

    func selectAskTab() { selectTool(.ask) }

    func closeAsk() { closeTool(.ask) }

    private func openTool(_ tool: ToolTab) {
        document?.saveNotes()
        toolTabs.insert(tool)
        frontTool = tool
    }

    private func selectTool(_ tool: ToolTab) {
        guard toolTabs.contains(tool) else { return }
        document?.saveNotes()
        frontTool = tool
    }

    /// Closing the tool in front brings back the other tool tab, else the note behind it.
    private func closeTool(_ tool: ToolTab) {
        toolTabs.remove(tool)
        guard frontTool == tool else { return }
        frontTool = document == nil ? toolTabs.first : nil
    }

    // MARK: Tabs

    func ref(for id: UUID) -> MeetingRef? {
        library.meetings.first { $0.info.id == id }
    }

    /// The note tab in front; nil while a tool tab (settings, questions) is in front.
    var activeTab: UUID? { frontTool != nil ? nil : document?.info.id }

    /// Opens a note: switches to its tab if it has one, else shows it in the current tab
    /// (or a new tab, e.g. for ⌘-click, new notes and recordings).
    func open(_ ref: MeetingRef, newTab: Bool = false) {
        // A note that opens (a new recording, a link from the questions) comes to the front;
        // the settings and questions tabs stay open behind it.
        openInNewTab = newTab
        selectedMeetingID = ref.url
        frontTool = nil
    }

    func selectTab(_ id: UUID) {
        guard let ref = ref(for: id) else { closeTab(id); return }
        selectedMeetingID = ref.url
        frontTool = nil
    }

    func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        selectTab(tabs[index])
    }

    /// Next (+1) or previous (-1) tab, wrapping around.
    func cycleTabs(by offset: Int) {
        guard !tabs.isEmpty else { return }
        let current = activeTab.flatMap { tabs.firstIndex(of: $0) } ?? 0
        selectTab(at: (current + offset + tabs.count) % tabs.count)
    }

    func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(of: id) else { return }
        // The note shown (or loaded behind a tool tab) is replaced; the tool tab stays in front.
        let wasCurrent = document?.info.id == id
        tabs.remove(at: index)
        guard wasCurrent else { return }
        // Like a browser: the tab to the right takes its place, else the one to the left.
        keepingSettings {
            if tabs.isEmpty {
                selectedMeetingID = nil
            } else if let ref = ref(for: tabs[min(index, tabs.count - 1)]) {
                selectedMeetingID = ref.url
            }
        }
    }

    /// ⌘W: the tab in front, settings and questions included.
    func closeActiveTab() {
        switch frontTool {
        case .settings: closeSettings()
        case .ask: closeAsk()
        case nil: if let id = activeTab { closeTab(id) }
        }
    }

    func closeOtherTabs(than id: UUID) {
        tabs = tabs.filter { $0 == id }
        closeSettings()
        closeAsk()
        selectTab(id)
    }

    /// Drag and drop: puts a tab in front of another one.
    func moveTab(_ id: UUID, before target: UUID) {
        guard id != target, let from = tabs.firstIndex(of: id) else { return }
        tabs.remove(at: from)
        let to = tabs.firstIndex(of: target) ?? tabs.count
        tabs.insert(id, at: to)
    }

    private func restoreTabs() {
        let saved = (UserDefaults.standard.stringArray(forKey: "openTabs") ?? []).compactMap(UUID.init)
        tabs = saved.filter { ref(for: $0) != nil }
        let active = UserDefaults.standard.string(forKey: "activeTab").flatMap(UUID.init)
        if let id = active.flatMap({ tabs.contains($0) ? $0 : nil }) ?? tabs.first {
            selectTab(id)
        }
    }

    /// ⌘W closes the tab (the window only when no tab is open), ⌘T opens a new note,
    /// ⌘1…⌘9 and ⌃Tab / ⇧⌘[ ] switch tabs. Only in the main window.
    private func installTabShortcuts() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = event.window, window === WindowChrome.mainWindow else { return event }
            let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            switch (flags, key) {
            case ([.command], "w") where self.frontTool != nil || !self.tabs.isEmpty:
                self.closeActiveTab()
            case ([.command], "t"):
                self.newNote()
            case ([.command], _) where ("1"..."9").contains(key) && key.count == 1:
                let number = Int(key) ?? 1
                self.selectTab(at: number == 9 ? self.tabs.count - 1 : number - 1)
            case ([.command, .shift], "]"), ([.command, .shift], "}"):
                self.cycleTabs(by: 1)
            case ([.command, .shift], "["), ([.command, .shift], "{"):
                self.cycleTabs(by: -1)
            case ([.control], _) where event.keyCode == 48:
                self.cycleTabs(by: 1)
            case ([.control, .shift], _) where event.keyCode == 48:
                self.cycleTabs(by: -1)
            default:
                return event
            }
            return nil
        }
    }
}
