//
//  ModelClassifiers.swift
//  Docky
//
//  Model tiers for the classifier: Apple's on-device Foundation Model and
//  a local Ollama model (free, private), then Claude through the user's
//  subscription as the last resort for activity the local tiers can't
//  judge. Claude sees app names, window titles and website hosts only.
//

import AppKit
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Apple Foundation Models

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
struct GeneratedActivityVerdict {
    @Guide(description: "The id of the mode this activity belongs to, exactly as listed, or none")
    var modeID: String
    @Guide(description: "True if the activity fits the user's current mode")
    var onTask: Bool
    @Guide(description: "Confidence from 0 to 1", .range(0...1))
    var confidence: Double
    @Guide(description: "A few words explaining why")
    var reason: String
}

@available(macOS 26.0, *)
@Generable
struct GeneratedNotificationVerdict {
    @Guide(description: "timeSensitive, normal, or low", .anyOf(["timeSensitive", "normal", "low"]))
    var urgency: String
    @Guide(description: "Short phrase such as 'needs your answer before 3pm', or empty")
    var deadline: String
    @Guide(description: "The id of the mode where this would be handled, exactly as listed, or none")
    var modeID: String
    @Guide(description: "One-line summary of what is being asked")
    var summary: String
}
#endif

struct FoundationModelsClassifier: ActivityClassifying {
    let tier = ClassifierTier.foundationModels

    func isAvailable() async -> Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if case .available = SystemLanguageModel(useCase: .contentTagging).availability { return true }
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    func classify(activity: ActivitySnapshot, modes: [FocusMode], active: FocusMode?) async -> ActivityVerdict? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            do {
                // A fresh, short session per event keeps well inside the
                // context window and avoids state leaking between events.
                let session = LanguageModelSession(
                    model: SystemLanguageModel(useCase: .contentTagging),
                    instructions: "You classify Mac activity into the user's modes. Be decisive and brief."
                )
                let response = try await session.respond(
                    to: ClassifierPrompt.activity(activity, modes: modes, active: active),
                    generating: GeneratedActivityVerdict.self,
                    options: GenerationOptions(temperature: 0)
                )
                let output = response.content
                let modeID = output.modeID == "none" ? nil : output.modeID
                return ActivityVerdict(
                    modeID: modeID,
                    onTask: active == nil ? nil : output.onTask,
                    confidence: output.confidence,
                    tier: tier,
                    reason: output.reason
                )
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    func classify(notification: IncomingNotification, modes: [FocusMode], active: FocusMode?) async -> NotificationVerdict? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            do {
                let session = LanguageModelSession(
                    model: SystemLanguageModel(useCase: .contentTagging),
                    instructions: "You triage notifications for someone trying to focus. Be brief."
                )
                let response = try await session.respond(
                    to: ClassifierPrompt.notification(notification, modes: modes),
                    generating: GeneratedNotificationVerdict.self,
                    options: GenerationOptions(temperature: 0)
                )
                let output = response.content
                return NotificationVerdict(
                    urgency: NotificationVerdict.Urgency(rawValue: output.urgency) ?? .normal,
                    deadline: output.deadline.isEmpty ? nil : output.deadline,
                    relevantModeID: output.modeID == "none" ? nil : output.modeID,
                    summary: output.summary.isEmpty ? nil : output.summary,
                    tier: tier
                )
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    /// Why the on-device model can't run, in words for Settings; nil when it can.
    static func unavailableReason() -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return nil
            case .unavailable(.appleIntelligenceNotEnabled):
                return "Apple Intelligence is turned off (System Settings → Apple Intelligence & Siri)"
            case .unavailable(.modelNotReady):
                return "The Apple Intelligence model is still downloading"
            case .unavailable(.deviceNotEligible):
                return "This Mac doesn't support Apple Intelligence"
            case .unavailable:
                return "Apple Intelligence is unavailable"
            }
        }
        #endif
        return "Needs macOS 26"
    }

    /// Loads the model ahead of the next event (e.g. on mode change).
    static func prewarm() {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            LanguageModelSession(model: SystemLanguageModel(useCase: .contentTagging)).prewarm()
        }
        #endif
    }
}

