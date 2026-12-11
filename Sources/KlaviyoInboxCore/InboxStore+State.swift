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

    /// The Bool attribute that holds the state.
    var key: String {
        switch self {
        case .read: InboxStoreModel.Key.isRead
        case .archived: InboxStoreModel.Key.isArchived
        }
    }
}

extension NSManagedObject {
    /// Sets `field` to `value` and stamps `updatedAt` with `date`. Returns whether anything changed: a value
    /// the message already has is a no-op that stamps nothing. The change is left unsaved for the caller.
    func setState(_ value: Bool, for field: InboxStateField, at date: Date) -> Bool {
        guard self.value(forKey: field.key) as? Bool != value else { return false }
        setValue(value, forKey: field.key)
        setValue(date, forKey: InboxStoreModel.Key.updatedAt)
        return true
    }
}

extension InboxStore {
    /// Sets whether the message is read. Setting a message to the value it already has is a no-op that
    /// reports `unchanged`.
    @discardableResult
    package func setRead(_ isRead: Bool, id: String, companyID: String) async throws -> InboxStateUpdate {
        try await set(isRead, for: .read, id: id, companyID: companyID)
    }

    /// Sets whether the message is archived, independently of whether it is read. Setting a message to the
    /// value it already has is a no-op that reports `unchanged`.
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
            guard let object = try Self.message(id: id, companyID: companyID, at: changedAt, in: context) else {
                return .missing
            }
            guard object.setState(value, for: field, at: changedAt) else { return .unchanged }
            try context.save()
            return .changed
        }
        if update == .changed { changeSignal.post() }
        return update
    }

    /// Sets `field` to `value` on the company's messages that match `isRead`, `isArchived` and `types` (nil
    /// matches either, or every type) and are not already in that state, and returns how many changed. The changed messages all get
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
        isArchived: Bool? = nil,
        types: InboxTypeScope? = nil
    ) async throws -> Int {
        guard !types.matchesNothing else { return 0 }
        let changedAt = now()
        let changed = try await perform { context -> Int in
            defer { context.reset() }
            typealias Key = InboxStoreModel.Key
            var predicates = [
                NSPredicate(format: "%K == %@", Key.companyID, companyID),
                NSPredicate(format: "%K != %@", field.key, NSNumber(value: value)),
                Self.notExpired(at: changedAt)
            ]
            if let isRead {
                predicates.append(NSPredicate(format: "%K == %@", Key.isRead, NSNumber(value: isRead)))
            }
            if let isArchived {
                predicates.append(NSPredicate(format: "%K == %@", Key.isArchived, NSNumber(value: isArchived)))
            }
            if let typePredicate = types?.predicate {
                predicates.append(typePredicate)
            }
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
            typealias Key = InboxStoreModel.Key
            return Self.updateInChunks(unique, of: Self.maxIDsPerBatch) { chunk in
                try Self.batchUpdate(
                    value,
                    for: field,
                    matching: [
                        NSPredicate(format: "%K == %@", Key.companyID, companyID),
                        NSPredicate(format: "%K IN %@", Key.transmissionID, chunk),
                        NSPredicate(format: "%K != %@", field.key, NSNumber(value: value)),
                        Self.notExpired(at: changedAt)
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

    /// One batch `UPDATE` of `field` and `updatedAt` on the messages matching all `predicates`. Returns how
    /// many it changed.
    private static func batchUpdate(
        _ value: Bool,
        for field: InboxStateField,
        matching predicates: [NSPredicate],
        at date: Date,
        in context: NSManagedObjectContext
    ) throws -> Int {
        let update = NSBatchUpdateRequest(entityName: InboxStoreModel.entityName)
        update.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        update.propertiesToUpdate = [field.key: value, InboxStoreModel.Key.updatedAt: date]
        update.resultType = .updatedObjectIDsResultType
        let result = try context.execute(update) as? NSBatchUpdateResult
        guard let updated = result?.result as? [NSManagedObjectID] else { return 0 }
        NSManagedObjectContext.mergeChanges(
            fromRemoteContextSave: [NSUpdatedObjectsKey: updated],
            into: [context]
        )
        return updated.count
    }

    /// The company's message with `id`, or nil when the company has none.
    package func message(id: String, companyID: String) async throws -> StoredInboxMessage? {
        let current = now()
        return try await perform { context in
            defer { context.reset() }
            self.purgeExpiredQuietly(at: current, in: context)
            guard let object = try Self.message(id: id, companyID: companyID, at: current, in: context) else {
                return nil
            }
            return try Self.storedMessage(from: object)
        }
    }

    /// The managed object for a company's message, or nil if there is none or it has expired at `date`.
    static func message(
        id: String,
        companyID: String,
        at date: Date,
        in context: NSManagedObjectContext
    ) throws -> NSManagedObject? {
        typealias Key = InboxStoreModel.Key
        let request = NSFetchRequest<NSManagedObject>(entityName: InboxStoreModel.entityName)
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "%K == %@ AND %K == %@", Key.transmissionID, id, Key.companyID, companyID),
            notExpired(at: date)
        ])
        request.fetchLimit = 1
        return try context.fetch(request).first
    }
}
