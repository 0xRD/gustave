import AppKit
import Combine
import GustaveCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let hasLaunchedKey = "hasLaunched"

    private let permission = AccessibilityPermission()
    private let store = SettingsStore()
    private let scrollInverter = ScrollInverter()
    private let dockPanel = DockPanelController()
    private let switcher = WindowSwitcher()
    private let plainPaste = PlainPaste()
    private var subscription: AnyCancellable?
    private var revocation: AnyCancellable?
    private lazy var settingsWindow = SettingsWindowController(
        store: store,
        permission: permission,
        scrollInverter: scrollInverter,
        switcher: switcher,
        plainPaste: plainPaste
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        DockAutoHide.recoverAfterCrash()

        let defaults = UserDefaults.standard
        let isFirstLaunch = !defaults.bool(forKey: Self.hasLaunchedKey)
        defaults.set(true, forKey: Self.hasLaunchedKey)

        // SPEC F4: the window shows whenever Accessibility is missing, also when it is
        // taken away while Gustave runs.
        revocation = permission.$isGranted
            .removeDuplicates()
            .dropFirst()
            .filter { !$0 }
            .sink { [weak self] _ in self?.settingsWindow.show() }

        subscription = store.$settings
            .combineLatest(permission.$isGranted)
            .sink { [scrollInverter, dockPanel, switcher, plainPaste] settings, isGranted in
                scrollInverter.update(settings: settings, isPermissionGranted: isGranted)
                dockPanel.setEnabled(
                    settings.dockListEnabled && isGranted,
                    hoverDelay: settings.dockHoverDelay
                )
                switcher.setEnabled(settings.switcherEnabled && isGranted)
                var pasteShortcuts: Set<PlainPaste.Shortcut> = []
                if settings.plainPasteEnabled && isGranted {
                    pasteShortcuts.insert(.controlShift)
                    if settings.plainPasteCommandShift {
                        pasteShortcuts.insert(.commandShift)
                    }
                }
                plainPaste.setShortcuts(pasteShortcuts)
                SeenWindowElements.setActive((settings.dockListEnabled || settings.switcherEnabled) && isGranted)
            }

        // Silent at login once everything is in place.
        if isFirstLaunch || !permission.isGranted {
            settingsWindow.show()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        settingsWindow.show()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
