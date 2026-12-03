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

    /// Writes the mic track as AAC, turned down while the meeting audio plays.
    /// Without headphones the mic hears the speakers; played together that sounds like an echo.
    /// Your own voice while the others are quiet stays at full volume.
    /// `boost` is the gain the mic was already raised by (MicLevel). The echo got louder with it,
    /// so the ducking goes deeper by the same amount and the echo stays as quiet as before.
    static func exportCleanMic(from mic: URL, systemEnvelope: [Float], boost: Float = 1, to destination: URL) throws {
        let ducked = max(0.004, 0.12 / max(1, boost))
        let hop = 0.01
        let sorted = systemEnvelope.sorted()
        let floor = sorted.isEmpty ? 0 : sorted[sorted.count / 5]
        let threshold = max(0.004, floor * 3)

        // Gain per 10 ms: low where the meeting audio is (or just was) audible.
        // The window reaches 400 ms past the meeting audio to cover the speaker-to-mic delay and room echo.
        let hold = Int(0.4 / hop), lead = Int(0.05 / hop)
        var gain = [Float](repeating: 1, count: systemEnvelope.count + hold + 1)
        for (i, level) in systemEnvelope.enumerated() where level > threshold {
            for j in max(0, i - lead)...min(gain.count - 1, i + hold) { gain[j] = ducked }
        }
        // Smooth the edges (about 30 ms) so there are no clicks.
        var smoothed = gain
        var current: Float = 1
        for i in 0..<gain.count {
            current += (gain[i] - current) * 0.35
            smoothed[i] = current
        }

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
