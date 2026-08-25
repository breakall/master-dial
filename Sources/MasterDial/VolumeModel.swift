import Foundation
import RealtimeState

final class VolumeModel {
    static let defaultVolume: Float = 0.35
    static let step: Float = 1.0 / 16.0

    private let defaults: UserDefaults
    private(set) var volume: Float
    private(set) var isMuted: Bool

    var onChange: ((Float, Bool) -> Void)?

    init(defaults: UserDefaults = .standard, migratingFrom legacyDefaults: UserDefaults? = nil) {
        self.defaults = defaults
        if defaults.object(forKey: "volume") == nil,
           let legacyDefaults,
           legacyDefaults.object(forKey: "volume") != nil {
            defaults.set(legacyDefaults.float(forKey: "volume"), forKey: "volume")
            defaults.set(legacyDefaults.bool(forKey: "muted"), forKey: "muted")
        }
        if defaults.object(forKey: "volume") == nil {
            volume = Self.defaultVolume
        } else {
            volume = Self.clamp(defaults.float(forKey: "volume"))
        }
        isMuted = defaults.bool(forKey: "muted")
    }

    func setVolume(_ value: Float) {
        volume = Self.clamp(value)
        if volume > 0 { isMuted = false }
        publish()
    }

    func adjust(by delta: Float) {
        setVolume(volume + delta)
    }

    func toggleMute() {
        isMuted.toggle()
        publish()
    }

    var gain: Float {
        volume * volume
    }

    static func clamp(_ value: Float) -> Float {
        min(1, max(0, value.isFinite ? value : 0))
    }

    private func publish() {
        defaults.set(volume, forKey: "volume")
        defaults.set(isMuted, forKey: "muted")
        onChange?(gain, isMuted)
    }
}