// MARK: - Ollama

final class OllamaAvailability {
    static let shared = OllamaAvailability()
    private var lastCheck: Date = .distantPast
    private var lastResult = false
    /// Installed models, smallest first.
    private(set) var installedModels: [String] = []

    private var launchAttemptedAt: Date?

    func isAvailable(baseURL: URL) async -> Bool {
        if Date().timeIntervalSince(lastCheck) < 60 { return lastResult }
        lastCheck = Date()
        var tags = await fetchTags(baseURL: baseURL)
        if tags == nil, await launchOllamaIfInstalled(baseURL: baseURL) {
            tags = await fetchTags(baseURL: baseURL)
        }
        guard let data = tags else {
            lastResult = false
            return false
        }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let models = json["models"] as? [[String: Any]] {
            installedModels = models
                .sorted { (($0["size"] as? NSNumber)?.int64Value ?? .max) < (($1["size"] as? NSNumber)?.int64Value ?? .max) }
                .compactMap { $0["name"] as? String }
        }
        lastResult = !installedModels.isEmpty
        return lastResult
    }

    private func fetchTags(baseURL: URL) async -> Data? {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/tags"))
        request.timeoutInterval = 0.6
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// Starts Ollama.app in the background (local server only, at most
    /// once every 10 minutes) and waits up to 8s for it to answer.
    private func launchOllamaIfInstalled(baseURL: URL) async -> Bool {
        guard baseURL.host == "127.0.0.1" || baseURL.host == "localhost",
              launchAttemptedAt.map({ Date().timeIntervalSince($0) > 600 }) ?? true,
              let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama")
                ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "ai.ollama.ollama")
                ?? ["/Applications/Ollama.app"].map(URL.init(fileURLWithPath:)).first(where: { FileManager.default.fileExists(atPath: $0.path) })
        else { return false }
        launchAttemptedAt = Date()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        _ = try? await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
        for _ in 0..<16 {
            try? await Task.sleep(for: .milliseconds(500))
            if await fetchTags(baseURL: baseURL) != nil { return true }
        }
        return false
    }

    /// The configured model if it's installed (with or without a tag),
    /// otherwise the smallest installed model: classification needs speed,
    /// not size.
    func resolve(_ configured: String) -> String {
        if installedModels.contains(configured) { return configured }
        if let tagged = installedModels.first(where: { $0.hasPrefix(configured + ":") }) { return tagged }
        return installedModels.first ?? configured
    }
}

struct OllamaClassifier: ActivityClassifying {
    let tier = ClassifierTier.ollama

    static let modelKey = "docky.ai.ollamaModel"
    static let baseURLKey = "docky.ai.ollamaURL"

    var model: String {
        UserDefaults.standard.string(forKey: Self.modelKey).flatMap { $0.isEmpty ? nil : $0 } ?? "gemma4"
    }

    var baseURL: URL {
        UserDefaults.standard.string(forKey: Self.baseURLKey).flatMap(URL.init(string:)) ?? URL(string: "http://127.0.0.1:11434")!
    }

    func isAvailable() async -> Bool {
        await OllamaAvailability.shared.isAvailable(baseURL: baseURL)
    }

    func classify(activity: ActivitySnapshot, modes: [FocusMode], active: FocusMode?) async -> ActivityVerdict? {
        guard let object = await chat(ClassifierPrompt.activity(activity, modes: modes, active: active), schema: ClassifierPrompt.activitySchema) else {
            return nil
        }
        let modeID = (object["modeID"] as? String).flatMap { $0 == "none" ? nil : $0 }
        return ActivityVerdict(
            modeID: modeID,
            onTask: active == nil ? nil : object["onTask"] as? Bool,
            confidence: (object["confidence"] as? NSNumber)?.doubleValue ?? 0.5,
            tier: tier,
            reason: object["reason"] as? String ?? ""
        )
    }

