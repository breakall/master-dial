import AudioToolbox
import CoreAudio
import Foundation

enum AudioBoxError: LocalizedError {
    case unsupportedOS
    case audioBoxNotFound
    case property(String, OSStatus)
    case invalidProperty(String)
    case unsupportedFormat(String)
    case operation(String, OSStatus)

    var errorDescription: String? {
        switch self {
        case .unsupportedOS: return "System audio taps require macOS 14.2 or later."
        case .audioBoxNotFound: return "AudioBox USB 96 was not found."
        case .property(let name, let status): return "Could not read \(name) (OSStatus \(status))."
        case .invalidProperty(let name): return "Core Audio returned an invalid \(name)."
        case .unsupportedFormat(let detail): return "Unsupported tap format: \(detail)."
        case .operation(let name, let status): return "\(name) failed (OSStatus \(status))."
        }
    }
}

struct TapFormat {
    let sampleRate: Double
    let channels: Int
    let isInterleaved: Bool
    let bytesPerFrame: Int

    init(_ format: AudioStreamBasicDescription) throws {
        let flags = format.mFormatFlags
        guard format.mFormatID == kAudioFormatLinearPCM,
              flags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32,
              flags & kAudioFormatFlagIsPacked != 0,
              format.mChannelsPerFrame > 0 else {
            throw AudioBoxError.unsupportedFormat("expected packed Float32 linear PCM")
        }
        sampleRate = format.mSampleRate
        channels = Int(format.mChannelsPerFrame)
        isInterleaved = flags & kAudioFormatFlagIsNonInterleaved == 0
        bytesPerFrame = Int(format.mBytesPerFrame)
    }
}

enum CoreAudioHelpers {
    static let unknown = AudioObjectID(kAudioObjectUnknown)

    static func check(_ status: OSStatus, _ operation: String) throws {
        guard status == noErr else { throw AudioBoxError.operation(operation, status) }
    }

    static func audioBox() throws -> (id: AudioObjectID, uid: String, name: String) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size), "enumerate audio devices")
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: unknown, count: count)
        try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids), "read audio devices")

        for id in ids {
            guard let name = try? stringProperty(id, kAudioObjectPropertyName),
                  name.localizedCaseInsensitiveContains("AudioBox USB 96") else { continue }
            let uid = try stringProperty(id, kAudioDevicePropertyDeviceUID)
            return (id, uid, name)
        }
        throw AudioBoxError.audioBoxNotFound
    }

    static func stringProperty(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        guard status == noErr else { throw AudioBoxError.property("string property", status) }
        guard let value else { throw AudioBoxError.invalidProperty("string property") }
        return value as String
    }

    static func currentProcessObject() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid = ProcessInfo.processInfo.processIdentifier
        var object = unknown
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address,
            UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object
        )
        return status == noErr && object != unknown ? [object] : []
    }

    static func tapUID(_ tap: AudioObjectID) throws -> String {
        try stringProperty(tap, kAudioTapPropertyUID)
    }

    static func tapFormat(_ tap: AudioObjectID) throws -> TapFormat {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var description = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &description), "read process-tap format")
        guard size == UInt32(MemoryLayout<AudioStreamBasicDescription>.size) else {
            throw AudioBoxError.invalidProperty("tap format")
        }
        return try TapFormat(description)
    }
}
