//
//  TemplateStore.swift
//  Docky
//
//  Built-in and saved templates, applying them, and undo. Every apply
//  first snapshots the current settings and tiles, so Undo always returns
//  to exactly what was there.
//

import AppKit
import Foundation
import Observation

enum TemplateError: LocalizedError {
    case notFound(String)

    var errorDescription: String? {
        switch self {
        case let .notFound(id): "No template named \"\(id)\"."
        }
    }
}

@Observable
final class TemplateStore {
    static let shared = TemplateStore()

    private(set) var userTemplates: [DockTemplate] = []
    private(set) var undoStack: [DockSetupSnapshot] = []
    private(set) var lastAppliedID: String?

    var allTemplates: [DockTemplate] { BuiltInTemplates.all + userTemplates }

    func isBuiltIn(_ id: String) -> Bool {
        BuiltInTemplates.all.contains { $0.id == id }
    }

    func template(id: String) -> DockTemplate? {
        allTemplates.first { $0.id == id || $0.name.caseInsensitiveCompare(id) == .orderedSame }
    }

    static var directoryURL: URL {
        AppIdentity.supportDirectoryURL.appendingPathComponent("config/templates", isDirectory: true)
    }

    private static var undoURL: URL {
        StatusPublisher.stateDirectoryURL.appendingPathComponent("template-undo.json")
    }

    private var watcher: DirectoryWatcher?

    private init() {}

    func start() {
        reload()
        loadUndo()
        watcher = DirectoryWatcher(url: Self.directoryURL) { [weak self] in self?.reload() }
        watcher?.start()
        // A "My Docky" template of the setup the user arrived with, so the
        // gallery always has a way back to it.
        if !userTemplates.contains(where: { $0.id == "my-docky" }) {
            _ = try? saveCurrent(name: "My BetterDock", id: "my-docky", summary: "Your dock as it was when this fork was installed.")
        }
    }

