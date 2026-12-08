//
//  DockyCommandRouter.swift
//  Docky
//
//  One command surface for everything outside the UI: `dockyctl`, the MCP
//  server (your agent), `docky-local://` URLs, and Shortcuts. A command is
//  `{"cmd": "mode.switch", "args": {"id": "writing"}}`; the result is JSON.
//

import AppKit
import Foundation

enum DockyCommandError: LocalizedError {
    case unknownCommand(String)
    case missingArgument(String)
    case notFound(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case let .unknownCommand(cmd): return "Unknown command \"\(cmd)\". Try `dockyctl help`."
        case let .missingArgument(name): return "Missing argument \"\(name)\"."
        case let .notFound(what): return "\(what) not found."
        case let .failed(message): return message
        }
    }
}

final class DockyCommandRouter {
    static let shared = DockyCommandRouter()

    /// Every command with a one-line description (for `dockyctl help` and
    /// MCP tool listings).
    static let catalog: [(String, String)] = [
        ("status", "Current mode, focus session, activity, held notifications"),
        ("mode.list", "List modes"),
        ("mode.get", "Get a mode file (args: id)"),
        ("mode.save", "Create or replace a mode (args: mode object)"),
        ("mode.delete", "Delete a mode (args: id)"),
        ("mode.undo", "Restore the previous version of a mode (args: id)"),
        ("mode.switch", "Switch mode (args: id, force?)"),
        ("mode.off", "Leave modes and restore the normal dock"),
        ("mode.stay", "Cancel a pending gated switch"),
        ("mode.author", "Have Claude create or edit a mode from an instruction (args: instruction)"),
        ("mode.schema", "JSON Schema for mode files"),
        ("focus.start", "Start a focus session (args: minutes?)"),
        ("focus.stop", "Stop the focus session"),
        ("settings.list", "List settings with types"),
        ("setting.get", "Get a setting (args: name)"),
        ("setting.set", "Set a setting (args: name, value)"),
        ("template.list", "List dock templates"),
        ("template.apply", "Apply a template (args: id, scope? = everything|appearance)"),
        ("template.undo", "Undo the last template change"),
        ("template.save", "Save the current dock as a template (args: name)"),
        ("notifications.list", "Notifications held by the current mode"),
        ("notifications.release", "Show a held notification's app (args: id)"),
        ("notifications.dismiss", "Dismiss a held notification (args: id)"),
        ("notifications.digest", "Summarize held notifications with Claude"),
        ("activity.get", "Latest activity classification"),
        ("profile.list", "List dock profiles"),
        ("profile.switch", "Switch dock profile (args: id or name)"),
        ("claude.status", "Claude sign-in status"),
        ("nudge.status", "Google account, calendar and tasks sync status, next nag"),
        ("nudge.signin", "Start Google sign-in in the browser"),
        ("nudge.refresh", "Refresh Google Calendar and Google Tasks"),
        ("nudge.events", "Upcoming Google Calendar events (args: limit?)"),
        ("nudge.tasks", "Open Google Tasks (args: listID?)"),
        ("nudge.testAlert", "Show a sample alert next to the dock"),
        ("nudge.panel", "Show or hide the task panel (args: show)"),
        ("icons.reload", "Reload cached app and folder icons (args: bundleID?)"),
    ]

    private init() {}

    func handle(json: String) async -> AnyJSON {
        guard let data = json.data(using: .utf8),
              let request = try? JSONDecoder().decode(AnyJSON.self, from: data),
              let cmd = request["cmd"]?.stringValue
        else {
            return .object(["ok": .bool(false), "error": .string("Malformed command JSON.")])
        }
        let args: [String: AnyJSON]
        if case let .object(object)? = request["args"] { args = object } else { args = [:] }
        return await handle(cmd, args: args)
    }

    func handle(_ cmd: String, args: [String: AnyJSON]) async -> AnyJSON {
        do {
            let result = try await perform(cmd, args: args)
            return .object(["ok": .bool(true), "result": result])
        } catch {
            return .object(["ok": .bool(false), "error": .string(error.localizedDescription)])
        }
    }

