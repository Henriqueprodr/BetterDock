//
//  NotesService.swift
//  Docky
//
//  Reads recent notes and creates new notes for both Apple Notes
//  (`com.apple.Notes`) and Obsidian (`md.obsidian`).
//

import AppKit
import Combine
import Foundation

enum NotesProvider: String, CaseIterable, Codable, Identifiable {
    case appleNotes
    case obsidian

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleNotes: "Apple Notes"
        case .obsidian: "Obsidian"
        }
    }

    var bundleIdentifier: String {
        switch self {
        case .appleNotes: "com.apple.Notes"
        case .obsidian: "md.obsidian"
        }
    }

    var accentColor: (red: Double, green: Double, blue: Double) {
        switch self {
        case .appleNotes: (0.95, 0.72, 0.16) // Apple Notes warm yellow
        case .obsidian: (0.58, 0.42, 0.96)   // Obsidian purple
        }
    }
}

struct ObsidianVault: Identifiable, Hashable {
    let id: String
    let name: String
    let path: String
    let isOpen: Bool
}

struct NoteSummary: Identifiable, Hashable {
    let id: String
    let title: String
    let folder: String
    let modifiedAt: Date
    let provider: NotesProvider
    let obsidianVaultName: String?
    let obsidianRelativePath: String?
}

@MainActor
final class NotesService: ObservableObject {
    static let shared = NotesService()

    @Published private(set) var appleNotes: [NoteSummary] = []
    @Published private(set) var obsidianVaults: [ObsidianVault] = []
    @Published private(set) var obsidianNotesByVault: [String: [NoteSummary]] = [:]
    @Published private(set) var isLoading = false

    private var lastRefreshAt: Date = .distantPast
    private var refreshTask: Task<Void, Never>?

    private init() {}

    func ensureFreshNotes(force: Bool = false) {
        if !force, Date().timeIntervalSince(lastRefreshAt) < 15, (!appleNotes.isEmpty || !obsidianNotesByVault.isEmpty) {
            return
        }
        refresh()
    }

    func refresh() {
        refreshTask?.cancel()
        isLoading = true
        lastRefreshAt = Date()
        refreshTask = Task { [weak self] in
            let vaults = await Task.detached(priority: .utility) {
                Self.loadObsidianVaults()
            }.value
            let obsNotes = await Task.detached(priority: .utility) {
                var byVault: [String: [NoteSummary]] = [:]
                for vault in vaults {
                    byVault[vault.name] = Self.loadObsidianNotes(in: vault)
                }
                return byVault
            }.value
            let apple = await Task.detached(priority: .utility) {
                Self.loadAppleNotes()
            }.value

            guard !Task.isCancelled, let self else { return }
            self.obsidianVaults = vaults
            self.obsidianNotesByVault = obsNotes
            self.appleNotes = apple
            self.isLoading = false
        }
    }

    func defaultObsidianVault() -> ObsidianVault? {
        obsidianVaults.first(where: \.isOpen) ?? obsidianVaults.first
    }

    func notes(for provider: NotesProvider, vaultName: String?) -> [NoteSummary] {
        switch provider {
        case .appleNotes:
            return appleNotes
        case .obsidian:
            if let vaultName, !vaultName.isEmpty, let list = obsidianNotesByVault[vaultName] {
                return list
            }
            if let fallback = defaultObsidianVault(), let list = obsidianNotesByVault[fallback.name] {
                return list
            }
            return []
        }
    }

    func openApp(provider: NotesProvider) {
        WorkspaceService.shared.activateOrOpen(bundleIdentifier: provider.bundleIdentifier)
    }

    func openNote(_ note: NoteSummary) {
        switch note.provider {
        case .appleNotes:
            if note.id.hasPrefix("x-coredata://"),
               let url = URL(string: "notes://showNote?identifier=\(note.id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? note.id)"),
               NSWorkspace.shared.open(url) {
                return
            }
            let escaped = note.id.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let script = """
            tell application "Notes"
                activate
                try
                    show note id "\(escaped)"
                end try
            end tell
            """
            runAppleScriptAsync(script)
        case .obsidian:
            guard let vault = note.obsidianVaultName,
                  let file = note.obsidianRelativePath,
                  let vaultEnc = vault.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let fileEnc = file.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let url = URL(string: "obsidian://open?vault=\(vaultEnc)&file=\(fileEnc)") else { return }
            NSWorkspace.shared.open(url)
        }
    }

