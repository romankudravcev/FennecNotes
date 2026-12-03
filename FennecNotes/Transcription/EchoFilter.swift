import AVFoundation
import Foundation

/// Removes "echo" from the mic track: without headphones the mic also hears the other people
/// through the speakers, so their words would appear twice (once as them, once as "Ich").
///
/// A mic segment counts as echo when, during that segment, the meeting audio was playing most
/// of the time and one of the meeting segments around it says roughly the same thing.
enum EchoFilter {
    /// RMS per 100 ms frame of the first channel.
    static func envelope(of url: URL) -> [Float] {
        guard let file = try? AVAudioFile(forReading: url) else { return [] }
        let format = file.processingFormat
        let frameSize = AVAudioFrameCount(format.sampleRate / 10)
        guard frameSize > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameSize) else { return [] }
        var result: [Float] = []
        while file.framePosition < file.length {
            do { try file.read(into: buffer, frameCount: frameSize) } catch { break }
            guard buffer.frameLength > 0 else { break }
            result.append(buffer.rmsLevel)
        }
        return result
    }

    static func removeEcho(from segments: [TranscriptSegment], systemEnvelope: [Float]) -> [TranscriptSegment] {
        let system = segments.filter { $0.source == .system }
        guard !system.isEmpty else { return segments }

        // "Playing" = clearly above the quiet floor of the meeting track.
        let sorted = systemEnvelope.sorted()
        let floor = sorted.isEmpty ? 0 : sorted[sorted.count / 5]
        let threshold = max(0.004, floor * 3)

        func systemActiveRatio(_ start: Double, _ end: Double) -> Double {
            guard !systemEnvelope.isEmpty else { return 1 }
            let a = max(0, Int(start * 10)), b = min(systemEnvelope.count, Int(end * 10) + 1)
            guard b > a else { return 0 }
            let active = systemEnvelope[a..<b].filter { $0 > threshold }.count
            return Double(active) / Double(b - a)
        }

        return segments.filter { segment in
            guard segment.source == .mic else { return true }
            // Echo lags the original a little, so look at meeting segments that start before or with it.
            let nearby = system.filter { $0.start <= segment.end + 1.0 && $0.end >= segment.start - 1.5 }
            guard !nearby.isEmpty else { return true }
            let overlap = systemActiveRatio(segment.start, segment.end)
            let similarity = nearby.map { similarityScore(segment.text, $0.text) }.max() ?? 0
            let isEcho = (overlap >= 0.6 && similarity >= 0.35) || (overlap >= 0.85 && similarity >= 0.2) || similarity >= 0.8
            return !isEcho
        }
    }

    /// How much of `a` appears in `b`: the better of word containment and character-trigram overlap.
    static func similarityScore(_ a: String, _ b: String) -> Double {
        let wa = words(a), wb = Set(words(b))
        let containment = wa.isEmpty ? 0 : Double(wa.filter { wb.contains($0) }.count) / Double(wa.count)
        let ta = trigrams(wa.joined()), tb = trigrams(words(b).joined())
        let dice = (ta.isEmpty || tb.isEmpty) ? 0 : 2 * Double(ta.intersection(tb).count) / Double(ta.count + tb.count)
        return max(containment, dice)
    }

    private static let numberWords: [String: String] = [
        "0": "null", "1": "eins", "2": "zwei", "3": "drei", "4": "vier", "5": "fünf", "6": "sechs", "7": "sieben", "8": "acht", "9": "neun",
        "ein": "eins", "eine": "eins",
    ]

    private static func words(_ text: String) -> [String] {
        text.lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .map { numberWords[$0] ?? $0 }
    }

    private static func trigrams(_ s: String) -> Set<String> {
        let chars = Array(s)
        guard chars.count >= 3 else { return [] }
        return Set((0...(chars.count - 3)).map { String(chars[$0..<$0 + 3]) })
    }
}
