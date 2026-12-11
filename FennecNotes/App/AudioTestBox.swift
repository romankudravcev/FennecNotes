import AppKit
import SwiftUI

/// Diagnose window: records takes of the audio test protocol (Testing/AudioTestProtocol.md)
/// through the real recording pipeline and keeps the raw tracks for offline analysis.
struct AudioTestBox: View {
    @EnvironmentObject var recording: RecordingController
    @ObservedObject var detector: MeetingDetector
    @AppStorage(AudioTestCapture.enabledKey) private var keepEveryRecording = false
    @AppStorage("audioTest.scenario") private var scenario = AudioTestScenario.s3.rawValue
    @AppStorage("audioTest.source") private var source = "mic"

    /// Processes that can play "the others": everything Core Audio knows except FennecNotes itself.
    private struct Candidate: Identifiable {
        let bundleID: String
        let playing: Bool
        var id: String { bundleID }
    }

    private var processes: [Candidate] {
        let own = Bundle.main.bundleIdentifier ?? ""
        var seen: [String: Bool] = [:]
        for process in detector.processes where process.bundleID != own && !process.bundleID.hasPrefix("pid:") {
            seen[process.bundleID] = (seen[process.bundleID] ?? false) || process.isRunningOutput
        }
        let candidates = seen.map { Candidate(bundleID: $0.key, playing: $0.value) }
        return candidates.sorted { a, b in
            if a.playing != b.playing { return a.playing }
            return a.bundleID < b.bundleID
        }
    }

    var body: some View {
        GroupBox("Audio-Test") {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Szenario", selection: $scenario) {
                    ForEach(AudioTestScenario.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Picker("Ton der anderen", selection: $source) {
                    Text("Keiner (nur Mikrofon)").tag("mic")
                    Text("Microsoft Teams (echtes Meeting)").tag("teams")
                    Text("Slack (echtes Meeting)").tag("slack")
                    if !processes.isEmpty { Divider() }
                    ForEach(processes) { process in
                        Text((process.playing ? "🔊 " : "") + process.bundleID).tag(process.bundleID)
                    }
                }
                Text("Podcast im Browser: com.apple.WebKit.GPU (Safari) bzw. der Browser selbst; Musik-App: com.apple.Music; QuickTime: com.apple.QuickTimePlayerX. 🔊 = spielt gerade Ton.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Testaufnahme starten") {
                        recording.startTest(scenario: AudioTestScenario(rawValue: scenario) ?? .free, tapBundleID: source)
                    }
                    .disabled(recording.phase != .idle)
                    Button("Stopp") { recording.stop() }
                        .disabled(!recording.isRecording)
                }
                if case .processing(let text) = recording.phase {
                    Text(text).font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                Toggle("Rohaufnahmen jeder Aufnahme behalten", isOn: $keepEveryRecording)
                Text("Speichert Mikrofon und Meeting-Ton unbearbeitet (FLAC), die Wiedergabe-Dateien, das Transkript vor und nach dem Echo-Filter und die Geräte-Infos. Nur auf diesem Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Test-Ordner im Finder zeigen") {
                    try? FileManager.default.createDirectory(at: AudioTestCapture.root, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([AudioTestCapture.root])
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
