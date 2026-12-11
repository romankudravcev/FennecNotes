import AVFoundation
import Foundation

/// Nimmt das Standard-Mikrofon auf. Voice Processing = Echo-Unterdrückung (wichtig ohne Kopfhörer).
///
/// The recording survives a change of input device or format mid-meeting (AirPods connecting,
/// a headset switching to call mode when Teams opens the mic): AVAudioEngine stops on such a
/// change, so the engine is started again on the new input and the file carries on in its
/// original format. A pause while the device switches is filled with silence, so the mic stays
/// in step with the meeting audio.
final class MicRecorder {
    var onLevel: ((Float) -> Void)?
    var onBuffer: ((AVAudioPCMBuffer) -> Void)?

    private var engine = AVAudioEngine()
    private var file: AVAudioFile?
    private var fileFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var voiceProcessing = false
    private var configObserver: NSObjectProtocol?
    /// Serialises writes, restarts and stop.
    private let queue = DispatchQueue(label: "fennec.mic")
    private(set) var isRunning = false
    /// Host time of the first recorded sample, to line the mic up with the meeting audio.
    private(set) var firstHostTime: UInt64?
    private var framesWritten: Int64 = 0
    /// Set when the engine restarts: the next buffer is checked for a gap. Only then, because
    /// comparing every buffer would also catch normal clock drift and drop silence into speech.
    private var checkGap = false

    /// Gaps shorter than this are clock jitter, not a device switch.
    private static let minGap = 0.25

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start(fileURL: URL, voiceProcessing: Bool) throws {
        guard !isRunning else { return }
        self.voiceProcessing = voiceProcessing
        firstHostTime = nil
        framesWritten = 0
        checkGap = false
        converter = nil

        let format = try startEngine()
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forWriting: fileURL,
                                   settings: format.settings,
                                   commonFormat: .pcmFormatFloat32,
                                   interleaved: format.isInterleaved)
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            throw error
        }
        // Buffers are already arriving on `queue`; hand the file over there.
        queue.sync {
            self.file = file
            fileFormat = format
            isRunning = true
        }

        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil
        ) { [weak self] note in
            guard let self, (note.object as? AVAudioEngine) === self.engine else { return }
            self.queue.async { self.restart() }
        }
    }

    func stop() {
        guard isRunning else { return }
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        // On the queue, so a restart that is under way can't bring a new engine up afterwards.
        queue.sync {
            isRunning = false
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            file = nil
            fileFormat = nil
            converter = nil
        }
    }

    // MARK: Engine

    /// Starts a fresh engine on the current default input and returns its format.
    @discardableResult
    private func startEngine() throws -> AVAudioFormat {
        engine = AVAudioEngine()
        let input = engine.inputNode
        if voiceProcessing {
            try input.setVoiceProcessingEnabled(true)
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw CoreAudioError.message(String(localized: "Kein Mikrofon gefunden"))
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, when in
            guard let self, let copy = buffer.deepCopy() else { return }
            let hostTime = when.isHostTimeValid ? when.hostTime : nil
            self.queue.async { self.write(copy, hostTime: hostTime) }
        }
        engine.prepare()
        try engine.start()
        return format
    }

    /// Called on `queue` after the engine stopped because the device or its format changed.
    private func restart() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        converter = nil
        checkGap = true
        AudioTestLog.note("Mikro: Gerät oder Format geändert, Neustart")
        // The new device may need a moment; try a few times before giving up.
        for attempt in 0..<5 {
            do {
                let format = try startEngine()
                AudioTestLog.note("Mikro läuft wieder: \(format.sampleRate) Hz, \(format.channelCount) Kanäle")
                return
            } catch {
                Thread.sleep(forTimeInterval: 0.2 * Double(attempt + 1))
            }
        }
    }

    // MARK: Writing (on `queue`)

    private func write(_ buffer: AVAudioPCMBuffer, hostTime: UInt64?) {
        guard isRunning, let file, let fileFormat,
              let converted = convert(buffer, to: fileFormat) else { return }

        if let hostTime {
            if let first = firstHostTime, checkGap {
                // Fill the gap of the device switch with silence, so later speech stays at the right time.
                checkGap = false
                let expected = AVAudioTime.seconds(forHostTime: first) + Double(framesWritten) / fileFormat.sampleRate
                let gap = AVAudioTime.seconds(forHostTime: hostTime) - expected
                if gap > Self.minGap {
                    AudioTestLog.note("Mikro: Lücke von \(String(format: "%.2f", gap)) s mit Stille gefüllt")
                    writeSilence(seconds: gap, to: file, format: fileFormat)
                }
            } else if firstHostTime == nil {
                firstHostTime = hostTime
            }
        }
        do {
            try file.write(from: converted)
            framesWritten += Int64(converted.frameLength)
        } catch {}
        onLevel?(converted.rmsLevel)
        onBuffer?(converted)
    }

    private func writeSilence(seconds: Double, to file: AVAudioFile, format: AVAudioFormat) {
        var remaining = AVAudioFrameCount(min(seconds, 30) * format.sampleRate)
        while remaining > 0 {
            let chunk = min(remaining, 48_000)
            guard let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return }
            silence.frameLength = chunk   // freshly allocated buffers are zeroed
            guard (try? file.write(from: silence)) != nil else { return }
            framesWritten += Int64(chunk)
            remaining -= chunk
        }
    }

    /// The buffer in the file's format: unchanged when it already is, otherwise resampled/remapped.
    private func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
        }
        guard let converter else { return nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil && out.frameLength > 0 ? out : nil
    }
}
