import Darwin

/// Which apps the user lets Gustave control.
public enum AccessScope: Equatable, Sendable {
    case none
    /// Only apps the user picked (macOS 27.3 and later).
    case chosenApps
    case allApps

    /// `trusted`: the system's plain answer, true since 27.3 as soon as one app may be allowed.
    /// `trustedForAllApps`: nil on systems that only know all or nothing.
    public init(trusted: Bool, trustedForAllApps: Bool?) {
        if trustedForAllApps ?? trusted {
            self = .allApps
        } else {
            self = trusted ? .chosenApps : .none
        }
    }

    public var isGranted: Bool { self != .none }

    /// Offer the smaller access once, to a user whose macOS can limit an access given before.
    public func shouldOfferLess(canChooseApps: Bool, wasOffered: Bool) -> Bool {
        self == .allApps && canChooseApps && !wasOffered
    }
}

/// What a scroll tap listens to.
public enum ScrollTapTarget: Hashable, Sendable {
    case everyApp
    case app(pid_t)

    /// With chosen apps only, macOS lets a tap on every app be created but never sends it an
    /// event, so each allowed app gets its own.
    public static func targets(scope: AccessScope, allowedPIDs: Set<pid_t>) -> Set<ScrollTapTarget> {
        switch scope {
        case .none: []
        case .chosenApps: Set(allowedPIDs.map(ScrollTapTarget.app))
        case .allApps: [.everyApp]
        }
    }
}

/// Whether to switch the scroll tap back on after the system switched it off. A slow moment
/// is worth recovering from; a system that keeps refusing the tap is not worth fighting.
public struct TapRecovery: Sendable {
    static let window = 10.0
    static let limit = 3

    private var recent: [Double] = []

    public init() {}

    /// `now`: seconds on any clock that only goes forward.
    public mutating func shouldRecover(now: Double) -> Bool {
        recent.removeAll { now - $0 > Self.window }
        guard recent.count < Self.limit else { return false }
        recent.append(now)
        return true
    }
}
