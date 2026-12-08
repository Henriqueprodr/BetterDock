//
//  DownloadsMonitorService.swift
//  Docky
//
//  Watches ~/Downloads for recent files for the Recent Downloads widget.
//

import AppKit
import Combine
import Foundation

struct DownloadItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let modifiedAt: Date
    let byteSize: Int64
    let isDirectory: Bool

    var id: URL { url }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file)
    }
}

@MainActor
final class DownloadsMonitorService: ObservableObject {
    static let shared = DownloadsMonitorService()

    @Published private(set) var items: [DownloadItem] = []
    @Published private(set) var isLoading = false

    let downloadsURL: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Downloads", isDirectory: true)

    private var watcher: DirectoryWatcher?
    private var refreshTask: Task<Void, Never>?
    private var started = false

    private init() {}

    func startIfNeeded() {
        guard !started else { return }
        started = true
        watcher = DirectoryWatcher(url: downloadsURL) { [weak self] in
            self?.refresh()
        }
        watcher?.start()
        refresh()
    }

    func refresh() {
        refreshTask?.cancel()
        isLoading = items.isEmpty
        let folder = downloadsURL
        refreshTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) {
                Self.scanDownloads(at: folder)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.items = loaded
            self.isLoading = false
        }
    }

    func openFolder() {
        NSWorkspace.shared.open(downloadsURL)
    }

    func openItem(_ item: DownloadItem) {
        NSWorkspace.shared.open(item.url)
    }

    func revealItem(_ item: DownloadItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    nonisolated private static func scanDownloads(at folder: URL) -> [DownloadItem] {
        let keys: Set<URLResourceKey> = [
            .contentModificationDateKey,
            .addedToDirectoryDateKey,
            .fileSizeKey,
            .isDirectoryKey,
            .isPackageKey,
        ]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let ignoredExtensions: Set<String> = ["download", "crdownload", "part", "tmp"]
        let mapped = urls.compactMap { url -> DownloadItem? in
            if ignoredExtensions.contains(url.pathExtension.lowercased()) {
                return nil
            }
            let values = try? url.resourceValues(forKeys: keys)
            let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            let date = values?.addedToDirectoryDate ?? values?.contentModificationDate ?? .distantPast
            let size = Int64(values?.fileSize ?? 0)
            return DownloadItem(
                url: url,
                name: url.lastPathComponent,
                modifiedAt: date,
                byteSize: size,
                isDirectory: isDir
            )
        }

        return Array(mapped.sorted { $0.modifiedAt > $1.modifiedAt }.prefix(20))
    }
}
