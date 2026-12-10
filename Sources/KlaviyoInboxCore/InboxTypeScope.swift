//
//  InboxTypeScope.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 12/10/26.
//

import CoreData
import Foundation

/// Which stored message types a store call acts on. No scope means every type.
///
/// A row's type is the raw string stored as sent, so nothing is rewritten when the SDK learns a type. A
/// scope matches `type IN named OR (includeUnknown AND type NOT IN knownTypes)`.
package struct InboxTypeScope: Equatable {
    /// The type strings this SDK has a case for.
    package static let knownTypes: Set<String> = [InboxRecordContent.pushType]

    /// Stored type strings matched by name.
    package var named: Set<String>
    /// Whether a stored type string outside ``knownTypes`` matches.
    package var includeUnknown: Bool

    package init(named: Set<String>, includeUnknown: Bool) {
        self.named = named
        self.includeUnknown = includeUnknown
    }

    /// Matches no message.
    package var matchesNothing: Bool {
        named.isEmpty && !includeUnknown
    }

    /// Matches every message, the same as having no scope at all.
    package var matchesEverything: Bool {
        includeUnknown && Self.knownTypes.isSubset(of: named)
    }

    /// A stable spelling for a cursor to bind to. A scope that matches everything is `all` however it was
    /// written, so a call with no scope and one listing every type share cursors.
    package var token: String {
        if matchesEverything { return "all" }
        if matchesNothing { return "none" }
        return (named.sorted() + (includeUnknown ? ["unknown"] : [])).joined(separator: "+")
    }

    /// The predicate a store query adds, or nil when the scope matches everything. Callers return early for a
    /// scope that matches nothing.
    var predicate: NSPredicate? {
        if matchesEverything { return nil }
        let type = InboxStoreModel.Key.type
        var parts: [NSPredicate] = []
        if !named.isEmpty {
            parts.append(NSPredicate(format: "%K IN %@", type, named))
        }
        if includeUnknown {
            parts.append(NSPredicate(format: "NOT (%K IN %@)", type, Self.knownTypes))
        }
        return parts.count == 1 ? parts[0] : NSCompoundPredicate(orPredicateWithSubpredicates: parts)
    }
}

extension Optional where Wrapped == InboxTypeScope {
    /// True when the call can match no message.
    var matchesNothing: Bool {
        self?.matchesNothing ?? false
    }
}
