//
//  NudgeBridge.swift
//  Docky
//
//  Docky's view of Nudge: Google sign-in, Google Calendar events, Google
//  Tasks, and the dock-anchored alerts. Widgets, Settings and the task panel
//  read this; it owns the NudgeEngine (see NudgeEngine.swift and Nudge/Core).
//

import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

@Observable
final class NudgeBridge {
    static let shared = NudgeBridge()

    private(set) var engine: NudgeEngine?
    /// Upcoming events from the selected Google calendars, soonest first.
    private(set) var upcomingEvents: [GoogleCalendarEventSnapshot] = []
    /// Status line for the last OAuth-client import or account action.
    private(set) var actionMessage: String?

    private init() {}

    func start() {
        guard engine == nil else { return }
        let engine = NudgeEngine()
        engine.onCacheChange = { [weak self] in self?.reloadEvents() }
        engine.onLifecycleRecovery = { [weak self] in
            self?.reloadEvents()
            NudgeTaskPanelController.shared.recoverAfterLifecycleChange()
        }
        self.engine = engine
        engine.start()
        reloadEvents()
        NudgeTaskPanelController.shared.restoreIfEnabled()
    }

    func stop() {
        engine?.stop()
    }

    // MARK: Account

    var isConnected: Bool { engine?.isSignedIn ?? false }
    var isSigningIn: Bool { engine?.isAuthenticating ?? false }
    var isOAuthClientConfigured: Bool { engine?.tasksSync.isOAuthClientConfigured ?? false }
    var needsCalendarAccess: Bool { engine?.calendarSync.needsScopeUpgrade ?? false }
    var signedInSince: Date? { engine?.tasksSync.signedInSince }
    var oauthClientSource: GoogleOAuthClientConfigurationSource? { engine?.oauthConfiguration.source }
    var hasImportedOAuthClient: Bool { engine?.oauthConfiguration.hasImportedConfiguration ?? false }

    /// The Google account, read from the primary calendar's id (its email).
    var accountEmail: String? {
        engine?.calendarSync.calendars.first(where: \.isPrimary)?.id
    }

    var calendarStatus: String { engine?.calendarSync.statusMessage ?? "" }
    var tasksStatus: String { engine?.tasksSync.authenticationStatusMessage ?? "" }
    var calendarFreshness: String { engine?.calendarSync.metadata.freshnessSummary ?? "" }
    var tasksFreshness: String { engine?.tasksSync.metadata.freshnessSummary ?? "" }

    func signIn() {
        guard let engine else { return }
        actionMessage = nil
        Task { await engine.signIn() }
    }

    func signOut() {
        engine?.signOut()
    }

    func refresh() {
        engine?.refresh()
    }

    /// Imports a Google "Desktop app" OAuth client JSON and uses it instead of
    /// the one built into Docky.
    func importOAuthClient() {
        guard let engine else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = "Choose the OAuth client JSON downloaded from Google Cloud (Desktop app)."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try engine.oauthConfiguration.importConfiguration(from: url)
            engine.clientConfigurationDidChange()
            actionMessage = "Imported. Sign in with Google to use this client."
        } catch let error as GoogleOAuthClientConfigurationError {
            actionMessage = error.userMessage
        } catch {
            actionMessage = "That file could not be imported."
        }
    }

    func removeImportedOAuthClient() {
        guard let engine else { return }
        do {
            try engine.oauthConfiguration.removeImportedConfiguration()
            engine.clientConfigurationDidChange()
            actionMessage = nil
        } catch {
            actionMessage = "The imported client could not be removed from the Keychain."
        }
    }

    // MARK: Calendar

    var calendars: [CalendarDescriptor] { engine?.calendarSync.calendars ?? [] }
    var selectedCalendarIDs: Set<String> { engine?.calendarSync.selectedCalendarIdentifiers ?? [] }

    func setCalendar(_ id: String, isSelected: Bool) {
        guard let engine else { return }
        Task {
            await engine.calendarSync.setCalendar(id, isSelected: isSelected)
            reloadEvents()
        }
    }

    var nextEvent: GoogleCalendarEventSnapshot? {
        let now = Date()
        return upcomingEvents.first { !$0.isAllDay && $0.endDate > now }
            ?? upcomingEvents.first { Calendar.current.isDateInToday($0.startDate) }
    }

    func calendarColorHex(for calendarID: String) -> String? {
        calendars.first { $0.id == calendarID }?.backgroundColorHex
    }

    private func reloadEvents() {
        guard let engine else { return }
        let now = Date()
        let horizon = now.addingTimeInterval(30 * 24 * 60 * 60)
        let selected = engine.calendarSync.selectedCalendarIdentifiers
        upcomingEvents = engine.calendarEvents
            .filter { selected.contains($0.calendarIdentifier) && $0.endDate > now && $0.startDate < horizon }
            .sorted { ($0.startDate, $0.title) < ($1.startDate, $1.title) }
    }

    // MARK: Tasks

    var taskLists: [TaskList] { engine?.taskStore.taskLists ?? [] }
    var priorityPalette: TaskPriorityPalette { engine?.taskStore.state.priorityPalette ?? .defaultValue }
    var taskActionError: String? { engine?.taskActions.errorMessage }

    func tasks(inList listID: String? = nil) -> [TaskItem] {
        engine?.taskStore.visibleTasks(inList: listID) ?? []
    }

    func isCompleting(_ task: TaskItem) -> Bool {
        engine?.taskStore.isCompleting(task) ?? false
    }

    func complete(_ task: TaskItem) {
        guard let store = engine?.taskStore else { return }
        Task { await store.complete(task) }
    }

    func open(_ task: TaskItem) {
        engine?.taskStore.open(task)
    }

    func snooze(_ task: TaskItem, for interval: TimeInterval) {
        engine?.taskStore.snooze(task, for: interval)
    }

    /// Hides the task until 9:00 tomorrow.
    func snoozeUntilTomorrow(_ task: TaskItem) {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date()
        let nineAM = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
        snooze(task, for: nineAM.timeIntervalSinceNow)
    }

    func setPriority(_ priority: TaskPriority, for task: TaskItem) {
        engine?.taskStore.setPriority(priority, for: task)
    }

    func setTimeOverride(_ task: TaskItem, hour: Int?, minute: Int?) {
        engine?.taskStore.setTimeOverride(task, hour: hour, minute: minute)
    }

    func priorityColorHex(for priority: TaskPriority) -> String? {
        priorityPalette.colorHex(for: priority)
    }

    // MARK: Alerts

    func showTestAlert() {
        engine?.showTestAlert()
    }

    /// Bundle ids of the standalone Nudge app (github.com/Henriqueprodr/Nudge),
    /// current and pre-release.
    private static let standaloneNudgeBundleIdentifiers = ["io.github.henriqueprodr.nudge", "com.local.Nudge"]

    private var standaloneNudgeApps: [NSRunningApplication] {
        Self.standaloneNudgeBundleIdentifiers.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
    }

    /// Whether the standalone Nudge app is also running (its alerts would double up).
    var isStandaloneNudgeRunning: Bool {
        !standaloneNudgeApps.isEmpty
    }

    func quitStandaloneNudge() {
        standaloneNudgeApps.forEach { $0.terminate() }
    }
}
