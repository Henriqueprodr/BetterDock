//
//  ModeStore.swift
//  Docky
//
//  Owns the mode files, which mode is active, the friction countdown when
//  switching into a gated mode, and the focus-session timer. Activating a
//  mode swaps the dock to the mode's apps, applies its appearance, and
//  runs its enter/exit actions.
//

import AppKit
import Foundation
import Observation

@Observable
final class ModeStore {
    static let shared = ModeStore()

    struct PendingSwitch: Equatable {
        let targetID: String
        let startedAt: Date
        let duration: TimeInterval
        let allowsSkip: Bool

        var endsAt: Date { startedAt.addingTimeInterval(duration) }

        func remaining(at date: Date = Date()) -> TimeInterval {
            max(0, endsAt.timeIntervalSince(date))
        }

        func progress(at date: Date = Date()) -> Double {
            guard duration > 0 else { return 1 }
            return min(1, max(0, date.timeIntervalSince(startedAt) / duration))
        }
    }

    struct FocusSession: Equatable, Codable {
        let modeID: String?
        let startedAt: Date
        let endsAt: Date

        func remaining(at date: Date = Date()) -> TimeInterval { max(0, endsAt.timeIntervalSince(date)) }

        func progress(at date: Date = Date()) -> Double {
            let total = endsAt.timeIntervalSince(startedAt)
            guard total > 0 else { return 1 }
            return min(1, max(0, date.timeIntervalSince(startedAt) / total))
        }
    }

    enum SwitchSource: String {
        case user, agent, classifier, schedule, notification
    }

    private(set) var modes: [FocusMode] = []
    private(set) var activeModeID: String?
    private(set) var pendingSwitch: PendingSwitch?
    private(set) var focusSession: FocusSession?
    /// Bumped whenever modes reload from disk, for views that cache.
    private(set) var revision = 0
    /// Latest problem reading a mode file, surfaced in Settings.
    private(set) var loadErrors: [String] = []

    var activeMode: FocusMode? {
        activeModeID.flatMap { id in modes.first { $0.id == id } }
    }

    func mode(id: String) -> FocusMode? {
        modes.first { $0.id == id }
    }

    /// One mode is always active while modes are on. When none has been
    /// chosen (first launch, the active one deleted), it's Break, or the
    /// first mode if Break is gone.
    static let fallbackModeID = "break"

    var fallbackMode: FocusMode? {
        mode(id: Self.fallbackModeID) ?? modes.first
    }

