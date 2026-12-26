import AppKit
import Carbon.HIToolbox
import Combine
import GustaveCore
import os

/// Control+Shift+V, and Command+Shift+V if the user asks, paste the clipboard's text without
/// its formatting, as on Windows. The shortcuts are Carbon hot keys (no permission). The paste
/// presses the front app's Paste menu item through Accessibility, so the keys still held down
/// play no part; an app without one gets a posted Command+V. Nothing is registered for a
/// shortcut that is off.
@MainActor
final class PlainPaste: ObservableObject {
    enum Shortcut: CaseIterable {
        case controlShift
        case commandShift

        var modifiers: Int {
            switch self {
            case .controlShift: controlKey | shiftKey
            case .commandShift: cmdKey | shiftKey
            }
        }

        var name: String {
            switch self {
            case .controlShift: "Control+Shift+V"
            case .commandShift: "Command+Shift+V"
            }
        }
    }

    /// Shortcuts that are wanted but that the system refused, in `Shortcut` order.
    @Published private(set) var unavailable: [Shortcut] = []

    nonisolated private static let log = Logger(subsystem: "io.github.0xrd.gustave", category: "paste")

    /// Long enough for a busy app to read the clipboard after the Command+V, short enough that
    /// a copy made right after is rarely in the way (it is never overwritten: see `restore`).
    private static let restoreDelay: TimeInterval = 1.0

    private struct Pending {
        let original: [NSPasteboardItem]
        let markers: [String]
        let changeCountAfterWrite: Int
        let restore: DispatchWorkItem
    }

    private struct SavedClipboard: @unchecked Sendable {
        let items: [NSPasteboardItem]?
        let changeCountAfterWrite: Int
    }

    private let hotKeys = HotKeyCenter()
    private var shortcutIDs: [Shortcut: UInt32] = [:]
    private var wanted: Set<Shortcut> = []
    private var pending: Pending?
    /// Markers of the clipboard being pasted, for its restore.
    private var pendingMarkers: [String] = []
    /// A press while the menu item is looked up is dropped: it would save the plain text as
    /// the clipboard to restore.
    private var isPasting = false

    /// A refused shortcut is tried again on the next settings or permission change.
    func setShortcuts(_ shortcuts: Set<Shortcut>) {
        if shortcuts == wanted && shortcuts.allSatisfy({ shortcutIDs[$0] != nil }) { return }
        wanted = shortcuts
        for shortcut in Shortcut.allCases {
            let id = shortcutIDs[shortcut]
            if shortcuts.contains(shortcut), id == nil {
                shortcutIDs[shortcut] = hotKeys.register(keyCode: kVK_ANSI_V, modifiers: shortcut.modifiers) { [weak self] event in
                    if event == .pressed {
                        self?.paste()
                    }
                }
                Self.log.debug("\(shortcut.name, privacy: .public) registered: \(self.shortcutIDs[shortcut] != nil)")
            } else if !shortcuts.contains(shortcut), let id {
                hotKeys.unregister(id)
                shortcutIDs[shortcut] = nil
            }
        }
        unavailable = Shortcut.allCases.filter { shortcuts.contains($0) && shortcutIDs[$0] == nil }
        if shortcutIDs.isEmpty {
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
            pendingMarkers = pending.markers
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
            let markers = PlainPasteRule.markers(originalTypes: types)
            board.clearContents()
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            Self.mark(item, with: markers)
            board.writeObjects([item])
            pendingMarkers = markers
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
            // With chosen apps only (D40), nothing is pasted, by any path, in an app that does
            // not answer as an allowed one.
            let isLimited = AppTrust.isTrustedForAllApps() == false
            let isAllowed = !isLimited || (pid.map(Self.answers(pid:)) ?? false)
            let pressed = isAllowed && (pid.map(Self.pressPasteMenuItem(pid:)) ?? false)
            DispatchQueue.main.async {
                self?.isPasting = false
                // Command+V goes to the app in front, which must still be the one just checked.
                let isRefused = !pressed && (!isAllowed
                    || (isLimited && NSWorkspace.shared.frontmostApplication?.processIdentifier != pid))
                if isRefused {
                    NSSound.beep()
                } else if !pressed {
                    Self.postCommandV(to: isLimited ? pid : nil)
                }
                let path = isRefused ? "app not allowed" : pressed ? "menu item" : "Command+V"
                Self.log.log("plain paste: \(path, privacy: .public), replaced: \(saved.items != nil)")
                guard let items = saved.items else { return }
                self?.scheduleRestore(original: items, changeCountAfterWrite: saved.changeCountAfterWrite)
            }
        }
    }

    nonisolated private static func answers(pid: pid_t) -> Bool {
        AXElement.application(pid).copy(kAXRoleAttribute).0 == .success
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
        pending = Pending(
            original: original, markers: pendingMarkers,
            changeCountAfterWrite: changeCountAfterWrite, restore: restore)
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
        if let first = pending.original.first {
            Self.mark(first, with: pending.markers)
        }
        board.writeObjects(pending.original)
    }

    private static func mark(_ item: NSPasteboardItem, with markers: [String]) {
        for marker in markers {
            item.setData(Data(), forType: NSPasteboard.PasteboardType(marker))
        }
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
    /// `pid`: the allowed app to send it to when only chosen apps are, nil for the app in front.
    private static func postCommandV(to pid: pid_t?) {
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
        for event in [down, up] {
            if let pid {
                event.postToPid(pid)
            } else {
                event.post(tap: .cgAnnotatedSessionEventTap)
            }
        }
    }
}
