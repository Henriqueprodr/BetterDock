//
//  NudgeEngine.swift
//  Docky
//
//  Builds Nudge's engine (Google OAuth, Calendar and Tasks sync, the reminder
//  scheduler and the task-nag policy, ported into Nudge/Core) and plugs
//  Docky's own surfaces into it: the dock-anchored alert card, the dock
//  widgets and the optional task panel. Construction order follows Nudge's
//  AppDelegate.
//

import AppKit
import Foundation
import Observation

@Observable
final class NudgeEngine {
    let persistenceStatusMessage: String?
    let oauthConfiguration: GoogleOAuthClientConfigurationManager
    let calendarSync: GoogleCalendarSyncCoordinator
    let tasksSync: GoogleTasksSyncCoordinator
    let taskActions: GoogleTasksActionCoordinator
    let taskNags: TaskNagCoordinator
    let taskStore: TaskPanelStore
    let reminderSurface: DockReminderPresenter
    let notificationFallback: ReminderNotificationFallback

    private let container: LocalRepositoryContainer
    private let presentation: ReminderPresentationCoordinator
    private let presentationSettingsRepository: UserDefaultsPresentationSettingsRepository
    private let actionRouter: ReminderActionRouter
    @ObservationIgnored private let calendarRelay = CalendarReminderRelay()
    @ObservationIgnored private var lifecycle: ApplicationLifecycleCoordinator?
    private(set) var presentationSettings: PresentationSettings
    private var testSampleIndex = 0

    /// Called whenever cached Calendar events or Tasks change.
    @ObservationIgnored var onCacheChange: (() -> Void)?
    /// Called after lifecycle recovery (wake, display change) so the task panel can re-place itself.
    @ObservationIgnored var onLifecycleRecovery: (() -> Void)?

