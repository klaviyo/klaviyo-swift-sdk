//
//  InboxServerResult.swift
//  KlaviyoInbox
//
//  Result and error taxonomy for the Mobile Inbox server client (MAGE-1701).
//

import Foundation

/// Why a call could not reach a usable answer. All of these may succeed on a later attempt.
enum InboxUnavailableReason: String, Equatable {
    case rateLimited
    case server
    /// A WAF, CDN or redirect answered instead of the API. Never an auth verdict.
    case edgeBlock
    case offline
    case network
    /// The host's token provider failed or returned an invalid token.
    case token
}

/// The outcome of one server call. Retry, backoff and persistence are the caller's job (MAGE-1733).
enum InboxServerResult<Value> {
    case success(Value)
    /// No profile id, no token provider, or no profile identifier. Nothing was sent.
    case notReady
    /// The server refused the request, or it failed local validation (`code` is nil). Do not retry as is.
    /// A 401 here means the single refresh and retry already happened.
    case rejected(code: Int?, detail: String?)
    case unavailable(InboxUnavailableReason, retryAfter: TimeInterval?)
    /// A 2xx whose body does not match the contract. Never treated as an empty page.
    case protocolFailure
    /// The identity or token state moved during the call, so the answer was discarded. This is
    /// broader than a profile switch: a provider change, reset or company change also bumps it.
    case identityChanged

    /// 401 or 403: a token or entitlement problem, as opposed to a bad request.
    var isAuthFailure: Bool {
        if case let .rejected(code, _) = self {
            return code == 401 || code == 403
        }
        return false
    }
}

extension InboxServerResult: Equatable where Value: Equatable {}

/// Prints the case and code only. Server detail text, ids and content never appear.
extension InboxServerResult: CustomStringConvertible, CustomDebugStringConvertible {
    var description: String {
        switch self {
        case .success: return "success"
        case .notReady: return "notReady"
        case let .rejected(code, _): return "rejected(\(code.map(String.init) ?? "local"))"
        case let .unavailable(reason, _): return "unavailable(\(reason.rawValue))"
        case .protocolFailure: return "protocolFailure"
        case .identityChanged: return "identityChanged"
        }
    }

    var debugDescription: String {
        description
    }
}

/// One of the four state changes the server accepts.
enum InboxStateChange: String, Equatable, CaseIterable {
    case markRead = "mark_read"
    case markUnread = "mark_unread"
    case archive
    case unarchive
}

/// One state change to send. `changedAt` is the device time of the user action.
struct InboxServerChange: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    let transmissionID: String
    let change: InboxStateChange
    let changedAt: Date

    var description: String {
        "InboxServerChange(\(change.rawValue))"
    }

    var debugDescription: String {
        description
    }
}

/// One message as the server sent it. `contentJSON` is the raw `content` object re-serialized with
/// sorted keys (not the original bytes), or nil when the server sent null or omitted it.
struct InboxServerMessage: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    let transmissionID: String
    let sentAt: Date?
    let expiresAt: Date?
    let isRead: Bool
    let readUpdatedAt: Date?
    let isArchived: Bool
    let archivedUpdatedAt: Date?
    let updatedAt: Date?
    let contentJSON: String?

    var description: String {
        "InboxServerMessage(redacted)"
    }

    var debugDescription: String {
        description
    }
}

/// One page. `nextCursor` is the raw, still percent-encoded `page[cursor]` value, or nil at the end.
/// A short or empty page with a cursor is normal: only a nil cursor means the end.
struct InboxServerPage: Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    let messages: [InboxServerMessage]
    let nextCursor: String?

    var description: String {
        "InboxServerPage(messages: \(messages.count), hasNext: \(nextCursor != nil))"
    }

    var debugDescription: String {
        description
    }
}
