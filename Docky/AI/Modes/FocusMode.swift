//
//  FocusMode.swift
//  Docky
//
//  A mode is a workspace with a purpose: Writing, Building, Studying,
//  Social… Each one decides which apps the dock shows, what counts as
//  on-task, what happens to notifications while it's active, how hard it
//  is to switch into, and what runs when it starts.
//
//  Modes are stored as one JSON file each under
//  `~/Library/Application Support/BetterDock/config/modes/`, so they can
//  be edited by hand, by `betterdock`, by the MCP server (your agent), or by
//  Claude from the in-dock command bar. Every field except `id` and `name`
//  is optional, so a minimal file is valid and older files keep working
//  when fields are added.
//

import Foundation

nonisolated struct FocusMode: Codable, Equatable, Identifiable, Sendable {
    static let schemaVersion = 1

    var schemaVersion: Int?
    var id: String
    var name: String
    /// SF Symbol name.
    var symbol: String?
    /// `#RRGGBB`.
    var color: String?
    /// Sort order in the mode switcher.
    var order: Int?

    /// Dock profile whose tiles show after the mode switcher. When nil,
    /// `apps.dock` (or the current profile) is used.
    var profileID: String?
    var apps: Apps?
    var entryFriction: EntryFriction?
    var notifications: NotificationPolicy?
    var drift: DriftPolicy?
    var onEnter: [ModeAction]?
    var onExit: [ModeAction]?
    var focusTimer: FocusTimer?
    /// Plain-language description used by the classifier ("long-form
    /// prose, docs, essays").
    var classifierHint: String?
    var autoActivate: AutoActivate?
    /// Appearance overrides applied while this mode is active (keys are
    /// `betterdock set` setting names, e.g. "tintColor": "#C98A2E").
    var appearance: [String: AnyJSON]?

    nonisolated struct Apps: Codable, Equatable, Sendable {
        /// Bundle ids or `web:<host>` entries that count as on-task.
        var focus: [String]?
        /// Bundle ids or `web:<host>` entries that count as distractions.
        var distracting: [String]?
        /// Tiles to show for this mode when it has no `profileID`: bundle
        /// ids, `https://` URLs for web-app tiles, or `folder:<name>` for a
        /// folder on the Everyday dock.
        var dock: [String]?
    }

    nonisolated struct EntryFriction: Codable, Equatable, Sendable {
        /// Countdown before the switch happens. 0 or nil = immediate.
        var seconds: Double?
        /// When the countdown applies.
        var when: When?
        /// Clicking the counting-down capsule again skips the wait.
        var allowSkip: Bool?

        nonisolated enum When: String, Codable, Sendable {
            /// Always counts down when switching into this mode.
            case always
            /// Only when switching away from a mode whose drift policy is
            /// active (i.e. leaving focused work).
            case leavingFocusMode
            /// Only while a focus session timer is running.
            case duringFocusSession
        }
    }

    nonisolated struct NotificationPolicy: Codable, Equatable, Sendable {
        /// What happens to notifications that match nothing below.
        var `default`: Disposition?
        /// Bundle ids always allowed through.
        var allowApps: [String]?
        /// Sender names (case-insensitive substring) always allowed.
        var allowSenders: [String]?
        /// Bundle ids always held, even if they'd otherwise break through.
        var holdApps: [String]?
        /// What may break through a hold.
        var breakthrough: [Breakthrough]?

        nonisolated enum Disposition: String, Codable, Sendable {
            case allow, hold, summarize
        }

        nonisolated enum Breakthrough: String, Codable, Sendable {
            /// Classified as time-sensitive (deadline soon, "urgent", calls).
            case timeSensitive
            /// From an `allowSenders` match.
            case vip
            /// Calendar/Nudge reminders.
            case reminders
        }
    }

    nonisolated struct DriftPolicy: Codable, Equatable, Sendable {
        /// Seconds off-task before acting. nil disables drift detection.
        var graceSeconds: Double?
        var action: Action?

        nonisolated enum Action: String, Codable, Sendable {
            /// Pulse the mode capsule and offer "Back to <mode>".
            case nudge
            /// Show a countdown before the distracting app is hidden.
            case countdown
            /// Hide the distracting app.
            case hideApp
            /// Switch to the mode the activity belongs to.
            case switchMode
            /// Only record it.
            case none
        }
    }

    nonisolated struct ModeAction: Codable, Equatable, Sendable {
        /// Launch or activate an app (bundle id) or open a URL.
        var open: String?
        /// Hide an app (bundle id), or "distracting" for every app in
        /// `apps.distracting`.
        var hide: String?
        /// Quit an app (bundle id).
        var quit: String?
        /// Run a Shortcuts shortcut by name (e.g. one that sets a Focus).
        var shortcut: String?
        /// Run a shell command (`/bin/zsh -lc`).
        var shell: String?
        /// Start a focus session (minutes).
        var startFocusMinutes: Double?
    }

    nonisolated struct FocusTimer: Codable, Equatable, Sendable {
        var defaultMinutes: Double?
        var breakMinutes: Double?
    }

    nonisolated struct AutoActivate: Codable, Equatable, Sendable {
        /// Switch automatically when the classifier is confident the
        /// activity belongs to this mode for this long.
        var onActivitySeconds: Double?
        /// Time windows, "HH:mm-HH:mm" in local time, optionally prefixed
        /// with weekdays: "mon-fri 09:00-12:00".
        var schedule: [String]?
    }
}

