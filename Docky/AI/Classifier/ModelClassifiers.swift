//
//  ModelClassifiers.swift
//  Docky
//
//  Model tiers for the classifier: Apple's on-device Foundation Model
//  (free, private, run by macOS), then Claude through the user's
//  subscription as the last resort for activity it can't judge. Claude
//  sees app names, window titles and website hosts only.
//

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
            NSLog("[BetterDock] Claude classifier failed: \(error.localizedDescription)")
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