    private func perform(_ cmd: String, args: [String: AnyJSON]) async throws -> AnyJSON {
        let modes = ModeStore.shared
        switch cmd {
        case "status":
            return StatusPublisher.shared.snapshot()

        // Modes
        case "mode.list":
            return try encode(modes.modes)
        case "mode.get":
            let id = try string("id", args)
            guard let mode = modes.mode(id: id) else { throw DockyCommandError.notFound("Mode \(id)") }
            return try encode(mode)
        case "mode.save":
            guard let raw = args["mode"] ?? (args["id"] != nil ? .object(args) : nil) else {
                throw DockyCommandError.missingArgument("mode")
            }
            let mode = try decode(FocusMode.self, from: raw)
            return try encode(try modes.save(mode))
        case "mode.delete":
            try modes.delete(id: try string("id", args))
            return .bool(true)
        case "mode.undo":
            return .bool(try modes.undoLastChange(id: try string("id", args)))
        case "mode.switch":
            let id = try string("id", args)
            guard modes.mode(id: id) != nil else { throw DockyCommandError.notFound("Mode \(id)") }
            modes.requestSwitch(to: id, source: .agent, bypassFriction: args["force"]?.boolValue ?? false)
            return ModeStatus.snapshot()
        case "mode.off":
            modes.requestSwitch(to: nil, source: .agent)
            return ModeStatus.snapshot()
        case "mode.stay":
            modes.cancelPendingSwitch()
            return ModeStatus.snapshot()
        case "mode.author":
            let instruction = try string("instruction", args)
            let proposal = try await ModeAuthor.shared.propose(instruction: instruction, editing: args["id"]?.stringValue)
            if args["dryRun"]?.boolValue == true { return try encode(proposal) }
            return try encode(try modes.save(proposal))
        case "mode.schema":
            return AnyJSON(FocusModeSchema.json)

        // Focus
        case "focus.start":
            modes.startFocus(minutes: args["minutes"]?.doubleValue ?? modes.activeMode?.focusTimer?.defaultMinutes ?? 50)
            return ModeStatus.snapshot()
        case "focus.stop":
            modes.stopFocus()
            return ModeStatus.snapshot()

        // Settings
        case "settings.list":
            return .array(SettingsRegistry.shared.describeAll().map { .object($0.mapValues(AnyJSON.string)) })
        case "setting.get":
            let name = try string("name", args)
            guard let value = SettingsRegistry.shared.get(name) else { throw SettingsRegistryError.unknownSetting(name) }
            return value
        case "setting.set":
            let name = try string("name", args)
            guard let value = args["value"] else { throw DockyCommandError.missingArgument("value") }
            if case let .string(text) = value {
                return try SettingsRegistry.shared.set(name, string: text)
            }
            return try SettingsRegistry.shared.set(name, value: value)

        // Templates
        case "template.list":
            return .array(TemplateStore.shared.allTemplates.map { template in
                .object([
                    "id": .string(template.id),
                    "name": .string(template.name),
                    "summary": .string(template.summary ?? ""),
                    "builtIn": .bool(TemplateStore.shared.isBuiltIn(template.id)),
                ])
            })
        case "template.apply":
            let id = try string("id", args)
            let scope = args["scope"]?.stringValue.flatMap(DockTemplate.ApplyScope.init(rawValue:)) ?? .everything
            try TemplateStore.shared.apply(id: id, scope: scope)
            return .bool(true)
        case "template.undo":
            return .bool(TemplateStore.shared.undo())
        case "template.save":
            let template = try TemplateStore.shared.saveCurrent(name: try string("name", args))
            return .string(template.id)

        // Notifications
        case "notifications.list":
            return NotificationHub.shared.heldSnapshot()
        case "notifications.release":
            NotificationHub.shared.release(id: try string("id", args))
            return .bool(true)
        case "notifications.dismiss":
            NotificationHub.shared.dismiss(id: try string("id", args))
            return .bool(true)
        case "notifications.digest":
            return .string(try await NotificationHub.shared.digest())

        // Activity
        case "activity.get":
            return ActivityEngine.shared.statusSnapshot()

        // Profiles
        case "profile.list":
            return .array(ProfileService.shared.profiles.map {
                .object(["id": .string($0.id), "name": .string($0.name), "symbol": .string($0.symbolName)])
            })
        case "profile.switch":
            return try SettingsRegistry.shared.set("profile", value: .string(try string("id", args)))

        case "claude.status":
            return .string(await ClaudeCLI.shared.authStatus().summary)

        // Nudge (Google Calendar & Tasks)
        case "nudge.status":
            let bridge = NudgeBridge.shared
            return .object([
                "connected": .bool(bridge.isConnected),
                "account": bridge.accountEmail.map(AnyJSON.string) ?? .null,
                "oauthClient": bridge.oauthClientSource.map { .string($0.label) } ?? .null,
                "calendar": .string(bridge.calendarStatus),
                "calendarFreshness": .string(bridge.calendarFreshness),
                "tasks": .string(bridge.tasksStatus),
                "tasksFreshness": .string(bridge.tasksFreshness),
                "upcomingEvents": .number(Double(bridge.upcomingEvents.count)),
                "openTasks": .number(Double(bridge.tasks().count)),
                "nextNag": bridge.engine?.taskNags.nextNagDate.map { .string(ISO8601DateFormatter().string(from: $0)) } ?? .null,
            ])
        case "nudge.signin":
            NudgeBridge.shared.signIn()
            return .bool(true)
        case "nudge.refresh":
            NudgeBridge.shared.refresh()
            return .bool(true)
        case "nudge.events":
            let limit = Int(args["limit"]?.doubleValue ?? 10)
            let formatter = ISO8601DateFormatter()
            return .array(NudgeBridge.shared.upcomingEvents.prefix(limit).map { event in
                .object([
                    "title": .string(event.title),
                    "start": .string(formatter.string(from: event.startDate)),
                    "end": .string(formatter.string(from: event.endDate)),
                    "allDay": .bool(event.isAllDay),
                    "calendar": .string(event.calendarTitle),
                    "join": event.joinURL.map { .string($0.absoluteString) } ?? .null,
                ])
            })
        case "nudge.tasks":
            return .array(NudgeBridge.shared.tasks(inList: args["listID"]?.stringValue).map { task in
                .object([
                    "id": .string(task.id),
                    "title": .string(task.title),
                    "priority": .string(task.priority.rawValue),
                    "due": task.dueDate.map { .string(String(format: "%04d-%02d-%02d", $0.year, $0.month, $0.day)) } ?? .null,
                ])
            })
        case "nudge.testAlert":
            NudgeBridge.shared.showTestAlert()
            return .bool(true)
        case "nudge.panel":
            let show = args["show"]?.boolValue ?? !NudgeTaskPanelController.shared.isVisible
            show ? NudgeTaskPanelController.shared.show() : NudgeTaskPanelController.shared.hide()
            return .bool(show)

        case "icons.reload":
            if let bundleID = args["bundleID"]?.stringValue, !bundleID.isEmpty {
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
                let paths: Set<String> = url.map { [$0.standardizedFileURL.path] } ?? []
                IconCacheService.shared.invalidate(bundleIdentifiers: [bundleID], filePaths: paths)
            } else {
                IconCacheService.shared.invalidateAll(directoryChanged: true)
            }
            let rev = await withCheckedContinuation { continuation in
                DispatchQueue.main.async {
                    continuation.resume(returning: IconCacheService.shared.revision)
                }
            }
            return .object(["reloaded": .bool(true), "revision": .number(Double(rev))])

        default:
            throw DockyCommandError.unknownCommand(cmd)
        }
    }

    // MARK: Helpers

    private func string(_ key: String, _ args: [String: AnyJSON]) throws -> String {
        guard let value = args[key]?.stringValue, !value.isEmpty else { throw DockyCommandError.missingArgument(key) }
        return value
    }

    private func encode<T: Encodable>(_ value: T) throws -> AnyJSON {
        let data = try JSONEncoder().encode(value)
        return try JSONDecoder().decode(AnyJSON.self, from: data)
    }

    private func decode<T: Decodable>(_ type: T.Type, from json: AnyJSON) throws -> T {
        let data = try JSONEncoder().encode(json)
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw DockyCommandError.failed("Invalid \(type): \(error.localizedDescription)")
        }
    }
}
