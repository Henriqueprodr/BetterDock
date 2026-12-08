//
//  DirectoryWatcher.swift
//  Docky
//
//  FSEvents watch on a directory tree with file-level events, coalesced.
//  Lets the dock live-reload config files that an editor, `betterdock` or an
//  agent rewrites in place.
//

import CoreServices
import Foundation

final class DirectoryWatcher {
    private var stream: FSEventStreamRef?
    private let url: URL
    private let latency: CFTimeInterval
    private let handler: () -> Void

    init(url: URL, latency: CFTimeInterval = 0.3, handler: @escaping () -> Void) {
        self.url = url
        self.latency = latency
        self.handler = handler
    }

    deinit {
        stop()
    }

    func start() {
        guard stream == nil else { return }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            DispatchQueue.main.async { watcher.handler() }
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [url.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            flags
        ) else { return }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.global(qos: .utility))
        FSEventStreamStart(stream)
        self.stream = stream
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}
