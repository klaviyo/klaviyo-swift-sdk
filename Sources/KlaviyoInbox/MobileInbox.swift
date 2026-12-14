//
//  MobileInbox.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 11/4/26.
//

import Foundation
import KlaviyoCore
import KlaviyoInboxCore

/// Read access to the on-device inbox. Reached through `KlaviyoSDK().mobileInbox`.
///
/// Reads cover the company the SDK was initialized with this session. Before `initialize`, a page is
/// empty. Every call is safe from the main thread, and a store failure surfaces as ``InboxError``.
public struct MobileInbox: Sendable {
    fileprivate let store: InboxStore
    /// The company this session was initialized with, or nil before `initialize`.
    fileprivate let companyID: @Sendable () -> String?
    private let makeChanges: @Sendable () -> AsyncStream<Void>
    /// Runs before every read or change of the store. Production applies a pending profile reset here, so
    /// no call sees the previous profile's messages. A throw stops the call.
    fileprivate let beforeAccess: @Sendable () async throws -> Void
    /// Hands a click event to the SDK's analytics. Injected so tests can capture it.
    let dispatchClick: @Sendable (Event) -> Void

    init(
        store: InboxStore,
        companyID: @escaping @Sendable () -> String?,
        changes: @escaping @Sendable () -> AsyncStream<Void> = { AsyncStream { $0.finish() } },
        beforeAccess: @escaping @Sendable () async throws -> Void = {},
        dispatchClick: @escaping @Sendable (Event) -> Void = { EventDispatcher.shared.dispatch(.createEvent($0)) }
    ) {
        self.store = store
        self.companyID = companyID
        makeChanges = changes
        self.beforeAccess = beforeAccess
        self.dispatchClick = dispatchClick
    }

    /// Fires when the inbox may have changed: a push was captured, a message's state changed, or messages
    /// were cleared, in this process or in the Notification Service Extension. It carries no data. Fetch
    /// the page you are showing again.
    ///
    /// A suspended app does not hear a change that happened while it was suspended, so also fetch again
    /// when your app returns to the foreground.
    public var changes: AsyncStream<Void> {
        makeChanges()
    }

    /// Fetches one page of the current company's messages, newest first. The query's filters choose
    /// which messages the page is made of, so archived messages are left out unless it asks for them.
    /// The page is empty when nothing has been captured yet.
    ///
    /// By default a page holds every type, including ``InboxMessageType/unknown``. If your app only shows
    /// some types, pass ``InboxQuery/types``, for example `InboxQuery(types: [.push])`.
    ///
    /// - Throws: ``InboxError/invalidCursor`` when the query's cursor is malformed, did not come from
    ///   this inbox, or was returned for a query with different filters or `types`, and
    ///   ``InboxError/storageFailure`` when the store could not answer.
    public func fetchPage(_ query: InboxQuery = InboxQuery()) async throws -> InboxPage {
        guard let companyID = companyID() else { return InboxPage(messages: [], nextCursor: nil) }
        let after = try query.cursor?.position(
            forCompany: companyID,
            readFilter: query.readFilter,
            archiveFilter: query.archiveFilter,
            types: query.types
        )
        do {
            try await beforeAccess()
            let page = try await store.page(
                companyID: companyID,
                limit: query.pageSize,
                after: after,
                isRead: query.readFilter.isRead,
                isArchived: query.archiveFilter.isArchived,
                types: query.types.scope
            )
            return InboxPage(
                messages: page.messages.map { InboxMessage($0) },
                nextCursor: page.next.map {
                    InboxCursor(
                        $0,
                        readFilter: query.readFilter,
                        archiveFilter: query.archiveFilter,
                        types: query.types,
                        companyID: companyID
                    )
                }
            )
        } catch {
            throw InboxError.storageFailure
        }
    }

