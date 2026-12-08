//
//  NotificationHub.swift
//  Docky
//
//  Applies the active mode's notification policy to incoming notifications:
//  allow, hold, or summarize, with breakthrough for time-sensitive messages
//  and VIP senders. Held notifications are tagged by the classifier
//  ("Time-sensitive · needs your answer before 3pm"), badge the mode where
//  they'd be handled, and the urgent ones pop up above that mode with
//  "Later" / "Go to <mode>".
//
//  macOS still shows its own banner; pair a mode with a system Focus (an
//  onEnter `shortcut` action) to silence banners while Docky holds and
//  replays them.
//

import AppKit
import Foundation
import Observation

nonisolated struct HeldNotification: Codable, Equatable, Identifiable, Sendable {
    struct Tag: Codable, Equatable, Sendable {
        var label: String
        var detail: String?
    }

    var id: String
    var bundleIdentifier: String?
    var appName: String
    var sender: String?
    var title: String?
    var subtitle: String?
    var body: String
    var date: Date
    var heldForModeID: String?
    var urgency: NotificationVerdict.Urgency
    var tag: Tag?
    var summary: String?

    func contextLine(heldFor modeName: String) -> String {
        var parts: [String] = []
        if let subtitle, !subtitle.isEmpty { parts.append(subtitle) }
        parts.append(appName)
        parts.append("held for \(modeName)")
        return "· " + parts.joined(separator: " · ")
    }
}

@Observable
final class NotificationHub {
    static let shared = NotificationHub()

    private(set) var held: [HeldNotification] = []
    /// Shown as a popover above its mode.
    private(set) var presentedNotification: HeldNotification?
    private(set) var readerState: UsernotedReader.State = .idle

