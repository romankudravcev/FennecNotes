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
    private var format: AVAudioFormat?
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

            var asbd = try tapID.read(kAudioTapPropertyFormat, default: AudioStreamBasicDescription())
            guard let format = AVAudioFormat(streamDescription: &asbd) else {
                throw CoreAudioError.message("Tap-Format nicht unterstützt")
            }
            self.format = format
            file = try AVAudioFile(forWriting: fileURL,
                                   settings: format.settings,
                                   commonFormat: .pcmFormatFloat32,
                                   interleaved: format.isInterleaved)

            firstHostTime = nil
            try check(AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, queue) { [weak self] _, inputData, inputTime, _, _ in
                guard let self, let file = self.file, let format = self.format,
                      let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: inputData, deallocator: nil)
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
        queue.sync { file = nil }
        format = nil
    }
}