    func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: Self.directoryURL, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "json" || $0.pathExtension == "dockytemplate" } ?? []
        userTemplates = urls.compactMap { try? JSONDecoder().decode(DockTemplate.self, from: Data(contentsOf: $0)) }
            .sorted { $0.name < $1.name }
    }

    // MARK: Apply

    func apply(id: String, scope: DockTemplate.ApplyScope) throws {
        guard let template = template(id: id) else { throw TemplateError.notFound(id) }
        try apply(template, scope: scope)
    }

    func apply(_ template: DockTemplate, scope: DockTemplate.ApplyScope) throws {
        pushUndo(named: template.name)

        let themes = ThemeManager.shared
        if let themeID = template.themeID {
            themes.setActive(themeID)
        } else if template.clearsTheme == true {
            themes.clearActive()
        }

        for (name, value) in template.settings ?? [:] {
            _ = try? SettingsRegistry.shared.set(name, value: value)
        }

        if let enables = template.enablesModes {
            ModeStore.shared.isEnabled = enables
        }

        if scope == .everything, let items = buildPinnedItems(for: template) {
            replaceActiveTiles(pinned: items)
        }
        lastAppliedID = template.id
        StatusPublisher.shared.scheduleWrite()
    }

    /// Restores the snapshot taken before the last apply.
    @discardableResult
    func undo() -> Bool {
        guard let snapshot = undoStack.popLast() else { return false }
        persistUndo()

        if let themeID = snapshot.themeID {
            ThemeManager.shared.setActive(themeID)
        } else {
            ThemeManager.shared.clearActive()
        }
        for (name, value) in snapshot.settings where name != "profile" && name != "theme" {
            _ = try? SettingsRegistry.shared.set(name, value: value)
        }
        ModeStore.shared.isEnabled = snapshot.modesEnabled
        if ProfileService.shared.profile(id: snapshot.profileID) != nil {
            ProfileService.shared.setActiveProfile(id: snapshot.profileID)
        }
        if let pinned = decodeItems([PinnedTileItem].self, snapshot.pinnedItems),
           let trailing = decodeItems([TrailingTileItem].self, snapshot.trailingItems) {
            replaceActiveTiles(pinned: pinned, trailing: trailing)
        }
        lastAppliedID = nil
        return true
    }

    private func pushUndo(named name: String) {
        let profiles = ProfileService.shared
        let prefs = DockyPreferences.shared
        let snapshot = DockSetupSnapshot(
            date: Date(),
            templateName: name,
            settings: SettingsRegistry.shared.snapshot(),
            themeID: ThemeManager.shared.activeThemeID,
            profileID: profiles.activeProfileID,
            pinnedItems: encodeItems(prefs.pinnedItems),
            trailingItems: encodeItems(prefs.trailingItems),
            modesEnabled: ModeStore.shared.isEnabled
        )
        undoStack.append(snapshot)
        if undoStack.count > 10 { undoStack.removeFirst(undoStack.count - 10) }
        persistUndo()
    }

    private func replaceActiveTiles(pinned: [PinnedTileItem], trailing: [TrailingTileItem]? = nil) {
        let profiles = ProfileService.shared
        guard var profile = profiles.activeProfile else { return }
        profile.pinnedItems = pinned
        if let trailing { profile.trailingItems = trailing }
        profiles.upsertProfile(profile)
    }

    // MARK: Recipes

    private func buildPinnedItems(for template: DockTemplate) -> [PinnedTileItem]? {
        if let exact = template.pinnedItems {
            return decodeItems([PinnedTileItem].self, .array(exact))
        }
        guard let recipe = template.recipe else { return nil }

        let current = baseProfilePinnedItems()
        var items: [PinnedTileItem] = []
        var usedBundles = Set<String>()

        func appendApp(_ bundle: String) {
            guard usedBundles.insert(bundle).inserted,
                  NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil else { return }
            items.append(.app(bundleIdentifier: bundle))
        }

        for token in recipe {
            switch token {
            case "divider":
                if items.last?.kind != .divider, !items.isEmpty { items.append(.divider()) }
            case "spacer": items.append(.spacer())
            case "flexibleSpacer": items.append(.flexibleSpacer())
            case "launchpad": items.append(.launchpad())
            case "smartStack": items.append(.smartStack())
            case "currentApps":
                for item in current {
                    switch item.kind {
                    case .app:
                        if let bundle = item.bundleIdentifier, usedBundles.insert(bundle).inserted { items.append(item) }
                    case .widget where item.widgetKind == .docky(.modeSwitcher):
                        continue
                    case .launchpad where items.contains { $0.kind == .launchpad }:
                        continue
                    case .divider:
                        if items.last?.kind != .divider, !items.isEmpty { items.append(item) }
                    default:
                        items.append(item)
                    }
                }
            case "systemDockApps":
                for bundle in Self.systemDockBundleIdentifiers() { appendApp(bundle) }
            default:
                if let id = DockyWidgetID(rawValue: token) {
                    items.append(id.makePinnedItem())
                } else if let registration = WidgetCatalog.builtInRegistrations.first(where: { $0.kind.rawValue == token }) {
                    items.append(.widget(kind: registration.kind, ownerBundleIdentifier: registration.ownerBundleIdentifier, span: registration.defaultSpan))
                } else if token.hasPrefix("app:") {
                    appendApp(String(token.dropFirst(4)))
                } else if token.hasPrefix("url:") {
                    items.append(DockyWidgetID.webLink.makePinnedItem(settings: ["url": .string(String(token.dropFirst(4)))]))
                } else if token.hasPrefix("folder:") {
                    let spec = token.dropFirst(7).split(separator: "=", maxSplits: 1)
                    if spec.count == 2 {
                        let bundles = spec[1].split(separator: ",").map(String.init)
                        items.append(.appFolder(displayName: String(spec[0]), bundleIdentifiers: bundles))
                    }
                }
            }
        }
        while items.last?.kind == .divider { items.removeLast() }
        return items
    }

    /// The user's own tiles: if a mode currently owns the dock, use the
    /// profile the modes were entered from.
    private func baseProfilePinnedItems() -> [PinnedTileItem] {
        let profiles = ProfileService.shared
        if profiles.activeProfileID.hasPrefix("mode:"),
           let baseID = UserDefaults.standard.string(forKey: "docky.modes.baseProfileID"),
           let base = profiles.profile(id: baseID) {
            return base.pinnedItems
        }
        return DockyPreferences.shared.pinnedItems
    }

    static func systemDockBundleIdentifiers() -> [String] {
        guard let apps = CFPreferencesCopyAppValue("persistent-apps" as CFString, "com.apple.dock" as CFString) as? [[String: Any]] else {
            return []
        }
        return apps.compactMap { ($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String }
    }

    // MARK: Saving

    @discardableResult
    func saveCurrent(name: String, id: String? = nil, summary: String? = nil) throws -> DockTemplate {
        var settings = SettingsRegistry.shared.snapshot()
        settings.removeValue(forKey: "profile")
        settings.removeValue(forKey: "theme")
        let pinned = encodeItems(baseProfilePinnedItems())
        let pinnedArray: [AnyJSON]
        if case let .array(array) = pinned { pinnedArray = array } else { pinnedArray = [] }
        let template = DockTemplate(
            id: id ?? FocusMode.slug(from: name),
            name: name,
            summary: summary ?? "Saved \(DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .short)).",
            symbol: "star.fill",
            settings: settings,
            themeID: ThemeManager.shared.activeThemeID,
            clearsTheme: ThemeManager.shared.activeThemeID == nil,
            recipe: nil,
            pinnedItems: pinnedArray,
            enablesModes: ModeStore.shared.isEnabled
        )
        try FileManager.default.createDirectory(at: Self.directoryURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(template).write(to: Self.directoryURL.appendingPathComponent("\(template.id).json"), options: .atomic)
        reload()
        return template
    }

    func delete(id: String) {
        guard !isBuiltIn(id) else { return }
        try? FileManager.default.removeItem(at: Self.directoryURL.appendingPathComponent("\(id).json"))
        reload()
    }

    /// Exports a template file the user can share.
    func export(id: String, to url: URL) throws {
        guard let template = template(id: id) else { throw TemplateError.notFound(id) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(template).write(to: url, options: .atomic)
    }

    func importTemplate(from url: URL) throws {
        var template = try JSONDecoder().decode(DockTemplate.self, from: Data(contentsOf: url))
        if isBuiltIn(template.id) { template.id += "-imported" }
        try FileManager.default.createDirectory(at: Self.directoryURL, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(template).write(to: Self.directoryURL.appendingPathComponent("\(template.id).json"), options: .atomic)
        reload()
    }

    // MARK: Encoding

    private func encodeItems<T: Encodable>(_ items: T) -> AnyJSON {
        guard let data = try? JSONEncoder().encode(items) else { return .array([]) }
        return (try? JSONDecoder().decode(AnyJSON.self, from: data)) ?? .array([])
    }

    private func decodeItems<T: Decodable>(_ type: T.Type, _ json: AnyJSON) -> T? {
        guard let data = try? JSONEncoder().encode(json) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func loadUndo() {
        let decoder = JSONDecoder()
        guard let data = try? Data(contentsOf: Self.undoURL),
              let stack = try? decoder.decode([DockSetupSnapshot].self, from: data) else { return }
        undoStack = stack
    }

    private func persistUndo() {
        guard let data = try? JSONEncoder().encode(undoStack) else { return }
        try? FileManager.default.createDirectory(at: StatusPublisher.stateDirectoryURL, withIntermediateDirectories: true)
        try? data.write(to: Self.undoURL, options: .atomic)
    }
}
