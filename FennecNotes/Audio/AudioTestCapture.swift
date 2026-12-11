import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

/// Keeps everything of a recording that is needed to work on the audio processing offline:
/// the untouched mic and meeting tracks, the files playback uses, the transcript before and
/// after the echo filter, and what the devices were doing (names, Bluetooth or built-in,
/// sample rates, volume, switches during the take).
///
/// Off by default. Turned on in the Diagnose window (for every recording) or for one take with
/// "Testaufnahme starten". Each take gets its own folder under `AudioTests/`:
///
///     AudioTests/2026-12-11_14-03-22 S2 Lautsprecher/
///         raw/mic.flac        the mic exactly as recorded (before leveling, alignment, ducking)
///         raw/system.flac     the meeting audio exactly as recorded
///         playback/mic.m4a    what the player plays (after all processing)
///         playback/system.m4a
///         transcript.json     segments before and after the echo filter
///         meta.json           devices, offsets, gains, events
final class AudioTestCapture {
    static let enabledKey = "audioTest.keepRaw"
    static var keepEveryRecording: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static var root: URL {
        URL.applicationSupportDirectory.appending(path: "FennecNotes/AudioTests", directoryHint: .isDirectory)
    }

    let folder: URL
    private var meta: Meta

    init?(title: String, scenario: String?, tapProcesses: [String]) {
        let stamp = Self.stampFormatter.string(from: Date())
        let name = [stamp, scenario].compactMap { $0 }.joined(separator: " ")
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        folder = Self.root.appending(path: name, directoryHint: .isDirectory)
        do { try FileManager.default.createDirectory(at: folder.appending(path: "raw"), withIntermediateDirectories: true) }
        catch { return nil }
        meta = Meta(scenario: scenario, title: title, startedAt: Date(),
                    app: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                    build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String,
                    os: ProcessInfo.processInfo.operatingSystemVersionString,
                    machine: Self.machineModel(),
                    tapProcesses: tapProcesses,
                    devicesAtStart: .current())
        AudioTestLog.reset()
    }

    /// Right after recording stopped, before anything touches the files: copies them as they are.
    /// On APFS a copy is a clone, so this is instant even for long takes.
    func captureRaw(workDir: URL, micHostTime: UInt64?, systemHostTime: UInt64?, systemOffset: Double) {
        meta.stoppedAt = Date()
        meta.devicesAtStop = .current()
        meta.micFirstHostTime = micHostTime.map { AVAudioTime.seconds(forHostTime: $0) }
        meta.systemFirstHostTime = systemHostTime.map { AVAudioTime.seconds(forHostTime: $0) }
        meta.systemOffset = systemOffset
        let fm = FileManager.default
        for name in ["mic", "system"] {
            let source = workDir.appending(path: "\(name).wav")
            guard fm.fileExists(atPath: source.path) else { continue }
            let target = folder.appending(path: "raw/\(name).wav")
            try? fm.copyItem(at: source, to: target)
            let info = Self.fileInfo(target)
            if name == "mic" { meta.micFile = info } else { meta.systemFile = info }
        }
    }

    func setMicBoost(_ boost: Float) { meta.micBoost = boost }

    func setTranscript(beforeEchoFilter: [TranscriptSegment], afterEchoFilter: [TranscriptSegment]) {
        let transcript = Transcript(beforeEchoFilter: beforeEchoFilter, afterEchoFilter: afterEchoFilter)
        if let data = try? Self.encoder.encode(transcript) {
            try? data.write(to: folder.appending(path: "transcript.json"))
        }
    }

    func note(_ text: String) { AudioTestLog.note(text) }

