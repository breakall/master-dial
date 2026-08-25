import Foundation
import Testing
import Carbon
@testable import MasterDial

@Suite("Volume model")
struct VolumeModelTests {
    @Test("Programmable F-keys map to master-volume commands")
    func programmableKeyMapping() {
        #expect(ProgrammableHotKeyController.command(forKeyCode: UInt16(kVK_F13)) == .volumeDown)
        #expect(ProgrammableHotKeyController.command(forKeyCode: UInt16(kVK_F14)) == .volumeUp)
        #expect(ProgrammableHotKeyController.command(forKeyCode: UInt16(kVK_F15)) == .mute)
        #expect(ProgrammableHotKeyController.command(forKeyCode: UInt16(kVK_F12)) == nil)
    }

    @Test("First launch uses conservative defaults")
    func firstLaunchDefaults() {
        withModel { model in
            #expect(abs(model.volume - 0.35) < 0.0001)
            #expect(!model.isMuted)
        }
    }

    @Test("Rename migrates saved volume and mute state")
    func renameMigration() {
        let currentSuite = "MasterDialTests.current.\(UUID())"
        let legacySuite = "MasterDialTests.legacy.\(UUID())"
        let current = UserDefaults(suiteName: currentSuite)!
        let legacy = UserDefaults(suiteName: legacySuite)!
        defer {
            current.removePersistentDomain(forName: currentSuite)
            legacy.removePersistentDomain(forName: legacySuite)
        }
        legacy.set(Float(0.72), forKey: "volume")
        legacy.set(true, forKey: "muted")

        let model = VolumeModel(defaults: current, migratingFrom: legacy)

        #expect(abs(model.volume - 0.72) < 0.0001)
        #expect(model.isMuted)
    }

    @Test("Volume is clamped and uses squared gain")
    func clampingAndGainCurve() {
        withModel { model in
            model.setVolume(2)
            #expect(model.volume == 1)
            #expect(model.gain == 1)

            model.setVolume(0.5)
            #expect(abs(model.gain - 0.25) < 0.0001)

            model.setVolume(-1)
            #expect(model.volume == 0)
        }
    }

    @Test("Mute preserves selected volume")
    func mutePreservesVolume() {
        withModel { model in
            model.setVolume(0.42)
            model.toggleMute()

            #expect(model.isMuted)
            #expect(abs(model.volume - 0.42) < 0.0001)
        }
    }

    @Test("Setting an audible volume clears mute")
    func settingVolumeClearsMute() {
        withModel { model in
            model.toggleMute()
            model.setVolume(0.6)

            #expect(!model.isMuted)
            #expect(abs(model.volume - 0.6) < 0.0001)
        }
    }

    @Test("Volume and mute persist across instances")
    func persistence() {
        let suite = "MasterDialTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = VolumeModel(defaults: defaults)
        first.setVolume(0.73)
        first.toggleMute()

        let restored = VolumeModel(defaults: defaults)
        #expect(abs(restored.volume - 0.73) < 0.0001)
        #expect(restored.isMuted)
    }

    @Test("Relative adjustment clamps at both ends")
    func adjustmentBounds() {
        withModel { model in
            model.adjust(by: 10)
            #expect(model.volume == 1)

            model.adjust(by: -10)
            #expect(model.volume == 0)
        }
    }

    private func withModel(_ body: (VolumeModel) -> Void) {
        let suite = "MasterDialTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        body(VolumeModel(defaults: defaults))
    }
}
