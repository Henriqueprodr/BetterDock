//
//  IconCacheService.swift
//  Docky
//
//  In-memory cache for icons surfaced in tiles. Wraps NSCache so eviction
//  under memory pressure is handled by the OS. `NSWorkspace.icon(forFile:)`
//  itself is fast but SwiftUI re-reads the icon every view update — caching
//  avoids repeated LaunchServices hops and redundant NSImage wrapping.
//

import AppKit
import CoreServices
import ImageIO
import Observation
import UniformTypeIdentifiers

@Observable
final class IconCacheService: @unchecked Sendable {
    nonisolated static let shared = IconCacheService()

    /// Incremented on the main thread whenever cached icons are evicted or
    /// reloaded so SwiftUI views and `.task(id:)` loaders refresh live.
    private(set) var revision: UInt64 = 0

    /// Incremented on the main thread when application roots experience bundle
    /// installs, removals, or replacements so installed-app pickers rescan.
    private(set) var directoryRevision: UInt64 = 0

    @ObservationIgnored nonisolated private let storage = CacheStorage()

    nonisolated private final class CacheStorage: @unchecked Sendable {
        let cache: NSCache<NSString, NSImage> = {
            let cache = NSCache<NSString, NSImage>()
            cache.countLimit = 256
            // Decoded bitmaps (theme/override icons, file thumbnails) carry their
            // byte size as cost; lazy LaunchServices icons cost nothing here.
            cache.totalCostLimit = 48 * 1024 * 1024
            return cache
        }()

        let lock = NSLock()
        var keysByBundleID: [String: Set<String>] = [:]
        var keysByFilePath: [String: Set<String>] = [:]
        var bundleIDsByAppPath: [String: String] = [:]
        var appPathsByBundleID: [String: String] = [:]
        var bundleFingerprintsByBundleID: [String: BundleFingerprint] = [:]

        let watcherQueue = DispatchQueue(
            label: "\(AppIdentity.fallbackBundleIdentifier).IconCacheWatcher",
            qos: .utility
        )
        var watchersStarted = false
        var eventStream: FSEventStreamRef?
        var workspaceObservers: [NSObjectProtocol] = []
        var distributedObservers: [NSObjectProtocol] = []
        var pendingBundlePaths: Set<String> = []
        var pendingFilePaths: Set<String> = []
        var pendingDirectoryChanged = false
        var debounceWorkItem: DispatchWorkItem?
        var revisionBumpScheduled = false
        var directoryBumpPending = false
    }

    nonisolated private struct BundleFingerprint: Equatable {
        let appPath: String
        let bundleModified: Date?
        let icnsModified: Date?

        static func capture(forAppURL url: URL) -> BundleFingerprint {
            let standardized = url.standardizedFileURL
            let bundleModified = modificationDate(of: standardized)
            let icnsURL = resolvedIconFileURL(inAppBundle: standardized)
            let icnsModified = icnsURL.flatMap(modificationDate(of:))
            return BundleFingerprint(
                appPath: standardized.path,
                bundleModified: bundleModified,
                icnsModified: icnsModified
            )
        }

        private static func modificationDate(of url: URL) -> Date? {
            try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }

        private static func resolvedIconFileURL(inAppBundle bundleURL: URL) -> URL? {
            let info = Bundle(url: bundleURL)?.infoDictionary
            let rawName = (info?["CFBundleIconFile"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let candidateName: String
            if let rawName, !rawName.isEmpty {
                candidateName = rawName.hasSuffix(".icns") ? rawName : "\(rawName).icns"
            } else {
                candidateName = "icon.icns"
            }
            let resources = bundleURL.appendingPathComponent("Contents/Resources", isDirectory: true)
            let candidate = resources.appendingPathComponent(candidateName, isDirectory: false)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            return nil
        }
    }

    /// Nominal point size stamped onto every icon fetched from LaunchServices.
    /// `NSWorkspace.icon(forFile:)` returns a multi-representation image whose
    /// logical `size` is only 32x32, so `Image(nsImage:).resizable()` rasterizes
    /// at that nominal size and then upscales it into the tile — which is what
    /// made icons look blurry next to the native Dock (the native Dock draws
    /// straight from the 512px representation). Stamping a large nominal size
    /// makes SwiftUI select a high-resolution representation and downsample it
    /// instead. The representations stay lazy, so this does not eagerly allocate
    /// a bitmap per icon.
    ///
    /// 256 is the smallest standard `.icns` representation that still covers the
    /// largest size a tile is ever drawn at (a magnified tile tops out around
    /// ~192px), so every dock surface downsamples rather than upscales. Going
    /// higher (512/1024) would decode a source bitmap 4x larger for no visible
    /// gain in the dock and extra per-frame resampling work during magnification.
    nonisolated private static let normalizedIconExtent: CGFloat = 256

    /// Covers a folder preview icon at the largest magnified size, about 110 pt.
    nonisolated private static let flattenedIconExtent: CGFloat = 128

    nonisolated private init() {}

    /// Fetches an icon from LaunchServices and normalizes its nominal size so
    /// downstream `resizable()` rendering downsamples a high-resolution
    /// representation rather than upscaling the default 32pt one. See
    /// `normalizedIconExtent`.
    nonisolated private static func workspaceIcon(forFile path: String) -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: normalizedIconExtent, height: normalizedIconExtent)
        return image
    }

