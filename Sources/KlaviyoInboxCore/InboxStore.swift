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
    /// Messages kept per company; the oldest by sort time are removed beyond this.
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

    package func capture(_ push: ParsedPush) async -> InboxCaptureResult {
        do {
            let payload = try InboxStoredPayload(
                envelope: push.envelope,
                attribution: push.attribution,
                extras: push.extras
            ).encoded()
            let result = try await perform { context in
                defer { context.reset() }
                let result = try Self.insert(
                    push.envelope,
                    payload: payload,
                    receivedAt: self.now(),
                    companyID: push.companyID,
                    into: context
                )
                // Only a fresh insert can push the company over the limit; a replay never deletes. The message
                // is already saved, so a failed trim must not report the capture as failed: the next
                // capture trims everything beyond the limit.
                if result == .captured {
                    do {
                        try Self.trim(companyID: push.companyID, keeping: self.maxMessages, in: context)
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

    /// Inserts a fresh message, or reports a duplicate when the `id` or the `dedupeKey` is already stored.
    /// A push captured locally and the server's copy of the same send carry the same `source.dedupe_key`,
    /// so the second one to arrive collapses onto the first row.
    static func insert(
        _ envelope: InboxEnvelope,
        payload: Data,
        receivedAt: Date,
        companyID: String,
        into context: NSManagedObjectContext
    ) throws -> InboxCaptureResult {
        if try exists(id: envelope.id, dedupeKey: envelope.source.dedupeKey, in: context) {
            return .duplicate
        }

        guard let entity = NSEntityDescription.entity(
            forEntityName: InboxStoreModel.entityName,
            in: context
        ) else {
            throw InboxStoreError.unavailable
        }
        typealias Columns = InboxStoreModel.Columns
        let message = NSManagedObject(entity: entity, insertInto: context)
        message.setValue(companyID, forKey: Columns.companyID)
        message.setValue(envelope.id, forKey: Columns.id)
        message.setValue(envelope.createdAt ?? receivedAt, forKey: Columns.createdAt)
        message.setValue(receivedAt, forKey: Columns.receivedAt)
        message.setValue(envelope.expiresAt, forKey: Columns.expiresAt)
        message.setValue(envelope.source.channel, forKey: Columns.channel)
        message.setValue(envelope.classification.type, forKey: Columns.classificationType)
        message.setValue(envelope.classification.topic, forKey: Columns.topic)
        message.setValue(envelope.classification.priority, forKey: Columns.priority)
        message.setValue(envelope.state.pinned, forKey: Columns.pinned)
        message.setValue(envelope.state.readAt, forKey: Columns.readAt)
        message.setValue(envelope.state.dismissedAt, forKey: Columns.dismissedAt)
        message.setValue(envelope.state.deletedAt, forKey: Columns.deletedAt)
        message.setValue(envelope.source.dedupeKey, forKey: Columns.dedupeKey)
        message.setValue(payload, forKey: Columns.payload)
        do {
            try context.save()
        } catch {
            context.rollback()
            // Another writer may have inserted the same `id` or `dedupeKey` between the check and the save.
            if try exists(id: envelope.id, dedupeKey: envelope.source.dedupeKey, in: context) {
                return .duplicate
            }
            throw error
        }
        return .captured
    }

    /// Whether a row with this `id`, or with this non-nil `dedupeKey`, is already stored.
    static func exists(id: String, dedupeKey: String?, in context: NSManagedObjectContext) throws -> Bool {
        typealias Columns = InboxStoreModel.Columns
        var predicates = [NSPredicate(format: "%K == %@", Columns.id, id)]
        if let dedupeKey, !dedupeKey.isEmpty {
            predicates = [NSCompoundPredicate(orPredicateWithSubpredicates: predicates + [
                NSPredicate(format: "%K == %@", Columns.dedupeKey, dedupeKey)
            ])]
        }
        let request = NSFetchRequest<NSManagedObject>(entityName: InboxStoreModel.entityName)
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        request.fetchLimit = 1
        return try context.count(for: request) > 0
    }

    // MARK: - Read

    /// The stored message with `id`, regardless of company. Nil when there is none.
    package func message(id: String) async throws -> StoredInboxMessage? {
        try await perform { context in
            defer { context.reset() }
            guard let object = try Self.object(id: id, companyID: nil, in: context) else { return nil }
            return try Self.storedMessage(from: object)
        }
    }

    static func storedMessage(from object: NSManagedObject) throws -> StoredInboxMessage {
        typealias Columns = InboxStoreModel.Columns
        guard let payload = object.value(forKey: Columns.payload) as? Data,
              let id = object.value(forKey: Columns.id) as? String,
              let companyID = object.value(forKey: Columns.companyID) as? String,
              let receivedAt = object.value(forKey: Columns.receivedAt) as? Date else {
            throw InboxStoreError.unavailable
        }
        let stored = try InboxStoredPayload.decoded(from: payload)
        let state = InboxEnvelope.State(
            seenAt: stored.envelope.state.seenAt,
            readAt: object.value(forKey: Columns.readAt) as? Date,
            dismissedAt: object.value(forKey: Columns.dismissedAt) as? Date,
            deletedAt: object.value(forKey: Columns.deletedAt) as? Date,
            pinned: object.value(forKey: Columns.pinned) as? Bool ?? false
        )
        return StoredInboxMessage(
            id: id,
            companyID: companyID,
            payload: InboxStoredPayload(
                envelope: stored.envelope,
                attribution: stored.attribution,
                extras: stored.extras
            ),
            state: state,
            receivedAt: receivedAt,
            updatedAt: object.value(forKey: Columns.updatedAt) as? Date
        )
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
                    try self.loadIfNeeded(stack)
                    return try work(stack.context)
                })
            }
        }
    }

    private func loadIfNeeded(_ stack: Stack) throws {
        guard !stack.isLoaded else { return }
        guard let directory = appGroup.inboxDirectory() else {
            if #available(iOS 14.0, *) {
                Logger.mobileInboxStore.error("App Group container unavailable; the Inbox store cannot be opened.")
            }
            throw InboxStoreError.unavailable
        }
        let opener = InboxStoreOpener()
        try opener.open(stack.coordinator, at: directory.appendingPathComponent(Self.storeFileName))
        stack.isLoaded = true
    }
}
