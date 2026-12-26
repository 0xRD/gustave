import GustaveCore
import SwiftUI

/// The settings window, in Hector's family: warm canvas, cards, a serif title and the mark.
/// Every feature is one switch, and says in a line what it does.
struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var permission: AccessibilityPermission
    @ObservedObject var scrollInverter: ScrollInverter
    @ObservedObject var switcher: WindowSwitcher
    @ObservedObject var plainPaste: PlainPaste
    @ObservedObject var launchAtLogin: LaunchAtLogin
    /// The window never grows past the screen: beyond this, its content scrolls.
    var maxHeight = CGFloat.infinity

    var body: some View {
        ScrollView {
            content
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.surfaceCanvas)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            header
            permissionCard
            featuresCard
                .disabled(!permission.isGranted)
            generalCard
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.top, Spacing.xl + Spacing.md)
        .padding(.bottom, Spacing.xl)
        .frame(width: 460)
    }

    private var header: some View {
        HStack(spacing: Spacing.md) {
            GustaveMark()
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text("Gustave")
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                Text("Hector's neighbour. Windows and scrolling, offline.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var permissionCard: some View {
        Card {
            HStack(alignment: .top, spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(permission.canChooseApps ? "Control of other apps" : "Accessibility")
                        .font(.headline)
                    Text(permissionDetail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Spacing.sm)
                StatusPill(isOK: permission.isGranted, text: permissionStatus)
            }
            if !permission.targets.isEmpty {
                targetList
            }
            if permission.canChooseApps {
                HStack {
                    Spacer()
                    Button("Open Settings") { permission.openSystemSettings() }
                    if permission.scope != .allApps {
                        Button("Allow All Apps") { permission.requestAllApps() }
                    }
                }
            } else if !permission.isGranted {
                HStack {
                    Spacer()
                    Button("Open Settings") { permission.openSystemSettings() }
                    Button("Allow Access") { permission.requestAllApps() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private var permissionStatus: String {
        switch permission.scope {
        case .none: "Needed"
        case .chosenApps: "Chosen apps"
        case .allApps: permission.canChooseApps ? "All apps" : "Allowed"
        }
    }

    private var permissionDetail: String {
        guard permission.canChooseApps else {
            return permission.isGranted
                ? "Gustave can see and arrange windows. It needs nothing else."
                : "Gustave needs it to list windows, invert scrolling and paste. Nothing else is asked for."
        }
        switch permission.scope {
        case .allApps:
            return "Gustave can control every app. To limit it, open Settings, click the info button next to Gustave and turn off control of your entire Mac. Then choose the apps here."
        case .chosenApps:
            return "Gustave lists windows and pastes only in the apps you allow. The Dock window list also needs the Dock."
        case .none:
            return "Allow the apps whose windows Gustave may list, and the Dock for its window list. Nothing else is asked for."
        }
    }

    /// The Dock, then the running apps: macOS asks about one app at a time.
    private var targetList: some View {
        ScrollView {
            VStack(spacing: Spacing.sm) {
                ForEach(permission.targets) { target in
                    HStack {
                        Text(verbatim: target.name)
                            .lineLimit(1)
                        Spacer(minLength: Spacing.sm)
                        if target.isAllowed {
                            Label("Allowed", systemImage: "checkmark")
                                .font(.callout)
                                .foregroundStyle(Color.gustaveOK)
                        } else {
                            Button("Allow") { permission.request(target) }
                                .controlSize(.small)
                                .accessibilityLabel(Text(verbatim: "Allow \(target.name)"))
                        }
                    }
                }
            }
            .padding(.trailing, Spacing.sm)
        }
        .frame(height: 150)
    }

    private var featuresCard: some View {
        Card {
            SettingToggle(
                title: "Window list on Dock hover",
                detail: "Rest the pointer on an app in the Dock to see its windows.",
                isOn: $store.settings.dockListEnabled
            )
            if store.settings.dockListEnabled {
                HStack(spacing: Spacing.sm) {
                    Text("Delay")
                        .font(.callout)
                    Slider(value: $store.settings.dockHoverDelay, in: Settings.dockHoverDelayRange, step: 0.1)
                    Text(verbatim: String(format: "%.1f s", store.settings.dockHoverDelay))
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
                .padding(.leading, Spacing.lg)
            }
            Divider()
            SettingToggle(
                title: "Option+Tab window switcher",
                detail: "Every window, most recent first. A quick press goes back to the last one.",
                isOn: $store.settings.switcherEnabled
            )
            if switcher.isUnavailable {
                Note("Option+Tab is taken by another app.")
            }
            Divider()
            SettingToggle(
                title: "Control+Shift+V pastes plain text",
                detail: "Pastes copied text without its formatting, as on Windows.",
                isOn: $store.settings.plainPasteEnabled
            )
            if store.settings.plainPasteEnabled {
                SettingToggle(
                    title: "Also Command+Shift+V",
                    detail: "Where Control is on a Windows keyboard. Apps lose their own use of it, such as Mail's Paste as Quotation.",
                    isOn: $store.settings.plainPasteCommandShift
                )
                .padding(.leading, Spacing.lg)
            }
            ForEach(plainPaste.unavailable, id: \.self) { shortcut in
                Note("\(shortcut.name) is taken by another app.")
            }
            Divider()
            SettingToggle(
                title: "Invert mouse scrolling",
                detail: "For a wheel mouse.",
                isOn: $store.settings.invertMouseScroll
            )
            SettingToggle(
                title: "Invert trackpad scrolling",
                detail: "For a trackpad or a Magic Mouse.",
                isOn: $store.settings.invertTrackpadScroll
            )
            if scrollInverter.isUnavailable {
                Note(permission.scope == .chosenApps
                     ? "Scroll inversion is unavailable. It may need control of all apps."
                     : "Scroll inversion is unavailable.")
            }
        }
    }

    private var generalCard: some View {
        Card {
            SettingToggle(
                title: "Open at login",
                detail: "Gustave starts quietly when you log in.",
                isOn: Binding(get: { launchAtLogin.isEnabled }, set: { launchAtLogin.set($0) })
            )
            if launchAtLogin.needsApproval {
                HStack {
                    Note("Allow Gustave in System Settings, Login Items.")
                    Spacer()
                    Button("Open Login Items") { launchAtLogin.openLoginItems() }
                }
            }
            if launchAtLogin.failed {
                Note("This could not be changed. Try again from the app in Applications.")
            }
            Divider()
            HStack {
                Text("Offline, no tracking, Accessibility only.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Quit Gustave") { NSApp.terminate(nil) }
            }
        }
    }
}

/// A group of related settings on a card, as in Hector.
private struct Card<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            content()
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surfaceCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.surfaceStroke))
    }
}

private struct SettingToggle: View {
    let title: String
    let detail: String
    let isOn: Binding<Bool>

    /// The text on the left and the switch on the right edge, as in System Settings.
    var body: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Spacing.sm)
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }
}

/// Hector's verdict pill: a colour and a shape, never colour alone.
private struct StatusPill: View {
    let isOK: Bool
    let text: String

    var body: some View {
        Label(text, systemImage: isOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(isOK ? Color.gustaveOK : Color.gustaveWarning)
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, 3)
            .background(isOK ? Color.gustaveOKWash : Color.gustaveWarningWash, in: Capsule())
    }
}

private struct Note: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
