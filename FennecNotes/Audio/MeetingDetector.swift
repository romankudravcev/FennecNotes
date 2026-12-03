import CoreAudio
import Foundation

/// Meeting-Apps, die erkannt werden. Neue Apps = neuer case + Bundle-Präfixe.
enum MeetingApp: String, CaseIterable, Identifiable, Codable {
    case teams, slack

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .teams: return "Microsoft Teams"
        case .slack: return "Slack"
        }
    }

    /// Präfixe, damit auch Helper-Prozesse (z. B. "<id>.helper") erfasst werden.
    var bundlePrefixes: [String] {
        switch self {
        case .teams: return ["com.microsoft.teams"]
        case .slack: return ["com.tinyspeck.slackmacgap"]
        }
    }

    func matches(_ bundleID: String) -> Bool {
        bundlePrefixes.contains { bundleID.hasPrefix($0) }
    }
}

struct AudioProcessInfo: Identifiable, Hashable {
    let id: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let isRunningInput: Bool
    let isRunningOutput: Bool

    var meetingApp: MeetingApp? { MeetingApp.allCases.first { $0.matches(bundleID) } }
}

enum AudioProcesses {
    /// Alle Prozesse, die Core Audio gerade kennt (macOS 14.2+).
    static func list() -> [AudioProcessInfo] {
        guard let ids = try? AudioObjectID.system.readObjectIDs(kAudioHardwarePropertyProcessObjectList) else { return [] }
        return ids.compactMap { id in
            let pid = (try? id.read(kAudioProcessPropertyPID, default: pid_t(-1))) ?? -1
            let bundleID = id.readString(kAudioProcessPropertyBundleID) ?? "pid:\(pid)"
            let input = ((try? id.read(kAudioProcessPropertyIsRunningInput, default: UInt32(0))) ?? 0) != 0
            let output = ((try? id.read(kAudioProcessPropertyIsRunningOutput, default: UInt32(0))) ?? 0) != 0
            return AudioProcessInfo(id: id, pid: pid, bundleID: bundleID, isRunningInput: input, isRunningOutput: output)
        }
    }
}

/// Erkennt Meetings daran, dass Teams/Slack das Mikrofon benutzt.
@MainActor
final class MeetingDetector: ObservableObject {
    @Published private(set) var activeApp: MeetingApp?
    @Published private(set) var processes: [AudioProcessInfo] = []

    var onMeetingStarted: ((MeetingApp) -> Void)?
    var onMeetingEnded: ((MeetingApp) -> Void)?

    /// So lange muss das Mikro benutzt werden, bevor es als Meeting zählt.
    var startThreshold: TimeInterval = 2
    /// So lange darf das Mikro ungenutzt sein, bevor das Meeting als beendet gilt.
    var endGrace: TimeInterval = 5

    private var timer: Timer?
    private var micSince: [MeetingApp: Date] = [:]
    private var lastMicUse: [MeetingApp: Date] = [:]

    func start() {
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func poll() {
        processes = AudioProcesses.list().sorted { $0.bundleID < $1.bundleID }
        let now = Date()

        for app in MeetingApp.allCases {
            let usingMic = processes.contains { app.matches($0.bundleID) && $0.isRunningInput }
            if usingMic {
                if micSince[app] == nil { micSince[app] = now }
                lastMicUse[app] = now
            } else {
                micSince[app] = nil
            }

            if activeApp == nil, let since = micSince[app], now.timeIntervalSince(since) >= startThreshold {
                activeApp = app
                onMeetingStarted?(app)
            } else if activeApp == app, !usingMic,
                      let last = lastMicUse[app], now.timeIntervalSince(last) >= endGrace {
                activeApp = nil
                onMeetingEnded?(app)
            }
        }
    }
}
