//
//  AppIdentity.swift
//  Docky
//
//  Single source of truth for the identifiers that distinguish this fork
//  from an upstream Docky install (bundle id, Application Support folder,
//  URL schemes). Everything that used to hard-code "gt.quintero.Docky" or
//  "Application Support/Docky" goes through here so both apps can coexist
//  on one Mac without trampling each other's watchdog state or themes.
//

import Foundation

nonisolated enum AppIdentity {
    /// Bundle id of the upstream app we migrate settings from.
    static let legacyBundleIdentifier = "gt.quintero.Docky"
    /// Application Support folder name used by upstream.
    static let legacySupportDirectoryName = "Docky"

    static let fallbackBundleIdentifier = "com.local.Docky"
    static let supportDirectoryName = "Docky Local"

    /// The scheme registered in Info.plist, plus the upstream scheme so
    /// existing automations (BTT, Raycast, Shortcuts) keep working when
    /// they're routed here explicitly.
    static let primaryURLScheme = "docky-local"
    static let acceptedURLSchemes: Set<String> = ["docky-local", "docky"]

    static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? fallbackBundleIdentifier
    }

    static var applicationSupportBaseURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    /// `~/Library/Application Support/Docky Local`
    static var supportDirectoryURL: URL {
        applicationSupportBaseURL.appendingPathComponent(supportDirectoryName, isDirectory: true)
    }

    /// `~/Library/Application Support/Docky` (upstream)
    static var legacySupportDirectoryURL: URL {
        applicationSupportBaseURL.appendingPathComponent(legacySupportDirectoryName, isDirectory: true)
    }

    static func isDockyURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return acceptedURLSchemes.contains(scheme)
    }
}
