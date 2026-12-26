import ApplicationServices
import Combine
import CoreGraphics
import Foundation
import GustaveCore

/// Owns the only event taps in the app: one for every app, or one per allowed app when the user
/// chose apps (macOS 27.3), because the system then accepts a tap on everything but never sends
/// it an event. They exist only while inversion is wanted and permitted, and see nothing but
/// scroll-wheel events.
@MainActor
final class ScrollInverter: ObservableObject {
    /// True when inversion is wanted but the system refused the tap.
    @Published private(set) var isUnavailable = false

    private var settings = Settings()
    private var recovery = TapRecovery()
    private var wanted: Set<ScrollTapTarget> = []
    private var retry: DispatchWorkItem?
    private var taps: [ScrollTapTarget: (port: CFMachPort, source: CFRunLoopSource?)] = [:]

    func update(settings: Settings, targets: Set<ScrollTapTarget>) {
        self.settings = settings
        wanted = ScrollRule.needsEventTap(settings) ? targets : []
        retry?.cancel()
        retry = nil
        installWanted()
        // An app that has just started may not take a tap yet: once more, a little later.
        if !isUnavailable && taps.count < wanted.count {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.installWanted() }
            }
            retry = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
        }
    }

    private func installWanted() {
        for target in taps.keys where !wanted.contains(target) {
            remove(target)
        }
        for target in wanted where taps[target] == nil {
            install(target)
        }
        // One app that quit meanwhile has no tap; none at all is a refusal.
        isUnavailable = !wanted.isEmpty && taps.isEmpty
    }

    private func install(_ target: ScrollTapTarget) {
        let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue
        let me = Unmanaged.passUnretained(self).toOpaque()
        let created = switch target {
        case .everyApp:
            CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask, callback: scrollTapCallback, userInfo: me)
        case .app(let pid):
            CGEvent.tapCreateForPid(
                pid: pid, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask, callback: scrollTapCallback, userInfo: me)
        }
        guard let port = created else { return }
        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        taps[target] = (port, source)
    }

    private func remove(_ target: ScrollTapTarget) {
        guard let (port, source) = taps.removeValue(forKey: target) else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        CFMachPortInvalidate(port)
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .scrollWheel:
            invertIfNeeded(event)
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            recoverTaps()
        default:
            break
        }
    }

    private func invertIfNeeded(_ event: CGEvent) {
        let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        guard ScrollRule.shouldInvert(ScrollDevice(isContinuous: isContinuous), settings: settings)
        else { return }

        // Read everything first: setting one delta can change the others.
        let delta = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let fixedPointDelta = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        let pointDelta = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)

        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: ScrollRule.inverted(delta))
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -fixedPointDelta)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: ScrollRule.inverted(pointDelta))
    }

    /// The system does not say which tap it switched off, and tells it once per tap: the first
    /// call switches them all on again, and the others have nothing left to do.
    private func recoverTaps() {
        guard taps.values.contains(where: { !CGEvent.tapIsEnabled(tap: $0.port) }) else { return }
        // A disable can mean the permission was revoked: never keep a tap in that state. With
        // control of some apps only, being trusted does not say that the tap is allowed, so
        // it is not switched back on for ever.
        let isTrusted = AppTrust.isTrusted()
        let isTrustedForAll = AppTrust.isTrustedForAllApps() ?? isTrusted
        if isTrustedForAll || (isTrusted && recovery.shouldRecover(now: ProcessInfo.processInfo.systemUptime)) {
            for (port, _) in taps.values where !CGEvent.tapIsEnabled(tap: port) {
                CGEvent.tapEnable(tap: port, enable: true)
            }
        } else {
            retry?.cancel()
            for target in taps.keys {
                remove(target)
            }
            // Shown until the permission, a switch or the allowed apps running change.
            isUnavailable = true
        }
    }
}

private let scrollTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    if let userInfo {
        // The run loop source is on the main run loop, so this runs on the main thread.
        let inverter = Unmanaged<ScrollInverter>.fromOpaque(userInfo).takeUnretainedValue()
        MainActor.assumeIsolated {
            inverter.handle(type: type, event: event)
        }
    }
    return Unmanaged.passUnretained(event)
}
