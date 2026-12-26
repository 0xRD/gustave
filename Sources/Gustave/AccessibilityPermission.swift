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
        let isAllowed: Bool
    }

    @Published private(set) var scope = AccessibilityPermission.readScope()
    /// The Dock window list listens to the Dock itself, whatever the other apps.
    @Published private(set) var isDockAllowed = AppTrust.isTrusted(for: DockProbe.dockBundleIdentifier)
    /// The Dock and the running apps. Empty while Gustave may control every app, and where
    /// macOS cannot limit it.
    @Published private(set) var targets: [Target] = []

    let canChooseApps = AppTrust.canChooseApps
    var isGranted: Bool { scope.isGranted }

    private var observer: NSObjectProtocol?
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
    }

    deinit {
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    func requestAllApps() {
        AppTrust.requestAllApps()
        refresh()
    }

    func request(_ target: Target) {
        AppTrust.request(target.id)
        refresh()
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
        queue.async { [weak self] in
            let scope = Self.readScope()
            let isDockAllowed = AppTrust.isTrusted(for: DockProbe.dockBundleIdentifier)
            let targets = scope == .allApps ? [] : Self.readTargets(apps, isDockAllowed: isDockAllowed)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.update(\.scope, to: scope)
                    self.update(\.isDockAllowed, to: isDockAllowed)
                    self.update(\.targets, to: targets)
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
    private static func runningApps() -> [(id: String, name: String)] {
        let own = ProcessInfo.processInfo.processIdentifier
        var seen: Set<String> = [DockProbe.dockBundleIdentifier]
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != own }
            .compactMap { app in
                guard let id = app.bundleIdentifier, seen.insert(id).inserted else { return nil }
                return (id, DisplayTitle.sanitise(app.localizedName ?? ""))
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    nonisolated private static func readTargets(
        _ apps: [(id: String, name: String)], isDockAllowed: Bool
    ) -> [Target] {
        [Target(id: DockProbe.dockBundleIdentifier, name: "Dock", isAllowed: isDockAllowed)]
            + apps.map { Target(id: $0.id, name: $0.name, isAllowed: AppTrust.isTrusted(for: $0.id)) }
    }
}
