//
//  InboxStore+State.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 11/4/26.
//

import CoreData
import Foundation

/// What a state change found. `unchanged` and `changed` both mean the message exists.
package enum InboxStateUpdate: Equatable {
    case changed
    case unchanged
    case missing

    package var messageExists: Bool { self != .missing }
}

/// A message state a user can change.
package enum InboxStateField {
    case read
    case archived

    /// The attribute holding the state's timestamp. Read and archived map onto the envelope's
    /// `state.read_at` and `state.dismissed_at`.
    var key: String {
        switch self {
        case .read: InboxStoreModel.Columns.readAt
        case .archived: InboxStoreModel.Columns.dismissedAt
        }
    }

    var other: InboxStateField {
        self == .read ? .archived : .read
    }
}

extension NSManagedObject {
    /// Sets `field` to `value` and stamps `updatedAt` with `date`. Returns whether anything changed: a value
    /// the message already has is a no-op that stamps nothing. The change is left unsaved for the caller.
    ///
    /// Setting a state on stamps the state's timestamp. Clearing it sets the timestamp back to nil, and
    /// clears `updatedAt` too when no other state change is left to remember.
    func setState(_ isOn: Bool, for field: InboxStateField, at date: Date) -> Bool {
        let current = value(forKey: field.key) as? Date
        if isOn {
            guard current == nil else { return false }
            setValue(date, forKey: field.key)
            setValue(date, forKey: InboxStoreModel.Columns.updatedAt)
        } else {
            guard current != nil else { return false }
            setValue(nil, forKey: field.key)
            let otherStillSet = (value(forKey: field.other.key) as? Date) != nil
            setValue(otherStillSet ? date : nil, forKey: InboxStoreModel.Columns.updatedAt)
        }
        return true
    }
}

extension InboxStore {
    /// Sets whether the message is read, by setting or clearing `state.read_at`. Setting a message to the
    /// value it already has is a no-op that reports `unchanged`.
    @discardableResult
    package func setRead(_ isRead: Bool, id: String, companyID: String) async throws -> InboxStateUpdate {
        try await set(isRead, for: .read, id: id, companyID: companyID)
    }

    /// Sets whether the message is archived, by setting or clearing `state.dismissed_at`, independently of
    /// whether it is read. Setting a message to the value it already has is a no-op that reports `unchanged`.
    @discardableResult
    package func setArchived(_ isArchived: Bool, id: String, companyID: String) async throws -> InboxStateUpdate {
        try await set(isArchived, for: .archived, id: id, companyID: companyID)
    }

    private func set(
        _ value: Bool,
        for field: InboxStateField,
        id: String,
        companyID: String
    ) async throws -> InboxStateUpdate {
        let changedAt = now()
        let update = try await perform { context -> InboxStateUpdate in
            defer { context.reset() }
            guard let object = try Self.object(id: id, companyID: companyID, in: context) else { return .missing }
            guard object.setState(value, for: field, at: changedAt) else { return .unchanged }
            Self.rewriteState(object)
            try context.save()
            return .changed
        }
        if update == .changed { changeSignal.post() }
        return update
    }

    /// Sets `field` to `value` on the company's messages that match `isRead` and `isArchived` (nil matches
    /// either) and are not already in that state, and returns how many changed. The changed messages all get
    /// the same `updatedAt`; the rest keep theirs.
    ///
    /// One batch `UPDATE`: atomic, and no message is loaded, so the Notification Service Extension's writes
    /// don't queue behind a long fetch. Posts the change signal once, and only if something changed.
    @discardableResult
    package func setState(
        _ value: Bool,
        for field: InboxStateField,
        companyID: String,
        isRead: Bool? = nil,
        isArchived: Bool? = nil
    ) async throws -> Int {
        let changedAt = now()
        let changed = try await perform { context -> Int in
            defer { context.reset() }
            var predicates = [
                NSPredicate(format: "%K == %@", InboxStoreModel.Columns.companyID, companyID),
                NSPredicate(format: "%K == nil", InboxStoreModel.Columns.deletedAt),
                Self.notInState(value, field: field)
            ]
            if let isRead { predicates.append(Self.inState(isRead, field: .read)) }
            if let isArchived { predicates.append(Self.inState(isArchived, field: .archived)) }
            return try Self.batchUpdate(value, for: field, matching: predicates, at: changedAt, in: context)
        }
        if changed > 0 { changeSignal.post() }
        return changed
    }

