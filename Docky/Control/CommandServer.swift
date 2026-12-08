//
//  CommandServer.swift
//  Docky
//
//  Receives commands from `betterdock` / the MCP server over a distributed
//  notification and answers by writing `state/replies/<id>.json`. No
//  sockets, no daemon: the CLI posts, the dock replies, the CLI reads.
//

import Foundation

enum CommandTransport {
    static let notificationName = Notification.Name("\(AppIdentity.fallbackBundleIdentifier).command")
    static let jsonKey = "json"
    static let replyKey = "reply"

    static var repliesDirectoryURL: URL {
        StatusPublisher.stateDirectoryURL.appendingPathComponent("replies", isDirectory: true)
    }

    static func replyURL(for id: String) -> URL {
        repliesDirectoryURL.appendingPathComponent("\(id).json")
    }
}

final class CommandServer {
    static let shared = CommandServer()

    private var observer: NSObjectProtocol?

    private init() {}

    func start() {
        guard observer == nil else { return }
        try? FileManager.default.createDirectory(at: CommandTransport.repliesDirectoryURL, withIntermediateDirectories: true)
        cleanStaleReplies()
        observer = DistributedNotificationCenter.default().addObserver(
            forName: CommandTransport.notificationName,
            object: nil,
            queue: .main
        ) { notification in
            guard let info = notification.userInfo,
                  let json = info[CommandTransport.jsonKey] as? String
            else { return }
            let replyID = info[CommandTransport.replyKey] as? String
            Task { @MainActor in
                let result = await DockyCommandRouter.shared.handle(json: json)
                guard let replyID, Self.isSafeReplyID(replyID) else { return }
                CommandServer.writeReply(result, id: replyID)
            }
        }
    }

    private static func isSafeReplyID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
    }

    private static func writeReply(_ result: AnyJSON, id: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(result) else { return }
        try? data.write(to: CommandTransport.replyURL(for: id), options: .atomic)
    }

    private func cleanStaleReplies() {
        let fileManager = FileManager.default
        let cutoff = Date().addingTimeInterval(-3600)
        let urls = (try? fileManager.contentsOfDirectory(
            at: CommandTransport.repliesDirectoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        for url in urls {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if (modified ?? .distantPast) < cutoff { try? fileManager.removeItem(at: url) }
        }
    }
}
