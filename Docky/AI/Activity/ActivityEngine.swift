//
//  ActivityEngine.swift
//  Docky
//
//  Watches what the user is doing (frontmost app, focused window title,
//  browser tab host, idle time), classifies it against the modes, and acts:
//  drift nudges, hiding distractions, or switching mode. Event-driven: it
//  reacts to app switches and only polls the title (every few seconds)
//  while a mode is active and the user isn't idle.
//

import AppKit
import ApplicationServices
import Foundation
import Observation

@Observable
final class ActivityEngine {
    static let shared = ActivityEngine()

    private(set) var latestSnapshot: ActivitySnapshot?
    private(set) var latestVerdict: ActivityVerdict?
    /// Off-task for longer than the active mode's grace period.
    private(set) var isDrifting = false
    private(set) var driftStartedAt: Date?

    static let readsBrowserURLsKey = "docky.ai.readsBrowserURLs"
    static let enabledKey = "docky.ai.activityEnabled"

    var isEnabled: Bool {
        ModeStore.shared.isFocusModeEnabled
            && (UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true)
    }

    func refreshMonitoringState() {
        if !isEnabled {
            pendingEvaluation?.cancel()
            pendingEvaluation = nil
            classificationTask?.cancel()
            classificationTask = nil
            candidateTimer?.invalidate()
            candidateTimer = nil
            candidateModeID = nil
            candidateSince = nil
            resetDrift()
        }
        updatePolling()
        if isEnabled {
            scheduleEvaluation(after: 0.4)
        }
        StatusPublisher.shared.scheduleWrite()
    }

    private var readsBrowserURLs: Bool {
        UserDefaults.standard.object(forKey: Self.readsBrowserURLsKey) as? Bool ?? true
    }

    private var observers: [NSObjectProtocol] = []
    private var pollTimer: Timer?
    private var scheduleTimer: Timer?
    private var availabilityTimer: Timer?
    private var candidateTimer: Timer?
    private var autoActivationPausedUntil: Date = .distantPast
    private var pendingEvaluation: DispatchWorkItem?
    private var classificationTask: Task<Void, Never>?
    private var offTaskSince: Date?
    private var candidateModeID: String?
    private var candidateSince: Date?
    private var lastDriftActionAt: Date?
    private var started = false

