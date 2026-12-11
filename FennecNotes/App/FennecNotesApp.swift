import SwiftUI

@main
struct FennecNotesApp: App {
    @StateObject private var app: AppState

    init() {
        Typography.registerFonts()
        _app = StateObject(wrappedValue: AppState())
    }

    var body: some Scene {
        WindowGroup("FennecNotes", id: "main") {
            ThemedRoot(app: app) {
                MainView()
            }
            .frame(minWidth: 480, minHeight: 420)
        }
        .windowStyle(.hiddenTitleBar)
        // The window moves only by the empty parts of the top bars (see WindowDragArea),
        // so dragging tabs, notes and text never drags the window along.
        .windowBackgroundDragBehavior(.disabled)
        .defaultSize(width: 1240, height: 780)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Neue Notiz") { app.newNote() }
                    .keyboardShortcut("n", modifiers: [.command])
                // Same source as picked at the record button.
                Button("Aufnahme starten") { app.recording.startWithSavedSource() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Aufnahme stoppen") { app.recording.stop() }
                    .keyboardShortcut(".", modifiers: [.command])
                Divider()
                Button("Meetings fragen …") { app.openAsk() }
                    .keyboardShortcut("k", modifiers: [.command])
            }
            CommandGroup(after: .sidebar) {
                Button("Seitenleiste ein-/ausblenden") {
                    app.sidebarToggleRequests += 1
                }
                .keyboardShortcut("s", modifiers: [.control, .command])
                Divider()
                Button("Lesemodus ein-/ausschalten") { app.previewToggleRequests += 1 }
                    .keyboardShortcut("e", modifiers: [.command])
                    .disabled(app.document == nil)
                Button("Transkript ein-/ausblenden") { app.transcriptToggleRequests += 1 }
                    .keyboardShortcut("t", modifiers: [.command, .option])
                    .disabled(app.document == nil)
                Button("Fragen zu diesem Meeting") { app.meetingAskToggleRequests += 1 }
                    .keyboardShortcut("j", modifiers: [.command])
                    .disabled(app.document == nil || app.frontTool != nil)
            }
            SettingsCommands(app: app)
            HelpCommands(app: app)
        }

        // The phase 0 test window stays available for debugging audio and detection.
        Window("Diagnose", id: "diagnose") {
            DiagnoseWindow(recording: app.recording)
        }

        Window("Lizenzen", id: "licenses") {
            LicensesView()
        }
        .defaultSize(width: 720, height: 640)
    }
}

/// FennecNotes › Einstellungen … (⌘,): the settings open in the main window, not a window of their own.
struct SettingsCommands: Commands {
    let app: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Einstellungen …") {
                if let window = WindowChrome.mainWindow, window.isVisible || window.isMiniaturized {
                    window.makeKeyAndOrderFront(nil)
                } else {
                    openWindow(id: "main")
                }
                app.openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
        }
    }
}

/// Hilfe menu. Impressum and privacy policy must be reachable from inside the app as well
/// (§ 5 DDG: "leicht erkennbar, unmittelbar erreichbar"); the licenses are third-party notices.
struct HelpCommands: Commands {
    let app: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Einführung zeigen") {
                // The tour is a sheet on the main window, so that has to be open.
                if WindowChrome.mainWindow?.isVisible != true { openWindow(id: "main") }
                app.showsOnboarding = true
            }
            Divider()
            Link("FennecNotes-Support", destination: LegalLinks.support)
            Divider()
            Link("Impressum", destination: LegalLinks.imprint)
            Link("Datenschutzerklärung", destination: LegalLinks.privacy)
            Button("Lizenzen") { openWindow(id: "licenses") }
        }
    }
}

/// The website in docs/, served by GitHub Pages.
enum LegalLinks {
    static let site = "https://romankudravcev.github.io/FennecNotes/"
    static let support = URL(string: site + "#support")!
    static let imprint = URL(string: site + "#impressum")!
    static let privacy = URL(string: site + "#datenschutz")!
}

/// Injects the shared objects and the current theme into a scene.
struct ThemedRoot<Content: View>: View {
    @ObservedObject var app: AppState
    @ObservedObject private var themes: ThemeStore
    let content: Content

    init(app: AppState, @ViewBuilder content: () -> Content) {
        self.app = app
        self._themes = ObservedObject(wrappedValue: app.themes)
        self.content = content()
    }

    var body: some View {
        content
            .environmentObject(app)
            .environmentObject(app.library)
            .environmentObject(app.themes)
            .environmentObject(app.recording)
            .environmentObject(app.player)
            .environmentObject(app.overlay)
            .environmentObject(app.calendar)
            .environmentObject(app.assistant)
            .environment(\.theme, themes.current)
            .preferredColorScheme(themes.current.colorScheme)
            .tint(themes.current.accentText)
            .font(.inter(14))
    }
}

private struct DiagnoseWindow: View {
    let recording: RecordingController
    @StateObject private var model = SpikeModel()
    var body: some View {
        SpikeView(detector: model.detector)
            .environmentObject(model)
            .environmentObject(recording)
    }
}
