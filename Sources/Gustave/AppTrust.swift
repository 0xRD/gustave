import ApplicationServices
import Darwin

/// Accessibility access app by app, new in macOS 27.3. The two option keys are public
/// (AXUIElement.h) and are looked up at run time, so Gustave still builds with older SDKs and
/// runs on older systems, where access is all or nothing.
enum AppTrust {
    private static let targetKey: CFString? = symbol("kAXTrustedCheckOptionTargetBundleIdentifier")
    private static let allApplications: CFString? = symbol("kAXTrustedCheckTargetAllApplications")

    /// True where the user can allow single apps.
    static let canChooseApps: Bool = {
        guard #available(macOS 27.3, *) else { return false }
        return targetKey != nil && allApplications != nil
    }()

    static func isTrusted() -> Bool { AXIsProcessTrusted() }

    /// Nil where the system does not make the difference.
    static func isTrustedForAllApps() -> Bool? {
        guard canChooseApps, let allApplications else { return nil }
        return check(allApplications, prompt: false)
    }

    /// Where access is all or nothing, the same answer for every app.
    static func isTrusted(for bundleIdentifier: String) -> Bool {
        canChooseApps ? check(bundleIdentifier as CFString, prompt: false) : isTrusted()
    }

    /// The system asks the user. The answer comes later, through the usual notification.
    static func request(_ bundleIdentifier: String) {
        guard canChooseApps else { return requestAllApps() }
        _ = check(bundleIdentifier as CFString, prompt: true)
    }

    static func requestAllApps() {
        if canChooseApps, let allApplications {
            _ = check(allApplications, prompt: true)
        } else {
            _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        }
    }

    private static var promptKey: String { kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String }

    private static func check(_ target: CFString, prompt: Bool) -> Bool {
        guard let targetKey else { return false }
        return AXIsProcessTrustedWithOptions([promptKey: prompt, targetKey as String: target] as CFDictionary)
    }

    private static func symbol<T>(_ name: String) -> T? {
        guard let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return address.assumingMemoryBound(to: T?.self).pointee
    }
}
