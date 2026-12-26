import AppKit
import Combine
import GustaveCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let hasLaunchedKey = "hasLaunched"
    private static let offeredLessAccessKey = "offeredLessAccess"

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
        revocation = permission.$scope
            .map(\.isGranted)
            .removeDuplicates()
            .dropFirst()
            .filter { !$0 }
            .sink { [weak self] _ in self?.settingsWindow.show() }

        subscription = store.$settings
            .combineLatest(permission.$scope, permission.$isDockAllowed)
            .sink { [scrollInverter, dockPanel, switcher, plainPaste] settings, scope, isDockAllowed in
                let isGranted = scope.isGranted
                scrollInverter.update(settings: settings, isPermissionGranted: isGranted)
                dockPanel.setEnabled(
                    settings.dockListEnabled && isGranted && isDockAllowed,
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

        // Once, after an update of macOS that can limit an access given before.
        let offersLess = permission.scope.shouldOfferLess(
            canChooseApps: permission.canChooseApps,
            wasOffered: defaults.bool(forKey: Self.offeredLessAccessKey))
        if offersLess {
            defaults.set(true, forKey: Self.offeredLessAccessKey)
        }

        // Silent at login once everything is in place.
        if isFirstLaunch || !permission.isGranted || offersLess {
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