    /// The most IDs bound into one `IN` predicate. SQLite caps bound variables per statement at 999 on older
    /// versions, and the company ID and the state take two of them.
    static let maxIDsPerBatch = 500

    /// Sets `field` to `value` on the company's messages whose ID is in `ids` and that are not already in
    /// that state, and returns how many changed. Duplicate IDs count once, and IDs the company has no
    /// message for are ignored. The changed messages all get the same `updatedAt`; the rest keep theirs.
    ///
    /// Large ID sets run as several batch `UPDATE`s, each below SQLite's bound-variable limit, inside one
    /// call. Posts the change signal once, and only if something changed. A batch update writes straight to
    /// the store, so when a later chunk fails the earlier chunks stay changed: the signal still posts for
    /// them before the error is thrown.
    @discardableResult
    package func setState(
        _ value: Bool,
        for field: InboxStateField,
        companyID: String,
        ids: [String]
    ) async throws -> Int {
        let unique = Array(Set(ids))
        guard !unique.isEmpty else { return 0 }
        let changedAt = now()
        let outcome = try await perform { context -> ChunkedUpdate in
            defer { context.reset() }
            typealias Columns = InboxStoreModel.Columns
            return Self.updateInChunks(unique, of: Self.maxIDsPerBatch) { chunk in
                try Self.batchUpdate(
                    value,
                    for: field,
                    matching: [
                        NSPredicate(format: "%K == %@", Columns.companyID, companyID),
                        NSPredicate(format: "%K IN %@", Columns.id, chunk),
                        Self.notInState(value, field: field)
                    ],
                    at: changedAt,
                    in: context
                )
            }
        }
        if outcome.changed > 0 { changeSignal.post() }
        if let failure = outcome.failure { throw failure }
        return outcome.changed
    }

    /// How many messages a chunked update changed, and the error that stopped it early, if any.
    struct ChunkedUpdate {
        var changed = 0
        var failure: Error?
    }

    /// Runs `update` on `ids` in chunks of at most `size` and sums what each chunk changed. Stops at the
    /// first chunk that throws, keeping the count of the chunks before it, since those are already written.
    static func updateInChunks(
        _ ids: [String],
        of size: Int,
        _ update: ([String]) throws -> Int
    ) -> ChunkedUpdate {
        var outcome = ChunkedUpdate()
        for start in stride(from: 0, to: ids.count, by: size) {
            do {
                outcome.changed += try update(Array(ids[start..<min(start + size, ids.count)]))
            } catch {
                outcome.failure = error
                break
            }
        }
        return outcome
    }

    /// One batch `UPDATE` of `field` and `updatedAt` on the messages matching all `predicates`, returning how
    /// many changed. Each changed row's payload blob is rewritten afterwards so it agrees with the columns.
    ///
    /// Two batches, because one `UPDATE` cannot vary `updatedAt` by row: clearing a state is written as a
    /// change first, then the rows left with no state at all get `updatedAt` cleared in a second batch.
    private static func batchUpdate(
        _ value: Bool,
        for field: InboxStateField,
        matching predicates: [NSPredicate],
        at date: Date,
        in context: NSManagedObjectContext
    ) throws -> Int {
        let updated = try executeUpdate(
            properties: [field.key: value ? date : NSNull(), InboxStoreModel.Columns.updatedAt: date],
            matching: NSCompoundPredicate(andPredicateWithSubpredicates: predicates),
            in: context
        )
        if !value, !updated.isEmpty {
            let nothingLeft = try executeUpdate(
                properties: [InboxStoreModel.Columns.updatedAt: NSNull()],
                matching: NSCompoundPredicate(andPredicateWithSubpredicates: [
                    NSPredicate(format: "SELF IN %@", updated),
                    NSPredicate(format: "%K == nil", field.other.key)
                ]),
                in: context
            )
            reconcileStatePayloads(updated + nothingLeft, in: context)
        } else {
            reconcileStatePayloads(updated, in: context)
        }
        return updated.count
    }

