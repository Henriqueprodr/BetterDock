//
//  ActivityClassifier.swift
//  Docky
//
//  Decides which mode the frontmost activity belongs to. Three tiers,
//  cheapest first:
//
//   1. Rules: the mode files' app/site lists, sender allow-lists and
//      deadline keywords. Microseconds; decides most events.
//   2. Apple Foundation Models (macOS 26, Apple Intelligence on): the
//      on-device ~3B model with guided generation. Free and offline.
//   3. Claude through the user's subscription, for activity only (never
//      notification text), rate-capped and cached per app/site/title.
//

import Foundation

nonisolated struct ActivitySnapshot: Equatable, Sendable {
    var bundleIdentifier: String?
    var appName: String
    var windowTitle: String?
    /// Host of the frontmost browser tab, when known.
    var host: String?
    var idleSeconds: Double
    var timestamp: Date

    /// Key used to cache model verdicts for the same context.
    var cacheKey: String {
        "\(bundleIdentifier ?? appName)|\(host ?? "")|\(windowTitle ?? "")"
    }
}

nonisolated enum ClassifierTier: String, Codable, Sendable {
    case rules, foundationModels, claude, cache, none
}

nonisolated struct ActivityVerdict: Codable, Equatable, Sendable {
    /// Mode the activity belongs to, if any.
    var modeID: String?
    /// Relative to the active mode: on-task, drifting, or nil (neutral).
    var onTask: Bool?
    var confidence: Double
    var tier: ClassifierTier
    var reason: String
}

nonisolated struct IncomingNotification: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var bundleIdentifier: String?
    var appName: String
    var title: String?
    var subtitle: String?
    var body: String
    var date: Date

    /// Best guess at who sent it: messaging apps put the sender in the title.
    var sender: String? { title?.isEmpty == false ? title : nil }
}

nonisolated struct NotificationVerdict: Codable, Equatable, Sendable {
    enum Urgency: String, Codable, Sendable { case timeSensitive, normal, low }

    var urgency: Urgency
    /// Short phrase like "needs your answer before 3pm".
    var deadline: String?
    /// Mode the notification belongs to (where it would be handled).
    var relevantModeID: String?
    var summary: String?
    var tier: ClassifierTier
}

protocol ActivityClassifying {
    var tier: ClassifierTier { get }
    func isAvailable() async -> Bool
    func classify(activity: ActivitySnapshot, modes: [FocusMode], active: FocusMode?) async -> ActivityVerdict?
    func classify(notification: IncomingNotification, modes: [FocusMode], active: FocusMode?) async -> NotificationVerdict?
}

// MARK: - Tier 1: rules

struct RuleClassifier: ActivityClassifying {
    let tier = ClassifierTier.rules

    /// Apps that are never on- or off-task by themselves.
    static let neutralApps: Set<String> = Set([
        "com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver",
        "com.apple.controlcenter", "com.apple.notificationcenterui", "com.apple.Spotlight",
        "com.apple.ScreenSaver.Engine", "com.apple.UserNotificationCenter",
        "com.apple.SecurityAgent", "com.raycast.macos", "com.runningwithcrayons.Alfred",
        AppIdentity.fallbackBundleIdentifier, AppIdentity.legacyBundleIdentifier,
    ]).union(AppIdentity.previousIdentities.map(\.bundleIdentifier))

    func isAvailable() async -> Bool { true }

