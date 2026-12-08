//
//  MCPServer.swift
//  Docky
//
//  Minimal MCP server over stdio (newline-delimited JSON-RPC 2.0) so an
//  agent can read and reshape Docky: list/create/edit modes, switch mode,
//  change settings, apply templates, triage held notifications.
//
//      claude mcp add docky -- ~/.local/bin/dockyctl mcp
//
//  Each tool maps onto a DockyCommandRouter command sent to the running
//  dock (mode files also work offline).
//

import Foundation

struct MCPServer {
    private struct Tool {
        let name: String
        let description: String
        let command: String
        let properties: [String: Any]
        let required: [String]
        var timeout: TimeInterval = 15

        var definition: [String: Any] {
            [
                "name": name,
                "description": description,
                "inputSchema": [
                    "type": "object",
                    "properties": properties,
                    "required": required,
                ] as [String: Any],
            ]
        }
    }

    private static let idProperty: [String: Any] = ["id": ["type": "string", "description": "Mode id (slug)"]]

    private let tools: [Tool] = [
        Tool(name: "get_status", description: "Docky's current state: active mode, pending gated switch, focus session, latest activity classification, held notifications, classifier stats.", command: "status", properties: [:], required: []),
        Tool(name: "list_modes", description: "List all modes (full mode objects).", command: "mode.list", properties: [:], required: []),
        Tool(name: "get_mode", description: "Get one mode.", command: "mode.get", properties: idProperty, required: ["id"]),
        Tool(name: "save_mode", description: "Create or replace a mode. Modes control which apps the dock shows (apps.dock), what's on-task (apps.focus) or a distraction (apps.distracting; bundle ids or web:<host>), notification policy (hold/allow/summarize with breakthrough rules), drift detection, entry friction countdowns, enter/exit actions and appearance overrides. Read get_mode first to edit; send the whole object.", command: "mode.save", properties: ["mode": FocusModeSchema.json], required: ["mode"]),
        Tool(name: "delete_mode", description: "Delete a mode (a backup is kept; undo_mode_change restores it).", command: "mode.delete", properties: idProperty, required: ["id"]),
        Tool(name: "undo_mode_change", description: "Restore the previous version of a mode.", command: "mode.undo", properties: idProperty, required: ["id"]),
        Tool(name: "switch_mode", description: "Switch to a mode. Gated modes count down first unless force is true.", command: "mode.switch", properties: ["id": ["type": "string"], "force": ["type": "boolean"]], required: ["id"]),
        Tool(name: "leave_modes", description: "Leave modes and restore the normal dock.", command: "mode.off", properties: [:], required: []),
        Tool(name: "cancel_pending_switch", description: "Cancel a counting-down switch (the user's \"Stay\").", command: "mode.stay", properties: [:], required: []),
        Tool(name: "author_mode", description: "Have Claude (the user's subscription) write or edit a mode from a plain-language instruction. Pass id to edit an existing mode.", command: "mode.author", properties: ["instruction": ["type": "string"], "id": ["type": "string"], "dryRun": ["type": "boolean"]], required: ["instruction"], timeout: 180),
        Tool(name: "start_focus", description: "Start a focus session.", command: "focus.start", properties: ["minutes": ["type": "number"]], required: []),
        Tool(name: "stop_focus", description: "Stop the focus session.", command: "focus.stop", properties: [:], required: []),
        Tool(name: "list_settings", description: "List every live setting with its type.", command: "settings.list", properties: [:], required: []),
        Tool(name: "get_setting", description: "Read a setting.", command: "setting.get", properties: ["name": ["type": "string"]], required: ["name"]),
        Tool(name: "set_setting", description: "Change a setting live (see list_settings for names and types; colors are \"#RRGGBB\").", command: "setting.set", properties: ["name": ["type": "string"], "value": [:] as [String: Any]], required: ["name", "value"]),
        Tool(name: "list_templates", description: "List dock templates (built-in and saved).", command: "template.list", properties: [:], required: []),
        Tool(name: "apply_template", description: "Apply a dock template. scope \"appearance\" keeps the user's apps.", command: "template.apply", properties: ["id": ["type": "string"], "scope": ["type": "string", "enum": ["everything", "appearance"]]], required: ["id"]),
        Tool(name: "undo_template", description: "Undo the last template change.", command: "template.undo", properties: [:], required: []),
        Tool(name: "save_template", description: "Save the current dock as a template.", command: "template.save", properties: ["name": ["type": "string"]], required: ["name"]),
        Tool(name: "list_held_notifications", description: "Notifications the current mode is holding, with AI tags (urgency, deadline, summary).", command: "notifications.list", properties: [:], required: []),
        Tool(name: "release_notification", description: "Open the app of a held notification and remove it from the queue.", command: "notifications.release", properties: ["id": ["type": "string"]], required: ["id"]),
        Tool(name: "dismiss_notification", description: "Dismiss a held notification.", command: "notifications.dismiss", properties: ["id": ["type": "string"]], required: ["id"]),
        Tool(name: "digest_notifications", description: "Summarize everything held with Claude.", command: "notifications.digest", properties: [:], required: [], timeout: 180),
        Tool(name: "get_activity", description: "Latest activity classification (app, title, which mode it belongs to, on-task or drifting, which classifier tier decided).", command: "activity.get", properties: [:], required: []),
        Tool(name: "list_profiles", description: "List dock profiles.", command: "profile.list", properties: [:], required: []),
        Tool(name: "switch_profile", description: "Switch the dock profile.", command: "profile.switch", properties: ["id": ["type": "string"]], required: ["id"]),
        Tool(name: "reload_icons", description: "Clear and reload Docky's cached app and folder icons (optionally for one bundleID).", command: "icons.reload", properties: ["bundleID": ["type": "string"]], required: []),
    ]

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = readLine(strippingNewline: true) {
            guard !line.isEmpty,
                  let data = line.data(using: .utf8),
                  let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            if let response = handle(message) {
                write(response)
            }
        }
    }

    private func handle(_ message: [String: Any]) -> [String: Any]? {
        let id = message["id"]
        guard let method = message["method"] as? String else { return nil }
        // Notifications (no id) get no response.
        guard id != nil else { return nil }

        switch method {
        case "initialize":
            let params = message["params"] as? [String: Any]
            let version = params?["protocolVersion"] as? String ?? "2025-06-18"
            return result(id, [
                "protocolVersion": version,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "docky", "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"],
                "instructions": "Controls the Docky dock. Modes are workspaces (Writing, Building, …) that change the dock's apps, hold notifications and detect drift. Use list_modes / get_mode before editing; save_mode takes the full object.",
            ])
        case "ping":
            return result(id, [:])
        case "tools/list":
            return result(id, ["tools": tools.map(\.definition)])
        case "tools/call":
            let params = message["params"] as? [String: Any] ?? [:]
            guard let name = params["name"] as? String, let tool = tools.first(where: { $0.name == name }) else {
                return errorResponse(id, code: -32602, message: "Unknown tool")
            }
            let arguments = (params["arguments"] as? [String: Any]).map { AnyJSON($0) } ?? .object([:])
            guard case let .object(args) = arguments else {
                return errorResponse(id, code: -32602, message: "Arguments must be an object")
            }
            let reply = DockyCTL.send(tool.command, args: args, timeout: tool.timeout)
            let isError = reply["ok"]?.boolValue != true
            let payload = isError ? (reply["error"] ?? .string("Failed")) : (reply["result"] ?? .null)
            let text: String
            if case let .string(value) = payload {
                text = value
            } else {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                text = (try? encoder.encode(payload)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            }
            return result(id, ["content": [["type": "text", "text": text]], "isError": isError])
        default:
            return errorResponse(id, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func result(_ id: Any?, _ value: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "result": value]
    }

    private func errorResponse(_ id: Any?, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": message]]
    }

    private func write(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
    }
}
