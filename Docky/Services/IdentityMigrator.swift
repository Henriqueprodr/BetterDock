//
//  IdentityMigrator.swift
//  Docky
//
//  One-time migration from the names this fork used before it became
//  BetterDock (see `AppIdentity.previousIdentities`). On first launch it
//  copies the old preferences domain, the old Application Support folder
//  and the Google sign-in keychain items, so the renamed app opens with
//  the same docks, modes and accounts. Nothing is moved or deleted: the
//  old folder gets a MIGRATED_TO note and keeps working for the old app.
//
//  Must run before `LegacySettingsImporter` and before anything touches
//  `DockyPreferences.shared`, which reads UserDefaults once at init.
//

import Foundation
import Security

enum IdentityMigrator {
    private static let completedKey = "docky.identityMigrationCompleted"
    /// Belongs to the old process (its watchdog session); never copied.
    private static let skippedItems: Set<String> = ["SystemDockVisibilityState.plist", "MIGRATED_TO.txt"]
    private static let keychainServices = ["google-oauth", "google-oauth-configuration"]

    /// Returns a one-line summary, or nil when there was nothing to do.
    @discardableResult
    static func runIfNeeded(defaults: UserDefaults = .standard, fileManager: FileManager = .default) -> String? {
        guard AppIdentity.dataDirectoryOverride == nil else { return nil }
        guard !defaults.bool(forKey: completedKey) else { return nil }
        defer { defaults.set(true, forKey: completedKey) }

        for previous in AppIdentity.previousIdentities where previous.bundleIdentifier != AppIdentity.bundleIdentifier {
            let keys = copyPreferences(from: previous.bundleIdentifier, into: defaults)
            let items = copySupportFolder(named: previous.supportDirectoryName, fileManager: fileManager)
            let secrets = copyKeychainItems(fromServicePrefix: previous.bundleIdentifier)
            if keys + items + secrets > 0 {
                let summary = "Migrated \(keys) settings, \(items) data items and \(secrets) keychain items from \(previous.bundleIdentifier)"
                NSLog("[BetterDock] \(summary)")
                return summary
            }
        }
        return nil
    }

    /// Copies every key of the old domain. Runs once, before the app has
    /// been used under the new name, so the old values win over anything
    /// a CLI run or a first `DockyPreferences` read may already have written.
    static func copyPreferences(from bundleIdentifier: String, into defaults: UserDefaults) -> Int {
        guard let values = CFPreferencesCopyMultiple(
                  nil, bundleIdentifier as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
              ) as? [String: Any],
              values.keys.contains(where: { $0.hasPrefix("docky.") })
        else { return 0 }

        for (key, value) in values {
            defaults.set(value, forKey: key)
        }
        return values.count
    }

    /// Copies the old Application Support folder item by item, skipping
    /// anything that already exists here.
    static func copySupportFolder(named name: String, fileManager: FileManager) -> Int {
        let source = AppIdentity.applicationSupportBaseURL.appendingPathComponent(name, isDirectory: true)
        let destination = AppIdentity.supportDirectoryURL
        guard source.standardizedFileURL != destination.standardizedFileURL,
              let entries = try? fileManager.contentsOfDirectory(atPath: source.path), !entries.isEmpty
        else { return 0 }

        try? fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        var copied = 0
        for entry in entries where !skippedItems.contains(entry) && entry != ".DS_Store" {
            let to = destination.appendingPathComponent(entry)
            guard !fileManager.fileExists(atPath: to.path) else { continue }
            do {
                try fileManager.copyItem(at: source.appendingPathComponent(entry), to: to)
                copied += 1
            } catch {
                NSLog("[BetterDock] Could not copy \(entry) from \(name): \(error.localizedDescription)")
            }
        }
        if copied > 0 {
            let note = "Copied to \(destination.path) by \(AppIdentity.displayName) on \(Date()). This folder was left untouched.\n"
            try? note.write(to: source.appendingPathComponent("MIGRATED_TO.txt"), atomically: true, encoding: .utf8)
        }
        return copied
    }

    /// Copies generic-password items from `<old>.<name>` to the new
    /// service names. macOS may ask once to let BetterDock read them.
    static func copyKeychainItems(fromServicePrefix prefix: String) -> Int {
        var copied = 0
        for name in keychainServices {
            let oldService = "\(prefix).\(name)"
            let newService = AppIdentity.keychainService(name)
            for account in accounts(service: oldService) {
                guard let data = password(service: oldService, account: account) else { continue }
                let attributes: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: newService,
                    kSecAttrAccount as String: account,
                    kSecValueData as String: data,
                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                ]
                if SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess {
                    copied += 1
                }
            }
        }
        return copied
    }

    private static func accounts(service: String) -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]]
        else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }
    }

    private static func password(service: String, account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: true,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }
}
