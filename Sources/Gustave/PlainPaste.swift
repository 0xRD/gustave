import AppKit
import Carbon.HIToolbox
import Combine
import GustaveCore
import os

/// Control+Shift+V pastes the clipboard's text without its formatting, as on Windows. The
/// shortcut is a Carbon hot key (no permission). The paste presses the front app's Paste menu
/// item through Accessibility, so the Control and Shift still held down play no part; an app
/// without one gets a posted Command+V. Nothing is registered while the feature is off.
@MainActor
final class PlainPaste: ObservableObject {
    /// True when the feature is on but the system refused the shortcut.
    @Published private(set) var isUnavailable = false

    nonisolated private static let log = Logger(subsystem: "io.github.0xrd.gustave", category: "paste")

    /// Long enough for a busy app to read the clipboard after the Command+V, short enough that
    /// a copy made right after is rarely in the way (it is never overwritten: see `restore`).
    private static let restoreDelay: TimeInterval = 1.0

    private struct Pending {
        let original: [NSPasteboardItem]
        let changeCountAfterWrite: Int
        let restore: DispatchWorkItem
    }

    private struct SavedClipboard: @unchecked Sendable {
        let items: [NSPasteboardItem]?
        let changeCountAfterWrite: Int
    }

    private let hotKeys = HotKeyCenter()
    private var shortcutID: UInt32?
    private var pending: Pending?
    /// A press while the menu item is looked up is dropped: it would save the plain text as
    /// the clipboard to restore.
    private var isPasting = false

    func setEnabled(_ enabled: Bool) {
        if !enabled {
            isUnavailable = false
        }
        guard enabled != (shortcutID != nil) else { return }
        if enabled {
            shortcutID = hotKeys.register(keyCode: kVK_ANSI_V, modifiers: controlKey | shiftKey) { [weak self] event in
                if event == .pressed {
                    self?.paste()
                }
            }
            isUnavailable = shortcutID == nil
            Self.log.debug("shortcut registered: \(self.shortcutID != nil)")
        } else {
            if let shortcutID {
                hotKeys.unregister(shortcutID)
            }
            shortcutID = nil
            restoreNow()
        }
    }

    private func paste() {
        guard !isPasting else { return }
        let board = NSPasteboard.general
        // A second press before the restore: the clipboard already holds the plain text.
        if let pending {
            pending.restore.cancel()
            self.pending = nil
            sendPaste(original: pending.original, changeCountAfterWrite: pending.changeCountAfterWrite)
            return
        }
        let types = board.types?.map(\.rawValue) ?? []
        switch PlainPasteRule.action(text: board.string(forType: .string), types: types) {
        case .nothing:
            Self.log.log("plain paste: no text on the clipboard")
        case .paste:
            sendPaste(original: nil, changeCountAfterWrite: 0)
        case .pasteReplacing(let text):
            let original = Self.copy(board.pasteboardItems ?? [])
            board.clearContents()
            board.setString(text, forType: .string)
            sendPaste(original: original, changeCountAfterWrite: board.changeCount)
        }
    }

    /// The restore is scheduled once the app has been told to paste, so a slow menu lookup
    /// never puts the formatting back before the app reads the clipboard.
    private func sendPaste(original: [NSPasteboardItem]?, changeCountAfterWrite: Int) {
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        isPasting = true
        // Only carried through the Accessibility queue, never read there.
        let saved = SavedClipboard(items: original, changeCountAfterWrite: changeCountAfterWrite)
        AXQueues.paste.async { [weak self] in
            let pressed = pid.map(Self.pressPasteMenuItem(pid:)) ?? false
            DispatchQueue.main.async {
                self?.isPasting = false
                if !pressed {
                    Self.postCommandV()
                }
                Self.log.log("plain paste: \(pressed ? "menu item" : "Command+V", privacy: .public), replaced: \(saved.items != nil)")
                guard let items = saved.items else { return }
                self?.scheduleRestore(original: items, changeCountAfterWrite: saved.changeCountAfterWrite)
            }
        }
    }

    /// Looks through the menu bar for the item bound to Command+V and presses it.
    nonisolated private static func pressPasteMenuItem(pid: pid_t) -> Bool {
        guard let menuBar = AXElement.application(pid).element(kAXMenuBarAttribute),
              let titles = menuBar.value(kAXChildrenAttribute) as? [AXUIElement] else { return false }
        for title in titles {
            guard let menus = AXElement(title).value(kAXChildrenAttribute) as? [AXUIElement],
                  let menu = menus.first,
                  let items = AXElement(menu).value(kAXChildrenAttribute) as? [AXUIElement] else { continue }
            for raw in items {
                let item = AXElement(raw)
                guard let values = item.values([
                    kAXMenuItemCmdCharAttribute, kAXMenuItemCmdModifiersAttribute, kAXEnabledAttribute,
                ]) else { continue }
                if PlainPasteRule.isPasteMenuItem(
                    commandChar: values[0] as? String,
                    modifiers: (values[1] as? NSNumber)?.intValue,
                    isEnabled: (values[2] as? NSNumber)?.boolValue
                ) {
                    return item.perform(kAXPressAction) == .success
                }
            }
        }
        return false
    }

    private func scheduleRestore(original: [NSPasteboardItem], changeCountAfterWrite: Int) {
        let restore = DispatchWorkItem { [weak self] in self?.restoreNow() }
        pending = Pending(original: original, changeCountAfterWrite: changeCountAfterWrite, restore: restore)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.restoreDelay, execute: restore)
    }

    /// Puts the formatted content back, unless something was copied since: that copy wins.
    private func restoreNow() {
        guard let pending else { return }
        self.pending = nil
        pending.restore.cancel()
        let board = NSPasteboard.general
        guard PlainPasteRule.shouldRestore(
            changeCountNow: board.changeCount,
            changeCountAfterWrite: pending.changeCountAfterWrite
        ) else {
            Self.log.debug("clipboard changed since the paste, not restored")
            return
        }
        board.clearContents()
        board.writeObjects(pending.original)
    }

    /// Items belong to their pasteboard, so the data is copied into new ones.
    private static func copy(_ items: [NSPasteboardItem]) -> [NSPasteboardItem] {
        items.map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }
    }

    /// For apps without a Paste menu item. Keyboard events from the user are held back for a
    /// moment, so the Control and Shift still down do not join the Command.
    private static func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )
        let key = CGKeyCode(kVK_ANSI_V)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else {
            return
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cgAnnotatedSessionEventTap)
        up.post(tap: .cgAnnotatedSessionEventTap)
    }
}