    func classify(activity: ActivitySnapshot, modes: [FocusMode], active: FocusMode?) async -> ActivityVerdict? {
        guard let bundle = activity.bundleIdentifier else { return nil }
        if Self.neutralApps.contains(bundle) {
            return ActivityVerdict(modeID: active?.id, onTask: nil, confidence: 1, tier: tier, reason: "neutral app")
        }
        if activity.idleSeconds > 300 {
            return ActivityVerdict(modeID: active?.id, onTask: nil, confidence: 1, tier: tier, reason: "idle")
        }

        // In a browser the site decides, not the browser: Dia can be a
        // Writing app on docs.google.com and a distraction on youtube.com.
        // A known host that no mode lists goes to a model.
        var identifiers = Self.identifiers(for: activity)
        if activity.host != nil {
            identifiers.removeAll { !$0.hasPrefix("web:") }
        }
        if let active {
            if identifiers.contains(where: { Self.matches($0, in: active.apps?.focus) }) {
                return ActivityVerdict(modeID: active.id, onTask: true, confidence: 0.95, tier: tier, reason: "listed as a \(active.name) app")
            }
            if identifiers.contains(where: { Self.matches($0, in: active.apps?.distracting) }) {
                return ActivityVerdict(modeID: owningMode(identifiers, modes)?.id, onTask: false, confidence: 0.95, tier: tier, reason: "listed as a distraction in \(active.name)")
            }
        }
        if let owner = owningMode(identifiers, modes) {
            let onTask: Bool? = active.map { owner.id == $0.id }
            return ActivityVerdict(modeID: owner.id, onTask: onTask, confidence: 0.8, tier: tier, reason: "listed as a \(owner.name) app")
        }
        // A browser tab without a known host is ambiguous: let a model decide.
        return nil
    }

    func classify(notification: IncomingNotification, modes: [FocusMode], active: FocusMode?) async -> NotificationVerdict? {
        let text = [notification.title, notification.subtitle, notification.body].compactMap { $0 }.joined(separator: " ")
        let deadline = Self.deadlinePhrase(in: text)
        let urgent = Self.isUrgent(text: text, bundle: notification.bundleIdentifier)
        let owner = notification.bundleIdentifier.flatMap { bundle in modes.first { Self.matches(bundle, in: $0.apps?.focus) } }

        // Confident enough without a model when there's a strong signal or
        // nothing to read.
        if urgent || deadline != nil || text.count < 12 {
            return NotificationVerdict(
                urgency: urgent || deadline != nil ? .timeSensitive : .normal,
                deadline: deadline,
                relevantModeID: owner?.id,
                summary: nil,
                tier: tier
            )
        }
        return nil
    }

    // MARK: Matching

    static func identifiers(for activity: ActivitySnapshot) -> [String] {
        var ids: [String] = []
        if let bundle = activity.bundleIdentifier { ids.append(bundle) }
        if let host = activity.host?.lowercased() {
            ids.append("web:\(host)")
            // Also match parent domains: docs.google.com → web:google.com
            var parts = host.split(separator: ".")
            while parts.count > 2 {
                parts.removeFirst()
                ids.append("web:\(parts.joined(separator: "."))")
            }
        }
        return ids
    }

    static func matches(_ identifier: String, in list: [String]?) -> Bool {
        guard let list else { return false }
        let lowered = identifier.lowercased()
        return list.contains { $0.lowercased() == lowered || (lowered.hasPrefix("web:") && $0.lowercased() == lowered.replacingOccurrences(of: "web:www.", with: "web:")) }
    }

    private func owningMode(_ identifiers: [String], _ modes: [FocusMode]) -> FocusMode? {
        modes.first { mode in identifiers.contains { Self.matches($0, in: mode.apps?.focus) } }
    }

    private static let urgentPattern = try! NSRegularExpression(
        pattern: #"\b(urgent|asap|emergency|immediately|right now|call me|need(s)? you|sign[ -]?off|approve|deadline|eod|end of day|tonight|today|in \d+ ?(min|mins|minutes|hours?))\b|!!"#,
        options: [.caseInsensitive]
    )

    private static let deadlinePattern = try! NSRegularExpression(
        pattern: #"\b(by|before|until|at|goes out at|due( at)?)\s+((\d{1,2})(:\d{2})?\s?(am|pm)?|noon|midnight|eod|end of day|tonight|tomorrow)\b"#,
        options: [.caseInsensitive]
    )

    static func isUrgent(text: String, bundle: String?) -> Bool {
        if let bundle, ["com.apple.FaceTime", "com.apple.mobilephone", "com.apple.Phone"].contains(bundle) { return true }
        let range = NSRange(text.startIndex..., in: text)
        return urgentPattern.firstMatch(in: text, range: range) != nil
    }

