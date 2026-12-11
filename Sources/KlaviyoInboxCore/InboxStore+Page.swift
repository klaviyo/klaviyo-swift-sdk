//
//  InboxStore+Page.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 11/4/26.
//

import CoreData
import Foundation
import OSLog

/// A position in a company's messages: the sort position of the last message on a page.
package struct InboxStoreCursor: Equatable {
    package var sentAt: Date
    package var transmissionID: String

    package init(sentAt: Date, transmissionID: String) {
        self.sentAt = sentAt
        self.transmissionID = transmissionID
    }
}

/// One page of a company's stored messages.
package struct InboxStorePage: Equatable {
    package var messages: [StoredInboxMessage]
    /// Pass as `after` for the next page. Nil on the last page.
    package var next: InboxStoreCursor?

    package init(messages: [StoredInboxMessage], next: InboxStoreCursor?) {
        self.messages = messages
        self.next = next
    }
}

extension InboxStore {
    /// One page of the company's messages, newest first by `sentAt`, then `transmissionID`.
    /// Pages by keyset, so a message captured or removed between pages never shifts a page boundary.
    ///
    /// `isRead` and `isArchived` narrow the page to messages in that state; nil matches either. Both are
    /// applied by the fetch, so a page is always `limit` matching messages when that many exist, and the
    /// cursor it returns continues the same filtered walk.
    ///
    /// `types` narrows the page; nil matches every type. A scope that matches nothing returns an empty page.
    ///
    /// A stored row whose envelope cannot be read, such as a default destination that no longer decodes, is
    /// skipped and logged, so it cannot keep the rest of the inbox from loading. An unreadable content blob
    /// is different: the row stays and reads with capture defaults. The page can then hold fewer than
    /// `limit` messages while `next` is still set.
    package func page(
        companyID: String,
        limit: Int,
        after: InboxStoreCursor?,
        isRead: Bool? = nil,
        isArchived: Bool? = nil,
        types: InboxTypeScope? = nil
    ) async throws -> InboxStorePage {
        guard limit > 0, !types.matchesNothing else { return InboxStorePage(messages: [], next: nil) }
        let current = now()
        return try await perform { context in
            defer { context.reset() }
            self.purgeExpiredQuietly(at: current, in: context)
            typealias Key = InboxStoreModel.Key
            let request = NSFetchRequest<NSManagedObject>(entityName: InboxStoreModel.entityName)
            var predicates = [NSPredicate(format: "%K == %@", Key.companyID, companyID), Self.notExpired(at: current)]
            if let after {
                predicates.append(NSPredicate(
                    format: "%K < %@ OR (%K == %@ AND %K < %@)",
                    Key.sentAt, after.sentAt as NSDate,
                    Key.sentAt, after.sentAt as NSDate,
                    Key.transmissionID, after.transmissionID
                ))
            }
            if let isRead {
                predicates.append(NSPredicate(format: "%K == %@", Key.isRead, NSNumber(value: isRead)))
            }
            if let isArchived {
                predicates.append(NSPredicate(format: "%K == %@", Key.isArchived, NSNumber(value: isArchived)))
            }
            if let typePredicate = types?.predicate {
                predicates.append(typePredicate)
            }
            request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
            request.sortDescriptors = [
                NSSortDescriptor(key: Key.sentAt, ascending: false),
                NSSortDescriptor(key: Key.transmissionID, ascending: false)
            ]
            // One extra row tells whether another page exists, without a second query.
            request.fetchLimit = limit + 1
            let fetched = try context.fetch(request)
            let objects = Array(fetched.prefix(limit))
            // Built before decoding, so a row that cannot be decoded still lets the caller page past it.
            let next = fetched.count > limit ? try objects.last.map(Self.cursor(after:)) : nil
            let messages = objects.compactMap { Self.decodedOrSkipped($0) }
            return InboxStorePage(messages: messages, next: next)
        }
    }

    /// How many of the company's messages are unread and not archived, the count an inbox badge shows,
    /// narrowed to `types` (nil counts every type). Counted by the store, so no message is loaded to answer.
    package func unreadCount(companyID: String, types: InboxTypeScope? = nil) async throws -> Int {
        guard !types.matchesNothing else { return 0 }
        let current = now()
        return try await perform { context in
            defer { context.reset() }
            self.purgeExpiredQuietly(at: current, in: context)
            let request = NSFetchRequest<NSManagedObject>(entityName: InboxStoreModel.entityName)
            var predicates = [
                Self.notExpired(at: current),
                NSPredicate(format: "%K == %@", InboxStoreModel.Key.companyID, companyID),
                NSPredicate(format: "%K == %@", InboxStoreModel.Key.isRead, NSNumber(value: false)),
                NSPredicate(format: "%K == %@", InboxStoreModel.Key.isArchived, NSNumber(value: false))
            ]
            if let typePredicate = types?.predicate {
                predicates.append(typePredicate)
            }
            request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
            return try context.count(for: request)
        }
    }

    private static func decodedOrSkipped(_ object: NSManagedObject) -> StoredInboxMessage? {
        do {
            return try storedMessage(from: object)
        } catch {
            if #available(iOS 14.0, *) {
                Logger.mobileInboxStore.warning(
                    "Skipped a stored message that could not be read (error \(InboxStoreError.diagnosticCode(for: error)))."
                )
            }
            return nil
        }
    }

    /// Built from the stored `sentAt`, the value the query orders by, so the cursor can never
    /// disagree with how `capture` derived it.
    private static func cursor(after object: NSManagedObject) throws -> InboxStoreCursor {
        typealias Key = InboxStoreModel.Key
        guard let sentAt = object.value(forKey: Key.sentAt) as? Date,
              let transmissionID = object.value(forKey: Key.transmissionID) as? String else {
            throw InboxStoreError.unavailable
        }
        return InboxStoreCursor(sentAt: sentAt, transmissionID: transmissionID)
    }
}
