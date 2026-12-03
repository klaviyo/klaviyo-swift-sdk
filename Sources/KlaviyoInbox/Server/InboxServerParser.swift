//
//  InboxServerParser.swift
//  KlaviyoInbox
//
//  Hand-rolled JSON:API parsing. Content stays a raw JSON string: its field names are not final.
//

import Foundation
import KlaviyoCore
import KlaviyoFoundation

enum InboxServerParser {
    private struct Malformed: Error {}

    // MARK: - Page

    /// `nil` means the body does not match the contract. One bad item fails the whole page, because a
    /// skipped item would look like a server-side removal to the sync layer.
    static func parsePage(_ data: Data) -> InboxServerPage? {
        do {
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = root["data"] as? [Any] else { return nil }
            let messages = try items.map(parseMessage)
            return try InboxServerPage(messages: messages, nextCursor: parseNextCursor(root["links"]))
        } catch {
            return nil
        }
    }

    private static func parseMessage(_ item: Any) throws -> InboxServerMessage {
        guard let object = item as? [String: Any],
              let identifier = object["id"] as? String,
              !identifier.trimmingCharacters(in: .whitespaces).isEmpty,
              let attributes = object["attributes"] as? [String: Any],
              let isRead = strictBool(attributes["is_read"]),
              let isArchived = strictBool(attributes["is_archived"]) else { throw Malformed() }
        return try InboxServerMessage(
            transmissionID: identifier,
            sentAt: date(attributes["sent_at"]),
            expiresAt: date(attributes["expires_at"]),
            isRead: isRead,
            readUpdatedAt: date(attributes["read_updated_at"]),
            isArchived: isArchived,
            archivedUpdatedAt: date(attributes["archived_updated_at"]),
            updatedAt: date(attributes["updated_at"]),
            contentJSON: contentJSON(attributes["content"])
        )
    }

    /// Absent or JSON null is nil. A present value that is not a parseable timestamp fails the page.
    private static func date(_ value: Any?) throws -> Date? {
        guard let value, !(value is NSNull) else { return nil }
        guard let string = value as? String, let date = Date(iso8601: string) else { throw Malformed() }
        return date
    }

    /// Absent or null is nil, an object becomes a sorted-key JSON string, anything else fails the page.
    private static func contentJSON(_ value: Any?) throws -> String? {
        guard let value, !(value is NSNull) else { return nil }
        guard let object = value as? [String: Any], JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8) else { throw Malformed() }
        return string
    }

    /// JSONSerialization hands back `NSNumber` for booleans, and `1 as? Bool` succeeds. Check the
    /// CoreFoundation type so a number is not accepted as a boolean.
    private static func strictBool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    // MARK: - Cursor

    /// The raw `page[cursor]` value from `links.next`, still percent-encoded and never decoded.
    /// Null or absent means the end. A link with no cursor is malformed.
    private static func parseNextCursor(_ links: Any?) throws -> String? {
        guard let links, !(links is NSNull) else { return nil }
        // A present `links` of the wrong type is malformed, not "no next page".
        guard let links = links as? [String: Any] else { throw Malformed() }
        guard let next = links["next"], !(next is NSNull) else { return nil }
        // Manual split: URLComponents re-encodes input it dislikes, which would corrupt the cursor.
        guard let link = next as? String,
              let queryStart = link.firstIndex(of: "?") else { throw Malformed() }
        let query = link[link.index(after: queryStart)...].split(separator: "#", maxSplits: 1).first ?? ""
        let names: Set = ["page%5bcursor%5d", "page[cursor]"]
        let pair = query.split(separator: "&").first { part in
            names.contains(part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)[0].lowercased())
        }
        guard let pair, let equals = pair.firstIndex(of: "=") else { throw Malformed() }
        let cursor = String(pair[pair.index(after: equals)...])
        guard !cursor.isEmpty, InboxAPITransport.isValidPercentEncodedQuery(cursor) else { throw Malformed() }
        return cursor
    }

    // MARK: - POST response

    /// `data.attributes.accepted_count` as a non-boolean whole number, or nil.
    static func parseAcceptedCount(_ data: Data) -> Int? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let attributes = (root["data"] as? [String: Any])?["attributes"] as? [String: Any],
              let number = attributes["accepted_count"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        guard value.isFinite, value == value.rounded(), abs(value) < 1e9 else { return nil }
        return Int(value)
    }

    // MARK: - Error bodies

    /// A structured error is a JSON object with a non-empty `errors` array. Anything else (HTML from a
    /// WAF, an empty body, other JSON) is not. `detail` is the first error's detail text, if any.
    static func errorBody(_ data: Data) -> (isStructured: Bool, detail: String?) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let errors = root["errors"] as? [Any], !errors.isEmpty else { return (false, nil) }
        return (true, (errors.first as? [String: Any])?["detail"] as? String)
    }
}
