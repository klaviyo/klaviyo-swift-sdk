//
//  InboxRecord.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/8/26.
//

import Foundation
import KlaviyoFoundation

/// A message to store: an envelope plus typed content. Plain data: storage concerns (namespace, read and
/// archive state) belong to the store that wraps it. The only raw data kept is `attribution.rawProperties`.
package struct InboxRecord: Equatable {
    package var attribution: InboxAttribution
    /// Title and body for the list row. May be a preview of `content`'s full text.
    package var title: String?
    package var body: String?
    /// Image only. A push fills it from `rich-media` when `rich-media-type` is an image or is missing.
    package var thumbnailURL: URL?
    package var defaultDestination: InboxDestination
    /// `_k.timestamp`. A push without a valid one is never turned into a record.
    package var sentAt: Date
    /// The push's `expires_at`. Nil when the push has no valid one.
    package var expiresAt: Date?
    package var content: InboxRecordContent

    package init(
        attribution: InboxAttribution,
        title: String? = nil,
        body: String? = nil,
        thumbnailURL: URL? = nil,
        defaultDestination: InboxDestination = .openApp,
        sentAt: Date,
        expiresAt: Date? = nil,
        content: InboxRecordContent
    ) {
        self.attribution = attribution
        self.title = title
        self.body = body
        self.thumbnailURL = thumbnailURL
        self.defaultDestination = defaultDestination
        self.sentAt = sentAt
        self.expiresAt = expiresAt
        self.content = content
    }
}

/// What a message carries beyond its envelope.
package enum InboxRecordContent: Equatable {
    case push(InboxPushContent)
    /// A type string the SDK has no case for. The raw type and its JSON are kept verbatim.
    case unknown(type: String, json: Data)

    /// The stored `type` string for a push.
    package static let pushType = "push"

    /// The raw type string, as stored in the `type` column.
    package var typeString: String {
        switch self {
        case .push: Self.pushType
        case let .unknown(type, _): type
        }
    }

    /// The bytes stored in the content column.
    package func encoded() throws -> Data {
        switch self {
        case let .push(push): try JSONEncoder().encode(push)
        case let .unknown(_, json): json
        }
    }

    /// Rebuilds content from the stored `type` and blob. Never throws: an unreadable blob for a known type
    /// returns that type with capture defaults, so a host that filters to push always gets push content.
    /// `fallback` supplies the envelope values those defaults use, and `onUnreadable` is called when the
    /// blob could not be read.
    package static func decode(
        type: String,
        blob: Data?,
        fallback: InboxPushContent,
        onUnreadable: () -> Void = {}
    ) -> InboxRecordContent {
        guard type == pushType else { return .unknown(type: type, json: blob ?? Data()) }
        if let blob, let push = try? JSONDecoder().decode(InboxPushContent.self, from: blob) {
            return .push(push)
        }
        onUnreadable()
        return .push(fallback)
    }
}

/// The content of a delivered push.
package struct InboxPushContent: Equatable, Codable {
    /// Full title and body, for a detail view.
    package var title: String?
    package var body: String?
    package var media: InboxRecordMedia?
    /// In payload order.
    package var actions: [InboxAction]
    package var customData: [String: String]
    package var badge: InboxBadge?
    /// When this device captured the push. Set by capture from the device clock, never by the parser.
    package var receivedAt: Date

    package init(
        title: String? = nil,
        body: String? = nil,
        media: InboxRecordMedia? = nil,
        actions: [InboxAction] = [],
        customData: [String: String] = [:],
        badge: InboxBadge? = nil,
        receivedAt: Date
    ) {
        self.title = title
        self.body = body
        self.media = media
        self.actions = actions
        self.customData = customData
        self.badge = badge
        self.receivedAt = receivedAt
    }
}

package struct InboxRecordMedia: Equatable, Codable {
    package var url: URL
    /// `rich-media-type` as sent, nil if none.
    package var type: String?

    package init(url: URL, type: String? = nil) {
        self.url = url
        self.type = type
    }
}

package struct InboxAttribution: Equatable {
    /// `_k.tm`: unique per delivery, the deduplication key.
    package var transmissionID: String
    /// `_k.c`: the company that sent the push, which the store files the record under.
    package var companyID: String
    /// JSON of `_k` with the device token (`pt`) removed.
    package var rawProperties: Data
    /// Every `_k` entry with the device token removed, values stringified by `InboxPayload.stringified`.
    package var properties: [String: String]

    package init(
        transmissionID: String,
        companyID: String,
        rawProperties: Data,
        properties: [String: String] = [:]
    ) {
        self.transmissionID = transmissionID
        self.companyID = companyID
        self.rawProperties = rawProperties
        self.properties = properties
    }
}

/// An action button on a delivered push. Shared with the rich-push extension, which validates the same payload.
package typealias InboxAction = ActionButton

/// Where a push, or one of its action buttons, leads.
package typealias InboxDestination = ActionButtonDestination

/// Badge instructions from the payload. Parsed only: applying the badge stays with the rich-push extension.
package struct InboxBadge: Equatable, Codable {
    package var apsBadge: Int?
    package var config: String?
    package var value: Int?
    package var notificationCount: Int?

    package init(
        apsBadge: Int? = nil,
        config: String? = nil,
        value: Int? = nil,
        notificationCount: Int? = nil
    ) {
        self.apsBadge = apsBadge
        self.config = config
        self.value = value
        self.notificationCount = notificationCount
    }
}
