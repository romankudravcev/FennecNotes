import SwiftUI

struct SpikeView: View {
    @EnvironmentObject var model: SpikeModel
    @ObservedObject var detector: MeetingDetector

    var body: some View {
        HSplitView {
            controls
                .frame(minWidth: 320, idealWidth: 360, maxWidth: 420)
            content
                .frame(minWidth: 520)
        }
        .frame(minWidth: 900, minHeight: 600)
    }

    // MARK: - Linke Spalte

    private var controls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                statusCard

                AudioTestBox(detector: detector)

                GroupBox("Aufnahme") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Bei Meeting automatisch aufnehmen (3 s Countdown)", isOn: $model.autoRecord)
                        Toggle("Echo-Unterdrückung (ohne Kopfhörer)", isOn: $model.voiceProcessing)
                        Divider()
                        HStack {
                            Button("Nur Mikro") { model.startRecording(.micOnly) }
                            Button("Teams") { model.startRecording(.app(.teams)) }
                            Button("Slack") { model.startRecording(.app(.slack)) }
                        }
                        .disabled(model.phase != .idle)
                        HStack {
                            Button("Erneut verarbeiten") { model.reprocessLast() }
                            Button("Im Finder zeigen") { model.revealLastSession() }
                        }
                        .disabled(model.lastSession == nil || model.phase != .idle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GroupBox("Audio-Prozesse (live)") {
                    VStack(alignment: .leading, spacing: 4) {
                        if detector.processes.isEmpty {
                            Text("Keine").foregroundStyle(.secondary)
                        }
                        ForEach(detector.processes) { process in
                            HStack(spacing: 6) {
                                Image(systemName: process.isRunningInput ? "mic.fill" : "mic.slash")
                                    .foregroundStyle(process.isRunningInput ? .red : .secondary)
                                Image(systemName: process.isRunningOutput ? "speaker.wave.2.fill" : "speaker.slash")
                                    .foregroundStyle(process.isRunningOutput ? .blue : .secondary)
                                Text(process.bundleID)
                                    .font(.caption.monospaced())
                                    .fontWeight(process.meetingApp != nil ? .bold : .regular)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
        }
    }

    @ViewBuilder
    private var statusCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                switch model.phase {
                case .idle:
                    Label(detector.activeApp.map { "\($0.displayName) aktiv, keine Aufnahme" } ?? "Bereit, kein Meeting erkannt",
                          systemImage: "ear")
                case let .countdown(app, seconds):
                    Label("\(app.displayName) erkannt – Aufnahme in \(seconds) …", systemImage: "timer")
                        .font(.headline)
                    HStack {
                        Button("Nicht aufnehmen", role: .cancel) { model.cancelCountdown() }
                        Button("Jetzt aufnehmen") { model.recordNow() }.keyboardShortcut(.defaultAction)
                    }
                case let .recording(source, since):
                    HStack {
                        Circle().fill(.red).frame(width: 10, height: 10)
                        Text(source.label).font(.headline)
                        Spacer()
                        Text(since, style: .timer).monospacedDigit()
                    }
                    LevelBar(label: "Mikro", level: model.micLevel)
                    if case .app = source { LevelBar(label: "Meeting", level: model.systemLevel) }
                    Button("Stopp", role: .destructive) { model.stopRecording() }
                case let .processing(text):
                    HStack { ProgressView().controlSize(.small); Text(text) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Rechte Spalte

    private var content: some View {
        VSplitView {
            HSplitView {
                transcript.frame(minWidth: 260)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Notizen").font(.headline)
                    TextEditor(text: $model.notes)
                        .font(.body.monospaced())
                }
                .padding(8)
                .frame(minWidth: 200)
            }
            .frame(minHeight: 300)

            TabView {
                ScrollView {
                    Text(model.summaryMarkdown.isEmpty ? "Noch keine Zusammenfassung." : model.summaryMarkdown)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .tabItem { Text("Zusammenfassung") }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(model.log.enumerated()), id: \.offset) { index, line in
                                Text(line).font(.caption.monospaced()).textSelection(.enabled).id(index)
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: model.log.count) { _, count in proxy.scrollTo(count - 1) }
                }
                .tabItem { Text("Log") }
            }
            .frame(minHeight: 160)
        }
    }

    private var isRecording: Bool {
        if case .recording = model.phase { return true }
        return false
    }

    @ViewBuilder
    private var transcript: some View {
        if isRecording || (model.segments.isEmpty && !(model.liveMic.isEmpty && model.liveSystem.isEmpty)) {
            liveTranscript
        } else {
            finalTranscript
        }
    }

    private var liveTranscript: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Live-Transkript").font(.headline)
                Spacer()
                Toggle("Live", isOn: $model.liveEnabled).toggleStyle(.switch).controlSize(.mini)
                    .disabled(isRecording)
            }
            LiveBox(title: LanguageRegistry.fallback.meLabel, color: .accentColor, text: model.liveMic)
            LiveBox(title: "Meeting", color: .orange, text: model.liveSystem)
        }
        .padding(8)
    }

    private var finalTranscript: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Transkript").font(.headline)
                Spacer()
                Toggle("Live", isOn: $model.liveEnabled).toggleStyle(.switch).controlSize(.mini)
            }
            List(model.segments) { segment in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(segment.speaker).bold()
                            .foregroundStyle(segment.source == .mic ? Color.accentColor : .orange)
                        Text(segment.start.timestamp).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Text(segment.text).textSelection(.enabled)
                }
            }
        }
        .padding(8)
    }
}

/// Zeigt bestätigten Text normal und vorläufigen Text grau, scrollt automatisch ans Ende.
struct LiveBox: View {
    let title: String
    let color: Color
    let text: LiveText

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).bold().foregroundStyle(color)
            ScrollViewReader { proxy in
                ScrollView {
                    (Text(text.confirmed) + Text(text.volatile.isEmpty ? "" : " " + text.volatile).foregroundColor(.secondary))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    Color.clear.frame(height: 1).id("end")
                }
                .onChange(of: text) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }
            .overlay {
                if text.isEmpty {
                    Text("Warte auf Sprache …").foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct LevelBar: View {
    let label: String
    let level: Float

    var body: some View {
        HStack {
            Text(label).font(.caption).frame(width: 55, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(.green)
                        .frame(width: geo.size.width * CGFloat(min(1, level * 5)))
                }
            }
            .frame(height: 6)
        }
    }
}
