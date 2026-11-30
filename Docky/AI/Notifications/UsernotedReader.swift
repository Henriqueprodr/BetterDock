//
//  UsernotedReader.swift
//  Docky
//
//  Reads other apps' notifications from Notification Center's own database
//  (macOS 15+: ~/Library/Group Containers/group.com.apple.usernoted/db2/db).
//  There is no public API for this; the database is TCC-protected, so Docky
//  needs Full Disk Access. Opened read-only; the schema is undocumented, so
//  any surprise disables the feature instead of failing loudly.
//

import AppKit
import Foundation
import SQLite3

final class UsernotedReader {
    enum State: Equatable {
        case idle
        case running
        case needsFullDiskAccess
        case unavailable(String)
    }

    private(set) var state: State = .idle
    var onNotifications: (([IncomingNotification]) -> Void)?

    private var watcher: DirectoryWatcher?
    private var lastRecordID: Int64 = 0
    private var pollTimer: Timer?

    static var databaseDirectory: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2", isDirectory: true)
    }

    static var databaseURL: URL { databaseDirectory.appendingPathComponent("db") }

    static var hasFullDiskAccess: Bool {
        FileManager.default.isReadableFile(atPath: databaseURL.path)
            && (try? FileHandle(forReadingFrom: databaseURL))?.readData(ofLength: 16).isEmpty == false
    }

    func start() {
        guard state != .running else { return }
        guard Self.hasFullDiskAccess else {
            state = .needsFullDiskAccess
            return
        }
        // Start after the newest existing record: only new notifications matter.
        switch query("SELECT MAX(rec_id) FROM record", bind: nil, row: { statement in sqlite3_column_int64(statement, 0) }) {
        case let .success(rows):
            lastRecordID = rows.first ?? 0
        case let .failure(message):
            state = .unavailable(message)
            return
        }
        state = .running
        watcher = DirectoryWatcher(url: Self.databaseDirectory, latency: 0.5) { [weak self] in self?.readNew() }
        watcher?.start()
        // Backstop: WAL checkpoints don't always produce file events.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readNew() }
        }
    }

    func stop() {
        watcher?.stop()
        watcher = nil
        pollTimer?.invalidate()
        pollTimer = nil
        if state == .running { state = .idle }
    }

    private func readNew() {
        guard state == .running else { return }
        let sql = """
            SELECT r.rec_id, a.identifier, r.data, r.delivered_date
            FROM record r JOIN app a ON a.app_id = r.app_id
            WHERE r.rec_id > ?
            ORDER BY r.rec_id ASC
            LIMIT 50
            """
        let result = query(sql, bind: { sqlite3_bind_int64($0, 1, self.lastRecordID) }) { statement -> (Int64, IncomingNotification?) in
            let recordID = sqlite3_column_int64(statement, 0)
            let bundle = sqlite3_column_text(statement, 1).map { String(cString: $0) }
            var data = Data()
            if let blob = sqlite3_column_blob(statement, 2) {
                data = Data(bytes: blob, count: Int(sqlite3_column_bytes(statement, 2)))
            }
            let delivered = sqlite3_column_double(statement, 3)
            return (recordID, Self.decode(recordID: recordID, bundle: bundle, data: data, delivered: delivered))
        }
        guard case let .success(rows) = result, !rows.isEmpty else { return }
        lastRecordID = rows.map(\.0).max() ?? lastRecordID
        let notifications = rows.compactMap(\.1)
        if !notifications.isEmpty { onNotifications?(notifications) }
    }

    private static func decode(recordID: Int64, bundle: String?, data: Data, delivered: Double) -> IncomingNotification? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let request = plist["req"] as? [String: Any] ?? [:]
        let title = request["titl"] as? String
        let subtitle = request["subt"] as? String
        let body = request["body"] as? String ?? ""
        guard !(title ?? "").isEmpty || !body.isEmpty else { return nil }
        let bundleID = bundle ?? plist["app"] as? String
        let appName = bundleID.flatMap { NSWorkspaceAppName.name(for: $0) } ?? bundleID ?? "App"
        let date = delivered > 0 ? Date(timeIntervalSinceReferenceDate: delivered) : Date()
        return IncomingNotification(
            id: "n\(recordID)",
            bundleIdentifier: bundleID,
            appName: appName,
            title: title,
            subtitle: subtitle,
            body: body,
            date: date
        )
    }

    // MARK: SQLite

    private enum QueryResult<T> {
        case success([T])
        case failure(String)
    }

    private func query<T>(_ sql: String, bind: ((OpaquePointer?) -> Void)?, row: (OpaquePointer?) -> T) -> QueryResult<T> {
        var db: OpaquePointer?
        let uri = "file:\(Self.databaseURL.path)?mode=ro"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return .failure("Couldn't open the Notification Center database")
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 250)

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            let message = String(cString: sqlite3_errmsg(db))
            return .failure("Unexpected Notification Center database layout (\(message))")
        }
        defer { sqlite3_finalize(statement) }
        bind?(statement)
        var rows: [T] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append(row(statement))
        }
        return .success(rows)
    }
}

enum NSWorkspaceAppName {
    private static var cache: [String: String] = [:]

    static func name(for bundleIdentifier: String) -> String? {
        if let cached = cache[bundleIdentifier] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        cache[bundleIdentifier] = name
        return name
    }
}
