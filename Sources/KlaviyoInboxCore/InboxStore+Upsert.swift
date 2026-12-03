//
//  InboxStore+Upsert.swift
//  klaviyo-swift-sdk
//

import CoreData
import Foundation

/// What an upsert did with one page.
package struct InboxUpsertResult: Equatable {
    package var inserted = 0
    package var updated = 0
    package var skipped = 0

    package init() {}
}

extension InboxStore {
    /// Stores a server page: a message the company already has is updated in place, and a new one is
    /// inserted.
    ///
    /// A message's `id` is opaque: the server may mint an inbox id that has nothing to do with the send's
    /// transmission id. A message is therefore matched by `source.dedupe_key`, falling back to
    /// `source.source_send_id`, and — only for a message the server sent with neither — by the server's own
    /// `id` as its dedupe identity. A captured push and the server's copy of the same send carry the same
    /// `dedupe_key` (a captured push uses its transmission id for both), so they collapse to one row even
    /// when their `id`s differ.
    ///
    /// On update the server's copy wins outright: its `id`, content, channel, classification, and
    /// read/archive state replace the stored ones, including clearing a state the server reports as unset.
    /// Nothing is removed, and a page applies atomically: a failure rolls the whole page back.
    ///
    /// - Note: Because the server's `id` wins, a host holding the captured push's id after the server's copy
    ///   arrives should look the message up again; the row now answers to the server's id.
    package func upsert(_ envelopes: [InboxEnvelope], companyID: String) async throws -> InboxUpsertResult {
        let result = try await perform { context -> InboxUpsertResult in
            defer { context.reset() }
            var outcome = InboxUpsertResult()
            let now = self.now()
            for envelope in envelopes {
                switch try Self.upsertOne(envelope, companyID: companyID, now: now, in: context) {
                case .inserted: outcome.inserted += 1
                case .updated: outcome.updated += 1
                case .skipped: outcome.skipped += 1
                }
            }
            if outcome.inserted > 0 || outcome.updated > 0 {
                try context.save()
            }
            return outcome
        }
        if result.inserted > 0 || result.updated > 0 { changeSignal.post() }
        return result
    }

    private enum UpsertOutcome {
        case inserted
        case updated
        case skipped
    }

    /// The key a message is matched on: its `dedupe_key`, else its `source_send_id`, else the server's own
    /// `id`, which is that message's identity and stable across pages.
    private static func dedupeIdentity(of envelope: InboxEnvelope) -> String? {
        let candidates = [envelope.source.dedupeKey, envelope.source.sourceSendID, envelope.id]
        return candidates.first { !($0 ?? "").isEmpty } ?? nil
    }

    private static func upsertOne(
        _ envelope: InboxEnvelope,
        companyID: String,
        now: Date,
        in context: NSManagedObjectContext
    ) throws -> UpsertOutcome {
        typealias Columns = InboxStoreModel.Columns
        let identity = dedupeIdentity(of: envelope)
        if let existing = try match(identity: identity, companyID: companyID, in: context) {
            guard let payload = existing.value(forKey: Columns.payload) as? Data,
                  var stored = try? InboxStoredPayload.decoded(from: payload) else { return .skipped }
            // The server's copy wins, including its id and its state.
            stored.envelope = envelope
            stored.envelope.source.dedupeKey = identity
            try existing.setValue(stored.encoded(), forKey: Columns.payload)
            applyColumns(envelope, dedupeKey: identity, companyID: companyID, to: existing, isInsert: false)
            existing.setValue(now, forKey: Columns.updatedAt)
            return .updated
        }

        guard let entity = NSEntityDescription.entity(forEntityName: InboxStoreModel.entityName, in: context) else {
            throw InboxStoreError.unavailable
        }
        let object = NSManagedObject(entity: entity, insertInto: context)
        var stored = envelope
        stored.source.dedupeKey = identity
        try object.setValue(InboxStoredPayload(envelope: stored).encoded(), forKey: Columns.payload)
        object.setValue(now, forKey: Columns.receivedAt)
        applyColumns(envelope, dedupeKey: identity, companyID: companyID, to: object, isInsert: true)
        return .inserted
    }

    /// The stored row a message belongs on, matched on its dedupe identity only. Never on `id`: the server
    /// and the capture path may mint different ids for the same send.
    private static func match(
        identity: String?,
        companyID: String,
        in context: NSManagedObjectContext
    ) throws -> NSManagedObject? {
        typealias Columns = InboxStoreModel.Columns
        guard let identity else { return nil }
        let request = NSFetchRequest<NSManagedObject>(entityName: InboxStoreModel.entityName)
        request.predicate = NSPredicate(
            format: "%K == %@ AND %K == %@",
            Columns.dedupeKey, identity, Columns.companyID, companyID
        )
        request.fetchLimit = 1
        return try context.fetch(request).first
    }

    /// Writes the queryable columns from an envelope. The id and received-at are written on insert, and the
    /// id again on update because the server's id wins; received-at never moves.
    private static func applyColumns(
        _ envelope: InboxEnvelope,
        dedupeKey: String?,
        companyID: String,
        to object: NSManagedObject,
        isInsert: Bool
    ) {
        typealias Columns = InboxStoreModel.Columns
        object.setValue(companyID, forKey: Columns.companyID)
        object.setValue(envelope.id, forKey: Columns.id)
        if isInsert {
            let createdAt = envelope.createdAt ?? object.value(forKey: Columns.receivedAt) as? Date ?? Date()
            object.setValue(createdAt, forKey: Columns.createdAt)
        }
        object.setValue(envelope.expiresAt, forKey: Columns.expiresAt)
        object.setValue(envelope.source.channel, forKey: Columns.channel)
        object.setValue(envelope.classification.type, forKey: Columns.classificationType)
        object.setValue(envelope.classification.topic, forKey: Columns.topic)
        object.setValue(envelope.classification.priority, forKey: Columns.priority)
        object.setValue(envelope.state.pinned, forKey: Columns.pinned)
        object.setValue(envelope.state.readAt, forKey: Columns.readAt)
        object.setValue(envelope.state.dismissedAt, forKey: Columns.dismissedAt)
        object.setValue(envelope.state.deletedAt, forKey: Columns.deletedAt)
        object.setValue(dedupeKey, forKey: Columns.dedupeKey)
    }
}
