//
//  GitStatusService.swift
//  Docky
//
//  Inspects local git repositories asynchronously for the Git Repo Status widget.
//

import AppKit
import Combine
import Foundation

struct GitChangedFile: Identifiable, Hashable {
    let status: String
    let path: String
    var id: String { "\(status):\(path)" }
}

struct GitCommitEntry: Identifiable, Hashable {
    let hash: String
    let subject: String
    let relativeDate: String
    var id: String { hash }
}

struct GitRepoSnapshot: Equatable {
    let repoName: String
    let repoPath: String
    let branch: String
    let ahead: Int
    let behind: Int
    let changes: [GitChangedFile]
    let commits: [GitCommitEntry]
    let errorMessage: String?

    var isClean: Bool { changes.isEmpty && errorMessage == nil }
}

@MainActor
final class GitStatusService: ObservableObject {
    static let shared = GitStatusService()

    @Published private(set) var snapshotsByPath: [String: GitRepoSnapshot] = [:]
    private var lastFetchedByPath: [String: Date] = [:]

    private init() {}

    static func defaultRepoPath() -> String {
        let projects = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("projects", isDirectory: true)
        if FileManager.default.fileExists(atPath: projects.path) {
            return projects.path
        }
        return NSHomeDirectory()
    }

    func snapshot(for path: String) -> GitRepoSnapshot? {
        snapshotsByPath[normalizedPath(path)]
    }

    func ensureFresh(for rawPath: String, force: Bool = false) {
        let path = normalizedPath(rawPath)
        guard !path.isEmpty else { return }
        if !force, let last = lastFetchedByPath[path], Date().timeIntervalSince(last) < 12 {
            return
        }
        lastFetchedByPath[path] = Date()
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                Self.inspect(path: path)
            }.value
            await MainActor.run {
                self?.snapshotsByPath[path] = result
            }
        }
    }

    func openInTerminal(path rawPath: String) {
        let path = normalizedPath(rawPath)
        let url = URL(fileURLWithPath: path)
        if let itermURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.googlecode.iterm2") {
            NSWorkspace.shared.open([url], withApplicationAt: itermURL, configuration: NSWorkspace.OpenConfiguration())
        } else if let termURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            NSWorkspace.shared.open([url], withApplicationAt: termURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func openInEditor(path rawPath: String) {
        let path = normalizedPath(rawPath)
        let url = URL(fileURLWithPath: path)
        if let vscodeURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode") {
            NSWorkspace.shared.open([url], withApplicationAt: vscodeURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    private func normalizedPath(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return (trimmed as NSString).expandingTildeInPath
    }

    nonisolated private static func inspect(path: String) -> GitRepoSnapshot {
        let repoName = URL(fileURLWithPath: path).lastPathComponent
        guard FileManager.default.fileExists(atPath: path) else {
            return GitRepoSnapshot(
                repoName: repoName.isEmpty ? "Repository" : repoName,
                repoPath: path,
                branch: "—",
                ahead: 0,
                behind: 0,
                changes: [],
                commits: [],
                errorMessage: "Folder not found"
            )
        }

        let statusResult = runGit(["-C", path, "status", "--porcelain=v1", "--branch"])
        guard statusResult.exitCode == 0 else {
            return GitRepoSnapshot(
                repoName: repoName,
                repoPath: path,
                branch: "—",
                ahead: 0,
                behind: 0,
                changes: [],
                commits: [],
                errorMessage: "Not a git repository"
            )
        }

        var branch = "HEAD"
        var ahead = 0
        var behind = 0
        var changes: [GitChangedFile] = []

        for line in statusResult.output.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("## ") {
                let header = String(line.dropFirst(3))
                let branchPart = header.components(separatedBy: "...").first ?? header
                branch = branchPart.components(separatedBy: " ").first ?? branchPart
                if let range = header.range(of: "ahead ") {
                    let tail = header[range.upperBound...]
                    ahead = Int(tail.prefix(while: \.isNumber)) ?? 0
                }
                if let range = header.range(of: "behind ") {
                    let tail = header[range.upperBound...]
                    behind = Int(tail.prefix(while: \.isNumber)) ?? 0
                }
            } else if line.count >= 4 {
                let code = String(line.prefix(2)).trimmingCharacters(in: .whitespaces)
                let filePath = String(line.dropFirst(3))
                changes.append(GitChangedFile(status: code.isEmpty ? "M" : code, path: filePath))
            }
        }

        let logResult = runGit(["-C", path, "log", "-n", "5", "--format=%h\t%s\t%cr"])
        let commits: [GitCommitEntry] = logResult.exitCode == 0
            ? logResult.output.split(whereSeparator: \.isNewline).compactMap { line in
                let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard cols.count >= 3 else { return nil }
                return GitCommitEntry(hash: cols[0], subject: cols[1], relativeDate: cols[2])
            }
            : []

        return GitRepoSnapshot(
            repoName: repoName,
            repoPath: path,
            branch: branch,
            ahead: ahead,
            behind: behind,
            changes: changes,
            commits: commits,
            errorMessage: nil
        )
    }

    nonisolated private static func runGit(_ args: [String]) -> (exitCode: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = args
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
        } catch {
            return (-1, "")
        }
    }
}