    /// Counts the current company's messages that are unread and not archived, the count an inbox
    /// badge shows. Zero when nothing has been captured yet.
    ///
    /// - Parameter types: The types to count. `nil` counts every type, including
    ///   ``InboxMessageType/unknown``. Pass the types your app shows so the badge matches. An empty set
    ///   counts nothing.
    /// - Throws: ``InboxError/storageFailure`` when the store could not answer.
    public func fetchUnreadCount(types: Set<InboxMessageType>? = nil) async throws -> Int {
        guard let companyID = companyID() else { return 0 }
        do {
            try await beforeAccess()
            return try await store.unreadCount(companyID: companyID, types: types.scope)
        } catch {
            throw InboxError.storageFailure
        }
    }
}

extension MobileInbox {
    /// The current company's stored message with `id`, or nil when there is none or the SDK is not
    /// initialized yet.
    func storedMessage(id: String) async throws -> InboxMessage? {
        guard let companyID = companyID() else { return nil }
        do {
            try await beforeAccess()
            return try await store.message(id: id, companyID: companyID).map { InboxMessage($0) }
        } catch {
            throw InboxError.storageFailure
        }
    }
}

extension MobileInbox {
    /// Puts a message into a state. Read and archived are independent, and putting a message into the
    /// state it is already in changes nothing.
    ///
    /// - Returns: Whether this device has a message with `id` for the current company, whether or not the
    ///   state changed it. `false` when it has none, for example because retention removed it, or when
    ///   the SDK is not initialized yet.
    /// - Throws: ``InboxError/storageFailure`` when the store could not complete the change.
    @discardableResult
    public func setMessageState(_ state: InboxMessageStateChange, for id: String) async throws -> Bool {
        guard let companyID = companyID() else { return false }
        do {
            try await beforeAccess()
            let update: InboxStateUpdate
            switch state {
            case .read: update = try await store.setRead(true, id: id, companyID: companyID)
            case .unread: update = try await store.setRead(false, id: id, companyID: companyID)
            case .archived: update = try await store.setArchived(true, id: id, companyID: companyID)
            case .unarchived: update = try await store.setArchived(false, id: id, companyID: companyID)
            }
            return update.messageExists
        } catch {
            throw InboxError.storageFailure
        }
    }
}

extension MobileInbox {
    /// Sets `state` on every message matching `filter`, for example "mark all as read".
    ///
    /// Applies to the current company's messages that match `filter`, including ``InboxFilter/types``. A
    /// message already in `state` is never matched, so it
    /// isn't counted and isn't changed. That means a filter that allows only such messages changes nothing
    /// and returns 0: `.read` with `read: .read`, `.unread` with `read: .unread`, `.archived` with
    /// `archive: .archived`, or `.unarchived` with `archive: .active`.
    ///
    /// ``changes`` fires once, or not at all when nothing changed.
    ///
    /// ```swift
    /// // Set the state of every message in the inbox to `archived`.
    /// try await inbox.setMessageState(.archived, matching: .allMessages)
    ///
    /// // Mark everything in the visible inbox as read.
    /// try await inbox.setMessageState(.read, matching: .where(read: .unread, archive: .active))
    ///
    /// // Restore archived messages.
    /// try await inbox.setMessageState(.unarchived, matching: .where(read: .all, archive: .archived))
    /// ```
    ///
    /// - Returns: How many messages changed. 0 when none changed, when the filter can't match (see above),
    ///   and when the SDK isn't initialized yet.
    /// - Throws: ``InboxError/storageFailure`` when the store couldn't complete the change.
    @discardableResult
    public func setMessageState(
        _ state: InboxMessageStateChange,
        matching filter: InboxFilter
    ) async throws -> Int {
        guard let companyID = companyID() else { return 0 }
        do {
            try await beforeAccess()
            let (field, value) = state.stateChange
            return try await store.setState(
                value,
                for: field,
                companyID: companyID,
                isRead: filter.readFilter.isRead,
                isArchived: filter.archiveFilter.isArchived,
                types: filter.types.scope
            )
        } catch {
            throw InboxError.storageFailure
        }
    }
}

