//
//  ShortcutsService.swift
//  Docky
//
//  Lists and executes macOS Shortcuts via `/usr/bin/shortcuts` for the
//  Apple Shortcuts widget.
//

import AppKit
import Combine
import Foundation

@MainActor
final class ShortcutsService: ObservableObject {
    static let shared = ShortcutsService()

    @Published private(set) var shortcutNames: [String] = []
    @Published private(set) var runningShortcut: String?
    @Published private(set) var lastCompletedShortcut: String?
    @Published private(set) var isLoading = false

    private var lastLoadedAt: Date = .distantPast

    private init() {}

    func ensureFreshShortcuts(force: Bool = false) {
        if !force, Date().timeIntervalSince(lastLoadedAt) < 30, !shortcutNames.isEmpty {
            return
        }
        lastLoadedAt = Date()
        isLoading = true
        Task { [weak self] in
            let names = await Task.detached(priority: .utility) {
                Self.fetchShortcutNames()
            }.value
            await MainActor.run {
                guard let self else { return }
                self.shortcutNames = names
                self.isLoading = false
            }
        }
    }

    func run(name: String) {
        guard !name.isEmpty, runningShortcut == nil else { return }
        runningShortcut = name
        Task { [weak self] in
            await Task.detached(priority: .userInitiated) {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                process.arguments = ["run", name]
                process.standardOutput = Pipe()
                process.standardError = Pipe()
                try? process.run()
                process.waitUntilExit()
            }.value
            await MainActor.run {
                guard let self else { return }
                self.runningShortcut = nil
                self.lastCompletedShortcut = name
            }
        }
    }

    func openShortcutsApp() {
        WorkspaceService.shared.activateOrOpen(bundleIdentifier: "com.apple.shortcuts")
    }

    nonisolated private static func fetchShortcutNames() -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = ["list"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return [] }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        return text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
