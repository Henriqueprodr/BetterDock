//
//  LegacySettingsImporter.swift
//  Docky
//
//  One-time migration from an upstream Docky install (gt.quintero.Docky)
//  into this fork's own domain. Copies every `docky.*` preference (layout,
//  folders, profiles, appearance, behavior) and the Themes/Widgets folders,
//  so the first launch of the fork looks exactly like the upstream dock.
//
//  Must run before anything touches `DockyPreferences.shared`, which reads
//  UserDefaults once at init.
//

import Foundation

enum LegacySettingsImporter {
    private static let completedKey = "docky.local.legacyImportCompleted"
    private static let importedKeyCountKey = "docky.local.legacyImportedKeyCount"

    /// Copies upstream settings into this app's domain if this hasn't
    /// happened yet and the fork has no settings of its own.
    static func runIfNeeded(defaults: UserDefaults = .standard) {
        guard AppIdentity.bundleIdentifier != AppIdentity.legacyBundleIdentifier else { return }
        // A data-folder override (demo, testing) never pulls in a real install's settings.
        guard AppIdentity.dataDirectoryOverride == nil else { return }
        guard !defaults.bool(forKey: completedKey) else { return }
        defer { defaults.set(true, forKey: completedKey) }

        let ownHasSettings = defaults.dictionaryRepresentation().keys.contains {
            $0.hasPrefix("docky.") && $0 != completedKey
        }
        if !ownHasSettings {
            let count = importPreferences(into: defaults)
            defaults.set(count, forKey: importedKeyCountKey)
            if count > 0 {
                NSLog("[Docky] Imported \(count) settings from \(AppIdentity.legacyBundleIdentifier)")
            }
        }
        importSupportFolders()
    }

    @discardableResult
    static func importPreferences(into defaults: UserDefaults) -> Int {
        let legacyID = AppIdentity.legacyBundleIdentifier as CFString
        guard let values = CFPreferencesCopyMultiple(
            nil,
            legacyID,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) as? [String: Any] else {
            return 0
        }

        var count = 0
        for (key, value) in values where key.hasPrefix("docky.") {
            defaults.set(value, forKey: key)
            count += 1
        }
        return count
    }

    /// Copies upstream Themes/ and Widgets/ the first time; never the
    /// watchdog state file, which belongs to the upstream process.
    static func importSupportFolders(fileManager: FileManager = .default) {
        let source = AppIdentity.legacySupportDirectoryURL
        let destination = AppIdentity.supportDirectoryURL
        try? fileManager.createDirectory(at: destination, withIntermediateDirectories: true)

        for folder in ["Themes", "Widgets"] {
            let from = source.appendingPathComponent(folder, isDirectory: true)
            let to = destination.appendingPathComponent(folder, isDirectory: true)
            guard fileManager.fileExists(atPath: from.path),
                  !fileManager.fileExists(atPath: to.path) else { continue }
            do {
                try fileManager.copyItem(at: from, to: to)
            } catch {
                NSLog("[Docky] Could not import \(folder) from upstream: \(error.localizedDescription)")
            }
        }
    }
}
