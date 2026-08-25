import AppKit
import ApplicationServices
import Carbon
import CoreGraphics

final class MediaKeyController {
    enum Command: Equatable { case volumeUp, volumeDown, mute }

    fileprivate var tap: CFMachPort?
    private var source: CFRunLoopSource?
    var onCommand: ((Command) -> Void)?
    var shouldHandlePhysicalProgrammableKey: (() -> Bool)?
    var shouldConsume = false
    var isActive: Bool { tap != nil }

    @discardableResult
    func start(promptForPermission: Bool = true) -> Bool {
        if tap != nil { return true }

        let options = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: promptForPermission
        ] as CFDictionary
        guard AXIsProcessTrustedWithOptions(options) else { return false }

        let mask = CGEventMask(1 << Self.systemDefinedEvent.rawValue)
            | CGEventMask(1 << CGEventType.keyDown.rawValue)
        let context = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: mediaKeyCallback,
            userInfo: context
        )
        guard let tap else { return false }
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    fileprivate func handle(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        guard let nsEvent = NSEvent(cgEvent: event), nsEvent.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }
        let data = nsEvent.data1
        let keyCode = Int((data & 0xFFFF0000) >> 16)
        let keyFlags = data & 0xFFFF
        let isDown = ((keyFlags & 0xFF00) >> 8) == 0xA
        guard isDown else { return shouldConsume ? nil : Unmanaged.passUnretained(event) }

        let command: Command?
        switch Int32(keyCode) {
        case NX_KEYTYPE_SOUND_UP: command = .volumeUp
        case NX_KEYTYPE_SOUND_DOWN: command = .volumeDown
        case NX_KEYTYPE_MUTE: command = .mute
        default: command = nil
        }
        guard let command else { return Unmanaged.passUnretained(event) }
        onCommand?(command)
        return shouldConsume ? nil : Unmanaged.passUnretained(event)
    }

    /// PowerMate Agent posts configured keypresses through Quartz rather than
    /// registering them as Carbon hotkeys. Physical F13–F15 normally remain on
    /// the permission-free Carbon path, but NSMenu suppresses Carbon hotkeys
    /// while tracking; the Quartz tap handles physical keys only in that state.
    fileprivate func handleProgrammableKey(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        let sourcePID = event.getIntegerValueField(.eventSourceUnixProcessID)
        guard sourcePID > 0 || shouldHandlePhysicalProgrammableKey?() == true else {
            return Unmanaged.passUnretained(event)
        }

        let command: Command?
        switch CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode)) {
        case CGKeyCode(kVK_F13): command = .volumeDown
        case CGKeyCode(kVK_F14): command = .volumeUp
        case CGKeyCode(kVK_F15): command = .mute
        default: command = nil
        }
        guard let command else { return Unmanaged.passUnretained(event) }
        onCommand?(command)
        return shouldConsume ? nil : Unmanaged.passUnretained(event)
    }

    fileprivate static let systemDefinedEvent = CGEventType(rawValue: 14)!
}

private func mediaKeyCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let userInfo {
            let controller = Unmanaged<MediaKeyController>.fromOpaque(userInfo).takeUnretainedValue()
            if let tap = controller.tap { CGEvent.tapEnable(tap: tap, enable: true) }
        }
        return Unmanaged.passUnretained(event)
    }
    guard let userInfo else {
        return Unmanaged.passUnretained(event)
    }
    let controller = Unmanaged<MediaKeyController>.fromOpaque(userInfo).takeUnretainedValue()
    switch type {
    case MediaKeyController.systemDefinedEvent:
        return controller.handle(event)
    case .keyDown:
        return controller.handleProgrammableKey(event)
    default:
        return Unmanaged.passUnretained(event)
    }
}
