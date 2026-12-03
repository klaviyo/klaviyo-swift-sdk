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

/// Shared setup for tests that need a store: a throwaway App Group and ready-made envelopes.
package enum InboxStoreFixtures {
    package static let groupIdentifier = "group.test"
    package static let company = "AbC123"
    /// The instant send times are measured from, so ordering in a test reads as small offsets.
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
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        let opened = sqlite3_open_v2(path, &database, SQLITE_OPEN_READWRITE, nil)
        guard opened == SQLITE_OK else { throw SQLFailure(code: opened) }
        let result = sqlite3_exec(database, sql, nil, nil, nil)
        guard result == SQLITE_OK else { throw SQLFailure(code: result) }
    }

    /// An envelope with every field filled in, so round-trip tests exercise all of them.
    package static func envelope(
        id: String = "tm-1",
        createdAt: Date = baseDate,
        dedupeKey: String? = nil
    ) -> InboxEnvelope {
        InboxEnvelope(
            id: id,
            createdAt: createdAt,
            source: InboxEnvelope.Source(
                channel: InboxEnvelope.Value.push,
                mode: InboxEnvelope.Value.derived,
                flowID: "F1",
                campaignID: "C1",
                flowMessageID: "FM1",
                sourceSendID: id,
                dedupeKey: dedupeKey ?? id
            ),
            classification: InboxEnvelope.Classification(
                type: "promotional",
                topic: "sale",
                priority: 3,
                extras: ["k1": "v1"]
            ),
            content: InboxEnvelope.Content(
                title: "Sale",
                preview: "50% off",
                imageURL: URL(string: "https://example.com/i.png"),
                blocks: [
                    .text("50% off"),
                    .button(id: "a1", label: "Shop", action: InboxEnvelope.Action(
                        id: "a1",
                        type: InboxEnvelope.Value.deepLink,
                        url: "myapp://sale"
                    )),
                    .button(id: "a2", label: "Web", action: InboxEnvelope.Action(
                        id: "a2",
                        type: InboxEnvelope.Value.openUrl,
                        url: "https://example.com"
                    ))
                ],
                actions: [InboxEnvelope.Action(type: InboxEnvelope.Value.deepLink, url: "myapp://home")]
            ),
            presentation: InboxEnvelope.Presentation(template: "card"),
            consent: InboxEnvelope.Consent(subscriptionType: "email", basis: InboxEnvelope.Value.sourceChannelConsent)
        )
    }

    /// A parsed push for `tm`, sent at `createdAt`, filed under `company`. A store stamps `receivedAt` from
    /// its own clock when it captures, so the fixture carries none.
    package static func push(
        tm messageID: String,
        createdAt: Date = baseDate,
        companyID: String = company
    ) -> ParsedPush {
        ParsedPush(
            envelope: envelope(id: messageID, createdAt: createdAt),
            companyID: companyID,
            extras: InboxPushExtras(
                badge: InboxBadge(apsBadge: 3, config: "set_count", value: 5, notificationCount: 7),
                transport: InboxTransportFlags(
                    mutableContent: true,
                    contentAvailable: false,
                    priority: "10",
                    sound: "default"
                )
            )
        )
    }

    /// Captures a push sent `seconds` after `baseDate`, under `companyID`.
    @discardableResult
    package static func capture(
        _ store: InboxStore,
        _ messageID: String,
        sentAfterBase seconds: TimeInterval,
        companyID: String = company
    ) async -> InboxCaptureResult {
        let push = push(tm: messageID, createdAt: baseDate.addingTimeInterval(seconds), companyID: companyID)
        return await store.capture(push)
    }

    /// Writes rows straight through Core Data under `model`, the way another build would have, so a test can
    /// stand in for a store an earlier or later build left behind.
    package static func writeStore(
        model: NSManagedObjectModel,
        ids: [String],
        in appGroup: InboxAppGroup
    ) throws {
        typealias Columns = InboxStoreModel.Columns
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
                for id in ids {
                    let envelope = envelope(id: id)
                    guard let entity = NSEntityDescription.entity(
                        forEntityName: InboxStoreModel.entityName,
                        in: context
                    ) else { throw SQLFailure(code: SQLITE_ERROR) }
                    let object = NSManagedObject(entity: entity, insertInto: context)
                    object.setValue(company, forKey: Columns.companyID)
                    object.setValue(id, forKey: Columns.id)
                    object.setValue(baseDate, forKey: Columns.createdAt)
                    object.setValue(baseDate, forKey: Columns.receivedAt)
                    object.setValue(InboxEnvelope.Value.push, forKey: Columns.channel)
                    object.setValue(InboxEnvelope.Value.promotional, forKey: Columns.classificationType)
                    try object.setValue(InboxStoredPayload(envelope: envelope).encoded(), forKey: Columns.payload)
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
