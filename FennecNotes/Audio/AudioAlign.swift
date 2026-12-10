import AVFoundation
import Foundation

/// Lines up the two recordings and cleans the mic track for playback.
enum AudioAlign {
    /// Seconds between the first mic sample and the first meeting-audio sample
    /// (positive: the meeting audio started later).
    static func offset(micHostTime: UInt64?, systemHostTime: UInt64?) -> Double {
        guard let mic = micHostTime, let system = systemHostTime else { return 0 }
        return AVAudioTime.seconds(forHostTime: system) - AVAudioTime.seconds(forHostTime: mic)
    }

    /// Puts `seconds` of silence in front of a recording, so both tracks share one timeline.
    static func padStart(_ url: URL, seconds: Double) throws {
        guard seconds > 0.01 else { return }
        let input = try AVAudioFile(forReading: url)
        let format = input.processingFormat
        let temp = url.deletingLastPathComponent().appending(path: "aligned-" + url.lastPathComponent)
        try? FileManager.default.removeItem(at: temp)
        do {
            let output = try AVAudioFile(forWriting: temp, settings: input.fileFormat.settings,
                                         commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            let silenceFrames = AVAudioFrameCount(seconds * format.sampleRate)
            if let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: silenceFrames) {
                silence.frameLength = silenceFrames   // freshly allocated buffers are zeroed
                try output.write(from: silence)
            }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_768) else { return }
            while input.framePosition < input.length {
                try input.read(into: buffer)
                if buffer.frameLength == 0 { break }
                try output.write(from: buffer)
            }
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
    }

    /// Gain per 10 ms for the mic track: low only where the mic holds nothing but echo.
    ///
    /// How loud the echo is depends on the room and on headphones, so it is measured: where the
    /// meeting audio plays, the mic level divided by the meeting level is the echo "coupling".
    /// A low percentile of that ratio is the echo alone (when you talk as well, the mic is louder).
    /// A frame is echo when the mic is no louder than that coupling predicts (plus 10 dB room);
    /// anything louder is you and stays untouched. With headphones the coupling is just the room
    /// noise, so your voice always stands out and is never turned down.
    static func duckingGains(mic: [Float], system: [Float], boost: Float) -> [Float] {
        let count = max(mic.count, system.count)
        guard count > 0, !system.isEmpty else { return [] }
        let ducked = max(0.004, 0.12 / max(1, boost))
        let sorted = system.sorted()
        let floor = sorted[sorted.count / 5]
        let threshold = max(0.004, floor * 3)

        // Loudest meeting level of the last 300 ms: echo arrives late and rings on in the room.
        let delay = 30
        var recent = [Float](repeating: 0, count: count)
        var window: [(index: Int, level: Float)] = []   // decreasing levels: sliding maximum
        for i in 0..<count {
            let level = i < system.count ? system[i] : 0
            while let last = window.last, last.level <= level { window.removeLast() }
            window.append((i, level))
            while let first = window.first, first.index < i - delay { window.removeFirst() }
            recent[i] = window.first?.level ?? 0
        }

        // Echo coupling, measured where the meeting audio plays.
        var ratios: [Float] = []
        for i in 0..<min(mic.count, count) where recent[i] > threshold { ratios.append(mic[i] / recent[i]) }
        guard ratios.count >= 50 else { return [Float](repeating: 1, count: count) }   // hardly any meeting audio
        ratios.sort()
        let coupling = ratios[ratios.count * 3 / 10]
        let margin: Float = 3   // about 10 dB above the expected echo counts as your voice

        // You, speaking: the mic clearly above the expected echo. Widened by 150 ms on both
        // sides, so quiet syllables and word ends inside your speech aren't turned down.
        var speaking = [Bool](repeating: false, count: count)
        let spread = 15
        for i in 0..<min(mic.count, count) where mic[i] > max(coupling * recent[i] * margin, 0.003) {
            for j in max(0, i - spread)...min(count - 1, i + spread) { speaking[j] = true }
        }

        var gain = [Float](repeating: 1, count: count)
        for i in 0..<count where recent[i] > threshold && !speaking[i] { gain[i] = ducked }
        // Smooth the edges (about 30 ms) so there are no clicks.
        var current: Float = 1
        for i in 0..<count {
            current += (gain[i] - current) * 0.35
            gain[i] = current
        }
        return gain
    }

    /// RMS per `hop` seconds of the first channel.
    static func envelope(of url: URL, hop: Double = 0.01) -> [Float] {
        guard let file = try? AVAudioFile(forReading: url) else { return [] }
        let frameSize = AVAudioFrameCount(file.processingFormat.sampleRate * hop)
        guard frameSize > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frameSize) else { return [] }
        var result: [Float] = []
        while file.framePosition < file.length {
            do { try file.read(into: buffer, frameCount: frameSize) } catch { break }
            guard buffer.frameLength > 0 else { break }
            result.append(buffer.rmsLevel)
        }
        return result
    }

    /// Writes the mic track as AAC, turned down where it only carries echo of the meeting audio.
    /// Without headphones the mic hears the speakers; played together that sounds like an echo.
    /// Your own voice stays at full volume, also while the others talk (with headphones there is
    /// no echo at all, so nothing is turned down).
    /// `boost` is the gain the mic was already raised by (MicLevel). The echo got louder with it,
    /// so the ducking goes deeper by the same amount and the echo stays as quiet as before.
    static func exportCleanMic(from mic: URL, systemEnvelope: [Float], boost: Float = 1, to destination: URL) throws {
        let smoothed = duckingGains(mic: envelope(of: mic), system: systemEnvelope, boost: boost)
        let hop = 0.01

        let input = try AVAudioFile(forReading: mic)
        let format = input.processingFormat
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        try? FileManager.default.removeItem(at: destination)
        let output = try AVAudioFile(forWriting: destination, settings: settings,
                                     commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_768) else { return }
        let samplesPerHop = format.sampleRate * hop
        var position: Int64 = 0
        while input.framePosition < input.length {
            try input.read(into: buffer)
            let frames = Int(buffer.frameLength)
            if frames == 0 { break }
            if let data = buffer.floatChannelData, !format.isInterleaved {
                for frame in 0..<frames {
                    let index = Int(Double(position + Int64(frame)) / samplesPerHop)
                    let g = index < smoothed.count ? smoothed[index] : 1
                    if g < 0.999 {
                        for channel in 0..<Int(format.channelCount) { data[channel][frame] *= g }
                    }
                }
            }
            position += Int64(frames)
            try output.write(from: buffer)
        }
    }
}