    /// Runs one batch update and returns the object IDs it changed.
    private static func executeUpdate(
        properties: [String: Any],
        matching predicate: NSPredicate,
        in context: NSManagedObjectContext
    ) throws -> [NSManagedObjectID] {
        let update = NSBatchUpdateRequest(entityName: InboxStoreModel.entityName)
        update.predicate = predicate
        update.propertiesToUpdate = properties
        update.resultType = .updatedObjectIDsResultType
        guard let result = try context.execute(update) as? NSBatchUpdateResult,
              let updated = result.result as? [NSManagedObjectID] else { return [] }
        NSManagedObjectContext.mergeChanges(
            fromRemoteContextSave: [NSUpdatedObjectsKey: updated],
            into: [context]
        )
        return updated
    }

    /// The predicate matching messages not yet in `value`'s state.
    private static func notInState(_ value: Bool, field: InboxStateField) -> NSPredicate {
        NSPredicate(format: value ? "%K == nil" : "%K != nil", field.key)
    }

    private static func inState(_ value: Bool, field: InboxStateField) -> NSPredicate {
        NSPredicate(format: value ? "%K != nil" : "%K == nil", field.key)
    }

    /// The company's message with `id`, or nil when the company has none.
    package func message(id: String, companyID: String) async throws -> StoredInboxMessage? {
        try await perform { context in
            defer { context.reset() }
            guard let object = try Self.object(id: id, companyID: companyID, in: context) else { return nil }
            return try Self.storedMessage(from: object)
        }
    }

    /// The managed object for a message, or nil if there is none. A nil `companyID` matches any company.
    static func object(id: String, companyID: String?, in context: NSManagedObjectContext) throws -> NSManagedObject? {
        typealias Columns = InboxStoreModel.Columns
        let request = NSFetchRequest<NSManagedObject>(entityName: InboxStoreModel.entityName)
        if let companyID {
            request.predicate = NSPredicate(format: "%K == %@ AND %K == %@", Columns.id, id, Columns.companyID, companyID)
        } else {
            request.predicate = NSPredicate(format: "%K == %@", Columns.id, id)
        }
        request.fetchLimit = 1
        return try context.fetch(request).first
    }

    /// Rewrites one row's payload blob from its state columns, so the blob and the columns agree.
    static func rewriteState(_ object: NSManagedObject) {
        typealias Columns = InboxStoreModel.Columns
        guard let payload = object.value(forKey: Columns.payload) as? Data,
              var stored = try? InboxStoredPayload.decoded(from: payload) else { return }
        stored.envelope.state = InboxEnvelope.State(
            seenAt: stored.envelope.state.seenAt,
            readAt: object.value(forKey: Columns.readAt) as? Date,
            dismissedAt: object.value(forKey: Columns.dismissedAt) as? Date,
            deletedAt: object.value(forKey: Columns.deletedAt) as? Date,
            pinned: object.value(forKey: Columns.pinned) as? Bool ?? false
        )
        if let rewritten = try? stored.encoded() {
            object.setValue(rewritten, forKey: Columns.payload)
        }
    }

    /// The same rewrite for the rows a batch update changed, saved in one go. Best effort: the columns hold
    /// the state, so a blob left stale still reads correctly.
    private static func reconcileStatePayloads(_ ids: [NSManagedObjectID], in context: NSManagedObjectContext) {
        var didRewrite = false
        for id in ids {
            guard let object = try? context.existingObject(with: id) else { continue }
            rewriteState(object)
            didRewrite = true
        }
        if didRewrite { try? context.save() }
    }
}