    /// After the audio was stored: copies the playback files, writes meta.json and compresses
    /// the raw tracks to FLAC (lossless, about half the size) in the background.
    func finish(playbackFolder: URL?) {
        let fm = FileManager.default
        if let playbackFolder {
            let target = folder.appending(path: "playback", directoryHint: .isDirectory)
            try? fm.createDirectory(at: target, withIntermediateDirectories: true)
            for name in ["mic.m4a", "system.m4a"] {
                let source = playbackFolder.appending(path: name)
                if fm.fileExists(atPath: source.path) { try? fm.copyItem(at: source, to: target.appending(path: name)) }
            }
        }
        meta.events = AudioTestLog.drain()
        if let data = try? Self.encoder.encode(meta) {
            try? data.write(to: folder.appending(path: "meta.json"))
        }
        let raw = folder.appending(path: "raw")
        Task.detached(priority: .background) {
            let fm = FileManager.default
            for name in ["mic", "system"] {
                let wav = raw.appending(path: "\(name).wav")
                guard fm.fileExists(atPath: wav.path) else { continue }
                if (try? Self.compressLossless(wav)) == true { try? fm.removeItem(at: wav) }
            }
        }
    }

    // MARK: Lossless compression

    /// Writes `x.flac` next to `x.wav`. Returns true only if the FLAC file reads back with the
    /// same length; otherwise the FLAC is removed and the WAV kept.
    private static func compressLossless(_ wav: URL) throws -> Bool {
        let input = try AVAudioFile(forReading: wav)
        let format = input.processingFormat
        let flac = wav.deletingPathExtension().appendingPathExtension("flac")
        try? FileManager.default.removeItem(at: flac)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatFLAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVEncoderBitDepthHintKey: 24,
        ]
        do {
            let output = try AVAudioFile(forWriting: flac, settings: settings,
                                         commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536) else { return false }
            while input.framePosition < input.length {
                try input.read(into: buffer)
                if buffer.frameLength == 0 { break }
                try output.write(from: buffer)
            }
        } catch {
            try? FileManager.default.removeItem(at: flac)
            throw error
        }
        let check = try AVAudioFile(forReading: flac)
        guard abs(check.length - input.length) < 4_096 else {
            try? FileManager.default.removeItem(at: flac)
            return false
        }
        return true
    }

    // MARK: Helpers

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return formatter
    }()

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static func fileInfo(_ url: URL) -> FileInfo? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.fileFormat
        return FileInfo(sampleRate: format.sampleRate, channels: Int(format.channelCount),
                        frames: file.length, seconds: Double(file.length) / format.sampleRate)
    }

    private static func machineModel() -> String? {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return nil }
        var chars = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &chars, &size, nil, 0)
        return String(cString: chars)
    }

    // MARK: Files

    private struct Meta: Codable {
        var scenario: String?
        var title: String
        var startedAt: Date
        var stoppedAt: Date?
        var app: String?
        var build: String?
        var os: String
        var machine: String?
        var tapProcesses: [String]
        var devicesAtStart: AudioDevicesSnapshot
        var devicesAtStop: AudioDevicesSnapshot?
        var micFirstHostTime: Double?
        var systemFirstHostTime: Double?
        /// Seconds the meeting track started after the mic (positive) or before it (negative).
        var systemOffset: Double?
        var micFile: FileInfo?
        var systemFile: FileInfo?
        /// Gain MicLevel applied to the mic before transcription and playback.
        var micBoost: Float?
        var events: [AudioTestLog.Event] = []
    }

    private struct FileInfo: Codable {
        var sampleRate: Double
        var channels: Int
        var frames: Int64
        var seconds: Double
    }

    private struct Transcript: Codable {
        var beforeEchoFilter: [TranscriptSegment]
        var afterEchoFilter: [TranscriptSegment]
    }
}

/// Default input and output device at one moment.
struct AudioDevicesSnapshot: Codable {
    var input: AudioDeviceSnapshot?
    var output: AudioDeviceSnapshot?

    static func current() -> AudioDevicesSnapshot {
        AudioDevicesSnapshot(input: .defaultDevice(kAudioHardwarePropertyDefaultInputDevice, scope: kAudioObjectPropertyScopeInput),
                             output: .defaultDevice(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeOutput))
    }
}

