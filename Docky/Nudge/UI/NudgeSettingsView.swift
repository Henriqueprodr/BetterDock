//
//  NudgeSettingsView.swift
//  Docky
//
//  Settings → Nudge: the Google account, alerts above the dock, which
//  Google calendars remind you, task nags, and the optional task panel.
//

import AppKit
import SwiftUI

struct NudgeSettingsView: View {
    private var bridge: NudgeBridge { .shared }
    @State private var showsOwnClient = false

    var body: some View {
        Form {
            if bridge.isStandaloneNudgeRunning {
                standaloneNudgeSection
            }
            accountSection
            if let engine = bridge.engine {
                alertsSection(engine)
                if bridge.isConnected {
                    calendarSection(engine)
                }
                tasksSection(engine)
                taskPanelSection(engine)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Account

    private var standaloneNudgeSection: some View {
        Section {
            Label("The Nudge app is also running, so alerts will show twice.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Button("Quit Nudge") { bridge.quitStandaloneNudge() }
        }
    }

    private var accountSection: some View {
        Section("Google") {
            Text("Google Calendar reminders, Google Tasks and Nudge's task nags, inside the dock. Add the Up Next and Tasks widgets from the dock editor; alerts appear next to the dock.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if bridge.isConnected {
                LabeledContent("Signed in") {
                    Text(bridge.accountEmail ?? "Google account")
                }
                if let since = bridge.signedInSince {
                    LabeledContent("Since") {
                        Text(since.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                    }
                }
                if bridge.needsCalendarAccess {
                    Button(bridge.isSigningIn ? "Waiting for the browser…" : "Add Google Calendar Access") { bridge.signIn() }
                        .disabled(bridge.isSigningIn)
                }
                HStack {
                    Button("Refresh") { bridge.refresh() }
                    Button("Sign Out", role: .destructive) { bridge.signOut() }
                }
            } else {
                Button(bridge.isSigningIn ? "Waiting for the browser…" : "Sign in with Google") { bridge.signIn() }
                    .disabled(bridge.isSigningIn || !bridge.isOAuthClientConfigured)
                if !bridge.isOAuthClientConfigured {
                    Text("No Google OAuth client is set up. Import one below.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            LabeledContent("Google Calendar") {
                Text(bridge.calendarStatus).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
            }
            LabeledContent("Google Tasks") {
                Text(bridge.tasksStatus).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
            }
            if let message = bridge.actionMessage {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            if let message = bridge.engine?.persistenceStatusMessage {
                Text(message).font(.caption).foregroundStyle(.orange)
            }

            DisclosureGroup("Use your own Google OAuth client", isExpanded: $showsOwnClient) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Create a Desktop app OAuth client in Google Cloud with the Calendar and Tasks APIs enabled, download its JSON and import it here. It replaces the client built into BetterDock.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let source = bridge.oauthClientSource {
                        Text("In use: \(source.label)").font(.caption)
                    }
                    HStack {
                        Button("Import OAuth Client JSON…") { bridge.importOAuthClient() }
                        if bridge.hasImportedOAuthClient {
                            Button("Remove Imported Client", role: .destructive) { bridge.removeImportedOAuthClient() }
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    // MARK: Alerts

    private func alertsSection(_ engine: NudgeEngine) -> some View {
        let settings = engine.presentationSettings
        return Section("Alerts") {
            Picker("Alerts stay", selection: Binding(
                get: { settings.remindersPersistUntilAction },
                set: { value in engine.updatePresentationSettings { $0.remindersPersistUntilAction = value } }
            )) {
                Text("For a few seconds").tag(false)
                Text("Until I act").tag(true)
            }

            if !settings.remindersPersistUntilAction {
                LabeledContent("Show for") {
                    Stepper(
                        "\(settings.reminderDuration.seconds) seconds",
                        value: Binding(
                            get: { settings.reminderDuration.seconds },
                            set: { value in engine.updatePresentationSettings { $0.reminderDuration = ReminderPresentationDuration(seconds: value) } }
                        ),
                        in: ReminderPresentationDuration.allowedSeconds
                    )
                }
            }

            Picker("Sound", selection: Binding(
                get: { settings.reminderSound },
                set: { value in engine.updatePresentationSettings { $0.reminderSound = value } }
            )) {
                ForEach(ReminderSound.allCases) { sound in
                    Text(sound.label).tag(sound)
                }
            }

            Toggle("Show on every Space", isOn: Binding(
                get: { settings.remindersJoinAllSpaces },
                set: { value in engine.updatePresentationSettings { $0.remindersJoinAllSpaces = value } }
            ))
            Toggle("Show over full-screen apps", isOn: Binding(
                get: { settings.reminderOverFullScreen },
                set: { value in engine.updatePresentationSettings { $0.reminderOverFullScreen = value } }
            ))
            Toggle("Use Notification Center when the dock can't show an alert", isOn: Binding(
                get: { engine.calendarSync.usesNotificationFallback },
                set: { value in Task { await engine.calendarSync.setUsesNotificationFallback(value) } }
            ))

            Text("During a focus mode that holds notifications, alerts wait behind its badge unless the mode lets reminders break through.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button("Show Test Alert") { bridge.showTestAlert() }
        }
    }

    // MARK: Calendar

    private func calendarSection(_ engine: NudgeEngine) -> some View {
        let calendarSync = engine.calendarSync
        return Section("Google Calendar") {
            if calendarSync.calendars.isEmpty {
                Text("No calendars yet.").foregroundStyle(.secondary)
            }
            ForEach(calendarSync.calendars) { calendar in
                Toggle(isOn: Binding(
                    get: { calendarSync.selectedCalendarIdentifiers.contains(calendar.id) },
                    set: { bridge.setCalendar(calendar.id, isSelected: $0) }
                )) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color(nsColor: NSColor.fromNudgeHex(calendar.backgroundColorHex) ?? .systemBlue))
                            .frame(width: 10, height: 10)
                        Text(calendar.title)
                    }
                }
            }
            Text("Alerts follow each event's Google Calendar notifications (the popup ones).")
                .font(.caption)
                .foregroundStyle(.secondary)

            refreshIntervalPicker(
                minutes: Int(calendarSync.periodicInterval / 60),
                set: { calendarSync.setPeriodicRefreshInterval(PeriodicRefreshInterval(minutes: $0)) }
            )
            HStack {
                Button("Refresh Calendar") { calendarSync.requestRefresh(.manual) }
                    .disabled(calendarSync.isRefreshing)
                Text(calendarSync.metadata.freshnessSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Tasks

    private func tasksSection(_ engine: NudgeEngine) -> some View {
        let tasksSync = engine.tasksSync
        let nags = engine.taskNags
        let nag = nags.settings
        func update(_ change: @escaping (inout TaskNagSettings) -> Void) {
            var copy = nags.settings
            change(&copy)
            nags.updateSettings(copy.validated)
        }
        return Section("Google Tasks") {
            if bridge.isConnected {
                refreshIntervalPicker(
                    minutes: Int(tasksSync.periodicInterval / 60),
                    set: { tasksSync.setPeriodicRefreshInterval(PeriodicRefreshInterval(minutes: $0)) }
                )
                HStack {
                    Button("Refresh Tasks") { tasksSync.requestRefresh(.manual) }
                        .disabled(tasksSync.isRefreshing)
                    Text(tasksSync.metadata.freshnessSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle("Nag me about unfinished tasks", isOn: Binding(
                get: { nag.isEnabled },
                set: { value in update { $0.isEnabled = value } }
            ))
            if nag.isEnabled {
                Toggle("Include tasks without a due date", isOn: Binding(
                    get: { nag.includesUndatedTasks },
                    set: { value in update { $0.includesUndatedTasks = value } }
                ))
                LabeledContent("Quiet hours") {
                    HStack(spacing: 6) {
                        hourPicker(nag.quietHoursStartHour) { value in update { $0.quietHoursStartHour = value } }
                        Text("to")
                        hourPicker(nag.quietHoursEndHour) { value in update { $0.quietHoursEndHour = value } }
                    }
                }
                LabeledContent("At most") {
                    Stepper(
                        "\(nag.dailyLimit) nags a day",
                        value: Binding(get: { nag.dailyLimit }, set: { value in update { $0.dailyLimit = value } }),
                        in: TaskNagSettings.dailyLimitRange
                    )
                }
                LabeledContent("At least") {
                    Stepper(
                        "\(nag.minimumGapMinutes) minutes apart",
                        value: Binding(get: { nag.minimumGapMinutes }, set: { value in update { $0.minimumGapMinutes = value } }),
                        in: TaskNagSettings.minimumGapRange,
                        step: 15
                    )
                }
                Text(nextNagText(nags))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("Nags pick up speed as a task gets later; high-priority tasks are nagged sooner. Set a task's priority from the Tasks widget or panel.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func nextNagText(_ nags: TaskNagCoordinator) -> String {
        guard let next = nags.nextNagDate else {
            return nags.outstandingTaskCount == 0 ? "Nothing to nag about." : "No nag scheduled right now."
        }
        return "Next nag: \(next.formatted(date: .abbreviated, time: .shortened))"
    }

    // MARK: Task panel

    private func taskPanelSection(_ engine: NudgeEngine) -> some View {
        let store = engine.taskStore
        let state = store.state
        let panel = NudgeTaskPanelController.shared
        let settings = engine.presentationSettings
        return Section("Task Panel") {
            Toggle("Show a floating task panel", isOn: Binding(
                get: { state.isEnabled },
                set: { $0 ? panel.show() : panel.hide() }
            ))
            if state.isEnabled {
                Picker("Placement", selection: Binding(
                    get: { state.placementMode },
                    set: { panel.setPlacementMode($0) }
                )) {
                    Text("Fixed corner").tag(TaskPanelState.PlacementMode.anchored)
                    Text("Free (drag it)").tag(TaskPanelState.PlacementMode.custom)
                }
                if state.placementMode == .anchored {
                    Picker("Corner", selection: Binding(get: { state.corner }, set: { panel.setCorner($0) })) {
                        ForEach(ScreenCorner.allCases, id: \.self) { corner in
                            Text(corner.rawValue).tag(corner)
                        }
                    }
                }
                Picker("Display", selection: Binding(
                    get: { state.screenIdentifier ?? "" },
                    set: { panel.setScreenIdentifier($0.isEmpty ? nil : $0) }
                )) {
                    Text("Main display").tag("")
                    ForEach(panel.availableScreens) { screen in
                        Text(screen.name).tag(screen.id)
                    }
                }
                Picker("Size", selection: Binding(get: { state.displayMode }, set: { panel.setDisplayMode($0) })) {
                    Text("Compact").tag(TaskPanelState.DisplayMode.compact)
                    Text("Expanded").tag(TaskPanelState.DisplayMode.expanded)
                }
                LabeledContent("Opacity") {
                    Slider(value: Binding(get: { state.opacity }, set: { panel.setOpacity($0) }), in: 0.65...1)
                        .frame(width: 180)
                }
                Toggle("Show on every Space", isOn: Binding(
                    get: { settings.taskPanelJoinsAllSpaces },
                    set: { value in
                        engine.updatePresentationSettings { $0.taskPanelJoinsAllSpaces = value }
                        panel.applyCollectionBehavior()
                    }
                ))
                Toggle("Show over full-screen apps", isOn: Binding(
                    get: { settings.taskPanelOverFullScreen },
                    set: { value in
                        engine.updatePresentationSettings { $0.taskPanelOverFullScreen = value }
                        panel.applyCollectionBehavior()
                    }
                ))
                Button("Reset Position") { panel.resetPosition() }
            }
        }
    }

    // MARK: Helpers

    private func refreshIntervalPicker(minutes: Int, set: @escaping (Int) -> Void) -> some View {
        let options = [5, 10, 15, 30, 60]
        return Picker("Check every", selection: Binding(get: { minutes }, set: set)) {
            ForEach(Array(Set(options + [minutes])).sorted(), id: \.self) { value in
                Text("\(value) minutes").tag(value)
            }
        }
    }

    private func hourPicker(_ hour: Int, set: @escaping (Int) -> Void) -> some View {
        Picker("", selection: Binding(get: { hour }, set: set)) {
            ForEach(0..<24, id: \.self) { value in
                Text(hourLabel(value)).tag(value)
            }
        }
        .labelsHidden()
        .fixedSize()
    }

    private func hourLabel(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}
