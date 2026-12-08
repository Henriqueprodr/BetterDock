//
//  SystemDockVisibilityService.swift
//  Docky
//
//  Hides the macOS Dock by writing to com.apple.dock preferences
//  (autohide on, large delay, instant animation, no bouncing, no launch
//  animation). The user's previous values are snapshotted before the first
//  overwrite so they can be restored when the preference is turned off or
//  when Docky quits.
//
//  The Dock ignores `autohide-delay` on fullscreen Spaces, in Mission
//  Control and in App Exposé, and nothing short of disabling SIP stops it
//  drawing there. So besides hiding it, the system Dock is also shrunk to
//  its minimum tile size with magnification off, and moved to an edge
//  Docky doesn't use. When it does leak it's a 16 pt strip out of the way
//  instead of a full-size Dock on top of Docky. Values that drift (another
//  tool or System Settings rewriting them) are re-asserted.
//

import AppKit
import Darwin
import Foundation

final class SystemDockVisibilityService {
    static let shared = SystemDockVisibilityService()

    private static let dockDomain = "com.apple.dock" as CFString
    private static let snapshotKey = "docky.systemDockVisibilitySnapshot"
    private static let snapshotNullMarker = "__docky_null__"
    private static let stateFilename = "SystemDockVisibilityState.plist"
    private static let fallbackBundleIdentifier = AppIdentity.fallbackBundleIdentifier
    private static let watchdogAppName = "BetterDockWatchdog.app"

    private static let managedKeys: [String] = [
        "orientation",
        "autohide",
        "autohide-delay",
        "autohide-time-modifier",
        "no-bouncing",
        "launchanim",
        "tilesize",
        "largesize",
        "magnification",
        "show-recents"
    ]

    /// `autohide-time-modifier` stays 0: it scales the hide animation as
    /// well as the reveal, so a large value would leave a leaked Dock
    /// crawling back out for minutes.
    private static let hiddenValues: [String: CFPropertyList] = [
        "autohide": true as CFBoolean,
        "autohide-delay": 1000.0 as CFNumber,
        "autohide-time-modifier": 0.0 as CFNumber,
        "no-bouncing": true as CFBoolean,
        "launchanim": false as CFBoolean,
        "tilesize": 16.0 as CFNumber,
        "largesize": 16.0 as CFNumber,
        "magnification": false as CFBoolean,
        "show-recents": false as CFBoolean
    ]

    private static let dockPrefChangedNotification = Notification.Name("com.apple.dock.prefchanged")
    /// Restarting the Dock flashes every minimized window, so drift that
    /// needs a restart is fixed at most this often.
    private static let minimumRestartInterval: TimeInterval = 30

    private let defaults = UserDefaults.standard
    private let sessionID = UUID().uuidString.lowercased()
    private var isWatchdogLaunchPendingOrRunning = false
    private var isSuppressing = false
    private var suppressionOrientation: String?
    private var driftObserver: NSObjectProtocol?
    private var driftWorkItem: DispatchWorkItem?
    private var lastRestartDate: Date?

    private init() {}

    private struct VisibilityState {
        let active: Bool
        let ownerPID: pid_t
        let sessionID: String
        let snapshot: [String: Any]?
    }

    var hasSnapshot: Bool {
        defaults.dictionary(forKey: Self.snapshotKey) != nil
    }

    func recoverStaleSnapshotIfNeeded() {
        let state = readVisibilityState()
        let hasStaleActiveState = state?.active == true && !isProcessRunning(state?.ownerPID ?? 0)
        let hasLegacySnapshot = state?.active != true && hasSnapshot

        guard hasStaleActiveState || hasLegacySnapshot else {
            return
        }

        let snapshot = defaults.dictionary(forKey: Self.snapshotKey) ?? state?.snapshot
        restore(using: snapshot)
    }

