import AppKit
import Combine
import GustaveCore

/// Tracks the Accessibility grant without polling. Features observe `scope` and must tolerate
/// it shrinking while running.
@MainActor
final class AccessibilityPermission: ObservableObject {
    /// An app the user can allow or not, where macOS makes that choice possible.
    struct Target: Identifiable, Equatable {
        let id: String
        let name: String
        /// Every running copy.
        let pids: Set<pid_t>
        let isAllowed: Bool
    }

    @Published private(set) var scope = AccessibilityPermission.readScope()
    /// The Dock window list listens to the Dock itself, whatever the other apps.
    @Published private(set) var isDockAllowed = AppTrust.isTrusted(for: DockProbe.dockBundleIdentifier)
    /// The Dock and the running apps. Empty while Gustave may control every app, and where
    /// macOS cannot limit it.
    @Published private(set) var targets: [Target] = []

    /// The running apps that are allowed, while only chosen apps are.
    @Published private(set) var allowedPIDs: Set<pid_t> = []

    let canChooseApps = AppTrust.canChooseApps
    var isGranted: Bool { scope.isGranted }

    private var observer: NSObjectProtocol?
    private var workspaceObservers: [NSObjectProtocol] = []
    /// Asking the system about one app takes about 10 ms, and the scroll tap lives on the main
    /// thread: with a choice of apps, the questions are asked here.
    private let queue = DispatchQueue(label: "io.github.0xrd.gustave.permission", qos: .userInitiated)
    private var isReading = false
    private var readsAgain = false

    init() {
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // The notification arrives just before the new state is readable.
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) {
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        if canChooseApps {
            observeWorkspace()
            // The allowed apps are not read yet, and at login no window opens to do it.
            refresh()
        }
    }

    /// Which running apps are allowed changes when one starts or quits, and when the user comes
    /// back from System Settings.
    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        let names = [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didDeactivateApplicationNotification,
        ]
        workspaceObservers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let isSettings = app?.bundleIdentifier == "com.apple.systempreferences"
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let isStartOrQuit = name != NSWorkspace.didDeactivateApplicationNotification
                    if isSettings || (isStartOrQuit && self.scope == .chosenApps) {
                        self.refresh()
                    }
                }
            }
        }
    }

    deinit {
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    /// Before macOS 27.3: the system's own dialog.
    func request() {
        AppTrust.request()
        refresh()
    }

    /// From macOS 27.3: no dialog comes, but asking is what puts an app under "Recently
    /// Requested" in the pane that opens.
    func setUpInSystemSettings() {
        if canChooseApps && !isGranted {
            AppTrust.request()
        }
        openSystemSettings()
    }

    /// The Dock is an app that the file dialog of System Settings does not offer by itself.
    func showDockInFinder() {
        let id = DockProbe.dockBundleIdentifier
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func openSystemSettings() {
        let pane = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        if let url = URL(string: pane) {
            NSWorkspace.shared.open(url)
        }
    }

    /// Also read whenever the settings window shows or comes forward: the one read after the
    /// system's notification can come too early, and the window must never say "Needed"
    /// while System Settings says allowed.
    func refresh() {
        guard canChooseApps else {
            update(\.scope, to: Self.readScope())
            update(\.isDockAllowed, to: isGranted)
            return
        }
        guard !isReading else {
            readsAgain = true
            return
        }
        isReading = true
        let apps = Self.runningApps()
        let dockPIDs = Set(NSRunningApplication.runningApplications(
            withBundleIdentifier: DockProbe.dockBundleIdentifier).map(\.processIdentifier))
        queue.async { [weak self] in
            let scope = Self.readScope()
            let isDockAllowed = AppTrust.isTrusted(for: DockProbe.dockBundleIdentifier)
            let targets = scope == .allApps ? [] : Self.readTargets(
                apps, dockPIDs: dockPIDs, isDockAllowed: isDockAllowed)
            let allowedPIDs = targets.filter(\.isAllowed).reduce(into: Set<pid_t>()) { $0.formUnion($1.pids) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.update(\.scope, to: scope)
                    self.update(\.isDockAllowed, to: isDockAllowed)
                    self.update(\.targets, to: targets)
                    self.update(\.allowedPIDs, to: allowedPIDs)
                    self.isReading = false
                    if self.readsAgain {
                        self.readsAgain = false
                        self.refresh()
                    }
                }
            }
        }
    }

    /// Publishing an equal value would still restart what listens.
    private func update<Value: Equatable>(
        _ property: ReferenceWritableKeyPath<AccessibilityPermission, Value>, to value: Value
    ) {
        if self[keyPath: property] != value {
            self[keyPath: property] = value
        }
    }

    nonisolated private static func readScope() -> AccessScope {
        AccessScope(trusted: AppTrust.isTrusted(), trustedForAllApps: AppTrust.isTrustedForAllApps())
    }

    /// The apps in the Dock now, by name, without Gustave.
    private static func runningApps() -> [Target] {
        let own = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != own }
        return Dictionary(grouping: apps) { $0.bundleIdentifier ?? "" }
            .filter { !$0.key.isEmpty && $0.key != DockProbe.dockBundleIdentifier }
            .map { id, copies in
                Target(
                    id: id, name: DisplayTitle.sanitise(copies[0].localizedName ?? ""),
                    pids: Set(copies.map(\.processIdentifier)), isAllowed: false)
            }
            .sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
    }

    nonisolated private static func readTargets(
        _ apps: [Target], dockPIDs: Set<pid_t>, isDockAllowed: Bool
    ) -> [Target] {
        [Target(id: DockProbe.dockBundleIdentifier, name: "Dock", pids: dockPIDs, isAllowed: isDockAllowed)]
            + apps.map { Target(id: $0.id, name: $0.name, pids: $0.pids, isAllowed: AppTrust.isTrusted(for: $0.id)) }
    }
}