extension MobileInbox {
    /// Sets `state` on the messages with the given IDs, for example "archive the selected messages".
    ///
    /// Applies to the current company's messages. IDs this device has no message for, including IDs that
    /// belong to another company, are ignored, and an ID repeated in `ids` counts once. A message already in
    /// `state` isn't changed, so it isn't counted and keeps its `updatedAt`.
    ///
    /// ``changes`` fires once, or not at all when nothing changed.
    ///
    /// ```swift
    /// let archived = try await inbox.setMessageState(.archived, for: selectedIDs)
    /// ```
    ///
    /// - Returns: How many messages changed. 0 when none changed, when `ids` is empty, and when the SDK
    ///   isn't initialized yet.
    /// - Throws: ``InboxError/storageFailure`` when the store couldn't complete the change.
    @discardableResult
    public func setMessageState(_ state: InboxMessageStateChange, for ids: [String]) async throws -> Int {
        guard !ids.isEmpty, let companyID = companyID() else { return 0 }
        do {
            try await beforeAccess()
            let (field, value) = state.stateChange
            return try await store.setState(value, for: field, companyID: companyID, ids: ids)
        } catch {
            throw InboxError.storageFailure
        }
    }
}

extension MobileInbox {
    /// Removes the messages this device has for the current company, of every type by default. If your app
    /// only shows some types, pass them, for example `types: [.push]`, to leave the others alone.
    ///
    /// Messages for other companies on the device are left alone. This does not clear the inbox for a
    /// profile reset: calling `resetProfile()` clears the inbox in full, for every company, so one
    /// profile's messages are never shown to the next.
    ///
    /// - Parameter types: The types to remove. `nil` removes every type. An empty set removes nothing.
    /// - Returns: How many messages were removed. 0 when there were none, or when the SDK is not
    ///   initialized yet.
    /// - Throws: ``InboxError/storageFailure`` when the store could not complete the removal.
    @discardableResult
    public func clearAll(types: Set<InboxMessageType>? = nil) async throws -> Int {
        guard let companyID = companyID() else { return 0 }
        do {
            try await beforeAccess()
            return try await store.clear(companyID: companyID, types: types.scope)
        } catch {
            throw InboxError.storageFailure
        }
    }
}

/// A local state a message can be put into.
public enum InboxMessageStateChange: Hashable, Sendable {
    case read
    case unread
    case archived
    case unarchived
}

/// Which messages ``InboxQuery/readFilter`` returns.
public enum InboxReadFilter: Hashable, Sendable {
    /// Read and unread messages.
    case all
    /// Unread messages only.
    case unread
    /// Read messages only.
    case read
}

/// Which messages ``InboxQuery/archiveFilter`` returns.
public enum InboxArchiveFilter: Hashable, Sendable {
    /// Messages that are not archived.
    case active
    /// Archived messages only.
    case archived
    /// Archived and not archived messages.
    case all
}

/// Which messages a bulk call such as ``MobileInbox/setMessageState(_:matching:)`` applies to. There is
/// no default, so a call that changes many messages says which ones. The filters narrow the current
/// company's messages the way they do for ``InboxQuery``.
public struct InboxFilter: Hashable, Sendable {
    /// Whether read messages, unread messages, or both match.
    public let readFilter: InboxReadFilter
    /// Whether archived messages, messages that are not archived, or both match.
    public let archiveFilter: InboxArchiveFilter
    /// The types that match. `nil` matches every type, including ``InboxMessageType/unknown``. If your app
    /// only shows some types, pass them. An empty set matches nothing.
    public let types: Set<InboxMessageType>?

    /// Matches every message of every type, read or unread, archived or not.
    public static let allMessages = InboxFilter(readFilter: .all, archiveFilter: .all, types: nil)