    func classify(notification: IncomingNotification, modes: [FocusMode], active: FocusMode?) async -> NotificationVerdict? {
        guard let object = await chat(ClassifierPrompt.notification(notification, modes: modes), schema: ClassifierPrompt.notificationSchema) else {
            return nil
        }
        return NotificationVerdict(
            urgency: (object["urgency"] as? String).flatMap(NotificationVerdict.Urgency.init(rawValue:)) ?? .normal,
            deadline: (object["deadline"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            relevantModeID: (object["modeID"] as? String).flatMap { $0 == "none" ? nil : $0 },
            summary: object["summary"] as? String,
            tier: tier
        )
    }

    private func chat(_ prompt: String, schema: [String: Any]) async -> [String: Any]? {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/chat"))
        request.httpMethod = "POST"
        // Generous enough for a cold model load; later calls take well under a second.
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": OllamaAvailability.shared.resolve(model),
            "stream": false,
            // Thinking models (gemma4, qwen3) otherwise reason for 300+
            // tokens first: ~12s per event instead of under a second.
            "think": false,
            "format": schema,
            // Unload soon after the last event so a large model doesn't sit in RAM.
            "keep_alive": "3m",
            "options": ["temperature": 0],
            "messages": [["role": "user", "content": prompt]],
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = json["message"] as? [String: Any],
              let content = message["content"] as? String,
              let contentData = content.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: contentData) as? [String: Any]
        else { return nil }
        return object
    }
}

// MARK: - Claude (subscription)

struct ClaudeClassifier: ActivityClassifying {
    let tier = ClassifierTier.claude

    private struct Output: Decodable {
        let modeID: String
        let onTask: Bool?
        let confidence: Double?
        let reason: String?
    }

    func isAvailable() async -> Bool {
        await ClaudeClassifierGate.shared.isSignedIn()
    }

    func classify(activity: ActivitySnapshot, modes: [FocusMode], active: FocusMode?) async -> ActivityVerdict? {
        guard ClaudeClassifierGate.shared.takeSlot() else { return nil }
        do {
            let output = try await ClaudeCLI.shared.askStructured(
                Output.self,
                prompt: ClassifierPrompt.activity(activity, modes: modes, active: active),
                system: "You classify Mac activity into the user's modes. Answer with the JSON only. Be decisive.",
                schema: ClassifierPrompt.activitySchema,
                timeout: 45
            )
            return ActivityVerdict(
                modeID: output.modeID == "none" ? nil : output.modeID,
                onTask: active == nil ? nil : output.onTask,
                confidence: output.confidence ?? 0.7,
                tier: tier,
                reason: output.reason ?? ""
            )
        } catch {
            NSLog("[Docky] Claude classifier failed: \(error.localizedDescription)")
            return nil
        }
    }

    func classify(notification: IncomingNotification, modes: [FocusMode], active: FocusMode?) async -> NotificationVerdict? {
        nil // notification text never leaves the Mac
    }
}

/// Sign-in check (cached 10 minutes) and a rate cap, so a burst of new
/// windows can't turn into a burst of Claude requests.
final class ClaudeClassifierGate {
    static let shared = ClaudeClassifierGate()
    private static let maxPerMinute = 6

    private var signedIn = false
    private var checkedAt: Date = .distantPast
    private var recent: [Date] = []

    func isSignedIn() async -> Bool {
        if Date().timeIntervalSince(checkedAt) < 600 { return signedIn }
        checkedAt = Date()
        switch await ClaudeCLI.shared.authStatus() {
        case .signedIn, .customEndpoint: signedIn = true
        default: signedIn = false
        }
        return signedIn
    }

    func takeSlot() -> Bool {
        let now = Date()
        recent.removeAll { now.timeIntervalSince($0) > 60 }
        guard recent.count < Self.maxPerMinute else { return false }
        recent.append(now)
        return true
    }
}
