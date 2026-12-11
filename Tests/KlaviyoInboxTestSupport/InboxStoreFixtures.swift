//
//  InboxStoreFixtures.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/29/26.
//

import CoreData
import Foundation
import KlaviyoInboxCore
import SQLite3

/// Shared setup for tests that need a store: a throwaway App Group and ready-made records.
package enum InboxStoreFixtures {
    package static let groupIdentifier = "group.test"
    package static let company = "AbC123"
    /// The instant sent times are measured from, so ordering in a test reads as small offsets.
    package static let baseDate = Date(timeIntervalSince1970: 1_800_000_000)

    /// An `InboxAppGroup` backed by a fresh temporary directory, so no test shares files with another.
    package static func temporaryAppGroup() -> InboxAppGroup {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("klaviyo-inbox-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return InboxAppGroup(
            identifier: { groupIdentifier },
            containerURL: { _ in directory }
        )
    }

    /// A store on `appGroup` that signals `changeSignal`, which counts posts by default, so a test never
    /// sends a real cross-process notification unless it asks to.
    package static func store(
        appGroup: InboxAppGroup,
        maxMessages: Int = InboxStore.defaultMaxMessages,
        changeSignal: InboxChangeSignaling = RecordingInboxChangeSignal(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) -> InboxStore {
        InboxStore(appGroup: appGroup, maxMessages: maxMessages, changeSignal: changeSignal, now: now)
    }

    package struct SQLFailure: Error {
        package let code: Int32
    }

    /// Runs SQL against the store file from a second connection, the way another process would.
    package static func execute(_ sql: String, in appGroup: InboxAppGroup) throws {
        guard let directory = appGroup.inboxDirectory() else { throw SQLFailure(code: SQLITE_CANTOPEN) }
        let path = directory.appendingPathComponent(InboxStore.storeFileName).path
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let opened = sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE, nil)
        guard opened == SQLITE_OK else { throw SQLFailure(code: opened) }
        let result = sqlite3_exec(db, sql, nil, nil, nil)
        guard result == SQLITE_OK else { throw SQLFailure(code: result) }
    }

    /// The first column of the first row of a query, as text, or nil if there is none. Read from a second
    /// connection, the way another process would.
    package static func query(_ sql: String, in appGroup: InboxAppGroup) throws -> String? {
        guard let directory = appGroup.inboxDirectory() else { throw SQLFailure(code: SQLITE_CANTOPEN) }
        let path = directory.appendingPathComponent(InboxStore.storeFileName).path
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let opened = sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil)
        guard opened == SQLITE_OK else { throw SQLFailure(code: opened) }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let prepared = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard prepared == SQLITE_OK else { throw SQLFailure(code: prepared) }
        guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: text)
    }

    /// A push record with every optional field filled in, so round-trip tests exercise all of them.
    package static func record(
        tm: String,
        sentAt: Date = baseDate,
        receivedAt: Date = Date(timeIntervalSince1970: 1_800_000_000)
    ) -> InboxRecord {
        InboxRecord(
            attribution: InboxAttribution(
                transmissionID: tm,
                companyID: company,
                rawProperties: Data(#"{"tm":"\#(tm)","c":"\#(company)"}"#.utf8),
                properties: ["tm": tm, "c": company, "$flow": "F1"]
            ),
            title: "Sale",
            body: "50% off",
            thumbnailURL: URL(string: "https://example.com/i.png"),
            defaultDestination: .deepLink(URL(string: "myapp://home")!),
            sentAt: sentAt,
            content: .push(InboxPushContent(
                title: "Sale (full)",
                body: "50% off everything (full)",
                media: InboxRecordMedia(url: URL(string: "https://example.com/i.png")!, type: "png"),
                actions: [
                    InboxAction(id: "a1", label: "Shop", destination: .deepLink(URL(string: "myapp://sale")!)),
                    InboxAction(id: "a2", label: "Web", destination: .openUrl(URL(string: "https://example.com")!))
                ],
                customData: ["k1": "v1"],
                badge: InboxBadge(apsBadge: 3, config: "set_count", value: 5, notificationCount: 7),
                receivedAt: receivedAt
            ))
        )
    }

    /// A record of a type the SDK has no case for.
    package static func unknownRecord(
        tm: String,
        type: String = "coupon",
        json: String = #"{"code":"SAVE10"}"#,
        sentAt: Date = baseDate
    ) -> InboxRecord {
        var record = record(tm: tm, sentAt: sentAt)
        record.content = .unknown(type: type, json: Data(json.utf8))
        return record
    }

    /// Captures a record sent `seconds` after `baseDate`, under `companyID`.
    @discardableResult
    package static func capture(
        _ store: InboxStore,
        _ tm: String,
        sentAfterBase seconds: TimeInterval,
        companyID: String = company
    ) async -> InboxCaptureResult {
        let record = record(tm: tm, sentAt: baseDate.addingTimeInterval(seconds))
        return await store.capture(record, companyID: companyID)
    }

    /// Writes rows straight through Core Data under `model`, the way another build would have, so a test can
    /// stand in for a store an earlier or later build left behind.
    package static func writeStore(
        model: NSManagedObjectModel,
        transmissionIDs: [String],
        in appGroup: InboxAppGroup
    ) throws {
        typealias Key = InboxStoreModel.Key
        guard let directory = appGroup.inboxDirectory() else { throw SQLFailure(code: SQLITE_CANTOPEN) }
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let store = try coordinator.addPersistentStore(
            ofType: NSSQLiteStoreType,
            configurationName: nil,
            at: directory.appendingPathComponent(InboxStore.storeFileName),
            options: nil
        )
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        var failure: Error?
        context.performAndWait {
            do {
                for transmissionID in transmissionIDs {
                    let record = record(tm: transmissionID, sentAt: baseDate)
                    guard let entity = NSEntityDescription.entity(
                        forEntityName: InboxStoreModel.entityName,
                        in: context
                    ) else { throw SQLFailure(code: SQLITE_ERROR) }
                    let object = NSManagedObject(entity: entity, insertInto: context)
                    // Sets only the columns `model` has, so any version of the model can be written.
                    func set(_ value: Any?, _ key: String) {
                        if entity.propertiesByName[key] != nil { object.setValue(value, forKey: key) }
                    }
                    set(company, Key.companyID)
                    set(transmissionID, Key.transmissionID)
                    set(baseDate, Key.sentAt)
                    set(record.content.typeString, Key.type)
                    set("captured", Key.delivery)
                    try set(JSONEncoder().encode(record.defaultDestination), Key.defaultDestination)
                    try set(JSONEncoder().encode(record.attribution.properties), Key.attribution)
                    set(record.attribution.rawProperties, Key.metadata)
                    try set(record.content.encoded(), Key.content)
                }
                try context.save()
            } catch {
                failure = error
            }
        }
        if let failure { throw failure }
        try coordinator.remove(store)
    }
}
