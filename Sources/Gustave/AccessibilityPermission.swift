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
        update(\.scope, to: Self.readScope())
        update(\.isDockAllowed, to: AppTrust.isTrusted(for: DockProbe.dockBundleIdentifier))
        update(\.targets, to: canChooseApps && scope != .allApps ? Self.readTargets() : [])
    }

    /// Publishing an equal value would still restart what listens.
    private func update<Value: Equatable>(
        _ property: ReferenceWritableKeyPath<AccessibilityPermission, Value>, to value: Value
    ) {
        if self[keyPath: property] != value {
            self[keyPath: property] = value
        }
    }

    private static func readScope() -> AccessScope {
        AccessScope(trusted: AppTrust.isTrusted(), trustedForAllApps: AppTrust.isTrustedForAllApps())
    }

    private static func readTargets() -> [Target] {
        let own = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != own }
        var seen: Set<String> = [DockProbe.dockBundleIdentifier]
        let running = apps.compactMap { app -> Target? in
            guard let id = app.bundleIdentifier, seen.insert(id).inserted else { return nil }
            return Target(
                id: id, name: DisplayTitle.sanitise(app.localizedName ?? ""), isAllowed: AppTrust.isTrusted(for: id))
        }
        let dock = Target(
            id: DockProbe.dockBundleIdentifier, name: "Dock",
            isAllowed: AppTrust.isTrusted(for: DockProbe.dockBundleIdentifier))
        return [dock] + running.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