    /// Hides and shrinks the system Dock, moving it to the edge opposite
    /// `dockyEdge`. One Dock restart; later edge changes apply live.
    func hide(awayFrom dockyEdge: ResolvedDockWindowPosition?) {
        let snapshot = resolvedSnapshot()
        writeActiveState(snapshot: snapshot)
        startWatchdogIfNeeded()
        suppressionOrientation = dockyEdge.map(Self.systemDockOrientation(awayFrom:))
        applyHiddenValues()
        isSuppressing = true
        restartDock()
        startDriftMonitoring()
    }

    /// Moves the hidden system Dock when Docky changes edge. Uses the live
    /// CoreDock call, so the Dock isn't restarted.
    func updateSuppressionEdge(awayFrom dockyEdge: ResolvedDockWindowPosition) {
        guard isSuppressing else { return }
        let orientation = Self.systemDockOrientation(awayFrom: dockyEdge)
        guard orientation != suppressionOrientation else { return }
        suppressionOrientation = orientation
        CFPreferencesSetAppValue("orientation" as CFString, orientation as CFString, Self.dockDomain)
        CFPreferencesAppSynchronize(Self.dockDomain)
        if let live = CoreDockOrientation(systemDockOrientation: orientation), CoreDockSetOrientation(live) {
            return
        }
        restartDock()
    }

    func restore() {
        stopDriftMonitoring()
        isSuppressing = false
        restore(using: defaults.dictionary(forKey: Self.snapshotKey))
    }

    /// System Dock edge that keeps a leaked Dock away from Docky.
    static func systemDockOrientation(awayFrom dockyEdge: ResolvedDockWindowPosition) -> String {
        switch dockyEdge {
        case .bottom, .top, .right: return "left"
        case .left: return "right"
        }
    }

    // MARK: Drift

    private func startDriftMonitoring() {
        guard driftObserver == nil else { return }
        driftObserver = DistributedNotificationCenter.default().addObserver(
            forName: Self.dockPrefChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.scheduleDriftCheck()
        }
    }

    private func stopDriftMonitoring() {
        driftWorkItem?.cancel()
        driftWorkItem = nil
        if let driftObserver {
            DistributedNotificationCenter.default().removeObserver(driftObserver)
        }
        driftObserver = nil
    }

