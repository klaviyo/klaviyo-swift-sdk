//
//  InboxMessage.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 11/4/26.
//

import Foundation
import KlaviyoFoundation
import KlaviyoInboxCore

/// What a tap on a message or one of its buttons does. The host performs the navigation; the SDK never
/// opens a destination on its own.
///
/// Raw-value structs rather than enums, so a later release can add a value without breaking a host's
/// exhaustive `switch`. The values come from the push action types, so the two cannot drift apart.
public struct InboxDestinationType: Hashable, Sendable {
    public let rawValue: String

    /// Open the app with no further navigation.
    public static let openApp = InboxDestinationType(rawValue: ActionType.openApp.rawValue)
    /// Route ``InboxDestination/url`` through the app's deep link handling.
    public static let deepLink = InboxDestinationType(rawValue: ActionType.deepLink.rawValue)
    /// Open ``InboxDestination/url``, one of the schemes the SDK allows for action buttons.
    public static let openUrl = InboxDestinationType(rawValue: ActionType.openUrl.rawValue)
}

/// Where a message or button leads.
public struct InboxDestination: Hashable, Sendable {
    public let type: InboxDestinationType
    /// Nil for ``InboxDestinationType/openApp``.
    public let url: URL?
}

/// A button on a message.
public struct InboxAction: Hashable, Sendable {
    /// Identifies the selected button for metrics.
    public let id: String
    public let label: String
    public let destination: InboxDestination
}

/// How a message reached the inbox. A raw-value struct so a later release can add a delivery, such as a
/// server-fetched record, without breaking a host's exhaustive `switch`.
public struct InboxMessageDelivery: Hashable, Sendable {
    public let rawValue: String

    /// Captured on this device from a delivered push.
    public static let captured = InboxMessageDelivery(rawValue: InboxDelivery.captured)
    public static let server = InboxMessageDelivery(rawValue: InboxDelivery.server)
    public static let external = InboxMessageDelivery(rawValue: InboxDelivery.external)
}

/// A message's local state.
public struct InboxMessageState: Hashable, Sendable {
    public let isRead: Bool
    public let isArchived: Bool
    /// When the message was last read or archived, or nil until one happens. Not visible to the host. It is
    /// part of equality, so two states with the same flags but a different `updatedAt` are not equal.
    let updatedAt: Date?

    init(isRead: Bool, isArchived: Bool, updatedAt: Date? = nil) {
        self.isRead = isRead
        self.isArchived = isArchived
        self.updatedAt = updatedAt
    }
}

/// The kind of content a message carries. Adding a case ships as a major version.
public enum InboxMessageType: Hashable, Sendable {
    case push
    /// A type string this version of the SDK has no case for. See ``InboxContent/unknown(type:json:)``.
    case unknown
}

/// What a message carries beyond its envelope.
public enum InboxContent: Hashable, Sendable {
    case push(PushContent)
    /// A type this version of the SDK does not know. The raw type string and its JSON are kept verbatim.
    case unknown(type: String, json: Data)

    public var type: InboxMessageType {
        switch self {
        case .push: .push
        case .unknown: .unknown
        }
    }
}

/// The media a push carried.
public struct InboxMedia: Hashable, Sendable {
    public let url: URL
    /// `rich-media-type` as sent, nil if the push had none.
    public let type: String?
}

/// The content of a delivered push.
public struct PushContent: Hashable, Sendable {
    /// The full title, for a detail view. ``InboxMessage/title`` is the list row's.
    public let title: String?
    /// The full body, for a detail view. ``InboxMessage/body`` is the list row's.
    public let body: String?
    /// The host downloads and caches the media. Only the URL is stored.
    public let media: InboxMedia?
    /// In the order the push configured them.
    public let actions: [InboxAction]
    /// From the push's `key_value_pairs`. Empty if it had none.
    public let customData: [String: String]
    public let badge: InboxBadge?
    /// When this device captured the push.
    public let receivedAt: Date
}

/// The badge instructions a push carried. Parsed and kept for the host to read; the inbox's own unread
/// count is separate. Every value is optional because a push sets only some of them.
public struct InboxBadge: Hashable, Sendable {
    /// `aps.badge`.
    public let apsBadge: Int?
    /// The Klaviyo badge configuration, such as `set_count`.
    public let config: String?
    public let value: Int?
    /// `notification_count`.
    public let notificationCount: Int?
}

/// A message in the inbox: an envelope every message has, and typed ``content``.
///
/// A push is captured only when its payload sets `send_to_inbox` to `true` or `1` and the user has allowed
/// notifications. A push with no title and no body is not captured.
public struct InboxMessage: Hashable, Sendable {
    /// Opaque. Stable for the life of the message.
    public let id: String
    /// Derived from ``content``.
    public var type: InboxMessageType { content.type }
    public let content: InboxContent
    /// For the list row. May be a preview of the content's full text.
    public let title: String?
    public let body: String?
    /// An image the host downloads and caches. Nil when the message has none or its media is not an image.
    public let thumbnailURL: URL?
    /// What tapping the message does.
    public let defaultDestination: InboxDestination
    /// Server send time, from the push's `_k.timestamp`, and the sort key. Always present: a push without a
    /// valid timestamp is not captured to the inbox.
    public let sentAt: Date
    public let delivery: InboxMessageDelivery
    public let state: InboxMessageState
    /// Every entry of the push's `_k` except the device token, values as strings: a boolean is `"1"` or
    /// `"0"`, a number its text, a nested value compact JSON with sorted keys, and null is dropped.
    public let attribution: [String: String]
    /// When the message expires, or nil if it never does. Capture sets it from the push's `expires_at`. The
    /// store removes the message once it passes and every read leaves it out. Not visible to the host.
    let expiresAt: Date?
    /// The push's full `_k` as JSON, with the device push token removed. Click events draw their
    /// attribution fields from it. Not part of the public API.
    let attributionJSON: Data?
}