    /// Matches the messages in the given read and archive states, of the given types (every type by default).
    public static func `where`(
        read readFilter: InboxReadFilter,
        archive archiveFilter: InboxArchiveFilter,
        types: Set<InboxMessageType>? = nil
    ) -> Self {
        InboxFilter(readFilter: readFilter, archiveFilter: archiveFilter, types: types)
    }

    private init(readFilter: InboxReadFilter, archiveFilter: InboxArchiveFilter, types: Set<InboxMessageType>?) {
        self.readFilter = readFilter
        self.archiveFilter = archiveFilter
        self.types = types
    }
}

/// Which page of the inbox to fetch. Pages run newest first, by send time or by the time this device
/// received the push when the send time is unknown.
///
/// The filters narrow the messages the pages are made of. By default a page holds every message that
/// is not archived, read or unread, of every type.
public struct InboxQuery: Hashable, Sendable {
    public static let defaultPageSize = 20
    public static let minPageSize = 1
    public static let maxPageSize = 100

    /// Messages per page, clamped to ``minPageSize`` through ``maxPageSize``.
    public let pageSize: Int
    /// ``InboxPage/nextCursor`` from the previous page, or nil for the first page. A cursor only
    /// continues the query it came from, so a query with a cursor must carry the same filters and ``types``
    /// as the one that returned it, or fetching throws ``InboxError/invalidCursor`` and the host starts
    /// again from the first page.
    public let cursor: InboxCursor?
    /// Whether read messages, unread messages, or both are returned.
    public let readFilter: InboxReadFilter
    /// Whether archived messages, messages that are not archived, or both are returned.
    public let archiveFilter: InboxArchiveFilter
    /// The types returned. `nil` returns every type, including ``InboxMessageType/unknown``. If your app
    /// only shows some types, pass them. An empty set returns nothing. A cursor only continues a query with
    /// the same `types`; `nil` and a set listing every type are the same.
    public let types: Set<InboxMessageType>?

    public init(
        pageSize: Int = InboxQuery.defaultPageSize,
        cursor: InboxCursor? = nil,
        readFilter: InboxReadFilter = .all,
        archiveFilter: InboxArchiveFilter = .active,
        types: Set<InboxMessageType>? = nil
    ) {
        self.pageSize = min(max(pageSize, Self.minPageSize), Self.maxPageSize)
        self.cursor = cursor
        self.readFilter = readFilter
        self.archiveFilter = archiveFilter
        self.types = types
    }
}

extension Optional where Wrapped == Set<InboxMessageType> {
    /// The store scope for a call's `types`; `nil` stays `nil`. The switch has no default, so a new message
    /// type is a compile error here until it is mapped.
    var scope: InboxTypeScope? {
        guard let types = self else { return nil }
        var named: Set<String> = []
        var includeUnknown = false
        for type in types {
            switch type {
            case .push: named.insert(InboxRecordContent.pushType)
            case .unknown: includeUnknown = true
            }
        }
        return InboxTypeScope(named: named, includeUnknown: includeUnknown)
    }
}

extension InboxReadFilter {
    /// The read state a store query matches, or nil to match either.
    var isRead: Bool? {
        switch self {
        case .all: nil
        case .unread: false
        case .read: true
        }
    }
}

extension InboxArchiveFilter {
    /// The archived state a store query matches, or nil to match either.
    var isArchived: Bool? {
        switch self {
        case .active: false
        case .archived: true
        case .all: nil
        }
    }
}

/// One page of messages.
public struct InboxPage: Hashable, Sendable {
    public let messages: [InboxMessage]
    /// Pass in ``InboxQuery/cursor`` for the next page. Nil on the last page.
    public let nextCursor: InboxCursor?
}

extension InboxMessageStateChange {
    /// The stored field this state sets, and the value it sets it to.
    fileprivate var stateChange: (field: InboxStateField, value: Bool) {
        switch self {
        case .read: (.read, true)
        case .unread: (.read, false)
        case .archived: (.archived, true)
        case .unarchived: (.archived, false)
        }
    }
}
