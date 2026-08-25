import AppKit
import os
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let logger = Logger(subsystem: "app.master-dial.prototype", category: "lifecycle")
    private let volume = VolumeModel(
        migratingFrom: UserDefaults(suiteName: "app.audiobox-volume.prototype")
    )
    private lazy var audio = GlobalTapController(initialGain: volume.gain, muted: volume.isMuted)
    private let mediaKeys = MediaKeyController()
    private let programmableHotKeys = ProgrammableHotKeyController()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let statusText = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
    private let volumeText = NSMenuItem(title: "Volume", action: nil, keyEquivalent: "")
    private let mediaKeyStatus = NSMenuItem(title: "Media keys: Checking…", action: nil, keyEquivalent: "")
    private let hotKeyStatus = NSMenuItem(title: "Programmable keys: Checking…", action: nil, keyEquivalent: "")
    private let muteItem = NSMenuItem(title: "Mute", action: #selector(toggleMute), keyEquivalent: "m")
    private let bypassItem = NSMenuItem(title: "Bypass", action: #selector(toggleBypass), keyEquivalent: "b")
    private let launchAtLoginItem = NSMenuItem(
        title: "Launch at Login",
        action: #selector(toggleLaunchAtLogin),
        keyEquivalent: ""
    )
    private let slider = NSSlider(value: 0.35, minValue: 0, maxValue: 1, target: nil, action: nil)
    private var menuIsOpen = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureMenu()
        ensureLaunchAtLogin()

        volume.onChange = { [weak self] gain, muted in
            guard let self else { return }
            self.audio.setControls(gain: gain, muted: muted)
            self.refreshUI()
        }
        mediaKeys.onCommand = { [weak self] command in
            self?.handle(command)
        }
        mediaKeys.shouldHandlePhysicalProgrammableKey = { [weak self] in
            self?.menuIsOpen == true
        }
        programmableHotKeys.onCommand = { [weak self] command in
            self?.handle(command)
        }
        let hotKeysActive = programmableHotKeys.start()
        hotKeyStatus.title = hotKeysActive
            ? "Programmable keys: F13 ↓  F14 ↑  F15 mute"
            : "Programmable keys: Registration failed"
        logger.notice("Programmable hotkeys \(hotKeysActive ? "active" : "failed", privacy: .public)")
        updateMediaKeyStatus(mediaKeys.start(promptForPermission: true))
        startAudio()
    }

    private func handle(_ command: MediaKeyController.Command) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch command {
            case .volumeUp: self.volume.adjust(by: VolumeModel.step)
            case .volumeDown: self.volume.adjust(by: -VolumeModel.step)
            case .mute: self.volume.toggleMute()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        mediaKeys.stop()
        programmableHotKeys.stop()
        audio.stop()
    }

    private func configureMenu() {
        statusItem.button?.image = NSImage(systemSymbolName: "speaker.wave.2", accessibilityDescription: "Master Dial")
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(statusText)
        menu.addItem(.separator())
        menu.addItem(volumeText)

        slider.floatValue = volume.volume
        slider.target = self
        slider.action = #selector(sliderChanged)
        slider.frame = NSRect(x: 12, y: 4, width: 316, height: 24)
        let sliderItem = NSMenuItem()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 32))
        view.addSubview(slider)
        sliderItem.view = view
        menu.addItem(sliderItem)

        muteItem.target = self
        bypassItem.target = self
        menu.addItem(muteItem)
        menu.addItem(bypassItem)
        menu.addItem(.separator())
        menu.addItem(mediaKeyStatus)
        menu.addItem(hotKeyStatus)
        let retryMediaKeys = NSMenuItem(
            title: "Retry Media Keys",
            action: #selector(retryMediaKeys),
            keyEquivalent: "k"
        )
        retryMediaKeys.target = self
        menu.addItem(retryMediaKeys)
        let accessibility = NSMenuItem(
            title: "Open Accessibility Settings…",
            action: #selector(openAccessibilitySettings),
            keyEquivalent: ""
        )
        accessibility.target = self
        menu.addItem(accessibility)
        menu.addItem(.separator())
        let retry = NSMenuItem(title: "Retry Audio", action: #selector(retryAudio), keyEquivalent: "r")
        retry.target = self
        menu.addItem(retry)
        menu.addItem(.separator())
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Master Dial", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
        refreshUI()
    }

    func menuWillOpen(_ menu: NSMenu) { menuIsOpen = true }
    func menuDidClose(_ menu: NSMenu) { menuIsOpen = false }

    private func startAudio() {
        statusText.title = "Starting system audio route…"
        do {
            try audio.start()
            mediaKeys.shouldConsume = mediaKeys.isActive
            bypassItem.state = .off
            statusText.title = "Active — \(audio.outputName)"
            logger.notice("Audio processing active on \(self.audio.outputName, privacy: .public)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.audio.isRunning else { return }
                let value = self.audio.diagnostics()
                self.logger.notice(
                    "Render diagnostics callbacks=\(value.renderCount) mismatches=\(value.mismatchCount) input=\(value.inputBufferCount)x\(value.inputChannels)/\(value.inputBytes)B output=\(value.outputBufferCount)x\(value.outputChannels)/\(value.outputBytes)B"
                )
            }
        } catch {
            mediaKeys.shouldConsume = false
            statusText.title = "Inactive — \(error.localizedDescription)"
            logger.error("Audio processing inactive: \(error.localizedDescription, privacy: .public)")
        }
        refreshUI()
    }

    private func refreshUI() {
        slider.floatValue = volume.volume
        volumeText.title = "Volume: \(Int((volume.volume * 100).rounded()))%"
        muteItem.state = volume.isMuted ? .on : .off
        statusItem.button?.image = NSImage(
            systemSymbolName: volume.isMuted ? "speaker.slash" : "speaker.wave.2",
            accessibilityDescription: "Master Dial"
        )
    }

    @objc private func sliderChanged() { volume.setVolume(slider.floatValue) }
    @objc private func toggleMute() { volume.toggleMute() }
    @objc private func retryAudio() { startAudio() }
    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled, .requiresApproval:
                try service.unregister()
            case .notRegistered, .notFound:
                try service.register()
            @unknown default:
                try service.register()
            }
        } catch {
            logger.error("Could not update launch at login: \(error.localizedDescription, privacy: .public)")
        }
        refreshLaunchAtLoginUI()
    }
    @objc private func retryMediaKeys() {
        updateMediaKeyStatus(mediaKeys.start(promptForPermission: true))
    }
    @objc private func openAccessibilitySettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        ) else { return }
        NSWorkspace.shared.open(url)
    }
    @objc private func toggleBypass() {
        if audio.isRunning {
            mediaKeys.shouldConsume = false
            audio.stop()
            bypassItem.state = .on
            statusText.title = "Bypassed"
        } else {
            startAudio()
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }

    private func updateMediaKeyStatus(_ active: Bool) {
        mediaKeyStatus.title = active
            ? "Media keys: Active"
            : "Media keys: Accessibility required"
        logger.notice("Media-key capture \(active ? "active" : "not authorized", privacy: .public)")
    }

    private func ensureLaunchAtLogin() {
        let service = SMAppService.mainApp
        logger.notice("Launch at login initial status: \(String(describing: service.status), privacy: .public)")
        if service.status == .notRegistered || service.status == .notFound {
            do {
                try service.register()
                logger.notice(
                    "Launch at login registration status: \(String(describing: service.status), privacy: .public)"
                )
            } catch {
                logger.error("Could not register launch at login: \(error.localizedDescription, privacy: .public)")
            }
        }
        refreshLaunchAtLoginUI()
    }

    private func refreshLaunchAtLoginUI() {
        let status = SMAppService.mainApp.status
        launchAtLoginItem.state = status == .enabled ? .on : .off
        launchAtLoginItem.title = status == .requiresApproval
            ? "Launch at Login — Approval Required"
            : "Launch at Login"
    }
}
