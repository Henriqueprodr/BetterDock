//
//  StatusPublisher.swift
//  Docky
//
//  Writes `state/status.json` whenever something an outside tool cares
//  about changes: active mode, pending switch, focus session, current
//  activity classification, held notifications, classifier stats. The CLI
//  and MCP server read this file instead of keeping a connection open.
//

import Foundation

final class StatusPublisher {
    static let shared = StatusPublisher()

    static var stateDirectoryURL: URL {
        AppIdentity.supportDirectoryURL.appendingPathComponent("state", isDirectory: true)
    }

    static var statusFileURL: URL {
        stateDirectoryURL.appendingPathComponent("status.json")
    }

    private var sections: [(String, () -> AnyJSON)] = []
    private var pendingWrite: DispatchWorkItem?

    private init() {}

    /// Adds a top-level section produced by `provider` at write time.
    func register(section name: String, provider: @escaping () -> AnyJSON) {
        sections.removeAll { $0.0 == name }
        sections.append((name, provider))
    }

    func scheduleWrite() {
        pendingWrite?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.writeNow() }
        pendingWrite = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    func snapshot() -> AnyJSON {
        var object: [String: AnyJSON] = [
            "updatedAt": .string(ISO8601DateFormatter().string(from: Date())),
            "pid": .number(Double(ProcessInfo.processInfo.processIdentifier)),
            "version": .string(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""),
        ]
        object["modes"] = ModeStatus.snapshot()
        for (name, provider) in sections {
            object[name] = provider()
        }
        return .object(object)
    }

    func writeNow() {
        pendingWrite = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(snapshot()) else { return }
        try? FileManager.default.createDirectory(at: Self.stateDirectoryURL, withIntermediateDirectories: true)
        try? data.write(to: Self.statusFileURL, options: .atomic)
    }
}

enum ModeStatus {
    static func snapshot() -> AnyJSON {
        let store = ModeStore.shared
        var object: [String: AnyJSON] = [
            "enabled": .bool(store.isEnabled),
            "active": store.activeModeID.map(AnyJSON.string) ?? .null,
            "available": .array(store.modes.map { mode in
                .object([
                    "id": .string(mode.id),
                    "name": .string(mode.name),
                    "symbol": .string(mode.resolvedSymbol),
                    "color": mode.color.map(AnyJSON.string) ?? .null,
                ])
            }),
            "directory": .string(ModeStore.directoryURL.path),
        ]
        if let pending = store.pendingSwitch {
            object["pendingSwitch"] = .object([
                "target": .string(pending.targetID),
                "remainingSeconds": .number(pending.remaining().rounded()),
            ])
        }
        if let session = store.focusSession {
            object["focusSession"] = .object([
                "mode": session.modeID.map(AnyJSON.string) ?? .null,
                "remainingSeconds": .number(session.remaining().rounded()),
                "endsAt": .string(ISO8601DateFormatter().string(from: session.endsAt)),
            ])
        }
        if !store.loadErrors.isEmpty {
            object["loadErrors"] = .array(store.loadErrors.map(AnyJSON.string))
        }
        return .object(object)
    }
}
