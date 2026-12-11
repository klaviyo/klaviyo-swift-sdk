//
//  InboxStore.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/29/26.
//

import CoreData
import Foundation
import OSLog

/// The Inbox's Core Data store (SQLite, WAL) in the App Group, shared by the app and the Notification
/// Service Extension. Each process owns its own coordinator and context; SQLite handles the locking
/// between them. No Core Data type leaves this module.
///
/// The initializer parameters are test seams, not host options. Production passes only `appGroup`.
// `@unchecked Sendable`: the only mutable state lives in `Stack`, and is touched only on the context's
// serial queue. The stored closures are never mutated after init.
package final class InboxStore: InboxCapturing, @unchecked Sendable {
    /// Messages kept per company; the oldest by `sentAt` are removed beyond this.
    package static let defaultMaxMessages = 100
    package static let storeFileName = "klaviyo-inbox.sqlite"

    /// One store per process, created on first use: the one capture writes to and the app reads from.
    package static let shared = InboxStore(appGroup: .system, changeSignal: DarwinInboxChangeSignal())

    let appGroup: InboxAppGroup
    let maxMessages: Int
    let changeSignal: InboxChangeSignaling
    let now: @Sendable () -> Date

    /// One coordinator and one private-queue context for the life of the store. Creating them does no
    /// I/O; the persistent store is added on the context's queue the first time it is needed.
    private final class Stack: @unchecked Sendable {
        let coordinator: NSPersistentStoreCoordinator
        let context: NSManagedObjectContext
        /// Only read or written on the context's queue.
        var isLoaded = false

        init(model: NSManagedObjectModel) {
            coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
            context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
            context.persistentStoreCoordinator = coordinator
            // A uniqueness conflict must throw, not merge: a merge policy would let a second writer's save
            // "succeed" and report `.captured` for a push another process already stored, and could overwrite
            // that row's read/archived state. The throw is caught in `insert` and mapped to `.duplicate`.
            context.mergePolicy = NSErrorMergePolicy
        }
    }

    private let stack: Stack

    package init(
        appGroup: InboxAppGroup,
        maxMessages: Int = InboxStore.defaultMaxMessages,
        changeSignal: InboxChangeSignaling,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.appGroup = appGroup
        self.maxMessages = maxMessages
        self.changeSignal = changeSignal
        self.now = now
        stack = Stack(model: InboxStoreModel.current)
    }

    // MARK: - Capture

    package func capture(_ record: InboxRecord, companyID: String) async -> InboxCaptureResult {
        do {
            // A push's `receivedAt` is stamped from the injectable clock when it is captured, so it is the
            // moment the device first saw the message; a replay is a duplicate and never reaches here.
            let encoded = try EncodedRecord(record)
            let result = try await perform { context in
                defer { context.reset() }
                let result = try Self.insert(
                    record,
                    encoded: encoded,
                    companyID: companyID,
                    into: context
                )
                // Only a fresh insert can push the company over the limit; a replay never deletes. The message
                // is already saved, so a failed trim must not report the capture as failed: the next
                // capture trims everything beyond the limit. Expired messages go first, so they never count
                // against the limit. A push that arrives already expired is removed here too.
                if result == .captured {
                    self.purgeExpiredQuietly(at: self.now(), in: context)
                    do {
                        try Self.trim(companyID: companyID, keeping: self.maxMessages, in: context)
                    } catch {
                        if #available(iOS 14.0, *) {
                            Logger.mobileInboxStore.warning(
                                "Retention trim failed (error \(InboxStoreError.diagnosticCode(for: error))); the message is stored."
                            )
                        }
                    }
                }
                return result
            }
            if result == .captured { changeSignal.post() }
            return result
        } catch {
            if #available(iOS 14.0, *) {
                Logger.mobileInboxStore.error("Store write failed (error \(InboxStoreError.diagnosticCode(for: error))).")
            }
            return .failed
        }
    }

    private static func insert(
        _ record: InboxRecord,
        encoded: EncodedRecord,
        companyID: String,
        into context: NSManagedObjectContext
    ) throws -> InboxCaptureResult {
        let transmissionID = record.attribution.transmissionID
        if try exists(transmissionID: transmissionID, in: context) { return .duplicate }

        guard let entity = NSEntityDescription.entity(
            forEntityName: InboxStoreModel.entityName,
            in: context
        ) else {
            throw InboxStoreError.unavailable
        }
        typealias Key = InboxStoreModel.Key
        let message = NSManagedObject(entity: entity, insertInto: context)
        message.setValue(companyID, forKey: Key.companyID)
        message.setValue(transmissionID, forKey: Key.transmissionID)
        message.setValue(record.content.typeString, forKey: Key.type)
        message.setValue(record.title, forKey: Key.title)
        message.setValue(record.body, forKey: Key.body)
        message.setValue(record.thumbnailURL?.absoluteString, forKey: Key.thumbnailURL)
        message.setValue(encoded.destination, forKey: Key.defaultDestination)
        message.setValue(record.sentAt, forKey: Key.sentAt)
        message.setValue(record.expiresAt, forKey: Key.expiresAt)
        message.setValue(InboxDelivery.captured, forKey: Key.delivery)
        message.setValue(encoded.attribution, forKey: Key.attribution)
        message.setValue(record.attribution.rawProperties, forKey: Key.metadata)
        message.setValue(encoded.content, forKey: Key.content)
        do {
            try context.save()
        } catch {
            context.rollback()
            // Another writer may have inserted the same `tm` between the check and the save.
            if try exists(transmissionID: transmissionID, in: context) { return .duplicate }
            throw error
        }
        return .captured
    }

    private static func exists(transmissionID: String, in context: NSManagedObjectContext) throws -> Bool {
        let request = NSFetchRequest<NSManagedObject>(entityName: InboxStoreModel.entityName)
        request.predicate = NSPredicate(format: "%K == %@", InboxStoreModel.Key.transmissionID, transmissionID)
        request.fetchLimit = 1
        return try context.count(for: request) > 0
    }

    // MARK: - Read

    package func message(id: String) async throws -> StoredInboxMessage? {
        let current = now()
        return try await perform { context in
            defer { context.reset() }
            self.purgeExpiredQuietly(at: current, in: context)
            let request = NSFetchRequest<NSManagedObject>(entityName: InboxStoreModel.entityName)
            request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                NSPredicate(format: "%K == %@", InboxStoreModel.Key.transmissionID, id),
                Self.notExpired(at: current)
            ])
            request.fetchLimit = 1
            guard let object = try context.fetch(request).first else { return nil }
            return try Self.storedMessage(from: object)
        }
    }

    /// Builds the message from its columns. Throws only when the envelope itself is unreadable. An
    /// unreadable content blob never throws and never hides the row: see `InboxRecordContent.decode`.
    static func storedMessage(from object: NSManagedObject) throws -> StoredInboxMessage {
        typealias Key = InboxStoreModel.Key
        guard let transmissionID = object.value(forKey: Key.transmissionID) as? String,
              let companyID = object.value(forKey: Key.companyID) as? String,
              let type = object.value(forKey: Key.type) as? String,
              let sentAt = object.value(forKey: Key.sentAt) as? Date,
              let destinationData = object.value(forKey: Key.defaultDestination) as? Data,
              let destination = try? JSONDecoder().decode(InboxDestination.self, from: destinationData) else {
            throw InboxStoreError.unavailable
        }
        let title = object.value(forKey: Key.title) as? String
        let body = object.value(forKey: Key.body) as? String
        let metadata = object.value(forKey: Key.metadata) as? Data ?? Data("{}".utf8)
        let attribution = (object.value(forKey: Key.attribution) as? Data)
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        let content = InboxRecordContent.decode(
            type: type,
            blob: object.value(forKey: Key.content) as? Data,
            // What a push whose blob is unreadable falls back to: the envelope's text, no actions, no
            // custom data, no media, no badge, and the send time standing in for the capture time.
            fallback: InboxPushContent(title: title, body: body, receivedAt: sentAt)
        ) {
            if #available(iOS 14.0, *) {
                Logger.mobileInboxStore.warning(
                    "A stored \(type, privacy: .public) message has unreadable content; showing its defaults."
                )
            }
        }
        return StoredInboxMessage(
            id: transmissionID,
            record: InboxRecord(
                attribution: InboxAttribution(
                    transmissionID: transmissionID,
                    companyID: companyID,
                    rawProperties: metadata,
                    properties: attribution
                ),
                title: title,
                body: body,
                thumbnailURL: (object.value(forKey: Key.thumbnailURL) as? String).flatMap { URL(string: $0) },
                defaultDestination: destination,
                sentAt: sentAt,
                expiresAt: object.value(forKey: Key.expiresAt) as? Date,
                content: content
            ),
            isRead: object.value(forKey: Key.isRead) as? Bool ?? false,
            isArchived: object.value(forKey: Key.isArchived) as? Bool ?? false,
            delivery: object.value(forKey: Key.delivery) as? String ?? InboxDelivery.captured,
            updatedAt: object.value(forKey: Key.updatedAt) as? Date,
            expiresAt: object.value(forKey: Key.expiresAt) as? Date
        )
    }

    /// The encodable pieces of a record, computed once before the write so an encoding failure is reported
    /// as `.failed` instead of half-writing a row.
    private struct EncodedRecord {
        let destination: Data
        let attribution: Data
        let content: Data

        init(_ record: InboxRecord) throws {
            destination = try JSONEncoder().encode(record.defaultDestination)
            attribution = try JSONEncoder().encode(record.attribution.properties)
            content = try record.content.encoded()
        }
    }

    // MARK: - Context access

    /// Note: a SQLite lock held by another process blocks the save on this queue for as long as the lock is
    /// held. `InboxCapture` still returns `.timedOut` after its timeout, but later captures in this process
    /// queue behind the blocked one until the lock clears.
    ///
    /// Runs `work` on the store's private queue, opening the persistent store first if needed. Every
    /// public method goes through here; no context is touched from any other thread.
    func perform<T>(_ work: @escaping (NSManagedObjectContext) throws -> T) async throws -> T {
        let stack = stack
        return try await withCheckedThrowingContinuation { continuation in
            stack.context.perform {
                continuation.resume(with: Result {
                    // The purge runs when the store opens, in this process and in the Notification Service
                    // Extension alike, on the same queue and ahead of the caller's own work.
                    if try self.loadIfNeeded(stack) {
                        self.purgeExpiredQuietly(at: self.now(), in: stack.context)
                    }
                    return try work(stack.context)
                })
            }
        }
    }

    /// Opens the persistent store if it is not open yet. Returns whether this call opened it.
    private func loadIfNeeded(_ stack: Stack) throws -> Bool {
        guard !stack.isLoaded else { return false }
        guard let directory = appGroup.inboxDirectory() else {
            if #available(iOS 14.0, *) {
                Logger.mobileInboxStore.error("App Group container unavailable; the Inbox store cannot be opened.")
            }
            throw InboxStoreError.unavailable
        }
        let opener = InboxStoreOpener()
        try opener.open(stack.coordinator, at: directory.appendingPathComponent(Self.storeFileName))
        stack.isLoaded = true
        return true
    }
}
