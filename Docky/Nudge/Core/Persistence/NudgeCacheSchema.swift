import Foundation
import SwiftData

/// The local Google cache Docky keeps for the Nudge engine. Docky starts from a single schema
/// version; add a `V2` and a lightweight stage here when a model changes.
enum NudgeCacheSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [
            StoredTask.self,
            StoredTaskList.self,
            StoredReminderDelivery.self,
            StoredTaskPanelState.self,
            StoredSyncMetadata.self,
            StoredTaskPendingAction.self,
            StoredCalendarDescriptor.self,
            StoredCalendarEvent.self,
            StoredCalendarSyncMetadata.self,
        ]
    }
}

enum NudgeCacheMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [NudgeCacheSchemaV1.self]
    }

    static var stages: [MigrationStage] {
        []
    }
}

enum NudgeStorage {
    /// `~/Library/Application Support/Docky Local/nudge`
    static var directoryURL: URL {
        AppIdentity.supportDirectoryURL.appendingPathComponent("nudge", isDirectory: true)
    }
}
