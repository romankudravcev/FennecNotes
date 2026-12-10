import AVFoundation
import CoreAudio
import Foundation

/// Nimmt nur den Ton bestimmter Prozesse (Teams/Slack) über einen Core Audio Process Tap auf.
/// Ablauf: Tap erstellen → privates Aggregate-Device mit dem Tap → IOProc schreibt in eine Datei.
final class ProcessTapRecorder {
    var onLevel: ((Float) -> Void)?
    var onBuffer: ((AVAudioPCMBuffer) -> Void)?

    private var tapID = AudioObjectID.unknown
    private var aggregateID = AudioObjectID.unknown
    private var ioProcID: AudioDeviceIOProcID?
    private var file: AVAudioFile?
    /// Format the file is written in. Fixed for the whole recording.
    private var fileFormat: AVAudioFormat?
    /// Channel layout of the tap (rate comes from the aggregate device, see `deviceRate`).
    private var tapASBD = AudioStreamBasicDescription()
    /// The rate the aggregate device actually delivers samples at. It follows the output device and can
    /// change mid-recording (Bluetooth headset switching to call mode, voice processing on the mic, …).
    private var deviceRate: Double = 0
    private let rateLock = NSLock()
    private var inputFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var rateListener: AudioObjectPropertyListenerBlock?
    private let queue = DispatchQueue(label: "fennec.processtap", qos: .userInitiated)

    var isRunning: Bool { aggregateID.isValid }
    /// Host time of the first recorded sample, to line the meeting audio up with the mic.
    private(set) var firstHostTime: UInt64?

    func start(processObjectIDs: [AudioObjectID], fileURL: URL) throws {
        guard !isRunning else { return }

        let description = CATapDescription(stereoMixdownOfProcesses: processObjectIDs)
        description.uuid = UUID()
        description.name = "FennecNotes Tap"
        description.isPrivate = true
        description.muteBehavior = .unmuted

        var newTap = AudioObjectID.unknown
        try check(AudioHardwareCreateProcessTap(description, &newTap), "Process-Tap erstellen")
        tapID = newTap

        do {
            let outputID = try AudioObjectID.defaultOutputDevice()
            guard let outputUID = outputID.readString(kAudioDevicePropertyDeviceUID) else {
                throw CoreAudioError.message("UID des Ausgabegeräts nicht lesbar")
            }

            let aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey: "FennecNotes Aggregate",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: outputUID,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                ]],
            ]

            var newAggregate = AudioObjectID.unknown
            try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &newAggregate),
                      "Aggregate-Device erstellen")
            aggregateID = newAggregate

            tapASBD = try tapID.read(kAudioTapPropertyFormat, default: AudioStreamBasicDescription())
            // The tap's own format can claim 48 kHz while the aggregate runs at the output device's rate
            // (e.g. 24 kHz on AirPods during a call). Label the file with the rate samples really arrive at,
            // otherwise the others sound fast and high-pitched.
            let rate = currentDeviceRate() ?? tapASBD.mSampleRate
            setDeviceRate(rate)
            guard let format = makeInputFormat(rate: rate) else {
                throw CoreAudioError.message("Tap-Format nicht unterstützt")
            }
            fileFormat = format
            file = try AVAudioFile(forWriting: fileURL,
                                   settings: format.settings,
                                   commonFormat: .pcmFormatFloat32,
                                   interleaved: format.isInterleaved)
            listenForRateChanges()

            firstHostTime = nil
            try check(AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, queue) { [weak self] _, inputData, inputTime, _, _ in
                guard let self, let file = self.file, let fileFormat = self.fileFormat,
                      let inFormat = self.formatForCurrentRate(),
                      let raw = AVAudioPCMBuffer(pcmFormat: inFormat, bufferListNoCopy: inputData, deallocator: nil),
                      let buffer = self.toFileFormat(raw, fileFormat: fileFormat)
                else { return }
                if self.firstHostTime == nil, inputTime.pointee.mFlags.contains(.hostTimeValid) {
                    self.firstHostTime = inputTime.pointee.mHostTime
                }
                try? file.write(from: buffer)
                self.onLevel?(buffer.rmsLevel)
                self.onBuffer?(buffer)
            }, "IOProc erstellen")

            try check(AudioDeviceStart(aggregateID, ioProcID), "Tap-Aufnahme starten")
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if aggregateID.isValid {
            if let rateListener {
                var addr = Self.rateAddress
                AudioObjectRemovePropertyListenerBlock(aggregateID, &addr, queue, rateListener)
            }
            AudioDeviceStop(aggregateID, ioProcID)
            if let ioProcID { AudioDeviceDestroyIOProcID(aggregateID, ioProcID) }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID.isValid {
            AudioHardwareDestroyProcessTap(tapID)
        }
        ioProcID = nil
        aggregateID = .unknown
        tapID = .unknown
        rateListener = nil
        queue.sync {
            file = nil
            fileFormat = nil
            inputFormat = nil
            converter = nil
        }
    }

    // MARK: - Sample rate

    private static var rateAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private func currentDeviceRate() -> Double? {
        guard let rate = try? aggregateID.read(kAudioDevicePropertyNominalSampleRate, default: Float64(0)),
              rate > 0 else { return nil }
        return rate
    }

    private func setDeviceRate(_ rate: Double) {
        rateLock.lock(); deviceRate = rate; rateLock.unlock()
    }

    private func listenForRateChanges() {
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, let rate = self.currentDeviceRate() else { return }
            self.setDeviceRate(rate)
        }
        var addr = Self.rateAddress
        if AudioObjectAddPropertyListenerBlock(aggregateID, &addr, queue, listener) == noErr {
            rateListener = listener
        }
    }

    private func makeInputFormat(rate: Double) -> AVAudioFormat? {
        var asbd = tapASBD
        asbd.mSampleRate = rate
        return AVAudioFormat(streamDescription: &asbd)
    }

    /// Format of the incoming buffers at the device's current rate; rebuilt only when the rate changes.
    private func formatForCurrentRate() -> AVAudioFormat? {
        rateLock.lock(); let rate = deviceRate; rateLock.unlock()
        if let inputFormat, inputFormat.sampleRate == rate { return inputFormat }
        inputFormat = makeInputFormat(rate: rate)
        converter = nil
        return inputFormat
    }

    /// Passes the buffer through when it already matches the file, otherwise resamples it,
    /// so the file keeps one consistent rate even if the device switches mid-meeting.
    private func toFileFormat(_ buffer: AVAudioPCMBuffer, fileFormat: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format.sampleRate == fileFormat.sampleRate { return buffer }
        if converter == nil { converter = AVAudioConverter(from: buffer.format, to: fileFormat) }
        guard let converter else { return nil }
        let ratio = fileFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: fileFormat, frameCapacity: capacity) else { return nil }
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
