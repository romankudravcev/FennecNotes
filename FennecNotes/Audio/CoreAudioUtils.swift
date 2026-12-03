import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

enum CoreAudioError: LocalizedError {
    case status(OSStatus, String)
    case message(String)

    var errorDescription: String? {
        switch self {
        case let .status(status, what): return "\(what) fehlgeschlagen (OSStatus \(status))"
        case let .message(text): return text
        }
    }
}

@inline(__always)
func check(_ status: OSStatus, _ what: String) throws {
    guard status == noErr else { throw CoreAudioError.status(status, what) }
}

extension AudioObjectID {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let unknown = AudioObjectID(kAudioObjectUnknown)

    var isValid: Bool { self != .unknown }

    private func address(_ selector: AudioObjectPropertySelector,
                         _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// Liest eine Property fester Größe (UInt32, pid_t, AudioStreamBasicDescription, …).
    func read<T>(_ selector: AudioObjectPropertySelector, default value: T) throws -> T {
        var addr = address(selector)
        var size = UInt32(MemoryLayout<T>.size)
        var result = value
        try check(AudioObjectGetPropertyData(self, &addr, 0, nil, &size, &result), "Property \(selector) lesen")
        return result
    }

    func readObjectIDs(_ selector: AudioObjectPropertySelector) throws -> [AudioObjectID] {
        var addr = address(selector)
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(self, &addr, 0, nil, &size), "Größe von \(selector) lesen")
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        guard count > 0 else { return [] }
        var ids = [AudioObjectID](repeating: .unknown, count: count)
        try check(AudioObjectGetPropertyData(self, &addr, 0, nil, &size, &ids), "Liste \(selector) lesen")
        return ids
    }

    func readString(_ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        let status = AudioObjectGetPropertyData(self, &addr, 0, nil, &size, &value)
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    static func defaultOutputDevice() throws -> AudioDeviceID {
        try AudioObjectID.system.read(kAudioHardwarePropertyDefaultSystemOutputDevice, default: AudioDeviceID.unknown)
    }
}

extension AVAudioPCMBuffer {
    /// RMS-Pegel des ersten Kanals (0…1), für die Pegelanzeige.
    var rmsLevel: Float {
        guard let data = floatChannelData, frameLength > 0 else { return 0 }
        let samples = data[0]
        var sum: Float = 0
        for i in 0..<Int(frameLength) { sum += samples[i] * samples[i] }
        return (sum / Float(frameLength)).squareRoot()
    }
}