extension FocusMode {
    var resolvedSymbol: String { symbol ?? "circle.fill" }
    var resolvedFrictionSeconds: Double { max(0, entryFriction?.seconds ?? 0) }
    var hasDriftDetection: Bool {
        guard let grace = drift?.graceSeconds, grace > 0 else { return false }
        return drift?.action != nil && drift?.action != FocusMode.DriftPolicy.Action.none
    }

    func isFocusApp(_ identifier: String) -> Bool {
        apps?.focus?.contains { $0.caseInsensitiveCompare(identifier) == .orderedSame } ?? false
    }

    func isDistractingApp(_ identifier: String) -> Bool {
        apps?.distracting?.contains { $0.caseInsensitiveCompare(identifier) == .orderedSame } ?? false
    }

    /// Normalizes a mode written by hand or by an agent: lowercase slug
    /// id, schema version stamped.
    func normalized() -> FocusMode {
        var mode = self
        mode.id = FocusMode.slug(from: id.isEmpty ? name : id)
        mode.schemaVersion = FocusMode.schemaVersion
        return mode
    }

    static func slug(from text: String) -> String {
        let lowered = text.lowercased()
        let mapped = lowered.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" }
        let collapsed = String(mapped).split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        return collapsed.isEmpty ? "mode" : collapsed
    }
}

/// JSON Schema for a mode file. Given to Claude (`--json-schema`) when it
/// authors modes, written next to the mode files for editors, and used by
/// the MCP server's tool descriptions.
nonisolated enum FocusModeSchema {
    static let json: [String: Any] = {
        let stringArray: [String: Any] = ["type": "array", "items": ["type": "string"]]
        let action: [String: Any] = [
            "type": "object",
            "properties": [
                "open": ["type": "string", "description": "Bundle id or URL to open"],
                "hide": ["type": "string", "description": "Bundle id to hide, or \"distracting\""],
                "quit": ["type": "string", "description": "Bundle id to quit"],
                "shortcut": ["type": "string", "description": "Shortcuts shortcut name to run"],
                "shell": ["type": "string", "description": "Shell command"],
                "startFocusMinutes": ["type": "number"],
            ],
            "additionalProperties": false,
        ]
        return [
            "type": "object",
            "required": ["id", "name"],
            "additionalProperties": false,
            "properties": [
                "schemaVersion": ["type": "integer"],
                "id": ["type": "string", "description": "Lowercase slug, e.g. writing"],
                "name": ["type": "string"],
                "symbol": ["type": "string", "description": "SF Symbol name, e.g. pencil, hammer.fill, bubble.left.and.bubble.right.fill, book.fill"],
                "color": ["type": "string", "description": "#RRGGBB"],
                "order": ["type": "integer"],
                "profileID": ["type": "string"],
                "apps": [
                    "type": "object",
                    "additionalProperties": false,
                    "properties": [
                        "focus": stringArray,
                        "distracting": stringArray,
                        "dock": stringArray.merging(["description": "Dock tiles: bundle ids, https:// URLs for web apps, or folder:<name> for a folder on the Everyday dock"]) { $1 },
                    ],
                ],
                "entryFriction": [
                    "type": "object",
                    "additionalProperties": false,
                    "properties": [
                        "seconds": ["type": "number"],
                        "when": ["type": "string", "enum": ["always", "leavingFocusMode", "duringFocusSession"]],
                        "allowSkip": ["type": "boolean"],
                    ],
                ],
                "notifications": [
                    "type": "object",
                    "additionalProperties": false,
                    "properties": [
                        "default": ["type": "string", "enum": ["allow", "hold", "summarize"]],
                        "allowApps": stringArray,
                        "allowSenders": stringArray,
                        "holdApps": stringArray,
                        "breakthrough": ["type": "array", "items": ["type": "string", "enum": ["timeSensitive", "vip", "reminders"]]],
                    ],
                ],
                "drift": [
                    "type": "object",
                    "additionalProperties": false,
                    "properties": [
                        "graceSeconds": ["type": "number"],
                        "action": ["type": "string", "enum": ["nudge", "countdown", "hideApp", "switchMode", "none"]],
                    ],
                ],
                "onEnter": ["type": "array", "items": action],
                "onExit": ["type": "array", "items": action],
                "focusTimer": [
                    "type": "object",
                    "additionalProperties": false,
                    "properties": ["defaultMinutes": ["type": "number"], "breakMinutes": ["type": "number"]],
                ],
                "classifierHint": ["type": "string"],
                "autoActivate": [
                    "type": "object",
                    "additionalProperties": false,
                    "properties": [
                        "onActivitySeconds": ["type": "number"],
                        "schedule": stringArray,
                    ],
                ],
                "appearance": ["type": "object"],
            ],
        ]
    }()
}
