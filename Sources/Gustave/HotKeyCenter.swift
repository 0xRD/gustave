import Carbon.HIToolbox

/// System-wide shortcuts through Carbon's hot keys, which need no permission. A shortcut
/// exists only while registered: unregistering removes it from the system.
@MainActor
final class HotKeyCenter {
    enum Event {
        case pressed
        case released
    }

    private static let signature: OSType = 0x4753_5456 // "GSTV"
    /// Ids are unique across centers: every center's handler sees every Gustave shortcut.
    private static var nextID: UInt32 = 1

    private var handlerRef: EventHandlerRef?
    private var hotKeys: [UInt32: (ref: EventHotKeyRef, action: (Event) -> Void)] = [:]

    /// Returns an id for `unregister`, or nil when the system refused the shortcut, for
    /// example because another app holds it.
    func register(keyCode: Int, modifiers: Int, action: @escaping (Event) -> Void) -> UInt32? {
        // Without the handler the shortcut would exist system-wide with its presses dropped.
        guard installHandlerIfNeeded() else { return nil }
        let id = Self.nextID
        Self.nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(keyCode), UInt32(modifiers),
            EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            removeHandlerIfUnused()
            return nil
        }
        hotKeys[id] = (ref, action)
        return id
    }

    func unregister(_ id: UInt32) {
        guard let entry = hotKeys.removeValue(forKey: id) else { return }
        UnregisterEventHotKey(entry.ref)
        removeHandlerIfUnused()
    }

    private func removeHandlerIfUnused() {
        guard hotKeys.isEmpty, let handlerRef else { return }
        RemoveEventHandler(handlerRef)
        self.handlerRef = nil
    }

    /// False for a shortcut of another center, so the event goes on to that center's handler.
    fileprivate func handle(signature: OSType, id: UInt32, kind: UInt32) -> Bool {
        guard signature == Self.signature, let entry = hotKeys[id] else { return false }
        entry.action(kind == UInt32(kEventHotKeyPressed) ? .pressed : .released)
        return true
    }

    private func installHandlerIfNeeded() -> Bool {
        guard handlerRef == nil else { return true }
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let status = InstallEventHandler(
            GetApplicationEventTarget(), hotKeyHandler, types.count, &types,
            Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
        guard status == noErr, handlerRef != nil else {
            handlerRef = nil
            return false
        }
        return true
    }
}

private func hotKeyHandler(
    _ next: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
    guard status == noErr else { return status }
    let kind = GetEventKind(event)
    // Carbon delivers hot key events on the main thread.
    let center = Unmanaged<HotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
    let handled = MainActor.assumeIsolated {
        center.handle(signature: hotKeyID.signature, id: hotKeyID.id, kind: kind)
    }
    return handled ? noErr : OSStatus(eventNotHandledErr)
}
