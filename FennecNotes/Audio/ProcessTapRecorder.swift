import AVFoundation
import CoreAudio
import Foundation

/// Nimmt nur den Ton bestimmter Prozesse (Teams/Slack) über einen Core Audio Process Tap auf.
/// Ablauf: Tap erstellen → privates Aggregate-Device mit dem Tap → IOProc schreibt in eine Datei.
///
/// The aggregate device runs on the clock of the output device, and that can change during a call:
/// its sample rate drops when a Bluetooth headset switches to call mode, and the device itself goes
/// away when headphones are unplugged or the user picks another output. So:
/// - buffers are labelled with the aggregate's *current* rate and resampled to the file's rate,
/// - the aggregate is rebuilt on the new output device when the default output changes,
/// - a pause while that happens is filled with silence, so the track stays in step with the mic.
final class ProcessTapRecorder {
    var onLevel: ((Float) -> Void)?
    var onBuffer: ((AVAudioPCMBuffer) -> Void)?

    private var tapID = AudioObjectID.unknown
    private var tapUUID = UUID()
    private var aggregateID = AudioObjectID.unknown
    private var aggregateOutputUID: String?
    private var ioProcID: AudioDeviceIOProcID?
    /// Channel layout of the tap (the rate comes from the aggregate device, see `deviceRate`).
    private var tapASBD = AudioStreamBasicDescription()

    // Used on `ioQueue` only (the IOProc runs there).
    private var file: AVAudioFile?
    private var fileFormat: AVAudioFormat?
    private var inputFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var framesWritten: Int64 = 0
    /// Set after the device was rebuilt or changed rate: the next buffer is checked for a gap.
    /// Only then, because comparing every buffer would also catch normal clock drift.
    private var checkGap = false

    /// The rate the aggregate device delivers samples at right now.
    private var deviceRate: Double = 0
    private let rateLock = NSLock()

    private var rateListener: AudioObjectPropertyListenerBlock?
    private var outputListener: AudioObjectPropertyListenerBlock?
    /// IOProc callbacks.
    private let ioQueue = DispatchQueue(label: "fennec.processtap", qos: .userInitiated)
    /// Building and tearing down the aggregate device. Kept off `ioQueue`: stopping a device
    /// waits for its IOProc, which would deadlock if both ran on the same serial queue.
    private let controlQueue = DispatchQueue(label: "fennec.processtap.control")

    private(set) var isRunning = false
    /// Host time of the first recorded sample, to line the meeting audio up with the mic.
    private(set) var firstHostTime: UInt64?

    /// Gaps shorter than this are clock jitter, not a device switch.
    private static let minGap = 0.25