struct AudioDeviceSnapshot: Codable {
    var name: String?
    var uid: String?
    /// "bltn" built-in, "blue" Bluetooth, "usb", "hdmi", "dprt" DisplayPort, "airp" AirPlay, "virt" virtual …
    var transport: String?
    var sampleRate: Double?
    /// 0…1, where the device offers it (speakers: output volume; mics: input gain).
    var volume: Float?
    var channels: Int?

    static func defaultDevice(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope) -> AudioDeviceSnapshot? {
        guard let id: AudioDeviceID = read(.system, selector, initial: AudioDeviceID.unknown), id.isValid else { return nil }
        var snapshot = AudioDeviceSnapshot()
        snapshot.name = id.readString(kAudioObjectPropertyName)
        snapshot.uid = id.readString(kAudioDevicePropertyDeviceUID)
        snapshot.transport = read(id, kAudioDevicePropertyTransportType, initial: UInt32(0)).map(fourCC)
        snapshot.sampleRate = read(id, kAudioDevicePropertyNominalSampleRate, initial: Float64(0))
        snapshot.volume = read(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: scope, initial: Float32(-1))
            ?? read(id, kAudioDevicePropertyVolumeScalar, scope: scope, initial: Float32(-1))
            ?? read(id, kAudioDevicePropertyVolumeScalar, scope: scope, element: 1, initial: Float32(-1))
        if let format: AudioStreamBasicDescription = read(id, kAudioDevicePropertyStreamFormat, scope: scope,
                                                          initial: AudioStreamBasicDescription()) {
            snapshot.channels = Int(format.mChannelsPerFrame)
        }
        return snapshot
    }

    private static func read<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
                                initial: T) -> T? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        guard AudioObjectHasProperty(id, &addr) else { return nil }
        var size = UInt32(MemoryLayout<T>.size)
        var value = initial
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func fourCC(_ value: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((value >> UInt32($0)) & 0xFF) }
        let text = String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? ""
        return text.isEmpty ? String(value) : text
    }
}

/// What happened to the devices during a take (switches, gaps, rate changes). Written from the
/// audio threads, so it is locked. Costs nothing worth mentioning when no test is running.
enum AudioTestLog {
    struct Event: Codable {
        var time: Double
        var text: String
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var events: [Event] = []
    nonisolated(unsafe) private static var start = Date()

    static func reset() {
        lock.lock(); defer { lock.unlock() }
        events = []
        start = Date()
    }

    static func note(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        guard events.count < 1_000 else { return }
        events.append(Event(time: Date().timeIntervalSince(start), text: text))
    }

    static func drain() -> [Event] {
        lock.lock(); defer { lock.unlock() }
        let result = events
        events = []
        return result
    }
}

/// The takes of the test protocol (Testing/AudioTestProtocol.md), so each folder says what it is.
enum AudioTestScenario: String, CaseIterable, Identifiable {
    case s1 = "S1 AirPods"
    case s2 = "S2 Kopfhoerer + Mac-Mikro"
    case s3 = "S3 Lautsprecher normal"
    case s4 = "S4 Lautsprecher laut"
    case s5 = "S5 Externe Lautsprecher"
    case s6 = "S6 Geraetewechsel"
    case s7 = "S7 Echtes Teams-Meeting"
    case free = "Frei"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .s1: return "S1 · AirPods (Ton + Mikro)"
        case .s2: return "S2 · Kopfhörer + Mac-Mikrofon"
        case .s3: return "S3 · Mac-Lautsprecher, normal laut"
        case .s4: return "S4 · Mac-Lautsprecher, laut"
        case .s5: return "S5 · Externe Lautsprecher/Monitor"
        case .s6: return "S6 · Gerätewechsel mittendrin"
        case .s7: return "S7 · Echtes Teams-Meeting"
        case .free: return "Freie Aufnahme"
        }
    }
}