    nonisolated func icon(forBundleIdentifier bundleIdentifier: String) -> NSImage {
        noteObservationAccess()
        let key = "bundle:\(bundleIdentifier)"
        if let cached = storage.cache.object(forKey: key as NSString) { return cached }
        let (image, resolvedURL) = loadIconAndURL(forBundleIdentifier: bundleIdentifier)
        storeObject(
            image,
            forKey: key,
            bundleIdentifier: bundleIdentifier,
            appURL: resolvedURL
        )
        return image
    }

    /// With the dark icon style on macOS 26, folder previews sometimes drew
    /// the light variant of the LaunchServices icon while magnification
    /// resized them. A bitmap has only one variant, so it can not flip.
    func flattenedIcon(forBundleIdentifier bundleIdentifier: String) -> NSImage {
        noteObservationAccess()
        let key = "flat:\(bundleIdentifier)"
        if let cached = storage.cache.object(forKey: key as NSString) { return cached }
        let source = icon(forBundleIdentifier: bundleIdentifier)
        var proposedRect = NSRect(x: 0, y: 0, width: Self.flattenedIconExtent, height: Self.flattenedIconExtent)
        guard let cgImage = source.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
            return source
        }
        let image = NSImage(cgImage: cgImage, size: proposedRect.size)
        storeObject(image, forKey: key, bundleIdentifier: bundleIdentifier)
        return image
    }

    /// For views outside the dock tiles: the override when one is set,
    /// otherwise the LaunchServices icon. Uses the padding the user set for
    /// the override in App Icons, matching the dock tile. Without one, adds
    /// the margin of a macOS app icon (100 px of 1024) so an edge-to-edge
    /// override sits at the same size as the system icons around it.
    func displayedIcon(forBundleIdentifier bundleIdentifier: String) -> NSImage {
        noteObservationAccess()
        let preferences = DockyPreferences.shared
        guard let url = preferences.effectiveAppIconOverrideURL(forBundleIdentifier: bundleIdentifier),
              let override = image(forImageFileURL: url) else {
            return icon(forBundleIdentifier: bundleIdentifier)
        }
        let userPadding = preferences.appIconOverridePadding(forBundleIdentifier: bundleIdentifier)
        let paddingFraction = userPadding > 0 ? userPadding : 100 / 1024
        let normalizedPath = url.standardizedFileURL.path
        let key = "displayed:\(normalizedPath):\(paddingFraction)"
        if let cached = storage.cache.object(forKey: key as NSString) { return cached }
        let extent = Self.normalizedIconExtent
        let inset = extent * paddingFraction
        let image = NSImage(size: NSSize(width: extent, height: extent), flipped: false) { rect in
            override.draw(in: rect.insetBy(dx: inset, dy: inset))
            return true
        }
        storeObject(image, forKey: key, bundleIdentifier: bundleIdentifier, filePath: normalizedPath)
        return image
    }

    /// Synchronously returns the cached icon if present, without
    /// triggering a LaunchServices fetch. Use this to render hot
    /// icons inline and fall back to `loadIconAsync(forBundleIdentifier:)`
    /// for cold entries so the main thread never blocks on disk I/O.
    nonisolated func cachedIcon(forBundleIdentifier bundleIdentifier: String) -> NSImage? {
        noteObservationAccess()
        let key = "bundle:\(bundleIdentifier)" as NSString
        return storage.cache.object(forKey: key)
    }

    /// Loads the icon on a background priority and stores the result
    /// in the cache. NSWorkspace.icon is thread-safe and NSCache is
    /// thread-safe, so the load can run anywhere.
    nonisolated func loadIconAsync(forBundleIdentifier bundleIdentifier: String) async -> NSImage {
        let key = "bundle:\(bundleIdentifier)"
        if let cached = storage.cache.object(forKey: key as NSString) { return cached }
        return await Task.detached(priority: .userInitiated) {
            let (image, resolvedURL) = self.loadIconAndURL(forBundleIdentifier: bundleIdentifier)
            self.storeObject(
                image,
                forKey: key,
                bundleIdentifier: bundleIdentifier,
                appURL: resolvedURL
            )
            return image
        }.value
    }

    nonisolated func icon(forFileURL url: URL) -> NSImage {
        noteObservationAccess()
        let normalizedPath = url.standardizedFileURL.path
        let key = "path:\(normalizedPath)"
        if let cached = storage.cache.object(forKey: key as NSString) { return cached }
        let image = Self.workspaceIcon(forFile: normalizedPath)
        let bundleID = normalizedPath.hasSuffix(".app") ? Bundle(path: normalizedPath)?.bundleIdentifier : nil
        storeObject(
            image,
            forKey: key,
            bundleIdentifier: bundleID,
            filePath: normalizedPath,
            appURL: bundleID != nil ? url.standardizedFileURL : nil
        )
        return image
    }

    nonisolated func preloadIcon(forBundleIdentifier bundleIdentifier: String, fileURL: URL) {
        let standardized = fileURL.standardizedFileURL
        let key = "bundle:\(bundleIdentifier)"
        let image = Self.workspaceIcon(forFile: standardized.path)
        storeObject(
            image,
            forKey: key,
            bundleIdentifier: bundleIdentifier,
            filePath: standardized.path,
            appURL: standardized
        )
    }

    nonisolated func previewIcon(forFileURL url: URL) -> NSImage {
        noteObservationAccess()
        if isImageFileURL(url), let image = image(forImageFileURL: url) {
            return image
        }

        return icon(forFileURL: url)
    }

    nonisolated func image(forImageFileURL url: URL) -> NSImage? {
        noteObservationAccess()
        let normalizedPath = url.standardizedFileURL.path
        let key = "image:\(normalizedPath)"
        if let cached = storage.cache.object(forKey: key as NSString) { return cached }
        guard let (image, cost) = Self.decodeDownsampled(url, maxPixelSize: Self.tileThumbnailPixelExtent) else {
            return nil
        }
        storeObject(image, forKey: key, filePath: normalizedPath, cost: cost)
        return image
    }

    /// Decodes an image file no larger than `maxPixelSize` on its long edge.
    /// Theme packs ship 1024 px app icons (about 80 of them for Snow
    /// Leopard); keeping each fully decoded cost ~4 MB apiece for icons
    /// that are never drawn above ~384 px. The point size stays the
    /// original so layout code reading `image.size` is unaffected.
    nonisolated private static func decodeDownsampled(_ url: URL, maxPixelSize: Int) -> (NSImage, Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else {
            // Vector or multi-resolution files (PDF, ICNS, TIFF stacks).
            guard let image = NSImage(contentsOf: url) else { return nil }
            return (image, 0)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxPixelSize, max(width, height)),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let image = NSImage(cgImage: cgImage, size: CGSize(width: width, height: height))
        return (image, cgImage.bytesPerRow * cgImage.height)
    }

    /// Thumbnail extent in pixels for the folder popover grid, whose tiles
    /// are 112pt (224px on Retina).
    nonisolated static let gridThumbnailPixelExtent = 256

    /// Thumbnail extent in pixels for dock tile previews and the fan. A
    /// magnified tile tops out around ~192pt, which is 384px on Retina, so
    /// 512 keeps those surfaces downsampling rather than upscaling.
    nonisolated static let tileThumbnailPixelExtent = 512

    /// Synchronously returns the cached preview thumbnail if present, without
    /// touching the disk. Pair with `loadPreviewThumbnailAsync(forFileURL:maxPixelSize:)`.
    nonisolated func cachedPreviewThumbnail(forFileURL url: URL, maxPixelSize: Int) -> NSImage? {
        noteObservationAccess()
        return storage.cache.object(forKey: Self.previewThumbnailKey(for: url.standardizedFileURL, maxPixelSize: maxPixelSize))
    }

    /// Decodes a downsampled thumbnail for image files off the main thread
    /// and stores it in the cache. Returns nil when the file is not an image
    /// or cannot be decoded, so callers keep showing the file icon.
    /// `image(forImageFileURL:)` keeps the full-size bitmap, which is decoded
    /// on first draw, so a grid of photos would block the main thread.
    nonisolated func loadPreviewThumbnailAsync(forFileURL url: URL, maxPixelSize: Int) async -> NSImage? {
        let standardized = url.standardizedFileURL
        let key = Self.previewThumbnailKeyString(for: standardized, maxPixelSize: maxPixelSize)
        if let cached = storage.cache.object(forKey: key as NSString) { return cached }
        return await Task.detached(priority: .userInitiated) {
            guard Self.isImageFile(standardized),
                  let image = Self.previewThumbnail(forImageFileURL: standardized, maxPixelSize: maxPixelSize) else {
                return nil as NSImage?
            }
            self.storeObject(image, forKey: key, filePath: standardized.path)
            return image
        }.value
    }

    /// Warms the thumbnail cache in the background so a surface that is
    /// about to show these files (e.g. the fan opening from a folder tile)
    /// can render them on its first frame.
    nonisolated func preloadPreviewThumbnails(forFileURLs urls: [URL], maxPixelSize: Int) {
        let standardizedURLs = urls.map(\.standardizedFileURL)
        let uncached = standardizedURLs.filter {
            storage.cache.object(forKey: Self.previewThumbnailKey(for: $0, maxPixelSize: maxPixelSize)) == nil
        }
        guard !uncached.isEmpty else { return }
        Task.detached(priority: .utility) {
            for url in uncached {
                guard Self.isImageFile(url),
                      let image = Self.previewThumbnail(forImageFileURL: url, maxPixelSize: maxPixelSize) else {
                    continue
                }
                let key = Self.previewThumbnailKeyString(for: url, maxPixelSize: maxPixelSize)
                self.storeObject(image, forKey: key, filePath: url.path)
            }
        }
    }

    nonisolated private static func previewThumbnailKey(for url: URL, maxPixelSize: Int) -> NSString {
        previewThumbnailKeyString(for: url, maxPixelSize: maxPixelSize) as NSString
    }

    nonisolated private static func previewThumbnailKeyString(for url: URL, maxPixelSize: Int) -> String {
        "thumbnail:\(maxPixelSize):\(url.standardizedFileURL.path)"
    }

    nonisolated private static func previewThumbnail(forImageFileURL url: URL, maxPixelSize: Int) -> NSImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ] as CFDictionary
        if let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
           let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) {
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        }

        // Formats ImageIO cannot thumbnail (e.g. vector images) still load
        // through NSImage, just not on the main thread.
        return NSImage(contentsOf: url)
    }

    // MARK: - Watching & Invalidation

    /// Begins observing `/Applications`, `/System/Applications`, `~/Applications`,
    /// user themes, and `NSWorkspace` notifications so icon edits reload automatically.
    /// Idempotent across repeat calls.
    nonisolated func startWatching() {
        storage.lock.lock()
        let alreadyStarted = storage.watchersStarted
        if !alreadyStarted {
            storage.watchersStarted = true
        }
        storage.lock.unlock()
        guard !alreadyStarted else { return }

        startFSEventsStream()
        subscribeToWorkspaceNotifications()
    }

    nonisolated func invalidate() {
        invalidateAll()
    }

    nonisolated func invalidateAll(directoryChanged: Bool = false) {
        storage.lock.lock()
        storage.cache.removeAllObjects()
        storage.keysByBundleID.removeAll()
        storage.keysByFilePath.removeAll()
        storage.bundleIDsByAppPath.removeAll()
        storage.appPathsByBundleID.removeAll()
        storage.bundleFingerprintsByBundleID.removeAll()
        storage.lock.unlock()
        scheduleRevisionBump(directoryChanged: directoryChanged)
    }

    /// Evicts cached icon representations for specific bundle IDs and/or file
    /// paths and bumps `revision` so active UI surfaces reload cleanly.
    nonisolated func invalidate(
        bundleIdentifiers: Set<String> = [],
        filePaths: Set<String> = [],
        directoryChanged: Bool = false
    ) {
        let didEvict = evictLocked(bundleIdentifiers: bundleIdentifiers, filePaths: filePaths)
        if didEvict || directoryChanged {
            scheduleRevisionBump(directoryChanged: directoryChanged)
        }
    }

    /// Evicts the cached icon for `bundleIdentifier` when its resolved app URL
    /// or bundle/`.icns` modification timestamp differs from what was cached.
    @discardableResult
    nonisolated func refreshIfChanged(bundleIdentifier: String, fileURL: URL? = nil) -> Bool {
        let resolvedURL = fileURL?.standardizedFileURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)?.standardizedFileURL
        guard let resolvedURL else {
            return false
        }
        let latest = BundleFingerprint.capture(forAppURL: resolvedURL)
        storage.lock.lock()
        let previous = storage.bundleFingerprintsByBundleID[bundleIdentifier]
        storage.lock.unlock()
        guard let previous else { return false }
        guard previous != latest else { return false }
        invalidate(bundleIdentifiers: [bundleIdentifier], filePaths: [resolvedURL.path])
        return true
    }

    /// Extracts the enclosing `.app` bundle path from an FSEvents path, ignoring
    /// dot-prefixed temporary staging directories outside the `.app` bundle.
    nonisolated static func enclosingAppBundlePath(for rawPath: String) -> String? {
        let components = URL(fileURLWithPath: rawPath).standardizedFileURL.pathComponents
        var built = ""
        for component in components {
            if component == "/" {
                built = "/"
                continue
            }
            built = built == "/" ? "/\(component)" : "\(built)/\(component)"
            if component.hasPrefix(".") {
                return nil
            }
            if component.lowercased().hasSuffix(".app") {
                return built
            }
        }
        return nil
    }

    /// Filters noisy internal bundle writes (such as code-signature checks or
    /// cached helper reads) while catching `.app` swaps, `Icon\r` edits, `Info.plist`,
    /// `Resources/*.icns` / `Assets.car`, and xattr modifications.
    nonisolated static func shouldInvalidateAppEvent(path rawPath: String, appBundlePath: String, flags: FSEventStreamEventFlags) -> Bool {
        let prefix = appBundlePath.hasSuffix("/") ? appBundlePath : "\(appBundlePath)/"
        guard rawPath.hasPrefix(prefix) else {
            return true
        }
        let relative = String(rawPath.dropFirst(prefix.count))
        if relative.isEmpty || relative == "Icon\r" || relative == "Contents" || relative == "Contents/Info.plist" {
            return true
        }
        if relative.hasPrefix("Contents/Resources") {
            return true
        }
        let structuralMask = FSEventStreamEventFlags(
            kFSEventStreamEventFlagItemCreated
                | kFSEventStreamEventFlagItemRemoved
                | kFSEventStreamEventFlagItemRenamed
                | kFSEventStreamEventFlagItemXattrMod
        )
        return (flags & structuralMask) != 0 && !relative.hasPrefix("Contents/_CodeSignature")
    }

    nonisolated private func noteObservationAccess() {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                _ = revision
            }
        }
    }

    nonisolated private func storeObject(
        _ image: NSImage,
        forKey key: String,
        bundleIdentifier: String? = nil,
        filePath: String? = nil,
        appURL: URL? = nil,
        cost: Int = 0
    ) {
        storage.lock.lock()
        storage.cache.setObject(image, forKey: key as NSString, cost: cost)
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            storage.keysByBundleID[bundleIdentifier, default: []].insert(key)
        }
        if let filePath, !filePath.isEmpty {
            storage.keysByFilePath[filePath, default: []].insert(key)
        }
        if let appURL {
            let path = appURL.standardizedFileURL.path
            storage.keysByFilePath[path, default: []].insert(key)
            if let bundleIdentifier, !bundleIdentifier.isEmpty {
                storage.bundleIDsByAppPath[path] = bundleIdentifier
                storage.appPathsByBundleID[bundleIdentifier] = path
                storage.bundleFingerprintsByBundleID[bundleIdentifier] = BundleFingerprint.capture(forAppURL: appURL)
            }
        }
        storage.lock.unlock()
    }

    nonisolated private func evictLocked(bundleIdentifiers: Set<String>, filePaths: Set<String>) -> Bool {
        var normalizedPaths = Set(filePaths.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        var targetBundles = bundleIdentifiers

        storage.lock.lock()
        for path in normalizedPaths {
            if let known = storage.bundleIDsByAppPath[path] {
                targetBundles.insert(known)
            } else if path.lowercased().hasSuffix(".app"),
                      let onDisk = Bundle(path: path)?.bundleIdentifier,
                      !onDisk.isEmpty {
                targetBundles.insert(onDisk)
            }
        }
        for bundleID in targetBundles {
            if let knownPath = storage.appPathsByBundleID[bundleID] {
                normalizedPaths.insert(knownPath)
            }
        }

        var keysToRemove: Set<String> = []
        for bundleID in targetBundles {
            keysToRemove.insert("bundle:\(bundleID)")
            keysToRemove.insert("flat:\(bundleID)")
            if let tracked = storage.keysByBundleID.removeValue(forKey: bundleID) {
                keysToRemove.formUnion(tracked)
            }
            storage.bundleFingerprintsByBundleID.removeValue(forKey: bundleID)
            if let path = storage.appPathsByBundleID.removeValue(forKey: bundleID) {
                storage.bundleIDsByAppPath.removeValue(forKey: path)
            }
        }
        for path in normalizedPaths {
            keysToRemove.insert("path:\(path)")
            keysToRemove.insert("image:\(path)")
            if let tracked = storage.keysByFilePath.removeValue(forKey: path) {
                keysToRemove.formUnion(tracked)
            }
            storage.bundleIDsByAppPath.removeValue(forKey: path)
        }
        for key in keysToRemove {
            storage.cache.removeObject(forKey: key as NSString)
        }
        storage.lock.unlock()

        return !keysToRemove.isEmpty
    }

    nonisolated private func scheduleRevisionBump(directoryChanged: Bool) {
        storage.lock.lock()
        if directoryChanged {
            storage.directoryBumpPending = true
        }
        let shouldDispatch = !storage.revisionBumpScheduled
        storage.revisionBumpScheduled = true
        storage.lock.unlock()
        guard shouldDispatch else { return }

        DispatchQueue.main.async {
            self.storage.lock.lock()
            self.storage.revisionBumpScheduled = false
            let bumpDirectory = self.storage.directoryBumpPending
            self.storage.directoryBumpPending = false
            self.storage.lock.unlock()

            self.revision &+= 1
            if bumpDirectory {
                self.directoryRevision &+= 1
            }
        }
    }

    nonisolated private func startFSEventsStream() {
        let userApps = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true).path
        let themesDir = AppIdentity.supportDirectoryURL
            .appendingPathComponent("Themes", isDirectory: true).path
        let watchPaths = [
            "/Applications",
            "/System/Applications",
            userApps,
            themesDir,
        ].filter { FileManager.default.fileExists(atPath: $0) }
        guard !watchPaths.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, eventFlags, _ in
            guard let info else { return }
            let service = Unmanaged<IconCacheService>.fromOpaque(info).takeUnretainedValue()
            let paths = unsafeBitCast(eventPaths, to: NSArray.self)
            var changedApps: Set<String> = []
            var changedFiles: Set<String> = []
            var directoryModified = false

            for index in 0..<numEvents {
                guard let path = paths[index] as? String else { continue }
                let flags = eventFlags[index]
                if let appBundle = IconCacheService.enclosingAppBundlePath(for: path) {
                    if IconCacheService.shouldInvalidateAppEvent(path: path, appBundlePath: appBundle, flags: flags) {
                        changedApps.insert(appBundle)
                        let structuralMask = FSEventStreamEventFlags(
                            kFSEventStreamEventFlagItemCreated
                                | kFSEventStreamEventFlagItemRemoved
                                | kFSEventStreamEventFlagItemRenamed
                        )
                        if URL(fileURLWithPath: path).standardizedFileURL.path == appBundle, (flags & structuralMask) != 0 {
                            directoryModified = true
                        }
                    }
                } else {
                    changedFiles.insert(path)
                }
            }

            if !changedApps.isEmpty || !changedFiles.isEmpty || directoryModified {
                service.enqueueFSEventChanges(
                    appBundlePaths: changedApps,
                    filePaths: changedFiles,
                    directoryChanged: directoryModified
                )
            }
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer
        )
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            watchPaths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.35,
            flags
        ) else {
            return
        }
        FSEventStreamSetDispatchQueue(stream, storage.watcherQueue)
        FSEventStreamStart(stream)
        storage.lock.lock()
        storage.eventStream = stream
        storage.lock.unlock()
    }

    nonisolated private func enqueueFSEventChanges(
        appBundlePaths: Set<String>,
        filePaths: Set<String>,
        directoryChanged: Bool
    ) {
        storage.lock.lock()
        storage.pendingBundlePaths.formUnion(appBundlePaths)
        storage.pendingFilePaths.formUnion(filePaths)
        if directoryChanged {
            storage.pendingDirectoryChanged = true
        }
        storage.debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.flushPendingFSEventChanges()
        }
        storage.debounceWorkItem = work
        storage.lock.unlock()
        // Wait 0.45s past the last event so atomic swaps, codesign, and
        // `lsregister -f` finish before Docky queries `NSWorkspace`.
        storage.watcherQueue.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    nonisolated private func flushPendingFSEventChanges() {
        storage.lock.lock()
        let apps = storage.pendingBundlePaths
        let files = storage.pendingFilePaths
        let dirChanged = storage.pendingDirectoryChanged
        let trackedPaths = Set(storage.keysByFilePath.keys).union(storage.bundleIDsByAppPath.keys)
        storage.pendingBundlePaths.removeAll()
        storage.pendingFilePaths.removeAll()
        storage.pendingDirectoryChanged = false
        storage.debounceWorkItem = nil
        storage.lock.unlock()

        let normalizedApps = Set(apps.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        let matchingFiles = Set(files.compactMap { raw -> String? in
            let std = URL(fileURLWithPath: raw).standardizedFileURL.path
            return trackedPaths.contains(std) ? std : nil
        })

        // Any changed `.app` that isn't yet in our lookup maps could still be a
        // cached bundle under its bundle identifier (e.g. dragged from Spotlight).
        if !normalizedApps.isEmpty || !matchingFiles.isEmpty || dirChanged {
            invalidate(
                filePaths: normalizedApps.union(matchingFiles),
                directoryChanged: dirChanged
            )
        }
    }

    nonisolated private func subscribeToWorkspaceNotifications() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let labelToken = workspaceCenter.addObserver(
            forName: NSWorkspace.didChangeFileLabelsNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.invalidateAll()
        }
        let launchToken = workspaceCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleID = app.bundleIdentifier else {
                return
            }
            self?.storage.watcherQueue.async {
                _ = self?.refreshIfChanged(bundleIdentifier: bundleID, fileURL: app.bundleURL)
            }
        }
        let wakeToken = workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.storage.watcherQueue.async {
                self?.refreshAllLoadedBundles()
            }
        }
        let lsToken = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.LaunchServices.applicationRegistered"),
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.storage.watcherQueue.async {
                self?.refreshAllLoadedBundles()
            }
        }

        storage.lock.lock()
        storage.workspaceObservers = [labelToken, launchToken, wakeToken]
        storage.distributedObservers = [lsToken]
        storage.lock.unlock()
    }

    nonisolated private func refreshAllLoadedBundles() {
        storage.lock.lock()
        let snapshot = storage.bundleFingerprintsByBundleID
        storage.lock.unlock()

        var changedBundles: Set<String> = []
        var changedPaths: Set<String> = []
        for (bundleID, previous) in snapshot {
            guard let currentURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.standardizedFileURL else {
                continue
            }
            let latest = BundleFingerprint.capture(forAppURL: currentURL)
            if latest != previous {
                changedBundles.insert(bundleID)
                changedPaths.insert(previous.appPath)
                changedPaths.insert(currentURL.path)
            }
        }
        if !changedBundles.isEmpty {
            invalidate(bundleIdentifiers: changedBundles, filePaths: changedPaths)
        }
    }

    nonisolated private func loadIconAndURL(forBundleIdentifier bundleIdentifier: String) -> (NSImage, URL?) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return (Self.workspaceIcon(forFile: url.path), url)
        }
        let fallback = NSImage(systemSymbolName: "app.fill", accessibilityDescription: nil) ?? NSImage()
        return (fallback, nil)
    }

    nonisolated private func isImageFileURL(_ url: URL) -> Bool {
        Self.isImageFile(url)
    }

    nonisolated private static func isImageFile(_ url: URL) -> Bool {
        guard url.isFileURL else {
            return false
        }

        let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey])
        guard values?.isDirectory != true else {
            return false
        }

        if let contentType = values?.contentType {
            return contentType.conforms(to: .image)
        }

        return UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }
}
