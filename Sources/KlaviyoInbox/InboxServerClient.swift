//
//  InboxServerClient.swift
//  klaviyo-swift-sdk
//

import Foundation
import KlaviyoInboxCore
import OSLog

/// One page of the profile's inbox, as the server sent it.
@_spi(KlaviyoPrivate)
public struct InboxServerPage: Equatable {
    /// The envelopes on the page, decoded by ``InboxServerPageParser``.
    var messages: [InboxEnvelope]
    /// The raw `page[cursor]` value from `links.next`, or nil on the last page.
    public var nextCursor: String?
}

/// What a server sync did.
@_spi(KlaviyoPrivate)
public struct InboxSyncResult: Equatable {
    public var inserted: Int
    public var updated: Int
    public var skipped: Int

    public init(inserted: Int, updated: Int, skipped: Int) {
        self.inserted = inserted
        self.updated = updated
        self.skipped = skipped
    }
}

/// The Mobile Inbox server calls. No server serves this format yet, so nothing in production uses it: the
/// protocol, the mock, and the sync path in ``MobileInbox`` are the seam a real client plugs into.
@_spi(KlaviyoPrivate)
public protocol InboxServerClient: Sendable {
    /// Fetches one page. `cursor` is nil for the first page, else the previous page's
    /// ``InboxServerPage/nextCursor``.
    func fetchPage(cursor: String?) async throws -> InboxServerPage
}

/// Parses a JSON:API page of `inbox-message` resources:
///
/// ```json
/// {"data": [{"type": "inbox-message", "id": "msg-1", "attributes": {"created_at": "...", ...}}],
///  "links": {"next": "https://...?page[cursor]=abc"}}
/// ```
///
/// `attributes` is the envelope without `id`, which the resource's `id` supplies. Lenient like the rest of
/// the inbox: a resource with no `id` or no `title` is skipped and logged, and an unknown channel, type,
/// format or block type is carried through.
enum InboxServerPageParser {
    private static let cursorPattern = #"[?&]page(?:\[cursor]|%5[Bb]cursor%5[Dd])=([^&#]*)"#

    static func parse(_ data: Data) throws -> InboxServerPage {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["data"] as? [[String: Any]] else {
            throw InboxServerError.invalidPage
        }
        var messages: [InboxEnvelope] = []
        var skipped = 0
        for item in items {
            guard let id = item["id"] as? String, !id.isEmpty,
                  var attributes = item["attributes"] as? [String: Any] else {
                skipped += 1
                continue
            }
            attributes["id"] = id
            do {
                let json = try JSONSerialization.data(withJSONObject: attributes)
                try messages.append(InboxEnvelope(json: json))
            } catch {
                skipped += 1
                log("Skipped a server inbox message (\(id)): \(describe(error)).")
            }
        }
        return InboxServerPage(messages: messages, nextCursor: nextCursor(in: root))
    }

    private static func nextCursor(in root: [String: Any]) -> String? {
        guard let links = root["links"] as? [String: Any],
              let next = links["next"] as? String,
              let match = next.range(of: cursorPattern, options: .regularExpression) else {
            return nil
        }
        let query = String(next[match])
        guard let equals = query.firstIndex(of: "=") else { return nil }
        let cursor = String(query[query.index(after: equals)...])
        return cursor.removingPercentEncoding.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case InboxEnvelopeError.missingID: return "missing id"
        case InboxEnvelopeError.missingTitle: return "missing title"
        default: return "unreadable"
        }
    }

    private static func log(_ message: String) {
        if #available(iOS 14.0, *) {
            Logger.mobileInbox.warning("\(message, privacy: .public)")
        }
    }
}

enum InboxServerError: Error, Equatable {
    case invalidPage
}

/// A stand-in server, so the sync path can run before a real inbox API exists. It serves the JSON:API
/// documents it was built with, one per call, with the page index as the cursor.
@_spi(KlaviyoPrivate)
public struct MockInboxServerClient: InboxServerClient {
    /// The raw JSON:API documents, in page order.
    let pages: [Data]

    public init(pages: [Data]) {
        self.pages = pages
    }

    /// A single-page server serving one document.
    public init(json: String) {
        self.init(pages: [Data(json.utf8)])
    }

    public func fetchPage(cursor: String?) async throws -> InboxServerPage {
        let index = cursor.flatMap(Int.init) ?? 0
        guard pages.indices.contains(index) else {
            throw InboxServerError.invalidPage
        }
        return try InboxServerPageParser.parse(pages[index])
    }
}

extension MobileInbox {
    /// Fetches every page the client serves and upserts the messages into the store, current company only.
    ///
    /// A message the device already has, matched by `id` or by `source.dedupe_key`, is updated in place with
    /// the server's copy, so a captured push and the server's copy of the same send collapse to one row and
    /// the server's read/archive state wins. The row keeps its own `id`, so a host's references stay valid.
    ///
    /// - Returns: How many messages were inserted, updated, or skipped.
    @discardableResult
    @_spi(KlaviyoPrivate)
    public func refreshFromServer(_ client: InboxServerClient) async throws -> InboxSyncResult {
        guard let companyID = companyID() else { return InboxSyncResult(inserted: 0, updated: 0, skipped: 0) }
        do {
            try await beforeAccess()
            var result = InboxSyncResult(inserted: 0, updated: 0, skipped: 0)
            var seenCursors = Set<String>()
            var page = try await client.fetchPage(cursor: nil)
            while true {
                let upsert = try await store.upsert(page.messages, companyID: companyID)
                result.inserted += upsert.inserted
                result.updated += upsert.updated
                result.skipped += upsert.skipped
                // A cursor already walked would loop, so it ends the sync rather than repeating a page.
                guard let next = page.nextCursor, seenCursors.insert(next).inserted else { break }
                page = try await client.fetchPage(cursor: next)
            }
            return result
        } catch {
            throw InboxError.storageFailure
        }
    }
}