    func createNewNote(provider: NotesProvider, obsidianVaultName: String?) {
        switch provider {
        case .appleNotes:
            let script = """
            tell application "Notes"
                activate
                set newNote to make new note at default account's default folder
                show newNote
            end tell
            """
            let fallbackScript = """
            tell application "Notes"
                activate
                show (make new note)
            end tell
            """
            Task.detached(priority: .userInitiated) {
                if !Self.executeAppleScript(script) {
                    _ = Self.executeAppleScript(fallbackScript)
                }
                try? await Task.sleep(for: .milliseconds(700))
                await MainActor.run {
                    NotesService.shared.refresh()
                }
            }
        case .obsidian:
            let vaultName = (obsidianVaultName?.isEmpty == false ? obsidianVaultName : nil) ?? defaultObsidianVault()?.name
            let urlString: String
            if let vaultName,
               let vaultEnc = vaultName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                urlString = "obsidian://new?vault=\(vaultEnc)"
            } else {
                urlString = "obsidian://new"
            }
            if let url = URL(string: urlString) {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func runAppleScriptAsync(_ script: String) {
        Task.detached(priority: .userInitiated) {
            _ = Self.executeAppleScript(script)
        }
    }

    nonisolated private static func executeAppleScript(_ source: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - Apple Notes Loading

    nonisolated private static func loadAppleNotes() -> [NoteSummary] {
        let dbPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/group.com.apple.notes/NoteStore.sqlite")
            .path

        if FileManager.default.isReadableFile(atPath: dbPath) {
            let sql = """
            SELECT
                n.ZIDENTIFIER,
                COALESCE(n.ZTITLE1, 'Untitled'),
                COALESCE(f.ZTITLE2, 'Notes'),
                COALESCE(n.ZMODIFICATIONDATE1, 0)
            FROM ZICCLOUDSYNCINGOBJECT n
            LEFT JOIN ZICCLOUDSYNCINGOBJECT f ON n.ZFOLDER = f.Z_PK
            WHERE n.ZTITLE1 IS NOT NULL
              AND COALESCE(n.ZMARKEDFORDELETION, 0) = 0
            ORDER BY n.ZMODIFICATIONDATE1 DESC
            LIMIT 25;
            """
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
            process.arguments = ["-readonly", "-separator", "\t", dbPath, sql]
            let outPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = Pipe()
            if (try? process.run()) != nil {
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                    if let text = String(data: data, encoding: .utf8), !text.isEmpty {
                        let parsed = text
                            .split(whereSeparator: \.isNewline)
                            .compactMap { line -> NoteSummary? in
                                let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                                guard cols.count >= 4, !cols[0].isEmpty else { return nil }
                                let coreDataSeconds = Double(cols[3]) ?? 0
                                let date = Date(timeIntervalSinceReferenceDate: coreDataSeconds)
                                let title = cols[1].trimmingCharacters(in: .whitespacesAndNewlines)
                                return NoteSummary(
                                    id: cols[0],
                                    title: title.isEmpty ? "Untitled" : title,
                                    folder: cols[2].isEmpty ? "Notes" : cols[2],
                                    modifiedAt: date,
                                    provider: .appleNotes,
                                    obsidianVaultName: nil,
                                    obsidianRelativePath: nil
                                )
                            }
                        if !parsed.isEmpty { return parsed }
                    }
                }
            }
        }

        return loadAppleNotesViaJXA()
    }

    nonisolated private static func loadAppleNotesViaJXA() -> [NoteSummary] {
        // Fallback when Full Disk Access isn't granted for NoteStore.sqlite.
        let jxa = """
        const app = Application('Notes');
        if (!app.running()) { JSON.stringify([]); }
        else {
          const notes = app.notes();
          const out = [];
          const count = Math.min(notes.length, 40);
          for (let i = 0; i < count; i++) {
            try {
              const n = notes[i];
              out.push({
                id: String(n.id()),
                title: String(n.name() || 'Untitled'),
                folder: String(n.container().name() || 'Notes'),
                ts: n.modificationDate().getTime() / 1000
              });
            } catch (e) {}
          }
          out.sort((a, b) => b.ts - a.ts);
          JSON.stringify(out.slice(0, 20));
        }
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", jxa]
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return [] }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return [] }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        struct RawNote: Decodable { let id: String; let title: String; let folder: String; let ts: Double }
        guard let decoded = try? JSONDecoder().decode([RawNote].self, from: data) else { return [] }
        return decoded.map {
            NoteSummary(
                id: $0.id,
                title: $0.title.isEmpty ? "Untitled" : $0.title,
                folder: $0.folder,
                modifiedAt: Date(timeIntervalSince1970: $0.ts),
                provider: .appleNotes,
                obsidianVaultName: nil,
                obsidianRelativePath: nil
            )
        }
    }

    // MARK: - Obsidian Loading

    nonisolated private static func loadObsidianVaults() -> [ObsidianVault] {
        let configURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/obsidian/obsidian.json")
        guard let data = try? Data(contentsOf: configURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let vaultsDict = json["vaults"] as? [String: [String: Any]] else {
            return []
        }

        return vaultsDict.compactMap { key, info in
            guard let path = info["path"] as? String else { return nil }
            let name = URL(fileURLWithPath: path).lastPathComponent
            let isOpen = (info["open"] as? Bool) ?? false
            return ObsidianVault(id: key, name: name, path: path, isOpen: isOpen)
        }
        .sorted {
            if $0.isOpen != $1.isOpen { return $0.isOpen }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    nonisolated private static func loadObsidianNotes(in vault: ObsidianVault) -> [NoteSummary] {
        let rootURL = URL(fileURLWithPath: vault.path, isDirectory: true)
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var items: [NoteSummary] = []
        let rootPath = rootURL.standardizedFileURL.path
        while let url = enumerator.nextObject() as? URL {
            let name = url.lastPathComponent
            if name == ".obsidian" || name == ".trash" {
                enumerator.skipDescendants()
                continue
            }
            guard url.pathExtension.lowercased() == "md" else { continue }
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true { continue }

            let standardized = url.standardizedFileURL.path
            let relPath = standardized.hasPrefix(rootPath + "/")
                ? String(standardized.dropFirst(rootPath.count + 1))
                : name
            let parentRel = (relPath as NSString).deletingLastPathComponent
            let folder = parentRel.isEmpty ? vault.name : parentRel
            let title = url.deletingPathExtension().lastPathComponent
            let modified = values?.contentModificationDate ?? .distantPast

            items.append(NoteSummary(
                id: "obsidian:\(vault.id):\(relPath)",
                title: title.isEmpty ? "Untitled" : title,
                folder: folder,
                modifiedAt: modified,
                provider: .obsidian,
                obsidianVaultName: vault.name,
                obsidianRelativePath: relPath
            ))
        }

        return items
            .sorted { $0.modifiedAt > $1.modifiedAt }
            .prefix(25)
            .map { $0 }
    }
}