    func start(processObjectIDs: [AudioObjectID], fileURL: URL) throws {
        guard !isRunning else { return }

        let description = CATapDescription(stereoMixdownOfProcesses: processObjectIDs)
        description.uuid = UUID()
        description.name = "FennecNotes Tap"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        tapUUID = description.uuid

        var newTap = AudioObjectID.unknown
        try check(AudioHardwareCreateProcessTap(description, &newTap), "Process-Tap erstellen")
        tapID = newTap

        do {
            tapASBD = try tapID.read(kAudioTapPropertyFormat, default: AudioStreamBasicDescription())
            try controlQueue.sync { try buildAggregate() }

            // Label the file with the rate samples really arrive at. The tap's own format can say
            // 48 kHz while the aggregate runs at 24 kHz (AirPods in a call): the others would sound
            // fast and high-pitched.
            guard let format = makeInputFormat(rate: currentRate()) else {
                throw CoreAudioError.message("Tap-Format nicht unterstützt")
            }
            let file = try AVAudioFile(forWriting: fileURL,
                                       settings: format.settings,
                                       commonFormat: .pcmFormatFloat32,
                                       interleaved: format.isInterleaved)
            ioQueue.sync {
                self.file = file
                fileFormat = format
                inputFormat = nil
                converter = nil
                framesWritten = 0
                checkGap = false
                firstHostTime = nil
            }
            isRunning = true
            try controlQueue.sync { try startIO() }
            listenForOutputChanges()
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        removeOutputListener()
        controlQueue.sync {
            teardownAggregate()
            if tapID.isValid { AudioHardwareDestroyProcessTap(tapID) }
            tapID = .unknown
        }
        ioQueue.sync {
            file = nil
            fileFormat = nil
            inputFormat = nil
            converter = nil
        }
        isRunning = false
    }

    // MARK: - Aggregate device (on `controlQueue`)

    private func buildAggregate() throws {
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
                kAudioSubTapUIDKey: tapUUID.uuidString,
            ]],
        ]
        var newAggregate = AudioObjectID.unknown
        try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &newAggregate),
                  "Aggregate-Device erstellen")
        aggregateID = newAggregate
        aggregateOutputUID = outputUID
        setDeviceRate(readAggregateRate() ?? tapASBD.mSampleRate)
        listenForRateChanges()
    }

    private func startIO() throws {
        try check(AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, ioQueue) { [weak self] _, inputData, inputTime, _, _ in
            self?.handle(inputData, time: inputTime.pointee)
        }, "IOProc erstellen")
        try check(AudioDeviceStart(aggregateID, ioProcID), "Tap-Aufnahme starten")
    }

    private func teardownAggregate() {
        guard aggregateID.isValid else { return }
        if let rateListener {
            var addr = Self.address(kAudioDevicePropertyNominalSampleRate)
            AudioObjectRemovePropertyListenerBlock(aggregateID, &addr, ioQueue, rateListener)
        }
        rateListener = nil
        if let ioProcID {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
        }
        AudioHardwareDestroyAggregateDevice(aggregateID)
        ioProcID = nil
        aggregateID = .unknown
        aggregateOutputUID = nil
    }

    /// The default output changed: move the aggregate to the new device, keep tap and file.
    private func outputChanged() {
        guard isRunning, tapID.isValid,
              let newID = try? AudioObjectID.defaultOutputDevice(),
              let newUID = newID.readString(kAudioDevicePropertyDeviceUID),
              newUID != aggregateOutputUID else { return }
        AudioTestLog.note("Ausgabe gewechselt zu \(newID.readString(kAudioObjectPropertyName) ?? newUID)")
        teardownAggregate()
        ioQueue.sync { checkGap = true }
        do {
            try buildAggregate()
            try startIO()
        } catch {
            teardownAggregate()   // nothing more to record; the file keeps what it has
        }
    }

    // MARK: - IO (on `ioQueue`)

    private func handle(_ inputData: UnsafePointer<AudioBufferList>, time: AudioTimeStamp) {
        guard let file, let fileFormat, let inFormat = formatForCurrentRate(),
              let raw = AVAudioPCMBuffer(pcmFormat: inFormat, bufferListNoCopy: inputData, deallocator: nil),
              let buffer = toFileFormat(raw, fileFormat: fileFormat)
        else { return }

        if time.mFlags.contains(.hostTimeValid) {
            if let first = firstHostTime, checkGap {
                checkGap = false
                let expected = AVAudioTime.seconds(forHostTime: first) + Double(framesWritten) / fileFormat.sampleRate
                let gap = AVAudioTime.seconds(forHostTime: time.mHostTime) - expected
                if gap > Self.minGap {
                    AudioTestLog.note("Meeting-Ton: Lücke von \(String(format: "%.2f", gap)) s mit Stille gefüllt")
                    writeSilence(seconds: gap, to: file, format: fileFormat)
                }
            } else if firstHostTime == nil {
                firstHostTime = time.mHostTime
            }
        }
        if (try? file.write(from: buffer)) != nil { framesWritten += Int64(buffer.frameLength) }
        onLevel?(buffer.rmsLevel)
        onBuffer?(buffer)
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

    // MARK: - Sample rate

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private func readAggregateRate() -> Double? {
        guard let rate = try? aggregateID.read(kAudioDevicePropertyNominalSampleRate, default: Float64(0)),
              rate > 0 else { return nil }
        return rate
    }

    private func currentRate() -> Double {
        rateLock.lock(); defer { rateLock.unlock() }
        return deviceRate
    }

    private func setDeviceRate(_ rate: Double) {
        rateLock.lock(); deviceRate = rate; rateLock.unlock()
    }

    private func listenForRateChanges() {
        let device = aggregateID
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, let rate = try? device.read(kAudioDevicePropertyNominalSampleRate, default: Float64(0)),
                  rate > 0 else { return }
            self.setDeviceRate(rate)
            AudioTestLog.note("Meeting-Ton: Abtastrate jetzt \(rate) Hz")
            self.checkGap = true   // runs on ioQueue, like the IOProc
        }
        var addr = Self.address(kAudioDevicePropertyNominalSampleRate)
        if AudioObjectAddPropertyListenerBlock(aggregateID, &addr, ioQueue, listener) == noErr {
            rateListener = listener
        }
    }

    private func listenForOutputChanges() {
        // Registered on `controlQueue`, so it already runs there.
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.outputChanged() }
        for selector in [kAudioHardwarePropertyDefaultSystemOutputDevice, kAudioHardwarePropertyDefaultOutputDevice] {
            var addr = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(.system, &addr, controlQueue, listener)
        }
        outputListener = listener
    }

    private func removeOutputListener() {
        guard let outputListener else { return }
        for selector in [kAudioHardwarePropertyDefaultSystemOutputDevice, kAudioHardwarePropertyDefaultOutputDevice] {
            var addr = Self.address(selector)
            AudioObjectRemovePropertyListenerBlock(.system, &addr, controlQueue, outputListener)
        }
        self.outputListener = nil
    }

    private func makeInputFormat(rate: Double) -> AVAudioFormat? {
        var asbd = tapASBD
        asbd.mSampleRate = rate
        return AVAudioFormat(streamDescription: &asbd)
    }

    /// Format of the incoming buffers at the device's current rate; rebuilt only when the rate changes.
    private func formatForCurrentRate() -> AVAudioFormat? {
        let rate = currentRate()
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
