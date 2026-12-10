import AVFoundation
import FluidAudioKit
import Foundation

/// Loads the Parakeet models once and shares them between live and post-meeting transcription.
actor ModelStore {
    static let shared = ModelStore()
    private var asrModels: AsrModels?
    private var loading: Task<AsrModels, Error>?

    func asr() async throws -> AsrModels {
        if let asrModels { return asrModels }
        if let loading { return try await loading.value }
        try await ModelDownloadConsent.shared.require()
        let task = Task { try await AsrModels.downloadAndLoad() }
        loading = task
        do {
            let models = try await task.value
            asrModels = models
            loading = nil
            return models
        } catch {
            loading = nil
            throw error
        }
    }
}

/// Live transcription of one track (mic or meeting sound) with about one second of delay.
///
/// FluidAudio's sliding-window streamer only emits text every ~11 s, which does not feel live.
/// Instead this re-transcribes the current, still-open phrase about once a second (shown as
/// "volatile" text) and commits it as "confirmed" when the speaker pauses or the phrase gets long.
/// Parakeet on the Neural Engine is fast enough that this costs only a few percent of CPU/ANE.
final class LiveTrack {
    let source: TrackSource
    /// (confirmed text, volatile text). Called on a background queue.
    var onUpdate: ((String, String) -> Void)?
    /// A finished phrase, the moment it started and its 16 kHz audio. Called on a background queue.
    var onPhrase: ((String, Date, [Float]) -> Void)?
    /// Called once if live transcription cannot start or fails.
    var onError: ((String) -> Void)?

    private static let sampleRate = 16_000.0
    private static let tick: Duration = .milliseconds(900)
    private static let maxPhrase = 12.0          // seconds; longer phrases are committed
    private static let pauseToCommit = 0.7       // seconds of quiet that end a phrase
    private static let minPhrase = 1.2           // shorter audio is not worth transcribing
    private static let silenceRMS: Float = 0.004

    private let queue = DispatchQueue(label: "fennec.livetrack")
    private var converter: AVAudioConverter?
    private var converterInput: AVAudioFormat?
    private let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    // Guarded by `queue`.
    private var phrase: [Float] = []
    private var phraseStart = Date()
    private var running = false

    private var manager: AsrManager?
    private var loop: Task<Void, Never>?
    private var confirmed = ""
    private var lastVolatile = ""

    init(source: TrackSource) {
        self.source = source
    }

    func start() async throws {
        let models = try await ModelStore.shared.asr()
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        self.manager = manager
        queue.sync { running = true }
        loop = Task.detached(priority: .userInitiated) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: LiveTrack.tick)
                guard !Task.isCancelled, let self else { return }
                await self.step()
            }
        }
    }

    /// Called from the audio thread. Converts to 16 kHz mono right away (small buffers, cheap).
    func feed(_ buffer: AVAudioPCMBuffer) {
        guard let copy = buffer.deepCopy() else { return }
        queue.async { [weak self] in
            guard let self, self.running, let samples = self.convert(copy) else { return }
            if self.phrase.isEmpty { self.phraseStart = Date() }
            self.phrase.append(contentsOf: samples)
        }
    }

    /// Stops and returns everything that was recognized.
    func finish() async -> String {
        // Wait for a step that's still transcribing: otherwise it commits its phrase while this
        // takes the same audio as the rest, and the last line shows up twice.
        let pending = loop
        loop = nil
        pending?.cancel()
        await pending?.value
        let (rest, restStart): ([Float], Date) = queue.sync {
            running = false
            defer { phrase.removeAll() }
            return (phrase, phraseStart)
        }
        if Double(rest.count) / Self.sampleRate >= Self.minPhrase, let text = await transcribe(rest), !text.isEmpty {
            confirmed = join(confirmed, text)
            onPhrase?(text, restStart, rest)
        }
        onUpdate?(confirmed, "")
        manager = nil
        return confirmed
    }

    // MARK: Internals

    private func step() async {
        let (snapshot, started): ([Float], Date) = queue.sync { (phrase, phraseStart) }
        let seconds = Double(snapshot.count) / Self.sampleRate
        guard seconds >= Self.minPhrase else { return }

        // Skip work while the phrase is only silence.
        if rms(snapshot) < Self.silenceRMS {
            queue.sync { if phrase.count >= snapshot.count { phrase.removeFirst(snapshot.count) } }
            return
        }

        let tailCount = Int(Self.pauseToCommit * Self.sampleRate)
        let pausedAtEnd = snapshot.count > tailCount && rms(Array(snapshot.suffix(tailCount))) < Self.silenceRMS
        let commit = pausedAtEnd || seconds >= Self.maxPhrase

        guard let text = await transcribe(snapshot) else { return }

        if commit {
            // Drop exactly what was transcribed; audio that arrived meanwhile stays for the next phrase.
            queue.sync {
                if phrase.count >= snapshot.count { phrase.removeFirst(snapshot.count) } else { phrase.removeAll() }
                phraseStart = Date()
            }
            if !text.isEmpty {
                confirmed = join(confirmed, text)
                onPhrase?(text, started, snapshot)
            }
            lastVolatile = ""
        } else {
            lastVolatile = text
        }
        onUpdate?(confirmed, lastVolatile)
    }

    private func transcribe(_ samples: [Float]) async -> String? {
        guard let manager else { return nil }
        var padded = samples
        if padded.count < Int(Self.sampleRate) { padded += [Float](repeating: 0, count: Int(Self.sampleRate) - padded.count) }
        do {
            var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
            let result = try await manager.transcribe(padded, decoderState: &state)
            return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            onError?(String(localized: "Live-Transkription (\(source == .mic ? String(localized: "Mikrofon") : "Meeting")): \(error.localizedDescription)"))
            return nil
        }
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> [Float]? {
        if converter == nil || converterInput != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: outputFormat)
            converterInput = buffer.format
        }
        guard let converter else { return nil }
        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, let data = output.floatChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
    }

    private func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        return (sum / Float(samples.count)).squareRoot()
    }

    private func join(_ a: String, _ b: String) -> String {
        a.isEmpty ? b : a + " " + b
    }
}

extension AVAudioPCMBuffer {
    func deepCopy() -> AVAudioPCMBuffer? {
        guard frameLength > 0,
              let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameLength) else { return nil }
        copy.frameLength = frameLength
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: audioBufferList))
        let target = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (from, to) in zip(source, target) {
            guard let src = from.mData, let dst = to.mData else { continue }
            memcpy(dst, src, Int(min(from.mDataByteSize, to.mDataByteSize)))
        }
        return copy
    }
}