    static let enabledKey = "docky.ai.notificationsEnabled"
    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            newValue ? start() : reader.stop()
            readerState = reader.state
        }
    }

    private let reader = UsernotedReader()
    private var presentationTask: Task<Void, Never>?
    private var started = false

    private static var storeURL: URL {
        AppIdentity.supportDirectoryURL.appendingPathComponent("config/held.json")
    }

    private init() {
        load()
    }

    func start() {
        reader.onNotifications = { [weak self] notifications in
            self?.ingest(notifications)
        }
        if !started {
            started = true
            NotificationCenter.default.addObserver(forName: ModeEvents.notification, object: nil, queue: .main) { [weak self] note in
                guard let self, let event = note.userInfo?["event"] as? ModeEvents.Event,
                      case let .modeChanged(_, to, _) = event, let to else { return }
                self.modeEntered(to)
            }
            StatusPublisher.shared.register(section: "notifications") { [weak self] in
                self?.statusSummary() ?? .null
            }
        }
        guard isEnabled else { return }
        reader.start()
        readerState = reader.state
    }

    /// Re-checks Full Disk Access (after the user grants it in Settings).
    func retry() {
        reader.stop()
        reader.start()
        readerState = reader.state
    }

    // MARK: Ingest

    func ingest(_ notifications: [IncomingNotification]) {
        let store = ModeStore.shared
        guard let mode = store.activeMode else { return }
        for notification in notifications {
            guard notification.bundleIdentifier != AppIdentity.bundleIdentifier else { continue }
            let policy = mode.notifications
            let bundle = notification.bundleIdentifier ?? ""

            let isAllowedApp = policy?.allowApps?.contains(bundle) == true
            let isHeldApp = policy?.holdApps?.contains(bundle) == true
            let isVIP = notification.sender.map { sender in
                policy?.allowSenders?.contains { sender.localizedCaseInsensitiveContains($0) } == true
            } ?? false
            let disposition = policy?.default ?? .allow

            if isAllowedApp, !isHeldApp { continue }
            if isVIP, policy?.breakthrough?.contains(.vip) == true, !isHeldApp { continue }
            if disposition == .allow, !isHeldApp { continue }

            Task { [weak self] in
                let verdict = await ClassifierRouter.shared.classify(notification: notification, modes: store.modes, active: mode)
                self?.hold(notification, verdict: verdict, in: mode)
            }
        }
    }

    private func hold(_ notification: IncomingNotification, verdict: NotificationVerdict, in mode: FocusMode) {
        let modes = ModeStore.shared.modes
        let heldFor = verdict.relevantModeID.flatMap { id in id == mode.id ? nil : id }
            ?? modes.first { $0.id != mode.id && RuleClassifier.matches(notification.bundleIdentifier ?? "", in: $0.apps?.focus) }?.id
            ?? modes.first { $0.id != mode.id && $0.notifications?.default == .allow }?.id

        var tag: HeldNotification.Tag?
        switch verdict.urgency {
        case .timeSensitive: tag = .init(label: "Time-sensitive", detail: verdict.deadline)
        case .low: tag = .init(label: "Low priority", detail: nil)
        case .normal: tag = verdict.summary.map { .init(label: "Summary", detail: $0) }
        }

        let item = HeldNotification(
            id: notification.id,
            bundleIdentifier: notification.bundleIdentifier,
            appName: notification.appName,
            sender: notification.sender,
            title: notification.title,
            subtitle: notification.subtitle,
            body: notification.body,
            date: notification.date,
            heldForModeID: heldFor,
            urgency: verdict.urgency,
            tag: tag,
            summary: verdict.summary
        )
        guard !held.contains(where: { $0.id == item.id }) else { return }
        held.append(item)
        if held.count > 200 { held.removeFirst(held.count - 200) }
        persist()

        // Time-sensitive items pop up above their mode; everything else waits
        // quietly behind a badge.
        let breaksThrough = mode.notifications?.breakthrough?.contains(.timeSensitive) ?? true
        if verdict.urgency == .timeSensitive, breaksThrough, heldFor != nil {
            present(item)
        }
        StatusPublisher.shared.scheduleWrite()
    }

    /// Whether Docky's own alerts (Google Calendar reminders, task nags)
    /// should wait instead of showing: an active mode holds by default and
    /// doesn't list `.reminders` as able to break through.
    func holdsDockyReminders() -> Bool {
        guard let mode = ModeStore.shared.activeMode, let policy = mode.notifications else { return false }
        guard (policy.default ?? .allow) != .allow else { return false }
        return policy.breakthrough?.contains(.reminders) != true
    }

    /// Keeps one of Docky's own alerts behind the badge of the mode it
    /// belongs to (the first mode that lets notifications through), shown
    /// with the digest when that mode is entered.
    func holdDockyReminder(id: String, source: String, title: String, body: String, date: Date) {
        guard let mode = ModeStore.shared.activeMode else { return }
        let heldFor = ModeStore.shared.modes.first { $0.id != mode.id && $0.notifications?.default == .allow }?.id
        let item = HeldNotification(
            id: "docky-reminder:\(id)",
            bundleIdentifier: AppIdentity.bundleIdentifier,
            appName: source,
            sender: nil,
            title: title,
            subtitle: nil,
            body: body,
            date: date,
            heldForModeID: heldFor,
            urgency: .normal,
            tag: .init(label: "Reminder", detail: nil),
            summary: nil
        )
        guard !held.contains(where: { $0.id == item.id }) else { return }
        held.append(item)
        if held.count > 200 { held.removeFirst(held.count - 200) }
        persist()
        StatusPublisher.shared.scheduleWrite()
    }

    // MARK: Presentation

    func present(_ item: HeldNotification) {
        presentationTask?.cancel()
        presentedNotification = item
        presentationTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            self?.dismissPresentation()
        }
    }

    func dismissPresentation() {
        presentationTask?.cancel()
        presentationTask = nil
        presentedNotification = nil
    }

    private func modeEntered(_ modeID: String) {
        let waiting = held.filter { $0.heldForModeID == modeID }
        guard !waiting.isEmpty else { return }
        // Entering the mode is "going there": show the newest, clear the rest.
        held.removeAll { $0.heldForModeID == modeID }
        persist()
        if let newest = waiting.max(by: { $0.date < $1.date }), newest.urgency == .timeSensitive {
            HeldDigestPresenter.show(waiting)
        } else if waiting.count > 1 {
            HeldDigestPresenter.show(waiting)
        }
        StatusPublisher.shared.scheduleWrite()
    }

    // MARK: Queue actions

    func heldCount(forMode modeID: String) -> Int {
        held.lazy.filter { $0.heldForModeID == modeID }.count
    }

    func release(id: String) {
        guard let item = held.first(where: { $0.id == id }) else { return }
        held.removeAll { $0.id == id }
        persist()
        if let bundle = item.bundleIdentifier {
            WorkspaceService.shared.activateOrOpen(bundleIdentifier: bundle)
        }
        StatusPublisher.shared.scheduleWrite()
    }

    func dismiss(id: String) {
        held.removeAll { $0.id == id }
        if presentedNotification?.id == id { dismissPresentation() }
        persist()
        StatusPublisher.shared.scheduleWrite()
    }

    func dismissAll() {
        held.removeAll()
        dismissPresentation()
        persist()
        StatusPublisher.shared.scheduleWrite()
    }

    /// One paragraph per sender/app, via Claude on the user's subscription.
    func digest() async throws -> String {
        guard !held.isEmpty else { return "Nothing is being held." }
        let lines = held.suffix(60).map { item in
            "- [\(item.appName)] \(item.sender ?? item.title ?? ""): \(item.body.prefix(300))"
        }
        let prompt = """
        These notifications were held while I was focusing. Write a short digest: group by person or app, \
        lead with anything that needs a reply or has a deadline, and skip anything automated. Plain text, no headings.

        \(lines.joined(separator: "\n"))
        """
        let result = try await ClaudeCLI.shared.ask(prompt, model: await ClaudeCLI.shared.fastModel, timeout: 120)
        return result.result ?? ""
    }

    // MARK: Persistence & status

    private func load() {
        guard let data = try? Data(contentsOf: Self.storeURL),
              let items = try? JSONDecoder().decode([HeldNotification].self, from: data) else { return }
        held = items
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(held) else { return }
        try? FileManager.default.createDirectory(at: Self.storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.storeURL, options: .atomic)
    }

    func heldSnapshot() -> AnyJSON {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(held), let json = try? JSONDecoder().decode(AnyJSON.self, from: data) else { return .array([]) }
        return json
    }

    private func statusSummary() -> AnyJSON {
        var byMode: [String: AnyJSON] = [:]
        for item in held {
            let key = item.heldForModeID ?? "unassigned"
            byMode[key] = .number((byMode[key]?.doubleValue ?? 0) + 1)
        }
        let readerDescription: String
        switch reader.state {
        case .idle: readerDescription = "idle"
        case .running: readerDescription = "running"
        case .needsFullDiskAccess: readerDescription = "needs Full Disk Access"
        case let .unavailable(message): readerDescription = message
        }
        return .object([
            "held": .number(Double(held.count)),
            "heldByMode": .object(byMode),
            "timeSensitive": .number(Double(held.filter { $0.urgency == .timeSensitive }.count)),
            "reader": .string(readerDescription),
        ])
    }
}