    static let browsers: [String: String] = [
        "company.thebrowser.dia": "Dia",
        "company.thebrowser.Browser": "Arc",
        "com.google.Chrome": "Google Chrome",
        "com.apple.Safari": "Safari",
        "com.brave.Browser": "Brave Browser",
        "com.microsoft.edgemac": "Microsoft Edge",
        "at.studio.AsideBrowser": "Aside",
    ]

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleEvaluation(after: 0.4)
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.resetDrift()
            Task { await ClassifierRouter.shared.refreshAvailability() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: ModeEvents.notification, object: nil, queue: .main) { [weak self] note in
            guard let self, let event = note.userInfo?["event"] as? ModeEvents.Event else { return }
            if case let .modeChanged(_, _, source) = event {
                // A manual choice wins over the classifier for a while.
                if source == .user {
                    self.autoActivationPausedUntil = Date().addingTimeInterval(15 * 60)
                }
                self.resetDrift()
                self.updatePolling()
                FoundationModelsClassifier.prewarm()
                self.scheduleEvaluation(after: 0.5)
            }
        })
        scheduleTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluateSchedules() }
        }
        StatusPublisher.shared.register(section: "activity") { [weak self] in self?.statusSnapshot() ?? .null }
        StatusPublisher.shared.register(section: "classifier") { ClassifierRouter.shared.statsSnapshot() }
        Task { await ClassifierRouter.shared.refreshAvailability() }
        availabilityTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
            Task { await ClassifierRouter.shared.refreshAvailability() }
        }
        updatePolling()
        evaluateSchedules()
        scheduleEvaluation(after: 1)
    }

    /// Title polling catches tab and document changes inside one app. Only
    /// while a mode is active; otherwise app switches are enough.
    private func updatePolling() {
        pollTimer?.invalidate()
        pollTimer = nil
        guard isEnabled, ModeStore.shared.activeModeID != nil else { return }
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleEvaluation(after: 0) }
        }
        timer.tolerance = 1.5
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func scheduleEvaluation(after delay: TimeInterval) {
        guard isEnabled else { return }
        pendingEvaluation?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.evaluate() }
        pendingEvaluation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: Snapshot

    private func currentSnapshot() -> ActivitySnapshot? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let bundle = app.bundleIdentifier
        let title = Self.focusedWindowTitle(pid: app.processIdentifier)
        var host: String?
        if let bundle, let browserName = Self.browsers[bundle], readsBrowserURLs {
            host = Self.activeTabHost(browserName: browserName, bundle: bundle)
        }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        return ActivitySnapshot(
            bundleIdentifier: bundle,
            appName: app.localizedName ?? bundle ?? "Unknown",
            windowTitle: title,
            host: host,
            idleSeconds: idle,
            timestamp: Date()
        )
    }

    private static func focusedWindowTitle(pid: pid_t) -> String? {
        let element = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window
        else { return nil }
        var title: CFTypeRef?
        // swiftlint:disable:next force_cast
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success else { return nil }
        return title as? String
    }

    /// Host of the active tab. Uses Apple Events, so each browser asks
    /// for Automation permission once. Cached per window title so the
    /// 5-second poll doesn't fire an Apple Event every time.
    private static var hostCache: (key: String, host: String?)?

    private static func activeTabHost(browserName: String, bundle: String) -> String? {
        let key = "\(bundle)|\(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)|\(focusedWindowTitle(pid: NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0) ?? "")"
        if let cache = hostCache, cache.key == key { return cache.host }
        let script: String
        switch bundle {
        case "com.apple.Safari":
            script = "tell application \"Safari\" to return URL of front document"
        default:
            script = "tell application \"\(browserName)\" to return URL of active tab of front window"
        }
        var error: NSDictionary?
        let result = NSAppleScript(source: script)?.executeAndReturnError(&error).stringValue
        let host = result.flatMap { URL(string: $0)?.host?.lowercased() }.map {
            $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0
        }
        hostCache = (key, host)
        return host
    }

    // MARK: Evaluation

    private func evaluate() {
        guard let snapshot = currentSnapshot() else { return }
        let changed = snapshot.cacheKey != latestSnapshot?.cacheKey
        latestSnapshot = snapshot
        guard changed || isDrifting || offTaskSince != nil || candidateSince != nil else {
            checkDriftTimers()
            return
        }

        let store = ModeStore.shared
        let modes = store.modes
        let active = store.activeMode
        classificationTask?.cancel()
        classificationTask = Task { [weak self] in
            let verdict = await ClassifierRouter.shared.classify(activity: snapshot, modes: modes, active: active)
            guard !Task.isCancelled, let self else { return }
            self.apply(verdict)
        }
    }

    private func apply(_ verdict: ActivityVerdict) {
        latestVerdict = verdict
        let store = ModeStore.shared
        let now = Date()

        // Drift relative to the active mode.
        if store.activeMode?.hasDriftDetection == true {
            switch verdict.onTask {
            case .some(false):
                if offTaskSince == nil { offTaskSince = now }
            case .some(true):
                resetDrift()
            case .none:
                break // neutral: don't start or reset the clock
            }
        }

        // Auto-activation: sustained confident activity for another mode.
        if now >= autoActivationPausedUntil,
           let modeID = verdict.modeID, modeID != store.activeModeID, verdict.confidence >= 0.75,
           let target = store.mode(id: modeID), let seconds = target.autoActivate?.onActivitySeconds, seconds > 0 {
            if candidateModeID != modeID {
                candidateModeID = modeID
                candidateSince = now
                // Without an active mode nothing polls, so wake up when the
                // candidate has lasted long enough.
                candidateTimer?.invalidate()
                candidateTimer = Timer.scheduledTimer(withTimeInterval: seconds + 0.5, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.scheduleEvaluation(after: 0) }
                }
            }
        } else {
            candidateModeID = nil
            candidateSince = nil
            candidateTimer?.invalidate()
            candidateTimer = nil
        }

        checkDriftTimers()
        StatusPublisher.shared.scheduleWrite()
    }

    private func checkDriftTimers() {
        let store = ModeStore.shared
        let now = Date()

        if let candidateModeID, let candidateSince,
           let target = store.mode(id: candidateModeID),
           let seconds = target.autoActivate?.onActivitySeconds,
           now.timeIntervalSince(candidateSince) >= seconds {
            self.candidateModeID = nil
            self.candidateSince = nil
            store.requestSwitch(to: target.id, source: .classifier)
        }

        guard let mode = store.activeMode, let drift = mode.drift, let grace = drift.graceSeconds,
              let offTaskSince, now.timeIntervalSince(offTaskSince) >= grace
        else { return }

        if !isDrifting {
            isDrifting = true
            driftStartedAt = offTaskSince
        }
        // Act at most once a minute.
        if let last = lastDriftActionAt, now.timeIntervalSince(last) < 60 { return }
        lastDriftActionAt = now
        perform(drift.action ?? .nudge, mode: mode)
    }

    private func perform(_ action: FocusMode.DriftPolicy.Action, mode: FocusMode) {
        switch action {
        case .none:
            break
        case .nudge:
            DriftNudgePresenter.show(mode: mode, verdict: latestVerdict, snapshot: latestSnapshot)
        case .countdown:
            DriftNudgePresenter.show(mode: mode, verdict: latestVerdict, snapshot: latestSnapshot, hidesAppAfter: 10)
        case .hideApp:
            NSWorkspace.shared.frontmostApplication?.hide()
            resetDrift()
        case .switchMode:
            if let target = latestVerdict?.modeID, target != mode.id {
                ModeStore.shared.requestSwitch(to: target, source: .classifier)
            }
        }
    }

    func resetDrift() {
        offTaskSince = nil
        lastDriftActionAt = nil
        if isDrifting {
            isDrifting = false
            driftStartedAt = nil
        }
        DriftNudgePresenter.dismiss()
    }

    // MARK: Schedules

    private func evaluateSchedules() {
        let store = ModeStore.shared
        let now = Date()
        for mode in store.modes {
            guard let windows = mode.autoActivate?.schedule, !windows.isEmpty else { continue }
            if windows.contains(where: { ScheduleWindow(string: $0)?.contains(now) == true }) {
                if store.activeModeID != mode.id, !ScheduleWindow.firedRecently(mode.id) {
                    ScheduleWindow.markFired(mode.id)
                    store.requestSwitch(to: mode.id, source: .schedule)
                }
                return
            }
        }
    }

    // MARK: Status

    func statusSnapshot() -> AnyJSON {
        var object: [String: AnyJSON] = ["drifting": .bool(isDrifting)]
        if let snapshot = latestSnapshot {
            object["app"] = .string(snapshot.appName)
            object["bundleIdentifier"] = snapshot.bundleIdentifier.map(AnyJSON.string) ?? .null
            object["windowTitle"] = snapshot.windowTitle.map(AnyJSON.string) ?? .null
            object["host"] = snapshot.host.map(AnyJSON.string) ?? .null
            object["idleSeconds"] = .number(snapshot.idleSeconds.rounded())
        }
        if let verdict = latestVerdict {
            object["modeID"] = verdict.modeID.map(AnyJSON.string) ?? .null
            object["onTask"] = verdict.onTask.map(AnyJSON.bool) ?? .null
            object["confidence"] = .number((verdict.confidence * 100).rounded() / 100)
            object["tier"] = .string(verdict.tier.rawValue)
            object["reason"] = .string(verdict.reason)
        }
        if let driftStartedAt {
            object["driftingForSeconds"] = .number(Date().timeIntervalSince(driftStartedAt).rounded())
        }
        return .object(object)
    }
}

