//
//  StartMenuSearchService.swift
//  Docky
//
//  Full-laptop file/folder search via Spotlight (`NSMetadataQueryLocalComputerScope`)
//  plus direct filesystem path & prefix completion when the query contains `/` or `~`.
//

import AppKit
import Combine
import Foundation

struct StartMenuFileResult: Identifiable, Hashable {
    let url: URL
    let isDirectory: Bool
    let isExactPathMatch: Bool

    var id: URL { url }

    var displayName: String {
        let name = url.lastPathComponent
        return name.isEmpty ? url.path : name
    }

    var displayParentPath: String {
        let parent = url.deletingLastPathComponent().path
        let home = NSHomeDirectory()
        if parent == home { return "~" }
        if parent.hasPrefix(home + "/") {
            return "~/" + parent.dropFirst(home.count + 1)
        }
        return parent
    }
}

@MainActor
final class StartMenuSearchService: ObservableObject {
    static let shared = StartMenuSearchService()

    @Published private(set) var results: [StartMenuFileResult] = []
    @Published private(set) var isSearching = false

    private var activeQueryString = ""
    private var debounceTask: Task<Void, Never>?
    private var metadataQuery: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []

    private init() {}

    func updateQuery(_ rawQuery: String) {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != activeQueryString else { return }
        activeQueryString = trimmed

        debounceTask?.cancel()
        debounceTask = nil
        stopMetadataQuery()

        guard !trimmed.isEmpty else {
            results = []
            isSearching = false
            return
        }

        if Self.looksLikePath(trimmed) {
            isSearching = false
            results = resolvePathMatches(for: trimmed)
            return
        }

        // Seed immediately from recent files while Spotlight runs across the disk.
        let lower = trimmed.lowercased()
        let quickRecents = RecentFilesService.shared.recentURLs
            .filter { $0.lastPathComponent.localizedCaseInsensitiveContains(trimmed) }
            .prefix(12)
            .map { makeResult(url: $0, exact: $0.lastPathComponent.lowercased() == lower) }
        results = quickRecents
        isSearching = true

        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled, let self, self.activeQueryString == trimmed else { return }
            self.startSpotlightSearch(for: trimmed)
        }
    }

    func reset() {
        activeQueryString = ""
        debounceTask?.cancel()
        debounceTask = nil
        stopMetadataQuery()
        results = []
        isSearching = false
    }

    static func looksLikePath(_ query: String) -> Bool {
        query.hasPrefix("/") || query.hasPrefix("~") || query.hasPrefix("./") || query.contains("/")
    }

    // MARK: - Path search

    private func resolvePathMatches(for rawPath: String) -> [StartMenuFileResult] {
        let expanded: String
        if rawPath == "~" {
            expanded = NSHomeDirectory()
        } else if rawPath.hasPrefix("~/") || rawPath.hasPrefix("~") {
            expanded = (rawPath as NSString).expandingTildeInPath
        } else if rawPath.hasPrefix("./") {
            expanded = NSHomeDirectory() + "/" + rawPath.dropFirst(2)
        } else {
            expanded = rawPath
        }

        let fm = FileManager.default
        var matches: [StartMenuFileResult] = []
        var seen = Set<URL>()

        var isDir: ObjCBool = false
        if fm.fileExists(atPath: expanded, isDirectory: &isDir) {
            let exactURL = URL(fileURLWithPath: expanded, isDirectory: isDir.boolValue).standardizedFileURL
            if seen.insert(exactURL).inserted {
                matches.append(StartMenuFileResult(url: exactURL, isDirectory: isDir.boolValue, isExactPathMatch: true))
            }
            if isDir.boolValue {
                let children = directoryChildren(at: exactURL, matching: nil, showHidden: rawPath.hasSuffix("/."))
                for child in children where seen.insert(child.url).inserted {
                    matches.append(child)
                }
                return Array(matches.prefix(40))
            }
        }

        // Partial path completion against parent directory.
        let targetURL = URL(fileURLWithPath: expanded)
        let parentURL = targetURL.deletingLastPathComponent()
        let partialName = targetURL.lastPathComponent
        var parentIsDir: ObjCBool = false
        if !partialName.isEmpty,
           fm.fileExists(atPath: parentURL.path, isDirectory: &parentIsDir),
           parentIsDir.boolValue {
            let children = directoryChildren(
                at: parentURL,
                matching: partialName,
                showHidden: partialName.hasPrefix(".")
            )
            for child in children where seen.insert(child.url).inserted {
                matches.append(child)
            }
        }

        return Array(matches.prefix(40))
    }

    private func directoryChildren(at directory: URL, matching filter: String?, showHidden: Bool) -> [StartMenuFileResult] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: options
        ) else {
            return []
        }

        let lowerFilter = filter?.lowercased()
        let filtered = urls.compactMap { url -> StartMenuFileResult? in
            let name = url.lastPathComponent
            if let lowerFilter, !lowerFilter.isEmpty, !name.lowercased().contains(lowerFilter) {
                return nil
            }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isDirectory = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            return StartMenuFileResult(url: url.standardizedFileURL, isDirectory: isDirectory, isExactPathMatch: false)
        }

        return filtered.sorted { lhs, rhs in
            if let lowerFilter, !lowerFilter.isEmpty {
                let lhsPrefix = lhs.displayName.lowercased().hasPrefix(lowerFilter)
                let rhsPrefix = rhs.displayName.lowercased().hasPrefix(lowerFilter)
                if lhsPrefix != rhsPrefix { return lhsPrefix }
            }
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
    }

    // MARK: - Spotlight search across laptop

    private func startSpotlightSearch(for term: String) {
        let query = NSMetadataQuery()
        query.operationQueue = .main
        query.searchScopes = [NSMetadataQueryLocalComputerScope]
        query.predicate = NSPredicate(
            format: "(kMDItemFSName LIKE[cd] %@ OR kMDItemDisplayName LIKE[cd] %@)",
            "*\(term)*",
            "*\(term)*"
        )
        query.sortDescriptors = [
            NSSortDescriptor(key: NSMetadataItemLastUsedDateKey, ascending: false),
            NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false),
        ]
        query.notificationBatchingInterval = 0.2

        let center = NotificationCenter.default
        let names: [NSNotification.Name] = [
            .NSMetadataQueryGatheringProgress,
            .NSMetadataQueryDidFinishGathering,
            .NSMetadataQueryDidUpdate,
        ]
        for name in names {
            let captured = name
            let token = center.addObserver(forName: name, object: query, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.collectSpotlightResults(from: query, term: term, finished: captured == .NSMetadataQueryDidFinishGathering)
                }
            }
            observers.append(token)
        }

        metadataQuery = query
        if !query.start() {
            isSearching = false
        }
    }

    private func stopMetadataQuery() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        metadataQuery?.stop()
        metadataQuery = nil
    }

    private func collectSpotlightResults(from query: NSMetadataQuery, term: String, finished: Bool) {
        guard query === metadataQuery else { return }
        query.disableUpdates()
        defer { query.enableUpdates() }

        let limit = min(query.resultCount, 140)
        let home = NSHomeDirectory()
        let lowerTerm = term.lowercased()
        var collected: [(score: Int, result: StartMenuFileResult)] = []
        var seen = Set<URL>()

        for idx in 0..<limit {
            guard let item = query.result(at: idx) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            if Self.shouldSkipSystemNoise(path: path, term: lowerTerm) { continue }

            let url = URL(fileURLWithPath: path).standardizedFileURL
            guard seen.insert(url).inserted else { continue }

            let contentType = item.value(forAttribute: NSMetadataItemContentTypeKey) as? String
            let isFolder = contentType == "public.folder"
            let name = url.lastPathComponent.lowercased()
            var score = 0
            if name == lowerTerm { score += 100 }
            else if name.hasPrefix(lowerTerm) { score += 50 }
            if path.hasPrefix(home) { score += 25 }
            if isFolder { score += 10 }
            if item.value(forAttribute: NSMetadataItemLastUsedDateKey) != nil { score += 15 }

            collected.append((
                score,
                StartMenuFileResult(url: url, isDirectory: isFolder, isExactPathMatch: name == lowerTerm)
            ))
        }

        let sorted = collected
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return $0.result.displayName.localizedStandardCompare($1.result.displayName) == .orderedAscending
            }
            .prefix(35)
            .map(\.result)

        results = sorted
        if finished {
            isSearching = false
        }
    }

    private func makeResult(url: URL, exact: Bool) -> StartMenuFileResult {
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        return StartMenuFileResult(url: url, isDirectory: exists && isDir.boolValue, isExactPathMatch: exact)
    }

    private static func shouldSkipSystemNoise(path: String, term: String) -> Bool {
        if path.contains("/.git/") || path.contains("/node_modules/") || path.contains("/Library/Caches/") {
            return !term.contains("cache") && !term.contains("git")
        }
        if path.hasPrefix("/System/Volumes/") && !path.hasPrefix("/System/Volumes/Data/Users") {
            return true
        }
        return false
    }
}
