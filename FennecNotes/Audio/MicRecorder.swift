import AVFoundation
import Foundation

/// Nimmt das Standard-Mikrofon auf. Voice Processing = Echo-Unterdrückung (wichtig ohne Kopfhörer).
final class MicRecorder {
    var onLevel: ((Float) -> Void)?
    var onBuffer: ((AVAudioPCMBuffer) -> Void)?

    private var engine = AVAudioEngine()
    private var file: AVAudioFile?
    private(set) var isRunning = false
    /// Host time of the first recorded sample, to line the mic up with the meeting audio.
    private(set) var firstHostTime: UInt64?

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start(fileURL: URL, voiceProcessing: Bool) throws {
        guard !isRunning else { return }
        engine = AVAudioEngine()
        let input = engine.inputNode
        if voiceProcessing {
            try input.setVoiceProcessingEnabled(true)
        }

        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw CoreAudioError.message(String(localized: "Kein Mikrofon gefunden")) }

        let file = try AVAudioFile(forWriting: fileURL,
                                   settings: format.settings,
                                   commonFormat: .pcmFormatFloat32,
                                   interleaved: format.isInterleaved)
        self.file = file

        firstHostTime = nil
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, when in
            if self?.firstHostTime == nil, when.isHostTimeValid { self?.firstHostTime = when.hostTime }
            try? self?.file?.write(from: buffer)
            self?.onLevel?(buffer.rmsLevel)
            self?.onBuffer?(buffer)
        }
        engine.prepare()
        try engine.start()
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        file = nil
        isRunning = false
    }
}