    /// Modes the user switches between are on unless disabled in Settings.
    var isEnabled: Bool {
        get { defaults.object(forKey: Keys.enabled) as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: Keys.enabled)
            if newValue {
                defaults.removeObject(forKey: Keys.switcherInstalled)
                ensureSwitcherOnBaseDock()
                ensureActiveMode(source: .user)
            } else {
                cancelPendingSwitch()
                activate(nil, source: .user)
                removeSwitcherFromBaseDock()
            }
            ModeHotKeyService.shared.refresh()
        }
    }

    /// Focus Mode enables active off-task drift watching, drift nudges, and
    /// entry friction waits (like the 30s wait for Social). Defaults to false
    /// so modes act purely as dock organizers unless explicitly enabled.
    var isFocusModeEnabled: Bool {
        get { defaults.object(forKey: Keys.focusModeEnabled) as? Bool ?? false }
        set {
            defaults.set(newValue, forKey: Keys.focusModeEnabled)
            if !newValue {
                cancelPendingSwitch()
            }
            ActivityEngine.shared.refreshMonitoringState()
            StatusPublisher.shared.scheduleWrite()
        }
    }

    /// Whether clicking the active mode starts/toggles a focus timer.
    var startsTimerOnModeClick: Bool {
        get { defaults.object(forKey: Keys.startsTimerOnModeClick) as? Bool ?? false }
        set {
            defaults.set(newValue, forKey: Keys.startsTimerOnModeClick)
            StatusPublisher.shared.scheduleWrite()
        }
    }

    /// Whether the mode switcher displays adjacent mode icons alongside the
    /// active mode, or collapses to a single active-mode button.
    var showsAdjacentModesInSwitcher: Bool {
        get { defaults.object(forKey: Keys.showsAdjacentModesInSwitcher) as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: Keys.showsAdjacentModesInSwitcher)
            TileStore.shared.refresh()
            StatusPublisher.shared.scheduleWrite()
        }
    }

    static var directoryURL: URL {
        AppIdentity.supportDirectoryURL.appendingPathComponent("config/modes", isDirectory: true)
    }

    private static var historyDirectoryURL: URL {
        AppIdentity.supportDirectoryURL.appendingPathComponent("config/.history/modes", isDirectory: true)
    }

    private enum Keys {
        static let activeModeID = "docky.modes.activeID"
        static let baseProfileID = "docky.modes.baseProfileID"
        static let seeded = "docky.modes.seeded"
        static let enabled = "docky.modes.enabled"
        static let focusModeEnabled = "docky.modes.focusModeEnabled"
        static let startsTimerOnModeClick = "docky.modes.startsTimerOnModeClick"
        static let showsAdjacentModesInSwitcher = "docky.modes.showsAdjacentModesInSwitcher"
        static let focusSession = "docky.modes.focusSession"
        static let appearanceRestore = "docky.modes.appearanceRestore"
        static let switcherInstalled = "docky.modes.switcherInstalled"
        static let autoActivateMigrated = "docky.modes.autoActivateMigrated"
        static let launchpadMigrated = "docky.modes.launchpadMigratedV1"
        static let persistentDockMigrated = "docky.modes.persistentDockMigratedV1"
        static let lastSyncedDockPrefix = "docky.modes.lastSyncedDock."
    }

    private let defaults = UserDefaults.standard
    private var watcher: DirectoryWatcher?
    private var pendingTask: Task<Void, Never>?
    private var focusTask: Task<Void, Never>?
    private var isWritingFiles = false
    private var started = false
    /// Set once the saved active mode is restored, so loading files during
    /// startup doesn't jump to the fallback first.
    private var isReady = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        seedIfNeeded()
        writeSchemaFile()
        reload()
        migrateAutoActivation()
        activeModeID = defaults.string(forKey: Keys.activeModeID).flatMap { id in modes.contains { $0.id == id } ? id : nil }
        isReady = true
        migratePersistentDocksIfNeeded()
        migrateLaunchpadAcrossProfilesIfNeeded()
        if let data = defaults.data(forKey: Keys.focusSession),
           let session = try? JSONDecoder().decode(FocusSession.self, from: data),
           session.endsAt > Date() {
            focusSession = session
            scheduleFocusEnd()
        }
        watcher = DirectoryWatcher(url: Self.directoryURL) { [weak self] in
            guard let self, !self.isWritingFiles else { return }
            self.reload()
        }
        watcher?.start()
        if !isEnabled, activeModeID != nil {
            // Modes were turned off while one was active: back to the Everyday dock.
            activate(nil, source: .user)
        } else if let active = activeMode,
                  ProfileService.shared.activeProfileID.hasPrefix("mode:"),
                  ProfileService.shared.activeProfileID != Self.managedProfileID(for: active.id) {
            // Showing another mode's dock (saved by an older build): fix it.
            applyDock(for: active)
        }
        ensureSwitcherOnBaseDock()
        ensureActiveMode(source: .user)
    }

    /// Activates the fallback mode when modes are on but none is active.
    private func ensureActiveMode(source: SwitchSource) {
        guard isEnabled, isReady, activeModeID == nil, let fallback = fallbackMode else { return }
        cancelPendingSwitch()
        activate(fallback.id, source: source)
    }

    // MARK: Switcher on the Everyday dock

    /// The Everyday dock: the remembered base while a mode is active,
    /// otherwise whatever profile is active now. Modes without a dock of
    /// their own show it, and `folder:` entries borrow its folders.
    private var baseProfileID: String {
        if activeModeID != nil, let base = defaults.string(forKey: Keys.baseProfileID) { return base }
        return ProfileService.shared.activeProfileID
    }

    var baseProfile: DockProfile? {
        ProfileService.shared.profile(id: baseProfileID)
    }

    /// Without the switcher on the Everyday dock there is no way into a
    /// mode, so it goes at the leading edge once. Removing it by hand
    /// sticks; turning modes off and on again puts it back.
    func ensureSwitcherOnBaseDock() {
        guard isEnabled, !defaults.bool(forKey: Keys.switcherInstalled) else { return }
        let profiles = ProfileService.shared
        guard var base = profiles.profile(id: baseProfileID), !base.id.hasPrefix("mode:") else { return }
        defaults.set(true, forKey: Keys.switcherInstalled)
        guard !base.pinnedItems.contains(where: Self.isSwitcher) else { return }
        var leading: [PinnedTileItem] = []
        if !base.pinnedItems.contains(where: Self.isLaunchpad) {
            leading.append(contentsOf: [.launchpad(), .divider()])
        }
        leading.append(contentsOf: [DockyWidgetID.modeSwitcher.makePinnedItem(), .divider()])
        base.pinnedItems.insert(contentsOf: leading, at: 0)
        profiles.upsertProfile(base)
    }

    private func removeSwitcherFromBaseDock() {
        let profiles = ProfileService.shared
        guard var base = profiles.profile(id: baseProfileID),
              let index = base.pinnedItems.firstIndex(where: Self.isSwitcher) else { return }
        base.pinnedItems.remove(at: index)
        if index < base.pinnedItems.count, base.pinnedItems[index].kind == .divider {
            base.pinnedItems.remove(at: index)
        }
        profiles.upsertProfile(base)
    }

    private static func isSwitcher(_ item: PinnedTileItem) -> Bool {
        item.kind == .widget && item.widgetKind == .docky(.modeSwitcher)
    }

    private static func isLaunchpad(_ item: PinnedTileItem) -> Bool {
        item.kind == .launchpad
    }

    // MARK: Files

    func reload() {
        let fileManager = FileManager.default
        let urls = (try? fileManager.contentsOfDirectory(at: Self.directoryURL, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix("_") } ?? []
        var loaded: [FocusMode] = []
        var errors: [String] = []
        let decoder = JSONDecoder()
        for url in urls {
            do {
                let data = try Data(contentsOf: url)
                var mode = try decoder.decode(FocusMode.self, from: data)
                if mode.id.isEmpty { mode.id = url.deletingPathExtension().lastPathComponent }
                loaded.append(mode)
            } catch {
                errors.append("\(url.lastPathComponent): \(Self.describe(error))")
            }
        }
        var seen = Set<String>()
        loaded = loaded.filter { seen.insert($0.id).inserted }
        loaded.sort { ($0.order ?? Int.max, $0.name) < ($1.order ?? Int.max, $1.name) }

        if loaded != modes { modes = loaded }
        loadErrors = errors
        revision += 1

        if let activeModeID, !modes.contains(where: { $0.id == activeModeID }) {
            // The active mode's file is gone: on to the fallback.
            self.activeModeID = nil
            defaults.removeObject(forKey: Keys.activeModeID)
            ensureActiveMode(source: .user)
        } else if activeModeID == nil {
            ensureActiveMode(source: .user)
        } else if let active = activeMode, active.profileID == nil {
            // Reconcile only if the mode's `apps.dock` config itself changed.
            syncManagedProfileIfConfigChanged(for: active, activate: false)
        }
        StatusPublisher.shared.scheduleWrite()
    }

    /// Writes (creates or replaces) a mode file. The previous version is
    /// kept under `config/.history` so agent edits can be undone.
    @discardableResult
    func save(_ mode: FocusMode) throws -> FocusMode {
        let normalized = mode.normalized()
        try FileManager.default.createDirectory(at: Self.directoryURL, withIntermediateDirectories: true)
        let url = fileURL(for: normalized.id)
        archiveExisting(at: url, id: normalized.id)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(normalized)
        isWritingFiles = true
        defer { isWritingFiles = false }
        try data.write(to: url, options: .atomic)
        reload()
        return normalized
    }

    func delete(id: String) throws {
        let url = fileURL(for: id)
        archiveExisting(at: url, id: id)
        if activeModeID == id {
            // Deleting the active mode: move to the fallback (or any other
            // mode) first, so its exit actions run.
            let next = fallbackMode.flatMap { $0.id == id ? nil : $0 } ?? modes.first { $0.id != id }
            cancelPendingSwitch()
            activate(next?.id, source: .user)
        }
        isWritingFiles = true
        defer { isWritingFiles = false }
        try FileManager.default.removeItem(at: url)
        reload()
    }

    /// Restores the newest archived version of a mode.
    func undoLastChange(id: String) throws -> Bool {
        let dir = Self.historyDirectoryURL.appendingPathComponent(id, isDirectory: true)
        guard let newest = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).first else { return false }
        isWritingFiles = true
        defer { isWritingFiles = false }
        let destination = fileURL(for: id)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: newest, to: destination)
        reload()
        return true
    }

    func fileURL(for id: String) -> URL {
        Self.directoryURL.appendingPathComponent("\(FocusMode.slug(from: id)).json")
    }

    private func archiveExisting(at url: URL, id: String) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let dir = Self.historyDirectoryURL.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        try? FileManager.default.copyItem(at: url, to: dir.appendingPathComponent("\(stamp).json"))
        // Keep the last 20 versions per mode.
        if let versions = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .sorted(by: { $0.lastPathComponent > $1.lastPathComponent }), versions.count > 20 {
            versions.dropFirst(20).forEach { try? FileManager.default.removeItem(at: $0) }
        }
    }

    private func seedIfNeeded() {
        guard !defaults.bool(forKey: Keys.seeded) else { return }
        defaults.set(true, forKey: Keys.seeded)
        let existing = (try? FileManager.default.contentsOfDirectory(atPath: Self.directoryURL.path)) ?? []
        guard existing.filter({ $0.hasSuffix(".json") && !$0.hasPrefix("_") }).isEmpty else { return }
        for mode in SeedModes.all {
            _ = try? save(mode)
        }
    }

    /// Modes seeded before auto-activation existed never switch on by
    /// themselves. Adds it once to the seeded work modes that have no
    /// `autoActivate` of their own; later edits are left alone.
    private func migrateAutoActivation() {
        guard !defaults.bool(forKey: Keys.autoActivateMigrated) else { return }
        defaults.set(true, forKey: Keys.autoActivateMigrated)
        for id in SeedModes.autoActivatingIDs {
            guard var mode = mode(id: id), mode.autoActivate == nil else { continue }
            mode.autoActivate = .init(onActivitySeconds: SeedModes.autoActivateSeconds)
            _ = try? save(mode)
        }
    }

    private func writeSchemaFile() {
        let url = Self.directoryURL.appendingPathComponent("_schema.json")
        guard let data = try? JSONSerialization.data(
            withJSONObject: FocusModeSchema.json,
            options: [.prettyPrinted, .sortedKeys]
        ) else { return }
        try? FileManager.default.createDirectory(at: Self.directoryURL, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    private static func describe(_ error: Error) -> String {
        if let decoding = error as? DecodingError {
            switch decoding {
            case let .keyNotFound(key, _): return "missing \"\(key.stringValue)\""
            case let .typeMismatch(_, context), let .valueNotFound(_, context), let .dataCorrupted(context):
                let path = context.codingPath.map(\.stringValue).joined(separator: ".")
                return path.isEmpty ? context.debugDescription : "\(path): \(context.debugDescription)"
            @unknown default: return error.localizedDescription
            }
        }
        return error.localizedDescription
    }

    // MARK: Switching

    /// Switches modes, applying the target's entry friction. There's no
    /// switching to "no mode": one is always active while modes are on.
    func requestSwitch(to id: String, source: SwitchSource, bypassFriction: Bool = false) {
        if source == .user {
            StartMenuService.shared.dismiss()
        }
        guard id != activeModeID else {
            cancelPendingSwitch()
            return
        }
        guard let target = mode(id: id) else { return }

        if let pendingSwitch, pendingSwitch.targetID == id {
            if pendingSwitch.allowsSkip || bypassFriction { completePendingSwitch() }
            return
        }

        let seconds = target.resolvedFrictionSeconds
        if !bypassFriction, seconds > 0, frictionApplies(to: target) {
            beginCountdown(to: target, seconds: seconds)
        } else {
            cancelPendingSwitch()
            activate(id, source: source)
        }
    }

    /// "Stay": cancel a pending gated switch.
    func cancelPendingSwitch() {
        pendingTask?.cancel()
        pendingTask = nil
        if pendingSwitch != nil { pendingSwitch = nil }
        StatusPublisher.shared.scheduleWrite()
    }

    func completePendingSwitch() {
        guard let pendingSwitch else { return }
        let target = pendingSwitch.targetID
        cancelPendingSwitch()
        activate(target, source: .user)
    }

    private func frictionApplies(to target: FocusMode) -> Bool {
        guard isFocusModeEnabled else { return false }
        switch target.entryFriction?.when ?? .always {
        case .always: return true
        case .leavingFocusMode: return activeMode?.hasDriftDetection == true || focusSession != nil
        case .duringFocusSession: return focusSession != nil
        }
    }

    private func beginCountdown(to target: FocusMode, seconds: TimeInterval) {
        pendingTask?.cancel()
        let pending = PendingSwitch(
            targetID: target.id,
            startedAt: Date(),
            duration: seconds,
            allowsSkip: target.entryFriction?.allowSkip ?? false
        )
        pendingSwitch = pending
        pendingTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.pendingSwitch == pending else { return }
            self.completePendingSwitch()
        }
        StatusPublisher.shared.scheduleWrite()
    }

    private func activate(_ id: String?, source: SwitchSource) {
        let previous = activeMode
        let next = id.flatMap { mode(id: $0) }

        if let previous {
            ModeActionRunner.run(previous.onExit ?? [], for: previous)
        }

        // Remember the Everyday dock when entering modes from it.
        let current = ProfileService.shared.activeProfileID
        if previous == nil, next != nil, !current.hasPrefix("mode:") {
            defaults.set(current, forKey: Keys.baseProfileID)
        }

        activeModeID = next?.id
        if let next {
            defaults.set(next.id, forKey: Keys.activeModeID)
        } else {
            defaults.removeObject(forKey: Keys.activeModeID)
        }

        applyDock(for: next)
        applyAppearance(for: next, previous: previous)

        if let next {
            ModeActionRunner.run(next.onEnter ?? [], for: next)
            if startsTimerOnModeClick,
               let minutes = next.focusTimer?.defaultMinutes,
               focusSession != nil, focusSession?.modeID != next.id {
                startFocus(minutes: minutes)
            }
        }

        ModeEvents.post(.modeChanged(from: previous?.id, to: next?.id, source: source))
        StatusPublisher.shared.scheduleWrite()
    }

    // MARK: Dock

    static func managedProfileID(for modeID: String) -> String { "mode:\(modeID)" }

    private func applyDock(for mode: FocusMode?) {
        let profiles = ProfileService.shared
        let restoreBase = {
            if let base = self.defaults.string(forKey: Keys.baseProfileID), profiles.profile(id: base) != nil {
                profiles.setActiveProfile(id: base)
            }
        }
        guard let mode else {
            restoreBase()
            return
        }
        if let profileID = mode.profileID, profiles.profile(id: profileID) != nil {
            profiles.setActiveProfile(id: profileID)
        } else {
            syncManagedProfileIfConfigChanged(for: mode, activate: true)
        }
    }

    private func lastSyncedDockKey(for modeID: String) -> String {
        Keys.lastSyncedDockPrefix + modeID
    }

    private func lastSyncedDockEntries(for modeID: String) -> [String]? {
        defaults.stringArray(forKey: lastSyncedDockKey(for: modeID))
    }

    private func setLastSyncedDockEntries(_ entries: [String], for modeID: String) {
        defaults.set(entries, forKey: lastSyncedDockKey(for: modeID))
    }

    /// Ensures every mode has a persistent `mode:<id>` profile that survives
    /// mode switches without wiping user-kept apps, dividers, or widgets.
    private func migratePersistentDocksIfNeeded() {
        guard !defaults.bool(forKey: Keys.persistentDockMigrated) else { return }
        defaults.set(true, forKey: Keys.persistentDockMigrated)
        let profiles = ProfileService.shared
        for mode in modes where mode.profileID == nil {
            let managedID = Self.managedProfileID(for: mode.id)
            if profiles.profile(id: managedID) != nil {
                setLastSyncedDockEntries(mode.apps?.dock ?? [], for: mode.id)
            } else {
                createManagedProfile(for: mode, activate: false)
            }
        }
    }

    /// One-time migration: adds Docky's Launchpad + divider right of Finder
    /// (before the mode switcher) across Everyday and all mode profiles.
    /// Users can still remove Launchpad per-mode afterwards.
    private func migrateLaunchpadAcrossProfilesIfNeeded() {
        guard !defaults.bool(forKey: Keys.launchpadMigrated) else { return }
        defaults.set(true, forKey: Keys.launchpadMigrated)
        let profiles = ProfileService.shared
        for var profile in profiles.profiles {
            guard profile.id == baseProfileID || profile.id.hasPrefix("mode:") else { continue }
            var changed = false
            if !profile.pinnedItems.contains(where: Self.isLaunchpad) {
                let insertAt = profile.pinnedItems.firstIndex(where: Self.isSwitcher) ?? 0
                profile.pinnedItems.insert(contentsOf: [.launchpad(), .divider()], at: insertAt)
                changed = true
            }
            if let switcherIdx = profile.pinnedItems.firstIndex(where: Self.isSwitcher) {
                let nextIdx = switcherIdx + 1
                if nextIdx >= profile.pinnedItems.count || profile.pinnedItems[nextIdx].kind != .divider {
                    // Keep any leading widgets (e.g. Social's Calendar/Tasks) intact if a divider already follows them,
                    // otherwise ensure a divider separates the mode section from mode apps.
                    let hasEarlyDivider = profile.pinnedItems.dropFirst(nextIdx).prefix(4).contains { $0.kind == .divider }
                    if !hasEarlyDivider {
                        profile.pinnedItems.insert(.divider(), at: nextIdx)
                        changed = true
                    }
                }
            }
            if changed {
                profiles.upsertProfile(profile)
            }
        }
    }

    /// Creates a `mode:<id>` profile on first visit, or reconciles only
    /// changes to `mode.apps.dock` without clobbering user customizations.
    private func syncManagedProfileIfConfigChanged(for mode: FocusMode, activate: Bool) {
        let profiles = ProfileService.shared
        let managedID = Self.managedProfileID(for: mode.id)
        guard var existing = profiles.profile(id: managedID) else {
            createManagedProfile(for: mode, activate: activate)
            return
        }

        let currentEntries = mode.apps?.dock ?? []
        let previousEntries = lastSyncedDockEntries(for: mode.id) ?? currentEntries
        if currentEntries != previousEntries {
            let baseID = defaults.string(forKey: Keys.baseProfileID) ?? profiles.activeProfileID
            let base = profiles.profile(id: baseID) ?? profiles.activeProfile
            let removed = Set(previousEntries).subtracting(currentEntries)
            let added = currentEntries.filter { !previousEntries.contains($0) }

            if !removed.isEmpty {
                existing.pinnedItems.removeAll { item in
                    removed.contains { Self.pinnedItem(item, matchesDockEntry: $0) }
                }
            }
            for entry in added {
                if let pinnedItem = Self.pinnedItem(fromDockEntry: entry, base: base),
                   !existing.pinnedItems.contains(where: { Self.pinnedItem($0, matchesDockEntry: entry) }) {
                    existing.pinnedItems.append(pinnedItem)
                }
            }
            setLastSyncedDockEntries(currentEntries, for: mode.id)
            profiles.upsertProfile(existing)
        }

        if activate {
            profiles.setActiveProfile(id: managedID)
        }
    }

    private func createManagedProfile(for mode: FocusMode, activate: Bool) {
        let profiles = ProfileService.shared
        let baseID = defaults.string(forKey: Keys.baseProfileID) ?? profiles.activeProfileID
        let base = profiles.profile(id: baseID) ?? profiles.activeProfile

        var pinned: [PinnedTileItem] = [
            .launchpad(),
            .divider(),
        ]
        let baseSwitcher = base?.pinnedItems.first { $0.kind == .widget && $0.widgetKind == .docky(.modeSwitcher) }
        pinned.append(baseSwitcher ?? DockyWidgetID.modeSwitcher.makePinnedItem())
        pinned.append(.divider())

        let dockEntries = mode.apps?.dock ?? []
        if !dockEntries.isEmpty {
            for entry in dockEntries {
                if let item = Self.pinnedItem(fromDockEntry: entry, base: base) {
                    pinned.append(item)
                }
            }
        } else if let base {
            // Modes without their own `apps.dock` (e.g. Gaming, Break) start
            // from the Everyday dock's items past its switcher/launchpad so
            // they're never empty, while remaining independently editable.
            let skipLeading: Set<PinnedTileItemKind> = [.launchpad, .divider]
            let tailStart = base.pinnedItems.firstIndex(where: Self.isSwitcher).map { $0 + 1 } ?? 0
            let tail = base.pinnedItems.dropFirst(tailStart).drop(while: { skipLeading.contains($0.kind) })
            pinned.append(contentsOf: tail)
        }

        let profile = DockProfile(
            id: Self.managedProfileID(for: mode.id),
            name: mode.name,
            symbolName: mode.resolvedSymbol,
            pinnedItems: pinned,
            trailingItems: base?.trailingItems ?? [],
            widgetPlacements: [],
            appWidgetDisplays: [],
            hiddenAppBundleIdentifiers: base?.hiddenAppBundleIdentifiers ?? []
        )
        setLastSyncedDockEntries(dockEntries, for: mode.id)
        profiles.upsertProfile(profile)
        if activate { profiles.setActiveProfile(id: profile.id) }
    }

    private static func pinnedItem(fromDockEntry entry: String, base: DockProfile?) -> PinnedTileItem? {
        if let folderName = folderName(fromDockEntry: entry) {
            return base?.pinnedItems.first(where: {
                $0.kind == .appFolder
                    && $0.folderDisplayName?.trimmingCharacters(in: .whitespaces)
                        .caseInsensitiveCompare(folderName) == .orderedSame
            })
        } else if entry.hasPrefix("http://") || entry.hasPrefix("https://") {
            return DockyWidgetID.webLink.makePinnedItem(settings: ["url": .string(entry)])
        } else {
            // Mode files are shared and agent-written; skip apps this Mac doesn't have.
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry) != nil else { return nil }
            return .app(bundleIdentifier: entry)
        }
    }

    private static func pinnedItem(_ item: PinnedTileItem, matchesDockEntry entry: String) -> Bool {
        if let folderName = folderName(fromDockEntry: entry) {
            return item.kind == .appFolder
                && item.folderDisplayName?.trimmingCharacters(in: .whitespaces)
                    .caseInsensitiveCompare(folderName) == .orderedSame
        } else if entry.hasPrefix("http://") || entry.hasPrefix("https://") {
            return item.kind == .widget
                && item.widgetKind == .docky(.webLink)
                && item.widgetSettings?["url"]?.stringValue == entry
        } else {
            return item.kind == .app && item.bundleIdentifier == entry
        }
    }

    /// `folder:<name>` in `apps.dock` names a folder on the Everyday dock.
    static func folderName(fromDockEntry entry: String) -> String? {
        let prefix = "folder:"
        guard entry.lowercased().hasPrefix(prefix) else { return nil }
        let name = entry.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    // MARK: Appearance

    private func applyAppearance(for mode: FocusMode?, previous: FocusMode?) {
        let registry = SettingsRegistry.shared
        // Restore what the previous mode changed.
        if let data = defaults.data(forKey: Keys.appearanceRestore),
           let restore = try? JSONDecoder().decode([String: AnyJSON].self, from: data) {
            for (key, value) in restore { _ = try? registry.set(key, value: value) }
            defaults.removeObject(forKey: Keys.appearanceRestore)
        }
        guard let overrides = mode?.appearance, !overrides.isEmpty else { return }
        var restore: [String: AnyJSON] = [:]
        for (key, value) in overrides {
            if let current = registry.get(key) { restore[key] = current }
            _ = try? registry.set(key, value: value)
        }
        if let data = try? JSONEncoder().encode(restore) {
            defaults.set(data, forKey: Keys.appearanceRestore)
        }
    }

    // MARK: Focus sessions

    func startFocus(minutes: Double) {
        let session = FocusSession(
            modeID: activeModeID,
            startedAt: Date(),
            endsAt: Date().addingTimeInterval(max(1, minutes) * 60)
        )
        focusSession = session
        if let data = try? JSONEncoder().encode(session) { defaults.set(data, forKey: Keys.focusSession) }
        scheduleFocusEnd()
        ModeEvents.post(.focusStarted(minutes: minutes))
        StatusPublisher.shared.scheduleWrite()
    }

    func stopFocus() {
        focusTask?.cancel()
        focusTask = nil
        guard focusSession != nil else { return }
        focusSession = nil
        defaults.removeObject(forKey: Keys.focusSession)
        ModeEvents.post(.focusEnded(completed: false))
        StatusPublisher.shared.scheduleWrite()
    }

    func toggleFocus() {
        StartMenuService.shared.dismiss()
        if focusSession != nil {
            stopFocus()
        } else {
            startFocus(minutes: activeMode?.focusTimer?.defaultMinutes ?? 50)
        }
    }

    private func scheduleFocusEnd() {
        focusTask?.cancel()
        guard let session = focusSession else { return }
        focusTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(session.remaining()))
            guard !Task.isCancelled, let self, self.focusSession == session else { return }
            self.focusSession = nil
            self.defaults.removeObject(forKey: Keys.focusSession)
            ModeEvents.post(.focusEnded(completed: true))
            NSSound(named: "Glass")?.play()
            StatusPublisher.shared.scheduleWrite()
        }
    }
}

/// App-wide mode events (consumed by the activity engine, notification
/// hub, status file and UI).
enum ModeEvents {
    enum Event {
        case modeChanged(from: String?, to: String?, source: ModeStore.SwitchSource)
        case focusStarted(minutes: Double)
        case focusEnded(completed: Bool)
    }

    static let notification = Notification.Name("DockyModeEvent")

    static func post(_ event: Event) {
        NotificationCenter.default.post(name: notification, object: nil, userInfo: ["event": event])
    }
}
