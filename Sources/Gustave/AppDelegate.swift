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
    private var appliedScope: AccessScope?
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
            .combineLatest(permission.$scope, permission.$isDockAllowed, permission.$allowedPIDs)
            .sink { [weak self] settings, scope, isDockAllowed, allowedPIDs in
                guard let self else { return }
                // What listens to other apps may not survive a change of access without
                // saying so: it is taken down and set up again.
                if let appliedScope = self.appliedScope, appliedScope != scope {
                    self.apply(settings, scope: .none, isDockAllowed: false, allowedPIDs: [])
                }
                self.appliedScope = scope
                self.apply(settings, scope: scope, isDockAllowed: isDockAllowed, allowedPIDs: allowedPIDs)
            }

        // Once, after an update of macOS that can limit an access given before.
        let offersLess = permission.scope.shouldOfferLess(
            canChooseApps: permission.canChooseApps,
            wasOffered: defaults.bool(forKey: Self.offeredLessAccessKey))
        // Someone who has not allowed every app yet makes the choice in the window itself.
        if permission.canChooseApps {
            defaults.set(true, forKey: Self.offeredLessAccessKey)
        }

        // Silent at login once everything is in place.
        if isFirstLaunch || !permission.isGranted || offersLess {
            settingsWindow.show()
        }
    }

    private func apply(_ settings: Settings, scope: AccessScope, isDockAllowed: Bool, allowedPIDs: Set<pid_t>) {
        let isGranted = scope.isGranted
        scrollInverter.update(settings: settings, targets: ScrollTapTarget.targets(scope: scope, allowedPIDs: allowedPIDs))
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

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        settingsWindow.show()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
