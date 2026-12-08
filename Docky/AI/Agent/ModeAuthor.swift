//
//  ModeAuthor.swift
//  Docky
//
//  Claude (on the user's subscription, via ClaudeCLI) turns plain-language
//  requests into changes: new or edited modes, settings, a template, a mode
//  switch. Everything comes back as schema-validated JSON and is shown to
//  the user before it's applied.
//

import Foundation

nonisolated struct AssistantPlan: Codable, Equatable, Sendable {
    var reply: String
    var modes: [FocusMode]?
    var deleteModeIDs: [String]?
    var settings: [String: AnyJSON]?
    var applyTemplate: String?
    var switchToMode: String?
    var startFocusMinutes: Double?

    var isEmpty: Bool {
        (modes ?? []).isEmpty && (deleteModeIDs ?? []).isEmpty && (settings ?? [:]).isEmpty
            && applyTemplate == nil && switchToMode == nil && startFocusMinutes == nil
    }
}

final class ModeAuthor {
    static let shared = ModeAuthor()

    private init() {}

    private func context() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let modes = (try? encoder.encode(ModeStore.shared.modes)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        let installed = Self.installedApps()
        let templates = TemplateStore.shared.allTemplates.map { "\($0.id) (\($0.name))" }.joined(separator: ", ")
        let settings = SettingsRegistry.shared.describeAll().map { "\($0["name"] ?? ""): \($0["type"] ?? "")" }.joined(separator: "; ")
        return """
        You configure BetterDock, a macOS dock with focus modes. A mode controls which apps the dock shows (apps.dock: \
        bundle ids, https URLs for web apps, or "folder:<name>" for a folder on the Everyday dock), what's on-task (apps.focus) and what's a distraction \
        (apps.distracting), using bundle ids or "web:<host>" entries; its notification policy; drift detection; \
        entry friction (a countdown before switching in); onEnter/onExit actions; and appearance overrides \
        (keys are setting names below, colors "#RRGGBB").

        Current modes (JSON): \(modes)
        Active mode: \(ModeStore.shared.activeModeID ?? "none")
        One mode is always active; there is no "no mode" option to switch to.
        Settings: \(settings)
        Templates: \(templates)
        Installed apps (name = bundle id): \(installed)

        Only use bundle ids from the installed list. Keep ids lowercase slugs. When editing a mode, return the \
        whole mode object. Use SF Symbol names for symbols. Keep "reply" to one or two sentences.
        """
    }

    /// Plan for the in-dock command bar.
    func plan(for instruction: String) async throws -> AssistantPlan {
        let schema: [String: Any] = [
            "type": "object",
            "additionalProperties": false,
            "required": ["reply"],
            "properties": [
                "reply": ["type": "string"],
                "modes": ["type": "array", "items": FocusModeSchema.json],
                "deleteModeIDs": ["type": "array", "items": ["type": "string"]],
                "settings": ["type": "object"],
                "applyTemplate": ["type": "string"],
                "switchToMode": ["type": "string"],
                "startFocusMinutes": ["type": "number"],
            ],
        ]
        return try await ClaudeCLI.shared.askStructured(
            AssistantPlan.self,
            prompt: instruction,
            system: context(),
            schema: schema,
            model: await ClaudeCLI.shared.smartModel,
            timeout: 150
        )
    }

    /// One mode, for `betterdock mode author` / the MCP `author_mode` tool.
    func propose(instruction: String, editing id: String?) async throws -> FocusMode {
        var prompt = instruction
        if let id, let mode = ModeStore.shared.mode(id: id) {
            let data = (try? JSONEncoder().encode(mode)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            prompt = "Edit this mode: \(data)\n\nChange requested: \(instruction)"
        } else {
            prompt = "Create a new mode: \(instruction)"
        }
        return try await ClaudeCLI.shared.askStructured(
            FocusMode.self,
            prompt: prompt,
            system: context(),
            schema: FocusModeSchema.json,
            model: await ClaudeCLI.shared.smartModel,
            timeout: 150
        ).normalized()
    }

    func apply(_ plan: AssistantPlan) throws {
        let store = ModeStore.shared
        for id in plan.deleteModeIDs ?? [] { try store.delete(id: id) }
        for mode in plan.modes ?? [] { try store.save(mode) }
        for (name, value) in plan.settings ?? [:] { try SettingsRegistry.shared.set(name, value: value) }
        if let template = plan.applyTemplate { try TemplateStore.shared.apply(id: template, scope: .everything) }
        if let target = plan.switchToMode { store.requestSwitch(to: target, source: .agent) }
        if let minutes = plan.startFocusMinutes { store.startFocus(minutes: minutes) }
    }

    private static var cachedApps: String?

    private static func installedApps() -> String {
        if let cachedApps { return cachedApps }
        var seen = Set<String>()
        var entries: [String] = []
        for dir in ["/Applications", "/System/Applications", "\(NSHomeDirectory())/Applications", "/Applications/Utilities"] {
            let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil)) ?? []
            for url in urls where url.pathExtension == "app" {
                guard let bundle = Bundle(url: url)?.bundleIdentifier, seen.insert(bundle).inserted else { continue }
                entries.append("\(url.deletingPathExtension().lastPathComponent) = \(bundle)")
            }
        }
        let joined = entries.sorted().joined(separator: ", ")
        cachedApps = joined
        return joined
    }
}
