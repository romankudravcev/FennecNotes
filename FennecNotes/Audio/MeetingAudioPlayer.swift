import AVFoundation
import Foundation

/// Plays a meeting's tracks (mic + meeting sound) in sync and can jump to a transcript segment.
@MainActor
final class MeetingAudioPlayer: ObservableObject {
    @Published private(set) var isPlaying = false
    /// Last known position. Not published: it changes ten times a second and would redraw the
    /// whole note each time. Views that show it read `playhead` in a TimelineView instead.
    private(set) var currentTime: Double = 0 {
        didSet { if !isPlaying { positionChanged &+= 1 } }
    }
    /// Bumped when the position jumps while paused (seek, load), so the progress bar redraws.
    @Published private(set) var positionChanged = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var hasAudio = false
    /// The segment being played, so the transcript can highlight it.
    @Published var activeSegment: UUID?

    /// Transcript timing, so normal playback can follow along. Sorted by start.
    private var timeline: [(id: UUID, start: Double, end: Double)] = []

    private var players: [AVAudioPlayer] = []
    private var timer: Timer?
    private var stopAt: Double?

    func load(_ files: [URL]) {
        stop()
        players = files.compactMap { try? AVAudioPlayer(contentsOf: $0) }
        players.forEach { $0.prepareToPlay() }
        duration = players.map(\.duration).max() ?? 0
        hasAudio = !players.isEmpty
        currentTime = 0
        activeSegment = nil
    }

    /// Hands the player the transcript so it can highlight what is being said.
    /// The exact position right now, read straight from the audio player.
    var playhead: Double { players.first?.currentTime ?? currentTime }

    func setTimeline(_ segments: [TranscriptSegment]) {
        timeline = segments.map { (id: $0.id, start: $0.start, end: $0.end) }.sorted { $0.start < $1.start }
    }

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        guard let first = players.first else { return }
        let start = first.deviceCurrentTime + 0.05
        players.forEach { $0.play(atTime: start) }
        isPlaying = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func pause() {
        players.forEach { $0.pause() }
        isPlaying = false
        timer?.invalidate()
    }

    func stop() {
        pause()
        players.forEach { $0.currentTime = 0 }
        stopAt = nil
    }

    func seek(to time: Double) {
        let t = max(0, min(time, duration))
        let wasPlaying = isPlaying
        pause()
        players.forEach { $0.currentTime = t }
        currentTime = t
        stopAt = nil
        followTimeline()
        if wasPlaying { play() }
    }

    /// Plays one transcript segment; pressing it again pauses.
    func play(_ segment: TranscriptSegment) {
        if activeSegment == segment.id, isPlaying { pause(); return }
        activeSegment = segment.id
        stopAt = segment.end + 0.3
        pause()
        players.forEach { $0.currentTime = max(0, segment.start - 0.2) }
        currentTime = segment.start
        play()
    }

    private func tick() {
        currentTime = players.first?.currentTime ?? 0
        if let stopAt {
            if currentTime >= stopAt {
                self.stopAt = nil
                pause()
            }
        } else {
            followTimeline()
        }
        if players.allSatisfy({ !$0.isPlaying }) && isPlaying {
            isPlaying = false
            timer?.invalidate()
        }
    }

    /// Marks the segment at the playhead. In a pause between segments the last one stays
    /// marked until the next starts, so the highlight doesn't flicker.
    private func followTimeline() {
        guard !timeline.isEmpty else { return }
        // Latest segment that has started; prefer one still running (tracks can overlap).
        let started = timeline.filter { $0.start <= currentTime + 0.05 }
        let current = started.last(where: { $0.end >= currentTime }) ?? started.last
        if current?.id != activeSegment { activeSegment = current?.id }
    }
}
