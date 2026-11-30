//
//  DockTemplate.swift
//  Docky
//
//  A template is a whole dock look-and-layout in one file: live settings
//  (SettingsRegistry names), an optional theme, and a layout recipe. The
//  recipe uses tokens so templates adapt to the user's own apps:
//
//    "modeSwitcher" "focusTimer" "nudgeAgenda" "nudgeTasks"   fork widgets
//    "calendar" "weather" "systemStatus" "batteries" "nowPlaying" "smartStack"
//    "launchpad" "divider" "spacer" "flexibleSpacer"
//    "currentApps"            the apps and folders already in your dock
//    "app:<bundle id>"        skipped if the app isn't installed
//    "url:<https://…>"        web-link tile
//    "folder:<Name>=<id>,<id>"
//
//  Saved templates store the exact tiles instead (`pinnedItems`).
//

import AppKit
import Foundation

nonisolated struct DockTemplate: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var summary: String?
    var symbol: String?
    var settings: [String: AnyJSON]?
    var themeID: String?
    /// Clear the active theme first (most templates want plain settings).
    var clearsTheme: Bool?
    var recipe: [String]?
    var pinnedItems: [PinnedTileItemJSON]?
    /// Turn modes on/off when applied.
    var enablesModes: Bool?

    nonisolated enum ApplyScope: String, Codable, Sendable {
        /// Settings, theme and layout.
        case everything
        /// Settings and theme; the dock's tiles stay as they are.
        case appearance
    }
}

/// `PinnedTileItem` round-tripped as JSON so saved templates are readable
/// and don't depend on the in-memory type's Codable details.
typealias PinnedTileItemJSON = AnyJSON

/// Snapshot taken before applying a template, for Undo.
nonisolated struct DockSetupSnapshot: Codable, Sendable {
    var date: Date
    var templateName: String
    var settings: [String: AnyJSON]
    var themeID: String?
    var profileID: String
    var pinnedItems: AnyJSON
    var trailingItems: AnyJSON
    var modesEnabled: Bool
}