    static func deadlinePhrase(in text: String) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = deadlinePattern.firstMatch(in: text, range: range),
              let timeRange = Range(match.range(at: 3), in: text)
        else { return nil }
        var time = String(text[timeRange]).lowercased()
        // "3" alone in a work message almost always means 3pm.
        if Int(time).map({ (1...7).contains($0) }) == true { time += "pm" }
        return "needs your answer before \(time)"
    }
}

// MARK: - Prompt shared by model tiers

enum ClassifierPrompt {
    static func activity(_ snapshot: ActivitySnapshot, modes: [FocusMode], active: FocusMode?) -> String {
        var lines = ["Classify what the user is doing right now on their Mac."]
        lines.append("App: \(snapshot.appName) (\(snapshot.bundleIdentifier ?? "unknown"))")
        if let title = snapshot.windowTitle, !title.isEmpty { lines.append("Window title: \(title.prefix(200))") }
        if let host = snapshot.host { lines.append("Website: \(host)") }
        lines.append("Modes:")
        for mode in modes {
            lines.append("- \(mode.id): \(mode.name). \(mode.classifierHint ?? "")")
        }
        if let active {
            lines.append("The user is currently in \(active.id) mode.")
        }
        lines.append("Answer with the mode id the activity belongs to (or \"none\"), whether it is on-task for the current mode, and a confidence 0-1.")
        return lines.joined(separator: "\n")
    }

    static func notification(_ notification: IncomingNotification, modes: [FocusMode]) -> String {
        var lines = ["Triage this notification for someone trying to focus."]
        lines.append("App: \(notification.appName)")
        if let title = notification.title { lines.append("Title: \(title.prefix(120))") }
        if let subtitle = notification.subtitle { lines.append("Subtitle: \(subtitle.prefix(120))") }
        lines.append("Body: \(notification.body.prefix(400))")
        lines.append("Modes: " + modes.map { "\($0.id) (\($0.name))" }.joined(separator: ", "))
        lines.append("Answer: urgency (timeSensitive if it needs a reply soon or has a near deadline, low if promotional/automated, else normal), a short deadline phrase like \"needs your answer before 3pm\" or empty, the mode id where it would be handled, and a one-line summary.")
        return lines.joined(separator: "\n")
    }

    static let activitySchema: [String: Any] = [
        "type": "object",
        "properties": [
            "modeID": ["type": "string"],
            "onTask": ["type": "boolean"],
            "confidence": ["type": "number"],
            "reason": ["type": "string"],
        ],
        "required": ["modeID", "onTask", "confidence"],
    ]

    static let notificationSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "urgency": ["type": "string", "enum": ["timeSensitive", "normal", "low"]],
            "deadline": ["type": "string"],
            "modeID": ["type": "string"],
            "summary": ["type": "string"],
        ],
        "required": ["urgency", "modeID", "summary"],
    ]
}

// MARK: - Router

@Observable
final class ClassifierRouter {
    static let shared = ClassifierRouter()

    enum Strategy: String, CaseIterable, Identifiable {
        case auto, localOnly, rulesOnly
        var id: String { rawValue }
        var title: String {
            switch self {
            case .auto: "Rules → Apple Intelligence → Claude (sends app names, window titles, sites)"
            case .localOnly: "Rules → Apple Intelligence (never leaves the Mac)"
            case .rulesOnly: "Rules only"
            }
        }
    }

