import FluidAudioKit
import Foundation

/// Downloads the speech models before the first recording, from the welcome tour, and shows
/// how far it got. Recordings that start meanwhile wait for it (see `ModelDownloadConsent.require`).
@MainActor
final class ModelSetup: ObservableObject {
    enum State: Equatable {
        /// Not on this Mac yet (or not complete).
        case missing
        /// `fraction` 0…1; `step` says what is happening right now.
        case downloading(fraction: Double, step: String)
        case ready
        case failed(String)
    }

    @Published private(set) var state: State

    init() {
        state = Self.onDisk ? .ready : .missing
    }

    var isDownloading: Bool {
        if case .downloading = state { return true }
        return false
    }

    /// Looks at the disk again: a recording may have downloaded the models since.
    func refresh() {
        guard !isDownloading else { return }
        if Self.onDisk { state = .ready } else if state == .ready { state = .missing }
    }

    /// The speech recognition models, by far the largest part, are complete on this Mac.
    static var onDisk: Bool {
        AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: .v3), version: .v3)
    }

    /// The user pressed „Herunterladen“ after reading the notice: store the consent and download.
    func consentAndDownload() {
        ModelDownloadConsent.grant()
        guard !isDownloading else { return }
        state = .downloading(fraction: 0, step: ModelPrefetch.connecting)
        Task {
            do {
                try await ModelPrefetch.shared.run { [weak self] fraction, step in
                    Task { @MainActor in self?.advance(to: fraction, step: step) }
                }
                state = .ready
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    /// Progress only moves forward: each model file reports from 0 again while it's compiled.
    private func advance(to fraction: Double, step: String) {
        guard case let .downloading(current, _) = state else { return }
        state = .downloading(fraction: max(current, fraction), step: step)
    }
}

/// The download itself. Recordings wait for it with `settle()`, so two downloads never write the
/// same files.
actor ModelPrefetch {
    static let shared = ModelPrefetch()
    static let connecting = String(localized: "Verbinde mit Hugging Face …")

    private var running: Task<Void, Error>?

    /// Downloads speech recognition (most of the size) and speaker recognition, and prepares both
    /// for the Neural Engine. `progress` gets 0…1 and a short step text, on any queue.
    func run(progress: @escaping @Sendable (Double, String) -> Void) async throws {
        if let running { return try await running.value }
        let task = Task {
            try await AsrModels.download(
                progressHandler: Self.report(to: progress, from: 0, to: 0.85, what: String(localized: "Spracherkennung")))
            // Loads once to download and compile; the recording loads them again from disk.
            _ = try await OfflineDiarizerModels.load(
                progressHandler: Self.report(to: progress, from: 0.85, to: 1, what: String(localized: "Sprechererkennung")))
        }
        running = task
        defer { running = nil }
        try await task.value
    }

    /// Waits for a download that's under way, if any; its outcome doesn't matter to the caller.
    func settle() async {
        _ = try? await running?.value
    }

    private static func report(to progress: @escaping @Sendable (Double, String) -> Void,
                               from start: Double, to end: Double, what: String) -> ProgressHandler {
        { update in
            let step: String
            if case .listing = update.phase {
                step = connecting
            } else if case .compiling = update.phase {
                step = String(localized: "Bereite die \(what) für deinen Mac vor …")
            } else {
                step = String(localized: "Lade die \(what) …")
            }
            let fraction = min(max(update.fractionCompleted, 0), 1)
            progress(start + (end - start) * fraction, step)
        }
    }
}
