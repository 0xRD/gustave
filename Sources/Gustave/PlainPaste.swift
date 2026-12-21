import AppKit
import Carbon.HIToolbox
import Combine
import GustaveCore
import os

/// Control+Shift+V pastes the clipboard's text without its formatting, as on Windows. The
/// shortcut is a Carbon hot key (no permission); the paste is a posted Command+V, which needs
/// Accessibility. Nothing is registered while the feature is off.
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

    private let hotKeys = HotKeyCenter()
    private var shortcutID: UInt32?
    private var pending: Pending?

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
        let board = NSPasteboard.general
        // A second press before the restore: the clipboard already holds the plain text.
        if let pending {
            pending.restore.cancel()
            postCommandV()
            scheduleRestore(original: pending.original, changeCountAfterWrite: pending.changeCountAfterWrite)
            return
        }
        let types = board.types?.map(\.rawValue) ?? []
        switch PlainPasteRule.action(text: board.string(forType: .string), types: types) {
        case .nothing:
            Self.log.debug("no text on the clipboard")
        case .paste:
            postCommandV()
        case .pasteReplacing(let text):
            let original = Self.copy(board.pasteboardItems ?? [])
            board.clearContents()
            board.setString(text, forType: .string)
            postCommandV()
            scheduleRestore(original: original, changeCountAfterWrite: board.changeCount)
        }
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

    /// The flags are set on the events, so Control and Shift, still held down, are not added.
    private func postCommandV() {
        let source = CGEventSource(stateID: .privateState)
        let key = CGKeyCode(kVK_ANSI_V)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else {
            return
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
