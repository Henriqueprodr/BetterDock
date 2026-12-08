//
//  AppIdentity.swift
//  Docky
//
//  Single source of truth for the identifiers that distinguish BetterDock
//  from an upstream Docky install (bundle id, Application Support folder,
//  URL schemes, keychain services, log subsystem). Everything that used to
//  hard-code "gt.quintero.Docky" or "Application Support/Docky" goes through
//  here so both apps can coexist on one Mac without trampling each other's
//  watchdog state or themes.
//

import Foundation

nonisolated enum AppIdentity {
    static let displayName = "BetterDock"
    static let repositoryURL = URL(string: "https://github.com/Henriqueprodr/BetterDock")!

    /// Bundle id of the upstream app we import settings from.
    static let legacyBundleIdentifier = "gt.quintero.Docky"
    /// Application Support folder name used by upstream.
    static let legacySupportDirectoryName = "Docky"

    /// Names this fork shipped under before it became BetterDock, newest
    /// first. `IdentityMigrator` copies their settings and data on first
    /// launch; nothing else should refer to them.
    static let previousIdentities: [(bundleIdentifier: String, supportDirectoryName: String)] = [
        ("com.local.Docky", "Docky Local"),
    ]

    static let fallbackBundleIdentifier = "io.github.henriqueprodr.betterdock"
    static let supportDirectoryName = "BetterDock"

    /// The scheme registered in Info.plist, plus the schemes of earlier
    /// builds and upstream so existing automations (BTT, Raycast,
    /// Shortcuts) keep working when they're routed here explicitly.
    static let primaryURLScheme = "betterdock"
    static let acceptedURLSchemes: Set<String> = ["betterdock", "docky-local", "docky"]

    /// Overrides the data folder, e.g. to run against a demo copy:
    /// `BETTERDOCK_DATA_DIR=~/tmp/demo open -n BetterDock.app`.
    static let dataDirectoryEnvironmentKey = "BETTERDOCK_DATA_DIR"

    static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? fallbackBundleIdentifier
    }

    /// Logger subsystem for Console.app filtering.
    static let logSubsystem = fallbackBundleIdentifier

    /// Keychain service for one kind of secret, e.g. `google-oauth`.
    static func keychainService(_ name: String) -> String {
        "\(fallbackBundleIdentifier).\(name)"
    }

    static var applicationSupportBaseURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    static var dataDirectoryOverride: URL? {
        guard let path = ProcessInfo.processInfo.environment[dataDirectoryEnvironmentKey], !path.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// `~/Library/Application Support/BetterDock`, or `$BETTERDOCK_DATA_DIR`.
    static var supportDirectoryURL: URL {
        dataDirectoryOverride
            ?? applicationSupportBaseURL.appendingPathComponent(supportDirectoryName, isDirectory: true)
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
