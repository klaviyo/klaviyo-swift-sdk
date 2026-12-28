//
//  InboxStore+Expiry.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 12/11/26.
//

import CoreData
import Foundation
import OSLog

extension InboxStore {
    /// Matches the messages that have not expired at `date`: those with no expiry, and those whose expiry is
    /// after `date`. The boundary is inclusive, so a message whose expiry equals `date` is expired.
    static func notExpired(at date: Date) -> NSPredicate {
        let key = InboxStoreModel.Key.expiresAt
        return NSPredicate(format: "%K == nil OR %K > %@", key, key, date as NSDate)
    }

    /// Removes every message whose expiry is at or before `date`, whatever its type, and returns how many were
    /// removed. A message with no expiry is left alone.
    ///
    /// Finds the object IDs first, then removes them with one batch delete, the way ``trim`` does, so no
    /// message is loaded. Nothing is written when none has expired.
    private static func deleteExpired(at date: Date, in context: NSManagedObjectContext) throws -> Int {
        let key = InboxStoreModel.Key.expiresAt
        let request = NSFetchRequest<NSManagedObjectID>(entityName: InboxStoreModel.entityName)
        request.resultType = .managedObjectIDResultType
        request.predicate = NSPredicate(format: "%K != nil AND %K <= %@", key, key, date as NSDate)
        let expired = try context.fetch(request)
        guard !expired.isEmpty else { return 0 }

        let delete = NSBatchDeleteRequest(objectIDs: expired)
        delete.resultType = .resultTypeObjectIDs
        let result = try context.execute(delete) as? NSBatchDeleteResult
        guard let deleted = result?.result as? [NSManagedObjectID] else { return 0 }
        NSManagedObjectContext.mergeChanges(
            fromRemoteContextSave: [NSDeletedObjectsKey: deleted],
            into: [context]
        )
        return deleted.count
    }

    /// Removes the messages that have expired at `date`, posts the change signal when it removed any, and returns
    /// how many it removed. A failure is logged and not thrown: the purge never keeps a read or a capture from completing, and the not-expired
    /// predicate on every query keeps an unpurged message out of the results.
    @discardableResult
    func purgeExpired(at date: Date, in context: NSManagedObjectContext) -> Int {
        do {
            let removed = try Self.deleteExpired(at: date, in: context)
            if removed > 0 { changeSignal.post() }
            return removed
        } catch {
            if #available(iOS 14.0, *) {
                Logger.mobileInboxStore.warning(
                    "Expiry purge failed (error \(InboxStoreError.diagnosticCode(for: error))); expired messages stay out of results."
                )
            }
            return 0
        }
    }
}