    private func scheduleDriftCheck() {
        driftWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in self?.reassertIfDrifted() }
        driftWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: workItem)
    }

    private func reassertIfDrifted() {
        guard isSuppressing else { return }
        CFPreferencesAppSynchronize(Self.dockDomain)
        let drifted = desiredValues().filter { key, value in
            guard let current = CFPreferencesCopyAppValue(key as CFString, Self.dockDomain) else { return true }
            return !CFEqual(current, value)
        }
        guard !drifted.isEmpty else { return }

        for (key, value) in drifted {
            CFPreferencesSetAppValue(key as CFString, value, Self.dockDomain)
        }
        CFPreferencesAppSynchronize(Self.dockDomain)

        // Edge, size and autohide can be pushed to the running Dock live;
        // anything else (delay, animation) only takes effect after a restart.
        var needsRestart = false
        for key in drifted.keys {
            switch key {
            case "orientation":
                if let raw = suppressionOrientation,
                   let live = CoreDockOrientation(systemDockOrientation: raw),
                   CoreDockSetOrientation(live) { continue }
                needsRestart = true
            case "tilesize", "largesize":
                if CoreDockSetTileSizeFraction(0) { continue }
                needsRestart = true
            case "autohide":
                if CoreDockSetAutoHide(true) { continue }
                needsRestart = true
            case "magnification", "show-recents", "no-bouncing", "launchanim":
                // Cosmetic for a hidden Dock; picked up on the next restart.
                continue
            default:
                needsRestart = true
            }
        }

        if needsRestart {
            if let last = lastRestartDate, Date().timeIntervalSince(last) < Self.minimumRestartInterval {
                scheduleDriftCheck()
                return
            }
            restartDock()
        }
    }

    private func restore(using snapshot: [String: Any]?) {
        guard let snapshot else {
            clearActiveState()
            return
        }

        applySnapshot(snapshot)
        defaults.removeObject(forKey: Self.snapshotKey)
        defaults.synchronize()
        restartDock()
        clearActiveState()
    }

    /// The stored snapshot, completed with the current value of any managed
    /// key it lacks. A snapshot written before a key became managed doesn't
    /// have it, and Docky has never touched that key, so its current value
    /// is still the user's own. Without this, restoring would delete it.
    private func resolvedSnapshot() -> [String: Any] {
        var snapshot = defaults.dictionary(forKey: Self.snapshotKey) ?? [:]
        var changed = snapshot.isEmpty
        for key in Self.managedKeys where snapshot[key] == nil {
            snapshot[key] = CFPreferencesCopyAppValue(key as CFString, Self.dockDomain) ?? Self.snapshotNullMarker as CFString
            changed = true
        }
        if changed {
            defaults.set(snapshot, forKey: Self.snapshotKey)
            defaults.synchronize()
        }
        return snapshot
    }

    private func desiredValues() -> [String: CFPropertyList] {
        var values = Self.hiddenValues
        if let suppressionOrientation {
            values["orientation"] = suppressionOrientation as CFString
        }
        return values
    }

    private func applyHiddenValues() {
        for (key, value) in desiredValues() {
            CFPreferencesSetAppValue(key as CFString, value, Self.dockDomain)
        }
        CFPreferencesAppSynchronize(Self.dockDomain)
    }

    private func applySnapshot(_ snapshot: [String: Any]) {
        for key in Self.managedKeys {
            let stored = snapshot[key]
            if let marker = stored as? String, marker == Self.snapshotNullMarker {
                CFPreferencesSetAppValue(key as CFString, nil, Self.dockDomain)
            } else if let stored = stored as CFPropertyList? {
                CFPreferencesSetAppValue(key as CFString, stored, Self.dockDomain)
            } else {
                CFPreferencesSetAppValue(key as CFString, nil, Self.dockDomain)
            }
        }
        CFPreferencesAppSynchronize(Self.dockDomain)
    }

    private func restartDock() {
        lastRestartDate = Date()
        NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.dock")
            .forEach { $0.forceTerminate() }
    }

    private var stateFileURL: URL? {
        AppIdentity.supportDirectoryURL
            .appendingPathComponent(Self.stateFilename)
    }

    private func writeActiveState(snapshot: [String: Any]) {
        guard let stateFileURL else {
            NSLog("[BetterDock] Failed to resolve system Dock visibility watchdog state URL")
            return
        }

        do {
            try FileManager.default.createDirectory(
                at: stateFileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: nil
            )

            let state: [String: Any] = [
                "active": true,
                "ownerPID": Int(ProcessInfo.processInfo.processIdentifier),
                "sessionID": sessionID,
                "snapshot": serializedSnapshot(snapshot)
            ]
            let data = try PropertyListSerialization.data(
                fromPropertyList: state,
                format: .xml,
                options: 0
            )
            try data.write(to: stateFileURL, options: .atomic)
        } catch {
            NSLog("[BetterDock] Failed to write system Dock visibility watchdog state: \(error.localizedDescription)")
        }
    }

    private func clearActiveState() {
        guard let stateFileURL, FileManager.default.fileExists(atPath: stateFileURL.path) else {
            return
        }

        do {
            try FileManager.default.removeItem(at: stateFileURL)
            isWatchdogLaunchPendingOrRunning = false
        } catch {
            NSLog("[BetterDock] Failed to clear system Dock visibility watchdog state: \(error.localizedDescription)")
        }
    }

    private func readVisibilityState() -> VisibilityState? {
        guard let stateFileURL,
              let data = try? Data(contentsOf: stateFileURL),
              let plist = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
              ) as? [String: Any] else {
            return nil
        }

        let snapshot = (plist["snapshot"] as? [String: Any]).map(deserializedSnapshot)
        return VisibilityState(
            active: boolValue(plist["active"]) ?? false,
            ownerPID: pid_t(intValue(plist["ownerPID"]) ?? 0),
            sessionID: plist["sessionID"] as? String ?? "",
            snapshot: snapshot
        )
    }

    private func startWatchdogIfNeeded() {
        guard !isWatchdogLaunchPendingOrRunning else {
            return
        }

        guard let stateFileURL else {
            NSLog("[BetterDock] Failed to resolve system Dock visibility watchdog state URL")
            return
        }

        let helperURL = Bundle.main.bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LoginItems", isDirectory: true)
            .appendingPathComponent(Self.watchdogAppName, isDirectory: true)
        guard FileManager.default.fileExists(atPath: helperURL.path) else {
            NSLog("[BetterDock] Failed to locate system Dock visibility watchdog app at \(helperURL.path)")
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.arguments = [
            stateFileURL.path,
            String(ProcessInfo.processInfo.processIdentifier),
            sessionID,
            Bundle.main.bundleIdentifier ?? Self.fallbackBundleIdentifier
        ]

        isWatchdogLaunchPendingOrRunning = true
        NSWorkspace.shared.openApplication(at: helperURL, configuration: configuration) { [weak self] _, error in
            if let error {
                NSLog("[BetterDock] Failed to launch system Dock visibility watchdog: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    self?.isWatchdogLaunchPendingOrRunning = false
                }
            }
        }
    }

    private func serializedSnapshot(_ snapshot: [String: Any]) -> [String: Any] {
        var serialized: [String: Any] = [:]
        for key in Self.managedKeys {
            serialized[key] = serializedSnapshotEntry(snapshot[key])
        }
        return serialized
    }

    private func serializedSnapshotEntry(_ stored: Any?) -> [String: Any] {
        if let marker = stored as? String, marker == Self.snapshotNullMarker {
            return ["type": "null"]
        }

        if let stored = stored as? Bool {
            return ["type": "bool", "value": stored]
        }

        if let stored = stored as? NSNumber {
            if CFGetTypeID(stored) == CFBooleanGetTypeID() {
                return ["type": "bool", "value": stored.boolValue]
            }

            return ["type": "number", "value": stored.doubleValue]
        }

        if let stored = stored as? String {
            return ["type": "string", "value": stored]
        }

        return ["type": "null"]
    }

    private func deserializedSnapshot(_ serialized: [String: Any]) -> [String: Any] {
        var snapshot: [String: Any] = [:]
        for key in Self.managedKeys {
            guard let entry = serialized[key] as? [String: Any],
                  let type = entry["type"] as? String else {
                snapshot[key] = Self.snapshotNullMarker
                continue
            }

            switch type {
            case "bool":
                snapshot[key] = boolValue(entry["value"]) ?? false
            case "number":
                snapshot[key] = doubleValue(entry["value"]) ?? 0
            case "string":
                snapshot[key] = entry["value"] as? String ?? ""
            default:
                snapshot[key] = Self.snapshotNullMarker
            }
        }
        return snapshot
    }

    private func isProcessRunning(_ pid: pid_t) -> Bool {
        guard pid > 0 else {
            return false
        }

        return kill(pid, 0) == 0 || errno == EPERM
    }

    private func boolValue(_ value: Any?) -> Bool? {
        if let value = value as? Bool {
            return value
        }

        if let value = value as? NSNumber {
            return value.boolValue
        }

        if let value = value as? String {
            switch value.lowercased() {
            case "true", "yes", "1":
                return true
            case "false", "no", "0":
                return false
            default:
                return nil
            }
        }

        return nil
    }

    private func intValue(_ value: Any?) -> Int? {
        if let value = value as? Int {
            return value
        }

        if let value = value as? NSNumber {
            return value.intValue
        }

        if let value = value as? String {
            return Int(value)
        }

        return nil
    }

    private func doubleValue(_ value: Any?) -> Double? {
        if let value = value as? Double {
            return value
        }

        if let value = value as? NSNumber {
            return value.doubleValue
        }

        if let value = value as? String {
            return Double(value)
        }

        return nil
    }
}

extension CoreDockOrientation {
    init?(systemDockOrientation raw: String) {
        switch raw {
        case "bottom": self = .bottom
        case "left": self = .left
        case "right": self = .right
        default: return nil
        }
    }
}
