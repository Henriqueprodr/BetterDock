//
//  ModesSettingsView.swift
//  Docky
//
//  Modes & Focus: the mode list and editor, how activity is classified,
//  and notification triage.
//

import AppKit
import SwiftUI

struct ModesSettingsView: View {
    @Bindable private var store = ModeStore.shared
    @Bindable private var router = ClassifierRouter.shared
    @Bindable private var hub = NotificationHub.shared
    @State private var selectedID: String?
    @State private var draft: FocusMode?
    @State private var errorMessage: String?
    @ObservedObject private var permissions = PermissionsService.shared
    @State private var browserAutomation: [String: PermissionStatus] = [:]

    var body: some View {
        Form {
            Section("Modes") {
                Toggle("Use modes", isOn: Binding(get: { store.isEnabled }, set: { store.isEnabled = $0 }))
                Toggle("Enable Focus Mode (off-task alerts & entry wait)", isOn: Binding(
                    get: { store.isFocusModeEnabled },
                    set: { store.isFocusModeEnabled = $0 }
                ))
                Toggle("Start focus timer when clicking active mode", isOn: Binding(
                    get: { store.startsTimerOnModeClick },
                    set: { store.startsTimerOnModeClick = $0 }
                ))
                Picker("Dock switcher display", selection: Binding(
                    get: { store.showsAdjacentModesInSwitcher },
                    set: { store.showsAdjacentModesInSwitcher = $0 }
                )) {
                    Text("Current mode + other modes").tag(true)
                    Text("Current mode only").tag(false)
                }
                Toggle("Shortcuts: ⌃⌥1–9 switch mode", isOn: Binding(get: { ModeHotKeyService.shared.isEnabled }, set: { ModeHotKeyService.shared.isEnabled = $0 }))
                Text("Modes organize which apps appear on your dock. Turn Focus Mode on when you want active off-task drift nudges and entry waits (such as the 30s Social countdown). Switch from the Modes widget on the dock, the divider menu, or ⌃⌥1–9.")
                    .font(.callout).foregroundStyle(.secondary)

                ForEach(store.modes) { mode in
                    HStack {
                        Image(systemName: mode.resolvedSymbol)
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color(hex: mode.color) ?? .accentColor))
                        VStack(alignment: .leading) {
                            Text(mode.name)
                            Text(modeSummary(mode)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if store.activeModeID == mode.id {
                            Text("Active").font(.caption).foregroundStyle(.green)
                        } else {
                            Button("Switch") { store.requestSwitch(to: mode.id, source: .user, bypassFriction: true) }
                        }
                        Button("Edit") {
                            selectedID = mode.id
                            draft = mode
                        }
                    }
                }
                if !store.loadErrors.isEmpty {
                    ForEach(store.loadErrors, id: \.self) { Text($0).font(.caption).foregroundStyle(.red) }
                }
                HStack {
                    Button("New Mode") {
                        draft = FocusMode(id: "", name: "New Mode", symbol: "circle.fill", color: "#5E81F4", order: (store.modes.compactMap(\.order).max() ?? 0) + 10)
                        selectedID = nil
                    }
                    Button("Ask Claude…") { ModeCommandBar.shared.show() }
                    Spacer()
                    Button("Reveal Mode Files") {
                        NSWorkspace.shared.activateFileViewerSelecting([ModeStore.directoryURL])
                    }
                }
            }

            if let binding = Binding($draft) {
                Section(selectedID == nil ? "New Mode" : "Edit \(binding.wrappedValue.name)") {
                    ModeEditor(mode: binding)
                    if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
                    HStack {
                        if let selectedID {
                            Button("Delete", role: .destructive) {
                                try? store.delete(id: selectedID)
                                draft = nil
                                self.selectedID = nil
                            }
                        }
                        Spacer()
                        Button("Cancel") { draft = nil }
                        Button("Save") { save() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }

            Section("Permissions") {
                permissionRow(
                    "Accessibility",
                    detail: "Reads the focused window's title to tell a draft from a feed",
                    granted: permissions.status(for: .accessibility) == .granted
                ) { permissions.openSystemSettings(for: .accessibility) }
                permissionRow(
                    "Full Disk Access",
                    detail: "Reads Notification Center so modes can hold and tag notifications",
                    granted: permissions.status(for: .userFolders) == .granted
                ) { permissions.openSystemSettings(for: .userFolders) }
                ForEach(installedBrowsers, id: \.bundle) { browser in
                    permissionRow(
                        "Automation (\(browser.name))",
                        detail: "Reads the current tab's website, so youtube.com and docs.google.com count differently",
                        granted: browserAutomation[browser.bundle] == .granted
                    ) { requestBrowserAutomation(browser.bundle) }
                }
                Text("This build is a separate app from upstream BetterDock, so macOS asks again. Rows update by themselves once granted.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Activity") {
                Toggle("Watch what I'm doing to detect drift (requires Focus Mode)", isOn: boolDefault(ActivityEngine.enabledKey, default: true))
                    .disabled(!store.isFocusModeEnabled)
                    .onChange(of: UserDefaults.standard.bool(forKey: ActivityEngine.enabledKey)) { _ in
                        ActivityEngine.shared.refreshMonitoringState()
                    }
                Toggle("Read the current browser tab's website", isOn: boolDefault(ActivityEngine.readsBrowserURLsKey, default: true))
                    .disabled(!store.isFocusModeEnabled)
                Text("Each browser asks once for Automation permission. Nothing leaves your Mac: classification runs on-device.")
                    .font(.caption).foregroundStyle(.secondary)
                if let verdict = ActivityEngine.shared.latestVerdict, let snapshot = ActivityEngine.shared.latestSnapshot {
                    LabeledContent("Right now") {
                        Text("\(snapshot.host ?? snapshot.appName) → \(verdict.modeID ?? "no mode") · \(verdict.onTask.map { $0 ? "on task" : "off task" } ?? "neutral") · \(verdict.tier.rawValue)")
                            .font(.caption)
                    }
                }
            }

            Section("Classifier") {
                Picker("Order", selection: Binding(get: { router.strategy }, set: { router.strategy = $0 })) {
                    ForEach(ClassifierRouter.Strategy.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent("Rules") { Text("Always on").foregroundStyle(.secondary) }
                LabeledContent("Apple Intelligence") {
                    availabilityText(router.availability[.foundationModels], unavailable: router.foundationUnavailableReason ?? "Unavailable")
                }
                LabeledContent("Claude (your subscription)") {
                    availabilityText(router.availability[.claude], unavailable: "Sign in to Claude in Settings → Claude")
                }
                Button("Check Again") { Task { await router.refreshAvailability() } }
                Text("Rules decide most events from your mode files in microseconds. Ambiguous ones go to Apple's on-device model, and only if it can't answer to Claude with your subscription (at most 6 a minute, and each app/site/title is remembered). Claude sees the app name, window title and website, never notification text. Pick the \"never leaves the Mac\" order to turn Claude off here.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Notifications") {
                Toggle("Triage notifications by mode", isOn: Binding(get: { hub.isEnabled }, set: { hub.isEnabled = $0 }))
                switch hub.readerState {
                case .running:
                    Label("Reading notifications", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .needsFullDiskAccess:
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Needs Full Disk Access to read other apps' notifications", systemImage: "lock.fill").foregroundStyle(.orange)
                        HStack {
                            Button("Open Full Disk Access Settings") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                            }
                            Button("Check Again") { hub.retry() }
                        }
                    }
                case let .unavailable(message):
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                case .idle:
                    Text("Off").foregroundStyle(.secondary)
                }
                LabeledContent("Held now") { Text("\(hub.held.count)") }
                HStack {
                    Button("Clear Held") { hub.dismissAll() }.disabled(hub.held.isEmpty)
                }
                Text("macOS still shows its own banners. To silence them while a mode holds notifications, add a Shortcuts action that turns on a Focus to the mode's \"onEnter\" list.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await router.refreshAvailability() }
        .task {
            // Permission grants happen in System Settings; reflect them live.
            while !Task.isCancelled {
                permissions.refresh()
                refreshBrowserAutomation()
                if case .needsFullDiskAccess = hub.readerState, permissions.status(for: .userFolders) == .granted {
                    hub.retry()
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    // MARK: Permissions

    private var installedBrowsers: [(bundle: String, name: String)] {
        ActivityEngine.browsers
            .filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.key) != nil }
            .map { (bundle: $0.key, name: $0.value) }
            .sorted { $0.name < $1.name }
    }

    private func permissionRow(_ title: String, detail: String, granted: Bool, grant: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(granted ? .green : .orange)
            VStack(alignment: .leading) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted { Button("Grant…", action: grant) }
        }
    }

    private func refreshBrowserAutomation() {
        for browser in installedBrowsers {
            browserAutomation[browser.bundle] = Self.automationStatus(bundle: browser.bundle, ask: false)
        }
    }

    /// Asking needs the browser running; macOS shows its own prompt.
    private func requestBrowserAutomation(_ bundle: String) {
        if NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        }
        Task.detached {
            try? await Task.sleep(for: .seconds(1))
            let status = Self.automationStatus(bundle: bundle, ask: true)
            if status == .denied {
                await MainActor.run {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                }
            }
        }
    }

    nonisolated private static func automationStatus(bundle: String, ask: Bool) -> PermissionStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundle)
        guard let desc = target.aeDesc else { return .notDetermined }
        let result = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask)
        switch result {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .notDetermined
        }
    }

    private func modeSummary(_ mode: FocusMode) -> String {
        var parts: [String] = []
        if let dock = mode.apps?.dock, !dock.isEmpty { parts.append("\(dock.count) dock apps") }
        if let policy = mode.notifications?.default { parts.append("notifications: \(policy.rawValue)") }
        if mode.hasDriftDetection { parts.append("drift after \(Int(mode.drift?.graceSeconds ?? 0))s") }
        if mode.resolvedFrictionSeconds > 0 { parts.append("\(Int(mode.resolvedFrictionSeconds))s entry wait") }
        return parts.joined(separator: " · ")
    }

    private func save() {
        guard let draft else { return }
        do {
            var mode = draft
            if mode.id.isEmpty { mode.id = FocusMode.slug(from: mode.name) }
            if let selectedID, selectedID != mode.id { try? store.delete(id: selectedID) }
            try store.save(mode)
            self.draft = nil
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @ViewBuilder
    private func availabilityText(_ value: Bool?, unavailable: String) -> some View {
        switch value {
        case .some(true): Text("Available").foregroundStyle(.green)
        case .some(false): Text(unavailable).foregroundStyle(.secondary)
        case .none: Text("Checking…").foregroundStyle(.secondary)
        }
    }

    private func boolDefault(_ key: String, default value: Bool) -> Binding<Bool> {
        Binding(
            get: { UserDefaults.standard.object(forKey: key) as? Bool ?? value },
            set: { UserDefaults.standard.set($0, forKey: key) }
        )
    }
}

/// Form for the common mode fields. Everything else is in the JSON file.
private struct ModeEditor: View {
    @Binding var mode: FocusMode

    var body: some View {
        TextField("Name", text: $mode.name)
        TextField("SF Symbol", text: optional(\.symbol, default: "circle.fill"))
        ColorPicker("Color", selection: Binding(
            get: { Color(hex: mode.color) ?? .accentColor },
            set: { color in
                if let dock = DockColor(nsColor: NSColor(color)) { mode.color = SettingsRegistry.hex(dock) }
            }
        ), supportsOpacity: false)
        TextField("What this mode is for (helps the classifier)", text: optional(\.classifierHint, default: ""), axis: .vertical)
            .lineLimit(2...4)

        listField("Dock apps (bundle ids, https:// URLs or folder:<name>, one per line)", \.dock)
        listField("On-task apps & sites (bundle ids or web:host)", \.focus)
        listField("Distractions (bundle ids or web:host)", \.distracting)

        Picker("Notifications", selection: Binding(
            get: { mode.notifications?.default ?? .allow },
            set: { value in
                var policy = mode.notifications ?? .init()
                policy.default = value
                mode.notifications = policy
            }
        )) {
            Text("Allow").tag(FocusMode.NotificationPolicy.Disposition.allow)
            Text("Hold").tag(FocusMode.NotificationPolicy.Disposition.hold)
            Text("Hold & summarize").tag(FocusMode.NotificationPolicy.Disposition.summarize)
        }
        Toggle("Let time-sensitive messages through", isOn: breakthrough(.timeSensitive))
        Toggle("Let VIP senders through", isOn: breakthrough(.vip))
        TextField("VIP senders (comma-separated)", text: Binding(
            get: { (mode.notifications?.allowSenders ?? []).joined(separator: ", ") },
            set: { text in
                var policy = mode.notifications ?? .init()
                policy.allowSenders = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                mode.notifications = policy
            }
        ))

        Picker("When I drift", selection: Binding(
            get: { mode.drift?.action ?? FocusMode.DriftPolicy.Action.none },
            set: { action in
                var drift = mode.drift ?? .init(graceSeconds: 90)
                drift.action = action
                mode.drift = drift
            }
        )) {
            Text("Do nothing").tag(FocusMode.DriftPolicy.Action.none)
            Text("Nudge me").tag(FocusMode.DriftPolicy.Action.nudge)
            Text("Count down, then hide the app").tag(FocusMode.DriftPolicy.Action.countdown)
            Text("Hide the app").tag(FocusMode.DriftPolicy.Action.hideApp)
            Text("Switch to the matching mode").tag(FocusMode.DriftPolicy.Action.switchMode)
        }
        Stepper("Drift after \(Int(mode.drift?.graceSeconds ?? 90)) s", value: Binding(
            get: { mode.drift?.graceSeconds ?? 90 },
            set: { value in
                var drift = mode.drift ?? .init(action: .nudge)
                drift.graceSeconds = value
                mode.drift = drift
            }
        ), in: 10...1800, step: 10)

        Stepper("Entry wait: \(Int(mode.entryFriction?.seconds ?? 0)) s", value: Binding(
            get: { mode.entryFriction?.seconds ?? 0 },
            set: { value in
                var friction = mode.entryFriction ?? .init(when: .leavingFocusMode)
                friction.seconds = value
                mode.entryFriction = value > 0 ? friction : nil
            }
        ), in: 0...300, step: 5)
        if (mode.entryFriction?.seconds ?? 0) > 0 {
            Picker("Wait applies", selection: Binding(
                get: { mode.entryFriction?.when ?? .always },
                set: { mode.entryFriction?.when = $0 }
            )) {
                Text("Always").tag(FocusMode.EntryFriction.When.always)
                Text("When leaving a focus mode").tag(FocusMode.EntryFriction.When.leavingFocusMode)
                Text("During a focus session").tag(FocusMode.EntryFriction.When.duringFocusSession)
            }
        }
        Stepper("Focus session: \(Int(mode.focusTimer?.defaultMinutes ?? 50)) min", value: Binding(
            get: { mode.focusTimer?.defaultMinutes ?? 50 },
            set: { value in
                var timer = mode.focusTimer ?? .init()
                timer.defaultMinutes = value
                mode.focusTimer = timer
            }
        ), in: 5...240, step: 5)
        TextField("Auto-switch on a schedule (e.g. mon-fri 09:00-12:00)", text: Binding(
            get: { (mode.autoActivate?.schedule ?? []).joined(separator: "; ") },
            set: { text in
                var auto = mode.autoActivate ?? .init()
                auto.schedule = text.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                mode.autoActivate = auto
            }
        ))
    }

    private func optional(_ keyPath: WritableKeyPath<FocusMode, String?>, default value: String) -> Binding<String> {
        Binding(get: { mode[keyPath: keyPath] ?? value }, set: { mode[keyPath: keyPath] = $0.isEmpty ? nil : $0 })
    }

    private func listField(_ title: String, _ keyPath: WritableKeyPath<FocusMode.Apps, [String]?>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextEditor(text: Binding(
                get: { (mode.apps?[keyPath: keyPath] ?? []).joined(separator: "\n") },
                set: { text in
                    var apps = mode.apps ?? .init()
                    let items = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    apps[keyPath: keyPath] = items.isEmpty ? nil : items
                    mode.apps = apps
                }
            ))
            .font(.system(.caption, design: .monospaced))
            .frame(height: 70)
        }
    }

    private func breakthrough(_ value: FocusMode.NotificationPolicy.Breakthrough) -> Binding<Bool> {
        Binding(
            get: { mode.notifications?.breakthrough?.contains(value) ?? false },
            set: { on in
                var policy = mode.notifications ?? .init()
                var list = policy.breakthrough ?? []
                list.removeAll { $0 == value }
                if on { list.append(value) }
                policy.breakthrough = list
                mode.notifications = policy
            }
        )
    }
}