/// "mon-fri 09:00-12:00", "09:00-12:00", "sat,sun 10:00-14:00"
struct ScheduleWindow {
    let weekdays: Set<Int>?
    let start: Int
    let end: Int

    private static let dayNames = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]
    private static var fired: [String: Date] = [:]

    init?(string: String) {
        let parts = string.lowercased().split(separator: " ").map(String.init)
        guard let range = parts.last else { return nil }
        let times = range.split(separator: "-").map(String.init)
        guard times.count == 2, let start = Self.minutes(times[0]), let end = Self.minutes(times[1]) else { return nil }
        self.start = start
        self.end = end
        if parts.count > 1 {
            var days = Set<Int>()
            for token in parts[0].split(separator: ",") {
                let bounds = token.split(separator: "-").map(String.init)
                if bounds.count == 2, let a = Self.dayNames[bounds[0]], let b = Self.dayNames[bounds[1]] {
                    var day = a
                    while true {
                        days.insert(day)
                        if day == b { break }
                        day = day % 7 + 1
                    }
                } else if let day = Self.dayNames[String(token)] {
                    days.insert(day)
                }
            }
            weekdays = days.isEmpty ? nil : days
        } else {
            weekdays = nil
        }
    }

    func contains(_ date: Date) -> Bool {
        let calendar = Calendar.current
        if let weekdays, !weekdays.contains(calendar.component(.weekday, from: date)) { return false }
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        return start <= end ? (minute >= start && minute < end) : (minute >= start || minute < end)
    }

    static func firedRecently(_ id: String) -> Bool {
        fired[id].map { Date().timeIntervalSince($0) < 3600 } ?? false
    }

    static func markFired(_ id: String) {
        fired[id] = Date()
    }

    private static func minutes(_ text: String) -> Int? {
        let pieces = text.split(separator: ":").compactMap { Int($0) }
        guard let hour = pieces.first, (0...24).contains(hour) else { return nil }
        return hour * 60 + (pieces.count > 1 ? pieces[1] : 0)
    }
}