    init() {
        let openResult = LocalRepositoryContainer.openRecovering(
            storeURL: LocalRepositoryContainer.defaultStoreURL
        )
        container = openResult.container
        persistenceStatusMessage = openResult.recoveryStatus.message

        let defaults = UserDefaults.standard
        let fallback = ReminderNotificationFallback()
        notificationFallback = fallback
        let soundPlayer = SystemReminderSoundPlayer()
        let transport = URLSessionHTTPTransport()
        let browser = SystemBrowserOpener()
        presentationSettingsRepository = UserDefaultsPresentationSettingsRepository(
            userDefaults: defaults, key: "nudge.presentationSettings"
        )
        presentationSettings = presentationSettingsRepository.fetchSettings() ?? .defaultValue
        let oauthConfiguration = GoogleOAuthClientConfigurationManager(
            store: KeychainGoogleOAuthClientConfigurationStore()
        )
        self.oauthConfiguration = oauthConfiguration

        // Alerts
        let surface = DockReminderPresenter()
        reminderSurface = surface
        let presentation = ReminderPresentationCoordinator(
            scheduler: ReminderScheduler(repository: container.reminderDeliveryRepository),
            windowController: surface,
            wakeTimer: ReminderWakeTimer(),
            sourceOpener: ReminderSourceOpener(browserOpener: browser),
            notificationFallback: fallback,
            soundPlayer: soundPlayer
        )
        self.presentation = presentation

        // Tasks panel/widget data and nags
        let taskStore = TaskPanelStore(
            taskRepository: container.taskRepository,
            stateRepository: container.taskPanelStateRepository,
            syncMetadataRepository: container.syncMetadataRepository
        )
        self.taskStore = taskStore
        let taskNags = TaskNagCoordinator(
            taskRepository: container.taskRepository,
            historyRepository: FileTaskNagHistoryRepository(
                fileURL: NudgeStorage.directoryURL.appendingPathComponent("TaskNagHistory.json")
            ),
            settingsRepository: UserDefaultsTaskNagSettingsRepository(
                userDefaults: defaults, key: "nudge.taskNagSettings"
            ),
            reminderSink: { [weak presentation] reminders in
                try presentation?.replaceTaskReminders(with: reminders)
            }
        )
        self.taskNags = taskNags

        // Google
        let oauth = GoogleOAuthService(
            configurationProvider: { try oauthConfiguration.configuration() },
            clientSecretStore: KeychainGoogleOAuthClientSecretStore(),
            credentialStore: KeychainGoogleCredentialStore(),
            oauthClient: GoogleOAuthClient(transport: transport),
            browserOpener: browser,
            callbackSessionFactory: { LoopbackOAuthCallbackSession() },
            sessionEndStore: UserDefaultsGoogleSessionEndStore(defaults: defaults),
            usesOwnOAuthClient: { oauthConfiguration.source != .bundled }
        )
        let tasksClient = GoogleTasksClient(transport: transport)
        let relay = calendarRelay
        let calendarSync = GoogleCalendarSyncCoordinator(
            authentication: oauth,
            provider: GoogleCalendarClient(transport: transport),
            cacheRepository: container.calendarCacheRepository,
            settingsRepository: UserDefaultsCalendarSettingsRepository(
                userDefaults: defaults, key: "nudge.calendarSettings"
            ),
            reminderConsumer: relay,
            periodicScheduler: GoogleCalendarPeriodicRefreshTimer(),
            notificationFallback: fallback
        )
        self.calendarSync = calendarSync
        let cacheChanged = CallbackBox()
        let tasksSync = GoogleTasksSyncCoordinator(
            authentication: oauth,
            provider: tasksClient,
            taskRepository: container.taskRepository,
            metadataRepository: container.syncMetadataRepository,
            periodicScheduler: GoogleTasksPeriodicRefreshTimer(),
            settingsRepository: UserDefaultsGoogleTasksSettingsRepository(
                userDefaults: defaults, key: "nudge.googleTasksSettings"
            ),
            cacheDidChange: { cacheChanged.call() },
            authenticationDidExpire: { [weak presentation] message in
                presentation.map { NudgeEngine.presentReauthentication(message: message, on: $0) }
            }
        )
        self.tasksSync = tasksSync
        calendarSync.onAuthenticationExpired = { [weak presentation] message in
            presentation.map { NudgeEngine.presentReauthentication(message: message, on: $0) }
        }
        let taskActions = GoogleTasksActionCoordinator(
            authentication: oauth,
            provider: tasksClient,
            taskRepository: container.taskRepository,
            actionRepository: container.taskPendingActionRepository,
            sourceOpener: browser,
            requestPostActionRefresh: { [weak tasksSync] in tasksSync?.requestRefreshAfterTaskMutation() },
            cacheDidChange: { cacheChanged.call() }
        )
        self.taskActions = taskActions
        taskStore.configureActions(taskActions)

        actionRouter = ReminderActionRouter(
            taskRepository: container.taskRepository,
            taskActions: taskActions,
            tasksSync: tasksSync,
            calendarSync: calendarSync,
            taskNags: taskNags
        )

        // Everything above exists now; wire the callbacks that need `self`.
        cacheChanged.action = { [weak self] in self?.cacheDidChange() }
        relay.forward = { [weak self] reminders in
            try self?.presentation.replaceCalendarReminders(with: reminders)
            self?.onCacheChange?()
        }
        presentation.actionHandler = { [weak self] action, reminder in
            await self?.actionRouter.perform(action, for: reminder) ?? false
        }
        presentation.onReminderPresented = { [weak taskNags] reminder in
            if reminder.occurrenceID.sourceKind == .task {
                taskNags?.reminderWasPresented(reminder)
            }
        }
        presentation.onReminderSnoozed = { [weak taskNags] reminder, date in
            if reminder.occurrenceID.sourceKind == .task {
                taskNags?.reminderWasSnoozed(reminder, until: date)
            }
        }
        presentation.shouldHold = { reminder in
            !reminder.actions.contains(.signIn) && NotificationHub.shared.holdsDockyReminders()
        }
        presentation.onReminderHeld = { reminder in
            let strip = ReminderStripPresentation(reminder: reminder, now: Date())
            NotificationHub.shared.holdDockyReminder(
                id: "\(reminder.occurrenceID.sourceKind.rawValue)|\(reminder.occurrenceID.sourceIdentifier)|\(reminder.occurrenceID.occurrenceDate.timeIntervalSince1970)",
                source: reminder.occurrenceID.sourceKind == .calendar ? "Google Calendar" : "Google Tasks",
                title: strip.title,
                body: [strip.title, strip.metadata].compactMap { $0 }.joined(separator: " · "),
                date: reminder.triggerDate
            )
        }
        applyPresentationSettings()
    }

    // MARK: Lifecycle

    func start() {
        taskActions.recoverPendingActions()
        lifecycle = ApplicationLifecycleCoordinator(
            windowCoordinator: self,
            calendarCoordinator: calendarSync,
            tasksCoordinator: tasksSync,
            eventProvider: SystemApplicationLifecycleEventProvider()
        )
        tasksSync.restoreAtLaunch()
        taskNags.recompute()
        lifecycle?.start()
        Task { [calendarSync, weak self] in
            await calendarSync.restoreAtLaunch()
            self?.onCacheChange?()
        }
    }

    func stop() {
        calendarSync.stop()
        tasksSync.stop()
        lifecycle?.stop()
    }

    private func cacheDidChange() {
        taskStore.restore()
        taskNags.recompute()
        onCacheChange?()
    }

    // MARK: Account

    var isSignedIn: Bool {
        calendarSync.hasStoredGoogleCredential || tasksSync.isAuthenticated
    }

    var isAuthenticating: Bool {
        calendarSync.isAuthenticating || tasksSync.isAuthenticating
    }

    /// One consent screen for Calendar and Tasks (Nudge's scope union).
    func signIn() async {
        _ = await calendarSync.signInWithGoogle()
        tasksSync.accountDidAuthenticate()
        cacheDidChange()
    }

    func signOut() {
        tasksSync.signOut()
        calendarSync.accountDidDisconnect()
        cacheDidChange()
    }

    func refresh() {
        calendarSync.requestRefresh(.manual)
        tasksSync.requestRefresh(.manual)
    }

    func clientConfigurationDidChange() {
        calendarSync.clientConfigurationDidChange()
        tasksSync.clientConfigurationDidChange()
    }