    static let strategyKey = "docky.ai.classifierStrategy"
    /// On-device by default; asking Claude is opt-in because it sends app
    /// names, window titles and website hosts off the Mac.
    var strategy: Strategy {
        get { UserDefaults.standard.string(forKey: Self.strategyKey).flatMap(Strategy.init(rawValue:)) ?? .localOnly }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.strategyKey) }
    }

    /// Tier that answered each recent decision (newest last), for Settings.
    private(set) var recentTiers: [ClassifierTier] = []
    private(set) var availability: [ClassifierTier: Bool] = [:]

    private let rules = RuleClassifier()
    private let foundation = FoundationModelsClassifier()
    private let claude = ClaudeClassifier()
    private var activityCache: [String: ActivityVerdict] = [:]
    private var cacheOrder: [String] = []

    private init() {
        // Ollama was removed: drop its settings, and a "prefer Ollama"
        // order falls back to the default.
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "docky.ai.ollamaModel")
        defaults.removeObject(forKey: "docky.ai.ollamaURL")
        if defaults.string(forKey: Self.strategyKey) == "preferOllama" {
            defaults.removeObject(forKey: Self.strategyKey)
        }
    }

    private var modelTiers: [ActivityClassifying] {
        switch strategy {
        case .auto: [foundation, claude]
        case .localOnly: [foundation]
        case .rulesOnly: []
        }
    }

    /// Notification text stays on the Mac: Claude only ever sees app
    /// names, window titles and website hosts.
    private var notificationTiers: [ActivityClassifying] {
        modelTiers.filter { $0.tier != .claude }
    }

    /// Why Apple Intelligence can't classify, for Settings; nil when it can.
    private(set) var foundationUnavailableReason: String?

    func refreshAvailability() async {
        availability[.rules] = true
        availability[.foundationModels] = await foundation.isAvailable()
        availability[.claude] = await claude.isAvailable()
        foundationUnavailableReason = FoundationModelsClassifier.unavailableReason()
    }

    func classify(activity: ActivitySnapshot, modes: [FocusMode], active: FocusMode?) async -> ActivityVerdict {
        if let verdict = await rules.classify(activity: activity, modes: modes, active: active) {
            return record(verdict)
        }
        let key = "\(active?.id ?? "-")|\(activity.cacheKey)"
        if var cached = activityCache[key] {
            cached.tier = .cache
            return record(cached)
        }
        for tier in modelTiers {
            guard await tier.isAvailable() else { continue }
            if var verdict = await tier.classify(activity: activity, modes: modes, active: active) {
                if let modeID = verdict.modeID, !modes.contains(where: { $0.id == modeID }) { verdict.modeID = nil }
                remember(verdict, for: key)
                return record(verdict)
            }
        }
        return record(ActivityVerdict(modeID: active?.id, onTask: nil, confidence: 0, tier: .none, reason: "no classifier could decide"))
    }

    func classify(notification: IncomingNotification, modes: [FocusMode], active: FocusMode?) async -> NotificationVerdict {
        if let verdict = await rules.classify(notification: notification, modes: modes, active: active) {
            _ = record(tier: verdict.tier)
            return verdict
        }
        for tier in notificationTiers {
            guard await tier.isAvailable() else { continue }
            if var verdict = await tier.classify(notification: notification, modes: modes, active: active) {
                if let id = verdict.relevantModeID, !modes.contains(where: { $0.id == id }) { verdict.relevantModeID = nil }
                if verdict.deadline?.isEmpty == true { verdict.deadline = nil }
                _ = record(tier: verdict.tier)
                return verdict
            }
        }
        _ = record(tier: .none)
        let owner = notification.bundleIdentifier.flatMap { bundle in modes.first { RuleClassifier.matches(bundle, in: $0.apps?.focus) } }
        return NotificationVerdict(urgency: .normal, deadline: nil, relevantModeID: owner?.id, summary: nil, tier: .none)
    }

    func clearCache() {
        activityCache.removeAll()
        cacheOrder.removeAll()
    }

    private func remember(_ verdict: ActivityVerdict, for key: String) {
        activityCache[key] = verdict
        cacheOrder.append(key)
        if cacheOrder.count > 300 {
            activityCache.removeValue(forKey: cacheOrder.removeFirst())
        }
    }

    private func record(_ verdict: ActivityVerdict) -> ActivityVerdict {
        record(tier: verdict.tier)
        return verdict
    }

    @discardableResult
    private func record(tier: ClassifierTier) -> ClassifierTier {
        recentTiers.append(tier)
        if recentTiers.count > 50 { recentTiers.removeFirst(recentTiers.count - 50) }
        return tier
    }

    func statsSnapshot() -> AnyJSON {
        var counts: [String: AnyJSON] = [:]
        for tier in recentTiers { counts[tier.rawValue] = .number((counts[tier.rawValue]?.doubleValue ?? 0) + 1) }
        return .object([
            "strategy": .string(strategy.rawValue),
            "recentTierCounts": .object(counts),
            "available": .object(Dictionary(uniqueKeysWithValues: availability.map { ($0.key.rawValue, AnyJSON.bool($0.value)) })),
        ])
    }
}
