import Carbon
import Foundation

/// Permission-free global shortcuts intended for programmable hardware knobs.
/// F13 = volume down, F14 = volume up, F15 = mute.
final class ProgrammableHotKeyController {
    private static let signature: OSType = 0x4142564B // "ABVK"

    private var eventHandler: EventHandlerRef?
    private var hotKeys: [EventHotKeyRef] = []
    var onCommand: ((MediaKeyController.Command) -> Void)?

    @discardableResult
    func start() -> Bool {
        if eventHandler != nil { return true }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let context = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        guard InstallEventHandler(
            GetApplicationEventTarget(),
            programmableHotKeyHandler,
            1,
            &eventType,
            context,
            &eventHandler
        ) == noErr else {
            eventHandler = nil
            return false
        }

        let bindings: [(keyCode: UInt32, id: UInt32)] = [
            (UInt32(kVK_F13), 1),
            (UInt32(kVK_F14), 2),
            (UInt32(kVK_F15), 3),
        ]
        for binding in bindings {
            var reference: EventHotKeyRef?
            let identifier = EventHotKeyID(signature: Self.signature, id: binding.id)
            let status = RegisterEventHotKey(
                binding.keyCode,
                0,
                identifier,
                GetApplicationEventTarget(),
                0,
                &reference
            )
            guard status == noErr, let reference else {
                stop()
                return false
            }
            hotKeys.append(reference)
        }
        return true
    }

    func stop() {
        for hotKey in hotKeys { UnregisterEventHotKey(hotKey) }
        hotKeys.removeAll()
        if let eventHandler { RemoveEventHandler(eventHandler) }
        eventHandler = nil
    }

    fileprivate func handle(event: EventRef?) -> OSStatus {
        guard let event else { return OSStatus(eventNotHandledErr) }
        var identifier = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &identifier
        )
        guard status == noErr, identifier.signature == Self.signature else {
            return OSStatus(eventNotHandledErr)
        }

        switch identifier.id {
        case 1: onCommand?(.volumeDown)
        case 2: onCommand?(.volumeUp)
        case 3: onCommand?(.mute)
        default: return OSStatus(eventNotHandledErr)
        }
        return noErr
    }

    static func command(forKeyCode keyCode: UInt16) -> MediaKeyController.Command? {
        switch Int(keyCode) {
        case kVK_F13: return .volumeDown
        case kVK_F14: return .volumeUp
        case kVK_F15: return .mute
        default: return nil
        }
    }

    deinit { stop() }
}

private func programmableHotKeyHandler(
    nextHandler: EventHandlerCallRef?,
    event: EventRef?,
    userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let userData else { return OSStatus(eventNotHandledErr) }
    let controller = Unmanaged<ProgrammableHotKeyController>
        .fromOpaque(userData)
        .takeUnretainedValue()
    return controller.handle(event: event)
}