    // MARK: Data

    var calendarEvents: [GoogleCalendarEventSnapshot] {
        (try? container.calendarCacheRepository.fetchEvents()) ?? []
    }

    // MARK: Alert settings

    func updatePresentationSettings(_ change: (inout PresentationSettings) -> Void) {
        let previousSound = presentationSettings.reminderSound
        change(&presentationSettings)
        presentationSettingsRepository.save(presentationSettings)
        applyPresentationSettings()
        if presentationSettings.reminderSound != previousSound {
            presentationSettings.reminderSound.isEnabled
                ? presentation.previewReminderSound()
                : presentation.stopReminderSound()
        }
    }

    private func applyPresentationSettings() {
        reminderSurface.presentationDuration = presentationSettings.reminderDuration
        reminderSurface.persistsUntilAction = presentationSettings.remindersPersistUntilAction
        reminderSurface.presentsOverFullScreenApplications = presentationSettings.reminderOverFullScreen
        reminderSurface.joinsAllSpaces = presentationSettings.remindersJoinAllSpaces
        presentation.reminderSound = presentationSettings.reminderSound
        notificationFallback.setSoundEnabled(presentationSettings.reminderSound.isEnabled)
    }

    // MARK: Test alerts

    func showTestAlert() {
        let now = Date()
        let isTaskNag = testSampleIndex % 2 == 1
        testSampleIndex += 1
        presentation.presentImmediately(isTaskNag ? Self.sampleTaskNag(now: now) : Self.sampleEvent(now: now))
    }

    private static func sampleEvent(now: Date) -> Reminder {
        Reminder(
            occurrenceID: ReminderOccurrenceID(
                sourceKind: .calendar,
                sourceIdentifier: "test-event-\(UUID().uuidString)",
                occurrenceDate: now,
                revision: nil
            ),
            title: "Design review",
            detail: nil,
            triggerDate: now,
            expirationDate: now.addingTimeInterval(15 * 60),
            presentationMode: .overlay,
            sourceURL: URL(string: "https://calendar.google.com"),
            eventContext: ReminderEventContext(
                startDate: now.addingTimeInterval(10 * 60),
                calendarTitle: "Work",
                location: "Room 4",
                calendarColorHex: "#3F7DE0",
                isAllDay: false
            ),
            joinURL: URL(string: "https://meet.google.com")
        )
    }

    private static func sampleTaskNag(now: Date) -> Reminder {
        let calendar = Calendar.current
        let due = calendar.date(byAdding: .day, value: -3, to: now) ?? now
        let components = calendar.dateComponents([.year, .month, .day], from: due)
        return Reminder(
            occurrenceID: ReminderOccurrenceID(
                sourceKind: .local,
                sourceIdentifier: "test-task-nag-\(UUID().uuidString)",
                occurrenceDate: now,
                revision: nil
            ),
            title: "Finish the quarterly report",
            detail: nil,
            triggerDate: now,
            expirationDate: now.addingTimeInterval(15 * 60),
            presentationMode: .overlay,
            taskContext: ReminderTaskContext(
                taskIDs: ["test-task", "test-task-2"],
                primaryTaskListID: "test-list",
                urgency: .overdue,
                dueDate: TaskItem.DueDate(
                    year: components.year ?? 2026,
                    month: components.month ?? 1,
                    day: components.day ?? 1
                ),
                daysOverdue: 3,
                daysOpen: 5
            ),
            actions: [.notToday]
        )
    }

    /// Asks the user to sign in again, at most once per day.
    private static func presentReauthentication(message: String, on presentation: ReminderPresentationCoordinator) {
        let now = Date()
        let reminder = Reminder(
            occurrenceID: ReminderOccurrenceID(
                sourceKind: .local,
                sourceIdentifier: "google-reauthentication",
                occurrenceDate: Calendar.current.startOfDay(for: now),
                revision: nil
            ),
            title: "Google signed BetterDock out",
            detail: message,
            triggerDate: now,
            expirationDate: nil,
            presentationMode: .overlay,
            actions: [.signIn]
        )
        try? presentation.process([reminder])
    }
}

extension NudgeEngine: LifecycleWindowRecovering {
    func prepareForSleep() {
        presentation.prepareForSleep()
        taskStore.prepareForSleep()
    }

    func setSessionActive(_ isActive: Bool) {
        presentation.setSessionActive(isActive, recoverIfActivated: false)
    }

    func recoverAfterLifecycleChange() {
        taskNags.recompute()
        presentation.recoverAfterLifecycleChange()
        taskStore.recoverAfterLifecycleChange()
        onLifecycleRecovery?()
    }
}

/// Lets callbacks created before the engine exists reach it once it does.
private final class CallbackBox {
    var action: () -> Void = {}
    func call() { action() }
}

/// The calendar coordinator holds its consumer weakly and is built before the
/// engine finishes initializing, so it talks to this small relay.
private final class CalendarReminderRelay: CalendarReminderConsumer {
    var forward: (([Reminder]) throws -> Void)?

    func replaceCalendarReminders(with reminders: [Reminder]) throws {
        try forward?(reminders)
    }
}
